extends SceneTree

const LauncherFixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const OwnedPointer := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")

var failures := 0

class TitleArchive extends RefCounted:
	func has_entry(key: String) -> bool:
		return key.begins_with("AlbumEv") or key in ["AlbumTbl.csv", "AlbumBG1", "AlbumBG2", "AlbumHikari", "AlbumP1", "AlbumP2", "AlbumBtnExit"]
	func read_entry(key: String) -> PackedByteArray:
		if key == "AlbumTbl.csv":
			var csv := "#,0,500,501,0,508\n#,1,506\n#,2,510,511,512,513,514,515,516,517,518,519\n"
			for i in range(3, 40):
				csv += "#,%d,%d\n" % [i, 588 + i] if i != 38 else "#,38,535,534,536,537,538,587\n"
			return (csv + "#,40,500").to_ascii_buffer()
		if key in ["AlbumBG1", "AlbumBG2"]:
			return UrgalSurface.new(640, 480, Color.WHITE if key == "AlbumBG1" else Color.BEIGE).image.save_png_to_buffer()
		if key == "AlbumHikari":
			var sheet := UrgalSurface.new(106, 240, Color.BLUE)
			sheet.fill_rect(Rect2i(0, 0, 106, 80), Color.YELLOW)
			sheet.fill_rect(Rect2i(0, 80, 106, 80), Color.CYAN)
			return sheet.image.save_png_to_buffer()
		if key in ["AlbumP1", "AlbumP2"]:
			var sheet := UrgalSurface.new(69, 140, Color.MAGENTA)
			for tile in range(1, 8):
				sheet.image.fill_rect(Rect2i(0, tile * 14, 69, 14), Color8(20 * tile, 255, 30))
			sheet.image.fill_rect(Rect2i(0, 112, 69, 14), Color.PURPLE)
			sheet.image.fill_rect(Rect2i(0, 126, 69, 14), Color.GRAY)
			return sheet.image.save_png_to_buffer()
		if key == "AlbumBtnExit":
			var sheet := UrgalSurface.new(60, 56, Color.BLUE)
			sheet.image.fill_rect(Rect2i(0, 14, 60, 14), Color.PINK)
			sheet.image.fill_rect(Rect2i(0, 28, 60, 14), Color.RED)
			return sheet.image.save_png_to_buffer()
		return UrgalSurface.new(106, 80, Color.GREEN if key.right(2).to_int() <= 20 else Color.RED).image.save_png_to_buffer()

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
	p.extra_ui_renderer.bind_forms(preload("res://tests/kogado_hy/fixture_extra_forms.gd").get_form)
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
	check(p.album_hovered_slot == 0 and img.get_pixelv(first) == Color.YELLOW, "Raw MouseEnter lights even a locked slot without opening it")
	p.system_data.unlock_cg(6)
	p.open_album_menu()
	check(img.get_pixelv(first) == locked and p.handle_logical_click(first).is_empty(), "Unrelated unlock cannot open first row")
	p.system_data.unlock_cg(1)
	p.open_album_menu()
	_settle(p)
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
	await _check_owned_hover_feedback()
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_pointer_case(game)
	print("Hy Album unlock failures=", failures)
	quit(1 if failures else 0)


