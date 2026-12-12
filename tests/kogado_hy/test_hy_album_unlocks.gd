extends SceneTree

var failures := 0
const FIRST := Vector2i(HyOriginalLayout.ALBUM_THUMB_X0 + 10, HyOriginalLayout.ALBUM_THUMB_Y0 + 10)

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
	var p := KogadoHyMainPlayer.new()
	p.framebuffer = UrgalFramebuffer.new()
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p.vfs.mount_provider("SR", TitleArchive.new())
	p.vfs.mount_provider("EvBG", EventArchive.new())
	p.open_album_menu()
	var img := p.framebuffer.surface.image
	var hidden := Vector2i(430, 55)
	check(img.get_pixel(350, 55) == Color.MAGENTA and img.get_pixelv(hidden) == img.get_pixel(400, 55), "No duplicate P2 under the hidden third button")
	check(p.handle_logical_click(hidden).is_empty() and p.album_page == 0, "Hidden page cannot open from P1")
	check(p.handle_logical_click(Vector2i(350, 55)) == "album_page_1", "P2 remains selectable")
	check(p.handle_logical_click(hidden).is_empty() and p.album_page == 1, "Hidden page cannot open from P2")
	check(p.handle_logical_click(Vector2i(260, 55)) == "album_page_0", "P1 remains selectable")
	var locked := img.get_pixelv(FIRST)
	check(locked != Color.GREEN and p.handle_logical_click(FIRST).is_empty(), "Fresh profile must hide and reject locked CG")
	p.handle_logical_move(FIRST)
	check(p.album_hovered_slot == -1, "Locked slot cannot hover")
	p.system_data.unlock_cg(6)
	p.open_album_menu()
	check(img.get_pixelv(FIRST) == locked and p.handle_logical_click(FIRST).is_empty(), "Unrelated unlock cannot open first row")
	p.system_data.unlock_cg(1)
	p.open_album_menu()
	check(img.get_pixelv(FIRST) == Color.GREEN and p.handle_logical_click(FIRST) == "album_view_0", "Second variant bit enables first row")
	check(img.get_pixel(320, 240) == Color.BLUE, "Preview skips locked first variant")
	check(p.handle_logical_click(Vector2i(320, 240)) == "album_close_cg", "Single eligible variant closes on next click")
	p.system_data.unlock_cg(0)
	check(p.handle_logical_click(FIRST) == "album_view_0" and img.get_pixel(320, 240) == Color.RED, "Retains authored order")
	check(p.handle_logical_click(Vector2i(320, 240)) == "album_variant_1" and img.get_pixel(320, 240) == Color.BLUE, "Cycles only eligible files")
	check(p.handle_logical_click(Vector2i(320, 240)) == "album_close_cg", "Finishes preview")
	check(p.extra_ui_renderer.get_album_cg_variants(0) == [500, 501], "Stops at the authored CSV sentinel")
	check(p.extra_ui_renderer.get_album_unlocked_variants(2, [11, 12, 13, 14, 15, 16, 17, 18, 19]) == [511, 512, 513, 514, 515, 516, 517, 518], "Counts at most eight eligible per row")
	check(p.extra_ui_renderer.get_album_cg_variants(40).is_empty(), "Does not synthesize a 41st entry")
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	print("Hy Album unlock failures=", failures)
	quit(1 if failures else 0)
