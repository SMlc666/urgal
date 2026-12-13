extends SceneTree

var failures := 0

class TitleArchive extends RefCounted:
	func has_entry(key: String) -> bool:
		return key in ["AlbumTbl.csv", "AlbumEv01", "AlbumP1", "AlbumP2"]
	func read_entry(key: String) -> PackedByteArray:
		if key == "AlbumTbl.csv":
			return "#,0,500,501,0,508\n#,1,506\n#,2,510,511,512,513,514,515,516,517,518,519\n#,40,500".to_ascii_buffer()
		if key in ["AlbumP1", "AlbumP2"]:
			return UrgalSurface.new(69, 140, Color.MAGENTA).image.save_png_to_buffer()
		return UrgalSurface.new(106, 80, Color.GREEN).image.save_png_to_buffer()

class EventArchive extends RefCounted:
	func has_entry(key: String) -> bool:
		return key in ["srbg500", "srbg501"]
	func read_entry(key: String) -> PackedByteArray:
		return UrgalSurface.new(640, 480, Color.RED if key == "srbg500" else Color.BLUE).image.save_png_to_buffer()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var p := KogadoHyMainPlayer.new()
	p.framebuffer = UrgalFramebuffer.new()
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p.vfs.mount_provider("SR", TitleArchive.new())
	p.vfs.mount_provider("EvBG", EventArchive.new())
	p.open_album_menu()
	var first := p.extra_ui_renderer.component_rect("TAlbumMenu", "ThumbNail01").get_center()
	var img := p.framebuffer.surface.image
	var hidden := Vector2i(430, 55)
	check(img.get_pixel(350, 55) == Color.MAGENTA and img.get_pixelv(hidden) == img.get_pixel(400, 55), "No duplicate P2 under the hidden third button")
	check(p.handle_logical_click(hidden).is_empty() and p.album_page == 0, "Hidden page cannot open from P1")
	check(p.handle_logical_click(p.extra_ui_renderer.component_rect("TAlbumMenu", "PageBtn2").get_center()) == "album_page_1", "P2 remains selectable")
	check(p.handle_logical_click(hidden).is_empty() and p.album_page == 1, "Hidden page cannot open from P2")
	check(p.handle_logical_click(p.extra_ui_renderer.component_rect("TAlbumMenu", "PageBtn1").get_center()) == "album_page_0", "P1 remains selectable")
	var locked := img.get_pixelv(first)
	check(locked != Color.GREEN and p.handle_logical_click(first).is_empty(), "Fresh profile must hide and reject locked CG")
	p.handle_logical_move(first)
	check(p.album_hovered_slot == -1, "Locked slot cannot hover")
	p.system_data.unlock_cg(6)
	p.open_album_menu()
	check(img.get_pixelv(first) == locked and p.handle_logical_click(first).is_empty(), "Unrelated unlock cannot open first row")
	p.system_data.unlock_cg(1)
	p.open_album_menu()
	check(img.get_pixelv(first) == Color.GREEN and p.handle_logical_click(first) == "album_view_0", "Second variant bit enables first row")
	check(img.get_pixel(320, 240) == Color.BLUE, "Preview skips locked first variant")
	check(p.handle_logical_click(Vector2i(320, 240)) == "album_close_cg", "Single eligible variant closes on next click")
	p.system_data.unlock_cg(0)
	check(p.handle_logical_click(first) == "album_view_0" and img.get_pixel(320, 240) == Color.RED, "Retains authored order")
	check(p.handle_logical_click(Vector2i(320, 240)) == "album_variant_1" and img.get_pixel(320, 240) == Color.BLUE, "Cycles only eligible files")
	check(p.handle_logical_click(Vector2i(320, 240)) == "album_close_cg", "Finishes preview")
	check(p.extra_ui_renderer.get_album_cg_variants(0) == [500, 501], "Stops at the authored CSV sentinel")
	check(p.extra_ui_renderer.get_album_unlocked_variants(2, [11, 12, 13, 14, 15, 16, 17, 18, 19]) == [511, 512, 513, 514, 515, 516, 517, 518], "Counts at most eight eligible per row")
	check(p.extra_ui_renderer.get_album_cg_variants(40).is_empty(), "Does not synthesize a 41st entry")
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	_pointer_case("")
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_pointer_case(game)
	print("Hy Album unlock failures=", failures)
	quit(1 if failures else 0)


