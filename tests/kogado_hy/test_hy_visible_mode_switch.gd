extends SceneTree
## Generated surfaces only: run the live opcode, scheduler, capture and AVG draw path.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TICK := 1.0 / 30.0
const BACK := Color8(32, 112, 184)
const STAGE := Color8(88, 72, 48)
const DATE := Color8(224, 64, 48)
const TIME := Color8(32, 208, 96)
var failures := 0
var checks := 0


class PaintProbe extends KogadoHyMainPlayer:
	var paints := 0

	func _render_current_state() -> void:
		paints += 1
		super._render_current_state()


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", msg)


func _shade(rgb: Color, phase: int) -> Color:
	if phase == 0:
		return rgb
	var gain := [128, 116, 103, 90, 77, 64][phase] as int
	var rr := (rgb.r8 * gain) >> 10
	var gg := (rgb.g8 * gain) >> 9
	var bb := (rgb.b8 * gain) >> 10
	return Color8((rr << 3) | (rr >> 2), (gg << 2) | (gg >> 4), (bb << 3) | (bb >> 2))


func _seed(p: KogadoHyMainPlayer, to_novel: bool, flags: int, bg: int, alpha: int, simple: bool) -> SR01ScriptVM:
	var v := SR01ScriptVM.new()
	p.engine.vm = v
	p._connect_vm_signals()
	p.surface_renderer.reset_calendar()
	p.app_state = p.AppState.AVG
	p.avg_mes_visible = true
	p.avg_menu_open = false
	p.avg_skip_mode = false
	p.avg_auto_mode = false
	p._forms.clear_ctrl_skip()
	p.config_state.effect_mode = int(simple)
	p.config_state.mes_alpha = alpha
	v.novel_mode = not to_novel
	v.message_visible = true
	v.message_buffer = "OLD INK MUST NOT BE DRAWN"
	v.active_bg = bg
	v.date_month = 11
	v.date_day = 27
	v.time_hour = 18
	v.time_minute = 30
	v.screen_fx1 = (flags & 1) != 0
	v.screen_fx2 = (flags & 2) != 0
	v.waiting_click = true
	v.code = PackedByteArray([1,0,int(to_novel),0,0,0, 0x46,0, 0x49,0])
	p.avg_visible_chars = v.message_buffer.length()
	p._render_current_state()
	return v


func _key(p: KogadoHyMainPlayer, key: int, down := true) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = down
	p._input(event)


func _pointer(p: KogadoHyMainPlayer, button: int) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.pressed = down
		event.position = p.framebuffer.get_global_rect().get_center()
		root.push_input(event, true)


func _assert_menu_capture(p: KogadoHyMainPlayer, to_novel: bool, released: bool, by_pointer: bool, prearmed := false) -> void:
	var v := _seed(p, to_novel, 3, 100, 0, false)
	p.advance_or_confirm()
	if released:
		for j in 6:
			p._process(TICK)
	var phase := v.pause_phase
	var remaining := v.pause_ticks
	var expected := v.Pause.MODE_SWITCH_RELEASED if released else v.Pause.MODE_SWITCH
	check(phase == expected and v.pc == 8, "real entered menu control phase")
	if prearmed:
		_key(p, KEY_ENTER)
		check(v.mode_switch_advance, "confirm may arm motion before MenuWin owns delivery")
	_key(p, KEY_CTRL)
	check(p._forms.ctrl_skip_held(), "raw Ctrl remains eligible in either pre-menu phase")
	if by_pointer:
		_pointer(p, MOUSE_BUTTON_RIGHT)
	else:
		_key(p, KEY_ESCAPE)
	check(p.avg_menu_open and not p._forms.ctrl_skip_held(), "native Esc/right route permits MenuWin and clears raw Ctrl")
	p._process(1.0)
	check(p.system_ui_renderer.menu_win.is_ready() and v.pc == 8 and v.pause_phase == phase
		and v.pause_ticks == remaining, "existing MenuWin owns delivery and does not spend the port's frozen phase")
	_key(p, KEY_CTRL)
	_key(p, KEY_ENTER)
	check(not p._forms.ctrl_skip_held() and v.mode_switch_advance == prearmed and v.pc == 8,
		"open MenuWin preserves a prior confirm without leaking a new AVG press")
	if by_pointer:
		_pointer(p, MOUSE_BUTTON_RIGHT)
	else:
		_key(p, KEY_ESCAPE)
	p._process(1.0)
	check(not p.avg_menu_open and v.pc == 8 and v.pause_phase == phase and v.pause_ticks == remaining
		and not p.surface_renderer.avg_has_capture(), "close resumes same owner with no stale capture")
	p._process(TICK)
	if released:
		check(v.pc == 10 and v.waiting_click, "released owner dispatches one wait only after MenuWin closes")
	elif prearmed:
		check(v.pc == 8 and v.pause_phase == v.Pause.MODE_SWITCH_RELEASED and not v.waiting_click,
			"prearmed confirm survives cancel and cuts only after AVG owns a nonzero delivery")
		p._process(TICK)
		check(v.pc == 10 and v.waiting_click, "prearmed confirm cannot consume next wait")
	else:
		check(v.pc == 8 and v.pause_ticks == remaining - 1, "moving owner continues without a lost calendar phase")


