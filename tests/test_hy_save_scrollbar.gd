extends SceneTree

const Points := preload("res://tests/kogado_hy/form_points.gd")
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
		_clamped_scroll_paints(p)
		_title_backdrop_scope(p)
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
	_slot_safety(p)
	p.open_save_menu(p.AppState.TITLE)
	p.save_selected_slot = 2
	var layout := p.system_ui_renderer.save_layout
	check(layout.uses_authored_form and layout.rail.rect == Rect2i(456, 119, 16, 181),
		"original or explicitly generated authored rail geometry")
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
	check(p.save_scroll_top == 89, "Down arrow waits for release")
	_mouse(p, Vector2(463, 306), MOUSE_BUTTON_LEFT, false)
	check(p.save_scroll_top == 90, "Down arrow retains old max90")
	_mouse(p, Vector2(463, 109), MOUSE_BUTTON_LEFT)
	check(p.save_scroll_top == 90, "Up arrow waits for release")
	_mouse(p, Vector2(463, 306), MOUSE_BUTTON_LEFT, false)
	check(p.save_scroll_top == 90, "sibling arrow release does not scroll")
	_mouse(p, Vector2(463, 109), MOUSE_BUTTON_LEFT)
	_mouse(p, Vector2(463, 109), MOUSE_BUTTON_LEFT, false)
	check(p.save_scroll_top == 89, "Up arrow unchanged")
	_mouse(p, Vector2(463, 255), MOUSE_BUTTON_LEFT)
	check(p._save_scroll_dragging, "visible thumb accepts left press")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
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

	_discrete_actions(p)


func _discrete_actions(p: Player) -> void:
	var close := Vector2(410, 340)
	p.open_save_menu(p.AppState.TITLE)
	p.save_scroll_top = 0
	_mouse(p, Vector2(220, 156), MOUSE_BUTTON_LEFT)
	check(p.save_selected_slot == 2, "row selects immediately on mouse down")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_MIDDLE)
	check(p.writes == 0, "row release and middle mouse cannot write")
	_mouse(p, Vector2(220, 178), MOUSE_BUTTON_MIDDLE)
	check(p.save_selected_slot == 3 and p.writes == 0, "middle selects a raw row immediately, never writes")
	_mouse(p, Vector2(220, 178), MOUSE_BUTTON_MIDDLE, false)
	_mouse(p, Vector2(220, 156), MOUSE_BUTTON_LEFT)
	_move(p, SAVE_ACTION)
	var action_rect := Rect2i(318, 333, 60, 14)
	var focus := p.framebuffer.surface.image.get_region(action_rect).get_data()
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	if p.system_ui_renderer.save_layout.uses_authored_form:
		check(p.framebuffer.surface.image.get_region(action_rect).get_data() != focus, "original Save down differs from focus")
	_move(p, close, true)
	_mouse(p, close, MOUSE_BUTTON_LEFT, false)
	check(p.writes == 0 and p.app_state == p.AppState.SAVE_MENU, "drag from Save to Close does neither")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false, true)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_mouse(p, Vector2(-1, -1), MOUSE_BUTTON_LEFT, false)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	p.notification(Node.NOTIFICATION_WM_MOUSE_EXIT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_move(p, SAVE_ACTION)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.writes == 0, "cancellation, outside, focus, window and lost mask cannot write")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	p.save_selected_slot = 3
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.writes == 0, "capture cannot be redirected to another slot")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_mouse(p, TRACK, MOUSE_BUTTON_WHEEL_DOWN)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.writes == 0 and p.save_scroll_top == 1, "wheel still scrolls and cancels pending Save")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	p.open_load_menu()
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.loads == 0 and p.writes == 0, "switching dialogs drops a pending save")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.loads == 0, "disabled Load cannot dispatch")
	p.save_slots_meta[3] = {"exists": true, "loadable": true}
	_mouse(p, Points.slot(p, 3 - p.save_scroll_top), MOUSE_BUTTON_LEFT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_mouse(p, close, MOUSE_BUTTON_LEFT, false)
	check(p.loads == 0 and p.app_state == p.AppState.LOAD_MENU, "drag from Load does not dispatch")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	check(p.loads == 0, "Load pending")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.loads == 1, "one matched Load dispatch")
	_mouse(p, close, MOUSE_BUTTON_LEFT)
	check(p.app_state == p.AppState.LOAD_MENU, "Close waits for release")
	_mouse(p, close, MOUSE_BUTTON_LEFT, false)
	check(p.app_state == p.AppState.TITLE, "Close release goes back")
	p.open_save_menu(p.AppState.TITLE)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	check(p.writes == 0, "Save pending")
	_mouse(p, SAVE_ACTION + Vector2(1, 0), MOUSE_BUTTON_LEFT, false)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.writes == 1, "one matched Save dispatch")
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_RIGHT)
	_mouse(p, SAVE_ACTION, MOUSE_BUTTON_LEFT, false)
	check(p.writes == 1 and p.app_state == p.AppState.TITLE, "right-back cancels Save")


