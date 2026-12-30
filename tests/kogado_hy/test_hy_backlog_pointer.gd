extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const Points := preload("res://tests/kogado_hy/form_points.gd")
const A01_DRIVER_STEP := 1.0 / 30.0
const A01_STAGE_DELIVERY_LIMIT := 128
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
		await _window_story_roundtrip(game)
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
	if game.is_empty():
		_scroll_limits(p)
	p.open_backlog()
	var ui := p.system_ui_renderer.backlog
	_check(ui.uses_authored_form, "Backlog uses the parsed or explicitly generated form")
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
	if game.is_empty():
		_stage_delivery_refusal(p, vm)
	p.free()


func _scroll_limits(p: KogadoHyMainPlayer) -> void:
	# Give the generated arrows a real, visibly different pressed tile.
	var form := Forms.subwin()
	for node: Dictionary in form.children:
		if node.name in ["BacklogUp", "BacklogDown"]:
			node.props.merge({"NumBlock": 2, "PatDown": 1}, true)
	p.system_ui_renderer.set_subwin_form(form)
	var ui := p.system_ui_renderer.backlog
	for id in ["BacklogUp", "BacklogDown"]:
		var size := ui.tree.rect(id).size
		var art := UrgalSurface.new(size.x, size.y * 2, Color.BLUE)
		art.image.fill_rect(Rect2i(0, size.y, size.x, size.y), Color.RED)
		p.surface_renderer._surface_cache["SR/" + id] = art

	var fb := p.framebuffer
	var prior_sample := fb.perf_sample
	fb.perf_sample = true
	# The paused AVG painter is the source. Its one fixed NovelWin dim
	# layer must be frozen before text/controls, not recomposited per drag.
	_check(p.surface_renderer.render_avg_frame(p.build_avg_render_state(), false), "prepare history source")
	var undimmed := fb.surface.image.duplicate()
	var expected := undimmed.duplicate()
	var dim := UrgalSurface.new(640, 480, Color(0.02, 0.04, 0.08, 0.78))
	expected.blend_rect(dim.image, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	p.open_backlog()
	var frozen := p._avg_modal_base
	_check(frozen != null and frozen.get_data() == expected.get_data()
		and frozen.get_data() != undimmed.get_data() and frozen != fb.surface.image,
		"modal snapshot owns the exact prepared base without history/controls")
	var bar := ui.tree.rect("BacklogBar")
	for latest: bool in [false, true]:
		var end := 37 if latest else 0
		var adjacent := end - 1 if latest else end + 1
		var bar_end := Vector2i(bar.get_center().x, bar.end.y - 1 if latest else bar.position.y)
		var arrow := ui.tree.rect("BacklogDown" if latest else "BacklogUp").get_center()
		var wheel := MOUSE_BUTTON_WHEEL_DOWN if latest else MOUSE_BUTTON_WHEEL_UP
		var inward := MOUSE_BUTTON_WHEEL_UP if latest else MOUSE_BUTTON_WHEEL_DOWN
		var action := "backlog_down" if latest else "backlog_up"
		_button(p, bar_end)
		_button(p, bar_end, false)
		_check(p.backlog_scroll == end and fb.surface.image.get_pixelv(arrow) == Color.BLUE,
			"history clamp and neutral arrow %d" % end)
		var pixels := fb.surface.image.get_data()
		var seq := fb.perf_submit_sequence
		for _event in range(8):
			_wheel(wheel)
		_key(KEY_DOWN if latest else KEY_UP)
		_check(p.handle_logical_click(arrow, wheel) == action and p.handle_logical_click(arrow) == action,
			"direct wheel and arrow retain the same action names at %d" % end)
		_check(p.backlog_scroll == end and fb.perf_submit_sequence == seq and fb.surface.image.get_data() == pixels,
			"unheld clamped wheel, key and direct actions don't present at %d" % end)

		# Mutation of the mutable drawing canvas cannot affect the frozen
		# underlay, even outside history text and visible controls.
		fb.surface.image.set_pixel(0, 0, Color.MAGENTA)
		_wheel(inward)
		_check(p.backlog_scroll == adjacent and fb.perf_submit_sequence == seq + 1,
			"actual wheel scroll presents once away from %d" % end)
		_check(p._avg_modal_base == frozen and frozen.get_data() == expected.get_data()
			and fb.surface.image.get_pixel(0, 0) == expected.get_pixel(0, 0),
			"repaint restores the same unmutated prepared base")
		_wheel(wheel)
		_check(p.backlog_scroll == end and fb.perf_submit_sequence == seq + 2 and fb.surface.image.get_data() == pixels,
			"wheel returning to %d presents same pixels" % end)

		_button(p, arrow)
		_check(ui.has_capture() and fb.perf_submit_sequence == seq + 3
			and fb.surface.image.get_pixelv(arrow) == Color.RED, "press paints the down tile at %d" % end)
		_wheel(wheel)
		_button(p, arrow, false)
		_check(not ui.has_capture() and p.backlog_scroll == end and fb.perf_submit_sequence == seq + 4
			and fb.surface.image.get_data() == pixels, "clamped wheel cancels a press, paints once, stale release is inert")

		_button(p, arrow)
		_check(ui.has_capture() and fb.surface.image.get_pixelv(arrow) == Color.RED,
			"matching-release control paints the down tile at %d" % end)
		_button(p, arrow, false)
		_check(not ui.has_capture() and p.backlog_scroll == end and fb.perf_submit_sequence == seq + 6
			and fb.surface.image.get_data() == pixels, "matching clamped release still restores neutral artwork")

		_button(p, bar_end)
		_check(ui.captured_scroll() and fb.perf_submit_sequence == seq + 6, "stationary bar begins a drag at %d" % end)
		_wheel(wheel)
		_move(p, Vector2i(bar_end.x, bar.get_center().y), true)
		_check(not ui.has_capture() and p.backlog_scroll == end and fb.perf_submit_sequence == seq + 7
			and fb.surface.image.get_data() == pixels, "clamped wheel cancels bar drag without moving thumb")
	p.close_system_screen()
	_check(p._avg_modal_base == null, "closing history retires its prepared image")
	# A direct renderer caller still applies the original fixed dim layer,
	# including alpha on a destination without the ordinary opaque stage.
	var saved := fb.surface.image.duplicate()
	var original := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	original.fill(Color8(60, 120, 180, 97))
	original.fill_rect(Rect2i(320, 0, 320, 30), Color8(190, 30, 80, 0))
	fb.surface.image.blit_rect(original, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	var direct := original.duplicate()
	direct.blend_rect(dim.image, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	_check(p.system_ui_renderer.render_backlog([], 0) and
		fb.surface.image.get_region(Rect2i(0, 0, 640, 30)).get_data() ==
		direct.get_region(Rect2i(0, 0, 640, 30)).get_data(),
		"standalone render preserves the original dim alpha math")
	fb.surface.image.blit_rect(saved, Rect2i(0, 0, 640, 480), Vector2i.ZERO)
	fb.perf_sample = prior_sample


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


func _wheel(button: MouseButton = MOUSE_BUTTON_WHEEL_UP) -> void:
	var event := InputEventMouseButton.new()
	event.position = Vector2(120, 110)
	event.button_index = button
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


func _stage_delivery_refusal(p: KogadoHyMainPlayer, vm: SR01ScriptVM) -> void:
	# A real Window Esc routes all three deliveries to the modal, not the
	# suspended stage. This asset-free witness must refuse after the budget.
	p.close_system_screen()
	vm.pc = 56
	vm.waiting_stage = true
	_key(KEY_ESCAPE)
	_check(p.avg_menu_open and not _deliver_stage_release(p, 3) and vm.waiting_stage
		and vm.pc == 56 and p.system_ui_renderer.menu_win.slide_tick == 3,
		"bounded stage driver refuses while MenuWin owns every delivery")


func _stage_release_pending(p: KogadoHyMainPlayer) -> bool:
	var vm := p.engine.vm
	return vm != null and (vm.waiting_stage or vm.pause_phase == SR01ScriptVM.Pause.RELEASED)


func _deliver_stage_release(p: KogadoHyMainPlayer, max_deliveries := A01_STAGE_DELIVERY_LIMIT) -> bool:
	# Keep terminal paint, releasing the wait, and the following runtime
	# dispatch in ordinary player updates. Analysis mode must not bypass them.
	for _delivery in range(max_deliveries):
		if not _stage_release_pending(p):
			return true
		if p.app_state != p.AppState.AVG or p.avg_current_script != "scr0001":
			return false
		p._process(A01_DRIVER_STEP)
	return not _stage_release_pending(p)


func _first_stage_boundaries(p: KogadoHyMainPlayer) -> bool:
	var vm := p.engine.vm
	if vm == null or vm.script_id != 1 or vm.pc != 56 or not vm.waiting_stage \
			or not p.surface_renderer.is_transition_active():
		return false
	# Reproduce the old helper's single terminal delivery. The strict VM
	# runner must remain blocked; the movie cannot yet have been reached.
	p._process(p.avg_transition_duration)
	if vm.pc != 56 or not vm.waiting_stage or p.surface_renderer.is_transition_active() \
			or vm.waiting_media != SR01ScriptVM.Media.NONE or vm.run_steps(1, false, false, true) != 0:
		return false
	p._process(0.0)
	if vm.pc != 56 or not vm.waiting_stage:
		return false
	# A deliberately insufficient budget reports that the handoff remains
	# incomplete: one positive update releases the wait, but cannot dispatch.
	if _deliver_stage_release(p, 1) or vm.pc != 56 or vm.waiting_stage \
			or vm.pause_phase != SR01ScriptVM.Pause.RELEASED or vm.wait_timer_ms != 0:
		return false
	p._process(0.0)
	if vm.pc != 56 or vm.pause_phase != SR01ScriptVM.Pause.RELEASED:
		return false
	return _deliver_stage_release(p, 1) and p.engine.vm == vm and vm.pc == 64 \
		and vm.pause_phase == SR01ScriptVM.Pause.TIMER and vm.wait_timer_ms == 5000


func _advance_first_script(p: KogadoHyMainPlayer, until_movie: bool) -> bool:
	# Analysis still sweeps the dialogue/map branches, but only after
	# hosted presentation boundaries have actually released.
	var remaining := 30000
	for _segment in range(256):
		if p.avg_current_script != "scr0001":
			return not until_movie and p.avg_current_script == "scr0002"
		if p.app_state == p.AppState.OPENING:
			return until_movie and p.engine.vm.pc == 2472 and p.engine.vm.waiting_media == SR01ScriptVM.Media.OPENING
		if remaining <= 0 or p.app_state != p.AppState.AVG or p.engine.vm == null:
			return false
		if _stage_release_pending(p):
			if not _deliver_stage_release(p):
				return false
			continue
		var steps := p.engine.vm.run_steps(remaining, true)
		if steps == 0:
			return false
		remaining -= steps
	return false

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
	if not _first_stage_boundaries(p):
		_check(false, "a01 first stage keeps terminal, release and next dispatcher boundaries separate")
		p.free()
		return
	if not _advance_first_script(p, true):
		_check(false, "bounded a01 stage deliveries reach the hosted opening")
		p.free()
		return
	if not Isolation.skip_a01_movie(p):
		_check(false, "a01 movie blocks until a single click resumes the hosted VM")
		p.free()
		return
	if not _advance_first_script(p, false):
		_check(false, "bounded a01 stage deliveries reach the authored scene jump")
		p.free()
		return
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


# Unlike _live_scene_change, this starts at the real Title and reaches both
# waits through fixed-rate host updates and Window input only.
func _window_story_roundtrip(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK:
		_check(false, "boot authored Window Backlog route")
		p.free()
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	await process_frame
	var start := p.surface_renderer.title_rect("start").get_center()
	if not _check_route(p.app_state == p.AppState.TITLE
			and p.surface_renderer.hit_test_title(start) == "start", "DFM Start target"):
		p.free()
		return
	_window_mouse(start, true)
	_check(p.app_state == p.AppState.TITLE, "Start is still at Title on press")
	_window_mouse(start, false)
	if not _check_route(p.app_state == p.AppState.TITLE_ENTRY
			and _host_until(p, func() -> bool: return p.app_state == p.AppState.AVG)
			and _host_until(p, func() -> bool: return _authored_click_wait(p, 134, 1)),
			"cold Title reaches settled authored first wait"):
		p.free()
		return

	# NovelWin and MesWin are separate presentation modes; exercise both.
	_window_backlog_roundtrip(p, false)
	_key(KEY_ENTER)
	_key(KEY_ENTER, false)
	if _check_route(_host_until(p, func() -> bool: return _authored_click_wait(p, 174, 2)),
			"only a new confirm reaches the next authored wait"):
		_window_backlog_roundtrip(p, true)
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()


func _check_route(ok: bool, label: String) -> bool:
	_check(ok, label)
	return ok


func _host_until(p: KogadoHyMainPlayer, goal: Callable, max_ticks := 600) -> bool:
	for i in range(max_ticks):
		if goal.call():
			return true
		p._process(A01_DRIVER_STEP)
	return goal.call()


func _authored_click_wait(p: KogadoHyMainPlayer, pc: int, lines: int) -> bool:
	var vm := p.engine.vm
	return p.app_state == p.AppState.AVG and vm != null and vm.script_id == 1 and vm.pc == pc \
		and vm.waiting_click and not vm.revealing_text and vm.dialogue_log.size() == lines


func _window_mouse(pos: Vector2i, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = Vector2(pos)
	event.pressed = pressed
	root.push_input(event, true)


func _wait_witness(p: KogadoHyMainPlayer) -> Array:
	var vm := p.engine.vm
	return [vm.get_instance_id(), vm.script_id, vm.pc, vm.pause_phase, vm.waiting_click,
		vm.revealing_text, vm.novel_mode, vm.active_bg, vm.message_buffer,
		p.avg_visible_chars, vm.backlog_prefix().duplicate(), vm.dialogue_log.duplicate(true)]


func _has_backlog_ink(image: Image, bounds: Rect2i) -> bool:
	# A text row, not the scrollbar or the dim backdrop. The 78% dim layer
	# cannot make any underlying channel this bright; authored text can.
	for y in range(bounds.position.y + 4, bounds.position.y + 46):
		for x in range(bounds.position.x, bounds.end.x):
			var ink := image.get_pixel(x, y)
			if minf(minf(ink.r, ink.g), ink.b) >= 0.9:
				return true
	return false


func _window_backlog_roundtrip(p: KogadoHyMainPlayer, via_menu: bool) -> void:
	var vm := p.engine.vm
	var wait := _wait_witness(p)
	var avg_image := p.framebuffer.surface.image
	var avg := avg_image.get_data()
	var submits := [0]
	var record_submit := func() -> void: submits[0] += 1
	p.framebuffer.texture.changed.connect(record_submit)
	if via_menu:
		_key(KEY_ESCAPE)
		_key(KEY_ESCAPE, false)
		var menu := p.system_ui_renderer.menu_win
		var menu_ready := func() -> bool: return menu.phase == menu.Phase.READY
		_check(_host_until(p, menu_ready, 16) and _wait_witness(p) == wait, "MenuWin opens over the same settled wait")
		var row := Points.menu(p, "backlog")
		_window_mouse(row, true)
		_check(menu.phase == menu.Phase.READY and _wait_witness(p) == wait, "Backlog row press leaves the wait owned")
		_window_mouse(row, false)
		_check(menu.phase == menu.Phase.CLOSING and p.app_state == p.AppState.AVG
			and _wait_witness(p) == wait, "Backlog row release queues close, not the next story line")
		_check(_host_until(p, func() -> bool: return p.app_state == p.AppState.BACKLOG, 16),
			"MenuWin closing publishes Backlog")
	else:
		_key(KEY_UP)
		_check(p.app_state == p.AppState.BACKLOG, "Window Up opens Backlog at the Novel wait")
		_key(KEY_UP, false)
	var binding := p.system_ui_renderer.backlog
	var text_rect := binding.tree.rect("NovelText")
	var close := text_rect.get_center()
	var history := avg_image.get_data()
	_check(p.app_state == p.AppState.BACKLOG and binding.uses_authored_form and p.backlog_scroll == 0
		and binding.hit_test(close) == "close" and p._backlog_count() == vm.dialogue_log.size()
		and _wait_witness(p) == wait and history != avg and submits[0] > 0,
		"authored history overlay was submitted over the same wait")
	_check(_has_backlog_ink(avg_image, text_rect), "history paints bright glyphs within the authored text row")
	var before_hold: int = submits[0]
	for i in range(12):
		p._process(A01_DRIVER_STEP)
	_check(p.app_state == p.AppState.BACKLOG and _wait_witness(p) == wait
		and avg_image.get_data() == history and submits[0] == before_hold,
		"delivered ticks do not update the modal or underlying VM")
	_window_mouse(close, true)
	_check(p.app_state == p.AppState.AVG and _wait_witness(p) == wait
		and avg_image.get_data() == avg and submits[0] == before_hold + 1,
		"close press restores the exact underlying framebuffer and wait")
	_window_mouse(close, false)
	p._process(0.0)
	_check(p.app_state == p.AppState.AVG and _wait_witness(p) == wait
		and avg_image.get_data() == avg and submits[0] == before_hold + 1,
		"close release neither advances nor publishes another frame")
	p._process(A01_DRIVER_STEP)
	_check(_wait_witness(p) == wait, "next real tick still waits for separate confirmation")
	p.framebuffer.texture.changed.disconnect(record_submit)
	print("Authored Window Backlog: pc=", vm.pc, " entries=", vm.dialogue_log.size(),
		" via_menu=", via_menu, " submissions=", submits[0])
