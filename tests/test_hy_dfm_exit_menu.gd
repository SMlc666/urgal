extends SceneTree

var _failures := 0

class ModalSpy extends KogadoHyMainPlayer:
	var sides := []
	var exits := 0
	func start_side(side_id: String) -> bool:
		sides.append(side_id)
		return true
	func count_exit() -> void:
		exits += 1


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		push_error(label)


func _short(value: String) -> PackedByteArray:
	var bytes := value.to_ascii_buffer()
	bytes.insert(0, bytes.size())
	return bytes


func _node(class_id: String, name: String, props: Dictionary, children: Array = []) -> PackedByteArray:
	var bytes := _short(class_id)
	bytes.append_array(_short(name))
	for key in props:
		bytes.append_array(_short(key))
		var value: Variant = props[key]
		match typeof(value):
			TYPE_BOOL:
				bytes.append(9 if value else 8)
			TYPE_INT:
				bytes.append(4)
				var pos := bytes.size()
				bytes.resize(pos + 4)
				bytes.encode_s32(pos, int(value))
			TYPE_STRING:
				bytes.append(6)
				bytes.append_array(_short(value))
	bytes.append(0)
	for child in children:
		bytes.append_array(child)
	bytes.append(0)
	return bytes


func _button(name: String, action: String, asset: String, x: int, size: Vector2i) -> PackedByteArray:
	return _node("THyRGBBtn", name, {"Parent": "ExitFrame", "Left": 410, "Top": 200,
		"OffsetX": x, "OffsetY": 5, "SizeX": size.x, "SizeY": size.y, "Text": asset,
		"OnClick": action, "NumBlock": 3, "PatFocus": 1, "PatDown": 1})


func _write_art(path: String, frame_size: Vector2i, colors: Array) -> void:
	var image := Image.create(frame_size.x, frame_size.y * colors.size(), false, Image.FORMAT_RGBA8)
	for i in range(colors.size()):
		image.fill_rect(Rect2i(0, i * frame_size.y, frame_size.x, frame_size.y), colors[i])
	_expect(image.save_png(path) == OK, "Failed to write synthetic PNG " + path)


