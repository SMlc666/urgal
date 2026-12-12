extends RefCounted
## Read-only conversion of supported authored object graphs into Cotomi.
## This does not select slots, mutate a profile, or own any gameplay policy.

const Context = preload("res://scripts/native_save_context.gd")
const MAX_RAW_BYTES := 512 * 1024

static func encode_quick_save(payload: Variant) -> Dictionary:
	if not payload is Dictionary or payload.get("__type__") != "CsxInstance" or payload.get("class_name") != "ScenarioObject" or not payload.get("fields") is Dictionary:
		return _fail("QuickSave export requires the serialized ScenarioObject.")
	var fields: Dictionary = payload["fields"]
	var scenario: Variant = fields.get("scenarioCall")
	var step: Variant = fields.get("hitretCount")
	if not scenario is String or scenario.is_empty() or scenario.length() > 128 or not step is Dictionary or step.get("__type__") != "Integer" or not PayloadWriter._is_int32_string(step.get("value")) or int(step["value"]) < 0:
		return _fail("QuickSave export requires a valid Story cursor.")
	return _encode_context(payload)


static func encode_system_save(payload: Variant) -> Dictionary:
	if not payload is Dictionary or payload.get("__type__") != "CsxInstance" or payload.get("class_name") != "SystemObject" or not payload.get("fields") is Dictionary:
		return _fail("System export requires the serialized SystemObject.")
	return _encode_context(payload)


static func encode_config_save(payload: Variant) -> Dictionary:
	if not payload is Dictionary or payload.get("__type__") != "CsxInstance" or payload.get("class_name") != "ConfigDataBase" or not payload.get("fields") is Dictionary:
		return _fail("Config export requires the serialized ConfigDataBase.")
	return _encode_context(payload)


static func _encode_context(payload: Dictionary) -> Dictionary:
	var packed := pack_payload(payload)
	if not packed.get("ok", false):
		return packed
	var raw: PackedByteArray = packed["data"]
	var codec: Object = ClassDB.instantiate("YzkCodec") if ClassDB.class_exists("YzkCodec") else null
	if codec == null or not codec.has_method("encode_native_context"):
		return _fail("Native context export requires the rebuilt native codec.")
	var result: Dictionary = codec.encode_native_context(raw)
	if not result.get("ok", false):
		return result
	var compressed: PackedByteArray = result["data"]
	# An independent decoder checks the assembled bitstream before writing.
	var roundtrip: Dictionary = codec.decode_native_context(compressed, raw.size())
	if not roundtrip.get("ok", false) or roundtrip.get("data") != raw:
		return _fail("Native context export verification failed: the codec changed the payload.")
	var out := PackedByteArray()
	out.resize(64)
	var signature := "Entis".to_ascii_buffer()
	for i in signature.size():
		out[i] = signature[i]
	out[5] = 0x1a
	out.encode_u32(8, 0xffffffff)
	var description := "cotomi context file".to_ascii_buffer()
	for i in description.size():
		out[16 + i] = description[i]
	_section(out, "title   ", 1)
	out.append(255) # Observed native absent title marker.
	_section(out, "object  ", compressed.size() + 4)
	PayloadWriter._put_u32(out, raw.size())
	out.append_array(compressed)
	out.encode_u32(56, out.size() - 64)
	var verified := Context.inspect_container(out)
	if not verified.get("ok", false):
		return _fail("Native context export verification failed: invalid envelope.")
	return {"ok": true, "data": out, "expanded_bytes": raw.size(), "node_count": packed["node_count"]}


static func pack_payload(payload: Variant) -> Dictionary:
	var writer := PayloadWriter.new()
	writer.put_value(payload, 0)
	if not writer.error.is_empty():
		return _fail(writer.error)
	var parsed := Context.parse_payload(writer.bytes)
	if not parsed.get("ok", false) or parsed.get("node_count") != writer.nodes:
		return _fail("Native context export verification failed: the object grammar did not round-trip.")
	return {"ok": true, "data": writer.bytes, "node_count": writer.nodes}