func _window_mouse(pos: Vector2, button: int, down: bool = true) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.button_index = button
	e.pressed = down
	root.push_input(e, true)


func _clamped_scroll_paints(p: Player) -> void:
	var fb := p.framebuffer
	var layout := p.system_ui_renderer.save_layout
	var tree := layout.tree
	fb.perf_sample = true
	for save_mode: bool in [true, false]:
		for at_top: bool in [true, false]:
			var limit := 0 if at_top else HyOriginalLayout.SAVE_TOTAL_SLOTS - HyOriginalLayout.SAVE_VISIBLE_ROWS
			var action := "scroll_up" if at_top else "scroll_down"
			var outward := MOUSE_BUTTON_WHEEL_UP if at_top else MOUSE_BUTTON_WHEEL_DOWN
			var inward := MOUSE_BUTTON_WHEEL_DOWN if at_top else MOUSE_BUTTON_WHEEL_UP
			var arrow := Vector2(tree.rect("UpButton" if at_top else "DownButton").get_center())
			var label := " (%s %s)" % ["Save" if save_mode else "Load", "top" if at_top else "bottom"]
			p.save_scroll_top = limit
			if save_mode:
				p.open_save_menu(p.AppState.TITLE)
			else:
				p.open_load_menu()
			var slot := limit + 1
			var fingerprint := "fixture-%d" % slot
			p.save_slots_meta[slot] = {"exists": true, "loadable": true, "fingerprint": fingerprint}
			var calls := Vector2i(p.writes, p.loads)
			_window_mouse(Points.slot(p, 1), MOUSE_BUTTON_LEFT)
			_window_mouse(Points.slot(p, 1), MOUSE_BUTTON_LEFT, false)
			var target := p._actions.slot_target({"type": "action"})
			check(p.save_selected_slot == slot and target.get("fingerprint") == fingerprint,
				"real row press arms the expected slot identity" + label)

			_move(p, arrow)
			var before := fb.perf_submit_sequence
			var pixels := fb.surface.image.get_data()
			for _pulse in 8:
				_window_mouse(arrow, outward)
			check(p.handle_logical_click(Vector2i(arrow), outward) == action
				and p._actions.slot_picker({"type": action}) == action, "clamp retains both semantic routes" + label)
			check(fb.perf_submit_sequence == before,
				"clamped wheel and semantic actions submit 0, got %d" % (fb.perf_submit_sequence - before) + label)
			check(p.save_scroll_top == limit and p.save_hovered_id == action and fb.surface.image.get_data() == pixels,
				"clamped scrolling leaves hover and the full CPU frame identical" + label)

			before = fb.perf_submit_sequence
			_window_mouse(arrow, MOUSE_BUTTON_LEFT)
			check(fb.perf_submit_sequence == before + 1 and fb.surface.image.get_pixelv(Vector2i(arrow)) == Color.LIME,
				"arrow down submits actual pressed artwork" + label)
			before = fb.perf_submit_sequence
			_window_mouse(arrow, MOUSE_BUTTON_LEFT, false)
			check(fb.perf_submit_sequence == before + 1 and p.save_scroll_top == limit
				and fb.surface.image.get_pixelv(Vector2i(arrow)) == Color.WHITE and not layout.has_capture(),
				"clamped matching release submits the unpressed focus tile exactly once" + label)

			var commit := Points.save_button(p)
			_window_mouse(commit, MOUSE_BUTTON_LEFT)
			check(fb.surface.image.get_pixelv(Vector2i(commit)) == Color.LIME and layout.has_capture(),
				"Save or Load action really owns a pressed tile" + label)
			before = fb.perf_submit_sequence
			check(p.handle_logical_click(Vector2i(arrow), outward) == action and layout.has_capture()
				and fb.perf_submit_sequence == before, "synthetic scroll does not cancel a physical button" + label)
			before = fb.perf_submit_sequence
			_window_mouse(arrow, outward)
			check(fb.perf_submit_sequence == before + 1 and not layout.has_capture()
				and fb.surface.image.get_pixelv(Vector2i(commit)) == Color.BLUE,
				"clamped physical wheel cancels capture and submits its neutral tile" + label)
			before = fb.perf_submit_sequence
			_window_mouse(commit, MOUSE_BUTTON_LEFT, false)
			check(fb.perf_submit_sequence == before, "stale release cannot dispatch or submit" + label)

			pixels = fb.surface.image.get_data()
			_window_mouse(arrow, inward)
			check(fb.perf_submit_sequence == before + 1 and p.save_scroll_top == limit + (1 if at_top else -1)
				and fb.surface.image.get_data() != pixels, "real scroll into range paints a different frame" + label)
			_window_mouse(arrow, outward)
			check(fb.perf_submit_sequence == before + 2 and p.save_scroll_top == limit
				and fb.surface.image.get_data() == pixels, "scrolling back paints the previous frame" + label)
			if not save_mode:
				var empty := Points.slot(p, 2)
				before = fb.perf_submit_sequence
				_window_mouse(empty, MOUSE_BUTTON_LEFT)
				_window_mouse(empty, MOUSE_BUTTON_LEFT, false)
				check(p.handle_logical_click(Vector2i(empty)) == "action_noop" and fb.perf_submit_sequence == before,
					"empty Load row remains unselectable" + label)
			check(p._actions.slot_target({"type": "action"}) == target and Vector2i(p.writes, p.loads) == calls
				and p.saves.list_files().is_empty(), "scroll and canceled input preserve slot fingerprint without I/O" + label)

			if save_mode and at_top:
				var thumb := Vector2(layout.thumb_rect(limit).get_center())
				_window_mouse(thumb, MOUSE_BUTTON_LEFT)
				before = fb.perf_submit_sequence
				_window_mouse(thumb, outward)
				check(p._save_scroll_dragging and p.save_scroll_top == limit and fb.perf_submit_sequence == before,
					"clamped wheel neither redraws nor disarms the held scrollbar")
				_window_mouse(thumb, MOUSE_BUTTON_LEFT, false)
	fb.perf_sample = false


