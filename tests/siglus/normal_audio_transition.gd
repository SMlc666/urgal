extends SceneTree
## Ordinary launcher and its real PCM sink. The test uses authored isolated
## calibration tones only; the native tests independently check READY overlap.

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")


func _initialize() -> void:
	call_deferred("_run")


func _key(down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ENTER
	event.physical_keycode = KEY_ENTER
	event.pressed = down
	root.push_input(event, true)


func _wait(engine: UrgalSiglusEngine, previous: int) -> int:
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(engine.core_host):
			return 0
		var data: Variant = JSON.parse_string(engine.core_host.call("observe_input_json"))
		if data is Dictionary and int(data.get("scope", 0)) == 1:
			var sequence := int(data.get("wait_sequence", 0))
			if sequence > previous:
				return sequence
	return 0


func _sample(engine: UrgalSiglusEngine, duration: int) -> Dictionary:
	var before := engine.get_runtime_status()
	var prior := int(before["software_audio_frames"])
	var last := prior
	var rows := 0
	var peak := 0.0
	var deadline := Time.get_ticks_msec() + duration
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var status := engine.get_runtime_status()
		var pushed := int(status["software_audio_frames"])
		if (engine.last_step_flags & UrgalSiglusEngine.AUDIO_ACTIVE) != 0:
			rows += 1
		if pushed > last:
			peak = maxf(peak, float(status["software_audio_peak"]))
		last = pushed
	var final := engine.get_runtime_status()
	return {
		"rows": rows,
		"added": last - prior,
		"consumed": int(final["software_audio_consumed_frames"]) - int(before["software_audio_consumed_frames"]),
		"peak": peak,
	}


func _audible(sample: Dictionary) -> bool:
	return int(sample.rows) > 0 and int(sample.added) > 0 and int(sample.consumed) > 0 and float(sample.peak) > 0.01


func _quiet(sample: Dictionary) -> bool:
	return int(sample.rows) == 0 and int(sample.added) == 0 and int(sample.consumed) == 0 and float(sample.peak) == 0.0


func _settled(engine: UrgalSiglusEngine) -> bool:
	# A queued fade and the host ring have independent clocks. Wait for the
	# observed quiescent state, not a guessed frame or forced mixer drain.
	var deadline := Time.get_ticks_msec() + 2500
	while Time.get_ticks_msec() < deadline:
		if _quiet(await _sample(engine, 180)):
			return true
	return false


func _case(game_root: String, save_root: String, mode: String) -> bool:
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.save_root = save_root
	var opened := launcher.boot_game_dir(game_root)
	var engine := launcher.active_engine as UrgalSiglusEngine
	if not bool(opened.get("ok", false)) or engine == null:
		printerr("ordinary audio boot failed: ", mode)
		launcher.stop_game()
		launcher.queue_free()
		return false
	await process_frame
	var retirement := RETIREMENT.new()
	var passed := retirement.watch(engine._audio_player)
	var current := await _wait(engine, 0)
	passed = current > 0 and passed
	var ready := mode.ends_with("-ready")
	if passed:
		var initial := await _sample(engine, 350)
		# Native READY overlap also asserts the very first PCM block is exact
		# silence. The normal launcher may have buffered one silent pause block.
		passed = _audible(initial) if mode == "se-fade" else (await _settled(engine))
		print("SIGLUS_AUDIO_TRANSITION mode=", mode, " phase=initial wait=", current, " sample=", initial)
		var phases := ["resume", "pause_fade", "resume_again", "stop_fade"] if ready else ["stop_fade"]
		for phase in phases:
			_key(true)
			_key(false)
			var next := await _wait(engine, current)
			if next == 0:
				passed = false
				break
			current = next
			var sample := await _sample(engine, 350)
			print("SIGLUS_AUDIO_TRANSITION mode=", mode, " phase=", phase, " wait=", current, " sample=", sample)
			passed = (_quiet(sample) if mode == "silent" else _audible(sample)) and passed
			if phase.contains("fade"):
				passed = (await _settled(engine)) and passed
	launcher.stop_game()
	var stopped := launcher.active_engine == null
	launcher.queue_free()
	var retired := await retirement.wait_for_all(self)
	return passed and stopped and retired


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	Engine.max_fps = 60
	var passed := true
	for mode in ["se-fade", "silent", "pcm-ready", "bgm-ready"]:
		passed = (await _case(args[0].path_join(mode), args[1].path_join(mode), mode)) and passed
	print("SIGLUS_NORMAL_AUDIO_TRANSITIONS=", "PASS" if passed else "FAIL")
	quit(0 if passed else 1)
