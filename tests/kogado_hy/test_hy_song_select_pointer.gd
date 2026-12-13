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
		p.engine.profile = SrTitleProfile.new()
		p.vfs.mount_provider("SR", Pak.new())
	p.open_song_select()
	var renderer := p.extra_ui_renderer
	_expect(renderer.uses_authored_form("TSongSelectMenu") == live, "song input uses the intended form source")
	var next_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnNext").get_center())
	var back_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnBack").get_center())
	var play_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
	var exit_point := Vector2(renderer.component_rect("TSongSelectMenu", "BtnExit").get_center())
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
	_expect(p.song_sel_index == HyOriginalLayout.SONG_CODES.size() - 1, "keyboard wrap unchanged")
	_key(p, KEY_RIGHT)
	_expect(p.song_sel_index == 0, "keyboard returns to first song")
	_mouse(p, play_point, true)
	_expect(p.requested_play.is_empty(), "Play not routed on press")
	_mouse(p, play_point, false)
	_expect(p.requested_play == "SR01", "Play routes same selected song on release")
	_mouse(p, exit_point, true)
	_expect(p.app_state == p.AppState.SONG_SELECT, "Exit not routed on press")
	_mouse(p, exit_point, false)
	_expect(p.app_state == p.AppState.TITLE, "Exit release returns to title")
	if live:
		print("Original TSongSelectMenu focus/down frames and click routing checked")
	p.free()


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
	p._input(event)


func _move(p: Player, pos: Vector2, held: bool = false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	p._input(event)


func _key(p: Player, code: int) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	p._input(event)