func _mouse(_p: KogadoHyMainPlayer, pos: Vector2, down: bool, button := MOUSE_BUTTON_LEFT, canceled := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.button_index = button
	event.pressed = down
	event.canceled = canceled
	root.push_input(event, true)


func _motion(pos: Vector2, held := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(event, true)


# Compare the requested resource frame over its page background. Original
# disabled page tiles are transparent; do not pass without testing their pixels.
func _button_frame(p: KogadoHyMainPlayer, id: String, asset: String, tile: int, label: String) -> void:
	var rect := p.extra_ui_renderer.component_rect("TAlbumMenu", id)
	var sheet := p.surface_renderer.load_surface("SR/" + asset)
	if sheet == null or not rect.has_area():
		check(false, "Missing Album button texture/geometry " + id)
		return
	var page := p.surface_renderer.load_surface("SR/AlbumBG%d" % (p.album_page + 1))
	if page == null:
		check(false, "Missing Album background for pixel oracle")
		return
	var reference := Image.create_empty(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8)
	reference.fill(Color(0.92, 0.93, 0.95))
	reference.blend_rect(page.image, rect, Vector2i.ZERO)
	reference.blend_rect(sheet.image, Rect2i(0, tile * rect.size.y, rect.size.x, rect.size.y), Vector2i.ZERO)
	var actual := p.framebuffer.surface.image.get_region(rect)
	check(actual.get_data() == reference.get_data(), "%s %s tile %d differs from the complete composited crop" % [label, id, tile])


func _button_pixels(p: KogadoHyMainPlayer) -> void:
	var ui := p.extra_ui_renderer
	var page1 := Vector2(ui.component_rect("TAlbumMenu", "PageBtn1").get_center())
	var page2 := Vector2(ui.component_rect("TAlbumMenu", "PageBtn2").get_center())
	var leave := Vector2(ui.component_rect("TAlbumMenu", "ExitBtn").get_center())
	var blank := Vector2(10, 30)
	p.open_album_menu()
	_button_frame(p, "PageBtn2", "AlbumP2", 0, "Initial unselected")
	_motion(page2)
	_button_frame(p, "PageBtn2", "AlbumP2", 1, "Pointer enter")
	_button_frame(p, "PageBtn1", "AlbumP1", 8, "Other tab remains selected")
	p._process(3.0 / 30.0)
	_button_frame(p, "PageBtn2", "AlbumP2", 1, "Before fourth native tick")
	p._process(1.0 / 30.0)
	_button_frame(p, "PageBtn2", "AlbumP2", 2, "On fourth native tick")
	p._process(24.0 / 30.0)
	_button_frame(p, "PageBtn2", "AlbumP2", 1, "Wraps seven focus frames")
	_mouse(p, page2, true)
	_button_frame(p, "PageBtn2", "AlbumP2", 1, "No separate authored down range")
	_mouse(p, page2, false)
	check(p.album_page == 1, "Click selects on matching release")
	_button_frame(p, "PageBtn2", "AlbumP2", 8, "Selected outranks hover")
	_motion(page1)
	_button_frame(p, "PageBtn1", "AlbumP1", 1, "Other tab can now hover")
	ui._album.set_state("PageBtn1", {"enabled": false})
	p._render_current_state()
	_button_frame(p, "PageBtn1", "AlbumP1", 9, "Disabled outranks existing hover")
	_mouse(p, page1, true)
	_mouse(p, page1, false)
	check(p.album_page == 1, "Disabled tab does not activate")
	ui._album.set_state("PageBtn1", {"enabled": true})
	_motion(leave)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 1, "Exit hover")
	_mouse(p, leave, true)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 2, "Exit down")
	_motion(page1, true)
	_mouse(p, page1, false)
	check(p.app_state == p.AppState.ALBUM_MENU and p.album_page == 1, "Exit release over tab cancels")
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 0, "Exit restores normal after drag-away")
	_button_frame(p, "PageBtn1", "AlbumP1", 1, "Release falls back to destination hover")
	_motion(leave)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 0, "Blur clears Exit hover")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_motion(leave)
	_motion(blank)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 0, "Moving out clears Exit hover")


