extends RefCounted
class_name CsxBytecode

# Cotopha image instruction encoding; offsets are relative to the image section.
const OPCODES := ["new", "free", "load", "store", "enter", "leave", "jump", "cjump", "call", "return", "element", "element_indirect", "operate", "unary", "compare"]
const TYPES := ["object", "reference", "array", "hash", "integer", "real", "string"]
const MAX_STRING_UNITS := 65536
const MAX_ARGUMENTS := 4096
const MAX_IMAGE_SIZE := 67108864
const MAX_IMAGE_INSTRUCTIONS := 10000000
const MAX_INSTRUCTIONS_PER_BATCH := 10000

var _data := PackedByteArray()
var _pos := 0
var _error := ""
var _index_only := false
var _conststr_references: Array[int] = []


func decode(data: PackedByteArray, address: int, limit: int = 32) -> Dictionary:
	return _decode(data, address, limit, false)


# The validator uses the same instruction parser, but retains only boundaries and
# branch targets. UTF-16 spans are checked without materializing debug strings.
func _decode(data: PackedByteArray, address: int, limit: int, index_only: bool) -> Dictionary:
	_index_only = index_only
	_data = data
	_pos = address
	_error = ""
	_conststr_references.clear()
	var instructions: Array[Dictionary] = []
	var index_starts := PackedInt32Array()
	var index_targets := PackedInt32Array()
	if address < 0 or address >= data.size() or limit < 1 or limit > 10000:
		return {"ok": false, "error": "指令地址或数量无效。", "instructions": instructions}
	for _i in range(limit):
		if _pos >= _data.size():
			break
		var start := _pos
		# Fast lane for complete, fixed-width instructions only. Malformed
		# inputs and all variable-width operands still use the common decoder
		# below, preserving validation and error ordering.
		if _index_only:
			var width := _indexed_fixed_width(start)
			if width > 0:
				_pos += width
				index_starts.append(start)
				continue
		var code := _u8()
		if code >= OPCODES.size():
			_error = "未知指令 0x%02X" % code
		else:
			var operands: Dictionary = {}
			match code:
				0:
					operands["mode"] = _u8()
					operands["type"] = _type()
					if int(operands["mode"]) > 2:
						_error = "new 指令的存储模式无效。"
					operands["class"] = _class_name(operands["type"])
					operands["name"] = _string()
				2:
					operands["mode"] = _u8()
					if int(operands["mode"]) > 4:
						_error = "load 指令的存储模式无效。"
					operands["value"] = _immediate()
				3, 9, 12, 13, 14:
					operands["kind"] = _u8()
				4:
					operands["name"] = _string()
					var count := _i32()
					if count == -1:
						operands["exception_marker"] = _u8()
						operands["relative"] = _i32()
						operands["target"] = _pos + int(operands["relative"])
					elif count < 0 or count > MAX_ARGUMENTS:
						_error = "参数数量无效。"
					else:
						var args: Array[Dictionary] = []
						for _arg in range(count):
							var type := _type()
							var cls: Variant = _class_name(type)
							var arg_name: Variant = _string()
							if not _index_only:
								args.append({"type": type, "class": cls, "name": arg_name})
							if not _error.is_empty():
								break
						operands["args"] = args
				6, 7:
					if code == 7:
						operands["condition"] = _u8()
					operands["relative"] = _i32()
					operands["target"] = _pos + int(operands["relative"])
				8:
					operands["mode"] = _u8()
					operands["argc"] = _i32()
					if int(operands["mode"]) > 5:
						_error = "call 指令的调用模式无效。"
					if (int(operands["argc"]) < 0 or
					int(operands["argc"]) > MAX_ARGUMENTS):
						_error = "call 指令的参数数量无效。"
					operands["name"] = _string()
					if operands["mode"] == 0:
						operands["throw_marker"] = _u16()
				10:
					operands["value"] = _immediate()
			if _error.is_empty():
				if _index_only:
					index_starts.append(start)
					if operands.has("target"):
						index_targets.append(int(operands["target"]))
				else:
					instructions.append({"address": start, "size": _pos - start, "opcode": code, "name": OPCODES[code], "operands": operands})
		if not _error.is_empty():
			return {"ok": false, "error": "%s（image + 0x%X）" % [_error, start], "instructions": instructions, "conststr_references": _conststr_references.duplicate()}
	if _index_only:
		return {"ok": true, "starts": index_starts, "targets": index_targets, "next_address": _pos, "conststr_references": _conststr_references.duplicate()}
	return {"ok": true, "instructions": instructions, "next_address": _pos, "conststr_references": _conststr_references.duplicate()}



