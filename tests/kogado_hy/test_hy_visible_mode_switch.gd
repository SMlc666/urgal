extends SceneTree
## Generated art only. Window events and delivered AVG ticks;
## sample the actual CPU render target at its ImageTexture.changed submission.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TICK := 1.0 / 30.0
const VIEW := Vector2i(640, 480)
const BG := Color8(88, 72, 48)
const PANEL := Color8(32, 112, 184)
const DATE := Color8(224, 64, 48)
const TIME := Color8(32, 208, 96)
var failures := 0


class Witness extends KogadoHyMainPlayer:
	var enter_down := 0
	var published := 0
	var mode_signal_dirtied := false

	func _on_vm_stage(cmd: String, args: Array) -> void:
		super._on_vm_stage(cmd, args)
		if cmd == "NOVEL_MODE":
			mode_signal_dirtied = avg_dirty

	func _input(e: InputEvent) -> void:
		if e is InputEventKey and e.keycode == KEY_ENTER and e.pressed:
			enter_down += 1
		super._input(e)


func _initialize() -> void:
	call_deferred("_run")


func _assert(ok: bool, tag: String) -> void:
	if not ok:
		failures += 1
		printerr("PROBE170_FAIL ", tag)


func _key(code: int, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.location = KEY_LOCATION_LEFT if code == KEY_CTRL else KEY_LOCATION_UNSPECIFIED
	e.pressed = pressed
	root.push_input(e, true)


func _press(code: int) -> void:
	_key(code, true)
	_key(code, false)


func _button(p: Witness, button: int, at := Vector2i(-1, -1)) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = down
		e.position = Vector2(at) if at.x >= 0 else p.framebuffer.get_global_rect().get_center()
		root.push_input(e, true)


func _seed(p: Witness, initial_novel: bool, want_novel: bool, shown: bool, flags: int, bg: int) -> SR01ScriptVM:
	var r := p.surface_renderer
	r._surface_cache["EvBG/srbg%03d" % bg] = UrgalSurface.new(VIEW.x, VIEW.y, BG)
	r._surface_cache["SR/MesBack"] = UrgalSurface.new(540, 120, PANEL)
	var frame := UrgalSurface.new(545, 120, Color.TRANSPARENT)
	frame.image.fill_rect(Rect2i(0, 0, 545, 1), Color.RED)
	frame.image.fill_rect(Rect2i(0, 119, 545, 1), Color.GREEN)
	r._surface_cache["SR/MesFrame"] = frame
	r._surface_cache["SR/CalDateNum"] = UrgalSurface.new(26, 240, DATE)
	r._surface_cache["SR/CalTimeNum"] = UrgalSurface.new(22, 260, TIME)
	r._surface_cache["SR/CalSlash"] = UrgalSurface.new(19, 26, DATE)
	r._surface_cache["SR/CalWeek"] = UrgalSurface.new(80, 140, DATE)
	r._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, TIME)
	r.set_subwin_form({})
	var v := SR01ScriptVM.new()
	p.engine.vm = v
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	p.config_state.mes_alpha = 0
	p.avg_mes_visible = true
	v.active_bg = bg
	v.novel_mode = initial_novel
	v.message_visible = shown
	v.message_buffer = "old"
	v.waiting_click = true
	v.date_month = 11
	v.date_day = 27
	v.time_hour = 18
	v.time_minute = 30
	v.screen_fx1 = (flags & 1) != 0
	v.screen_fx2 = (flags & 2) != 0
	p.avg_visible_chars = v.message_buffer.length()
	v.code = PackedByteArray([1, 0, int(want_novel), 0, 0, 0, 0x46, 0, 0x49, 0])
	p._render_current_state()
	p.framebuffer.texture.changed.connect(func() -> void: p.published += 1)
	return v


func _shade(c: Color, p: int) -> Color:
	if p == 0:
		return c
	var gain := [128, 116, 103, 90, 77, 64][p] as int
	var r := (c.r8 * gain) >> 10
	var g := (c.g8 * gain) >> 9
	var b := (c.b8 * gain) >> 10
	return Color8((r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2))


func _rgb(c: Color) -> String:
	return str([c.r8, c.g8, c.b8])


