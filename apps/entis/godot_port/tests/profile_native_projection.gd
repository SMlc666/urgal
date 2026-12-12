# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree
## Samples the exact production projection and runtime entry against an
## existing read-only game fixture. Timed batches are CPU only: Godot draw,
## viewport presentation and audio driver work are not inside those timers.
## Optional "render" mode schedules real drawable frames and also reports
## post-draw wall time and process-frame intervals on the given display.
## Usage: godot [--headless] --audio-driver Dummy --path godot_port --script
## res://tests/profile_native_projection.gd -- <game-dir> <title|story> [render]

const TestSupport = preload("res://tests/test_support.gd")
const Player = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const TICK_USEC := 16667
const SAMPLES := 1000
const RENDER_SAMPLES := 180
const WARMUP := 120
const BOOT_LIMIT := 1800


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var measure_render := args.size() == 3 and args[2] == "render"
	if (args.size() != 2 and not measure_render) or args[1] not in ["title", "story"]:
		printerr("FAIL Pass original read-only game directory and title or story, optionally render")
		quit(2)
		return
	if measure_render and DisplayServer.get_name() == "headless":
		printerr("FAIL Drawing observations require a real display")
		quit(2)
		return
	var game_dir := TestSupport.resolve_game_dir(PackedStringArray([args[0]]))
	if game_dir.is_empty() or not ClassDB.class_exists("YzkCodec"):
		printerr("FAIL This profile requires an original game directory and native codec")
		quit(2)
		return
	Engine.max_fps = 240
	var scene := load("res://scenes/adv_player.tscn") as PackedScene
	var player := scene.instantiate() as Player
	player.game_dir = game_dir
	player.start_in_title = args[1] == "title"
	player.start_scenario = "00_Z000"
	var save_dir := TestSupport.configure_player_saves(player, "native_projection_profile")
	root.add_child(player)
	player.set_process(false)
	for frame in BOOT_LIMIT:
		await process_frame
		if player.is_initialized and TestSupport.uses_isolated_saves(player.host, save_dir):
			break
	if not player.is_initialized or not TestSupport.uses_isolated_saves(player.host, save_dir):
		await _close(player, save_dir)
		printerr("FAIL AdvPlayer did not initialize with isolated saves")
		quit(1)
		return
	var stamp := Time.get_ticks_usec()
	var ready := false
	for frame in BOOT_LIMIT:
		stamp += TICK_USEC
		player.run_runtime_frame(float(TICK_USEC) / 1_000_000.0, stamp)
		if _ready_to_profile(player, args[1] == "title"):
			ready = true
			break
		await process_frame
	if not ready:
		await _close(player, save_dir)
		printerr("FAIL Original runtime did not present the requested screen in budget")
		quit(1)
		return
	# Finish authored reveal/activation first. The timed projection-only
	# phase then does not tick animations, and tests an identical snapshot.
	for frame in WARMUP:
		stamp += TICK_USEC
		player.run_runtime_frame(float(TICK_USEC) / 1_000_000.0, stamp)
		await process_frame
	var projection: Array[int] = []
	var runtime: Array[int] = []
	var initial_wrappers := player.host_sprite_controls.size()
	var sampled_memory := _memory()
	var projection_started := Time.get_ticks_usec()
	for frame in SAMPLES:
		var before := Time.get_ticks_usec()
		player._sync_host_window_canvas()
		projection.append(Time.get_ticks_usec() - before)
	var projection_wall_usec := Time.get_ticks_usec() - projection_started
	var runtime_started := Time.get_ticks_usec()
	for frame in SAMPLES:
		stamp += TICK_USEC
		var before := Time.get_ticks_usec()
		player.run_runtime_frame(float(TICK_USEC) / 1_000_000.0, stamp)
		runtime.append(Time.get_ticks_usec() - before)
	var runtime_wall_usec := Time.get_ticks_usec() - runtime_started
	var frame_intervals: Array[int] = []
	var post_draw: Array[int] = []
	if measure_render:
		# Remove intentional frame cap/vsync from this software-display
		# measurement, while keeping the authored time steps identical.
		Engine.max_fps = 0
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		var last_frame := 0
		for frame in RENDER_SAMPLES:
			await process_frame
			stamp += TICK_USEC
			var before := Time.get_ticks_usec()
			if last_frame != 0:
				frame_intervals.append(before - last_frame)
			last_frame = before
			player.run_runtime_frame(float(TICK_USEC) / 1_000_000.0, stamp)
			await RenderingServer.frame_post_draw
			post_draw.append(Time.get_ticks_usec() - before)
	var final_wrappers := player.host_sprite_controls.size()
	var held_scene := player.is_title_mode == (args[1] == "title") and player.is_running
	var measured_memory := _memory()
	var teardown_ok := await _close(player, save_dir)
	if not teardown_ok or not held_scene or initial_wrappers <= 0 or final_wrappers <= 0:
		printerr("FAIL Requested scene did not remain active or could not be drained")
		quit(1)
		return
	print("NATIVE_PROJECTION_PROFILE ", JSON.stringify({
		"scene": args[1], "samples": SAMPLES, "display_server": DisplayServer.get_name(),
		"initial_wrappers": initial_wrappers, "final_wrappers": final_wrappers,
		"projection_usec": _stats(projection), "runtime_usec": _stats(runtime),
		"projection_wall_usec": projection_wall_usec, "runtime_wall_usec": runtime_wall_usec,
		"render_samples": post_draw.size(), "frame_interval_usec": _stats(frame_intervals),
		"frame_post_draw_usec": _stats(post_draw),
		"before": sampled_memory, "measured": measured_memory, "drained": _memory(),
	}))
	quit(0)


func _ready_to_profile(player: Player, title: bool) -> bool:
	if player.vm.data_vars.size() < 5 or player.host_sprite_controls.is_empty():
		return false
	var window := player.vm.data_vars[4].get("value", null) as Host.HostWindow
	if window == null or not window.accepts_command_ingress():
		return false
	if not title:
		return player.host.is_waiting_input and not player.is_title_mode
	for frame: Variant in player.vm.call_stack:
		if str(frame.name).contains("GetCommand"):
			return player.is_title_mode
	return false


func _memory() -> Dictionary:
	return {
		"static_bytes": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
	}


func _stats(values: Array[int]) -> Dictionary:
	if values.is_empty():
		return {}
	values.sort()
	var total := 0
	for value: int in values:
		total += value
	return {
		"mean": float(total) / values.size(),
		"p50": values[ceili(values.size() * 0.50) - 1],
		"p95": values[ceili(values.size() * 0.95) - 1],
		"p99": values[ceili(values.size() * 0.99) - 1],
		"max": values.back(),
	}


func _close(player: Player, save_dir: String) -> bool:
	player._shutdown_runtime_session()
	player.free()
	await process_frame
	await create_timer(0.25).timeout
	return TestSupport.remove_test_saves(save_dir)
