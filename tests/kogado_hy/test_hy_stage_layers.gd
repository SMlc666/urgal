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


func _opcode(vm: SR01ScriptVM, op: int, args: Array) -> void:
	vm.stack.assign([777])
	for arg in args:
		vm.stack.append(int(arg))
	vm.code = PackedByteArray([op, 0])
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack == [777], "%02x operand count" % op)


func _stage_events(sr: HySurfaceRenderer, fb: UrgalFramebuffer) -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.surface_renderer = sr
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	vm.reset_execution()
	vm.stage_command.connect(p._on_vm_stage)
	var events := []
	vm.stage_command.connect(func(cmd, args): events.append([cmd, args]))
	vm.active_bg = 2360
	vm.date_month = 11
	vm.date_day = 27
	vm.time_hour = 18
	vm.time_minute = 0
	var ui := sr._avg_panels()
	check(vm.screen_fx1 and vm.screen_fx2, "native reset enables both calendar panels")
	for c in [[0x87, -7, false, true], [0x89, 1, false, false], [0x86, 1, true, false], [0x88, 1, true, true]]:
		events.clear()
		_opcode(vm, c[0], [c[1]])
		_opcode(vm, c[0], [0])
		check(events.size() == 1 and events[0][1] == [c[0] % 2 == 0, true], "only changed flags signal, nonzero snaps %02x" % c[0])
		ui.draw_calendar(fb.surface, p.build_avg_render_state())
		check(ui.tree.visible("DateWin") == c[2] and ui.tree.visible("TimeWin") == c[3], "independent calendar flags %02x" % c[0])

	_opcode(vm, 0x87, [0])
	_opcode(vm, 0x89, [0])
	check(not ui.tick_calendar(1.0 / 60.0, false), "half a logical tick is not a slide step")
	for positions in [[Vector2i(-20, -10), Vector2i(580, -6)], [Vector2i(-41, -20), Vector2i(600, -13)]]:
		check(ui.tick_calendar(1.0 / 60.0 if positions[0].x == -20 else 1.0 / 30.0, false), "calendar tick")
		ui.draw_calendar(fb.surface, p.build_avg_render_state())
		check(ui.tree.rect("DateWin").position == positions[0] and ui.tree.rect("TimeWin").position == positions[1],
			"four-step diagonal motion, including odd-sized panel rounding")
	_opcode(vm, 0x86, [0])
	_opcode(vm, 0x86, [1])
	ui.tick_calendar(1.0 / 30.0, false)
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(ui.tree.rect("DateWin").position == Vector2i(-20, -10) and ui.tree.rect("TimeWin").position == Vector2i(620, -19),
		"reverse in place, duplicate immediate request does not interrupt")
	ui.tick_calendar(1.0 / 30.0, false)
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(ui.tree.rect("DateWin").position == Vector2i.ZERO and not ui.tree.visible("TimeWin"), "independent endpoints")
	_opcode(vm, 0x88, [0])
	ui.tick_calendar(0.0, true)
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(ui.tree.rect("TimeWin").position == Vector2i(559, 0) and ui.tree.visible("TimeWin"), "skip snaps the slide")
	vm.novel_mode = true
	_opcode(vm, 0x87, [0])
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(not ui.tree.visible("DateWin") and not ui.tree.visible("TimeWin"), "novel suppression")
	vm.novel_mode = false
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(not ui.tree.visible("DateWin") and ui.tree.visible("TimeWin"), "suppression does not reset requests")

	# Both shifts move the entire pending bank and drop one edge,
	# even if all slots are occupied. Verify the actual old pixels of the
	# following wipe independently, not by re-rendering the same dictionary.
	sr._surface_cache["EvBG/srbg365"] = UrgalSurface.new(640, 480, Color.GREEN)
	sr._surface_cache["EvBG/srbg361"] = UrgalSurface.new(640, 480, Color8(221, 175, 139))
	for id in [1, 2, 3]:
		sr._surface_cache["EvCG/srchr%03d" % id] = UrgalSurface.new(8, 8, [Color.RED, Color.BLUE, Color.YELLOW][id - 1])
	for c in [[0x84, [-1, 1, 2], [Color.GREEN, Color.RED, Color.BLUE]],
			[0x85, [2, 3, -1], [Color.BLUE, Color.YELLOW, Color.GREEN]]]:
		vm.place_id = 1
		vm.pending_chars.assign([1, 2, 3])
		_opcode(vm, 0x62, [2360, -1])
		check(p.build_avg_render_state().stage_asset == 365, "old variant is wet dusk")
		vm.place_id = 0
		vm.pending_bg = 1361
		_opcode(vm, c[0], [])
		check(vm.active_chars == c[1] and vm.pending_chars == c[1] and vm.active_bg == 2360, "full bank shift %02x" % c[0])
		vm.pending_chars.fill(-1)
		_opcode(vm, 0x61, [14])
		check(sr.is_transition_active(), "shift then immediate transition")
		check(p.build_avg_render_state().stage_asset == 361, "new variant is dry dusk")
		var before := sr._prev_stage_surface.image
		for slot in range(3):
			check(before.get_pixel(160 + slot * 160, 476) == c[2][slot], "old packed BG and shifted slot %02x/%d" % [c[0], slot])
		sr.set_transition_progress(1.0)
		sr.render_avg_frame(p.build_avg_render_state())
		check(fb.surface.image.get_pixel(320, 476) == Color8(221, 175, 139), "next packed BG with cleared bank")
	p.free()