func _run() -> void:
	var bytes := "TPF0".to_ascii_buffer()
	bytes.append_array(_node("TTitleMenu", "TitleMenu", {}, [
		_node("THyRGBPanel", "ExitWin", {"Left": 200, "OffsetX": 3, "OffsetY": 4, "Visible": false}),
		_node("THyRGBPanel", "ExitFrame", {"Parent": "ExitWin", "Left": 320, "Top": 48,
			"OffsetX": 15, "OffsetY": 11, "SizeX": 40, "SizeY": 22, "Text": "FixtureFrame.png"}),
		_button("FixtureYes", "ExitBtnYesClick", "FixtureYes.png", 6, Vector2i(7, 5)),
		_button("FixtureNo", "ExitBtnNoClick", "FixtureNo.png", 18, Vector2i(7, 5)),
		_node("THyRGBPanel", "SideWin", {"OffsetX": 8, "OffsetY": 9, "Visible": false}),
		_node("THyRGBPanel", "SideFrame", {"Parent": "SideWin", "Left": 320, "Top": 48,
			"OffsetX": 100, "OffsetY": 100, "SizeX": 40, "SizeY": 22, "Text": "FixtureFrame.png"}),
		_node("THyRGBBtn", "FixtureDacapo", {"Parent": "SideFrame", "OnClick": "SideBtnDacapoClick",
			"Left": 410, "Top": 200, "OffsetX": 5, "OffsetY": 2, "SizeX": 8, "SizeY": 8,
			"Text": "FixtureSide.png", "NumBlock": 3, "PatFocus": 1, "PatDown": 1}),
		_node("THyRGBBtn", "FixtureAlfine", {"Parent": "SideFrame", "OnClick": "SideBtnAlfineClick",
			"Left": 410, "Top": 200, "OffsetX": 22, "OffsetY": 2, "SizeX": 4, "SizeY": 4,
			"AutoSize": false, "Text": "FixtureSide.png", "NumBlock": 3, "PatFocus": 1, "PatDown": 1}),
	]))
	var form := HyDfmLoader.parse_tpf0_bytes(bytes)
	_expect(form.get("class", "") == "TTitleMenu", "Failed to parse synthetic TPF0")
	var title := preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title()
	for node: Dictionary in title.children:
		if node.name in ["TitleMenuPanel", "TitleMenu"] or node.get("props", {}).get("Parent") == "TitleMenu":
			form.children.append(node)
	var dir := ProjectSettings.globalize_path("user://dfm_exit_fixture")
	_expect(DirAccess.make_dir_recursive_absolute(dir) == OK, "Failed to create fixture directory")
	_write_art(dir + "/TitleBack", Vector2i(640, 480), [Color.BLACK])
	_write_art(dir + "/FixtureFrame", Vector2i(40, 22), [Color.WHITE])
	_write_art(dir + "/FixtureYes", Vector2i(9, 6), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir + "/FixtureNo", Vector2i(9, 6), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir + "/ExitYes", Vector2i(46, 22), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir + "/ExitNo", Vector2i(46, 22), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir + "/FixtureSide", Vector2i(12, 10), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir + "/TitleDacapo", Vector2i(98, 24), [Color.RED, Color.BLUE, Color.GREEN])
	var vfs := UrgalVFS.new()
	vfs.mount_directory("SR", dir)
	var framebuffer := UrgalFramebuffer.new()
	root.add_child(framebuffer)
	var renderer := HySurfaceRenderer.new()
	renderer.configure(vfs, framebuffer)
	renderer.set_title_form(form)

	_expect(renderer.hit_test_title(Vector2i(24, 20), "exit") == "yes", "DFM yes position must accumulate runtime Parent offsets")
	_expect(renderer.hit_test_title(Vector2i(30, 24), "exit") == "yes", "Last in-bounds DFM yes pixel")
	_expect(renderer.hit_test_title(Vector2i(31, 24), "exit").is_empty(), "Reject pixels beyond DFM width even over a wider sprite")
	_expect(renderer.hit_test_title(Vector2i(24, 25), "exit").is_empty(), "Reject pixels beyond DFM height")
	_expect(renderer.hit_test_title(Vector2i(36, 20), "exit") == "no", "DFM OnClick must route no")
	_expect(renderer.hit_test_title(Vector2i(300, 250), "exit").is_empty(), "Legacy coordinates must not hit while DFM owns the menu")

	_expect(renderer.render_title_screen("yes", "", "exit"), "Render DFM modal")
	_expect(framebuffer.surface.image.get_pixel(18, 15) == Color.WHITE, "Frame drawn at parent+offset position")
	_expect(framebuffer.surface.image.get_pixel(24, 20) == Color.BLUE, "DFM focus follows the normal frame")
	_expect(framebuffer.surface.image.get_pixel(31, 24) == Color.WHITE, "Art clipped to the same authored border as hit-testing")
	_expect(framebuffer.surface.image.get_pixel(36, 20) == Color.RED, "Default button frame is normal")
	_expect(renderer.render_title_screen("no", "yes", "exit"), "Render DFM pressed state")
	_expect(framebuffer.surface.image.get_pixel(24, 20) == Color.GREEN, "DFM pressed follows the focus frame")

	_expect(renderer.render_title_screen("dacapo", "", "side"), "Render authored SideWin")
	_expect(renderer.hit_test_title(Vector2i(124, 120), "side") == "dacapo", "SideWin defaults to the real sprite frame size, not 8x8")
	_expect(renderer.hit_test_title(Vector2i(125, 120), "side").is_empty(), "SideWin auto-size stops at the real frame boundary")
	_expect(renderer.hit_test_title(Vector2i(133, 114), "side") == "alfine", "SideWin routes authored Al Fine input")
	_expect(renderer.hit_test_title(Vector2i(134, 114), "side").is_empty(), "SideWin explicit AutoSize=false uses authored width")
	_expect(framebuffer.surface.image.get_pixel(124, 120) == Color.BLUE, "Da Capo paints beyond its designer placeholder")
	_expect(framebuffer.surface.image.get_pixel(134, 114) == Color.WHITE, "Al Fine art is clipped by its explicit size")
	_expect(renderer.hit_test_title(Vector2i(300, 220), "side").is_empty(), "Static side geometry does not leak into DFM mode")

	renderer.set_title_form({})
	_expect(renderer.hit_test_title(Vector2i(300, 220), "side").is_empty(), "Missing SideWin has no substitute target")
	_expect(renderer.hit_test_title(Vector2i(300, 250), "exit").is_empty() and not renderer.render_title_screen("yes", "", "exit"), "Missing ExitWin rejects input and drawing")
	_expect(renderer.hit_test_title(Vector2i(24, 20), "exit").is_empty(), "Clearing DFM must not retain stale geometry")
	framebuffer.free()
	_check_pointer(form, dir)
	_check_title_entry()
	for file in ["TitleBack", "FixtureFrame", "FixtureYes", "FixtureNo", "ExitYes", "ExitNo", "FixtureSide", "TitleDacapo"]:
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)
	if _failures == 0:
		print("[PASS] Hy title modals share parsed DFM layout for draw and input")
	quit(0 if _failures == 0 else 1)


func _mouse(p: ModalSpy, pos: Vector2, down: bool, button := MOUSE_BUTTON_LEFT, canceled := false) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.button_index = button
	e.pressed = down
	e.canceled = canceled
	p._input(e)