func _indexed_fixed_width(start: int) -> int:
	var remaining := _data.size() - start
	match _data[start]:
		1, 5, 11: # free, leave, element_indirect
			return 1
		3, 9, 12, 13, 14: # one-byte operand
			return 2 if remaining >= 2 else 0
		2: # load immediate: only valid fixed-width forms
			if remaining >= 3 and _data[start + 1] <= 4:
				match _data[start + 2]:
					1, 2, 3: return 3
					4: return 7 if remaining >= 7 else 0
					5: return 11 if remaining >= 11 else 0
	return 0


func validate_image(data: PackedByteArray, conststr_count: int = -1) -> Dictionary:
	if data.is_empty() or data.size() > MAX_IMAGE_SIZE:
		return {"ok": false, "error": "image 区段为空或超过大小上限。"}

	var starts := PackedInt32Array()
	var branch_targets := PackedInt32Array()
	var conststr_references: Array[int] = []
	var address := 0
	while address < data.size():
		var decoded := _decode(data, address, MAX_INSTRUCTIONS_PER_BATCH, true)
		if not decoded.get("ok", false):
			return {"ok": false, "error": decoded.get("error", "image 指令无效。")}
		var batch_starts: PackedInt32Array = decoded["starts"]
		if batch_starts.is_empty():
			return {"ok": false, "error": "image 校验未取得进展（image + 0x%X）。" % address}
		if batch_starts.size() > MAX_IMAGE_INSTRUCTIONS - starts.size():
			return {"ok": false, "error": "image 指令数量超过上限。"}
		starts.append_array(batch_starts)
		branch_targets.append_array(decoded["targets"])
		conststr_references.append_array(decoded.get("conststr_references", []))
		var next_address := int(decoded.get("next_address", address))
		if next_address <= address or next_address > data.size():
			return {"ok": false, "error": "image 指令边界无效（image + 0x%X）。" % address}
		address = next_address

	for target in branch_targets:
		if target < 0 or target >= data.size() or not _contains_address(starts, target):
			return {"ok": false, "error": "分支目标不是有效指令边界（image + 0x%X）。" % target}
	if conststr_count >= 0:
		for index in conststr_references:
			if index < 0 or index >= conststr_count:
				return {"ok": false, "error": "conststr 索引超出范围：%d（共 %d 项）。" % [index, conststr_count]}
	return {"ok": true, "instruction_starts": starts, "conststr_references": conststr_references}


func _contains_address(addresses: PackedInt32Array, target: int) -> bool:
	var index := addresses.bsearch(target)
	return index < addresses.size() and addresses[index] == target


func _take(size: int) -> PackedByteArray:
	if size < 0 or _pos < 0 or size > _data.size() - _pos:
		_error = "指令数据不完整。"
		return PackedByteArray()
	var bytes := _data.slice(_pos, _pos + size)
	_pos += size
	return bytes


func _u8() -> int:
	if _pos < 0 or _pos >= _data.size():
		_error = "指令数据不完整。"
		return 0
	var result := _data[_pos]
	_pos += 1
	return result


func _u16() -> int:
	if _pos < 0 or 2 > _data.size() - _pos:
		_error = "指令数据不完整。"
		return 0
	var result := _data.decode_u16(_pos)
	_pos += 2
	return result


func _i32() -> int:
	if _pos < 0 or 4 > _data.size() - _pos:
		_error = "指令数据不完整。"
		return 0
	var result := _data.decode_s32(_pos)
	_pos += 4
	return result


func _f64() -> float:
	if _pos < 0 or 8 > _data.size() - _pos:
		_error = "指令数据不完整。"
		return 0.0
	var result := _data.decode_double(_pos)
	_pos += 8
	return result


func _type() -> int:
	var value := _u8()
	if value >= TYPES.size() and _error.is_empty():
		_error = "未知数据类型 %d。" % value
	return value


func _string() -> Variant:
	var count := _i32()
	if count == -2147483648:
		var index := _i32()
		if index < 0:
			_error = "conststr 索引无效。"
		else:
			_conststr_references.append(index)
		return {"reference_marker": count, "index": index}
	if count < 0:
		_error = "字符串长度标记无效。"
		return ""
	if count > MAX_STRING_UNITS:
		_error = "字符串过长。"
		return ""
	var width := count * 2
	if _index_only:
		if _pos < 0 or width > _data.size() - _pos:
			_error = "指令数据不完整。"
		else:
			_pos += width
		return ""
	var bytes := _take(width)
	return bytes.get_string_from_utf16() if bytes.size() == width else ""


func _class_name(type: int) -> Variant:
	if type == 0:
		return _string()
	return TYPES[type] if type >= 0 and type < TYPES.size() else "?"


func _immediate() -> Dictionary:
	var type := _type()
	var result := {"type": type}
	match type:
		4:
			result["value"] = _i32()
		5:
			result["value"] = _f64()
		6:
			result["value"] = _string()
		_:
			result["class"] = _class_name(type)
	return result
