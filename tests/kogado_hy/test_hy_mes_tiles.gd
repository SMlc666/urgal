extends SceneTree

# Seven unambiguous colors distinguish logical frames, including the
# visually identical normal and first selected blocks of the private atlas.
const COLORS := [Color.RED, Color.BLUE, Color.GREEN, Color.YELLOW, Color.CYAN, Color.WHITE, Color.MAGENTA]
var failures := 0


class Source extends RefCounted:
	func has_entry(path: String) -> bool:
		return path in ["MesAuto", "MesSkip"]

	func read_entry(path: String) -> PackedByteArray:
		if not has_entry(path):
			return PackedByteArray()
		var art := UrgalSurface.new(17, 119)
		for i in range(7):
			art.fill_rect(Rect2i(0, i * 17, 17, 17), COLORS[i])
		return art.image.save_png_to_buffer()


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	var p := KogadoHyMainPlayer.new()
	p.framebuffer = UrgalFramebuffer.new()
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.system_ui_renderer.set_subwin_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").subwin())
	p.vfs.mount_provider("SR", Source.new())
	p.engine.vm = SR01ScriptVM.new()
	p.engine.vm.message_visible = true
	p.app_state = p.AppState.AVG
	p.avg_anim_tick = 8
	p._render_current_state()
	var renderer := p.surface_renderer
	var img := p.framebuffer.surface.image
	var state := p.build_avg_render_state()
	check(img.get_pixel(583, 434) == Color.RED and img.get_pixel(583, 435) == Color.BLACK,
		"Skip paints 17 rows, no spill below hit area")
	check(renderer.hit_test_avg(Vector2i(591, 434), state).get("id") == "skip"
		and renderer.hit_test_avg(Vector2i(591, 435), state).type == "advance"
		and renderer.hit_test_avg(Vector2i(592, 434), state).type == "advance", "Skip half-open edges")
	p.handle_logical_move(Vector2i(583, 426))
	check(img.get_pixel(583, 418) == Color.BLUE and img.get_pixel(583, 434) == Color.BLUE,
		"Skip focus crops exactly block 1")
	for y in [401, 426]:
		var pt := Vector2i(583, y)
		var name := "auto" if y == 401 else "skip"
		check(p.handle_logical_click(pt) == "btn_" + name, "select " + name)
		for tick in range(13):
			if tick:
				p._process(1.0 / 30.0)
			if tick == 2:
				if y == 401:
					p.avg_auto_mode = true
				else:
					p.avg_skip_mode = true
			var expected: int = [2, 2, 2, 3, 3, 3, 4, 4, 4, 3, 3, 3, 2][tick]
			check(img.get_pixelv(pt) == COLORS[expected], "%s tick %d expected %d" % [name, tick, expected])
		for i in range(3):
			p._process(1.0 / 30.0)
		p.handle_logical_click(pt)
		p.handle_logical_click(pt)
		check(img.get_pixelv(pt) == COLORS[2], name + " reselect resets local phase")
	var ctrl := InputEventKey.new()
	ctrl.keycode = KEY_CTRL
	ctrl.physical_keycode = KEY_CTRL
	ctrl.location = KEY_LOCATION_LEFT
	ctrl.pressed = true
	var old_skip := p.avg_skip_mode
	var old_selected_pixel := img.get_pixel(583, 426)
	p._input(ctrl)
	check(p._forms.ctrl_skip_held() and p.avg_skip_mode == old_skip
		and img.get_pixel(583, 426) == old_selected_pixel, "Ctrl press leaves the Skip indicator untouched")
	ctrl.pressed = false
	p._input(ctrl)
	check(not p._forms.ctrl_skip_held() and p.avg_skip_mode == old_skip
		and img.get_pixel(583, 426) == old_selected_pixel, "Ctrl release leaves the Skip indicator untouched")
	p._handle_key(KEY_A)
	check(img.get_pixel(583, 401) == COLORS[2], "keyboard starts Auto at block 2")
	var legacy := UrgalSurface.new(16, 68, Color.RED)
	legacy.fill_rect(Rect2i(0, 51, 16, 17), Color.BLUE)
	renderer._surface_cache["SR/MesSkip"] = legacy
	renderer.clear()
	renderer.render_avg_frame({"skip_mode": true, "anim_tick": 3, "skip_anim_tick": 6})
	check(img.get_pixel(590, 434) == Color.BLUE and img.get_pixel(591, 434) == Color.BLACK
		and img.get_pixel(590, 435) == Color.BLACK, "legacy 16x68 stem uses four blocks only")
	_gestures(p)
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		_private(p, dir)
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	print("MesWin atlas failures=", failures)
	quit(1 if failures else 0)


