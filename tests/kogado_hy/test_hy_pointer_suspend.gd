extends SceneTree
## Ordinary launcher controls, actual Viewport mouse and Godot-emulated touch.
## No focus-out is delivered before a real mobile tree suspension or a
## standalone application pause, so lost gestures must be retired by pause.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const SubWin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_POINTER_SUSPEND_FAIL ", label)
	return ok


func _fixture(game: String) -> void:
	var art := {"MesBack": UrgalSurface.new(540, 120, Color8(20, 70, 130)).image.save_png_to_buffer(),
		"MesFrame": UrgalSurface.new(545, 120, Color.TRANSPARENT).image.save_png_to_buffer()}
	for btn in [HyOriginalLayout.MES_LOOK_BTN, HyOriginalLayout.MES_AUTO_BTN, HyOriginalLayout.MES_SKIP_BTN]:
		var strip := UrgalSurface.new(btn.w, btn.h * btn.blocks)
		for i in range(btn.blocks):
			strip.image.fill_rect(Rect2i(0, i * btn.h, btn.w, btn.h), Color8(20 + 30 * i, 80, 200 - 20 * i))
		art[btn.res.get_file()] = strip.image.save_png_to_buffer()
	for i in range(1, 10):
		art["Menu%02d.png" % i] = UrgalSurface.new(180, 24 * 5, Color8(20 * i, 120, 60)).image.save_png_to_buffer()
	Fixture._make_title_offer_fixture(game, true, false, 0, false, true, "live", "", -1, art, "identity_open")
	Fixture._write_pack(game.path_join("Script.pak"), "a01", Fixture._fixture_script(true, "A generated dialogue."))
	var panels := SubWin._fallback()
	panels["class"] = "TSubWinUnit"
	panels.children.append_array(Forms.subwin().children)
	var stream := FileAccess.open(game.path_join("FixtureRuntime.exe"), FileAccess.READ_WRITE)
	stream.seek_end()
	stream.store_buffer(TitleFixture.serialize(panels))
	stream.close()
	stream = FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	stream.store_string("[SR]\nUserTextSpeed=0\nMusicTimingMode=Timer\nMusicRankMode=Normal\nVolumeMainPlay=0\nVolumeKeyboard=0\n")
	stream.close()


func _at(p: KogadoHyMainPlayer, logical: Vector2i) -> Vector2:
	var rect := p.framebuffer.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	return rect.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale_factor


func _button(p: KogadoHyMainPlayer, logical: Vector2i, down: bool, touch: bool) -> void:
	var pos := _at(p, logical)
	if touch:
		var event := InputEventScreenTouch.new()
		event.window_id = root.get_window_id()
		event.index = 0
		event.position = root.get_final_transform() * pos
		event.pressed = down
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	else:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)


func _click(p: KogadoHyMainPlayer, logical: Vector2i, touch: bool) -> void:
	_button(p, logical, true, touch)
	_button(p, logical, false, touch)


func _drag(p: KogadoHyMainPlayer, from: Vector2i, to: Vector2i, touch: bool) -> void:
	var pos := _at(p, to)
	var before := _at(p, from)
	if touch:
		var event := InputEventScreenDrag.new()
		event.window_id = root.get_window_id()
		event.index = 0
		event.position = root.get_final_transform() * pos
		event.relative = root.get_final_transform().basis_xform(pos - before)
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	else:
		var event := InputEventMouseMotion.new()
		event.position = pos
		event.relative = pos - before
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(event, true)


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)


func _wait_state(p: KogadoHyMainPlayer, state: int) -> bool:
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		if p.app_state == state and not p._page_wipe.active():
			return true
		await process_frame
	return false


func _pause(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay) -> void:
	if overlay != null:
		overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
		check(paused and not p.can_process(), "real mobile tree suspension")
	else:
		p.notification(Node.NOTIFICATION_APPLICATION_PAUSED)


func _resume(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay) -> void:
	if overlay != null:
		overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
		check(not paused and p.can_process(), "real mobile tree resume")
	else:
		p.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	check(p._forms._focused, "no synthetic focus-out/in used")


