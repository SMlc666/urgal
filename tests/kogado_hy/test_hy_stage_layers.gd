extends SceneTree
## Synthetic asset resolution / calendar gates, plus optional original A01.
## Never write to the original resource directory or an existing player profile.
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(UrgalVFS.new(), fb)
	var base := UrgalSurface.new(640, 480, Color8(221, 175, 139))
	sr._surface_cache["EvBG/srbg585"] = base
	sr._surface_cache["EvBG/srbg360"] = UrgalSurface.new(640, 480, Color.GREEN)
	sr._surface_cache["EvBG/srbg1585"] = UrgalSurface.new(640, 480, Color.MAGENTA)
	for code in [585, 1585, 2585, 3585]:
		check(sr._resolve_bg_surface(code) == base, "resolve packed code %d via its base, not a raw file alias" % code)
	check(sr._resolve_bg_surface(2360) == sr._surface_cache["EvBG/srbg360"], "ordinary packed stage")
	check(sr._resolve_bg_surface(1998) == null, "no modulo fallback for special backgrounds")
	var ui := sr._avg_panels()
	var state := {"date_month": 11, "date_day": 27, "time_hour": 18, "time_minute": 0}
	for c in [[2360, false, true], [1585, false, false], [499, false, true],
			[500, false, false], [360, true, false], [360, false, true]]:
		state.bg_id = c[0]
		state.novel_mode = c[1]
		ui.draw_calendar(fb.surface, state)
		check(ui.tree.visible("DateWin") == c[2] and ui.tree.visible("TimeWin") == c[2],
			"date and time visibility: bg=%s novel=%s" % [c[0], c[1]])
	state.bg_id = 1585
	state.novel_mode = true
	state.mes_visible = true
	for color in [Color8(221, 175, 139), Color8(221, 175, 139), Color8(11, 80, 251)]:
		base.image.fill(color)
		sr.render_avg_frame(state)
		check(_word(fb.surface.image.get_pixel(320, 100)) == ((_word(color) & 0xf7de) >> 1),
			"NovelWin uses the current composited RGB565 input, including repeated frames")
		check(base.image.get_pixel(320, 100) == color, "source art remains unmodified")
	state.mes_visible = false
	sr.render_avg_frame(state)
	check(fb.surface.image.get_pixel(320, 100) == base.image.get_pixel(320, 100), "hidden NovelWin has no tone")
	fb.free()
	var dir := OS.get_environment("URGAL_SR_DIR")
	if dir.is_empty():
		dir = OS.get_environment("KOGADO_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("Hy stage layers failures=", failures)
	quit(1 if failures else 0)


func _word(c: Color) -> int:
	return ((c.r8 >> 3) << 11) | ((c.g8 >> 2) << 5) | (c.b8 >> 3)


func _real(dir: String) -> void:
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p) or (not p.engine.is_booted and p.boot_game(dir) != OK):
		check(false, "isolated boot")
		p.free()
		return
	p.set_process(false)
	await process_frame
	var vm := p.engine.vm
	var sr := p.surface_renderer
	var press := InputEventMouseButton.new()
	var bounds := p.framebuffer.get_global_rect()
	var ratio := minf(bounds.size.x / 640.0, bounds.size.y / 480.0)
	press.position = bounds.get_center() + (Vector2(sr.title_rect("start").get_center()) - Vector2(320, 240)) * ratio
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	root.push_input(press, true)
	press = press.duplicate()
	press.pressed = false
	root.push_input(press, true)
	check(p.app_state == p.AppState.AVG and vm.script_id == 1, "window Start enters A01")
	# The scheduler owns the two pre-dialogue waits. Follow the live render
	# path, without changing the PC, skipping a wait, or clicking through text.
	for i in range(40):
		if vm.waiting_click:
			break
		p._process(0.5)
	check(vm.pc == 134 and vm.waiting_click and vm.novel_mode and vm.active_bg == 1585,
		"original A01 first wait retains the packed code")
	var art := UrgalSurface.from_bytes(p.vfs.read_bytes("EvBG/srbg585"))
	if art == null:
		check(false, "original letter asset")
	else:
		var image := p.framebuffer.surface.image
		for point in [Vector2i(321, 96), Vector2i(112, 339), Vector2i(516, 308), Vector2i(606, 410)]:
			var word := _word(art.image.get_pixelv(point))
			check(word != 0 and _word(image.get_pixelv(point)) == ((word & 0xf7de) >> 1),
				"letter art and native steady tone at %s" % point)
	var ui := sr._avg_panels()
	check(not ui.tree.visible("DateWin") and not ui.tree.visible("TimeWin"), "calendar absent at letter wait")
	check(p.system_data.is_cg_unlocked(85), "resolved CG 585 unlocks its own bit, not 1585")
	p.audio_mgr.stop_all()
	p.free()
