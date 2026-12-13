extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	_case("")
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_case(game)
	print("Hy Backlog pointer failures=", failures)
	quit(0 if failures == 0 else 1)


func _case(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	var had_game := OS.has_environment("KOGADO_SR_DIR")
	var old := OS.get_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, p)
	if had_game:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached or (not game.is_empty() and p.boot_game(game) != OK):
		_check(false, "attach isolated Backlog player")
		p.free()
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	# 45 synthetic entries, including restored history; 8 visible, limit 37.
	var vm := SR01ScriptVM.new()
	vm.native_history = PackedStringArray(["oldest", "restored"])
	for i in range(43):
		vm.dialogue_log.append({"text": "message %d" % i})
	p.engine.vm = vm
	p.open_backlog()
	var ui := p.system_ui_renderer.backlog
	_check(ui.uses_authored_form == (not game.is_empty()), "Backlog uses intended form source")
	var up := ui.tree.rect("BacklogUp").get_center()
	var down := ui.tree.rect("BacklogDown").get_center()
	var bar := ui.tree.rect("BacklogBar")
	var origin := Vector2i(bar.get_center().x, bar.position.y)
	_check(bar.size.y == 340 and ui.tree.rect("BacklogPos").size.y == 18, "native thumb travel is 322")
	_check(p.backlog_scroll == 37, "open at latest page")
	_button(p, up)
	_check(p.backlog_scroll == 37 and ui.has_capture(), "Up does not fire on press")
	_button(p, down, false)
	_check(p.backlog_scroll == 37 and not ui.has_capture(), "release over sibling cancels")
	_button(p, up)
	_button(p, up, false)
	_button(p, up, false)
	_check(p.backlog_scroll == 36, "matching release steps up exactly once")
	_button(p, down)
	_check(p.backlog_scroll == 36, "Down waits for matching release")
	_button(p, down, false)
	_check(p.backlog_scroll == 37, "Down restores last page")

	# 432420/432464 truncate local_y * 37 / 322, without half-thumb
	# subtraction; 4321A0 independently truncates scroll * 322 / 37.
	for sample in [[0, 0], [9, 1], [161, 18], [322, 37], [339, 37]]:
		var point := origin + Vector2i(0, sample[0])
		_button(p, point)
		_check(ui.captured_scroll() and p.backlog_scroll == sample[1],
			"bar press at local %d selects %d" % sample)
		_check(ui.tree.rect("BacklogPos").position.y == origin.y + int(sample[1] * 322 / 37),
			"painted thumb follows the selected page")
		_button(p, up, false)
		_check(not ui.has_capture() and p.backlog_scroll == sample[1], "bar release never activates Up")
	_button(p, origin)
	_move(p, origin + Vector2i(-50, 161), true)
	_check(p.backlog_scroll == 18 and ui.captured_scroll(), "drag away follows originating bar")
	_move(p, down, true)
	_check(p.backlog_scroll == 37, "drag clamps below travel")
	_move(p, up, true)
	_check(p.backlog_scroll == 0, "drag clamps above travel")
	_move(p, down, false)
	_move(p, down, true)
	_check(not ui.has_capture() and p.backlog_scroll == 0, "lost mask cannot resume drag")
	_button(p, down)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_button(p, down, false)
	_check(not ui.has_capture() and p.backlog_scroll == 0, "focus loss invalidates pending click")
	_button(p, origin)
	_button(p, origin, true, MOUSE_BUTTON_RIGHT)
	_check(not ui.has_capture() and p.app_state == p.AppState.AVG, "right-back cancels drag")
	p.open_backlog()
	_button(p, up, false)
	_check(p.backlog_scroll == 37 and p.app_state == p.AppState.BACKLOG, "stale release after reopen is inert")
	_button(p, ui.tree.rect("NovelText").get_center())
	_check(p.app_state == p.AppState.AVG and not ui.has_capture(), "NovelWin closes on mouse down")
	vm.dialogue_log.clear()
	p.open_backlog()
	_button(p, origin + Vector2i(0, 339))
	_button(p, down, false)
	_check(p.backlog_scroll == 0 and ui.tree.rect("BacklogPos").position.y == origin.y,
		"history shorter than a page leaves the thumb at the top")
	p.free()


func _button(p: KogadoHyMainPlayer, pos: Vector2i, pressed := true, button := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = Vector2(pos)
	event.button_index = button
	event.pressed = pressed
	p._input(event)


func _move(p: KogadoHyMainPlayer, pos: Vector2i, held: bool) -> void:
	var event := InputEventMouseMotion.new()
	event.position = Vector2(pos)
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	p._input(event)