func _frame(p: Witness, d: Vector2i, c: Vector2i) -> Array:
	var i := p.framebuffer.surface.image
	var hud := p.surface_renderer._avg_panels().tree
	return [i.get_pixelv(d), i.get_pixelv(c), hud.rect("DateWin"), hud.rect("TimeWin")]


func _trial(to_novel: bool, label: String, visible: bool, same: bool, bg: int, flags: int) -> void:
	var p := Witness.new()
	if not Isolation.attach(root, p):
		_assert(false, "attach")
		p.free()
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(VIEW)
	p.framebuffer.position = Vector2.ZERO
	var v := _seed(p, to_novel if same else not to_novel, to_novel, visible, flags, bg)
	var d := Vector2i(240, 200)
	var b := p.surface_renderer.subwin_rect("MesBack").get_center()
	var before := _frame(p, d, b)
	_press(KEY_ENTER)
	var pc0 := v.pc
	var wait0 := v.waiting_click
	var now := _frame(p, d, b)
	var had_draw := p.published == 1
	var received := p.enter_down == 1
	var frozen := p.framebuffer.surface.image.get_data()
	p._process(0.0)
	var held := v.pc == pc0 and frozen == p.framebuffer.surface.image.get_data()
	p._process(TICK)
	var p1 := _frame(p, d, b)
	var pc1 := v.pc
	var wait1 := v.waiting_click
	for _phase in range(5):
		p._process(TICK)
	var p6 := _frame(p, d, b)
	var pc6 := v.pc
	var wait6 := v.waiting_click
	if visible and not same:
		var frames := p.published
		_press(KEY_ENTER)
		p._process(0.0)
		_assert(v.pc == 8 and not v.waiting_click and p.published == frames
			and p.save_slot(0) == ERR_UNAVAILABLE, label + " settle holds confirm/save and zero delta")
	p._process(TICK)
	var pc7 := v.pc
	var wait7 := v.waiting_click
	_assert(received and had_draw and held, label + " actual receipt/texture submit/zero delta")
	if visible and not same:
		var conceal := 0 if to_novel else 5
		_assert(pc0 == 8 and not wait0 and pc1 == 8 and not wait1, label + " moving handoff owns next script wait")
		_assert(now[0] == _shade(BG, conceal) and now[1] == (PANEL if to_novel else _shade(BG, 5)),
			label + " starts from outgoing tint and Mes coverage")
		_assert(p1[0] == _shade(BG, 1 if to_novel else 4) and p1[1] == _shade(PANEL, 1 if to_novel else 4),
			label + " separate intermediate tint and overlap pixels")
		_assert(pc6 == 8 and not wait6 and pc7 == 10 and wait7 and p.published == 8,
			label + " six separately presented deliveries before one next wait")
		_assert(p6[0] == _shade(BG, 5 if to_novel else 0)
			and p6[1] == (_shade(BG, 5) if to_novel else PANEL), label + " target owns settled pixels")
		if bg == 100 and to_novel:
			_assert(now[2] == before[2] and now[3] == before[3] and now[2] != p1[2] and now[3] != p1[3],
				label + " outgoing calendar remains at p0 then follows own delivered step")
		if bg == 500:
			_assert(now[2] == before[2] and now[3] == before[3] and p1[2] == before[2] and p1[3] == before[3],
				label + " gated calendars stay absent")
	elif same:
		_assert(pc0 == 10 and wait0 and now[0] == before[0] and now[1] == before[1],
			label + " same mode does not add a fade or stop")
	else:
		_assert(pc0 == 8 and not wait0 and pc1 == 10 and wait1 and now[0] == BG and now[1] == BG,
			label + " hidden control has only the pre-existing one-delivery yield")
	print("PROBE170 ", label, " display=", DisplayServer.get_name(), " receipts=", p.enter_down, " submits=", p.published,
		" pc=", [pc0, pc1, pc6, pc7], " wait=", [wait0, wait1, wait6, wait7],
		" center=", [_rgb(before[0]), _rgb(now[0]), _rgb(p1[0]), _rgb(p6[0])],
		" overlap=", [_rgb(before[1]), _rgb(now[1]), _rgb(p1[1]), _rgb(p6[1])],
		" date_x=", [before[2].position.x, now[2].position.x, p1[2].position.x, p6[2].position.x],
		" time_x=", [before[3].position.x, now[3].position.x, p1[3].position.x, p6[3].position.x])
	p.free()