func _button_deliveries(p: KogadoHyMainPlayer) -> void:
	var ui := p.extra_ui_renderer
	var page1 := Vector2(ui.component_rect("TAlbumMenu", "PageBtn1").get_center())
	var page2 := Vector2(ui.component_rect("TAlbumMenu", "PageBtn2").get_center())
	var hidden := Vector2(ui.component_rect("TAlbumMenu", "PageBtn3").get_center())
	var leave := Vector2(ui.component_rect("TAlbumMenu", "ExitBtn").get_center())
	var blank := Vector2(10, 30)
	p.system_data.unlocked_cgs.clear()
	p.open_album_menu()
	_settle(p)
	var fb := p.framebuffer
	var targets := ui.album_release_targets(fb, 0)
	check(targets.has("album_exit") and targets.has("album_page_one") and targets.has("album_page_two")
		and targets.size() == 3,
		"Fresh submitted page offers both ordinary page callbacks and Exit")
	fb.present()
	check(ui.album_release_targets(fb, 0).is_empty(), "An unrelated CPU submission cannot inherit Album ownership")
	p._render_current_state()
	ui._album.set_state("PageBtn2", {"enabled": false})
	check(ui.album_release_targets(fb, 0).is_empty(), "Input-layout changes retire the old Album projection")
	p._render_current_state()
	var disabled_targets := ui.album_release_targets(fb, 0)
	check(disabled_targets.has("album_exit") and disabled_targets.has("album_page_one")
		and disabled_targets.size() == 2, "Disabled Page 2 is absent after actual repaint")
	ui._album.set_state("PageBtn2", {"enabled": true})
	p._render_current_state()
	check(ui.album_release_targets(fb, 0) == targets, "A fresh matching repaint can demonstrate the same targets")
	var labels: Array[String] = []
	var action := [""]
	var uploads := [0]
	var submit := func(_seq: int, _ts: int, _im: Image) -> void: labels.append(action[0])
	var changed := func() -> void: uploads[0] += 1
	fb.canvas_submitted.connect(submit)
	fb.texture.changed.connect(changed)
	var idle := fb.surface.image.get_data()
	action[0] = "same selected tile"
	_motion(page1)
	_mouse(p, page1, true)
	check(ui.album_has_capture() and p.album_page == 0, "same selected tile still holds actual click ownership")
	_mouse(p, page1, false)
	check(not ui.album_has_capture() and p.album_page == 0, "same-page release retires the capture")
	_motion(blank)
	_motion(hidden)
	_mouse(p, hidden, true)
	_mouse(p, hidden, false)
	check(not ui.album_has_capture() and p.album_page == 0 and idle == fb.surface.image.get_data(),
		"selected tab and truly hidden third page leave the complete Album unchanged")

	action[0] = "page entered"
	_motion(page2)
	_button_frame(p, "PageBtn2", "AlbumP2", 1, "Live first focus frame")
	p._process(3.0 / 30)
	action[0] = "page animated"
	p._process(1.0 / 30)
	_button_frame(p, "PageBtn2", "AlbumP2", 2, "Live intermediate focus frame")
	action[0] = "same captured tile"
	_mouse(p, page2, true)
	check(ui.album_has_capture() and p.album_page == 0, "authored Page tab without Down artwork still captures")
	_motion(blank, true)
	action[0] = "page drag-out"
	_mouse(p, blank, false)
	check(p.album_page == 0 and not ui.album_has_capture(), "release outside cancels the Page receiver")
	_button_frame(p, "PageBtn2", "AlbumP2", 0, "Canceled Page returns to the idle tile")
	action[0] = "page re-entered by press"
	_mouse(p, page2, true)
	action[0] = "page changed"
	_mouse(p, page2, false)
	check(p.album_page == 1 and not ui.album_has_capture(), "matching release selects exactly the authored page")
	_button_frame(p, "PageBtn2", "AlbumP2", 8, "Selected Page paints its own frame")

	action[0] = "exit entered"
	_motion(leave)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 1, "Live Exit focus frame")
	action[0] = "exit held"
	_mouse(p, leave, true)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 2, "Live Exit hold frame")
	_motion(page2, true)
	action[0] = "exit canceled"
	_mouse(p, page2, false)
	_button_frame(p, "ExitBtn", "AlbumBtnExit", 0, "Live Exit recovers after drag")
	check(p.app_state == p.AppState.ALBUM_MENU and p.album_page == 1 and not ui.album_has_capture(),
		"Exit uses its own captured receiver; drag across a selected tab does not close Album")
	fb.canvas_submitted.disconnect(submit)
	fb.texture.changed.disconnect(changed)
	var expected := ["page entered", "page animated", "page drag-out", "page re-entered by press",
		"page changed", "exit entered", "exit held", "exit canceled"]
	check(labels == expected and uploads[0] == expected.size(),
		"Album real texture submissions preserve only effective tile changes: %s" % [labels])
	print("Album tile delivery CPU/texture=", labels.size(), "/", uploads[0], " expected=", expected.size())