func _pixel(p: KogadoHyMainPlayer, pos: Vector2i) -> Color:
	return p.framebuffer.surface.image.get_pixelv(pos)


func _phase(p: KogadoHyMainPlayer, v: SR01ScriptVM, phase: int, flags: int, bg: int, transparency: int, tag: String) -> void:
	var s := p.surface_renderer
	var hud := s._avg_panels()
	var cut := phase if v.novel_mode else 5 - phase
	var back := s.subwin_rect("MesBack")
	var trim := s.subwin_rect("MesFrame")
	var x := trim.position.x + 5
	var y := trim.position.y
	var h := trim.size.y
	var reach := 12 * cut
	check(v.pc == 8 and v.pause_phase == v.Pause.MODE_SWITCH and v.pause_ticks == 5 - phase, tag + " exact VM and paint phase")
	check(not v.waiting_click and v.message_buffer.is_empty() and not v.step()
		and p.save_slot(0) == ERR_UNAVAILABLE, tag + " old ink, click and save blocked")
	check(hud.tree.visible("MesWin") and hud.tree.visible("NovelWin")
		and not hud.tree.visible("MesWait") and not hud.tree.visible("NovelWait"), tag + " two envelopes, no book")
	check(s.hit_test_avg(s.subwin_rect("MesLook").get_center(), p.build_avg_render_state(), true).type == "none"
		and not s.avg_has_capture(), tag + " no new button capture")
	check(_pixel(p, Vector2i(240, 200)) == _shade(STAGE, cut), tag + " background tone")
	if cut < 5:
		check(_pixel(p, Vector2i(x, y + reach)) == _shade(Color.RED, cut)
			and _pixel(p, Vector2i(x, y + h - reach - 1)) == _shade(Color.GREEN, cut), tag + " inset outer edge source")
		if cut > 0:
			check(_pixel(p, Vector2i(x, y + reach - 1)) == _shade(STAGE, cut)
				and _pixel(p, Vector2i(x, y + h - reach)) == _shade(STAGE, cut), tag + " no strips outside moving clip")
		var base := STAGE if transparency == 100 else BACK
		if transparency == 25:
			# The existing RGBA8 display profile converts Q7 96 to 191/255
			# and blends the port bytes before applying the Novel RGB565 tone.
			var blend := STAGE.lerp(BACK, 191.0 / 255.0)
			base = Color8(int(blend.r * 255), int(blend.g * 255), int(blend.b * 255))
		check(_pixel(p, back.get_center()) == _shade(base, cut), tag + " fixed opacity before tone")
	else:
		check(_pixel(p, back.get_center()) == _shade(STAGE, cut), tag + " fully concealed Mes reveals shaded scene")
	var level := clampi(4 - phase if v.novel_mode else phase, 0, 4)
	for i in 2:
		var id := ["DateWin", "TimeWin"][i] as String
		var rect := hud.tree.rect(id)
		var target := bg == 100 and (flags & (1 << i)) != 0
		var want_level := level if target else 0
		var wanted_x := -int(rect.size.x * (4 - want_level) / 4) if i == 0 else 640 - int(rect.size.x * want_level / 4)
		var wanted_y := -int(rect.size.y * (4 - want_level) / 4)
		check(rect.position == Vector2i(wanted_x, wanted_y)
			and hud.tree.visible(id) == (want_level > 0), tag + " " + id + " independent phase and gate")
		if want_level > 0:
			var seen := false
			var view := rect.intersection(Rect2i(0, 0, 640, 480))
			var color := _shade(DATE if i == 0 else TIME, cut)
			for yy in range(view.position.y, view.end.y):
				for xx in range(view.position.x, view.end.x):
					if _pixel(p, Vector2i(xx, yy)) == color:
						seen = true
						break
				if seen:
					break
			check(seen, tag + " " + id + " is drawn under the Novel gain")