func _new_window_player() -> Witness:
	var p := Witness.new()
	if not Isolation.attach(root, p):
		p.free()
		return null
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(VIEW)
	p.framebuffer.position = Vector2.ZERO
	return p


func _calendar_partial() -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "partial calendar player attached")
		return
	var v := _seed(p, false, true, true, 1, 100)
	var r := p.surface_renderer
	v.screen_fx1 = false
	v.screen_fx2 = true
	r.request_calendar("SCREEN_FX1", false, false, p.build_avg_render_state())
	r.request_calendar("SCREEN_FX2", true, false, p.build_avg_render_state())
	p._process(TICK)
	var date := r.subwin_rect("DateWin")
	var time := r.subwin_rect("TimeWin")
	_assert(date.position.x < 0 and time.position.x < 640, "two independently visible calendar donors")
	_press(KEY_ENTER)
	_assert(r.subwin_rect("DateWin") == date and r.subwin_rect("TimeWin") == time,
		"mode entry cannot erase or replace either donor")
	p._process(TICK * 17.0)
	var h := r._avg_panels().tree
	_assert(v.pause_ticks == 4 and v.pc == 8 and r.subwin_rect("DateWin").position.x < date.position.x
		and h.visible("DateWin") and not h.visible("TimeWin"), "batch is one panel step, one quarter for each donor")
	_assert(not r.time_separator_visible(), "elapsed separator clock is independent of delivery-counted donors")
	var date_ink := false
	var rect := r.subwin_rect("DateWin").intersection(Rect2i(Vector2i.ZERO, VIEW))
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if p.framebuffer.surface.image.get_pixel(x, y) == _shade(DATE, 1):
				date_ink = true
				break
	_assert(date_ink, "an independently retained date pixel passes under the Novel tone")
	p.free()


func _input_continuity(right: bool) -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "mode input fixture attached")
		return
	var v := _seed(p, false, true, true, 3, 100)
	_press(KEY_ENTER)
	if right:
		for _delivery in range(6):
			p._process(TICK)
	var phase := v.pause_phase
	var ticks := v.pause_ticks
	_key(KEY_CTRL, true)
	_assert(p._forms.ctrl_skip_held(), "existing raw Ctrl lease can be received")
	_key(KEY_CTRL, false)
	if right:
		_button(p, MOUSE_BUTTON_RIGHT)
	else:
		_press(KEY_ESCAPE)
	Isolation.deliver_menu_phases(p)
	_assert(p.avg_menu_open and p.system_ui_renderer.menu_win.is_ready() and v.pc == 8
		and v.pause_phase == phase and v.pause_ticks == ticks, "existing Esc/right menu owns and freezes the preview")
	_press(KEY_ENTER)
	_assert(v.pc == 8 and not v.waiting_click, "menu confirm cannot consume upcoming dialogue")
	if right:
		_button(p, MOUSE_BUTTON_RIGHT)
	else:
		_press(KEY_ESCAPE)
	Isolation.deliver_menu_phases(p)
	_assert(not p.avg_menu_open and v.pause_phase == phase and v.pc == 8
		and not p._forms.ctrl_skip_held(), "menu cancel restores the same owner and leaves Ctrl released")
	p._process(TICK)
	_assert(v.pc == (10 if right else 8) and (v.waiting_click if right else v.pause_ticks == 4),
		"new AVG delivery uses the proper checkpoint after close")
	p.free()