func _mouse(p: KogadoHyMainPlayer, pos: Vector2, down: bool, button := MOUSE_BUTTON_LEFT, canceled := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.button_index = button
	event.pressed = down
	event.canceled = canceled
	p._input(event)


func _pointer_case(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p)
	if not old.is_empty():
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached or (not game.is_empty() and p.boot_game(game) != OK):
		check(false, "Boot isolated Album pointer fixture")
		p.free()
		return
	if game.is_empty():
		p.engine.profile = SrTitleProfile.new()
		p.vfs.mount_provider("SR", TitleArchive.new())
		p.vfs.mount_provider("EvBG", EventArchive.new())
	else:
		var props := {}
		for node in p.engine.get_dfm_form("TAlbumMenu").children:
			props[node.name] = node.props
		for id in ["PageBtn1", "PageBtn2", "ExitBtn"]:
			check(props[id].OnClick == id + "Click", "Original OnClick: " + id)
		check(props.ThumbNail01.OnMouseDown == "ThumbNailMouseDown" and props.PicturePanel.OnMouseDown == "PicturePanelMouseDown", "Original Album raw panel handlers")
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.system_data.unlock_cg(0)
	p.system_data.unlock_cg(1)
	p.open_album_menu()
	check(p.extra_ui_renderer.uses_authored_form("TAlbumMenu") == (not game.is_empty()), "album uses the intended form source")
	var first := p.extra_ui_renderer.component_rect("TAlbumMenu", "ThumbNail01").get_center()
	var page := Vector2(p.extra_ui_renderer.component_rect("TAlbumMenu", "PageBtn2").get_center())
	var leave := Vector2(p.extra_ui_renderer.component_rect("TAlbumMenu", "ExitBtn").get_center())
	var outside := Vector2(-10, -10)
	_mouse(p, page, true)
	check(p.album_page == 0, "Page waits for release")
	_mouse(p, leave, false)
	check(p.album_page == 0 and p.app_state == p.AppState.ALBUM_MENU, "Sibling release does not retarget")
	for mode in ["cancel", "outside", "blur", "reopen", "mask", "hide"]:
		p.open_album_menu()
		_mouse(p, page, true)
		if mode == "blur":
			p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
		if mode == "mask":
			var motion := InputEventMouseMotion.new()
			motion.position = page
			p._input(motion)
		if mode == "hide":
			p.hide()
			p.show()
		if mode == "reopen":
			p._handle_key(KEY_ESCAPE)
			p.open_album_menu()
		_mouse(p, outside if mode == "outside" else page, false, MOUSE_BUTTON_LEFT, mode == "cancel")
		_mouse(p, page, false)
		check(p.album_page == 0, "Page cannot fire after " + mode)
	p.open_album_menu()
	for button in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_DOWN]:
		_mouse(p, page, true, button)
		_mouse(p, page, false, button)
		check(p.album_page == 0, "Page requires left click")
	_mouse(p, page, true)
	_mouse(p, page, false)
	check(p.album_page == 1, "Same-button release opens page 2")
	p.open_album_menu()
	p.handle_logical_move(first)
	_mouse(p, first, true, MOUSE_BUTTON_WHEEL_UP)
	check(p.album_viewing_cg == -1, "Wheel does not open thumbnails")
	_mouse(p, first, true)
	check(p.album_viewing_cg == 0, "Thumbnail opens on down")
	_mouse(p, page, false)
	_mouse(p, outside, true)
	_mouse(p, page, true, MOUSE_BUTTON_WHEEL_UP)
	check(p.album_viewing_cg == 0 and p.album_viewing_variant == 0, "Release, outside, wheel cannot advance preview")
	_mouse(p, page, true)
	check(p.album_viewing_variant == 1 and p.album_page == 0, "Picture owns page area on down")
	_mouse(p, page, false)
	_mouse(p, leave, true)
	_mouse(p, leave, false)
	check(p.album_viewing_cg == -1 and p.album_hovered_slot == -1 and p.app_state == p.AppState.ALBUM_MENU, "Close clears light panel, not Album")
	p.open_album_menu()
	p.handle_logical_move(first)
	_mouse(p, first, true, MOUSE_BUTTON_MIDDLE)
	_mouse(p, first, false, MOUSE_BUTTON_MIDDLE)
	_mouse(p, page, true, MOUSE_BUTTON_MIDDLE)
	check(p.album_viewing_variant == 1, "Raw MouseDown handlers accept middle without arming buttons")
	p._handle_key(KEY_ESCAPE)
	check(p.album_viewing_cg == -1 and p.album_viewing_variant == 0 and p.album_hovered_slot == -1, "Escape clears preview and hover")
	p.open_album_menu()
	_mouse(p, first, true)
	_mouse(p, first, false)
	_mouse(p, leave, true, MOUSE_BUTTON_RIGHT)
	check(p.album_viewing_cg == -1 and p.app_state == p.AppState.ALBUM_MENU, "Right-back closes only the preview")
	_mouse(p, leave, true)
	check(p.app_state == p.AppState.ALBUM_MENU, "Exit waits for release")
	_mouse(p, page, false)
	check(p.app_state == p.AppState.ALBUM_MENU and p.album_page == 0, "Exit drag-out cancels")
	_mouse(p, leave, true)
	_mouse(p, leave, false)
	check(p.app_state == p.AppState.TITLE, "Exit commits on same release")
	p.free()
