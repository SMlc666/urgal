extends SceneTree
const Preview = preload("res://scripts/mei_av_playback_preview.gd")
const OPENING_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"


func _initialize() -> void:
	_run.call_deferred()


func _until_state(preview: Preview, state: int, deadline_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + deadline_ms
	while preview.state != state and preview.state != Preview.State.FAILED and Time.get_ticks_msec() < deadline:
		preview.tick()
		await create_timer(0.001).timeout
	return preview.state == state


func _fail(preview: Preview, message: String) -> void:
	printerr(message, ": ", preview.fault, " / ", preview.audio.fault, " state=", preview.state)
	preview.close()
	quit(1)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.get_sha256(args[0]) != OPENING_SHA:
		quit(2)
		return
	var display := TextureRect.new()
	var speaker := AudioStreamPlayer.new()
	root.add_child(display)
	root.add_child(speaker)
	var preview := Preview.new()
	var begin := Time.get_ticks_usec()
	if not preview.open(display, speaker, args[0], true) or not await _until_state(preview, Preview.State.PLAYING, 6000):
		_fail(preview, "Shared primary preview failed to start")
		return
	var startup := Time.get_ticks_usec() - begin
	if preview.displayed != 0 or display.texture == null or display.texture.get_width() != 800 or display.texture.get_height() != 600:
		_fail(preview, "First frame did not publish with primed audio")
		return
	var clock_delta: Array[float] = []
	var publish_tick_p95: Array[int] = []
	var end := Time.get_ticks_msec() + 900
	while Time.get_ticks_msec() < end:
		await create_timer(0.001).timeout
		var tick := Time.get_ticks_usec()
		preview.tick()
		publish_tick_p95.append(Time.get_ticks_usec() - tick)
		var displayed_pts := float(preview.displayed) * float(preview.declared_msec) / float(preview.frames_declared)
		clock_delta.append(preview.audio.media_seconds() * 1000.0 - displayed_pts)
	if preview.displayed < 12 or preview.audio.sink.underruns != 0 or preview.state != Preview.State.PLAYING:
		_fail(preview, "Preview did not stay active through initial movie frames")
		return
	var pause_frame := preview.displayed
	var pause_sample := preview.audio.sink.consumed_until
	preview.pause_application()
	await create_timer(0.06).timeout
	preview.tick()
	if pause_frame != preview.displayed or pause_sample != preview.audio.sink.consumed_until:
		_fail(preview, "Application pause advanced the A/V cursor")
		return
	preview.resume_application()
	if not preview.request_seek(321):
		_fail(preview, "First A/V seek was not accepted")
		return
	preview.tick()
	var newest_frame := 2510
	if not preview.request_seek(newest_frame):
		_fail(preview, "Second A/V seek did not supersede the first")
		return
	var epoch := preview.audio.epoch
	var seen_old_target := false
	var seek_deadline := Time.get_ticks_msec() + 5000
	while preview.state == Preview.State.SEEKING and Time.get_ticks_msec() < seek_deadline:
		preview.tick()
		seen_old_target = seen_old_target or preview.displayed == 321
		await create_timer(0.001).timeout
	if seen_old_target or preview.state != Preview.State.PLAYING or preview.displayed != newest_frame or preview.audio.committed_epoch != epoch:
		_fail(preview, "A/V seek did not commit both media at the same new epoch")
		return
	@warning_ignore("integer_division")
	var exact_seek_sample := ((newest_frame * preview.declared_msec) / preview.frames_declared) * preview.audio.rate / 1000
	if preview.audio.sink.first_sample != exact_seek_sample:
		_fail(preview, "Opt-in seek primed audio at an inconsistent sample")
		return
	if not await _until_state(preview, Preview.State.ENDED, 5000):
		_fail(preview, "Both streams failed to reach EOS")
		return
	if preview.displayed != 2519 or preview.audio.sink.consumed_until != 5556600 or preview.audio.sink.underruns != 0:
		_fail(preview, "The native option conflated final stored picture or declared PCM EOS")
		return
	var actual_samples := preview.frames_stored
	var actual_pcm_frames := preview.audio.sink.consumed_until - exact_seek_sample
	var total_reservation := preview.audio.decoder_reserved_bytes
	var shared_encoded_bytes := preview.shared_encoded_bytes
	preview.close()
	if display.texture != null or speaker.stream != null:
		_fail(preview, "Closing A/V preview retained displayed media")
		return
	display.queue_free()
	speaker.queue_free()
	await create_timer(0.1).timeout
	clock_delta.sort()
	publish_tick_p95.sort()
	print(JSON.stringify({
		"shared_encoded_bytes": shared_encoded_bytes,
		"shared_audio_decoder_reservation_bytes": total_reservation,
		"headless_initial_start_us": startup,
		"healthy_av_source_delta_ms": [clock_delta.front(), clock_delta[clock_delta.size() >> 1], clock_delta.back()],
		"healthy_preview_tick_p95_us": publish_tick_p95[(publish_tick_p95.size() * 95 - 1) / 100],
		"physical_video_records": actual_samples,
		"seek_tail_pcm_frames": actual_pcm_frames,
	}))
	quit()
