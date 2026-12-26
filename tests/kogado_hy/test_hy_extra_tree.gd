extends SceneTree
## Probe the SR initializer boundary using the same mutations against recovered
## forms and, optionally, private forms scanned by the actual player.
const Layout := preload("res://tests/kogado_hy/fixture_extra_forms.gd")
var failures := 0
var forms := {}


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _find(kind: String, id: String) -> Dictionary:
	for node in forms[kind].children:
		if node.name == id:
			return node
	return {}


func _run() -> void:
	var player := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
		quit(1)
		return
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty() and player.boot_game(game) != OK:
		push_error("Original game boot failed")
		quit(1)
		return
	var r := player.extra_ui_renderer
	var sr := player.surface_renderer
	var roots := {"TMusicSelMenu": Layout.music(), "TMapUnit": Layout.town(),
		"TAlbumMenu": Layout.album(), "TSongSelectMenu": Layout.song()}
	for kind: String in roots:
		if game.is_empty():
			var panel: Dictionary = roots[kind]
			var children: Array = panel.children
			panel.children = []
			for node in children:
				node.props.Parent = panel.name
			children.append(panel) # explicit forward Parent reference
			forms[kind] = {"class": kind, "children": children}
		else:
			forms[kind] = player.engine.get_dfm_form(kind).duplicate(true)
			if forms[kind].is_empty():
				push_error("Missing private DFM: " + kind)
				quit(1)
				return

	# Relocate a renamed control: the action follows its callback, not its id.
	var next := _find("TSongSelectMenu", "BtnNext")
	next.name = "MovedControl"
	next.props.merge({"OffsetX": 11, "OffsetY": 35, "Text": "Probe.png"}, true)
	sr._surface_cache["SR/Probe"] = UrgalSurface.new(32, 6 * 11, Color.FUCHSIA)
	_find("TMusicSelMenu", "BtnSelBgm17").props.merge({"OffsetX": 7, "OffsetY": 33}, true)
	_find("TAlbumMenu", "ThumbNail04").props.merge({"OffsetX": 4, "OffsetY": 4}, true)
	_find("TAlbumMenu", "ExitBtn").props.Enabled = false
	_find("TMapUnit", "MapBtn06").props.merge({"OffsetX": 130, "OffsetY": 30}, true)
	_find("TMapUnit", "MapBtn09").props.merge({"OffsetX": 130, "OffsetY": 40}, true)
	var atlas := UrgalSurface.new(30, 4 * 30, Color.GREEN)
	atlas.image.set_pixel(3, 2, Color.TRANSPARENT)
	sr._surface_cache["SR/MapPoint"] = atlas
	# Model engine.get_dfm_form(): unsupported forms return {}, not a
	# Dictionary lookup error. The partial authoring set is intentional.
	r.bind_forms(func(kind: String) -> Dictionary: return forms.get(kind, {}))
	_check(not r.uses_authored_form("TSongRankingMenu") and not r.ranking.authored,
		"Missing Ranking remains unsupported without disturbing other forms")
	for kind: String in forms:
		_check(r.uses_authored_form(kind), kind + " unexpectedly fell back")
	var moved := r.component_rect("TSongSelectMenu", "MovedControl")
	_check(moved == Rect2i(11, 35, 32, 11), "Moved button takes its dimensions from the strip")
	r.render_song_select(game, player.engine.codec, "SR01")
	_check(player.framebuffer.surface.image.get_pixelv(moved.get_center()) == Color.FUCHSIA, "Moved button paints at hit origin")
	_check(r.press_song_select(moved.get_center()) == "next" and r.captured_song_select() == "next", "Callback follows renamed control")
	_check(r.release_song_select(moved.end).is_empty(), "Half-open release cancels")
	_check(r.hit_test_song_select(Layout.SSEL_BTN_NEXT_RECT.get_center()).is_empty(), "No stale song target")
	var row := r.component_rect("TMusicSelMenu", "BtnSelBgm17")
	r.render_music_sel(17, false, false, false)
	_check(r.component_rect("TMusicSelMenu", "LightPanel") == row and row.position == Vector2i(7, 33), "Music light follows relocated row")
	_check(r.press_music_sel(row.get_center()).get("index") == 17, "Music press captures moved row")
	r.cancel_extra_presses()
	_check(r.release_music_sel(row.get_center()).type == "none", "Canceled row cannot select later")
	_check(r.hit_test_album(Vector2i(20, 20), 1).get("cg_idx") == 23, "Moved thumbnail uses Tag plus page")
	_check(r.press_album(Vector2i(20, 20), 1).type == "thumb" and not r.album_has_capture(), "Raw thumbnail is immediate")
	_check(r.hit_test_album(r.component_rect("TAlbumMenu", "ExitBtn").get_center(), 0).type == "none", "Disabled exit is inert")
	var mask := (1 << 5) | (1 << 8)
	var overlap := Vector2i(133, 42)
	_check(r.hit_test_map(overlap, mask, -1) == 5, "Transparent front pin falls through")
	_check(r.hit_test_map(overlap, mask, 8) == 8, "Front hover tile is opaque")
	_check(r.hit_test_map(overlap, 1 << 8, -1) == -1, "Hidden back pin cannot answer")
	_check(r.map_release_inside(8, overlap), "Release uses bounds, not alpha")
	_check(r.press_map(overlap, mask, -1) == 5 and r.captured_map() == 5, "Transparent front pin preserves back capture")
	_check(r.release_map(overlap, mask, 8) == 5 and r.captured_map() == -1, "Opaque front tile cannot steal release")
	_check(r.press_map(overlap, mask, 8) == 8 and r.release_map(overlap, mask, -1) == 8, "Transparent release inside captured bounds")
	r.press_map(overlap, mask, 8)
	_check(r.release_map(overlap, 1 << 5, 8) == -1, "Mask deactivation invalidates capture")
	r.bind_forms(Callable())
	_check(not r.uses_authored_form("TSongSelectMenu") and r.hit_test_song_select(moved.get_center()).is_empty()
		and not r.render_song_select(game, player.engine.codec, "SR01"), "Absent forms neither pick nor paint old or synthetic controls")
	player.free()
	print("Hy Extra tree failures=", failures)
	quit(int(failures != 0))
