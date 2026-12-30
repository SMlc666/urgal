extends RefCounted
## Bounded, source-documented zero-time BGPIC/CHAR/POS subset. See
## docs/HY_MUSICU_BACKDROP_EVIDENCE.md. Do not interpret unknown timestamps,
## atlas animation modes, phase commands, or sprite blend rules by guessing.
## Archive parsing/owned strips are prepared offscreen; playback owns only
## four slots. No form, VM, audio or chart state is changed by this layer.

const SECTION_ORDER := ["[LOAD]", "[INIT]", "[BEFORE]", "[PERFORM]", "[AFTER]"]
const CELL := Vector2i(64, 96)
const MAX_PROGRAM_BYTES := 65536
const MAX_RECORDS := 512
const MAX_PICTURE_BYTES := 16 * 1024 * 1024
const PICTURE_SIZE := Vector2i(640, 300)
# 32 native IDs, each one immutable RGBA8 plane. Repeated filenames
# reference the same decoded surface, not another allocation.
const MAX_PICTURE_DECODED_BYTES := 32 * 640 * 300 * 4
const MAX_STRIP_BYTES := 1024 * 1024
var status := "absent" # absent, static, zero_time_visual, unsupported
var reason := ""
var selected_background: UrgalSurface
var _backgrounds := {}
var _strips := {}
var _initial: Array[Dictionary] = []
var _perform: Array[Dictionary] = []
var _slots: Array[Dictionary] = []
var _enabled := true
var _begun := false
var _performed := false


func _reject(code: String) -> bool:
	status = "unsupported"
	reason = code
	selected_background = null
	_backgrounds.clear()
	_strips.clear()
	_initial.clear()
	_perform.clear()
	_slots.clear()
	return false


static func _integer(value: String, lo: int, hi: int) -> bool:
	return value.is_valid_int() and int(value) >= lo and int(value) <= hi


static func _basename(value: String) -> bool:
	return not value.is_empty() and value.length() <= 128 and value.get_file() == value \
		and value not in [".", ".."] and not value.contains("\\") and not value.contains(":")


static func _slot(command: String, prefix: String) -> int:
	if not command.begins_with(prefix) or command.length() != prefix.length() + 2:
		return -1
	var suffix := command.substr(prefix.length())
	if suffix.unicode_at(0) not in range(48, 58) or suffix.unicode_at(1) not in range(48, 58):
		return -1
	return int(suffix)


static func _trimmed(line: String) -> PackedStringArray:
	var words := line.split(",", true)
	for i in words.size():
		words[i] = words[i].strip_edges()
	return words


# Existing ordinary image compositor is used only for single opaque cells.
# The original transparent/keyed sprite procedure is not recovered here.
static func _opaque_cell(surface: UrgalSurface, codec: Object) -> bool:
	if surface == null or not surface.is_valid() or surface.image.get_size() != CELL \
			or surface.image.get_format() != Image.FORMAT_RGBA8 or surface.image.has_mipmaps():
		return false
	var raw := surface.image.get_data()
	if raw.size() != CELL.x * CELL.y * 4:
		return false
	# Reuse the same exact-byte opacity proof as the shared Urgal surface.
	# Older capability absence or a malformed result cannot certify opacity.
	if codec != null and codec.has_method("rgba8_is_fully_opaque"):
		var opaque: Variant = codec.call("rgba8_is_fully_opaque", raw)
		if opaque is bool:
			return opaque
	for i in range(3, raw.size(), 4):
		if raw[i] != 255:
			return false
	return true


