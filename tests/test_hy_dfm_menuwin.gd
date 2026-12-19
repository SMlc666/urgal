extends SceneTree

const MenuWin := preload("res://engines/kogado_hy/hy_menu_win.gd")
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Main := preload("res://scenes/main.tscn")
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if not ok:
		push_error(what)
		_failures += 1


func _fixture_form() -> Dictionary:
	var children: Array[Dictionary] = [{
		"class": "THyRGBPanel", "name": "MenuWin",
		"props": {"Left": 111, "Top": 222, "OffsetX": 3, "OffsetY": 5, "Visible": false},
	}]
	# Shuffled emitted objects cannot change the native slot/Tag order.
	for tag in [6, 0, 7, 2, 4, 8, 1, 5, 3]:
		children.append({"class": "THyRGBBtn", "name": "Button%d" % tag, "props": {
			"Parent": "MenuWin", "Tag": tag, "OnClick": "MenuBtnClick", "Text": "Fixture.png",
			"Left": 555, "Top": 123, "OffsetX": 230, "SizeX": 174 if tag == 0 else 180, "SizeY": 24,
			"NumBlock": 5, "PatFocus": 3, "PatDisable": 1, "AnimeWait": 4,
			"Enabled": tag != 1, "Visible": tag != 2,
		}})
	return {"class": "TSubWinUnit", "children": children}


func _row(menu, id: String) -> Dictionary:
	for row in menu.get_paint_rows():
		if row["id"] == id:
			return row
	return {}


func _tick(menu, count: int) -> void:
	for _i in range(count):
		menu.advance_tick()


