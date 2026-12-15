extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Points := preload("res://tests/kogado_hy/form_points.gd")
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
		await _live_scene_change(game)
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
	_shortcuts(p, vm)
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


func _key(code: Key, down := true) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.location = KEY_LOCATION_LEFT if code == KEY_CTRL else KEY_LOCATION_UNSPECIFIED
	event.pressed = down
	root.push_input(event, true)


func _wheel() -> void:
	var event := InputEventMouseButton.new()
	event.position = Vector2(120, 110)
	event.button_index = MOUSE_BUTTON_WHEEL_UP
	event.pressed = true
	root.push_input(event, true)


func _shortcuts(p: KogadoHyMainPlayer, vm: SR01ScriptVM) -> void:
	p.app_state = p.AppState.AVG
	vm.message_visible = true
	for context in ["timer", "reveal", "yield", "hidden", "choice", "click"]:
		vm.wait_timer_ms = 100 if context == "timer" else 0
		vm.revealing_text = context == "reveal"
		vm.visibility_yield = context == "yield"
		p.avg_mes_visible = context != "hidden"
		vm.waiting_choice = context == "choice"
		vm.active_choices = PackedStringArray(["one", "two"]) if vm.waiting_choice else PackedStringArray()
		vm.waiting_click = context == "click"
		p.avg_selected_choice = 1
		var allow_modes: bool = context not in ["hidden", "choice"]
		_key(KEY_ESCAPE)
		Isolation.deliver_menu_phases(p)
		var actions := p.system_ui_renderer.menu_win.get_focus_ids()
		_check(actions.has("auto") == allow_modes and actions.has("skip") == allow_modes
			and actions.has("backlog") == (vm.waiting_click or vm.waiting_choice), context + ": MenuWin eligibility")
		_key(KEY_ESCAPE)
		Isolation.deliver_menu_phases(p)
		_key(KEY_A)
		_check(p.avg_auto_mode == allow_modes and not p.avg_skip_mode, context + ": A eligibility")
		_key(KEY_CTRL)
		_check(p.avg_auto_mode == allow_modes and not p.avg_skip_mode,
			context + ": holding Ctrl never changes either button latch")
		if context == "click":
			_check(p._skip_unprotected(), "ordinary click wait receives momentary Ctrl")
		if context == "choice":
			_check(not p._skip_unprotected(), "choice remains protected while Ctrl is held")
		_key(KEY_CTRL, false)
		_check(p.avg_auto_mode == allow_modes and not p.avg_skip_mode and not p._skip_unprotected(),
			context + ": releasing Ctrl stops momentary skip without changing Auto")
		_key(KEY_A)
		_check(not p.avg_auto_mode and not p.avg_skip_mode, context + ": toggle Auto off")
		p.avg_auto_mode = false
		p.avg_skip_mode = false
		_key(KEY_UP)
		_check((p.app_state == p.AppState.BACKLOG) == vm.waiting_click, context + ": Up eligibility")
		if vm.waiting_choice:
			_check(p.avg_selected_choice == 0, "Up navigates choice instead of opening history")
		if p.app_state == p.AppState.BACKLOG:
			_key(KEY_ESCAPE)
		_wheel()
		_check((p.app_state == p.AppState.BACKLOG) == (vm.waiting_click or vm.waiting_choice),
			context + ": wheel eligibility")
		if p.app_state == p.AppState.BACKLOG:
			_key(KEY_ESCAPE)
		_check(p.app_state == p.AppState.AVG and p.avg_mes_visible == (context != "hidden"),
			context + ": still owns AVG")
	_check(p._actions.avg_command("skip"), "manual Skip latch enables at an ordinary click wait")
	_key(KEY_CTRL)
	_key(KEY_ESCAPE)
	Isolation.deliver_menu_phases(p)
	_key(KEY_CTRL, false)
	_check(not p._forms.ctrl_skip_held(), "release inside MenuWin clears only the momentary hold")
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = Vector2(Points.menu(p, "auto"))
		event.pressed = down
		root.push_input(event, true)
	_check(p.avg_skip_mode and not p.avg_auto_mode, "menu waits for closing slide")
	Isolation.deliver_menu_phases(p)
	_check(p.avg_auto_mode and not p.avg_skip_mode, "MenuWin Auto replaces the manual Skip latch")
	p.avg_skip_mode = true
	_check(p.avg_skip_mode and not p.avg_auto_mode, "direct mode writes retain exclusivity")
	p.avg_skip_mode = false


func _advance_first_script(p: KogadoHyMainPlayer) -> void:
	var remaining := 30000
	while remaining > 0 and p.avg_current_script == "scr0001":
		if p.engine.vm.waiting_stage:
			p._process(p.avg_transition_duration)
			if p.avg_current_script != "scr0001":
				return
		var steps := p.engine.vm.run_steps(remaining, true)
		if steps == 0 or not p.engine.vm.waiting_stage:
			return
		remaining -= steps


# Private Script.pak; fast-forward only the first script. 0x30 must synchronously
# install the next one via the production signal, not a test-side scene change.
func _live_scene_change(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK or not p.start_new_game("a01"):
		_check(false, "boot isolated original a01")
		p.free()
		return
	var observed := PackedStringArray()
	p.engine.vm.dialogue_emitted.connect(func(sp: String, txt: String):
		observed.append(("" if sp.is_empty() else "【%s】" % sp) + txt.replace("\n", " ")))
	_advance_first_script(p)
	if not Isolation.skip_a01_movie(p):
		_check(false, "a01 movie blocks until a single click resumes the hosted VM")
		p.free()
		return
	_advance_first_script(p)
	_check(p.avg_current_script == "scr0002" and observed.size() == 227 and p.engine.vm.dialogue_log.is_empty(),
		"a01 authored jump ends at the start of scr0002")
	_check(p._backlog_count() == observed.size() and p.engine.vm.session_history == observed,
		"all a01 lines survive real 0x30 exactly once")
	for i in 128:
		if not p.engine.vm.dialogue_log.is_empty():
			break
		p._process(0.5)
	_check(p.engine.vm.dialogue_log.size() == 1 and p.engine.vm.dialogue_offset == 0,
		"scr0002 begins at its own backlog index")
	_check(p.save_slot(2) == OK and p.load_slot(2) and p.load_slot(2), "reload the same portable scene twice")
	var font := preload("res://tests/test_hy_native_text.gd").FontProbe.new()
	p.surface_renderer.font = font
	p.open_backlog()
	_check(p._backlog_count() == observed.size() and font.drawn.slice(-8) == observed.slice(-8),
		"live backlog paints the final a01 lines before the first a02 line after reload")
	p.audio_mgr.stop_all()
	# Wait for the dummy mixer to release the stopped private streams.
	await create_timer(0.5).timeout
	p.free()