# The shared explorer seals click commands. Mouse motion is not an Album
# command, so this separate scoped probe only follows real positive offers.
func _check_owned_hover_feedback() -> void:
	var healthy := await _owned_hover_fixture("open")
	var flattened := await _owned_hover_fixture("open", true)
	var disabled := await _owned_hover_fixture("disabled")
	var missed := await _owned_hover_fixture("disabled", false, true)
	var left := {"page_1": {"album_exit": "focus", "album_page_one": "capture_gap", "album_page_two": "focus"},
		"page_2": {"album_exit": "focus", "album_page_one": "focus", "album_page_two": "capture_gap"}}
	var fault := left.duplicate(true)
	fault.page_1.album_page_two = "missing_focus"
	check(healthy == left and flattened == fault, "Independent live Album owners distinguish a missing hover with the same final frame: %s / %s" % [healthy, flattened])
	check(disabled == {"page_1": {"album_exit": "focus", "album_page_one": "capture_gap"}},
		"Disabled Page is not probed; the independently located Exit still is; selected no-op motion without paint stays unknown")
	check(missed == {"page_1": {"album_exit": "capture_gap", "album_page_one": "capture_gap"}},
		"Omitted actual hover submission is unknown, not a missing effect")
	print("Album authored hover: healthy=", healthy, " flattened=", flattened, " disabled=", disabled, " dropped=", missed)


func _owned_hover_fixture(layout: String, flat := false, drop := false) -> Dictionary:
	var temp := DirAccess.create_temp("urgal-hy-album-hover")
	if temp == null:
		return {}
	var folder := temp.get_current_dir()
	var art := {}
	var archive := TitleArchive.new()
	for asset in ["AlbumP1", "AlbumP2", "AlbumBtnExit"]:
		art[asset] = archive.read_entry(asset)
	if flat:
		# A valid DFM and atlas with unchanged Normal/Selected/Disabled
		# art. Only Page 2's authored Focus frames paint its idle color.
		var sheet := Image.new()
		if sheet.load_png_from_buffer(art.AlbumP2) != OK:
			return {}
		sheet.fill_rect(Rect2i(0, 14, 69, 98), Color.MAGENTA)
		art.AlbumP2 = sheet.save_png_to_buffer()
	var game := folder.path_join("game")
	LauncherFixture._make_title_offer_fixture(game, true, false, 0, false, false, "", layout, -1, art)
	var host := LauncherFixture.LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	var result := {}
	if host.boot_game_dir(game).ok and host.active_patches.is_empty():
		await process_frame
		var owner := OwnedPointer.new(host, Callable(), OwnedPointer.SETTLE_MS,
			false, false, false, false, false, Callable(), Callable(), true)
		var fb := owner._fb
		var trace := {"last": [], "uploads": 0, "commands": 0, "motions": 0, "drop": false}
		fb.canvas_submitted.connect(func(seq: int, _stamp: int, image: Image) -> void:
			if trace.drop:
				trace.drop = false # Keep the producer and real texture untouched.
			elif image.get_size() == fb.logical_size and image.get_format() == Image.FORMAT_RGBA8:
				trace.last = [seq, fb.submitted_input_projection, image.duplicate()])
		fb.texture.changed.connect(func() -> void: trace.uploads += 1)
		fb.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseMotion:
				trace.motions += 1)
		owner._forms.pointer_release_received.connect(func(_scope: StringName, _action: String) -> void: trace.commands += 1)
		var step := owner.observe()
		var action := "album" # A real Title offer; no position or direct open.
		for _pass in range(2):
			if not step.get("candidates", PackedStringArray()).has(action):
				break
			var entered := await owner.submit(step.ticket, action)
			step = owner.observe()
			if entered.get("kind") != "action" or entered.get("state") != step.get("state") \
					or step.get("state", {}).get("scene") != "album" or step.get("catalog_complete") != false:
				break
			var offers: Dictionary = owner._album_offer().get("targets", {})
			var page_results := {}
			action = ""
			for candidate: String in step.candidates:
				var live := owner._album_offer()
				if live.get("targets", {}) != offers:
					break
				page_results[candidate] = _probe_hover(owner, live, candidate, trace, drop)
				if candidate.begins_with("album_page_") and not live.get("retained_noops", {}).has(candidate):
					action = candidate # Follow a distinct live page successor at most once.
			result[step.state.selection] = page_results
			step = owner.observe()
		var retired := owner._album_offer()
		if not retired.get("targets", {}).is_empty():
			fb.present() # No album input projection; retire the previous witness.
			var before := [fb.perf_submit_sequence, trace.motions, trace.commands]
			check(_probe_hover(owner, retired, retired.targets.keys()[0], trace, false) == "unverified" \
				and before == [fb.perf_submit_sequence, trace.motions, trace.commands],
				"Never send motion from a retired Album projection")
		check(fb.is_inside_tree() and owner._same_session() and owner._player.saves.list_files().is_empty(),
			"Scoped hover leaves the generated installation clean")
	host.stop_game()
	host.free()
	temp = null
	check(not DirAccess.dir_exists_absolute(folder), "Generated Album installation retired")
	return result


