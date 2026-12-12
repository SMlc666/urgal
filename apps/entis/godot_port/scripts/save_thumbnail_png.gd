extends RefCounted
## Bounded PNG framing for save previews; PNG decoding/CRC stays with Godot.

const PNG_SIGNATURE := [137, 80, 78, 71, 13, 10, 26, 10]
const MAX_CHUNKS := 4096


static func inspect(bytes: PackedByteArray, max_dimension: int, max_pixels: int) -> Dictionary:
	# The signature plus the entire IHDR chunk, including its CRC.
	if bytes.size() < 33 or bytes.slice(0, 8) != PackedByteArray(PNG_SIGNATURE):
		return _failure("缩略图不是有效 PNG 文件。")
	if _u32_be(bytes, 8) != 13 or _chunk_name(bytes, 8) != "IHDR":
		return _failure("PNG 缩略图缺少规范 IHDR 头。")
	var width := _u32_be(bytes, 16)
	var height := _u32_be(bytes, 20)
	if width <= 0 or height <= 0 or width > max_dimension or height > max_dimension or width > max_pixels / height:
		return _failure("PNG 缩略图声明尺寸超过限制 (%d x %d)。" % [width, height])

	var offset := 33
	var idat_seen := false
	var idat_ended := false
	# Read lengths/types only; do not copy or inflate chunk payloads.
	for _index in range(1, MAX_CHUNKS):
		if bytes.size() - offset < 12:
			return _failure("PNG 缩略图缺少完整数据块或结束块。")
		var size := _u32_be(bytes, offset)
		if size > bytes.size() - offset - 12:
			return _failure("PNG 缩略图数据块长度超出文件。")
		var kind := _chunk_name(bytes, offset)
		offset += size + 12
		match kind:
			"IHDR":
				return _failure("PNG 缩略图含多个 IHDR 头。")
			"IDAT":
				if idat_ended:
					return _failure("PNG 缩略图的 IDAT 块不连续。")
				idat_seen = true
			"IEND":
				if not idat_seen or size != 0 or offset != bytes.size():
					return _failure("PNG 缩略图缺少图像数据或结束块无效。")
				return {"ok": true, "data": bytes, "width": width, "height": height}
			_:
				if idat_seen:
					idat_ended = true
	return _failure("PNG 缩略图数据块数量超过限制。")


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _chunk_name(bytes: PackedByteArray, offset: int) -> String:
	return bytes.slice(offset + 4, offset + 8).get_string_from_ascii()


static func _u32_be(bytes: PackedByteArray, offset: int) -> int:
	return (int(bytes[offset]) << 24) | (int(bytes[offset + 1]) << 16) | (int(bytes[offset + 2]) << 8) | int(bytes[offset + 3])
