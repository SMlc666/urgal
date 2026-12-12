extends SceneTree
const Group = preload("res://scripts/mei_group_decoder.gd")

func _initialize() -> void:
	_run.call_deferred()

const MAX_GROUP := 64 * 1024 * 1024


func _await_result(decoder: Object, generation: int) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		var result: Dictionary = decoder.call("poll_mei_background", generation)
		if result.status != Group.PENDING:
			return result
		await create_timer(0.001).timeout
	return {"status": Group.ERROR, "error": "deadline waiting for background MEI"}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not ClassDB.class_exists("YzkCodec"):
		printerr("Pass one unmodified MEI file with verified YzkCodec loaded")
		quit(2)
		return
	var before := FileAccess.get_sha256(args[0])
	var bytes := FileAccess.get_file_as_bytes(args[0])
	var decoder: Object = ClassDB.instantiate("YzkCodec")
	if decoder == null or not decoder.has_method("queue_mei_background"):
		printerr("Background MEI support unavailable")
		quit(2)
		return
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
	var max_poll_usec := 0
	var retained: int = (result.audio_data as PackedByteArray).size() * 2 + reference.size() * 5
	while count < frames.size():
		var request: int = decoder.call("queue_mei_background", bytes, previous, reference, 0, false, MAX_GROUP, retained)
		if request <= 0:
			printerr("MEI worker did not accept group at ", count, " code ", request)
			quit(1)
			return
		var start := Time.get_ticks_usec()
		var group: Dictionary = decoder.call("poll_mei_background", request)
		max_poll_usec = maxi(max_poll_usec, Time.get_ticks_usec() - start)
		if group.status == Group.PENDING:
			group = await _await_result(decoder, request)
		if group.status != Group.READY:
			printerr("MEI group stopped at ", count, " ", group.get("error", "unknown"))
			quit(1)
			return
		for entry: Dictionary in group.frames:
			if int(entry.index) != count:
				printerr("unexpected presentation order at ", count)
				quit(1)
				return
			pixels.update(entry.rgba)
			count += 1
		previous = group.anchor_index
		reference = group.anchor_rgba
		references.update(reference)
		anchors += 1
	var eof: int = decoder.call("queue_mei_background", bytes, previous, reference, 0, false, MAX_GROUP, retained)
	if eof <= 0 or (await _await_result(decoder, eof)).status != Group.END_OF_STREAM:
		printerr("MEI worker did not report the stored-frame EOF")
		quit(1)
		return
	var seek_script = preload("res://scripts/mei_seek_decoder.gd")
	for flags in [0, 0x0400, 0x0800, 0x0c00]:
		var target := 4 # B-frame selection requires both independent anchors
		if frames.size() <= target or frames[target].get("picture_type", "") != "B":
			printerr("Pass a known original stream with a B-frame at index 4")
			quit(2)
			return
		var expected = seek_script.new(target, int(result.width), int(result.height), MAX_GROUP)
		if expected.step(decoder, bytes, frames, flags) != Group.READY:
			printerr("Synchronous scalar seek could not reach target")
			quit(1)
			return
		var old_generation: int = decoder.call("queue_mei_background", bytes, target, PackedByteArray(), flags, true, MAX_GROUP, retained)
		decoder.call("cancel_mei_background", true)
		if old_generation <= 0 or not decoder.call("mei_background_idle") or decoder.call("poll_mei_background", old_generation).status != Group.PENDING:
			printerr("Canceled generation survived seek invalidation")
			quit(1)
			return
		var seek: int = decoder.call("queue_mei_background", bytes, target, PackedByteArray(), flags, true, MAX_GROUP, retained)
		var actual := await _await_result(decoder, seek)
		if seek <= old_generation or actual.status != Group.READY or actual.anchor_index != expected.anchor_index or actual.anchor_rgba != expected.anchor_rgba or actual.frames.pop_front() != expected.selected or actual.frames != expected.queue:
			printerr("Background B-frame seek differed for flag ", flags)
			quit(1)
			return
	if FileAccess.get_sha256(args[0]) != before:
		printerr("Original file changed")
		quit(1)
		return
	print(JSON.stringify({
		"input_sha256": before, "frames": count, "anchors": anchors,
		"initial_poll_max_usec": max_poll_usec, "seek_decode_flags_verified": 4,
		"video_rgba_sha256": pixels.finish().hex_encode(),
		"reference_rgba_sha256": references.finish().hex_encode(),
		"audio_pcm_sha256": audio.finish().hex_encode()
	}))
	quit(0)
