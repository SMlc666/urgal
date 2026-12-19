extends SceneTree

const PlayerScene := preload("res://scenes/main.tscn")
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, label: String) -> void:
	if not condition:
		push_error(label)
		_failures += 1


func _fixture_form(complete: bool = true) -> Dictionary:
	return HyDfmLoader.parse_tpf0_bytes(TitleFixture.form_bytes(complete, {}, {"Enabled": true}))


func _write_art(path: String, frame_size: Vector2i, colors: Array) -> void:
	var image := Image.create(frame_size.x, frame_size.y * colors.size(), false, Image.FORMAT_RGBA8)
	for i in range(colors.size()):
		image.fill_rect(Rect2i(0, i * frame_size.y, frame_size.x, frame_size.y), colors[i])
	_check(image.save_png(path) == OK, "Cannot write synthetic art " + path)


func _mouse(p: KogadoHyMainPlayer, pos: Vector2, down: bool, canceled: bool = false,
		button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	var rect := p.framebuffer.get_global_rect()
	var scale := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	e.position = rect.get_center() + (pos + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale
	e.button_index = button
	e.pressed = down
	e.canceled = canceled
	p._input(e)


func _gestures(p: KogadoHyMainPlayer) -> void:
	p.system_data.set_global_flag(0x3D)
	var start := Vector2(60, 33)
	_mouse(p, start, false)
	_mouse(p, start, true, false, MOUSE_BUTTON_RIGHT)
	_check(p.title_pressed.is_empty() and p.title_modal.is_empty(), "Unpaired up and non-left down do not activate")
	_mouse(p, start, true)
	_check(p.title_pressed == "start" and p.title_modal.is_empty()
		and p.framebuffer.surface.image.get_pixel(59, 32) == Color.GREEN, "Down paints frame 2 without activation")
	p.handle_logical_move(Vector2i(89, 32))
	_check(p.title_pressed == "start" and p.title_hovered == "start", "Drag cannot transfer capture")
	_mouse(p, Vector2(89, 32), false)
	_check(p.app_state == p.AppState.TITLE and p.title_pressed.is_empty() and p.title_modal.is_empty(),
		"Release over Config activates neither target")
	_mouse(p, start, true)
	_mouse(p, start, false, true)
	_mouse(p, start, false)
	_check(p.title_pressed.is_empty() and p.title_modal.is_empty(), "Canceled press cannot be replayed")
	_mouse(p, start, true)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_mouse(p, start, false)
	_check(p.title_pressed.is_empty() and p.title_modal.is_empty(), "Stale release after focus loss is ignored")
	_mouse(p, start, true)
	_mouse(p, Vector2(77, 43), false)
	_check(p.title_modal.is_empty() and p.title_pressed.is_empty(), "Right edge is exclusive")
	_mouse(p, start, true)
	p._handle_key(KEY_DOWN)
	_mouse(p, start, false)
	_check(p.title_modal.is_empty() and p.title_pressed.is_empty() and p.title_hovered == "config",
		"Keyboard focus supersedes a pending mouse gesture")
	_mouse(p, start, true)
	_mouse(p, Vector2(76, 43), false)
	_mouse(p, start, false)
	_check(p.title_pressed.is_empty() and p.title_modal == "side", "Release inside original button opens prepared SideWin once")
	p.enter_title()


func _run() -> void:
	var p := PlayerScene.instantiate() as KogadoHyMainPlayer
	if not Isolation.attach(root, p):
		quit(1)
		return
	var dir := p.saves.get_game_dir().path_join("dfm_title_root")
	_check(DirAccess.make_dir_recursive_absolute(dir) == OK, "Cannot create synthetic art folder")
	_write_art(dir.path_join("FixtureBackground"), Vector2i(200, 100), [Color.CORNFLOWER_BLUE])
	_write_art(dir.path_join("FixtureButton"), Vector2i(18, 12), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir.path_join("TitleBack"), Vector2i(640, 480), [Color.BLACK])
	_write_art(dir.path_join("TitleStart"), Vector2i(147, 24), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir.path_join("RoutePanel"), Vector2i(188, 108), [Color8(15, 20, 64)])
	_write_art(dir.path_join("First"), Vector2i(18, 10), [Color.RED, Color.BLUE, Color.GREEN])
	_write_art(dir.path_join("Second"), Vector2i(18, 10), [Color.RED, Color.BLUE, Color.GREEN])
	p.vfs.mount_directory("SR", dir)
	p.engine.profile = SrTitleProfile.new()
	var renderer := p.surface_renderer
	renderer.set_title_form(_fixture_form())
	p.enter_title()

	var visible := PackedStringArray(["load", "start", "config", "ranking", "net_rank", "exit"])
	_check(renderer.get_title_action_ids() == visible, "Focus must follow authored order and skip hidden/disabled buttons")
	_check(p.framebuffer.surface.image.get_pixel(17, 22) == Color.CORNFLOWER_BLUE, "Authored background uses both parent offsets")
	_check(p.framebuffer.surface.image.get_pixel(16, 22) == Color.BLACK, "Moved background must not leave stale pixels")
	_check(renderer.hit_test_title(Vector2i(41, 43)) == "load", "Load uses 18x12 sprite size, not 8x8 placeholder")
	_check(renderer.hit_test_title(Vector2i(42, 43)).is_empty(), "Auto-size hit ends at sprite boundary")
	_check(renderer.hit_test_title(Vector2i(162, 76)) == "exit", "Fixed-size authored Exit is hittable in bounds")
	_check(renderer.hit_test_title(Vector2i(163, 76)).is_empty(), "Fixed-size Exit hit stops at the authored edge")
	_check(renderer.hit_test_title(Vector2i(97, 72)).is_empty(), "Hidden Album cannot hit")
	_check(renderer.hit_test_title(Vector2i(129, 72)).is_empty(), "Disabled Free Play cannot hit")
	_check(p.framebuffer.surface.image.get_pixel(97, 72) == Color.CORNFLOWER_BLUE, "Hidden Album leaves the background visible")
	_check(p.framebuffer.surface.image.get_pixel(129, 72) == Color.RED, "Disabled button can remain visible")
	_check(p.framebuffer.surface.image.get_pixel(177, 102) == Color.CORNFLOWER_BLUE, "Hidden debug timestamp does not render")
	_check(renderer.render_title_screen("load", "config"), "Render authored hover and press")
	_check(p.framebuffer.surface.image.get_pixel(24, 32) == Color.BLUE, "Two focus frames start at frame 1")
	_check(p.framebuffer.surface.image.get_pixel(89, 32) == Color.GREEN, "Down follows normal and focus frames")
	_check(p.framebuffer.surface.image.get_pixel(163, 76) == Color.CORNFLOWER_BLUE, "Fixed-size art clips at the same edge as hit")
	_gestures(p)
	_check(p.handle_logical_click(Vector2i(65, 72)) == "net_rank" and p.app_state == KogadoHyMainPlayer.AppState.TITLE,
		"Internet Ranking is preserved as an inactive action")
	_check(p.handle_logical_click(Vector2i(89, 32)) == "open_config" and p.app_state == KogadoHyMainPlayer.AppState.CONFIG_MENU,
		"Shifted Config must still dispatch the existing action")

	p.system_data.set_global_flag(0x3C)
	p.enter_title()
	_check(renderer.get_title_action_ids().has("music") and renderer.hit_test_title(Vector2i(117, 32)) == "music",
		"Runtime Music gate overrides the DFM's initial hidden state")
	renderer.set_title_form(_fixture_form(false))
	_check(renderer.hit_test_title(Vector2i(80, 48)).is_empty() and renderer.hit_test_title(Vector2i(89, 32)).is_empty(),
		"Incomplete form neither keeps stale controls nor installs substitute positions")
	_check(not renderer.render_title_screen(), "Incomplete form must explicitly refuse to present")
	renderer.set_title_form({})
	_check(renderer.hit_test_title(Vector2i(80, 48)).is_empty(), "No-EXE title cannot retain an invisible interaction")
	_check(not renderer.render_title_screen("start", "start"), "No-EXE cannot draw a substitute frame")
	# A bound main panel that paints no pixels cannot certify a boot.
	for unreadable in [{"Visible": false}, {"OffsetX": 1000}]:
		var invalid := _fixture_form()
		for child in invalid.children:
			if child.name == "TitleMenu":
				child.props.merge(unreadable, true)
		renderer.set_title_form(invalid)
		_check(not renderer.render_title_screen(), "Invisible bound title must not claim presentation")
	p.free()
	for asset in ["FixtureBackground", "FixtureButton", "TitleBack", "TitleStart", "RoutePanel", "First", "Second"]:
		DirAccess.remove_absolute(dir.path_join(asset))
	DirAccess.remove_absolute(dir)
	if _failures == 0:
		print("[PASS] Authored root title drives draw, hit, focus and missing-form refusal")
	quit(0 if _failures == 0 else 1)
