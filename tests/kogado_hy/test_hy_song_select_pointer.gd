extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
# Independent native artwork crop, not a pointer target.
const NEXT_RECT := Rect2i(456, 384, 100, 27)
const PHASE_COLORS := [Color.RED, Color.GREEN, Color.BLUE, Color.MAGENTA, Color.YELLOW, Color.CYAN]

class Player extends KogadoHyMainPlayer:
	var requested_play := ""
	func start_musicu_session(song_code: String = "SR01", _return_to_avg: bool = false) -> bool:
		requested_play = song_code
		return true


class TestProfile extends SrTitleProfile:
	func _has_song_pack(_game_dir: String, code: String) -> bool:
		return code in ["SR01", "SR02", "SR12"]


class Pak extends RefCounted:
	func has_entry(path: String) -> bool:
		return path in ["SSelBtnNext", "SSelBtnBack", "SSelBtnPlay", "SSelBtnExit"]
	func read_entry(path: String) -> PackedByteArray:
		var short := path == "SSelBtnExit"
		var w := 60 if short else 100
		var h := 14 if short else 27
		var count := 4 if short else 6
		var atlas := UrgalSurface.new(w, count * h, Color.BLACK)
		for i in range(count):
			atlas.image.fill_rect(Rect2i(0, i * h, w, h), PHASE_COLORS[i])
		return atlas.image.save_png_to_buffer()


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	_case("")
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_case(game)
	print("Hy Song Select pointer failures=", failures)
	quit(0 if failures == 0 else 1)