func _run() -> void:
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(UrgalVFS.new(), fb)
	var base := UrgalSurface.new(640, 480, Color8(221, 175, 139))
	sr._surface_cache["EvBG/srbg585"] = base
	sr._surface_cache["EvBG/srbg360"] = UrgalSurface.new(640, 480, Color.CYAN)
	sr._surface_cache["EvBG/srbg1585"] = UrgalSurface.new(640, 480, Color.MAGENTA)
	for code in [585, 1585, 2585, 3585]:
		check(sr._resolve_bg_surface(code) == base, "resolve packed code %d via its base, not a raw file alias" % code)
	check(sr._resolve_bg_surface(2360) == sr._surface_cache["EvBG/srbg360"], "ordinary packed stage")
	check(sr._resolve_bg_surface(1998) == null, "no modulo fallback for special backgrounds")
	for c in [[5, 366], [6, 367], [9, 367], [10, 364], [16, 364], [17, 365], [18, 365], [19, 366]]:
		var variant := HySurfaceRenderer.stage_variant(2360, c[0], 2)
		check(variant.stage_asset == c[1] and variant.perspective_rain, "weather and period at %s" % c[0])
	for c in [[1360, 2, 365], [2360, 1, 365], [2360, 0, 361], [1585, 2, 585], [-2, 2, -2]]:
		var variant := HySurfaceRenderer.stage_variant(c[0], 18, c[1])
		check(variant.stage_asset == c[2] and not variant.perspective_rain, "do not leak perspective rain: %s" % [c])
	check(sr._resolve_stage_surface(367) == sr._surface_cache["EvBG/srbg360"], "missing period falls back to day")
	sr._surface_cache["EvBG/srbg365"] = base
	check(sr._resolve_stage_surface(367) == base, "wet alternate precedes day fallback")
	_stage_masks(sr, UrgalSurface.new(640, 480, Color.BLACK))
	# The character-bank probe below needs its own unmasked synthetic stage.
	sr._surface_cache.erase("SR/StageMaskT")
	sr._surface_cache.erase("SR/StageMaskB")
	sr._surface_cache.erase(HyOriginalLayout.get_fade_mask_path(3))
	sr.clear()
	var rain := HyRainEffect.new()
	rain.x.fill(0)
	rain.y.fill(0)
	rain.x[0] = 480
	rain.x[25] = 320
	rain.render_perspective(fb.surface, 0)
	check(fb.surface.image.get_pixel(520, 120).r8 == 32 and fb.surface.image.get_pixel(480, 120).r8 == 0,
		"effect 6 projects streaks away from centre")
	check(fb.surface.image.get_pixel(320, 120).r8 == 0, "tier zero has exactly 25 drops")
	_stage_events(sr, fb)
	var ui := sr._avg_panels()
	var state := {"date_month": 11, "date_day": 27, "time_hour": 18, "time_minute": 0}
	for c in [[-2, false, false], [-3, false, false], [2360, false, true], [1585, false, false], [499, false, true],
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


func _stage_masks(sr: HySurfaceRenderer, dst: UrgalSurface) -> void:
	# Use unequal heights so the bottom anchor cannot be a baked Y coordinate.
	var top := UrgalSurface.new(640, 3, Color.RED)
	var bottom := UrgalSurface.new(640, 5, Color.BLUE)
	top.image.set_pixel(0, 2, Color8(255, 0, 0, 128))
	sr._surface_cache["SR/StageMaskT"] = top
	sr._surface_cache["SR/StageMaskB"] = bottom
	sr._surface_cache["EvCG/srchr001"] = UrgalSurface.new(2, 4, Color.YELLOW)
	var state := {"bg_id": 2360, "stage_asset": 360, "novel_mode": true, "chars": [-1, 1, -1]}
	sr._render_stage_to(dst, state)
	check(dst.image.get_pixel(0, 0) == Color.RED and dst.image.get_pixel(0, 3) == Color.CYAN,
		"upper mask attached to stage, not calendar or text")
	var edge := dst.image.get_pixel(0, 2)
	check(abs(edge.r8 - 128) <= 1 and abs(edge.g8 - 127) <= 1, "mask alpha blends over stage")
	check(dst.image.get_pixel(0, 474) == Color.CYAN and dst.image.get_pixel(0, 475) == Color.BLUE,
		"lower mask anchored by runtime height")
	check(dst.image.get_pixel(319, 479) == Color.YELLOW, "characters above masks")
	sr.snapshot_stage_for_transition(state, 0)
	for code in [997, 998, 999, -2, -3]:
		sr._render_stage_to(dst, {"bg_id": code, "stage_asset": 10 if code == 997 else code})
		check(dst.image.get_pixel(0, 0) != Color.RED and dst.image.get_pixel(0, 479) != Color.BLUE,
			"special stage has no masks: %d" % code)
	sr._render_stage_to(dst, {"bg_id": 1585, "stage_asset": 585})
	check(dst.image.get_pixel(0, 0) != Color.RED and dst.image.get_pixel(0, 479) != Color.BLUE,
		"CG must not inherit stage masks")
	check(sr._prev_stage_surface.image.get_pixel(0, 0) == Color.RED, "transition source retains its own masks")
	# A uniform half fade must use the same coefficient across the frame
	# even with a mask available for the numeric selector.
	sr._surface_cache[HyOriginalLayout.get_fade_mask_path(3)] = UrgalSurface.new(640, 480, Color.BLACK)
	sr.snapshot_stage_for_transition({"bg_id": -2}, 3, true)
	sr.set_transition_progress(0.5)
	sr.render_avg_frame({"bg_id": -3, "mes_visible": false})
	for point in [Vector2i(8, 8), Vector2i(320, 240), Vector2i(615, 458)]:
		check(sr.framebuffer.surface.image.get_pixelv(point) == Color8(127, 127, 127), "uniform stage midpoint")
	sr.set_transition_progress(1.0)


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
	check(p.app_state == p.AppState.TITLE_ENTRY, "submitted Start owns a separate screen before AVG")
	var title := p.framebuffer.surface.image.duplicate()
	var original_pc := vm.pc
	p._process(16.0 / 30.0)
	check(p.framebuffer.surface.image.get_pixel(320, 240).r8 == title.get_pixel(320, 240).r8 >> 1, "halfway from title to Wait")
	check(p.handle_logical_click(sr.title_rect("start").get_center()).is_empty() and not p.submit_title_side("dacapo"), "repeat submit rejected")
	p._handle_key(KEY_ESCAPE)
	p._handle_key(KEY_ENTER)
	root.push_input(press, true)
	p._process(16.0 / 30.0)
	check(p.app_state == p.AppState.TITLE_ENTRY and vm.pc == original_pc and not p.avg_menu_open, "input cannot dismiss the wait or run AVG")
	var atlas := sr.load_surface("SR/Wait")
	var expected := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	expected.fill(Color.BLACK)
	expected.blit_rect(atlas.image, Rect2i(0, 0, 240, 72), Vector2i(384, 392))
	check(p.framebuffer.surface.image.get_data() == expected.get_data(), "full black-backed Wait precedes VM dispatch")
	p._process(0.0)
	p._process(16.0 / 30.0)
	var half := p.framebuffer.surface.image.get_region(Rect2i(384, 392, 240, 72)).get_data()
	var full := expected.get_region(Rect2i(384, 392, 240, 72)).get_data()
	var exact := true
	for i in half.size():
		if i % 4 != 3 and half[i] != (full[i] >> 1):
			exact = false
			break
	check(exact, "Wait fades towards a black panel, not rain")
	p._process(15.0 / 30.0)
	check(p.app_state == p.AppState.TITLE_ENTRY and vm.pc == p.engine.resolve_scene("a01").start_pc
		and not vm.waiting_stage and vm.wait_timer_ms == 0, "outgoing Wait still owns tick 31")
	var held := press.duplicate() as InputEventMouseButton
	held.pressed = true
	root.push_input(held, true)
	p._process(1.0 / 30.0)
	root.push_input(press, true)
	check(p.app_state == p.AppState.AVG and vm.script_id == 1 and vm.waiting_stage
		and not p.avg_menu_open and not p.avg_skip_mode and vm.wait_timer_ms == 0, "release after handoff cannot advance A01")
	# Render the actual DFM children onto a clean surface so sky/rain
	# changes cannot masquerade as working date/time digits.
	var hud := sr._avg_panels()
	var initial := p.build_avg_render_state()
	check(initial.bg_id == 2360 and initial.date_enabled and initial.time_enabled, "A01 requests both HUDs at the sky")
	for flags in [[true, true], [false, true], [true, false], [false, false]]:
		var layer := UrgalSurface.new(640, 480, Color.TRANSPARENT)
		initial.date_enabled = flags[0]
		initial.time_enabled = flags[1]
		hud.draw_calendar(layer, initial)
		var left := layer.image.get_region(Rect2i(0, 0, 120, 60)).get_used_rect()
		var right := layer.image.get_region(Rect2i(520, 0, 120, 60)).get_used_rect()
		check(left.has_area() == flags[0] and right.has_area() == flags[1], "DFM digit pixels for %s" % [flags])
	# The scheduler owns the two pre-dialogue waits. Follow the live render
	# path, without changing the PC, skipping a wait, or clicking through text.
	var sky: PackedByteArray
	var sky_samples := 0
	for i in range(40):
		if vm.waiting_click:
			break
		p._process(0.5)
		if vm.pc == 64 and vm.wait_timer_ms in [4000, 3500]:
			var state := p.build_avg_render_state()
			check(state.get("stage_asset") == 365 and state.get("perspective_rain", false),
				"opening clock and place choose cloud art with perspective rain")
			check(sr._avg_panels().tree.visible("DateWin") and sr._avg_panels().tree.visible("TimeWin"),
				"opening sky still shows the clock")
			var top := sr.load_surface("SR/StageMaskT")
			var bottom := sr.load_surface("SR/StageMaskB")
			var frame := p.framebuffer.surface.image
			check(top != null and top.image.get_size() == Vector2i(640, 60)
				and frame.get_region(Rect2i(112, 0, 416, 45)).get_data() == top.image.get_region(Rect2i(112, 0, 416, 45)).get_data(),
				"sky top mask over perspective rain")
			check(bottom != null and bottom.image.get_size() == Vector2i(640, 60)
				and frame.get_region(Rect2i(0, 435, 640, 45)).get_data() == bottom.image.get_region(Rect2i(0, 15, 640, 45)).get_data(),
				"sky bottom mask includes right-hand logo")
			var crop := Rect2i(100, 100, 440, 280)
			var cloudy := sr.load_surface("EvBG/srbg365")
			var actual := p.framebuffer.surface.image.get_region(crop)
			# Image metrics are in byte units. Streaks brighten isolated
			# pixels by 32; using a different sky changes the entire crop.
			check(cloudy != null and actual.compute_image_metrics(cloudy.image.get_region(crop), false).mean < 2.0,
				"sky crop must be close to cloudy dusk art")
			if not sky.is_empty():
				check(sky != actual.get_data(), "rain must animate over the sky")
			sky = actual.get_data()
			sky_samples += 1
	check(sky_samples == 2, "scheduler must visit both sky checkpoints")
	print("Hy original Start sky samples=", sky_samples, " first wait PC=", vm.pc)
	check(vm.pc == 134 and vm.waiting_click and vm.novel_mode and vm.active_bg == 1585,
		"original A01 first wait retains the packed code")
	var art := UrgalSurface.from_bytes(p.vfs.read_bytes("EvBG/srbg585"))
	if art == null:
		check(false, "original letter asset")
	else:
		var image := p.framebuffer.surface.image
		for point in [Vector2i(321, 96), Vector2i(112, 339), Vector2i(516, 308), Vector2i(606, 410),
				Vector2i(125, 15), Vector2i(540, 468)]:
			var word := _word(art.image.get_pixelv(point))
			check(word != 0 and _word(image.get_pixelv(point)) == ((word & 0xf7de) >> 1),
				"letter art and native steady tone at %s" % point)
	var ui := sr._avg_panels()
	check(not ui.tree.visible("DateWin") and not ui.tree.visible("TimeWin"), "calendar absent at letter wait")
	check(p.system_data.is_cg_unlocked(85), "resolved CG 585 unlocks its own bit, not 1585")
	# Opening SideWin does not start either side. A submitted Al Fine must
	# retain that choice through preparation rather than defaulting to Da Capo.
	p.system_data.set_global_flag(0x3D, true)
	p.enter_title()
	check(p.handle_logical_click(sr.title_rect("start").get_center()) == "open_side" and p.app_state == p.AppState.TITLE, "selector stays interactive")
	check(p.handle_logical_click(sr.title_rect("alfine", "side").get_center()) == "start_alfine", "confirmed Al Fine")
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_title_entry(p)
		and p.avg_current_script == "scr0109", "SideWin entry keeps the selected route")
	p.audio_mgr.stop_all()
	# Keep the players alive while the dummy mixer releases stopped WAV playbacks.
	await create_timer(0.50).timeout
	p.free()
	await process_frame