func load(prov: HyPackVFSProvider, old_background: UrgalSurface, old_bytes: PackedByteArray, codec: Object) -> bool:
	if not prov.has_entry("Anime.txt"):
		return true
	var raw := prov.read_entry_bounded("Anime.txt", MAX_PROGRAM_BYTES)
	if raw.is_empty() or raw.size() > MAX_PROGRAM_BYTES:
		return _reject("anime_program_unreadable")
	if raw.has(0):
		return _reject("anime_program_encoding")
	var decoded := UrgalCp932Decoder.decode_to_utf8(raw)
	if not decoded.get("ok", false):
		return _reject("anime_program_encoding")
	var section := -1
	var records := 0
	var pictures := {}
	var chosen := -1
	var declared := {}
	for row in String(decoded.text).split("\n"):
		var line := row.split("//", true, 1)[0].strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("["):
			section += 1
			if section >= SECTION_ORDER.size() or line.to_upper() != SECTION_ORDER[section]:
				return _reject("anime_section_order")
			continue
		records += 1
		if section < 0 or records > MAX_RECORDS:
			return _reject("anime_program_bounds")
		var words := _trimmed(line)
		if section in [2, 4]:
			return _reject("anime_before_after_unimplemented")
		if section == 0:
			var command: String = words[0].to_upper()
			if command == "BGPIC":
				if words.size() != 3 or not _integer(words[1], 0, 31) or not _basename(words[2]):
					return _reject("anime_background_unimplemented")
				var id := int(words[1])
				if pictures.has(id):
					return _reject("anime_duplicate_picture")
				pictures[id] = words[2]
				continue
			if command == "BGANIM":
				return _reject("anime_background_animation_unimplemented")
			if command.begins_with("CERR"):
				return _reject("anime_character_reaction_unimplemented")
			var slot := _slot(command, "CHAR")
			if slot < 0 or slot > 3:
				return _reject("anime_load_command_unimplemented")
			# One opaque 64x96 cell, Off, zero delay. Multi-cell/repeat
			# timing and CERR cannot be silently presented as static.
			if words.size() != 5 or not _integer(words[1], 0, 31) or not _basename(words[2]) \
					or words[3].to_upper() != "OFF" or not _integer(words[4], 0, 0):
				return _reject("anime_character_strip_unimplemented")
			var key := Vector2i(slot, int(words[1]))
			if declared.has(key):
				return _reject("anime_duplicate_strip")
			declared[key] = words[2]
			continue
		if words.size() < 2 or words[0].to_upper() != "T0":
			return _reject("anime_nonzero_timestamp_unimplemented")
		var command: String = words[1].to_upper()
		if command == "BGPIC":
			# A zero requested blend step means a clean picture cut.
			# Nonzero steps or timestamps need separate phase evidence.
			if words.size() != 4 or not _integer(words[2], 0, 31) or not _integer(words[3], 0, 0):
				return _reject("anime_background_unimplemented")
			var id := int(words[2])
			if not pictures.has(id):
				return _reject("anime_undeclared_picture")
			if section == 1:
				chosen = id
				_initial.append({"background": id})
			else:
				_perform.append({"background": id})
			continue
		if command == "BGANIM":
			return _reject("anime_background_animation_unimplemented")
		var record := {}
		var slot := _slot(command, "CHAR")
		if slot >= 0:
			if words.size() != 3 or not _integer(words[2], 0, 31):
				return _reject("anime_character_command_unimplemented")
			if slot > 3:
				continue # The documented native assignment ignores it.
			var key := Vector2i(slot, int(words[2]))
			if not declared.has(key):
				return _reject("anime_undeclared_strip")
			record = {"slot": slot, "strip": key}
		else:
			slot = _slot(command, "POS")
			if slot < 0:
				return _reject("anime_phase_command_unimplemented")
			if words.size() < 4 or words.size() > 5 or not _integer(words[2], -2147483648, 2147483647) \
					or not _integer(words[3], -2147483648, 2147483647) \
					or (words.size() == 5 and not words[4].is_empty() and not _integer(words[4], 0, 0)):
				return _reject("anime_character_timed_position_unimplemented")
			if slot > 3:
				continue # The documented native placement ignores it.
			record = {"slot": slot, "pos": Vector2i(int(words[2]), int(words[3]))}
		if section == 1:
			_initial.append(record)
		else:
			_perform.append(record)
	if section != SECTION_ORDER.size() - 1:
		return _reject("anime_section_order")
	var dynamic := not declared.is_empty() or not _perform.is_empty() \
		or _initial.size() > (1 if chosen >= 0 else 0)
	if pictures.is_empty() and chosen < 0 and not dynamic:
		status = "static"
		return true
	if pictures.is_empty() or chosen < 0:
		return _reject("anime_background_unimplemented")
	# Decode each declared picture once, only after validating the
	# ordered records and referenced IDs. Preserve the already decoded
	# songbg when the archive entry has the same bytes (known static SR).
	# All owned backings are exactly one RGBA8 plane, no mipmaps.
	var picture_by_name := {}
	var decoded_picture_bytes := 0
	for id: int in pictures:
		var name: String = pictures[id]
		var surface: UrgalSurface = picture_by_name.get(name)
		if surface == null:
			var bg_bytes := prov.read_entry_bounded(name, MAX_PICTURE_BYTES)
			if bg_bytes.is_empty():
				return _reject("anime_picture_unavailable")
			surface = old_background if bg_bytes == old_bytes else UrgalSurface.from_bytes(bg_bytes)
			if surface == null or not surface.is_valid() or surface.image.get_size() != PICTURE_SIZE \
					or surface.image.get_format() != Image.FORMAT_RGBA8 or surface.image.has_mipmaps():
				return _reject("anime_picture_unavailable")
			decoded_picture_bytes += PICTURE_SIZE.x * PICTURE_SIZE.y * 4
			if decoded_picture_bytes > MAX_PICTURE_DECODED_BYTES:
				return _reject("anime_picture_budget")
			picture_by_name[name] = surface
		_backgrounds[id] = surface
	selected_background = _backgrounds[chosen]
	if not dynamic:
		status = "static"
		return true
	# All command syntax and references have been validated before decoding
	# the finite strip assets. Avoid another copy for reused filenames.
	var by_name := {}
	for key: Vector2i in declared:
		var name: String = declared[key]
		var cell: UrgalSurface = by_name.get(name)
		if cell == null:
			var bytes := prov.read_entry_bounded(name, MAX_STRIP_BYTES)
			cell = UrgalSurface.from_bytes(bytes) if not bytes.is_empty() else null
			if cell == null or not cell.is_valid():
				return _reject("anime_character_cell_unavailable")
			var size := cell.image.get_size()
			if size.x == CELL.x and size.y > CELL.y:
				return _reject("anime_character_multicell_unimplemented")
			if size != CELL:
				return _reject("anime_character_cell_unimplemented")
			if not _opaque_cell(cell, codec):
				return _reject("anime_character_alpha_unimplemented")
			by_name[name] = cell
		_strips[key] = cell
	status = "zero_time_visual"
	return true


