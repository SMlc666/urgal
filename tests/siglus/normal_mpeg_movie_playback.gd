extends SceneTree
## Real ordinary launcher: authored MOV.PLAY_WAIT, then native KEYLIST WAIT.
## Both inputs are generated mathematically; no direct pulls or alternate VM entry.

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		push_error("Expected audible root, silent root, isolated saves root")
		quit(2)
		return
	Engine.max_fps = 60
	var audible_ok: bool = await _exercise(args[0], args[2].path_join("audible"), true)
	var silent_ok: bool = await _exercise(args[1], args[2].path_join("silent"), false)
	quit(0 if audible_ok and silent_ok else 1)


func _exercise(game: String, saves: String, audible: bool) -> bool:
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.save_root = saves
	var launched := launcher.boot_game_dir(game)
	var engine := launcher.active_engine as UrgalSiglusEngine
	var retirement := RETIREMENT.new()
	if not bool(launched.get("ok", false)) or engine == null:
		push_error("Ordinary movie launch failed: " + str(launched))
		launcher.queue_free()
		return false
	await process_frame
	if not retirement.watch(engine._audio_player):
		push_error("Ordinary movie audio generator not bound")
		launcher.stop_game()
		launcher.queue_free()
		return false

	var deadline := Time.get_ticks_msec() + 12000
	var green_seen := false
	var red_seen := false
	var active_rows := 0
	var peak := 0.0
	var reached := false
	while launcher.active_engine == engine and Time.get_ticks_msec() < deadline:
		await process_frame
		if launcher.active_engine != engine:
			break
		var color := engine.framebuffer.surface.image.get_pixel(80, 60)
		green_seen = green_seen or color.g > 0.25 and color.g - color.r > 0.2
		red_seen = red_seen or color.r > 0.5 and color.r - color.g > 0.2
		if (engine.last_step_flags & UrgalSiglusEngine.AUDIO_ACTIVE) != 0:
			active_rows += 1
		var status := engine.get_runtime_status()
		peak = maxf(peak, float(status["software_audio_peak"]))
		var input: Variant = JSON.parse_string(engine.core_host.call("observe_input_json"))
		if input is Dictionary and int(input.get("scope", 0)) == 1:
			reached = true
			break

	# Actual mixer drain and retired fade completion, not a fixed virtual delay.
	# A source which never advanced past its movie wait cannot pass this check.
	var drained := false
	var frames := 0
	var consumed := 0
	var inactive_deadline := Time.get_ticks_msec() + 2000
	if reached:
		while launcher.active_engine == engine and Time.get_ticks_msec() < inactive_deadline:
			await process_frame
			if launcher.active_engine != engine:
				break
			var status := engine.get_runtime_status()
			frames = int(status["software_audio_frames"])
			consumed = int(status["software_audio_consumed_frames"])
			if (engine.last_step_flags & UrgalSiglusEngine.AUDIO_ACTIVE) == 0 and consumed == frames:
				drained = true
				break

	var stable := false
	var image_closed := false
	if drained:
		var retained_frames := frames
		await create_timer(0.15).timeout
		if launcher.active_engine == engine:
			var status := engine.get_runtime_status()
			stable = (engine.last_step_flags & UrgalSiglusEngine.AUDIO_ACTIVE) == 0 \
				and int(status["software_audio_frames"]) == retained_frames
			var color := engine.framebuffer.surface.image.get_pixel(80, 60)
			image_closed = maxf(color.r, maxf(color.g, color.b)) < 0.1
	var audio_ok := active_rows > 0 and frames > 0 and peak > 0.01 if audible \
		else active_rows == 0 and frames == 0 and peak == 0.0
	launcher.stop_game()
	var stopped := launcher.active_engine == null
	launcher.queue_free()
	var retired := await retirement.wait_for_all(self)
	var ok := green_seen and red_seen and reached and drained and stable and image_closed \
		and audio_ok and stopped and retired
	print("SIGLUS_NORMAL_MPEG=", "PASS" if ok else "FAIL", " audible=", audible,
		" green=", green_seen, " red=", red_seen, " next_wait=", reached,
		" active_rows=", active_rows, " frames=", frames, " consumed=", consumed,
		" peak=", peak, " drained=", drained, " stable=", stable,
		" closed=", image_closed, " stopped=", stopped, " retired=", retired)
	return ok
