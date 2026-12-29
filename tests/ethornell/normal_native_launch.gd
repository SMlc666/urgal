extends SceneTree

## Native authored fixture is produced by test_ethornell_core_bridge. This
## walks ordinary builtin launcher, owner VFS, presentation and input; it
## does not replace the core host, assert a hard-coded game route, or claim
## desktop GPU scanout from a headless CPU submission.

var _failed := false
var _frames: Array[Color] = []
const Retirement := preload("res://tests/fixture_audio_retirement.gd")


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, reason: String) -> void:
	if not condition:
		_failed = true
		printerr("[FAIL] " + reason)


func _key(launcher: UrgalLauncher, code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = down
	launcher._unhandled_input(event)


# Send the generated desktop pointer through the actual Viewport's GUI
# dispatch, not directly through _unhandled_input. This catches an otherwise
# invisible Control mouse_filter swallowing input before the native adapter.
func _pointer(engine: UrgalEthornellEngine, down: bool) -> void:
	var position := engine.framebuffer.get_global_rect().get_center()
	_check(engine.framebuffer.screen_to_logical(position) == Vector2i(400,300), "actual canvas projection")
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	event.position = position
	event.global_position = position
	event.pressed = down
	root.push_input(event, true)


func _on_canvas(_sequence: int, _timestamp: int, image: Image) -> void:
	if image.get_width() != 800 or image.get_height() != 600:
		_failed = true
		printerr("[FAIL] Unexpected actual native canvas")
		return
	_frames.append(image.get_pixel(0, 0))


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 4:
		printerr("usage: -- <generated BGI root> <fresh save root> [disabled|selected|touch|touch-held] [core search directory]")
		quit(2)
		return
	var launcher := load(ProjectSettings.get_setting("application/run/main_scene")).instantiate() as UrgalLauncher
	root.add_child(launcher)
	# Use the ordinary _process path with an explicit deterministic fixed
	# step so generated native clock assertions are independent of wall time.
	launcher.set_process(false)
	launcher.save_root = args[1]
	var mode := args[2] if args.size() >= 3 else ""
	var held_green := mode == "touch-held"
	var pointer_mode := mode == "touch" or held_green
	if args.size() == 4:
		var core_dir := args[3]
		launcher.registry.register_engine("ethornell", func() -> UrgalEngine:
			var candidate := UrgalEthornellEngine.new()
			candidate.core_search_dirs = PackedStringArray([core_dir])
			return candidate)
	var patch_options := {"disabled_ids": ["blue_patch"]} if mode == "disabled" else {}
	var result := launcher.boot_game_dir(args[0], "", patch_options)
	_check(int(result.get("patch_count", -1)) == (1 if mode == "selected" else 0), "ordinary resolved patch count")
	_check(bool(result.get("ok", false)), "ordinary boot: " + String(result.get("message", "")))
	if _failed:
		launcher.queue_free()
		await process_frame
		quit(1)
		return
	var engine := launcher.active_engine as UrgalEthornellEngine
	_check(engine != null, "builtin registry selected native Ethornell")
	if engine == null:
		quit(1)
		return
	await process_frame
	var retirement := Retirement.new()
	var watched := 0
	for node in engine.get_player().get_children():
		if node is AudioStreamPlayer and retirement.watch(node):
			watched += 1
	_check(watched == 1, "watch the actual native audio playback lifetime")
	var save_file := launcher.save_sandbox.get_game_dir().path_join("BGI.gdb")
	engine.framebuffer.canvas_submitted.connect(_on_canvas)
	launcher._process(0.016)
	_check(launcher.active_engine == engine, "ordinary original VM remains active")
	var expected := Color8(0, 0, 200) if mode == "selected" else Color8(200, 0, 0)
	_check(_frames.size() == 1 and _frames[0].is_equal_approx(expected), "first actual frame matches selected-or-base variant without blank intermediate frame")
	var status := engine.get_runtime_status()
	_check(int(status.get("software_audio_frames", 0)) > 0 and float(status.get("software_audio_peak", 0.0)) > 0.001,
		"source-authored tone propagated to the ordinary Godot audio generator")
	_check(not FileAccess.file_exists(save_file), "idle VM has not created a save")
	var duplicate := launcher.boot_game_dir(args[0], "", patch_options)
	_check(not duplicate.get("ok", false) and "save root is already in use" in String(duplicate.get("message", "")),
		"same-root competing writer fails before any save restoration or step")
	_check(launcher.active_engine == engine and engine.get_runtime_status().core_active
		and _frames.size() == 1 and not FileAccess.file_exists(save_file),
		"failed same-root candidate leaves the old visible session and save unchanged")
	var negative := KEY_ENTER if pointer_mode else KEY_ESCAPE
	_key(launcher, negative, true)
	launcher._process(0.016)
	_key(launcher, negative, false)
	_check(launcher.active_engine == engine and not FileAccess.file_exists(save_file), "wrong key does not advance actual VM wait")
	if pointer_mode:
		var before := engine._input.get_dispatched_count()
		_pointer(engine, true)
		_check(engine._input.get_dispatched_count() == before + 1, "real viewport pointer reaches native input exactly once")
	else:
		_key(launcher, KEY_ENTER, true)
	launcher._process(0.016)
	_check(launcher.active_engine == engine, "accepted Enter frame retains active owner until native quit")
	_check(not _frames.is_empty() and _frames[-1].is_equal_approx(Color8(0, 200, 0)), "genuine VM key acceptance produces green CPU submission")
	_check(FileAccess.file_exists(save_file) and not FileAccess.file_exists(args[0].path_join("BGI.gdb")), "native save is isolated to the installation profile")
	if pointer_mode:
		var before := engine._input.get_dispatched_count()
		_pointer(engine, false)
		_check(engine._input.get_dispatched_count() == before + 1, "real viewport release reaches native input exactly once")
	else:
		_key(launcher, KEY_ENTER, false)
	launcher._process(0.016)
	if held_green:
		# Existing ordinary VM entry and visual output, with only the
		# source-authored fixture waiting 4000ms after its green transition.
		var remaining_steps := 0
		while launcher.active_engine != null and remaining_steps < 280:
			_check(_frames[-1].is_equal_approx(Color8(0, 200, 0)), "held authored green remains visible until quit")
			launcher._process(0.016)
			remaining_steps += 1
		# Device witness requires enough actual callback time for two real
		# screenshots, not one callback per authored timing millisecond.
		_check(remaining_steps >= 110 and remaining_steps < 280, "held authored green has a measured stable window, observed %d native ticks" % remaining_steps)
		print("ETHORNELL_AUTHORED_GREEN_HOLD_TICKS=", remaining_steps)
	_check(launcher.active_engine == null, "native VM quit retires the ordinary hosted session")
	engine = null
	launcher.queue_free()
	# The observer does not detach the player; the product performs actual
	# shutdown. Require the mixer to release it under the existing bound.
	_check(await retirement.wait_for_all(self), "ordinary native mixer retires")
	await process_frame
	await process_frame
	if not _failed:
		var input_proof := "ENTER_NEGATIVE_VIEWPORT_POINTER_GREEN" if pointer_mode else "ESC_NEGATIVE_ENTER_GREEN"
		print("ETHORNELL_NORMAL_LAUNCH=PASS ENGINE=BUILTIN NATIVE_VM=REAL_AUTHORED CPU_SUBMISSIONS=%d AUDIO=NONZERO INPUT=%s SAVE=ISOLATED SAME_ROOT_RETAINED=PASS QUIT=OWNED" % [_frames.size(), input_proof])
	quit(1 if _failed else 0)
