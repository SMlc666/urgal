extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const SaveFixture := preload("res://tests/test_hy_dfm_save_menu.gd")
const TRACK := Vector2(463, 210)
const SAVE_ACTION := Vector2(346, 340)

class Player extends KogadoHyMainPlayer:
	var writes := 0
	var loads := 0
	func save_slot(_slot: int) -> Error:
		writes += 1
		return ERR_UNAVAILABLE
	func load_slot(_slot: int) -> bool:
		loads += 1
		return false


class Pak extends SaveFixture.Pak:
	func has_entry(path: String) -> bool:
		return path in ["SaveScrollBar", "FixtureRail"] or super.has_entry(path)
	func read_entry(path: String) -> PackedByteArray:
		if path in ["SaveScrollBar", "FixtureRail"]:
			var image := UrgalSurface.new(16, 180, Color.RED)
			image.image.fill_rect(Rect2i(0, 90, 16, 90), Color.GREEN)
			return image.image.save_png_to_buffer()
		return super.read_entry(path)


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	var p := _make()
	if p != null:
		p.vfs.mount_provider("SR", Pak.new())
		_exercise(p, false)
		p.free()
	var real := OS.get_environment("URGAL_SR_DIR")
	if not real.is_empty():
		p = _make()
		if p != null:
			if p.boot_game(real) == OK:
				_exercise(p, true)
				print("Original TSaveMenu track and gestures verified")
			else:
				check(false, "boot original assets")
			p.free()
	print("SaveWin scroll failures=", failures)
	quit(1 if failures else 0)


func _make() -> Player:
	var p := Player.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	var had_old := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, p)
	if had_old:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		p.free()
		check(false, "create isolated player")
		return null
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	return p


func _mouse(p: Player, pos: Vector2, button: int, down: bool = true, canceled: bool = false) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.button_index = button
	e.pressed = down
	e.canceled = canceled
	p._input(e)


func _move(p: Player, pos: Vector2, held: bool = false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	p._input(e)


func _exercise(p: Player, live: bool) -> void:
	p.open_save_menu(p.AppState.TITLE)
	p.save_selected_slot = 2
	var layout := p.system_ui_renderer.save_layout
	check(layout.uses_authored_form == live and layout.rail.rect == Rect2i(456, 119, 16, 181),
		"native or explicit fallback rail geometry")
	check(p.system_ui_renderer.hit_test_save_load(Vector2i(463, 160), 0).type == "scroll_thumb"
		and p.system_ui_renderer.hit_test_save_load(Vector2i(TRACK), 0).type == "scroll_track", "shared thumb and track hit")
	_move(p, TRACK)
	_mouse(p, TRACK, MOUSE_BUTTON_MIDDLE)
	_move(p, Vector2(463, 255), true) # No left press on the rail.
	check(p.save_scroll_top == 0 and not p._save_scroll_dragging, "hover or a non-left press cannot scroll")
	_mouse(p, TRACK, MOUSE_BUTTON_LEFT)
	check(p._save_scroll_dragging and p.save_scroll_top == 45 and p.save_selected_slot == 2, "native centered track press")
	if not live:
		var thumb := layout.thumb_rect(p.save_scroll_top)
		check(p.framebuffer.surface.image.get_pixelv(thumb.position) == Color.GREEN, "drag draws authored focus frame at projected position")
	_move(p, Vector2(-1, -1), true)
	check(p.save_scroll_top == 45, "invalid viewport coordinate never jumps the list")
	_move(p, SAVE_ACTION, true)
	check(p.save_scroll_top == 90 and layout.thumb_rect(90).end.y == 300, "held movement reaches port endpoint")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(not p._save_scroll_dragging and p.writes == 0 and p.loads == 0, "release over action cannot save or load")
	_mouse(p, Vector2(220, 307), MOUSE_BUTTON_LEFT)
	check(p.save_selected_slot == 99 and p.writes == 0, "100th slot remains reachable without writing")
	_mouse(p, TRACK, MOUSE_BUTTON_WHEEL_UP)
	check(p.save_scroll_top == 89, "wheel behavior unchanged")
	_mouse(p, Vector2(463, 306), MOUSE_BUTTON_LEFT)
	check(p.save_scroll_top == 90, "Down arrow retains old max90")
	_mouse(p, Vector2(463, 109), MOUSE_BUTTON_LEFT)
	check(p.save_scroll_top == 89, "Up arrow unchanged")
	_mouse(p, Vector2(463, 255), MOUSE_BUTTON_LEFT)
	check(p._save_scroll_dragging, "visible thumb accepts left press")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_move(p, Vector2(463, 119), true)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(not p._save_scroll_dragging and p.save_scroll_top == 90 and p.writes == 0, "focus loss drops capture")
	_mouse(p, TRACK, MOUSE_BUTTON_LEFT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false, true)
	check(not p._save_scroll_dragging and p.save_scroll_top == 45 and p.writes == 0, "canceled release never acts")
	_mouse(p, TRACK, MOUSE_BUTTON_LEFT)
	p.close_system_screen()
	p.open_load_menu()
	_move(p, Vector2(463, 255), true)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(not p._save_scroll_dragging and p.save_scroll_top == 45 and p.loads == 0, "dialog changes drop capture")
	_mouse(p, TRACK, MOUSE_BUTTON_LEFT)
	_move(p, SAVE_ACTION, false)
	check(not p._save_scroll_dragging and p.save_scroll_top == 45, "lost button mask cannot scroll or dispatch")
	_mouse(p, TRACK, MOUSE_BUTTON_LEFT)
	_move(p, SAVE_ACTION, true)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.loads == 0 and p.save_scroll_top == 90 and p.saves.list_files().is_empty(),
		"Load rail gesture can't load or create a save")
