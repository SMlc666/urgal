class_name HyDfmLoader
extends RefCounted

## Generic Borland Delphi TPF0 Binary DFM Form Loader for Kogado Hy Engine.
## Parses embedded TPF0 resource streams from any Kogado Hy executable (or standalone .dfm)
## into a structured component tree (THyRGBPanel, THyRGBBtn, THyRGBNum, THyRGBText, etc.)
## without hardcoding title-specific form names or coordinates.

const TPF0_MAGIC := "TPF0"


static func _read_pstr(buf: PackedByteArray, pos: int) -> Array:
	if pos >= buf.size():
		return ["", pos]
	var n := buf[pos]
	var end_p := mini(buf.size(), pos + 1 + n)
	var s := buf.slice(pos + 1, end_p).get_string_from_ascii()
	return [s, end_p]


static func _read_value(buf: PackedByteArray, pos: int) -> Array:
	if pos >= buf.size():
		return [null, pos]
	var vtype := buf[pos]
	pos += 1
	match vtype:
		0: # vaNull
			return [null, pos]
		1: # vaList
			var arr: Array = []
			while pos < buf.size() and buf[pos] != 0:
				var r := _read_value(buf, pos)
				arr.append(r[0])
				pos = int(r[1])
			return [arr, pos + 1]
		2: # vaInt8
			return [buf.decode_s8(pos), pos + 1]
		3: # vaInt16
			return [buf.decode_s16(pos), pos + 2]
		4: # vaInt32
			return [buf.decode_s32(pos), pos + 4]
		5: # vaExtended (80-bit float -> skip 10 bytes)
			return [buf.slice(pos, pos + 10), pos + 10]
		6: # vaString
			return _read_pstr(buf, pos)
		7: # vaIdent
			return _read_pstr(buf, pos)
		8: # vaFalse
			return [false, pos]
		9: # vaTrue
			return [true, pos]
		10: # vaBinary
			var blen := buf.decode_u32(pos)
			pos += 4
			return [buf.slice(pos, pos + blen), pos + blen]
		11: # vaSet
			var set_items := PackedStringArray()
			while pos < buf.size() and buf[pos] != 0:
				var sr := _read_pstr(buf, pos)
				set_items.append(String(sr[0]))
				pos = int(sr[1])
			return [set_items, pos + 1]
		12: # vaLString
			var slen := buf.decode_u32(pos)
			pos += 4
			var raw_s := buf.slice(pos, pos + slen)
			return [UrgalCp932Decoder.decode(raw_s), pos + slen]
		13: # vaNil
			return [null, pos]
		14: # vaCollection
			var items: Array = []
			while pos < buf.size() and buf[pos] != 0:
				if buf[pos] in [2, 3, 4]:
					var ir := _read_value(buf, pos)
					pos = int(ir[1])
				if pos >= buf.size() or buf[pos] != 1:
					break
				pos += 1
				var props := {}
				while pos < buf.size() and buf[pos] != 0:
					var kr := _read_pstr(buf, pos)
					var vr := _read_value(buf, int(kr[1]))
					props[String(kr[0])] = vr[0]
					pos = int(vr[1])
				pos += 1
				items.append(props)
			return [items, pos + 1]
		15: # vaSingle
			return [buf.decode_float(pos), pos + 4]
		16: # vaCurrency
			return [buf.decode_s64(pos), pos + 8]
		17: # vaDate
			return [buf.decode_double(pos), pos + 8]
		18: # vaWString
			var wlen := buf.decode_u32(pos)
			pos += 4
			return [buf.slice(pos, pos + wlen * 2).get_string_from_utf16(), pos + wlen * 2]
		19: # vaInt64
			return [buf.decode_s64(pos), pos + 8]
		_:
			push_warning("[HyDfmLoader] Unknown TPF0 TValueType=%d @ offset=0x%X" % [vtype, pos - 1])
			return [null, buf.size()]


static func _parse_object(buf: PackedByteArray, pos: int) -> Array:
	if pos >= buf.size():
		return [{}, pos]
	# Optional Borland filer flags prefix (0xF0..0xFF)
	if (buf[pos] & 0xF0) == 0xF0:
		var flags := buf[pos] & 0x0F
		pos += 1
		if (flags & 0x02) != 0: # ffChildPos
			var cr := _read_value(buf, pos)
			pos = int(cr[1])
	var cls_r := _read_pstr(buf, pos)
	var cls_name := String(cls_r[0])
	pos = int(cls_r[1])
	var name_r := _read_pstr(buf, pos)
	var comp_name := String(name_r[0])
	pos = int(name_r[1])
	if cls_name.is_empty():
		return [{}, pos]

	var props := {}
	while pos < buf.size() and buf[pos] != 0:
		var kr := _read_pstr(buf, pos)
		var vr := _read_value(buf, int(kr[1]))
		props[String(kr[0])] = vr[0]
		pos = int(vr[1])
	pos += 1

	var children: Array[Dictionary] = []
	while pos < buf.size() and buf[pos] != 0:
		var ch_r := _parse_object(buf, pos)
		var ch_dict: Dictionary = ch_r[0]
		if not ch_dict.is_empty():
			children.append(ch_dict)
		pos = int(ch_r[1])
	pos += 1

	return [{
		"class": cls_name,
		"name": comp_name,
		"props": props,
		"children": children,
	}, pos]