func _run() -> void:
	var p := PaintProbe.new()
	if not Isolation.attach(root, p):
		quit(1)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	var r := p.surface_renderer
	for b in [100, 500]:
		r._surface_cache["EvBG/srbg%03d" % b] = UrgalSurface.new(640, 480, STAGE)
	r._surface_cache["SR/MesBack"] = UrgalSurface.new(540, 120, BACK)
	var frame := UrgalSurface.new(545, 120, Color.TRANSPARENT)
	frame.image.fill_rect(Rect2i(0,0,545,1), Color.RED)
	frame.image.fill_rect(Rect2i(0,119,545,1), Color.GREEN)
	r._surface_cache["SR/MesFrame"] = frame
	r._surface_cache["SR/CalDateNum"] = UrgalSurface.new(26, 240, DATE)
	r._surface_cache["SR/CalTimeNum"] = UrgalSurface.new(22, 260, TIME)
	r._surface_cache["SR/CalSlash"] = UrgalSurface.new(19, 26, DATE)
	r._surface_cache["SR/CalWeek"] = UrgalSurface.new(80, 140, DATE)
	r._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, TIME)
	for direction in [false, true]:
		for row in [[0, 100, 0, false], [1, 100, 100, true],
				[2, 100, 0, true], [3, 100, 25, false], [3, 500, 0, false]]:
			var flags := int(row[0])
			var bg := int(row[1])
			var transparency := int(row[2])
			var v := _seed(p, direction, flags, bg, transparency, row[3])
			p.advance_or_confirm()
			for j in 6:
				var tag := "%s %s phase %d" % [direction, row, j]
				_phase(p, v, j, flags, bg, transparency, tag)
				if j == 0:
					_key(p, KEY_H)
					var before := p.framebuffer.surface.image.get_data()
					var paints := p.paints
					p._process(0.0)
					p._process(TICK / 2.0)
					check(v.pause_ticks == 5 and p.framebuffer.surface.image.get_data() == before
						and not p.avg_auto_mode and not p.avg_menu_open and p.avg_mes_visible
						and p.paints == paints, tag + " zero/subtick causes no extra paint")
					p._process(TICK / 2.0)
					check(p.paints == paints + 1, tag + " a delivered phase paints once")
				else:
					var paints := p.paints
					p._process(TICK * 17 if j == 1 else TICK)
					check(p.paints == paints + 1, tag + " phase or terminal paints once even for batched delivery")
			check(v.pc == 8 and v.pause_phase == v.Pause.MODE_SWITCH_RELEASED
				and p.build_avg_render_state().mode_switch_step == -1 and p.save_slot(0) == ERR_UNAVAILABLE,
				"settled target is painted before script release")
			p._process(0.0)
			check(v.pc == 8 and not v.waiting_click, "release zero delivery cannot dispatch")
			p._process(TICK)
			check(v.pc == 10 and v.waiting_click and not p.mode_switch_owns_input(),
				"next positive delivery exposes click wait once")

	# A previously running DateWin close and TimeWin open have distinct
	# donors. On the mode change the date continues and the time reverses
	# without either jumping to a default end point.
	var mid := _seed(p, true, 1, 100, 0, false)
	mid.screen_fx1 = false
	mid.screen_fx2 = true
	r.request_calendar("SCREEN_FX1", false, false, p.build_avg_render_state())
	r.request_calendar("SCREEN_FX2", true, false, p.build_avg_render_state())
	p._process(TICK)
	var prior_date := r.subwin_rect("DateWin")
	var prior_time := r.subwin_rect("TimeWin")
	p.advance_or_confirm()
	check(mid.pause_phase == mid.Pause.MODE_SWITCH and r.subwin_rect("DateWin") == prior_date
		and r.subwin_rect("TimeWin") == prior_time, "keep two distinct in-flight calendar positions on mode change")
	p._process(TICK)
	check(r.subwin_rect("DateWin").position.x < prior_date.position.x
		and not r._avg_panels().tree.visible("TimeWin"), "continue date close and reverse partial time opening")
	for j in 6:
		p._process(TICK)

	for dir in [false, true]:
		for latch in ["button-at-entry", "ctrl-at-entry", "ctrl-during"]:
			for protected in [false, true]:
				var v := _seed(p, dir, 3, 100, 0, true)
				v.dispatch_override = protected
				if latch == "button-at-entry":
					p.avg_skip_mode = true
				elif latch == "ctrl-at-entry":
					_key(p, KEY_CTRL)
				p.advance_or_confirm()
				if latch == "ctrl-during":
					p._process(TICK)
					check(v.pause_ticks == 4 and v.pause_phase == v.Pause.MODE_SWITCH, "ordinary phase starts before late Ctrl")
					_key(p, KEY_CTRL)
					p._process(0.0)
					check(v.pause_ticks == 4 and v.pause_phase == v.Pause.MODE_SWITCH, "late Ctrl needs a positive delivery")
					p._process(TICK)
					if protected:
						check(v.pause_ticks == 3 and v.pause_phase == v.Pause.MODE_SWITCH, "protected mode rejects late Ctrl cut")
						for j in 4:
							p._process(TICK)
				check(v.pc == 8 and v.pause_phase == v.Pause.MODE_SWITCH_RELEASED and not v.waiting_click,
					"physical skip and protection preserve the separate yield " + latch)
				p._process(0.0)
				check(v.pc == 8 and not v.waiting_click, "zero after physical input still holds")
				_key(p, KEY_CTRL, false)
				p._process(TICK)
				check(v.pc == 10 and v.waiting_click, "once-only positive handoff")
		for protected in [false, true]:
			var v := _seed(p, dir, 3, 100, 0, false)
			v.dispatch_override = protected
			p.advance_or_confirm()
			p.avg_auto_mode = true
			p.avg_skip_mode = true
			_pointer(p, MOUSE_BUTTON_LEFT)
			check(v.pause_ticks == 5 and v.mode_switch_advance and v.pc == 8
				and not p.avg_auto_mode and not p.avg_skip_mode, "background click latches only state-5 motion cut")
			p._process(0.0)
			check(v.pause_ticks == 5 and v.pc == 8, "confirm cannot dispatch on input or zero delivery")
			p._process(TICK)
			if protected:
				check(v.pause_ticks == 4 and v.pause_phase == v.Pause.MODE_SWITCH, "protected mode rejects confirm cut")
				for j in 5:
					p._process(TICK)
			check(v.pc == 8 and v.pause_phase == v.Pause.MODE_SWITCH_RELEASED and not v.waiting_click,
				"panels can settle before any new script step")
			p.avg_auto_mode = true
			p.avg_skip_mode = true
			_key(p, KEY_ENTER)
			check(v.pc == 8 and not v.waiting_click and not p.avg_auto_mode and not p.avg_skip_mode,
				"ready Enter stops latches but cannot claim the next click wait")
			p._process(TICK)
			check(v.pc == 10 and v.waiting_click and not v.mode_switch_advance, "pending next WAIT is still exposed")
		for released in [false, true]:
			for pointer in [false, true]:
				_assert_menu_capture(p, dir, released, pointer)
		_assert_menu_capture(p, dir, false, dir, true)
	print("Visible mode switch: %d checks, %d failures" % [checks, failures])
	p.free()
	quit(0 if failures == 0 else 1)
