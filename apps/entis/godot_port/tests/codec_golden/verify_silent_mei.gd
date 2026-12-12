extends SceneTree
## Positive witness against hashes from the unmodified Win32 SDK's player.
const Group = preload("res://scripts/mei_group_decoder.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not ClassDB.class_exists("YzkCodec"):
		quit(2)
		return
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	if not expected is Array or expected.size() != 7:
		quit(2)
		return
	var data := FileAccess.get_file_as_bytes(args[0])
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var movie: Dictionary = codec.call("decode_mei", data)
	var first: Dictionary = codec.call("decode_mei_i_frame", data, 0, 1024)
	if not movie.get("ok", false) or not first.get("ok", false):
		printerr("Video-only MEI open failed: ", movie.get("error", first.get("error", "")))
		quit(1)
		return
	if not movie.first_frame_decoded or movie.has_audio or not movie.audio_data.is_empty() \
			or movie.channels != 0 or movie.sample_rate != 0 or movie.bits_per_sample != 0 \
			or movie.sample_count_per_channel != 0 or not movie.pcm_encoding.is_empty() \
			or movie.width != 64 or movie.height != 48 or movie.frame_count != 7 \
			or movie.video_frame_info.size() != 7 or movie.duration_ms != 350:
		printerr("Independent silent stream metadata is wrong")
		quit(1)
		return
	var exact := _matches(expected[0], first.rgba, first.reference_rgba)
	var frames: Array = movie.video_frame_info
	var previous := 0
	var reference: PackedByteArray = first.reference_rgba
	var count := 1
	while count < frames.size():
		var group := Group.new(previous, reference, 1024 * 1024)
		if group.step(codec, data, frames, 1024) != Group.READY:
			printerr("Silent movie stopped at ", count, ": ", group.error)
			quit(1)
			return
		for item: Dictionary in group.frames:
			if item.index != count:
				quit(1)
				return
			var ref: PackedByteArray = group.next_reference_rgba if count == group.next_anchor_index else item.rgba
			exact = _matches(expected[count], item.rgba, ref) and exact
			count += 1
		previous = group.next_anchor_index
		reference = group.next_reference_rgba
	print(JSON.stringify({"silent_frames": count, "exact_rgb_display_and_reference": exact}))
	quit(int(not exact or count != 7))


func _matches(expected: Dictionary, rgba: PackedByteArray, reference: PackedByteArray) -> bool:
	var equal: bool = _rgb_hash(rgba) == expected.display and _rgb_hash(reference) == expected.reference
	if not equal:
		printerr("Unequal RGB frame ", expected.index, ": ", _rgb_hash(rgba), " / ", _rgb_hash(reference))
	return equal


func _rgb_hash(rgba: PackedByteArray) -> String:
	if rgba.size() != 64 * 48 * 4:
		return ""
	var image := Image.create_from_data(64, 48, false, Image.FORMAT_RGBA8, rgba)
	image.convert(Image.FORMAT_RGB8)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(image.get_data())
	return hash.finish().hex_encode()
