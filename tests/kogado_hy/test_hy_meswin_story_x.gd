extends SceneTree

## Opt-in port-only MesWin X animation at the authored a01 18:30 pause.
## After import and native build, use a disposable user data directory:
## KOGADO_SR_DIR= URGAL_SR_DIR=/path/to/original godot --headless --audio-driver Dummy \
##   --script res://tests/kogado_hy/test_hy_meswin_story_x.gd
## Selects Simple through Option so weather/actor phases cannot impersonate a crop.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const DT := 1.0 / 30
var p: KogadoHyMainPlayer

func _initialize() -> void:
	call_deferred("_run")

func key(code: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e, true)

func click(pos: Vector2i) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = Vector2(pos)
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		root.push_input(e, true)

func end(code: int) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
	quit(code)

func _await_wipe() -> bool:
	for _tick in range(240):
		if not p._page_wipe.active():
			return true
		await create_timer(DT).timeout
		p._process(DT)
	return false


func _select_simple() -> bool:
	var cfg := p.system_ui_renderer.config_layout
	click(p.surface_renderer.title_rect("config").get_center())
	if p.app_state != p.AppState.CONFIG_MENU or not (await _await_wipe()):
		return false
	click(cfg.rect("fx_simple").get_center())
	if not cfg.uses_authored_form or p.config_state.effect_mode != 1:
		return false
	click(cfg.rect("cfg_exit").get_center())
	return p.app_state == p.AppState.TITLE and (await _await_wipe())


func _wait_key(v: SR01ScriptVM) -> Array:
	return [v.pc, v.script_id, v.time_hour, v.time_minute, v.active_chars.duplicate(),
		v.active_bg, v.message_buffer, v.dialogue_log.size(), v.stack.duplicate(),
		v.waiting_click, v.revealing_text, v.pause_phase]


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty():
		printerr("Set URGAL_SR_DIR to a local original game and leave KOGADO_SR_DIR empty")
		quit(2)
		return
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK:
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	await process_frame
	if not (await _select_simple()):
		printerr("Couldn't select Simple using authored Option controls")
		await end(3)
		return
	click(p.surface_renderer.title_rect("start").get_center())
	for _tick in range(300):
		if p.app_state == p.AppState.AVG:
			break
		p._process(DT)
	var confirms := 0
	for tick in range(1400):
		var v := p.engine.vm
		if p.app_state != p.AppState.AVG or v == null or v.script_id != 1:
			break
		if v.pc == 1796 and v.waiting_click and not v.revealing_text and v.pause_phase == v.Pause.NONE \
				and v.current_scene_alias == "a01" and v.time_hour == 18 and v.time_minute == 30 \
				and v.date_month == 11 and v.date_day == 27 and v.active_bg == 1260:
			print("TARGET pc=", v.pc, " deliveries=", tick, " confirms=", confirms)
			await end(0 if _survey(v) else 4)
			return
		if v.waiting_click or (v.revealing_text and not v.dispatch_override and v.pause_phase != v.Pause.RELEASED):
			key(KEY_ENTER)
			confirms += 1
		p._process(DT)
		if tick % 10 == 0:
			await process_frame
	printerr("Target wait not reached through ordinary inputs")
	await end(5)