func _title_case(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay, touch: bool) -> void:
	var point := p.surface_renderer.title_rect("config").get_center()
	_button(p, point, true, touch)
	check(p.title_pressed == "config", "actual title down captured")
	_pause(p, overlay)
	check(p.title_pressed.is_empty(), "suspend retires title down")
	_resume(p, overlay)
	_button(p, point, false, touch)
	check(p.app_state == p.AppState.TITLE and p.title_pressed.is_empty(), "stale up never opens Config after resume")
	# Correct independent positive even if the old implementation entered Config.
	if p.app_state == p.AppState.CONFIG_MENU:
		await _wait_state(p, p.AppState.CONFIG_MENU)
		_click(p, p.system_ui_renderer.config_layout.rect("cfg_exit").get_center(), touch)
		await _wait_state(p, p.AppState.TITLE)
	_click(p, point, touch)
	check(await _wait_state(p, p.AppState.CONFIG_MENU), "fresh title gesture still opens Config")


func _config_case(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay, touch: bool) -> void:
	_click(p, p.surface_renderer.title_rect("config").get_center(), touch)
	if not check(await _wait_state(p, p.AppState.CONFIG_MENU), "ordinary Config"):
		return
	var layout := p.system_ui_renderer.config_layout
	var hard := layout.rect("rank_hard").get_center()
	var old_rank := p.config_state.rank
	_button(p, hard, true, touch)
	check(layout.has_capture() and p.config_state.rank == old_rank, "actual Config down remains uncommitted")
	_pause(p, overlay)
	check(not layout.has_capture(), "suspend retires Config down")
	_resume(p, overlay)
	_button(p, hard, false, touch)
	check(p.config_state.rank == old_rank and p.app_state == p.AppState.CONFIG_MENU, "stale Config up never changes setting")
	_click(p, layout.rect("rank_easy").get_center(), touch)
	check(p.config_state.rank == 0, "fresh Config gesture changes rank")
	var rail := layout.rect("bgm_vol")
	var left := Vector2i(rail.position.x + 1, rail.get_center().y)
	var right := Vector2i(rail.end.x - 2, rail.get_center().y)
	_button(p, left, true, touch)
	check(layout.captured_slider() == "bgm_vol", "real Config drag captures")
	var value := p.config_state.bgm_vol
	_pause(p, overlay)
	check(layout.captured_slider().is_empty(), "pause retires held slider")
	_resume(p, overlay)
	_drag(p, left, right, touch)
	check(p.config_state.bgm_vol == value, "stale drag motion after resume cannot adjust volume")
	_button(p, right, false, touch)
	check(not layout.has_capture(), "stale drag up keeps capture retired")
	_button(p, left, true, touch)
	var start := p.config_state.bgm_vol
	_drag(p, left, right, touch)
	check(p.config_state.bgm_vol > start, "fresh actual drag changes volume")
	_button(p, right, false, touch)
	check(not layout.has_capture(), "fresh drag up releases")
	# Also lose an entire up event while the paused tree cannot process it.
	if overlay != null:
		var normal := layout.rect("rank_normal").get_center()
		_button(p, normal, true, touch)
		_pause(p, overlay)
		_button(p, normal, false, touch)
		_resume(p, overlay)
		check(p.config_state.rank == 0 and not layout.has_capture(), "lost up cannot pin Config capture")
		_click(p, layout.rect("rank_hard").get_center(), touch)
		check(p.config_state.rank == 2, "first fresh sibling gesture works after lost up")


