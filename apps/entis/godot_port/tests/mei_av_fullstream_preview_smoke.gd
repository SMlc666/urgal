extends SceneTree
const Preview = preload("res://scripts/mei_av_playback_preview.gd")
const OPENING_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"
const PCM_SHA := "0e0bc10e259ce7f2dd36385506240438b88291ea56f95681b7a9855446094c8b"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.get_sha256(args[0]) != OPENING_SHA:
		quit(2)
		return
	var display := TextureRect.new()
	var player := AudioStreamPlayer.new()
	root.add_child(display)
	root.add_child(player)
	var preview := Preview.new()
	if not preview.open(display, player, args[0], true):
		printerr(preview.fault)
		quit(1)
		return
	var stats := {"expected_next_frame": 0, "bad": false}
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	preview.audio._on_pcm = func(epoch: int, first: int, pcm: PackedByteArray) -> void:
		if epoch != 1 or first != int(stats.expected_next_frame):
			stats.bad = true
		@warning_ignore("integer_division")
		stats.expected_next_frame = first + pcm.size() / 4
		digest.update(pcm)
	var begin := Time.get_ticks_usec()
	var started := 0
	var previous_frame := -1
	var visible_changes := 0
	var sample_lag: Array[float] = []
	var times: Array[int] = []
	while preview.state not in [Preview.State.FAILED, Preview.State.ENDED] and Time.get_ticks_usec() - begin < 150_000_000:
		await create_timer(0.001).timeout
		var tick := Time.get_ticks_usec()
		preview.tick()
		if preview.state != Preview.State.PLAYING:
			continue
		if started == 0:
			started = Time.get_ticks_usec()
		if preview.displayed < previous_frame:
			stats.bad = true
		if preview.displayed > previous_frame:
			visible_changes += 1
			previous_frame = preview.displayed
		times.append(Time.get_ticks_usec() - tick)
		var frame_pts := float(preview.displayed) * float(preview.declared_msec) / float(preview.frames_declared)
		sample_lag.append(preview.audio.media_seconds() * 1000.0 - frame_pts)
	var sha := digest.finish().hex_encode()
	if preview.state != Preview.State.ENDED or preview.displayed != 2519 or stats.bad or stats.expected_next_frame != 5556600 or preview.audio.sink.consumed_until != 5556600 or sha != PCM_SHA:
		printerr("Full preview did not consume continuous exact PCM and stored video to EOF: ", preview.fault, " ", preview.state, " ", preview.displayed, " ", preview.audio.sink.consumed_until, " ", sha, " ", stats)
		preview.close()
		quit(1)
		return
	times.sort()
	sample_lag.sort()
	var result := {
		"PCM_sha256": sha, "declared_samples": 5556600, "headless_display_changes": visible_changes,
		"startup_ms": (started - begin) / 1000.0, "wall_elapsed_ms": (Time.get_ticks_usec() - started) / 1000.0,
		"underruns_before_eof": preview.audio.sink.underruns, "source_av_lag_ms_min_median_p95_max":
			[sample_lag.front(), sample_lag[sample_lag.size() >> 1], sample_lag[(sample_lag.size()*95-1) / 100], sample_lag.back()],
		"headless_main_tick_us_p95_max": [times[(times.size()*95-1) / 100], times.back()]
	}
	preview.close()
	player.queue_free()
	display.queue_free()
	await create_timer(0.1).timeout
	print(JSON.stringify(result))
	quit(0)