func _mode_menu_rows(to_novel: bool, released: bool, protected: bool, right: bool) -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "mode MenuWin fixture attached")
		return
	var tag := "mode MenuWin novel=%s released=%s protected=%s right=%s" % [to_novel, released, protected, right]
	var v := _seed(p, not to_novel, to_novel, true, 3, 100)
	_set_protected_switch(v, to_novel, protected)
	for i in range(1, 10):
		p.surface_renderer._surface_cache["SR/Menu%02d" % i] = UrgalSurface.new(180, 120, Color.WHITE)
	_press(KEY_ENTER)
	if released:
		for i in range(v.MODE_SWITCH_STEPS + 1):
			p._process(TICK)
	var phase := v.Pause.MODE_SWITCH_RELEASED if released else v.Pause.MODE_SWITCH
	var ticks := v.pause_ticks
	_assert(v.pause_phase == phase and v.pc == 16 and v.dispatch_override == protected, tag + ": authored checkpoint")
	# The port's shared Auto shortcut must honor the same live native
	# state-5/state-1 action eligibility as the actual MenuWin row, not
	# toggle a hidden scheduled advance just after the handoff releases.
	_press(KEY_A)
	_assert(p.avg_auto_mode == not released and not p.avg_skip_mode and v.pc == 16
		and v.pause_phase == phase and v.pause_ticks == ticks, tag + ": keyboard Auto uses the same runtime mask")
	_press(KEY_A)
	_assert(not p.avg_auto_mode and not p.avg_skip_mode and v.pc == 16, tag + ": eligibility does not leave Auto latched")
	# Neither persistent-mode restriction nor its shortcut consumes the
	# independent physical Ctrl hold or its global release.
	_key(KEY_CTRL, true)
	_assert(p._forms.ctrl_skip_held(), tag + ": independent momentary Ctrl down")
	_key(KEY_CTRL, false)
	_assert(not p._forms.ctrl_skip_held() and not p.avg_skip_mode and v.pc == 16, tag + ": physical Ctrl release")
	if right:
		_button(p, MOUSE_BUTTON_RIGHT)
	else:
		_press(KEY_ESCAPE)
	var menu := p.system_ui_renderer.menu_win
	_assert(p.avg_menu_open and menu.phase == menu.Phase.OPENING, tag + ": normal modal opener")
	p._process(TICK)
	# A second opener while the modal moves is consumed, not reopened and not
	# forwarded to AVG. Use the other gesture so both genuine routes are tested.
	if right:
		_press(KEY_ESCAPE)
	else:
		_button(p, MOUSE_BUTTON_RIGHT)
	_assert(menu.phase == menu.Phase.OPENING and menu.slide_tick == 1
		and v.pause_phase == phase and v.pause_ticks == ticks, tag + ": moving modal keeps input ownership")
	Isolation.deliver_menu_phases(p)
	var expected := PackedStringArray(["title", "exit"] if released else ["skip", "auto", "title", "exit"])
	_assert(menu.get_focus_ids() == expected, tag + ": exact enabled row set")
	for row in menu.get_paint_rows():
		var id: String = row.id
		var rect: Rect2i = row.rect
		var enabled := expected.has(id)
		_assert(row.interactive == enabled and row.frame == (0 if enabled else 4)
			and (menu.hit_test(rect.get_center()) == id) == enabled,
			tag + ": matching tag hits and disabled art for " + id)
		if id == "auto":
			var mm := InputEventMouseMotion.new()
			mm.position = Vector2(rect.get_center())
			root.push_input(mm, true)
			_assert((menu.hovered_id == "auto") == enabled, tag + ": Window hover follows row eligibility")
			if released:
				_button(p, MOUSE_BUTTON_LEFT, rect.get_center())
				_assert(menu.is_ready() and menu.tree.capture.is_empty() and not p.avg_auto_mode,
					tag + ": disabled row never captures or activates")
	if released:
		if right:
			_button(p, MOUSE_BUTTON_RIGHT)
		else:
			_press(KEY_ESCAPE)
	else:
		# A truly enabled row takes the real press/release route, not just hits.
		_button(p, MOUSE_BUTTON_LEFT, Vector2i(249, 172))
		_assert(menu.phase == menu.Phase.CLOSING, tag + ": moving state's Auto row accepts click")
	Isolation.deliver_menu_phases(p)
	_assert(not p.avg_menu_open and p.avg_auto_mode == not released and v.pc == 16
		and v.pause_phase == phase and v.pause_ticks == ticks and not v.mode_switch_advance,
		tag + ": modal close leaves the frozen handoff and never injects a confirm")
	p.free()