func _left(p: KogadoHyMainPlayer, pos: Vector2, down: bool, canceled := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = pos
	event.pressed = down
	event.canceled = canceled
	p._input(event)


func _avg_pointer(p: KogadoHyMainPlayer) -> void:
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	var menu := p.system_ui_renderer.menu_win
	p.app_state = p.AppState.AVG
	p.avg_menu_open = true
	var save := Vector2(300, 240)
	for reason in ["blank", "focus", "missing", "canceled", "exit", "hidden"]:
		menu.open(true)
		_left(p, save, true)
		match reason:
			"blank":
				_left(p, Vector2(20, 20), false)
			"focus":
				p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
				p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			"missing":
				p._input(InputEventMouseMotion.new())
			"canceled":
				_left(p, save, false, true)
			"exit":
				p.notification(Node.NOTIFICATION_WM_MOUSE_EXIT)
			"hidden":
				p.hide()
				p.show()
		_left(p, save, false)
		_check(menu.is_ready(), "No late AVG menu release after " + reason)
	menu.open(true)
	_left(p, save, true)
	_left(p, save, false)
	_left(p, save, false)
	_tick(menu, 13)
	_check(menu.take_completed_action() == "save" and menu.take_completed_action().is_empty(),
		"AVG matching release queues one action")


class FrameProbe extends HySurfaceRenderer:
	var composites := 0
	var menu_requests := 0

	func render_avg_frame(state: Dictionary, publish: bool = true) -> bool:
		composites += 1
		return super.render_avg_frame(state, publish)

	func load_surface(path: String) -> UrgalSurface:
		if path.begins_with("SR/Menu0"):
			menu_requests += 1
		return super.load_surface(path)


func _modal_frames(game: String) -> void:
	var p := Main.instantiate() as KogadoHyMainPlayer
	var probe := FrameProbe.new()
	p.surface_renderer = probe
	if not Isolation.attach(root, p) or (not game.is_empty() and p.boot_game(game) != OK):
		_check(false, "attach modal frame fixture")
		p.free()
		return
	p.engine.vm = SR01ScriptVM.new()
	var vm := p.engine.vm
	vm.waiting_click = true
	vm.novel_mode = true
	vm.message_visible = true
	vm.active_bg = -3 if game.is_empty() else 1585 # white control / original letter
	vm.message_buffer = "A"
	vm.dialogue_log.assign([{"text": "Backlog"}])
	p.avg_visible_chars = 1
	p.app_state = p.AppState.AVG
	p._render_current_state()
	var image := p.framebuffer.surface.image
	var before := image.get_pixel(8, 8)
	var edge := Rect2i(570, 80, 60, 310)
	var background := image.get_region(edge).get_data()
	var first_row := Rect2i(0, 100, 70, 24)
	var empty := image.get_region(first_row).get_data()
	_check(image.get_pixel(600, 120).r > 0, "nonblack backdrop makes unintended shading observable")
	var updates := [0]
	p.framebuffer.texture.changed.connect(func(): updates[0] += 1)
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = true
	var initial := image.get_data()
	probe.composites = 0
	probe.menu_requests = 0
	var start := Time.get_ticks_usec()
	root.push_input(key, true)
	var opened := Time.get_ticks_usec()
	_check(updates[0] == 1 and p.avg_menu_open, "Esc submits one composite, never a bare stage")
	_check(probe.composites == 0 and image.get_data() == initial, "clean Esc reuses the exact presented AVG frame")
	_check(probe.menu_requests == 0, "fully offscreen rows request no art")
	_check(image.get_region(edge).get_data() == background, "Esc leaves the paused AVG background unchanged")
	updates[0] = 0
	var elapsed := 0
	for i in range(13):
		var step := Time.get_ticks_usec()
		p._process(1.0 / 30.0)
		elapsed += Time.get_ticks_usec() - step
		_check(updates[0] == i + 1, "expected one composite on step %d" % (i + 1))
		_check(image.get_region(edge).get_data() == background, "uncovered AVG edge changed on step %d" % (i + 1))
		if i == 0:
			_check(probe.menu_requests == 1, "only the first visible row requests art on step one")
		if i == 0 and not game.is_empty():
			_check(p.system_ui_renderer.menu_win.uses_authored_form and image.get_region(first_row).get_data() != empty,
				"real first menu row appears over the original letter on step one")
	print("[MEASURE] novel Esc usec=", opened - start, " slide13 usec=", elapsed, " writes=", updates[0], " private=", not game.is_empty())
	_check(updates[0] == 13 and p.system_ui_renderer.menu_win.is_ready(), "each menu slide step submits only once")
	_check(image.get_pixel(8, 8) == before, "menu preserves uncovered upper corner")
	root.push_input(key, true)
	Isolation.deliver_menu_phases(p)
	_check(not p.avg_menu_open and p.framebuffer.surface.image.get_pixel(8, 8) == before, "closing restores undimmed stage")
	updates[0] = 0
	p.open_backlog()
	_check(updates[0] == 1, "Backlog submits one composite")
	var history := p.framebuffer.surface.image.get_pixel(8, 8)
	_check(history.r < before.r, "Backlog retains its independent shade")
	p._render_current_state()
	_check(updates[0] == 2 and p.framebuffer.surface.image.get_pixel(8, 8) == history, "redrawing backlog does not submit twice or redim")
	p.close_system_screen()
	# A dirty surface is not reusable even if every VM field still matches.
	p._render_current_state()
	image.set_pixel(8, 8, Color.MAGENTA)
	p.avg_dirty = true
	probe.composites = 0
	root.push_input(key, true)
	_check(probe.composites == 1 and image.get_pixel(8, 8) == before, "dirty Esc rebuilds the backdrop")
	Isolation.deliver_menu_phases(p)
	root.push_input(key, true)
	Isolation.deliver_menu_phases(p)
	# Conversely, changed VM state must invalidate an otherwise clean frame.
	vm.active_bg = -2
	root.push_input(key, true)
	_check(p.avg_menu_open and p.framebuffer.surface.image.get_pixel(8, 8) != before, "reopening cannot reuse the previous scene")
	p.free()


func _paused_transition() -> void:
	var p := Main.instantiate() as KogadoHyMainPlayer
	if not Isolation.attach(root, p):
		_check(false, "attach transition fixture")
		p.free()
		return
	p.engine.vm = SR01ScriptVM.new()
	p.app_state = p.AppState.AVG
	p.engine.vm.active_bg = -2
	p.engine.vm.wait_timer_ms = 3000
	p.surface_renderer.snapshot_stage_for_transition({"bg_id": -3}, -1)
	p.avg_transition_elapsed = 0.0
	p._process(0.1)
	var edge := Rect2i(570, 80, 60, 310)
	var snapshot := p.framebuffer.surface.image.get_region(edge).get_data()
	_check(p.surface_renderer.is_transition_active() and p.engine.vm.wait_timer_ms == 2900, "mid-transition timer")
	p.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT)
	Isolation.deliver_menu_phases(p)
	_check(p.avg_menu_open and p.engine.vm.wait_timer_ms == 2900 and is_equal_approx(p.avg_transition_elapsed, 0.1)
		and p.framebuffer.surface.image.get_region(edge).get_data() == snapshot, "menu pauses timer and transition in place")
	p.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT)
	Isolation.deliver_menu_phases(p)
	p._process(0.1)
	_check(not p.avg_menu_open and p.engine.vm.wait_timer_ms == 2800 and p.framebuffer.surface.image.get_region(edge).get_data() != snapshot,
		"transition and timer resume after closing")
	p.free()