func _check_pointer(form: Dictionary, dir: String) -> void:
	var p := ModalSpy.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p)
	if not old.is_empty():
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		_expect(false, "Attach isolated title spy")
		p.free()
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.vfs.mount_directory("SR", dir)
	p.surface_renderer.set_title_form(form)
	p.exit_requested.connect(p.count_exit)
	var da := Vector2(116, 115)
	var al := Vector2(132, 113)
	var yes := Vector2(26, 22)
	var no := Vector2(38, 22)
	p.title_modal = "side"
	_mouse(p, da, true)
	_expect(p.sides.is_empty() and p.title_pressed == "dacapo" and p.framebuffer.surface.image.get_pixel(113, 111) == Color.GREEN, "Side press paints down without starting")
	_mouse(p, al, false)
	_expect(p.sides.is_empty(), "Sibling release cannot start either route")
	for button in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_UP]:
		_mouse(p, da, true, button)
		_mouse(p, da, false, button)
	_expect(p.sides.is_empty(), "Wheel and middle cannot start a route")
	_mouse(p, da, true)
	p._handle_key(KEY_ESCAPE)
	_mouse(p, da, false)
	_expect(p.title_modal.is_empty() and p.sides.is_empty(), "Escape retires capture")
	p.title_modal = "side"
	_mouse(p, al, true)
	_mouse(p, al, false)
	_mouse(p, al, false)
	_expect(p.sides == ["alfine"], "Al Fine starts once on release")
	_mouse(p, da, true)
	p._handle_key(KEY_ENTER)
	_mouse(p, da, false)
	_expect(p.sides == ["alfine", "dacapo"], "Keyboard confirmation supersedes pending press")
	_mouse(p, da, true)
	p.title_modal = "exit"
	_mouse(p, yes, false)
	_expect(p.sides.size() == 2 and p.exits == 0, "Never release into a different modal")
	for mode in ["blur", "cancel", "outside", "sibling", "mask", "hide", "right"]:
		p.title_modal = "exit"
		_mouse(p, yes, true)
		_expect(p.title_pressed == "yes" and p.exits == 0, "Yes is pending")
		var dest := yes
		match mode:
			"blur":
				p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
				p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			"outside": dest = Vector2(-1, -1)
			"sibling": dest = no
			"mask": p._input(InputEventMouseMotion.new())
			"hide":
				p.hide()
				p.show()
			"right": _mouse(p, yes, true, MOUSE_BUTTON_RIGHT)
		_mouse(p, dest, false, MOUSE_BUTTON_LEFT, mode == "cancel")
		_mouse(p, yes, false)
		_expect(p.exits == 0 and p.title_pressed.is_empty() and p.title_modal == ("" if mode == "right" else "exit"), "Cancel Yes: " + mode)
	p.title_modal = "exit"
	_mouse(p, no, true)
	_expect(p.title_modal == "exit", "No also waits for release")
	_mouse(p, no, false)
	_expect(p.title_modal.is_empty() and p.exits == 0, "No only closes modal")
	p.title_modal = "exit"
	_mouse(p, yes, true)
	_mouse(p, yes, false)
	_mouse(p, yes, false)
	_mouse(p, yes, true)
	_mouse(p, yes, false)
	_expect(p.exits == 1, "Yes emits a single host request, never quits the test runner")
	p.free()


func _check_title_entry() -> void:
	var p := ModalSpy.new()
	p._ensure_initialized()
	for asset in ["TitleBack", "TitleSidewind", "TitleDacapo", "TitleAlfine"]:
		var size := Vector2i(640, 480) if asset == "TitleBack" else Vector2i(188, 108)
		p.surface_renderer._surface_cache["SR/" + asset] = UrgalSurface.new(size.x, size.y, Color.WHITE)
	p.surface_renderer.set_title_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title())
	var atlas := UrgalSurface.new(240, 352, Color.WHITE)
	atlas.image.set_pixel(0, 72, Color.GREEN)
	p.surface_renderer._surface_cache["SR/Wait"] = atlas
	p.engine.profile = HyTitleProfile.new()
	_expect(p.submit_title_side("generic") and p.sides == ["generic"], "Generic titles opt out even with a Wait surface")
	p.engine.profile = SrTitleProfile.new()
	_expect(not p.submit_title_side("alfine") and not p.submit_title_side("missing"), "Locked and unknown routes cannot enter Wait")
	p.surface_renderer._surface_cache["SR/Wait"] = UrgalSurface.new(240, 351)
	_expect(p.submit_title_side("dacapo") and p.sides == ["generic", "dacapo"], "Invalid atlas preserves immediate start")
	p.surface_renderer._surface_cache["SR/Wait"] = atlas
	p.system_data.set_global_flag(0x3D, true)
	_expect(p._actions.title("start") == "open_side" and p.app_state == p.AppState.TITLE, "Side selector is not a submitted route")
	p.title_hovered = "alfine"
	p._handle_key(KEY_ENTER)
	_expect(p.app_state == p.AppState.TITLE_ENTRY and p.title_modal.is_empty(), "Side confirmation enters exclusive presentation")
	p._process(31.0 / 30.0)
	p.enter_title()
	p._process(1.0)
	_expect(p.app_state == p.AppState.TITLE and not p.avg_menu_open, "Leaving a partial Wait retires its owner")
	_expect(p.submit_title_side("dacapo"), "Can submit after cancellation")
	p._process(32.0 / 30.0)
	_expect(p.framebuffer.surface.image.get_pixel(384, 436) == Color.WHITE, "New Wait begins at the first pose")
	p._process(0.0) # no script archive or VM in this fixture
	_expect(p.app_state == p.AppState.TITLE and p.title_modal.is_empty()
		and p.title_pressed.is_empty() and p.sides.size() == 2, "Failed preparation returns cleanly without a second synchronous attempt")
	p.free()