func _user_hidden(hold_ctrl: bool, protected: bool) -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "user-hidden player attached")
		return
	var v := _seed(p, true, false, true, 0, 500)
	v.dispatch_override = protected
	_press(KEY_H)
	_assert(not p.avg_mes_visible and v.message_visible and not p.manual_mes_owns_input(),
		"real H user-hides Novel without replacing the script's panel flag")
	if hold_ctrl:
		_key(KEY_CTRL, true)
		_assert(p._forms.ctrl_skip_held() and p._skip_unprotected() != protected,
			"Ctrl and protection keep their pre-dispatch policy after H")
	var submissions := p.published
	_press(KEY_ENTER)
	_assert(p.mode_signal_dirtied and p.published == submissions + 1,
		"H-hidden mode signal still invalidates and publishes the presentation")
	_assert(v.pc == 10 and v.pause_phase == v.Pause.NONE and v.pause_ticks == 0 and v.waiting_click
		and not p.build_avg_render_state().mode_switch_input,
		"user-hidden shortcut keeps the old immediate wait and does not claim a transient save owner")
	_key(KEY_CTRL, false)
	p._process(TICK)
	_assert(v.pc == 10 and v.waiting_click and not p.avg_mes_visible and v.message_visible
		and not p.manual_mes_owns_input() and not p._forms.ctrl_skip_held(),
		"the normal next delivery retains the H-hidden owner and released Ctrl lease")
	p.free()

func _calendar_afterwards() -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "subsequent calendar command player attached")
		return
	var v := _seed(p, true, false, true, 3, 100)
	# The first dispatcher after visible 0x46 asks to hide only Date.
	v.code = PackedByteArray([1,0,0,0,0,0, 0x46,0, 1,0,0,0,0,0, 0x87,0, 0x49,0])
	_press(KEY_ENTER)
	for _delivery in range(6):
		p._process(TICK)
	var r := p.surface_renderer
	var h := r._avg_panels()
	var date := r.subwin_rect("DateWin")
	var time := r.subwin_rect("TimeWin")
	_assert(not h._calendar_mode_delivery and h.tree.visible("DateWin") and h.tree.visible("TimeWin"),
		"both independent calendar mode slide owners are settled before the next dispatcher")
	p._process(TICK)
	_assert(v.pc == 18 and v.waiting_click and not v.screen_fx1 and v.screen_fx2
		and r.subwin_rect("DateWin") == date and r.subwin_rect("TimeWin") == time,
		"later authored Date-off command starts at its normal pre-delivery position")
	p._process(3.0 * TICK)
	_assert(r.subwin_rect("DateWin").position.x == -int(date.size.x * 3 / 4)
		and r.subwin_rect("TimeWin") == time and not h._calendar_mode_delivery,
		"later normal calendar command consumes elapsed steps, not one mode-switch delivery")
	p.free()


func _retry_checkpoint() -> void:
	var p := _new_window_player()
	if p == null or not ClassDB.class_exists("UrgalHyCodec"):
		_assert(false, "native codec available for the generated save/load path")
		if p != null:
			p.free()
		return
	_seed(p, false, true, true, 3, 100) # Generated art only; install real Script provider below.
	var fixture = preload("res://tests/test_hy_vm_resume.gd")
	var source = fixture.Source.new()
	var builder: SceneTree = fixture.new()
	var header: PackedByteArray = builder.make_script().slice(0, 66)
	builder.free()
	var code := PackedByteArray([0x49, 0, 1, 0, 1, 0, 0, 0, 0x46, 0, 0x49, 0, 0x0f, 0])
	header.encode_u32(32, 14 + code.size())
	header.encode_u32(52, 14 + code.size())
	header.encode_u32(60, code.size())
	header.append_array(code)
	source.script_bytes = header
	p.vfs.mount_provider("Script", source)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	if not p.start_new_game("scr0001"):
		_assert(false, "start generated save fixture through loader")
		p.free()
		return
	var v := p.engine.vm
	v.active_bg = 100
	v.message_visible = true
	v.date_month = 11
	v.date_day = 27
	v.time_hour = 18
	v.time_minute = 30
	v.screen_fx1 = true
	v.screen_fx2 = true
	p._render_current_state()
	var was := _frame(p, Vector2i(240, 200), p.surface_renderer.subwin_rect("MesBack").get_center())
	_assert(v.waiting_click and v.pause_phase == v.Pause.NONE and p.save_slot(0) == OK,
		"legal pre-switch wait writes using existing save schema")
	_press(KEY_ENTER)
	p._process(TICK)
	_assert(p.engine.vm.pause_phase == v.Pause.MODE_SWITCH and p.save_slot(1) == ERR_UNAVAILABLE
		and p.surface_renderer._avg_panels()._calendar_mode_delivery,
		"transient rendered handoff cannot be serialized")
	if p.load_slot(0):
		var loaded := p.engine.vm
		p._process(TICK)
		var now := _frame(p, Vector2i(240, 200), p.surface_renderer.subwin_rect("MesBack").get_center())
		_assert(loaded != v and loaded.waiting_click and loaded.pause_phase == v.Pause.NONE and not loaded.novel_mode
			and was == now and not p.build_avg_render_state().mode_switch_input
			and not p.surface_renderer._avg_panels()._calendar_mode_delivery,
			"load from mid-handoff restores legal wait with no transient palette, owner, or calendar")
		_press(KEY_ENTER)
		p._process(TICK)
		_assert(p.engine.vm.pause_phase == v.Pause.MODE_SWITCH and p.start_new_game("scr0001")
			and p.engine.vm.waiting_click and p.engine.vm.pause_phase == v.Pause.NONE and not p.engine.vm.novel_mode
			and not p.build_avg_render_state().mode_switch_input
			and not p.surface_renderer._avg_panels()._calendar_mode_delivery,
			"new scene clears all in-flight visible handoff state")
	else:
		_assert(false, "existing loader accepts legal pre-switch checkpoint")
	p.free()