static func _section(out: PackedByteArray, name: String, size: int) -> void:
	out.append_array(name.to_ascii_buffer())
	PayloadWriter._put_u32(out, size)
	PayloadWriter._put_u32(out, 0)


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}


class PayloadWriter extends RefCounted:
	var bytes := PackedByteArray()
	var nodes := 0
	var error := ""

	static func _is_int32_string(value: Variant) -> bool:
		if not value is String or value.length() > 11 or not value.is_valid_int():
			return false
		var num := int(value)
		return value == str(num) and num >= -2147483648 and num <= 2147483647


	static func _put_u32(out: PackedByteArray, value: int) -> void:
		var offset := out.size()
		out.resize(offset + 4)
		out.encode_u32(offset, value)

	func _string(text: Variant, units_limit: int, allow_empty: bool = true) -> void:
		if not text is String or text.length() > units_limit or (not allow_empty and text.is_empty()):
			error = "Native context contains a missing or oversized string."
			return
		var raw: PackedByteArray = text.to_utf16_buffer()
		@warning_ignore("integer_division")
		var units := raw.size() / 2
		if units > units_limit or raw.size() + 4 > MAX_RAW_BYTES - bytes.size():
			error = "Native context string exceeds the native payload budget."
			return
		_put_u32(bytes, units)
		bytes.append_array(raw)

	func put_value(value: Variant, depth: int) -> void:
		nodes += 1
		if nodes > Context.MAX_NODES or depth > Context.MAX_DEPTH or bytes.size() > MAX_RAW_BYTES - 16:
			error = "Native context exceeds the native payload, node or depth budget."
			return
		if value is String:
			bytes.append(6)
			_string(value, 65_536)
		elif value is float and is_finite(value):
			bytes.append(5)
			var offset := bytes.size()
			bytes.resize(offset + 8)
			bytes.encode_double(offset, value)
		elif value is Dictionary:
			if value.has("__ref__"):
				error = "Native context contains shared or cyclic objects; native identity records are not supported."
				return
			match value.get("__type__"):
				"Integer":
					if not _is_int32_string(value.get("value")):
						error = "Native context contains an integer outside native signed 32-bit bounds."
						return
					bytes.append(4)
					_put_u32(bytes, int(value["value"]) & 0xffffffff)
				"Array":
					var items: Variant = value.get("items")
					if not items is Array or items.size() > Context.MAX_NODES - nodes:
						error = "Native context contains an invalid native array."
						return
					bytes.append(2)
					_put_u32(bytes, items.size())
					for item: Variant in items:
						put_value(item, depth + 1)
						if not error.is_empty():
							return
				"CsxInstance":
					var fields: Variant = value.get("fields")
					if not fields is Dictionary or fields.size() > mini(4096, Context.MAX_NODES - nodes):
						error = "Native context contains an invalid native class record."
						return
					bytes.append(0)
					_string(value.get("class_name"), 256, false)
					if not error.is_empty():
						return
					_put_u32(bytes, fields.size())
					var keys: Array = fields.keys()
					for key: Variant in keys:
						if not key is String:
							error = "Native context contains a non-text field name."
							return
					keys.sort() # The original enumerates fields in name order.
					for key: String in keys:
						_string(key, 256, false)
						if not error.is_empty():
							return
						var field: Variant = fields[key]
						# The native Vector class stores binary64 components even
						# when the port constructor leaves an integral zero.
						if value["class_name"] == "Vector" and key in ["x", "y", "z"] and field is Dictionary and field.get("__type__") == "Integer" and _is_int32_string(field.get("value")):
							field = float(int(field["value"]))
						put_value(field, depth + 1)
						if not error.is_empty():
							return
					if bytes.size() >= MAX_RAW_BYTES:
						error = "Native context exceeds the native payload budget."
						return
					bytes.append(255)
				_:
					error = "Native context contains an unsupported project object type."
		else:
			error = "Native context contains nil, boolean, non-finite or unsupported scalar data."