func _case(game: String) -> void:
	var p := Player.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	var had_old := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, p)
	if had_old:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		_expect(false, "attach Song Select")
		p.free()
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	var live := not game.is_empty()
	if live:
		if p.boot_game(game) != OK:
			_expect(false, "boot authorized original game")
			p.free()
			return
		_check_dfm(p.engine.get_dfm_form("TSongSelectMenu"))
	else:
		p.engine.profile = TestProfile.new()
		p.vfs.mount_provider("SR", Pak.new())
	_expect(p.system_data.unlocked_bgm == [1], "fresh SRSys grants SR01 and nothing else")
	p.open_song_select()
	var renderer := p.extra_ui_renderer
	_expect(renderer.uses_authored_form("TSongSelectMenu"), "song input uses the intended form source")
	var next_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnNext").get_center())
	var back_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnBack").get_center())
	var play_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
	var exit_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnExit").get_center())
	if not live:
		_check_observation(p, next_point)
	# No unlocks yet. One card, including after either input device wraps.
	_mouse(p, next_point, true)
	_mouse(p, next_point, false)
	_expect(p.song_sel_index == 0, "fresh Next cannot expose SR02")
	_key(p, KEY_LEFT)
	_key(p, KEY_SPACE)
	_expect(p.requested_play == "SR01", "fresh Left/Space stays on SR01")
	p.requested_play = ""
	p.system_data.unlock_bgm(12)
	p.system_data.unlock_bgm(11) # no Song.pak in the released set
	p.open_song_select()
	_mouse(p, play_point, true)
	_key(p, KEY_RIGHT)
	_mouse(p, play_point, false)
	_expect(p.requested_play.is_empty(), "held PLAY cannot retarget after keyboard navigation")
	_key(p, KEY_ENTER)
	_expect(p.requested_play == "SR12", "skip locked and missing cards, independent of numeric gaps")
	p.requested_play = ""
	_mouse(p, next_point, true)
	_key(p, KEY_RIGHT)
	_mouse(p, next_point, false)
	_expect(p.song_sel_index == 0, "keyboard navigation cancels pending Next")
	p.system_data.unlock_bgm(2)
	p.open_song_select()
	_move(p, next_point)
	var focus_1 := _crop(p)
	_frame(p, 1, live, "hover begins at first focus frame")
	_ticks(p, 3)
	_expect(_crop(p) == focus_1, "first focus frame held for three ticks")
	_ticks(p, 1)
	var focus_2 := _crop(p)
	_frame(p, 2, live, "fourth tick advances to focus frame two")
	_expect(focus_2 != focus_1, "stationary hover advances original focus art")
	_ticks(p, 4)
	var focus_3 := _crop(p)
	_frame(p, 3, live, "third focus frame")
	_expect(focus_3 != focus_2, "third focus artwork differs")
	_ticks(p, 4)
	_expect(_crop(p) == focus_1, "authored three-frame loop wraps back")

	p.song_sel_index = 0
	p.open_song_select()
	_mouse(p, next_point, true)
	_frame(p, 4, live, "left press paints the down frame")
	_expect(p.song_sel_index == 0, "press doesn't advance")
	if live:
		_expect(_crop(p) != focus_1 and _crop(p) != focus_2 and _crop(p) != focus_3, "real pressed art differs from focus")
	_move(p, back_point, true)
	_mouse(p, back_point, false)
	_expect(p.song_sel_index == 0, "release on sibling cancels without retargeting")
	p.song_sel_index = 0
	_mouse(p, next_point, true)
	_mouse(p, next_point, false)
	_mouse(p, next_point, false)
	_expect(p.song_sel_index == 1, "valid captured release invokes Next exactly once")

	p.song_sel_index = 0
	_mouse(p, next_point, true)
	_mouse(p, next_point, false, true)
	_expect(p.song_sel_index == 0, "canceled release cannot invoke Next")
	p.song_sel_index = 0
	_mouse(p, next_point, true)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_mouse(p, next_point, false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_expect(p.song_sel_index == 0, "focus loss clears captured press")
	p.song_sel_index = 0
	_mouse(p, next_point, true)
	_key(p, KEY_ESCAPE)
	_expect(p.app_state == p.AppState.TITLE, "menu exits with Escape while pressed")
	p.open_song_select()
	_mouse(p, next_point, false)
	_expect(p.song_sel_index == 0, "stale release after reopening does not dispatch")
	p.song_sel_index = 0
	_key(p, KEY_LEFT)
	_expect(p.song_sel_index == 2, "keyboard wraps across only the three installed unlocked cards")
	_key(p, KEY_RIGHT)
	_expect(p.song_sel_index == 0, "keyboard returns to first song")
	_mouse(p, play_point, true)
	_expect(p.requested_play.is_empty(), "Play not routed on press")
	_mouse(p, play_point, false)
	_expect(p.requested_play == "SR01", "Play routes same selected song on release")
	p.requested_play = ""
	_key(p, KEY_RIGHT)
	_mouse(p, play_point, true)
	p.system_data.unlocked_bgm.erase(2)
	_mouse(p, play_point, false)
	_expect(p.requested_play.is_empty() and p.selected_song_code() == "SR01", "revoked card cannot play or retarget on release")
	renderer._song.set_state("BtnNext", {"enabled": false})
	_key(p, KEY_RIGHT)
	_expect(p.selected_song_code() == "SR01", "disabled Next rejects keyboard input")
	renderer._song.set_state("BtnNext", {"enabled": true})
	_mouse(p, exit_point, true)
	_expect(p.app_state == p.AppState.SONG_SELECT, "Exit not routed on press")
	_mouse(p, exit_point, false)
	_expect(p.app_state == p.AppState.TITLE, "Exit release returns to title")
	p.system_data.unlocked_bgm.clear()
	if live:
		_expect(p.system_data.save_to_sandbox(p.engine.codec, p.saves) == OK, "save valid zero-unlock profile in isolation")
		_expect(p.system_data.load_from_sandbox(p.engine.codec, p.saves) and p.system_data.unlocked_bgm.is_empty(), "explicit zero mask survives reload")
	_expect(not p.open_song_select() and p.app_state == p.AppState.TITLE and p.selected_song_code().is_empty(), "empty catalog cannot present a ghost card")
	p.system_data.unlock_bgm(11)
	_expect(not p.open_song_select(), "missing pack alone does not open Free Play")
	if live:
		for id in range(1, 21):
			p.system_data.unlock_bgm(id)
		_expect(p.open_song_select() and p.song_sel_codes.size() == 17, "all 17 shipped packs discovered")
		var titles := {}
		var title_rect := renderer.component_rect("TSongSelectMenu", "PanelSongTitle")
		for id in range(1, 19):
			if id == 11:
				continue
			_expect(p.selected_song_code() == "SR%02d" % id, "native order at SR%02d" % id)
			var pixels := p.framebuffer.surface.image.get_region(title_rect).get_data()
			_expect(not pixels.is_empty(), "non-empty song-title component crop")
			titles[hash(pixels)] = true
			_key(p, KEY_RIGHT)
		_expect(titles.size() == 17, "all 17 song-title crops differ, not just menu indices")
		_expect(p.selected_song_code() == "SR01", "full list wraps to first pack")
		print("Original TSongSelectMenu focus/down frames and click routing checked")
	p.free()


func _check_observation(p: Player, next: Vector2) -> void:
	var wanted := {"owner": "hy.song_select", "scope": "pointer_release",
		"candidates": PackedStringArray(["back", "exit", "next", "play"]), "catalog_complete": false}
	_expect(p.observe_pointer_actions() == wanted, "submitted selector exposes only bound release candidates")
	_mouse(p, next, true)
	_expect(p.observe_pointer_actions().is_empty() and p.extra_ui_renderer.captured_song_select() == "next",
		"held Next remains owned and no settled snapshot is invented")
	_mouse(p, next, false, true)
	_expect(p.observe_pointer_actions() == wanted and p.song_sel_index == 0,
		"canceled release redraws the same eligible selector without paging")
	p.framebuffer.present()
	_expect(p.observe_pointer_actions().is_empty(), "unowned CPU submission cannot reuse prior selector evidence")
	p._render_current_state()
	_expect(p.observe_pointer_actions() == wanted, "fresh owned paint restores selector observation")
	var tree := p.extra_ui_renderer._song
	tree.set_state("SongSelPanel", {"enabled": false})
	_expect(p.observe_pointer_actions().is_empty(), "changed inherited eligibility retires the painted layout")
	p._render_current_state()
	_expect(p.observe_pointer_actions().is_empty(), "disabled inherited controls yield no verified release witness")
	tree.set_state("SongSelPanel", {"enabled": true})
	_expect(p.observe_pointer_actions().is_empty(), "ABA enable without a paint does not requalify old controls")
	p._render_current_state()
	_expect(p.observe_pointer_actions() == wanted, "redrawn enabled tree is observable again")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_expect(p.observe_pointer_actions().is_empty(), "an unfocused input owner cannot offer actions")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p._render_current_state()
	p.app_state = p.AppState.AVG
	p._actions.open_menu_win()
	_expect(p._menu_owns_input() and p.observe_pointer_actions().is_empty(),
		"active MenuWin masks an underlying or stale selector")
	p.avg_menu_open = false
	p.app_state = p.AppState.SONG_SELECT
	_expect(p.observe_pointer_actions().is_empty(), "re-entry without a selector submission is not readiness")
	p._render_current_state()
	_expect(p.observe_pointer_actions() == wanted, "selector observes without navigating or playing a song")


func _check_dfm(form: Dictionary) -> void:
	var props := {}
	for node in form.get("children", []):
		props[node.name] = node.props
	for name in ["BtnBack", "BtnNext", "BtnPlay", "BtnExit"]:
		var row: Dictionary = props.get(name, {})
		var focus := 1 if name == "BtnExit" else 3
		_expect(row.get("Parent") == "SongSelPanel" and row.get("AnimeWait") == 4
			and row.get("PatFocus") == focus and row.get("PatDown") == 1
			and row.get("OnClick") == name + "Click", "named authored animation/click binding " + name)


func _frame(p: Player, frame: int, live: bool, label: String) -> void:
	if not live:
		_expect(p.framebuffer.surface.image.get_pixelv(NEXT_RECT.get_center()) == PHASE_COLORS[frame], label)


func _crop(p: Player) -> PackedByteArray:
	return p.framebuffer.surface.image.get_region(NEXT_RECT).get_data()


func _ticks(p: Player, n: int) -> void:
	for _i in range(n):
		p._process(1.0 / 30.0)


func _mouse(p: Player, pos: Vector2, down: bool, canceled: bool = false) -> void:
	var event := InputEventMouseButton.new()
	event.position = pos
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.canceled = canceled
	root.push_input(event, true)


func _move(p: Player, pos: Vector2, held: bool = false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(event, true)


func _key(p: Player, code: int) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event, true)