# The shared picker must not confuse a Title Load capture with Save or
# AVG-origin Load. Use ordinary rendering on generated translucent art.
func _title_backdrop_scope(p: Player) -> void:
	var renderer := p.surface_renderer
	var title := Color8(14, 38, 76)
	var overlay := Color8(200, 130, 90, 128)
	renderer._surface_cache["SR/TitleBack"] = UrgalSurface.new(640, 480, title)
	renderer._surface_cache["SR/SaveLoadScreen"] = UrgalSurface.new(640, 480, overlay)
	renderer.set_title_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title())
	p.app_state = p.AppState.TITLE
	p.open_load_menu()
	check(p._load_backdrop != null, "Title Load owns a captured released backdrop")
	if p._load_backdrop != null:
		var blended := p._load_backdrop.image.get_pixel(0, 0)
		check(blended != title and blended != overlay and p.framebuffer.surface.image.get_pixel(0, 0) == blended,
			"Title Load really paints its composited underlay")
	p.close_system_screen()
	check(p._load_backdrop == null, "closing Title Load retires its backdrop")
	p.open_save_menu(p.AppState.TITLE)
	check(p._load_backdrop == null, "Save never inherits a Title Load backdrop")
	p.close_system_screen()
	p.app_state = p.AppState.AVG
	p.engine.vm = SR01ScriptVM.new()
	p.engine.vm.waiting_click = true
	p.open_load_menu(p.AppState.AVG)
	check(p._load_backdrop == null and p.framebuffer.surface.image.get_pixel(0, 0) == overlay,
		"AVG Load paints its own ordinary overlay, never the prior Title composition")
	p.close_system_screen()