func _run() -> void:
	var p := Main.instantiate() as KogadoHyMainPlayer
	if not Isolation.attach(root, p):
		quit(1)
		return
	var menu := p.system_ui_renderer.menu_win
	menu.set_form(_fixture_form())
	_check(menu.uses_authored_form, "Synthetic descriptor roster is valid")
	var dir := p.saves.get_game_dir().path_join("dfm_menuwin")
	_check(DirAccess.make_dir_recursive_absolute(dir) == OK, "Create isolated atlas folder")
	var atlas := Image.create(180, 120, false, Image.FORMAT_RGBA8)
	var colors := [Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW, Color.WHITE]
	for index in range(colors.size()):
		atlas.fill_rect(Rect2i(0, index * 24, 180, 24), colors[index])
	_check(atlas.save_png(dir.path_join("Fixture")) == OK, "Write synthetic menu atlas")
	p.vfs.mount_directory("SR", dir)

	menu.open()
	_check(_row(menu, "hide")["rect"] == Rect2i(-177, 105, 174, 24), "Opening starts entirely offscreen")
	_check(menu.hit_test(Vector2i(200, 110)).is_empty() and not menu.begin_close("hide"), "Opening rejects input")
	_tick(menu, 1)
	_check(_row(menu, "hide")["rect"] == Rect2i(-107, 105, 174, 24), "Open tick 1 moves first row by native equation")
	_tick(menu, 3)
	_check(_row(menu, "hide")["rect"] == Rect2i(193, 105, 174, 24), "First row settles at tick 4")
	_tick(menu, 4)
	_check(_row(menu, "save")["rect"].position == Vector2i(233, 233), "Fifth row settles at tick 8")
	_check(_row(menu, "exit")["rect"].position == Vector2i(-127, 361), "Last row is still sliding at tick 8")
	_tick(menu, 4)
	_check(not menu.is_ready() and _row(menu, "exit")["rect"].position == Vector2i(273, 361),
		"Tick 12 settles last row; next tick enables input")
	_tick(menu, 1)
	_check(menu.is_ready(), "First ready tick")
	_check(menu.get_focus_ids() == PackedStringArray(["hide", "backlog", "save", "load", "config", "title", "exit"]),
		"Tags determine order; hidden and disabled are not actionable")
	_check(menu.hit_test(Vector2i(200, 110)) == "hide" and menu.hit_test(Vector2i(400, 118)).is_empty(),
		"Native-only point and old-layout-only point must differ")
	_check(menu.hit_test(Vector2i(366, 128)) == "hide" and menu.hit_test(Vector2i(367, 128)).is_empty(),
		"Hit bounds use authored size and parent offsets")
	_check(menu.hit_test(Vector2i(210, 145)).is_empty() and _row(menu, "skip")["frame"] == 4,
		"Authored disabled button draws frame 4 but cannot hit")
	_check(_row(menu, "auto").is_empty(), "Authored-hidden row not drawn")
	_check(menu.set_hovered("hide") and _row(menu, "hide")["frame"] == 1, "Focus starts at the first focus frame")
	_tick(menu, 4)
	_check(_row(menu, "hide")["frame"] == 2, "Focus advances only after four ticks")
	_tick(menu, 4)
	_check(_row(menu, "hide")["frame"] == 3, "Third focus frame")
	_tick(menu, 4)
	_check(_row(menu, "hide")["frame"] == 1, "Focus wraps across three authored frames")
	p.surface_renderer.clear(Color.BLACK)
	p.system_ui_renderer.render_menu_win()
	_check(p.framebuffer.surface.image.get_pixel(193, 105) == Color.GREEN, "Rendering shares projected focus frame and position")
	_check(p.framebuffer.surface.image.get_pixel(367, 128) == Color.BLACK, "Rendering clips at the same authored edge as hits")
	_check(p.framebuffer.surface.image.get_pixel(203, 137) == Color.WHITE, "Rendering chooses actual disabled frame")
	p.surface_renderer.clear(Color.WHITE)
	p.system_ui_renderer.render_menu_win(true)
	_check(absf(p.framebuffer.surface.image.get_pixel(8, 8).r - 0.65) < 0.01, "map menu keeps its existing shade")
	_check(menu.begin_close("hide"), "Ready action begins close")
	_check(menu.take_completed_action().is_empty() and menu.hit_test(Vector2i(200, 110)).is_empty(), "Closing holds action and gates all hits")
	_tick(menu, 1)
	_check(_row(menu, "exit")["rect"].position == Vector2i(173, 361), "Close tick 1 moves the last row first")
	_tick(menu, 11)
	_check(menu.take_completed_action().is_empty() and _row(menu, "hide")["rect"].position.x == -177,
		"Close tick 12 clears geometry but action still waits for next tick")
	_tick(menu, 1)
	_check(menu.phase == MenuWin.Phase.CLOSED and menu.take_completed_action() == "hide" and menu.take_completed_action().is_empty(),
		"Close dispatches the action exactly once")
	_avg_pointer(p)
	menu.set_form({})
	menu.open(true)
	_check(not menu.uses_authored_form and menu.get_paint_rows().is_empty() and not menu.is_ready()
		and menu.hit_test(Vector2i(190, 100)).is_empty(),
		"Missing DFM produces neither substitute geometry nor interactive ghost controls")
	p.free()
	_modal_frames("")
	_paused_transition()
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_modal_frames(game)
	if _failures == 0:
		print("[PASS] Hy MenuWin authored atlas, native coordinates, and ready/close gates")
	quit(1 if _failures > 0 else 0)