func _probe_hover(owner: OwnedPointer, live: Dictionary, action: String, trace: Dictionary, drop: bool) -> String:
	var fb := owner._fb
	var ui := owner._player.extra_ui_renderer
	if live.is_empty() or owner._viewport != root or live != owner._album_offer() \
			or not live.targets.has(action) or ui.album_has_capture():
		return "unverified"
	var point: Array = live.targets[action]
	var id := ui._album.hit_test(point[0])
	# Try the live canvas's corners, not a named district, and refuse if
	# none is inside the viewport and independently hit-tests as neutral.
	var outside := []
	for logical: Vector2i in [Vector2i.ZERO, fb.logical_size - Vector2i.ONE]:
		if ui._album.hit_test(logical).is_empty():
			outside = owner._avg_pointer_target(logical)
			if not outside.is_empty():
				break
	if outside.is_empty() or id.is_empty():
		return "unverified"
	var commands: int = trace.commands
	if not ui._album_hover_button.is_empty():
		_motion(outside[1]) # A just-selected Page still owns the previous raw hover.
		var reset := owner._album_offer()
		if reset.get("owner") != live.owner or reset.get("targets") != live.targets \
				or not ui._album_hover_button.is_empty() or trace.commands != commands:
			return "unverified"
		live = reset
	var start: Array = trace.last
	var n: int = fb.perf_submit_sequence
	var updates: int = trace.uploads
	if start.size() != 3 or start[0] != n or start[1] != live.projection:
		return "capture_gap"
	var motions: int = trace.motions
	trace.drop = drop
	_motion(point[1])
	trace.drop = false
	var inside: Array = trace.last
	var moved := owner._album_offer()
	if moved.get("owner") != live.owner or moved.get("targets") != live.targets \
			or ui._album_hover_button != id or owner._viewport.gui_get_hovered_control() != fb \
			or trace.commands != commands or trace.motions != motions + 1 or ui.album_has_capture():
		return "unverified"
	_motion(outside[1])
	var left := owner._album_offer()
	if left.get("owner") != live.owner or left.get("targets") != live.targets \
			or not ui._album_hover_button.is_empty() or ui.album_has_capture() \
			or trace.commands != commands or trace.motions != motions + 2:
		return "unverified"
	if fb.perf_submit_sequence != n + 2 or trace.uploads != updates + 2 \
			or inside[0] != n + 1 or inside[1] != moved.projection \
			or trace.last[0] != n + 2 or trace.last[1] != left.projection:
		return "capture_gap"
	var idle: PackedByteArray = start[2].get_data()
	if trace.last[2].get_data() != idle:
		return "wrong_restore"
	if inside[2].get_data() == idle:
		return "missing_focus"
	# Independent known opaque fixture art, compared against complete
	# submitted RGBA, not the hover flag, selected tile, or a redraw count.
	var expected: Image = start[2].duplicate()
	expected.fill_rect(ui._album.rect(id), Color.PINK if action == "album_exit" else Color8(20, 255, 30))
	return "focus" if inside[2].get_data() == expected.get_data() else "wrong_focus"