func _slot_safety(p: Player) -> void:
	var tree := p.system_ui_renderer.save_layout.tree
	for origin in [p.AppState.TITLE, p.AppState.AVG]:
		p.save_selected_slot = 0 # Initial default / inherited Save target.
		p.open_load_menu(origin)
		var empty := Points.slot(p, 6)
		check(p.save_selected_slot == -1 and not tree.visible("MenuLight"), "Load opens without highlighting an empty slot")
		_window_mouse(empty, MOUSE_BUTTON_LEFT)
		_window_mouse(empty, MOUSE_BUTTON_LEFT, false)
		_window_mouse(empty, MOUSE_BUTTON_MIDDLE)
		check(p.save_selected_slot == -1 and not tree.visible("MenuLight"), "empty Load rows ignore pointer selection")
		check(p.handle_logical_click(Vector2i(empty)) == "action_noop" and not tree.visible("MenuLight"),
			"logical click cannot select empty Load row")
		check(p.handle_logical_click(Vector2i(Points.save_button(p))) == "action_noop" and p.loads == 0,
			"blank Load action does not try reading anything")
		p.save_slots_meta[6] = {"exists": true, "loadable": false, "reason": "Bad state"}
		p._render_current_state()
		_window_mouse(empty, MOUSE_BUTTON_LEFT)
		_window_mouse(empty, MOUSE_BUTTON_LEFT, false)
		check(p.save_selected_slot == -1 and not tree.visible("MenuLight") and tree.visible("FileInfo7")
			and tree.node("FileInfo7").state.text == "Bad state" and tree.node("LoadButton").state.draw_disabled,
			"inspectable but invalid row explains the rejection without enabling Load")
		p.save_slots_meta[0] = {"exists": true, "loadable": true}
		_window_mouse(Points.slot(p, 0), MOUSE_BUTTON_LEFT)
		check(p.save_selected_slot == 0 and tree.visible("MenuLight"), "listed Load row may be selected")
		_window_mouse(empty, MOUSE_BUTTON_LEFT)
		check(p.save_selected_slot == 0 and tree.visible("MenuLight"), "empty click never retargets a valid selection")
		_window_mouse(Points.slot(p, 0), MOUSE_BUTTON_LEFT)
		_check_hidden_target(p, "LoadButton")
		p.save_scroll_top = 0
		p.open_save_menu(origin)
		_window_mouse(Points.slot(p, 0), MOUSE_BUTTON_LEFT)
		check(p.save_selected_slot == 0 and tree.visible("MenuLight"), "blank Save row is still selectable")
		_check_hidden_target(p, "SaveButton")
		p.save_scroll_top = 0
	p.loads = 0
	p.writes = 0


func _check_hidden_target(p: Player, id: String) -> void:
	var action := Points.save_button(p)
	var tree := p.system_ui_renderer.save_layout.tree
	var calls := p.loads + p.writes
	_window_mouse(action, MOUSE_BUTTON_LEFT)
	check(tree.capture == id, "visible row arms action")
	_window_mouse(Points.slot(p, 0), MOUSE_BUTTON_WHEEL_DOWN)
	_window_mouse(action, MOUSE_BUTTON_LEFT, false)
	check(p.save_scroll_top == 1 and not tree.visible("MenuLight") and tree.node(id).state.get("draw_disabled", false),
		"scrolling selected row out disables " + id)
	_window_mouse(action, MOUSE_BUTTON_LEFT)
	check(tree.capture.is_empty(), "hidden row cannot arm " + id)
	_window_mouse(action, MOUSE_BUTTON_LEFT, false)
	check(p.handle_logical_click(Vector2i(action)) == "action_noop", "hidden row rejects logical action")
	check(p.loads + p.writes == calls, "no offscreen read or write: " + id)
