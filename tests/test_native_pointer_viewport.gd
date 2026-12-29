extends SceneTree

## Real Godot viewport dispatch on the ordinary authored Siglus WAIT. The
## same root also hosts real launcher buttons and interactive modal children.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")
var _launcher: UrgalLauncher
var _failure := ""
var _modal_presses := 0


func _initialize() -> void:
	call_deferred("_run")


func _require(condition: bool, detail: String) -> bool:
	if not condition and _failure.is_empty():
		_failure = detail
	return condition


func _move(point: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = point
	move.global_position = point
	root.push_input(move, true)


func _mouse(point: Vector2, pressed: bool) -> void:
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	button.position = point
	button.global_position = point
	button.pressed = pressed
	root.push_input(button, true)


func _tap(point: Vector2, pressed: bool) -> void:
	var touch := InputEventScreenTouch.new()
	# Inject physical coordinates; Godot maps the emulated mouse back to the viewport.
	touch.position = root.get_final_transform() * point
	touch.pressed = pressed
	touch.window_id = root.get_window_id()
	Input.parse_input_event(touch)
	Input.flush_buffered_events()


func _press(point: Vector2, pressed: bool, touch: bool) -> void:
	if touch:
		_tap(point, pressed)
	else:
		_mouse(point, pressed)


func _row(engine: UrgalSiglusEngine) -> Dictionary:
	var text := String(engine.core_host.call("observe_input_json"))
	var row: Variant = JSON.parse_string(text) if not text.is_empty() else null
	return row if row is Dictionary else {}


func _check_game(engine: UrgalSiglusEngine, touch: bool) -> bool:
	var first := _row(engine)
	var wait_id := int(first.get("wait_sequence", 0))
	if not _require(wait_id > 0 and int(first.get("offers", 0)) == 3, "expected an actual eligible native hard WAIT"):
		return false
	var point := engine.framebuffer.get_global_rect().get_center()
	var modal := Panel.new()
	modal.name = "BlockingModalSurface"
	modal.position = point - Vector2(80, 70)
	modal.size = Vector2(160, 140)
	modal.mouse_filter = Control.MOUSE_FILTER_STOP
	var child := Button.new()
	child.text = "Modal control"
	child.position = Vector2(16, 16)
	child.size = Vector2(128, 42)
	child.pressed.connect(func() -> void: _modal_presses += 1)
	modal.add_child(child)
	_launcher.add_child(modal)

	var button_point := child.get_global_rect().get_center()
	_move(button_point)
	_press(button_point, true, touch)
	_press(button_point, false, touch)
	# An empty part of the modal remains a blocker, not a click through to the game.
	var panel_point := modal.position + Vector2(80, 100)
	_move(panel_point)
	_press(panel_point, true, touch)
	_press(panel_point, false, touch)
	_launcher._process(0.016)
	var still := _row(engine)
	var blocked := _modal_presses == 1 and int(still.get("wait_sequence", 0)) == wait_id 		and int(still.get("consumed", -1)) == 0
	modal.free()
	if not _require(blocked, "modal child or backdrop did not exclusively own its pointer input"):
		return false

	_move(point)
	_press(point, true, touch)
	_launcher._process(0.016)
	var held := _row(engine)
	if not _require(int(held.get("wait_sequence", 0)) == wait_id and int(held.get("consumed", -1)) == 0,
			"held pointer advanced the native wait before its release"):
		return false
	_press(point, false, touch)
	# Real viewport input after the release can arrive in one stalled frame.
	# The native bridge must not report success then evict that earlier UP.
	for i in range(320):
		_move(point + Vector2(float(i % 2), 0.0))
	_launcher._process(0.016)
	var next := _row(engine)
	return _require(int(next.get("consumed", 0)) == 2 and int(next.get("consumed_wait_sequence", 0)) == wait_id
		and int(next.get("wait_sequence", 0)) > wait_id, "empty game canvas release did not reach the actual native WAIT successor")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or args[2] not in ["mouse", "touch"]:
		printerr("usage: -- <generated Siglus WAIT game> <fresh save root> mouse|touch")
		quit(2)
		return
	var touch := args[2] == "touch"
	_launcher = LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(_launcher)
	_launcher.set_process(false)
	_launcher.save_root = args[1]
	await process_frame
	var choose := _launcher.get_node("VBox/ChooseFolder") as Button
	var menu_point := choose.get_global_rect().get_center()
	_move(menu_point)
	_mouse(menu_point, true)
	_mouse(menu_point, false)
	if not _require(is_instance_valid(_launcher._folder_dialog), "actual launcher file chooser no longer reacts to its button"):
		printerr("[FAIL] ", _failure)
		quit(1)
		return
	_launcher._folder_dialog.hide()
	await process_frame
	var boot := _launcher.boot_game_dir(args[0])
	var engine := _launcher.active_engine as UrgalSiglusEngine
	if not _require(bool(boot.get("ok", false)) and engine != null, "ordinary native launch failed: " + str(boot.get("message", ""))):
		printerr("[FAIL] ", _failure)
		quit(1)
		return
	await process_frame
	var retirement := RETIREMENT.new()
	var watched := retirement.watch(engine._audio_player)
	_launcher._process(0.016)
	var before := Input.emulate_mouse_from_touch
	Input.emulate_mouse_from_touch = true
	var passed := _check_game(engine, touch)
	Input.emulate_mouse_from_touch = before
	_launcher.stop_game()
	_launcher.queue_free()
	var retired := await retirement.wait_for_all(self)
	if passed and watched and retired:
		print("NATIVE_POINTER_VIEWPORT=PASS ", args[2])
		quit(0)
	else:
		printerr("[FAIL] ", _failure if not _failure.is_empty() else "native mixer did not retire")
		quit(1)