func _resize_pixels(p: KogadoHyMainPlayer) -> void:
	var ui := p.extra_ui_renderer
	var page2 := Vector2(ui.component_rect("TAlbumMenu", "PageBtn2").get_center())
	var original_size := p.framebuffer.size
	p.open_album_menu()
	_motion(page2)
	p._process(4.0 / 30.0)
	_button_frame(p, "PageBtn2", "AlbumP2", 2, "Hover animates before resize")
	# Exercise the hosted Control's real resized signal without a window
	# manager or OS pointer warp. No second pointer event is sent on resize.
	p.framebuffer.size = original_size * 2.0
	check(p.framebuffer.screen_to_logical(page2) == Vector2i(179, 27), "Static pointer maps outside the tab at double scale")
	_button_frame(p, "PageBtn2", "AlbumP2", 0, "Resizing clears stale hover without a pointer event")
	p._process(8.0 / 30.0)
	_button_frame(p, "PageBtn2", "AlbumP2", 0, "Stale hover does not keep animating")
	_button_frame(p, "PageBtn1", "AlbumP1", 8, "Resize does not change selected page")
	_motion(page2 * 2.0)
	_button_frame(p, "PageBtn2", "AlbumP2", 1, "Scaled motion reacquires hover")
	_mouse(p, page2 * 2.0, true)
	p.framebuffer.size = original_size
	check(ui.album_has_capture() and p.album_page == 0, "Resize neither cancels valid capture nor clicks")
	_mouse(p, page2, false)
	check(not ui.album_has_capture() and p.album_page == 1, "Release over the same remapped tab still acts")
	_button_frame(p, "PageBtn2", "AlbumP2", 8, "Remapped release draws selected tile")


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
		check(props.ThumbNail19.OnMouseEnter == "ThumbNailMouseEnter" and not props.ThumbNail19.has("OnMouseLeave"), "Unframed tail still receives enter events")
		check(props.LightPanel.NumBlock == 3 and not props.LightPanel.has("OnAnime"), "LightPanel is a three-block atlas without an animation handler")
		check(props.ThumbNail01.OnMouseDown == "ThumbNailMouseDown" and props.PicturePanel.OnMouseDown == "PicturePanelMouseDown", "Original Album raw panel handlers")
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	_wave_case(p, game.is_empty())
	_grid_case(p)
	_button_pixels(p)
	if game.is_empty():
		_button_deliveries(p)
	_resize_pixels(p)
	p.system_data.unlocked_cgs.clear()
	p.system_data.unlock_cg(0)
	p.system_data.unlock_cg(1)
	p.open_album_menu()
	check(p.extra_ui_renderer.uses_authored_form("TAlbumMenu"), "album uses the intended form source")
	var first := p.extra_ui_renderer.component_rect("TAlbumMenu", "ThumbNail01").get_center()
	var page := Vector2(p.extra_ui_renderer.component_rect("TAlbumMenu", "PageBtn2").get_center())
	var leave := Vector2(p.extra_ui_renderer.component_rect("TAlbumMenu", "ExitBtn").get_center())
	var outside := Vector2(-10, -10)
	var releases: Array[String] = []
	var commits: Array[Array] = []
	p._forms.pointer_release_received.connect(func(scope: StringName, action: String) -> void:
		if scope == &"album":
			releases.append(action))
	p._forms.album_pointer_dispatched.connect(func(action: String, result: String) -> void: commits.append([action, result]))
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
	check(releases.is_empty() and commits.is_empty(), "Canceled, off-target and wrong-button releases have no receipt")
	_mouse(p, page, true)
	_mouse(p, page, false)
	check(p.album_page == 1 and releases == ["album_page_two"] and commits == [["album_page_two", "album_page_1"]],
		"Same-button release issues exactly one receipt and commits the authored page")
	releases.clear()
	commits.clear()
	p.open_album_menu()
	p.handle_logical_move(first)
	_mouse(p, first, true, MOUSE_BUTTON_WHEEL_UP)
	check(p.album_viewing_cg == -1, "Wheel does not open thumbnails")
	_mouse(p, first, true)
	check(p.album_viewing_cg == 0, "Thumbnail opens on down")
	check(not p._forms.owns_album_pointer() and p.extra_ui_renderer.album_release_targets(p.framebuffer, 0).is_empty(),
		"Submitted PicturePanel overlay is neither an Album pointer owner nor a release projection")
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
	check(p.app_state == p.AppState.ALBUM_MENU and p.album_page == 0 and releases.is_empty() and commits.is_empty(),
		"Preview clicks and Exit drag-out do not emit Album release receipts")
	_mouse(p, leave, true)
	_mouse(p, leave, false)
	check(preload("res://tests/kogado_hy/isolated_player.gd").finish_title_return(p)
		and releases == ["album_exit"] and commits == [["album_exit", "album_exit"]],
		"Exit commits once on a same-button release and finishes any authored return")
	p.free()