func _set_protected_switch(v: SR01ScriptVM, to_novel: bool, protected: bool) -> void:
	# Call 4A in the fixture script, as 49 independently clears protection.
	v.code = PackedByteArray([1, 0, int(protected), 0, 0, 0, 0x4a, 0,
		1, 0, int(to_novel), 0, 0, 0, 0x46, 0, 0x49, 0])


func _check_cut_target(p: Witness, to_novel: bool, tag: String) -> void:
	var r := p.surface_renderer
	var hud := r._avg_panels().tree
	_assert(p.framebuffer.surface.image.get_pixel(240, 200) == _shade(BG, 5 if to_novel else 0)
		and hud.visible("DateWin") == (not to_novel)
		and hud.visible("TimeWin") == (not to_novel)
		and not r._avg_panels()._calendar_mode_delivery, tag + ": settled panel and both calendar donors")


func _held_entry_cut(to_novel: bool, protected: bool, ctrl: bool) -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "entry cut fixture attached")
		return
	var v := _seed(p, not to_novel, to_novel, true, 3, 100)
	_set_protected_switch(v, to_novel, protected)
	if ctrl:
		_key(KEY_CTRL, true)
		_assert(p._forms.ctrl_skip_held(), "physical Ctrl lease established")
		_press(KEY_ENTER)
		_key(KEY_CTRL, false)
	else:
		p.avg_skip_mode = true
		p._process(1.0) # Existing AVG Skip owns this input, not a manual confirm.
	var tag := "entry cut novel=%s protected=%s ctrl=%s" % [to_novel, protected, ctrl]
	_assert(v.pc == 16 and v.pause_phase == v.Pause.MODE_SWITCH_RELEASED and not v.waiting_click
		and v.dispatch_override == protected and not p._forms.ctrl_skip_held(), tag + ": immediate authored cut still yields")
	_check_cut_target(p, to_novel, tag)
	p._process(0.0)
	_assert(v.pc == 16 and not v.waiting_click, tag + ": zero delivery does not dispatch")
	p.avg_skip_mode = true
	p.avg_auto_mode = true
	_press(KEY_ENTER)
	_assert(v.pc == 16 and not v.waiting_click and not p.avg_skip_mode and not p.avg_auto_mode,
		tag + ": state 1 confirm cancels latched modes but cannot consume next wait")
	p._process(TICK)
	_assert(v.pc == 18 and v.waiting_click and not v.dispatch_override,
		tag + ": first positive delivery exposes untouched authored wait")
	p.free()


