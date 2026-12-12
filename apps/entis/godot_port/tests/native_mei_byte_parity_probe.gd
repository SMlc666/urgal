extends SceneTree
const Group = preload("res://scripts/mei_group_decoder.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not ClassDB.class_exists("YzkCodec"):
		printerr("Pass one unmodified MEI file with verified YzkCodec loaded")
		quit(2)
		return
	var before := FileAccess.get_sha256(args[0])
	var bytes := FileAccess.get_file_as_bytes(args[0])
	var decoder: Object = ClassDB.instantiate("YzkCodec")
	var result: Dictionary = decoder.call("decode_mei", bytes)
	if not result.get("ok", false) or not result.get("first_frame_decoded", false):
		printerr(result.get("error", "MEI initial frame unavailable"))
		quit(1)
		return
	var frames: Array = result.video_frame_info
	var reference: PackedByteArray = result.first_frame_reference_rgba
	var previous := 0
	var count := 1
	var pixels := HashingContext.new()
	var references := HashingContext.new()
	var audio := HashingContext.new()
	pixels.start(HashingContext.HASH_SHA256)
	references.start(HashingContext.HASH_SHA256)
	audio.start(HashingContext.HASH_SHA256)
	pixels.update(result.first_frame_rgba)
	references.update(reference)
	audio.update(result.audio_data)
	var anchors := 1
	while count < frames.size():
		var group := Group.new(previous, reference, 64 * 1024 * 1024)
		var outcome := group.step(decoder, bytes, frames, 0)
		if outcome != Group.READY:
			printerr("MEI group stopped at ", count, " ", group.error)
			quit(1)
			return
		for entry: Dictionary in group.frames:
			if int(entry.index) != count:
				printerr("unexpected presentation order at ", count)
				quit(1)
				return
			pixels.update(entry.rgba)
			count += 1
		previous = group.next_anchor_index
		reference = group.next_reference_rgba
		references.update(reference)
		anchors += 1
	if FileAccess.get_sha256(args[0]) != before:
		printerr("Original file changed")
		quit(1)
		return
	print(JSON.stringify({
		"input_sha256": before, "frames": count, "anchors": anchors,
		"video_rgba_sha256": pixels.finish().hex_encode(),
		"reference_rgba_sha256": references.finish().hex_encode(),
		"audio_pcm_sha256": audio.finish().hex_encode()
	}))
	quit(0)
