extends RefCounted
## Bounded read-only inspection of Cotomi contexts and native Story envelopes.

const BoundedReader = preload("res://scripts/bounded_file_reader.gd")
const MAX_BYTES := 8 * 1024 * 1024
const MAX_NODES := 65_536
const MAX_DEPTH := 24


static func read(path: String) -> Dictionary:
	var fetched := BoundedReader.read(path, MAX_BYTES)
	if not fetched.get("ok", false):
		return fetched
	return decode(fetched["data"])


static func decode(data: PackedByteArray) -> Dictionary:
	var container := inspect_container(data)
	if not container.get("ok", false):
		return container
	var codec: Object = ClassDB.instantiate("YzkCodec") if ClassDB.class_exists("YzkCodec") else null
	if codec == null or not codec.has_method("decode_native_context"):
		return _failure("Native context inspection requires the rebuilt native codec.")
	var decoded: Variant = codec.call("decode_native_context", data.slice(container["start"], container["end"]), container["expanded_bytes"])
	if not decoded is Dictionary:
		return _failure("Native context decoder returned no result.")
	if not decoded.get("ok", false):
		return decoded
	var raw: Variant = decoded.get("data")
	if not raw is PackedByteArray or raw.size() != int(container["expanded_bytes"]):
		return _failure("Native context output length mismatch.")
	var parsed := parse_payload(raw)
	if parsed.get("ok", false):
		parsed["expanded_bytes"] = container["expanded_bytes"]
		parsed["thumbnail_bytes"] = container["thumbnail_bytes"]
	return parsed


# Story slots observed in the original use a Windows BITMAPINFOHEADER
# (BI_RGB, 32 bpp). Validate the exact pixel extent before parsing anything
# after it; do not scan for a magic signature inside arbitrary pixel data.
static func inspect_thumbnail(data: PackedByteArray) -> Dictionary:
	if data.size() < 54 or data.slice(0, 2) != PackedByteArray([0x42, 0x4d]):
		return _failure("Missing native bitmap thumbnail.")
	var end := data.decode_u32(2)
	var width := data.decode_s32(18)
	var height := data.decode_s32(22)
	if width < 1 or width > 1024 or height < 1 or height > 1024:
		return _failure("Native thumbnail dimensions outside bounds.")
	var pixel_bytes := width * height * 4
	if end > data.size() or end != 54 + pixel_bytes or data.decode_u32(6) != 0 or data.decode_u32(10) != 54 or data.decode_u32(14) != 40 or data.decode_u16(26) != 1 or data.decode_u16(28) != 32 or data.decode_u32(30) != 0 or data.decode_u32(34) not in [0, pixel_bytes]:
		return _failure("Unsupported or inconsistent native bitmap thumbnail.")
	return {"ok": true, "end": end, "width": width, "height": height}


static func read_thumbnail(path: String) -> Dictionary:
	var fetched := BoundedReader.read(path, MAX_BYTES)
	if not fetched.get("ok", false):
		return fetched
	return decode_thumbnail(fetched["data"])


static func decode_thumbnail(data: PackedByteArray) -> Dictionary:
	var container := inspect_container(data)
	if not container.get("ok", false):
		return container
	if container["thumbnail_bytes"] == 0:
		return _failure("Native context does not contain a bitmap thumbnail.")
	var dimensions := inspect_thumbnail(data)
	var width: int = dimensions["width"]
	var height: int = dimensions["height"]
	var rgb := PackedByteArray()
	rgb.resize(width * height * 3)
	for y in range(height):
		var source := 54 + (height - 1 - y) * width * 4
		var dest := y * width * 3
		for x in range(width):
			rgb[dest] = data[source + 2]
			rgb[dest + 1] = data[source + 1]
			rgb[dest + 2] = data[source]
			source += 4
			dest += 3
	return {"ok": true, "image": Image.create_from_data(width, height, false, Image.FORMAT_RGB8, rgb)}


