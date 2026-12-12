extends SceneTree

var _failures := 0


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
		"OnClick": action, "NumBlock": 3, "PatFocus": 2, "PatDown": 1})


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
			"Text": "FixtureSide.png", "NumBlock": 3, "PatFocus": 2, "PatDown": 1}),
		_node("THyRGBBtn", "FixtureAlfine", {"Parent": "SideFrame", "OnClick": "SideBtnAlfineClick",
			"Left": 410, "Top": 200, "OffsetX": 22, "OffsetY": 2, "SizeX": 4, "SizeY": 4,
			"AutoSize": false, "Text": "FixtureSide.png", "NumBlock": 3, "PatFocus": 2, "PatDown": 1}),
	]))
	var form := HyDfmLoader.parse_tpf0_bytes(bytes)
	_expect(form.get("class", "") == "TTitleMenu", "Failed to parse synthetic TPF0")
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
	_expect(framebuffer.surface.image.get_pixel(24, 20) == Color.GREEN, "DFM PatFocus selects frame 2")
	_expect(framebuffer.surface.image.get_pixel(31, 24) == Color.WHITE, "Art clipped to the same authored border as hit-testing")
	_expect(framebuffer.surface.image.get_pixel(36, 20) == Color.RED, "Default button frame is normal")
	_expect(renderer.render_title_screen("no", "yes", "exit"), "Render DFM pressed state")
	_expect(framebuffer.surface.image.get_pixel(24, 20) == Color.BLUE, "DFM PatDown selects frame 1")

	_expect(renderer.render_title_screen("dacapo", "", "side"), "Render authored SideWin")
	_expect(renderer.hit_test_title(Vector2i(124, 120), "side") == "dacapo", "SideWin defaults to the real sprite frame size, not 8x8")
	_expect(renderer.hit_test_title(Vector2i(125, 120), "side").is_empty(), "SideWin auto-size stops at the real frame boundary")
	_expect(renderer.hit_test_title(Vector2i(133, 114), "side") == "alfine", "SideWin routes authored Al Fine input")
	_expect(renderer.hit_test_title(Vector2i(134, 114), "side").is_empty(), "SideWin explicit AutoSize=false uses authored width")
	_expect(framebuffer.surface.image.get_pixel(124, 120) == Color.GREEN, "Da Capo paints beyond its designer placeholder")
	_expect(framebuffer.surface.image.get_pixel(134, 114) == Color.WHITE, "Al Fine art is clipped by its explicit size")
	_expect(renderer.hit_test_title(Vector2i(300, 220), "side").is_empty(), "Static side geometry does not leak into DFM mode")

	renderer.set_title_form({})
	_expect(renderer.hit_test_title(Vector2i(300, 220), "side") == "dacapo", "Missing SideWin retains the legacy fallback")
	_expect(renderer.hit_test_title(Vector2i(300, 250), "exit") == "yes", "Missing form uses the legacy fallback")
	_expect(renderer.hit_test_title(Vector2i(24, 20), "exit").is_empty(), "Clearing DFM must not retain stale geometry")
	framebuffer.free()
	for file in ["TitleBack", "FixtureFrame", "FixtureYes", "FixtureNo", "ExitYes", "ExitNo", "FixtureSide", "TitleDacapo"]:
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)
	if _failures == 0:
		print("[PASS] Hy title modals share parsed DFM layout for draw and input")
	quit(0 if _failures == 0 else 1)
