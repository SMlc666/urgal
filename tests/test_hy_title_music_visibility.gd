extends SceneTree

var _failures := 0
const MUSIC_POINT := Vector2i(80, 148)


func _initialize() -> void:
	call_deferred("_run")


func _check(yes: bool, label: String) -> void:
	if not yes:
		push_error(label)
		_failures += 1


func _motion(p: KogadoHyMainPlayer, logical: Vector2) -> void:
	var rect := p.framebuffer.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var event := InputEventMouseMotion.new()
	event.position = rect.get_center() + (logical + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale_factor
	root.push_input(event, true)


func _cursor(p: KogadoHyMainPlayer, dir: String) -> void:
	var image := p.framebuffer.surface.image
	var baseline := image.get_data()
	var previous_mode := Input.mouse_mode
	_motion(p, Vector2(330, 200))
	_check(image.get_data() == baseline and Input.mouse_mode == previous_mode,
		"Missing cursor art must leave the host pointer alone")
	var art := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	art.fill(Color.RED)
	art.fill_rect(Rect2i(0, 0, 32, 32), Color.GREEN)
	art.set_pixel(0, 0, Color8(255, 0, 0, 127))
	_check(art.save_png(dir.path_join("Cursor")) == OK, "Cannot write cursor fixture")
	_motion(p, Vector2(330, 201))
	_check(image.get_pixel(330, 201).to_rgba32() == 0x7f007fff, "Pointer hotspot or alpha differs")
	_check(image.get_pixel(361, 232) == Color.GREEN and image.get_pixel(362, 232) == Color.BLUE,
		"Pointer must use just the left 32x32 tile")
	if DisplayServer.get_name() != "headless":
		_check(Input.mouse_mode == Input.MOUSE_MODE_HIDDEN, "OS pointer must not double-render")
	_motion(p, Vector2(638, 479))
	_check(image.get_pixel(330, 201) == Color.BLUE and image.get_pixel(639, 479) == Color.GREEN,
		"Movement within one hover target must restore the old crop and clip the new one")
	p.enter_title()
	_check(image.get_pixel(639, 479) == Color.GREEN, "Title redraw must retain cursor")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_motion(p, Vector2(360, 240))
	_check(image.get_data() == baseline and Input.mouse_mode == previous_mode,
		"Unfocused pointer must be concealed and restore OS mode")
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_motion(p, Vector2(360, 240))
	_check(image.get_pixel(361, 240) == Color.GREEN, "Re-focused pointer should reappear")
	_motion(p, Vector2(-1, 240))
	_check(image.get_data() == baseline and Input.mouse_mode == previous_mode, "Letterbox must hide cursor")
	_motion(p, Vector2(360, 240))
	p.notification(Node.NOTIFICATION_WM_MOUSE_EXIT)
	_check(image.get_data() == baseline and Input.mouse_mode == previous_mode, "Window exit must restore pointer")
	_motion(p, Vector2(360, 240))
	p.app_state = KogadoHyMainPlayer.AppState.AVG
	_check(image.get_data() == baseline and Input.mouse_mode == previous_mode, "Pointer leaked into AVG")
	p.enter_title()
	_motion(p, Vector2(360, 240))


func _run() -> void:
	if OS.get_environment("HY_REQUIRE_DISPLAY") == "1" and DisplayServer.get_name() == "headless":
		push_error("Cursor ownership smoke requires a real display backend")
		quit(1)
		return
	# An embedded entry never auto-boots a real game from KOGADO_SR_DIR.
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		quit(1)
		return
	var dir := p.saves.get_game_dir().path_join("title_music_fixture")
	_check(DirAccess.make_dir_recursive_absolute(dir) == OK, "Cannot create synthetic art folder")
	var background := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	background.fill(Color.BLUE)
	# Signed scalar RGBAlphaOutChannel32 vectors: R/B decrease, G increases.
	var alphas := [0, 1, 2, 85, 127, 128, 129, 254, 255]
	var expected := [0xee097eff, 0xec0a7dff, 0xec0a7dff, 0xa44c74ff, 0x816e70ff,
		0x816e70ff, 0x7f6f70ff, 0x15d163ff, 0x14d363ff]
	background.fill_rect(Rect2i(30, 136, alphas.size(), 1), Color8(238, 9, 126))
	_check(background.save_png(dir.path_join("TitleBack")) == OK, "Cannot write synthetic background")
	var button := Image.create(143, 72, false, Image.FORMAT_RGBA8)
	button.fill(Color.WHITE)
	for i in range(alphas.size()):
		button.set_pixel(i, 0, Color8(20, 211, 99, alphas[i]))
	_check(button.save_png(dir.path_join("TitleMusic")) == OK, "Cannot write synthetic button")
	p.vfs.mount_directory("SR", dir)
	p.surface_renderer.set_title_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title())
	p.engine.profile = SrTitleProfile.new()

	p.enter_title()
	_check(p.framebuffer.surface.image.get_pixelv(MUSIC_POINT) == Color.BLUE, "Fresh title exposes background at hidden Music")
	_check(p.surface_renderer.hit_test_title(MUSIC_POINT).is_empty(), "Fresh title cannot hit Music")
	_check(not p.surface_renderer.get_title_action_ids().has("music"), "Fresh title cannot focus Music")
	_check(p.handle_logical_click(MUSIC_POINT).is_empty(), "Fresh title cannot activate Music")
	_check(p.surface_renderer.get_title_action_ids().has("ranking") and
		p.surface_renderer.get_title_action_ids().has("net_rank"), "Unrelated title entries must remain present")

	p.system_data.set_global_flag(0x3C)
	p.enter_title()
	_check(p.framebuffer.surface.image.get_pixelv(MUSIC_POINT) == Color.WHITE, "Bit 0x3C shows Music art")
	for i in range(alphas.size()):
		_check(p.framebuffer.surface.image.get_pixel(30 + i, 136).to_rgba32() == expected[i],
			"Title blend changed at alpha %d" % alphas[i])
	_check(p.surface_renderer.hit_test_title(MUSIC_POINT) == "music", "Bit 0x3C enables Music hit")
	_check(p.surface_renderer.get_title_action_ids().has("music"), "Bit 0x3C enables Music focus")
	_check(p.handle_logical_click(MUSIC_POINT) == "open_music", "Bit 0x3C enables Music activation")

	p.system_data.set_global_flag(0x3C, false)
	p.enter_title()
	_check(p.surface_renderer.hit_test_title(MUSIC_POINT).is_empty(), "Returning after flag clear hides Music again")
	var previous_mode := Input.mouse_mode
	_cursor(p, dir)
	p.free()
	_check(Input.mouse_mode == previous_mode, "Teardown left the OS pointer hidden")
	DirAccess.remove_absolute(dir.path_join("TitleBack"))
	DirAccess.remove_absolute(dir.path_join("TitleMusic"))
	DirAccess.remove_absolute(dir)
	if _failures == 0:
		print("[PASS] Title Music art, focus and hit use SRSys visibility bit 0x3C")
	quit(1 if _failures > 0 else 0)