func _button(pos: Vector2i, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = Vector2(pos)
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	root.push_input(e, true)


func _move(pos: Vector2i, held := false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = Vector2(pos)
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(e, true)


func _need(ok: bool, label: String) -> bool:
	if not ok:
		printerr("MES_X_FAIL ", label)
	return ok


func _img(roi: Rect2i) -> PackedByteArray:
	return p.framebuffer.surface.image.get_region(roi).get_data()


func _settled_wait(v: SR01ScriptVM, fingerprint: Array) -> bool:
	return p.app_state == p.AppState.AVG and p.engine.vm == v and _wait_key(v) == fingerprint \
		and v.message_visible and not v.novel_mode and not p.avg_menu_open


func _oracle(hidden: Image, where: Rect2i, back: Rect2i, border: Rect2i, base: UrgalSurface,
		edge: UrgalSurface, opacity: int, phase: int) -> PackedByteArray:
	if phase == 5:
		return hidden.get_region(where).get_data()
	# Back uses its original source row at each retained destination row;
	# outside frame edges instead slide inward. Determine both surviving
	# destination intervals from the authored half-height, not runtime state.
	var canvas := UrgalSurface.from_image(hidden)
	canvas.partial_alpha_codec = p.framebuffer.surface.partial_alpha_codec
	var shift := phase * (back.size.y / 2) / 5
	var top_end := border.position.y + border.size.y / 2
	var bottom_start := top_end
	var first := border.position.y + shift
	var last := border.end.y - shift
	var bg_width := mini(back.size.x, base.get_width())
	var frame_width := mini(border.size.x, edge.get_width())
	canvas.blit_alpha(base, Rect2i(0, shift, bg_width, back.size.y - shift * 2),
		Vector2i(back.position.x, back.position.y + shift), opacity)
	canvas.image.blend_rect(edge.image, Rect2i(0, 0, frame_width, top_end - first),
		Vector2i(border.position.x, first))
	canvas.image.blend_rect(edge.image,
		Rect2i(0, bottom_start - border.position.y + shift, frame_width, last - bottom_start),
		Vector2i(border.position.x, bottom_start))
	return canvas.image.get_region(where).get_data()


func _survey(v: SR01ScriptVM) -> bool:
	var r := p.surface_renderer
	var ui := r._avg_panels()
	var back := r.subwin_rect("MesBack")
	var frame := r.subwin_rect("MesFrame")
	var box := back.merge(frame)
	var text := r.subwin_rect("MesText")
	var close := r.subwin_rect("MesLook").get_center()
	var guard := Rect2i(440, 140, 40, 40)
	var outside := guard.get_center()
	var bound := _wait_key(v)
	if not _need(ui.authored and p.config_state.effect_mode == 1 and p.avg_mes_visible \
			and _settled_wait(v, bound) and not v.rain_active and not r.is_transition_active() \
			and not r.stage_actors.motion_active() and back.size.y == frame.size.y \
			and back.position.y == frame.position.y and box.encloses(text) \
			and box.has_point(close) and not box.intersects(guard), "fully settled authentic MesWin geometry"):
		return false
	var base := r.load_surface(ui.tree.node("MesBack").state.asset)
	var edge := r.load_surface(ui.tree.node("MesFrame").state.asset)
	var opacity := p.config_state.message_box_alpha()
	if not _need(base != null and edge != null and opacity > 0 and opacity < 255 \
			and base.get_height() >= back.size.y and edge.get_height() >= frame.size.y, "real translucent and edge art"):
		return false
	var static_guard := _img(guard)
	var steady_text := _img(text)
	_move(close)
	_button(close, true)
	if not _need(_settled_wait(v, bound) and p.avg_mes_visible and r.avg_has_capture(), "X press alone only captures"):
		return false
	_move(outside, true)
	_button(outside, false)
	if not _need(_settled_wait(v, bound) and p.avg_mes_visible and not r.avg_has_capture() \
			and _img(text) == steady_text, "drag away and release does not close, retarget or advance"):
		return false
	var submissions := [0]
	var submitted := func() -> void: submissions[0] += 1
	p.framebuffer.texture.changed.connect(submitted)
	_move(close)
	_button(close, true)
	var before_release: int = submissions[0]
	_button(close, false)
	if not _need(submissions[0] == before_release + 1 and not p.avg_mes_visible \
			and p.manual_mes_owns_input() and p._manual_mes.concealed == 0 \
			and _settled_wait(v, bound) and _img(text) != steady_text, "matching release presents chrome-only phase zero"):
		return false
	var samples := [_img(box)]
	for phase in range(1, 6):
		var before: int = submissions[0]
		p._process(DT)
		if not _need(submissions[0] == before + 1 and p._manual_mes.concealed == phase \
				and _img(box) != samples.back() and _img(guard) == static_guard \
				and _settled_wait(v, bound) and not p.manual_mes_is_hidden(), "each distinct hide frame before handoff"):
			return false
		samples.append(_img(box))
		if phase == 3:
			click(outside)
			if not _need(not p.avg_mes_visible and _settled_wait(v, bound) \
					and _img(box) == samples.back(), "interior input cannot restore or advance"):
				return false
	var hidden := p.framebuffer.surface.image.duplicate()
	p._process(DT)
	if not _need(p.manual_mes_is_hidden() and not p.avg_mes_visible \
			and samples.back() == _img(box) and _settled_wait(v, bound), "separate hidden terminal/ready handoff"):
		return false
	for phase in range(6):
		if not _need(samples[phase] == _oracle(hidden, box, back, frame, base, edge, opacity, phase),
				"authored stage + layered crop at phase %d" % phase):
			return false
	var before_open: int = submissions[0]
	_button(outside, true)
	if not _need(p.avg_mes_visible and p.manual_mes_owns_input() and _settled_wait(v, bound) \
			and submissions[0] == before_open + 1 and _img(box) == samples[5], "restore press publishes blank start"):
		return false
	_button(outside, false)
	if not _need(submissions[0] == before_open + 1 and _settled_wait(v, bound), "restore release is consumed"):
		return false
	for phase in range(4, -1, -1):
		var before: int = submissions[0]
		p._process(DT)
		if not _need(submissions[0] == before + 1 and p._manual_mes.concealed == phase \
				and _img(box) == samples[phase] and _img(guard) == static_guard \
				and p.manual_mes_owns_input() and _settled_wait(v, bound), "one mirrored reopen submission per positive delivery"):
			return false
	var before_ready: int = submissions[0]
	p._process(DT)
	p.framebuffer.texture.changed.disconnect(submitted)
	if not _need(not p.manual_mes_owns_input() and p.avg_mes_visible and _img(text) == steady_text \
			and submissions[0] == before_ready + 1 and _settled_wait(v, bound), "steady text returns on separate ready delivery"):
		return false
	_button(outside, true)
	var advanced := _wait_key(v)
	_button(outside, false)
	p._process(DT)
	print("MES_X_AUTHORED crop=", [back.size, frame.size], " phases=6+6 submits=", submissions[0])
	return _need(advanced != bound and _wait_key(v) == advanced and p.engine.vm == v,
		"later independent click advances, its release and following delivery do not advance again")
