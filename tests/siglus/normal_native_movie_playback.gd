extends SceneTree
## Real ordinary launcher: authored MOV.PLAY_WAIT, then native KEYLIST WAIT.
## Both inputs are generated mathematically; no direct pulls or alternate VM entry.

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var require_vulkan := args.size() > 0 and args[0] == "--require-vulkan"
	if require_vulkan:
		args.remove_at(0)
	if args.size() < 3 or (args.size() - 3) % 3 != 0:
		push_error("Expected audible root, silent root, isolated saves root and optional audible case triples")
		quit(2)
		return
	Engine.max_fps = 60
	var ok: bool = await _exercise(args[0], args[2].path_join("audible"), true, 1, 1, require_vulkan)
	var silent_ok: bool = await _exercise(args[1], args[2].path_join("silent"), false, 0, 1, require_vulkan)
	ok = silent_ok and ok
	for index in range(3, args.size(), 3):
		var minimum_frames := int(args[index + 1])
		var cycles := int(args[index + 2])
		if minimum_frames < 1 or cycles < 1:
			push_error("Audible extra cases require positive frame and cycle minima")
			quit(2)
			return
		var case_ok: bool = await _exercise(args[index], args[2].path_join("extra_%d" % index), true, minimum_frames, cycles, require_vulkan)
		ok = case_ok and ok
	quit(0 if ok else 1)


# Observe only the normal native frame flags and the actual renderer's receipt;
# headless CPU controls remain separate from Vulkan no-fallback acceptance.
func _observe_render(engine: UrgalSiglusEngine, witness: Dictionary) -> void:
	var flags := engine.last_step_flags
	if flags < 0:
		witness["failed"] = true
		return
	if (flags & (UrgalSiglusEngine.FRAME_DIRTY | UrgalSiglusEngine.IR_DIRTY)) == 0:
		return
	var index := int(engine.core_host.call("get_frame_index"))
	if index == int(witness["last_index"]):
		return
	witness["last_index"] = index
	if (flags & UrgalSiglusEngine.FRAME_DIRTY) != 0:
		witness["cpu"] += 1
	if (flags & UrgalSiglusEngine.IR_DIRTY) != 0:
		witness["ir"] += 1
		if engine.renderer.get_last_execution_backend() == "rd_vulkan":
			witness["gpu"] += 1
		else:
			witness["failed"] = true


func _exercise(game: String, saves: String, audible: bool,
		minimum_frames: int, expected_cycles: int, require_vulkan: bool) -> bool:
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
	var mode := engine.resolved_render_mode
	var mode_ok := not require_vulkan or (
		mode == UrgalSiglusEngine.RENDER_MODE_RENDER_IR
		and engine.render_backend_reason == "vulkan_rd_compute_ready")
	var render_witness := {"last_index": -1, "gpu": 0, "cpu": 0, "ir": 0, "failed": false}
	await process_frame
	if launcher.active_engine == engine:
		_observe_render(engine, render_witness)
	if not retirement.watch(engine._audio_player):
		push_error("Ordinary movie audio generator not bound")
		launcher.stop_game()
		launcher.queue_free()
		return false

	var deadline := Time.get_ticks_msec() + 12000
	var green_seen := false
	var red_seen := false
	var completed_cycles := 0
	var last_color := 0
	var active_rows := 0
	var peak := 0.0
	var reached := false
	while launcher.active_engine == engine and Time.get_ticks_msec() < deadline:
		await process_frame
		if launcher.active_engine != engine:
			break
		_observe_render(engine, render_witness)
		var color := engine.framebuffer.surface.image.get_pixel(80, 60)
		var is_green := color.g > 0.25 and color.g - color.r > 0.2
		var is_red := color.r > 0.5 and color.r - color.g > 0.2
		green_seen = green_seen or is_green
		red_seen = red_seen or is_red
		if is_green:
			last_color = 1
		elif is_red:
			if last_color == 1:
				completed_cycles += 1
			last_color = 2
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
			_observe_render(engine, render_witness)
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
			_observe_render(engine, render_witness)
			var status := engine.get_runtime_status()
			stable = (engine.last_step_flags & UrgalSiglusEngine.AUDIO_ACTIVE) == 0 \
				and int(status["software_audio_frames"]) == retained_frames
			var color := engine.framebuffer.surface.image.get_pixel(80, 60)
			image_closed = maxf(color.r, maxf(color.g, color.b)) < 0.1
	var audio_ok := active_rows > 0 and frames >= minimum_frames and peak > 0.01 if audible \
		else active_rows == 0 and frames == 0 and peak == 0.0
	var render_ok: bool = not bool(render_witness["failed"]) and mode_ok and (
		not require_vulkan or (int(render_witness["gpu"]) > 0
			and int(render_witness["gpu"]) == int(render_witness["ir"])
			and int(render_witness["cpu"]) == 0))
	launcher.stop_game()
	var stopped := launcher.active_engine == null
	launcher.queue_free()
	var retired := await retirement.wait_for_all(self)
	var ok: bool = green_seen and red_seen and completed_cycles == expected_cycles \
		and reached and drained and stable and image_closed and audio_ok and stopped and retired and render_ok
	print("SIGLUS_NORMAL_MOVIE=", "PASS" if ok else "FAIL", " case=", game.get_file(),
		" audible=", audible, " cycles=", completed_cycles, "/", expected_cycles,
		" green=", green_seen, " red=", red_seen, " next_wait=", reached,
		" active_rows=", active_rows, " frames=", frames, " consumed=", consumed,
		" peak=", peak, " drained=", drained, " stable=", stable,
		" closed=", image_closed, " stopped=", stopped, " retired=", retired,
		" mode=", mode, " gpu=", render_witness["gpu"], " cpu=", render_witness["cpu"],
		" require_vulkan=", require_vulkan, " render_ok=", render_ok)
	return ok
