extends SceneTree
const Archive = preload("res://scripts/noa_archive.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var plan: Array = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var payloads := {}
	var outcomes: Array = []
	for row: Dictionary in plan:
		var archive: Variant = payloads.get(row.archive)
		if archive == null:
			archive = Archive.new()
			var status: Dictionary = archive.inspect(row.archive)
			if not status.get("ok", false):
				printerr(status)
				quit(1)
				return
			payloads[row.archive] = archive
		var idx := -1
		for i: int in range(archive.entries.size()):
			if archive.entries[i].name == row.name:
				idx = i
				break
		if idx < 0:
			printerr("Member missing")
			quit(1)
			return
		var decoded: Dictionary = archive.read_entry(idx)
		if not decoded.ok:
			printerr(decoded)
			quit(1)
			return
		var encoded: PackedByteArray = decoded.data
		var sha := HashingContext.new()
		sha.start(HashingContext.HASH_SHA256)
		sha.update(encoded)
		var result: Dictionary = codec.call("decode_eri", encoded)
		if not result.ok:
			printerr(result)
			quit(1)
			return
		var f := FileAccess.open(row.port_pixels,FileAccess.WRITE)
		if f == null:
			quit(1)
			return
		f.store_buffer(result.data)
		f.close()
		outcomes.append({"case":row.case,"unpacked_sha256":sha.finish().hex_encode(),
			"width":result.width,"height":result.height})
	var handle := FileAccess.open(args[1],FileAccess.WRITE)
	handle.store_string(JSON.stringify(outcomes))
	handle.close()
	quit(0)
