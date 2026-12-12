extends SceneTree
## Positive authored SDK fixture only. Checks all I/B/P display + references.
const Group = preload("res://scripts/mei_group_decoder.gd")

var _width: int
var _height: int
var _alpha: bool


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or not ClassDB.class_exists("YzkCodec"):
		quit(2)
		return
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	if not expected is Dictionary or expected.frames.size() != 7:
		quit(2)
		return
	_width = expected.width
	_height = expected.height
	_alpha = expected.get("alpha", false)
	var flags := int(args[2])
	var bytes := FileAccess.get_file_as_bytes(args[0])
	var codec: Object = ClassDB.instantiate("YzkCodec")
	var movie: Dictionary = codec.call("decode_mei", bytes)
	var first: Dictionary = codec.call("decode_mei_i_frame", bytes, 0, flags)
	if not movie.get("ok", false) or not first.get("ok", false):
		printerr("SDK DCT profile failed: ", movie.get("error", first.get("error", "")))
		quit(1)
		return
	if movie.width != _width or movie.height != _height or movie.frame_count != 7 \
			or movie.video_frame_info.size() != 7 or movie.duration_ms != 350 \
			or movie.get("has_audio", true) \
			or movie.get("video_has_alpha", false) != _alpha \
			or movie.first_frame_coefficient_count != expected.coefficients:
		printerr("Unexpected SDK DCT profile metadata")
		quit(1)
		return
	var frames: Array = movie.video_frame_info
	var exact := int(_match_frame(expected.frames[0], first.rgba, first.reference_rgba))
	var previous := 0
	var reference: PackedByteArray = first.reference_rgba
	var count := 1
	while count < frames.size():
		var group := Group.new(previous, reference, 1024 * 1024)
		if group.step(codec, bytes, frames, flags) != Group.READY:
			printerr("SDK movie stopped at ", count, ": ", group.error)
			quit(1)
			return
		for item: Dictionary in group.frames:
			if item.index != count:
				quit(1)
				return
			var ref: PackedByteArray = group.next_reference_rgba if count == group.next_anchor_index else item.rgba
			exact += int(_match_frame(expected.frames[count], item.rgba, ref))
			count += 1
		previous = group.next_anchor_index
		reference = group.next_reference_rgba
	print(JSON.stringify({"exact": exact, "frames": count, "width": _width, "height": _height, "flags": flags}))
	quit(int(exact != 7 or count != 7))


func _match_frame(expected: Dictionary, rgba: PackedByteArray, reference: PackedByteArray) -> bool:
	var rgb := _pixel_hash(rgba)
	var ref := _pixel_hash(reference)
	var equal: bool = rgb == expected.display and ref == expected.reference
	if not equal:
		printerr("Unequal pixel frame ", expected.index, ": ", rgb, " / ", ref)
	return equal


func _pixel_hash(rgba: PackedByteArray) -> String:
	if rgba.size() != _width * _height * 4:
		return ""
	var image := Image.create_from_data(_width, _height, false, Image.FORMAT_RGBA8, rgba)
	if not _alpha:
		image.convert(Image.FORMAT_RGB8)
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(image.get_data())
	return context.finish().hex_encode()