func _private(p: KogadoHyMainPlayer, dir: String) -> void:
	# Isolate button crops against black, not whole-scene alpha fidelity.
	var assets := UrgalVFS.new()
	var temp := DirAccess.create_temp("hy-meswin")
	p.saves.configure("meswin", temp.get_current_dir())
	p.engine.bind_core(assets, p.clock, null, p.input_bus, p.saves)
	if p.engine.boot(dir) != OK:
		check(false, "mount original assets")
		return
	var renderer := HySurfaceRenderer.new()
	renderer.configure(assets, p.framebuffer)
	var form := p.engine.get_dfm_form("TSubWinUnit")
	var authored := {}
	for child in form.get("children", []):
		if child.get("class") == "THyRGBBtn":
			var props: Dictionary = child.props
			if props.get("Parent") == "MesFrame":
				authored[props.get("Text")] = props
	for btn in [HyOriginalLayout.MES_LOOK_BTN, HyOriginalLayout.MES_AUTO_BTN, HyOriginalLayout.MES_SKIP_BTN]:
		var path: String = btn.res + ".png"
		var art := UrgalSurface.from_bytes(assets.read_bytes(path))
		var blocks := 4 if btn.id == "hide" else 7
		if not form.is_empty():
			var spec: Dictionary = authored.get(path.get_file(), {})
			check(spec.get("NumBlock") == blocks and spec.get("PatFocus") == 1, path + " DFM blocks")
			if btn.id != "hide":
				check(spec.get("PatSelected") == 3 and spec.get("AnimeWait") == 3
					and spec.get("AnimeType") == "batRoundtrip", path + " DFM selected cycle")
		if art == null or art.image.get_size() != Vector2i(17, 17 * blocks):
			check(false, path + " original dimensions")
			continue
		for frame in range(blocks):
			renderer.clear()
			renderer._avg_panels().draw_button(renderer.framebuffer.surface, btn.id, frame, 0)
			var oracle := UrgalSurface.new(17, 18, Color.BLACK)
			oracle.blit_alpha(art, Rect2i(0, 17 * frame, 17, 17), Vector2i.ZERO)
			var crop := p.framebuffer.surface.image.get_region(Rect2i(575, btn.y, 17, 18))
			check(crop.get_data() == oracle.image.get_data(), "%s private frame %d and guard row" % [path, frame])
	print("Compared private MesWin atlas crops with guard rows")
	renderer.set_subwin_form(form)
	p.surface_renderer = renderer
	_gestures(p)


func _button(p: KogadoHyMainPlayer, pos: Vector2i, down: bool, button := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.button_index = button
	event.pressed = down
	p._input(event)


func _gestures(p: KogadoHyMainPlayer) -> void:
	var vm := SR01ScriptVM.new()
	vm.message_visible = true
	vm.message_buffer = "advance"
	p.engine.vm = vm
	p.avg_auto_mode = false
	p.avg_skip_mode = false
	p.avg_mes_visible = true
	p.avg_visible_chars = 0
	p.avg_menu_open = false
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	var ui := p.surface_renderer
	var auto := ui.subwin_rect("MesAuto").get_center()
	var skip := ui.subwin_rect("MesSkip").get_center()
	var hide := ui.subwin_rect("MesLook").get_center()
	var text := ui.subwin_rect("MesText").get_center()
	_button(p, auto, true)
	check(not p.avg_auto_mode, "MesAuto waits for release")
	_button(p, skip, false)
	check(not p.avg_auto_mode and not p.avg_skip_mode, "sibling cannot take over capture")
	_button(p, skip, true)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_button(p, skip, false)
	check(not p.avg_skip_mode, "focus loss disarms MesSkip")
	_button(p, auto, true)
	_button(p, auto, false)
	_button(p, auto, false)
	check(p.avg_auto_mode and not p.avg_skip_mode, "paired release toggles Auto once")
	vm.waiting_click = true
	_button(p, hide, true)
	check(p.avg_mes_visible, "MesLook waits for release")
	_button(p, hide, false)
	check(not p.avg_mes_visible, "MesLook hides on matching release")
	for i in 6:
		p._process(1.0 / 30.0)
	_button(p, text, true)
	check(p.avg_mes_visible and p.avg_visible_chars == 0, "raw restore does not advance")
	_button(p, text, false)
	for i in 6:
		p._process(1.0 / 30.0)
	_button(p, text, true)
	check(p.avg_visible_chars == vm.message_buffer.length() and not p.avg_auto_mode,
		"ordinary text advances on down and retires Auto")
	_button(p, text, false)
	_button(p, skip, true)
	vm.waiting_click = true
	vm.waiting_choice = true
	vm.active_choices = PackedStringArray(["A", "B"])
	p._render_current_state()
	_button(p, skip, false)
	check(not p.avg_skip_mode and vm.waiting_choice, "choice overlay cancels button")
	var row := ui.subwin_rect("SelText")
	row.size.y = HyOriginalLayout.SEL_ROW_INK_HEIGHT
	_button(p, row.get_center(), true)
	check(not vm.waiting_choice and vm.stack == [0], "SelText still answers on down")
	_button(p, row.get_center(), false)
	# Select it again after the ordinary text press above cancelled it.
	_button(p, auto, true)
	_button(p, auto, false)
	check(p.avg_auto_mode, "fresh Auto selection before MenuWin capture")
	_button(p, auto, true)
	_button(p, text, true, MOUSE_BUTTON_RIGHT)
	check(p.avg_menu_open, "MenuWin takes input")
	p.avg_menu_open = false
	_button(p, auto, false)
	check(p.avg_auto_mode, "MenuWin invalidates a pending click")