static func inspect_container(data: PackedByteArray) -> Dictionary:
	if data.size() < 64 or data.size() > MAX_BYTES:
		return _failure("Native context file size is outside its bounds.")
	var base := 0
	if data.slice(0, 2) == PackedByteArray([0x42, 0x4d]):
		var bitmap := inspect_thumbnail(data)
		if not bitmap.get("ok", false):
			return bitmap
		base = bitmap["end"]
	if data.size() - base < 64:
		return _failure("Truncated native context header.")
	if data.slice(base, base + 8).hex_encode() != "456e7469731a0000" or data.decode_u32(base + 8) != 0xffffffff or data.decode_u32(base + 12) != 0 or data.slice(base + 16, base + 35).get_string_from_ascii() != "cotomi context file":
		return _failure("Unknown Cotomi context header.")
	if data.decode_u32(base + 56) != data.size() - base - 64 or data.decode_u32(base + 60) != 0:
		return _failure("Native context body length mismatch.")
	var cursor := base + 64
	var sections := 0
	var result := {}
	while cursor < data.size():
		sections += 1
		if sections > 64 or data.size() - cursor < 16:
			return _failure("Too many or incomplete native context sections.")
		var label := data.slice(cursor, cursor + 8).get_string_from_ascii()
		var length := data.decode_u32(cursor + 8)
		if data.decode_u32(cursor + 12) != 0 or length > data.size() - cursor - 16:
			return _failure("Invalid native context section bounds.")
		cursor += 16
		if label == "object  ":
			if not result.is_empty() or length < 8:
				return _failure("Duplicate or incomplete native context object.")
			var expanded := data.decode_u32(cursor)
			if expanded < 1 or expanded > MAX_BYTES:
				return _failure("Native context expanded size is outside its bounds.")
			result = {"ok": true, "expanded_bytes": expanded, "start": cursor + 4, "end": cursor + length, "thumbnail_bytes": base}
		cursor += length
	return result if not result.is_empty() else _failure("Missing native context object.")


static func parse_payload(data: PackedByteArray) -> Dictionary:
	if data.is_empty() or data.size() > MAX_BYTES:
		return _failure("Native context payload length is outside its bounds.")
	var reader := PayloadReader.new()
	reader.data = data
	var root: Variant = reader.read_value(0)
	if not reader.error.is_empty():
		return _failure(reader.error)
	if not root is Dictionary or root.get("__type__") != "CsxInstance" or reader.cursor != data.size():
		return _failure("Native context root was not consumed exactly.")
	return {"ok": true, "payload": root, "node_count": reader.nodes}


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


class PayloadReader extends RefCounted:
	var data := PackedByteArray()
	var cursor := 0
	var nodes := 0
	var error := ""

	func _available(count: int) -> bool:
		if count < 0 or count > data.size() - cursor:
			error = "Native context payload is truncated."
			return false
		return true

	func _u8() -> int:
		if not _available(1):
			return -1
		var result := int(data[cursor])
		cursor += 1
		return result

	func _u32() -> int:
		if not _available(4):
			return -1
		var result := data.decode_u32(cursor)
		cursor += 4
		return result

	func _string(limit: int) -> String:
		var units := _u32()
		if units < 0 or units > limit or not _available(units * 2):
			error = "Native context UTF-16 string length is outside its bounds."
			return ""
		var end := cursor + units * 2
		var index := cursor
		while index < end:
			var code := data.decode_u16(index)
			if code == 0 or (code >= 0xdc00 and code <= 0xdfff):
				error = "Native context contains a NUL or invalid UTF-16."
				return ""
			if code >= 0xd800 and code <= 0xdbff:
				if index + 2 >= end:
					error = "Truncated native context UTF-16 surrogate pair."
					return ""
				var low := data.decode_u16(index + 2)
				if low < 0xdc00 or low > 0xdfff:
					error = "Invalid native context UTF-16 surrogate pair."
					return ""
				index += 2
			index += 2
		var result := data.slice(cursor, end).get_string_from_utf16()
		cursor = end
		return result

	func read_value(depth: int) -> Variant:
		nodes += 1
		if nodes > MAX_NODES or depth > MAX_DEPTH:
			error = "Native context object exceeds its depth or node budget."
			return null
		var tag := _u8()
		match tag:
			0:
				var kind := _string(256)
				var size := _u32()
				if kind.is_empty() or size < 0 or size > mini(4096, MAX_NODES - nodes) or not error.is_empty():
					error = "Invalid native context class or field count."
					return null
				var fields := {}
				for index in range(size):
					var name := _string(256)
					if name.is_empty() or fields.has(name):
						error = "Empty or duplicate native context field."
						return null
					fields[name] = read_value(depth + 1)
					if not error.is_empty():
						return null
				if _u8() != 255:
					error = "Missing native context object terminator."
					return null
				return {"__type__": "CsxInstance", "class_name": kind, "fields": fields}
			2:
				var size := _u32()
				if size < 0 or size > mini(MAX_NODES - nodes, data.size() - cursor):
					error = "Invalid native context array count."
					return null
				var items := []
				for index in range(size):
					items.append(read_value(depth + 1))
					if not error.is_empty():
						return null
				return {"__type__": "Array", "items": items}
			4:
				if not _available(4):
					return null
				var value := data.decode_s32(cursor)
				cursor += 4
				return {"__type__": "Integer", "value": str(value)}
			5:
				if not _available(8):
					return null
				var value := data.decode_double(cursor)
				cursor += 8
				if not is_finite(value):
					error = "Native context real is not finite."
					return null
				return value
			6:
				return _string(65_536)
		error = "Unsupported native context tag %d." % tag
		return null
