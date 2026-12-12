extends SceneTree
const Preview = preload("res://scripts/mei_pcm_playback_preview.gd")
const EXPECTED_TAIL_PCM_SHA := "acac549ea8632563d55fa8b46797b79573b9a47218af0790f31b3962161e1280"
const OPENING_SHA := "9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137"


func _initialize() -> void:
	_run.call_deferred()


func _expect_phase(preview: Preview, phase: int, refill: bool, deadline_ms: int) -> bool:
	var limit := Time.get_ticks_msec() + deadline_ms
	while preview.phase != phase and preview.phase != Preview.Phase.FAILED and Time.get_ticks_msec() < limit:
		preview.tick(refill)
		await create_timer(0.001).timeout
	return preview.phase == phase


func _fail(error: String, preview: Preview) -> void:
	printerr(error, ": ", preview.fault)
	preview.close()
	quit(1)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.get_sha256(args[0]) != OPENING_SHA:
		printerr("Pass the read-only original opening.mei verified for initializer seeks.")
		quit(2)
		return
	var node := AudioStreamPlayer.new()
	root.add_child(node)
	var preview := Preview.new()
	var start_us := Time.get_ticks_usec()
	if not preview.open_loose_file(node, args[0], true):
		_fail("Native PCM preview did not open file", preview)
		return
	if not await _expect_phase(preview, Preview.Phase.PLAYING, true, 6000):
		_fail("Initial engine ring did not prime", preview)
		return
	var startup_us := Time.get_ticks_usec() - start_us
	var initial_epoch := preview.committed_epoch
	if preview.frames != 5556600 or preview.rate != 44100 or preview.channels != 2:
		_fail("Incorrect source clock/sample metadata", preview)
		return
	var begin_play := Time.get_ticks_usec()
	var drift: Array[float] = []
	while preview.sink.consumed_until < 24000 and Time.get_ticks_usec() - begin_play < 2_500_000:
		await create_timer(0.001).timeout
		preview.tick()
		drift.append(1000.0 * (preview.media_seconds() - float(Time.get_ticks_usec() - begin_play) / 1000000.0))
	if preview.sink.underruns != 0 or preview.sink.consumed_until < 24000:
		_fail("Unexpected underrun during the primed forward segment", preview)
		return
	if not await _expect_phase(preview, Preview.Phase.STARVED, false, 2500):
		_fail("Intentional starvation was not reported", preview)
		return
	if preview.sink.consumed_until != preview.sink.submitted_until or preview.sink.underruns <= 0:
		_fail("Intentional underrun contributed zero-fill time to real-sample clock", preview)
		return
	var induced_underruns := preview.sink.underruns
	if not await _expect_phase(preview, Preview.Phase.PLAYING, true, 2500) or preview.committed_epoch != initial_epoch:
		_fail("The same source epoch did not recover from retained starvation", preview)
		return
	preview.pause_application()
	var paused := preview.sink.consumed_until
	await create_timer(0.05).timeout
	preview.tick()
	if paused != preview.sink.consumed_until:
		_fail("Paused application advanced its source cursor", preview)
		return
	preview.resume_application()
	if not await _expect_phase(preview, Preview.Phase.PLAYING, true, 2500):
		_fail("Application resume could not recover the same PCM timeline", preview)
		return

	if not preview.request_seek(290000):
		_fail("Could not submit retiring stream seek", preview)
		return
	preview.tick()
	var tail_start := preview.frames - 26460
	if not preview.request_seek(tail_start):
		_fail("Could not supersede initial stream seek", preview)
		return
	var final_epoch := preview.epoch
	var witness := {"end": tail_start, "bad": false}
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	preview._on_pcm = func(observed_epoch: int, first: int, block: PackedByteArray) -> void:
		if observed_epoch != final_epoch or int(witness.end) != first:
			witness.bad = true
		@warning_ignore("integer_division")
		witness.end = first + block.size() / 4
		hash.update(block)
	if not await _expect_phase(preview, Preview.Phase.PLAYING, true, 5000) or preview.committed_epoch != final_epoch:
		_fail("Newest seek did not commit a new sample epoch", preview)
		return
	if not await _expect_phase(preview, Preview.Phase.ENDED, true, 5000):
		_fail("Final stream epoch did not reach exact end", preview)
		return
	if preview.sink.consumed_until != preview.frames or preview.sink.underruns != 0 or witness.bad or witness.end != preview.frames:
		_fail("END, stale seek or final tail sample bounds failed", preview)
		return
	var tail_digest := hash.finish().hex_encode()
	if tail_digest != EXPECTED_TAIL_PCM_SHA or FileAccess.get_sha256(args[0]) != OPENING_SHA:
		_fail("Tail interleaved bytes changed from the aggregate PCM witness, or source changed", preview)
		return
	drift.sort()
	var result := {
		"startup_usec": startup_us, "format_rate": preview.rate, "input_declared_frames": preview.frames,
		"tail_consumed_frames": preview.sink.consumed_until - tail_start,
		"tail_sha256_before_engine_ring": tail_digest,
		"intentionally_induced_and_recovered_underruns": induced_underruns,
		"healthy_dummy_cursor_vs_wall_ms": [drift.front(), drift[drift.size() >> 1], drift.back()],
	}
	preview.close()
	if node.stream != null:
		_fail("Close left the experimental stream installed", preview)
		return
	node.queue_free()
	await create_timer(0.1).timeout
	print(JSON.stringify(result))
	quit(0)