# The supplied backgrounds have a single-pixel line darker than both
# neighbours along the left edge (66–78 rows, versus 0 on unframed cells).
func _has_border(img: Image, bounds: Rect2i) -> bool:
	var x := bounds.position.x
	var darker := 0
	for y in range(bounds.position.y + 1, bounds.end.y - 1):
		if minf(img.get_pixel(x - 1, y).g, img.get_pixel(x + 1, y).g) - img.get_pixel(x, y).g > 0.09:
			darker += 1
	return darker > bounds.size.y / 2


func _grid_case(p: KogadoHyMainPlayer) -> void:
	var ui := p.extra_ui_renderer
	var img := p.framebuffer.surface.image
	var page := ui.component_rect("TAlbumMenu", "PageBtn2").get_center()
	var tail := ui.component_rect("TAlbumMenu", "ThumbNail19")
	p.system_data.unlocked_cgs.clear()
	p.avg_anim_tick = 8
	p.open_album_menu()
	check(ui.get_album_cg_variants(38) == [535, 534, 536, 537, 538, 587], "Unframed slot 38 retains six authored variants")
	for stage in ["clean", "partial", "full"]:
		if stage == "partial":
			p.system_data.unlock_cg(35)
		elif stage == "full":
			for i in 128:
				p.system_data.unlock_cg(i)
		p.open_album_menu()
		for side in 2:
			if side == 1:
				_mouse(p, page, true)
				_mouse(p, page, false)
			_settle(p)
			var bg := p.surface_renderer.load_surface("SR/AlbumBG%d" % (side + 1))
			check(bg != null and p.album_page == side, "Page loaded for " + stage)
			if bg == null:
				return
			for i in 20:
				var bounds := ui.component_rect("TAlbumMenu", "ThumbNail%02d" % (i + 1))
				var slot := side * 20 + i
				if stage == "clean" and p.engine.is_booted:
					check(_has_border(img, bounds) == (slot < 36), "Original frame layout: 20 + 16; slot %d" % slot)
				var expected := bg.image.get_region(bounds)
				if stage == "full" or (stage == "partial" and slot == 38):
					var thumb := p.surface_renderer.load_surface("SR/AlbumEv%02d" % (slot + 1))
					if thumb == null:
						check(false, "Missing thumbnail %d" % slot)
						continue
					expected = thumb.image
				check(bounds.size == Vector2i(106, 80) and img.get_region(bounds).get_data() == expected.get_data(), "%s slot %d must match source pixels" % [stage, slot])
		if stage == "clean":
			_mouse(p, tail.get_center(), true)
			_mouse(p, tail.get_center(), false)
			check(p.album_viewing_cg == -1, "Unframed locked slot cannot open")
			p.handle_logical_move(tail.get_center())
			p.handle_logical_move(page)
			check(p.album_hovered_slot == 18, "Light persists when moving to a control without a thumbnail enter handler")
			p.handle_logical_click(ui.component_rect("TAlbumMenu", "PageBtn1").get_center())
			check(p.album_hovered_slot == -1, "Page change clears the light")
			continue
		var light := p.surface_renderer.load_surface("SR/AlbumHikari")
		check(light != null, "LightPanel atlas present")
		if light == null:
			return
		var expected_lit := img.get_region(tail)
		expected_lit.blend_rect(light.image, Rect2i(Vector2i.ZERO, tail.size), Vector2i.ZERO)
		var motion := InputEventMouseMotion.new()
		motion.position = tail.get_center()
		root.push_input(motion, true)
		check(p.album_hovered_slot == 18 and ui.component_rect("TAlbumMenu", "LightPanel") == tail, "Light follows authored slot")
		for tick in 16:
			p._process(1.0 / 30.0)
			if tick == 8:
				p.avg_anim_tick = 4
				p._render_current_state()
			check(img.get_region(tail).get_data() == expected_lit.get_data(), "Static LightPanel must not borrow AVG phase: %d" % tick)
		_mouse(p, tail.get_center(), true)
		_mouse(p, tail.get_center(), false)
		check(p.album_viewing_cg == 38, "An unlocked tail slot accepts the same pointer")
		p._handle_key(KEY_ESCAPE)
		check(p.album_hovered_slot == -1 and img.get_region(tail).get_data() == p.surface_renderer.load_surface("SR/AlbumEv39").image.get_data(), "Close removes light without masking the thumbnail")


func _settle(p: KogadoHyMainPlayer) -> void:
	for tick in 40:
		p._process(1.0 / 30.0)