func _confirm_during_handoff(to_novel: bool, protected: bool, mouse: bool, menu: bool) -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "confirm cut fixture attached")
		return
	var v := _seed(p, not to_novel, to_novel, true, 3, 100)
	_set_protected_switch(v, to_novel, protected)
	var fractional_calendar := to_novel and not protected and not mouse and not menu
	if fractional_calendar:
		# A separate slow donor can carry 0.8 ticks into this mode switch.
		p.surface_renderer.request_calendar("SCREEN_FX1", false, false, p.build_avg_render_state())
		p._process(TICK * 0.8)
	_press(KEY_ENTER)
	var tag := "confirm cut novel=%s protected=%s mouse=%s menu=%s" % [to_novel, protected, mouse, menu]
	_assert(v.pc == 16 and v.pause_phase == v.Pause.MODE_SWITCH and v.pause_ticks == 5
		and not v.waiting_click, tag + ": unskipped entry still starts the visible envelope")
	p.avg_skip_mode = true
	p.avg_auto_mode = true
	if mouse:
		_button(p, MOUSE_BUTTON_LEFT) # No moving UI control may acquire this gesture.
	else:
		_press(KEY_ENTER)
	_assert(v.pc == 16 and v.pause_ticks == 5 and not v.waiting_click
		and not p.surface_renderer.avg_has_capture() and not p.avg_skip_mode and not p.avg_auto_mode,
		tag + ": confirm only latches motion and clears persistent modes")
	p._process(0.0)
	_assert(v.pc == 16 and v.pause_ticks == 5, tag + ": zero-time delivery cannot use the latch")
	if menu:
		_press(KEY_ESCAPE)
		Isolation.deliver_menu_phases(p)
		_assert(p.avg_menu_open and v.pause_ticks == 5, tag + ": current preview freeze remains in force")
		_press(KEY_ESCAPE)
		Isolation.deliver_menu_phases(p)
		_assert(not p.avg_menu_open and v.pc == 16 and v.pause_ticks == 5,
			tag + ": ordinary MenuWin cancellation preserves the pending handoff")
	if fractional_calendar:
		p._process(TICK * 0.3)
		_assert(v.pc == 16 and v.pause_ticks == 5
			and p.surface_renderer._avg_panels()._calendar_mode_delivery,
			tag + ": earlier fractional calendar tick cannot consume the VM confirm")
		p._process(TICK * 0.7)
	else:
		p._process(TICK)
	if protected:
		_assert(v.pc == 16 and v.pause_phase == v.Pause.MODE_SWITCH and v.pause_ticks == 4
			and p.surface_renderer._avg_panels()._calendar_mode_delivery,
			tag + ": protected delivery advances normally; both panel and calendar reject cut")
		for i in range(5):
			p._process(TICK)
	_assert(v.pc == 16 and v.pause_phase == v.Pause.MODE_SWITCH_RELEASED and not v.waiting_click,
		tag + ": panel reaches state 1 before dispatching")
	_check_cut_target(p, to_novel, tag)
	p._process(TICK)
	_assert(v.pc == 18 and v.waiting_click and not v.dispatch_override,
		tag + ": the authored wait is still untouched on the next delivery")
	p.free()


