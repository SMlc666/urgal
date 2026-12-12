# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree
## Run against a valid loose opening.mei (PCM16 I/P/B); input is read-only.

func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, reason: String) -> bool:
	if not ok:
		printerr("FAIL media budget: ", reason)
		quit(1)
	return ok


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not _check(args.size() in [1, 3, 4] and ClassDB.class_exists("YzkCodec"), "pass a valid opening.mei [valid_lossless.eri valid.mio [valid_sdk_dct.eri]]; native extension required"):
		return
	var path := args[0]
	var length := FileAccess.get_size(path)
	if not _check(length > 0, "fixture exists"):
		return
	var monitor: Object = ClassDB.instantiate("YzkCodec")
	var first: Object = ClassDB.instantiate("YzkCodec")
	var second: Object = ClassDB.instantiate("YzkCodec")
	var third: Object = ClassDB.instantiate("YzkCodec")
	var baseline: Dictionary = monitor.call("get_process_media_budget")
	var media_bytes: Array[PackedByteArray] = []
	var reference: Array[PackedByteArray] = []
	var media_methods: Array[String] = ["decode_eri", "decode_mio", "decode_eri"]
	if args.size() >= 3:
		for i in range(1, args.size()):
			var payload := FileAccess.get_file_as_bytes(args[i])
			var codec_method := media_methods[i - 1]
			var valid: Dictionary = monitor.call(codec_method, payload)
			if not _check(valid.get("ok", false), "valid still media reference: %s" % valid.get("error", "")):
				return
			media_bytes.append(payload)
			reference.append(valid["data"])
	var first_generation := int(first.call("queue_mei_open", path, false))
	var second_generation := int(second.call("queue_mei_open", path, false))
	if not _check(first_generation > 0 and second_generation > 0, "two independent valid opens admitted"):
		return
	if not _check(int(third.call("queue_mei_open", path, false)) == 0, "third valid open must backpressure"):
		return
	var full: Dictionary = monitor.call("get_process_media_budget")
	if not _check(full["reserved_bytes"] == full["limit_bytes"] and full["refusals"] > baseline["refusals"], "process limit must be shared"):
		return
	for i in media_bytes.size():
		var codec_method := media_methods[i]
		var refused: Dictionary = monitor.call(codec_method, media_bytes[i])
		if not _check(not refused.get("ok", false) and str(refused.get("error", "")).contains("Process media"),
			"a valid still payload must be gated by concurrent movie admissions"):
			return
	second.call("cancel_mei_background", true)
	second = null
	for i in media_bytes.size():
		var codec_method := media_methods[i]
		var decoded: Dictionary = monitor.call(codec_method, media_bytes[i])
		if not _check(decoded.get("ok", false) and decoded.get("data") == reference[i],
			"valid still media resumes byte-identically after worker reap"):
			return
	var opened := await _poll(first, "poll_mei_open", first_generation)
	if not _check(opened.get("status", -1) == 1, "valid open must publish: %s" % opened.get("error", "timeout")):
		return
	var movie: Dictionary = opened["decoded"]
	var open_usage: Dictionary = monitor.call("get_process_media_budget")
	if not _check(open_usage["source_bytes"] == baseline["source_bytes"] + length and open_usage["frame_bytes"] > 0,
		"prepared source/initial frames accounted after worker publication"):
		return

	var audio: Dictionary = first.call("create_prepared_pcm_reader")
	if not _check(audio.get("ok", false), "shared PCM reader admitted: %s" % audio.get("error", "")):
		return
	var reader: Object = audio["reader"]
	var stream := await _poll(reader, "poll", int(audio["request"]), "pending")
	if not _check(stream.get("status", "") == "opened", "valid prepared PCM stream opens"):
		return
	var pcm_usage: Dictionary = monitor.call("get_process_media_budget")
	if not _check(pcm_usage["source_bytes"] == open_usage["source_bytes"] and pcm_usage["pcm_bytes"] > open_usage["pcm_bytes"],
		"PCM shares encoded source but has independent scratch/transport"):
		return
	var read := int(reader.call("queue_read", 1, 0, false, 64))
	var packet := await _poll(reader, "poll", read, "pending")
	if not _check(packet.get("status", "") in ["samples", "progress"], "shared reader runs a valid chunk"):
		return

	var group := int(first.call("queue_mei_background", PackedByteArray(), 0, movie["first_frame_reference_rgba"],
		0, false, 64 << 20, 0))
	var batch := await _poll(first, "poll_mei_background", group)
	if not _check(batch.get("status", -1) == 1, "valid frame group admitted while PCM is live: %s" % batch.get("error", "")):
		return
	var playback_usage: Dictionary = monitor.call("get_process_media_budget")
	if not _check(playback_usage["source_bytes"] == open_usage["source_bytes"] and playback_usage["frame_bytes"] > open_usage["frame_bytes"],
		"one encoded source; independently owned published frames"):
		return
	batch = {}
	movie = {}
	opened = {}
	packet = {}
	first = null
	await process_frame
	if not _check(monitor.call("get_process_media_budget")["source_bytes"] == open_usage["source_bytes"],
		"sound retains encoded bytes after video owner closes"):
		return
	reader.call("cancel")
	reader = null
	audio = {}
	await process_frame
	if not _check(monitor.call("get_process_media_budget")["reserved_bytes"] == baseline["reserved_bytes"],
		"source, PCM, and frames returned to baseline after final owner: %s" % monitor.call("get_process_media_budget")):
		return
	print("PASS process media budget: open=%s pcm=%s concurrent playback=%s" % [open_usage, pcm_usage, playback_usage])
	quit(0)


func _poll(codec: Object, method: StringName, request: int, pending: Variant = 2) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 30000
	while request > 0 and Time.get_ticks_msec() < deadline:
		var result: Dictionary = codec.call(method, request)
		if result.get("status", pending) != pending:
			return result
		await create_timer(0.001).timeout
	return {}