func begin(enabled: bool) -> void:
	if status != "zero_time_visual":
		return
	_slots.clear()
	for i in 4:
		_slots.append({"strip": null, "position": Vector2i.ZERO, "placed": false})
	_enabled = enabled
	_begun = true
	_performed = false
	_apply(_initial)


func perform() -> void:
	if not _begun or _performed:
		return
	_performed = true
	if _enabled:
		_apply(_perform)
	# OFF consumes/skips all Perform visual records, not defers them.


func _apply(records: Array[Dictionary]) -> void:
	for record in records:
		if record.has("background"):
			selected_background = _backgrounds[record.background]
			continue
		var slot: Dictionary = _slots[record.slot]
		if record.has("strip"):
			slot.strip = _strips[record.strip]
		else:
			var pos: Vector2i = record.pos
			slot.placed = pos.x >= 0 and pos.x < 576 and pos.y >= 0 and pos.y < 204
			slot.position = pos


func paint(dst: UrgalSurface, panel: Rect2i) -> void:
	if not _begun or not dst.is_valid() or not panel.has_area():
		return
	var visible: Array[int] = []
	for i in _slots.size():
		if _slots[i].placed and _slots[i].strip != null:
			visible.append(i)
	visible.sort_custom(func(a: int, b: int) -> bool:
		var py_a: int = _slots[a].position.y
		var py_b: int = _slots[b].position.y
		return py_a < py_b or (py_a == py_b and a < b))
	var clip := panel.intersection(Rect2i(Vector2i.ZERO, dst.image.get_size()))
	if not clip.has_area():
		return
	for i in visible:
		var origin: Vector2i = panel.position + _slots[i].position
		var rect := Rect2i(origin, CELL).intersection(clip)
		if rect.has_area():
			dst.blit_rect(_slots[i].strip, Rect2i(rect.position - origin, rect.size), rect.position)
