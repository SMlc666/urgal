extends SceneTree
## Run in an asset-free temp project with the candidate codec extension loaded.
## Read the unmodified private movie and independent metadata only.

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not ClassDB.class_exists("YzkCodec"):
		printerr("Pass unmodified opening.mei and the official intra hash manifest")
		quit(2)
		return
	var witness := FileAccess.open(args[1], FileAccess.READ)
	var original_hash := FileAccess.get_sha256(args[0])
	if witness == null or original_hash != "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137":
		printerr("Input is not the original movie for this witness")
		quit(2)
		return
	var bytes := FileAccess.get_file_as_bytes(args[0])
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var pixel_matches := 0
	var reference_matches := 0
	var count := 0
	var last := -1
	while not witness.eof_reached():
		var line := witness.get_line()
		if line.is_empty():
			continue
		var expected: Variant = JSON.parse_string(line)
		if not expected is Dictionary or expected.get("kind") != "I" or int(expected.get("index", -1)) <= last:
			printerr("Unexpected intra oracle evidence")
			quit(2)
			return
		last = int(expected.index)
		var frame: Dictionary = codec.call("decode_mei_i_frame", bytes, last, 0x0400)
		if not frame.get("ok", false) or frame.width != 800 or frame.height != 600:
			printerr("Candidate could not decode an intra frame: ", last)
			quit(1)
			return
		var display := _rgb_sha(frame.rgba)
		var reference := _rgb_sha(frame.reference_rgba)
		pixel_matches += int(display == expected.display_rgb_sha256)
		reference_matches += int(reference == expected.reference_rgb_sha256)
		print(JSON.stringify({"index": last, "display_exact": display == expected.display_rgb_sha256,
			"reference_exact": reference == expected.reference_rgb_sha256,
			"display_rgb_sha256": display, "reference_rgb_sha256": reference}))
		count += 1
	if count != 582 or last != 2519 or original_hash != FileAccess.get_sha256(args[0]):
		printerr("Incomplete oracle input or changed original movie")
		quit(2)
		return
	print(JSON.stringify({"frames": count, "display_exact": pixel_matches, "reference_exact": reference_matches}))
	quit(int(pixel_matches != count or reference_matches != count))

func _rgb_sha(rgba: PackedByteArray) -> String:
	if rgba.size() != 800 * 600 * 4:
		return ""
	var frame := Image.create_from_data(800, 600, false, Image.FORMAT_RGBA8, rgba)
	frame.convert(Image.FORMAT_RGB8)
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	sha.update(frame.get_data())
	return sha.finish().hex_encode()
