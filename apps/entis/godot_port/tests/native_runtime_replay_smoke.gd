extends "res://tests/native_modal_focus_smoke.gd"

# Drive the real AdvPlayer through the same frame entry used by _process.
# Record input ticks on one run, then apply exactly those ticks to a fresh
# runtime. The Windows executable is not involved in this regression.
const TICK_US := 16_667
const MAX_PHASE_TICKS := 420
const TRACE_LIMIT := 4096

var tick := 0
var input_ticks: Array[int] = []
var replaying := false


func _run() -> void:
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if not _expect(not game.is_empty(), "An original game directory is required"):
		_finish()
		return
	Engine.max_fps = 150
	var first: Variant = await _record(game)
	if errors.is_empty():
		replaying = true
		Engine.max_fps = 90
		var second: Variant = await _record(game)
		if errors.is_empty():
			var first_bytes := JSON.stringify(first)
			var second_bytes := JSON.stringify(second)
			_expect(first_bytes == second_bytes, _describe_divergence(first, second))
			if errors.is_empty():
				print("PASS real runtime command replay ticks=", input_ticks,
					" events=", first["events"].size(), " sha256=", first_bytes.sha256_text())
	_finish()


func _record(game: String) -> Variant:
	player = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = game
	player.start_in_title = false
	player.start_scenario = "00_Z000"
	save_dir = TestSupport.configure_player_saves(player, "native_runtime_replay")
	root.add_child(player)
	player.set_process(false)
	if not await _wait(func() -> bool:
		return player.is_initialized and player.vm != null and TestSupport.uses_isolated_saves(player.host, save_dir), 120):
		_expect(false, "Game did not initialize with isolated saves")
		await _teardown()
		return null

	tick = 0
	player.runtime_kernel.enable_trace(TRACE_LIMIT)
	var ok := await _at_input(0, _story_ready, "Story Config")
	if ok:
		ok = _expect(_activate(_find("ID_CONFIG")), "Open the authored Config")
	if ok:
		ok = await _at_input(1, func() -> bool:
			return _stack(CONFIG) and _is_interactive(_button(_find("ID_VOICE_DETAILS"))),
			"Voice Details launcher")
	if ok:
		ok = _expect(_activate(_find("ID_VOICE_DETAILS")), "Open the authored nested popup")
	if ok:
		ok = await _at_input(2, func() -> bool:
			var page := _find("ID_PAGE_VOICE_DETAILS", true)
			return _stack(DETAILS) and page != null and page.transparency == 0,
			"Escape from Voice Details")
	if ok:
		_tap(KEY_ESCAPE)
		# Let the authored close transition finish before the next input.
		var min_tick := tick + 30
		ok = await _at_input(3, func() -> bool:
			return (tick >= min_tick and not _stack(DETAILS) and _stack(CONFIG)
				and _is_interactive(_button(_find("ID_VOICE_DETAILS")))),
			"Escape from Config")
	if ok:
		_tap(KEY_ESCAPE)
		ok = await _at_input(4, _story_ready, "Advance after restored Story ownership")
	if ok:
		var before: int = player.host.message_reveal_revision
		player._advance_line()
		for i in range(60):
			await _step_clock()
		_expect(_story_ready() and player.host.message_reveal_revision > before,
			"The authored advance must reveal new text and return to an input wait")

	var trace: Dictionary = player.runtime_kernel.trace_snapshot()
	_expect(trace.get("omitted", -1) == 0, "A truncated trace is not evidence of deterministic replay")
	var encoded := JSON.stringify(trace)
	_expect(encoded.length() > 256 and encoded.contains("ID_VOICE_DETAILS")
		and encoded.contains("ID_CONFIG"), "Production trace must contain both authored inputs")
	var audio_refs := _capture_audio_refs()
	_expect(not audio_refs.is_empty(), "Real opening must cover an audio resource in teardown")
	await _teardown()
	# AudioServer retires stopped playback on its own mix cycle. Quitting
	# on the same frame can leave a WAV/playback pair in the Dummy mixer.
	# Assert that the resources actually retire, rather than ignoring it.
	for frame in range(90):
		if not _has_live_audio_refs(audio_refs):
			break
		await process_frame
	_expect(not _has_live_audio_refs(audio_refs), "Stopped test audio was not released after session teardown")
	return trace


func _capture_audio_refs() -> Array[WeakRef]:
	var refs: Array[WeakRef] = []
	for node in player.find_children("*", "AudioStreamPlayer", true, false):
		var audio := node as AudioStreamPlayer
		if audio.stream != null:
			refs.append(weakref(audio.stream))
		if audio.has_stream_playback():
			refs.append(weakref(audio.get_stream_playback()))
	return refs


func _has_live_audio_refs(refs: Array[WeakRef]) -> bool:
	for ref in refs:
		if ref.get_ref() != null:
			return true
	return false

func _at_input(index: int, ready: Callable, label: String) -> bool:
	if replaying:
		while tick < input_ticks[index]:
			await _step_clock()
		return _expect(tick == input_ticks[index] and ready.call(),
			"Replay diverged before %s at tick %d" % [label, tick])
	for step in range(MAX_PHASE_TICKS):
		if ready.call():
			input_ticks.append(tick)
			return true
		await _step_clock()
	return _expect(false, "Never reached %s; %s" % [label, _describe_state()])


func _step_clock() -> void:
	tick += 1
	player.run_runtime_frame(float(TICK_US) / 1_000_000.0, tick * TICK_US)
	await process_frame


func _describe_divergence(first: Variant, second: Variant) -> String:
	var a: Variant = first.get("events", []) if first is Dictionary else first
	var b: Variant = second.get("events", []) if second is Dictionary else second
	if a is Array and b is Array:
		for index in range(mini(a.size(), b.size())):
			if JSON.stringify(a[index]) != JSON.stringify(b[index]):
				return "First different trace event #%d: %s != %s" % [index, str(a[index]), str(b[index])]
		return "Trace sizes/header differ (%d vs %d)" % [a.size(), b.size()]
	return "Production trace shapes differ"


func _finish() -> void:
	for error in errors:
		printerr("FAIL ", error)
	quit(1 if not errors.is_empty() else 0)