func _check_mix(seen: Color, expected: Color, label: String) -> void:
	var error := maxf(absf(expected.r - seen.r), maxf(absf(expected.g - seen.g), absf(expected.b - seen.b)))
	check(error <= 2.0 / 255.0, label)


func _wave_case(p: KogadoHyMainPlayer, synthetic: bool) -> void:
	var ui := p.extra_ui_renderer
	var img := p.framebuffer.surface.image
	var first := ui.component_rect("TAlbumMenu", "ThumbNail01").get_center()
	var page1 := ui.component_rect("TAlbumMenu", "PageBtn1").get_center()
	var page2 := ui.component_rect("TAlbumMenu", "PageBtn2").get_center()
	p.system_data.unlocked_cgs.clear()
	for i in 128:
		p.system_data.unlock_cg(i)
	p.open_album_menu()
	var bg := p.surface_renderer.load_surface("SR/AlbumBG1").image
	var old := p.surface_renderer.load_surface("SR/AlbumEv01").image.get_pixel(53, 40)
	check(img.get_pixelv(first) == bg.get_pixelv(first), "Entering the Album starts at zero thumbnail opacity")
	for tick in 40:
		p._process(1.0 / 30.0)
		if tick == 15:
			_check_mix(img.get_pixelv(first), bg.get_pixelv(first).lerp(old, 0.5), "Incoming-only half wave")
	var incoming := p.surface_renderer.load_surface("SR/AlbumEv21").image
	if synthetic:
		incoming.set_pixel(54, 40, Color.TRANSPARENT)
	var next_bg := p.surface_renderer.load_surface("SR/AlbumBG2").image
	_mouse(p, page2, true)
	_mouse(p, page2, false)
	check(img.get_pixelv(first) == old and p.album_page == 1, "New page accepts input before old thumbnails disappear")
	_mouse(p, first, true)
	_mouse(p, first, false)
	check(p.album_viewing_cg == 20, "Preview targets destination, not the visible old thumbnail")
	p._process(0.5)
	p._handle_key(KEY_ESCAPE)
	check(img.get_pixelv(first) == old, "PicturePanel suspends the wave")
	p._process(0.0)
	p._process(0.5)
	p.handle_logical_click(page2)
	for tick in range(1, 40):
		if tick > 1:
			p._process(1.0 / 30.0)
		if tick not in [1, 8, 16, 32, 39]:
			continue
		if tick == 16 and synthetic:
			var hole := first + Vector2i.RIGHT
			_check_mix(img.get_pixelv(hole), old.lerp(next_bg.get_pixelv(hole), 0.5), "Transparent destination exposes its page, not stale CG")
			check(incoming.get_pixel(54, 40).a == 0, "Mix leaves source alpha intact")
		for i in 20:
			var pos := ui.component_rect("TAlbumMenu", "ThumbNail%02d" % (i + 1)).get_center()
			var a := p.surface_renderer.load_surface("SR/AlbumEv%02d" % (i + 1)).image.get_pixel(53, 40)
			var b := p.surface_renderer.load_surface("SR/AlbumEv%02d" % (i + 21)).image.get_pixel(53, 40)
			var expected := a.lerp(b, clampf((tick - floori(i / 5.0) - i % 5) / 32.0, 0.0, 1.0))
			_check_mix(img.get_pixelv(pos), expected, "Wave mismatch at tick %d cell %d" % [tick, i])
	if synthetic:
		incoming.set_pixel(54, 40, Color.RED)
	p.handle_logical_click(page1)
	check(img.get_pixelv(first) == bg.get_pixelv(first), "Reversing an active wave discards the interrupted thumbnails")
	_settle(p)
	p.system_data.unlocked_cgs.clear()
	p.handle_logical_click(page2)
	check(img.get_pixelv(first) == old and p.handle_logical_click(first).is_empty(), "Outgoing-only cell cannot open a locked destination")
	for tick in 40:
		p._process(1.0 / 30.0)
		if tick == 15:
			_check_mix(img.get_pixelv(first), old.lerp(next_bg.get_pixelv(first), 0.5), "Outgoing-only half wave")
	check(img.get_pixelv(first) == next_bg.get_pixelv(first), "Outgoing-only cell fades to the new page background")