func _late_skip_calendar_probe(arm: String, protected: bool) -> void:
	var p := _new_window_player()
	if p == null:
		_assert(false, "late skip calendar player attached")
		return
	var v := _seed(p, false, true, true, 3, 100)
	_set_protected_switch(v, true, protected)
	var r := p.surface_renderer
	var panels := r._avg_panels()
	var tag := "late-calendar arm=%s protected=%s" % [arm, protected]
	v.screen_fx1 = false
	r.request_calendar("SCREEN_FX1", false, false, p.build_avg_render_state())
	# An already-visible date donor advances to quarter 3 and keeps 0.8
	# ticks. The new VM phase has not spent any of its own accumulator.
	p._process(TICK * 1.8)
	_assert(is_equal_approx(panels._calendar_fraction, 0.8) and is_zero_approx(p._pause_elapsed)
		and panels._calendar_slides["DateWin"].level == 3, tag + ": genuine fractional donor")
	_press(KEY_ENTER)
	_assert(v.pc == 16 and v.pause_phase == v.Pause.MODE_SWITCH and v.pause_ticks == 5
		and not v.waiting_click and panels._calendar_mode_delivery, tag + ": initial live switch")
	if arm == "raw":
		_key(KEY_CTRL, true)
	elif arm == "confirm":
		_press(KEY_ENTER)
	elif arm == "persistent":
		for i in range(1, 10):
			r._surface_cache["SR/Menu%02d" % i] = UrgalSurface.new(180, 120, Color.WHITE)
		_press(KEY_ESCAPE)
		Isolation.deliver_menu_phases(p)
		var menu := p.system_ui_renderer.menu_win
		var row_at := Vector2i(-1, -1)
		for row in menu.get_paint_rows():
			if row.id == "skip" and row.interactive:
				var box: Rect2i = row.rect
				row_at = box.get_center()
		_assert(menu.is_ready() and row_at.x >= 0, tag + ": live Skip row")
		if row_at.x >= 0:
			_button(p, MOUSE_BUTTON_LEFT, row_at)
		Isolation.deliver_menu_phases(p)
	_assert(not p.avg_menu_open and p._forms.ctrl_skip_held() == (arm == "raw")
		and v.mode_switch_advance == (arm == "confirm") and p.avg_skip_mode == (arm == "persistent"),
		tag + ": one independently authenticated input arm")
	_assert(is_equal_approx(panels._calendar_fraction, 0.8) and is_zero_approx(p._pause_elapsed)
		and v.pc == 16 and v.pause_ticks == 5, tag + ": no AVG delivery between arm and sample")
	var before_ink := _late_skip_date_ink(p)
	var before_submits := p.published
	_assert(before_ink > 0, tag + ": initial stroke is on the submitted framebuffer")
	p._process(TICK * 0.3)
	var after_ink := _late_skip_date_ink(p)
	print("LATECAL stage=fractional arm=", arm, " protected=", protected, " phase=", v.pause_phase,
		" ticks=", v.pause_ticks, " ink=", [before_ink, after_ink], " position=", r.subwin_rect("DateWin").position,
		" submits=", p.published - before_submits, " vm_fraction=", p._pause_elapsed)
	_assert(v.pc == 16 and v.pause_phase == v.Pause.MODE_SWITCH and v.pause_ticks == 5 and not v.waiting_click,
		tag + ": VM has no positive tick yet")
	_assert(after_ink > 0 and panels.tree.visible("DateWin") and panels._calendar_mode_delivery,
		tag + ": pending cut cannot erase the remaining date stroke before VM release")
	p._process(TICK * 0.7)
	var cut := arm != "none" and not protected
	_assert(v.pc == 16 and not v.waiting_click
		and v.pause_phase == (v.Pause.MODE_SWITCH_RELEASED if cut else v.Pause.MODE_SWITCH)
		and v.pause_ticks == (0 if cut else 4), tag + ": real next tick consumes only an eligible cut")
	_assert(panels.tree.visible("DateWin") != cut, tag + ": calendar target agrees with cut")
	print("LATECAL stage=positive arm=", arm, " protected=", protected, " phase=", v.pause_phase,
		" ticks=", v.pause_ticks, " date_visible=", panels.tree.visible("DateWin"))
	_key(KEY_CTRL, false)
	p.free()


func _late_skip_date_ink(p: Witness) -> int:
	var area := p.surface_renderer.subwin_rect("DateWin").intersection(Rect2i(Vector2i.ZERO, VIEW))
	var ink := 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			if p.framebuffer.surface.image.get_pixel(x, y) == DATE:
				ink += 1
	return ink


func _run() -> void:
	root.content_scale_size = VIEW
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = VIEW
	_trial(true, "visible-mes-to-novel", true, false, 100, 3)
	_trial(false, "visible-novel-to-mes-gated", true, false, 500, 3)
	_trial(true, "hidden-mes-to-novel", false, false, 500, 0)
	_trial(false, "hidden-novel-to-mes", false, false, 500, 0)
	_trial(true, "same-visible-novel", true, true, 100, 3)
	_trial(false, "same-visible-mes", true, true, 100, 3)
	_calendar_partial()
	_input_continuity(false)
	_input_continuity(true)
	for to_novel in [false, true]:
		for protected in [false, true]:
			for released in [false, true]:
				_mode_menu_rows(to_novel, released, protected, to_novel != protected)
			_held_entry_cut(to_novel, protected, true)
			for mouse in [false, true]:
				_confirm_during_handoff(to_novel, protected, mouse, false)
		_held_entry_cut(to_novel, false, false)
	for arm in ["none", "raw", "confirm", "persistent"]:
		for protected in [false, true]:
			_late_skip_calendar_probe(arm, protected)
	_confirm_during_handoff(true, false, false, true)
	for held in [false, true]:
		for protected in [false, true]:
			_user_hidden(held, protected)
	_calendar_afterwards()
	_retry_checkpoint()
	print("PROBE170 failures=", failures)
	quit(0 if failures == 0 else 1)