func _free_case(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay, touch: bool) -> void:
	_click(p, p.surface_renderer.title_rect("free_play").get_center(), touch)
	if not check(await _wait_state(p, p.AppState.SONG_SELECT), "ordinary Free Play"):
		return
	var play := p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center()
	_button(p, play, true, touch)
	check(p.extra_ui_renderer.captured_song_select() == "play", "actual PLAY down")
	_pause(p, overlay)
	check(p.extra_ui_renderer.captured_song_select().is_empty(), "pause retires PLAY down")
	_resume(p, overlay)
	_button(p, play, false, touch)
	check(p.app_state == p.AppState.SONG_SELECT and not p._performance.pending, "stale PLAY up never prepares chart")
	if p.app_state == p.AppState.MUSICU:
		_key(KEY_ESCAPE)
		await _wait_state(p, p.AppState.SONG_SELECT)
	_click(p, play, touch)
	check(p.app_state == p.AppState.MUSICU and p._performance.pending, "fresh PLAY actually prepares chart")
	_key(KEY_ESCAPE)
	check(await _wait_state(p, p.AppState.SONG_SELECT), "ordinary abort retires fresh preparation")


func _story_case(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay, touch: bool) -> void:
	_click(p, p.surface_renderer.title_rect("start").get_center(), touch)
	if not check(await _wait_state(p, p.AppState.AVG), "ordinary Start"):
		return
	var vm := p.engine.vm
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until and not vm.waiting_click:
		await process_frame
	if not check(vm.waiting_click and vm.message_visible and p.avg_mes_visible, "authored visible dialogue WAIT"):
		return
	var pc := vm.pc
	var x := p.surface_renderer.subwin_rect("MesLook").get_center()
	_button(p, x, true, touch)
	check(p.surface_renderer.avg_has_capture(), "actual dialogue X down")
	_pause(p, overlay)
	check(not p.surface_renderer.avg_has_capture(), "pause retires dialogue X capture")
	_resume(p, overlay)
	_button(p, x, false, touch)
	check(p.avg_mes_visible and not p.manual_mes_owns_input() and vm.pc == pc and vm.waiting_click,
		"stale X up cannot hide or advance dialogue")
	# Recover the old-red fixture without fabricating a modal state.
	if p.manual_mes_owns_input():
		await _settle_mes(p, false)
		_click(p, Vector2i(80, 120), touch)
		await _settle_mes(p, true)
	_click(p, x, touch)
	check(await _settle_mes(p, false) and vm.pc == pc, "fresh X closes via ordinary crop")
	_click(p, Vector2i(80, 120), touch)
	check(await _settle_mes(p, true) and vm.waiting_click and vm.pc == pc, "fresh restore returns same dialogue WAIT")


func _settle_mes(p: KogadoHyMainPlayer, visible: bool) -> bool:
	var until := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < until:
		if p.avg_mes_visible == visible and (not p.manual_mes_owns_input() if visible else p.manual_mes_is_hidden()):
			return true
		await process_frame
	return false


func _case(game: String, save_dir: String, scenario: String, touch: bool, mobile: bool) -> void:
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = save_dir
	root.add_child(host)
	if not check(host.boot_game_dir(game).ok, scenario + " ordinary boot"):
		host.free()
		return
	var p := host.active_player as KogadoHyMainPlayer
	var overlay: UrgalMobileOverlay
	if mobile:
		overlay = p.engine.create_mobile_overlay(p)
		root.add_child(overlay)
	if check(await _wait_state(p, p.AppState.TITLE), scenario + " ordinary title"):
		match scenario:
			"title": await _title_case(p, overlay, touch)
			"config": await _config_case(p, overlay, touch)
			"free": await _free_case(p, overlay, touch)
			"story": await _story_case(p, overlay, touch)
	if overlay != null:
		overlay.retire()
		overlay.queue_free()
	host.stop_game()
	host.queue_free()
	await process_frame


func _run() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60
	check(Input.emulate_mouse_from_touch, "production Godot touch emulation enabled")
	var temp := DirAccess.create_temp("urgal-hy-pointer-suspend")
	var game := temp.get_current_dir().path_join("game")
	_fixture(game)
	for scenario: String in ["title", "config", "free", "story"]:
		for touch: bool in [false, true]:
			var label := scenario + ("-touch-mobile" if touch else "-mouse-app")
			print("HY_POINTER_SUSPEND_CASE ", label)
			await _case(game, temp.get_current_dir().path_join(label), scenario, touch, touch)
	print("HY_POINTER_SUSPEND failures=", failures)
	quit(0 if failures == 0 else 1)