static func parse_tpf0_bytes(buf: PackedByteArray, offset: int = 0) -> Dictionary:
	if offset + 4 > buf.size():
		return {}
	if buf.slice(offset, offset + 4).get_string_from_ascii() != TPF0_MAGIC:
		return {}
	var res := _parse_object(buf, offset + 4)
	var obj: Dictionary = res[0]
	if obj.is_empty():
		return {}
	obj["stream_offset"] = offset
	obj["stream_size"] = int(res[1]) - offset
	return obj


static func scan_executable(exe_path: String, duplicate_classes: Dictionary = {}, provenance: Variant = null) -> Dictionary:
	## Scans any Win32 executable (or raw binary) for embedded TPF0 DFM form resources.
	## Returns Dictionary: form_class_name -> parsed component tree.
	var forms: Dictionary = {}
	if exe_path.is_empty() or not FileAccess.file_exists(exe_path):
		return forms
	var f := FileAccess.open(exe_path, FileAccess.READ)
	if f == null:
		return forms
	var buf := f.get_buffer(f.get_length())
	f.close()
	# The identity explorer may ask for a digest of the exact same
	# byte buffer we parse. Ordinary player startup does no extra hash.
	if provenance is Dictionary:
		var hash := HashingContext.new()
		if hash.start(HashingContext.HASH_SHA256) != OK or hash.update(buf) != OK:
			return forms
		provenance["sha256"] = hash.finish().hex_encode()

	var sz := buf.size()
	var seen := {}
	var i := 0
	while i + 8 <= sz:
		if buf[i] == 0x54 and buf[i + 1] == 0x50 and buf[i + 2] == 0x46 and buf[i + 3] == 0x30:
			var parsed := parse_tpf0_bytes(buf, i)
			if not parsed.is_empty():
				var cls := String(parsed.get("class", ""))
				if not cls.is_empty():
					var folded := cls.to_lower()
					if seen.has(folded):
						duplicate_classes[folded] = true
					seen[folded] = true
					forms[cls] = parsed
				var consumed := int(parsed.get("stream_size", 4))
				i += maxi(4, consumed)
				continue
		i += 1
	return forms


static func extract_component_rects(form_node: Dictionary, origin: Vector2i = Vector2i.ZERO) -> Dictionary:
	## Recursively extracts all named components and their absolute Rect2i coordinates.
	var out: Dictionary = {}
	_collect_rects(form_node, origin, out, true)
	return out


static func _collect_rects(node: Dictionary, parent_origin: Vector2i, out: Dictionary, is_root: bool) -> void:
	if node.is_empty():
		return
	var props: Dictionary = node.get("props", {})
	var lx := int(props.get("Left", 0))
	var ty := int(props.get("Top", 0))
	var w := int(props.get("Width", 0))
	var h := int(props.get("Height", 0))
	var abs_pos := parent_origin if is_root else parent_origin + Vector2i(lx, ty)
	var comp_name := String(node.get("name", ""))
	if not comp_name.is_empty():
		out[comp_name] = {
			"class": String(node.get("class", "")),
			"name": comp_name,
			"rect": Rect2i(abs_pos, Vector2i(w, h)),
			"local_rect": Rect2i(lx, ty, w, h),
			"tag": int(props.get("Tag", 0)),
			"visible": bool(props.get("Visible", true)),
			"props": props,
		}
	# Top-level form's Left/Top is screen window position, not client coordinate origin
	var next_origin := parent_origin if is_root else abs_pos
	for ch in node.get("children", []):
		_collect_rects(ch, next_origin, out, false)


static func find_components_by_class(form_node: Dictionary, target_class: String) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	_collect_by_class(form_node, target_class, found)
	return found


static func _collect_by_class(node: Dictionary, target_class: String, out: Array[Dictionary]) -> void:
	if node.is_empty():
		return
	if String(node.get("class", "")) == target_class:
		out.append(node)
	for ch in node.get("children", []):
		_collect_by_class(ch, target_class, out)
