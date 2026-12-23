extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const ManualWipe := preload("res://tests/kogado_hy/manual_page_wipe.gd")
const WINDMILL := "SR/FadeMask14_Windmill.bmp"
const S := KogadoHyMainPlayer.AppState
const FPS_RADIOS := ["fps_nosync", "fps_normal", "fps_30"]
const FPS_SELECTED := Color8(49, 154, 92)
var failures := 0


class Frame extends UrgalFramebuffer:
	var submissions := 0

	func present() -> void:
		submissions += 1
		super.present()


class FixtureProfile extends SrTitleProfile:
	func _has_song_pack(_game_dir: String, code: String) -> bool:
		return code in ["SR01", "SR02"]


func _initialize() -> void:
	call_deferred("_run")


func _expect(valid: bool, label: String) -> void:
	if not valid:
		failures += 1
		printerr("FAIL: ", label)


func _mouse(point: Vector2i, down: bool, canceled := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = Vector2(point)
	event.pressed = down
	event.canceled = canceled
	root.push_input(event, true)


func _key(code: Key, echo := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.echo = echo
	root.push_input(event, true)


func _move(point: Vector2i) -> void:
	var event := InputEventMouseMotion.new()
	event.position = Vector2(point)
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


func _matches(sample: PackedByteArray, old: PackedByteArray, new: PackedByteArray,
		mask: Image, step: int) -> bool:
	for y in range(5, 480, 13):
		for x in range(5, 640, 13):
			var m := mask.get_pixel(x, y)
			var value := int((m.r8 + m.g8 + m.b8) / 3)
			var weight := (17 * clampi(value + step - 240, 0, 15) + 1) >> 1
			var i := 4 * (y * 640 + x)
			for c in 4:
				if sample[i + c] != (old[i + c] * (128 - weight) + new[i + c] * weight) >> 7:
					return false
	return true


func _finish_option_wipe(p: KogadoHyMainPlayer) -> void:
	var wipe = p._page_wipe
	if wipe.active():
		wipe.advance(p, 1.1)
		wipe.advance(p, 0.05)


func _select_option_fps(p: KogadoHyMainPlayer, fps: int) -> void:
	var option := p.surface_renderer.title_rect("config").get_center()
	_mouse(option, true)
	_mouse(option, false)
	_finish_option_wipe(p)
	var layout := p.system_ui_renderer.config_layout
	_expect(p.app_state == S.CONFIG_MENU and not p._page_wipe.active() and layout.uses_authored_form,
		"normal Title Option release opens its authored Config")
	var control: String = FPS_RADIOS[fps]
	var point := layout.rect(control).get_center()
	_expect(layout.hit_test(point) == {"type": "button", "id": control, "group": "fps", "val": fps},
		"current authored receiver for " + control)
	var fb := p.framebuffer as Frame
	fb.perf_sample = true
	var old := p.config_state.fps_mode
	_mouse(point, true)
	_expect(layout.has_capture() and p.config_state.fps_mode == old, "frame mode waits for its matching release")
	var submitted := fb.perf_submit_sequence
	_mouse(point, false)
	_expect(not layout.has_capture() and p.config_state.fps_mode == fps
		and fb.perf_submit_sequence == submitted + 1,
		"ordinary radio release commits and actually submits " + control)
	for radio: String in FPS_RADIOS:
		var pixel := fb.surface.image.get_pixelv(layout.rect(radio).get_center())
		_expect((pixel == FPS_SELECTED) == (radio == control), "submitted selected radio: " + radio)
	var exit := layout.rect("cfg_exit").get_center()
	_mouse(exit, true)
	_mouse(exit, false)
	_finish_option_wipe(p)
	var saved := HyConfigState.new()
	var token: String = ["NoSync", "Full", "30"][fps]
	var ini := "FPSMode=%s\r\n" % token
	_expect(p.app_state == S.TITLE and not p._page_wipe.active() and saved.load_from_sandbox(p.saves)
		and saved.fps_mode == fps and p.saves.read_bytes("SR.ini").get_string_from_ascii().contains(ini),
		"ordinary Config Exit persists the exact selected frame mode")


func _check_release(p: KogadoHyMainPlayer, authored: bool, fps: int) -> void:
	var free := Vector2i(p.surface_renderer.title_rect("free_play").get_center())
	var play := Vector2i(p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
	var next := Vector2i(p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnNext").get_center())
	var released := UrgalSurface.new(640, 480)
	_expect(p.surface_renderer.paint_title_base_into(released, "free_play"), "released source art")
	var mask := p.surface_renderer.load_surface(WINDMILL)
	_expect(mask != null and mask.image.get_size() == Vector2i(640, 480), "available Windmill")
	if mask == null:
		return
	_mouse(free, true)
	_move(Vector2i(632, 8))
	_mouse(Vector2i(632, 8), false)
	_expect(p.app_state == S.TITLE and not p._page_wipe.active(), "drag-out release cannot launch or start a wipe")
	_mouse(free, true)
	_mouse(free, false, true)
	_mouse(free, false)
	_expect(p.app_state == S.TITLE and not p._page_wipe.active(), "canceled press and unpaired release inert")
	_mouse(free, true)
	_expect(p.app_state == S.TITLE and not p._page_wipe.active() and p.title_pressed == "free_play",
		"ordinary down still owned by Title")
	var fb := p.framebuffer as Frame
	var submitted := fb.submissions
	var held := fb.surface.image.get_data()
	var generation := p.audio_mgr._async_generation
	var bgm := p.audio_mgr.bgm_player.stream
	var audio_owned := p.audio_mgr.owns_title_bgm()
	if authored:
		p.config_state.fps_mode = fps # Preserve the old optional resource probe.
	_mouse(free, false)
	var source := released.image.get_data()
	_expect(p.app_state == S.SONG_SELECT and p.song_sel_codes == PackedStringArray(["SR01"])
		and p.selected_song_code() == "SR01", "only the clean unlocked SR01 is prepared")
	_expect(p._page_wipe.active() and p._page_wipe._source == source and held != source
		and fb.surface.image.get_data() == source and fb.submissions == submitted + 1,
		"release submits only released Title, not held Tile, cursor, or selector")
	if not p._page_wipe.active():
		return
	if not authored:
		_expect(p.observe_pointer_actions().is_empty() and fb.submitted_input_projection == 0,
			"an offscreen authored selector and published source are not a ready offer")
	var target := p._page_wipe._target
	var wipe = p._page_wipe
	var request := p._performance._request
	wipe.advance(p, 0.4, 29999)
	_expect(wipe._last_step == 0 and fb.surface.image.get_data() == source, "setup time cannot charge first frame")
	_mouse(next, true)
	_mouse(next, false)
	_mouse(play, true)
	_mouse(play, false)
	for key in [KEY_ENTER, KEY_LEFT, KEY_RIGHT, KEY_ESCAPE, KEY_SPACE]:
		_key(key)
	_expect(p.app_state == S.SONG_SELECT and p.song_sel_index == 0
		and p.extra_ui_renderer.captured_song_select().is_empty()
		and p._performance._request == request, "no early Play, navigation, Exit or selector capture")
	submitted = fb.submissions
	wipe.advance(p, 0.001, 1)
	var interior := fb.surface.image.get_data()
	_expect(wipe._last_step == 8 and fb.submissions == submitted + 1
		and interior != source and interior != target and _matches(interior, source, target, mask.image, 8),
		"first interior dispatch actually submits the authored Windmill rule")
	# Different deliveries reach the same logical interior and are not new input.
	if fps == 1:
		for _n in 50:
			wipe.advance(p, 0.01, 10000)
	else:
		wipe.advance(p, 0.5)
	_expect(wipe._last_step == 128 and _matches(fb.surface.image.get_data(), source, target, mask.image, 128),
		"middle compositor matches independent kernel 14 oracle, fps=%d" % fps)
	wipe.advance(p, 0.534)
	submitted = fb.submissions
	# If art converges before p32, the requested terminal present still occurs.
	wipe.advance(p, 0.001)
	_expect(wipe.active() and wipe._last_step == 255 and fb.submissions == submitted + 1
		and fb.surface.image.get_data() == target, "terminal target submits once before handoff (even if unchanged)")
	if not authored:
		_expect(fb.submitted_input_projection != 0 and p.observe_pointer_actions().is_empty(),
			"published target projection still cannot offer input while the wipe owns it")
	_mouse(play, true)
	_expect(p.extra_ui_renderer.captured_song_select().is_empty(), "terminal press cannot capture")
	wipe.advance(p, 0.0)
	_expect(wipe.active() == (fps == 2), "only 30fps waits for another logical tick")
	if fps == 2:
		wipe.advance(p, 0.034)
		_expect(wipe.active(), "p32 does not unlock 30fps while GameTimer remains at p32")
		wipe.advance(p, 0.001)
	_expect(not wipe.active(), "completion is a distinct dispatch")
	if not authored:
		var before := fb.submissions
		var observed := p.observe_pointer_actions()
		_expect(observed.get("candidates", PackedStringArray()).has("play")
			and observed.get("catalog_complete") == false and fb.submissions == before,
			"after unlock, the already-submitted first selector frame attests Play without a redraw")
	_mouse(play, false)
	_key(KEY_ENTER, true)
	_expect(p.app_state == S.SONG_SELECT and p._performance._request == request,
		"early held click and pre-handoff key repeat cannot Play after unlock")
	_expect(p.audio_mgr._async_generation == generation and p.audio_mgr.bgm_player.stream == bgm
		and p.audio_mgr.owns_title_bgm() == audio_owned
		and (not authored or (audio_owned and p.audio_mgr.bgm_player.playing
			and p.audio_mgr.last_bgm_path.get_file() == "Track14.bgm")),
		"Windmill preserves the same Title Track14 stream and generation")
	_expect(p.extra_ui_renderer.hit_test_song_select(play) == "play", "later Play is owned by revealed form")
	_mouse(next, true)
	_mouse(next, false)
	_expect(p.selected_song_code() == "SR01", "later Next still cannot reach locked SR02")
	_key(KEY_ESCAPE)
	_expect(p.app_state == S.TITLE and not wipe.active(), "fresh Escape after reveal returns through ordinary route")


func _fixture(p: KogadoHyMainPlayer) -> void:
	p.engine.profile = FixtureProfile.new()
	var cache := p.surface_renderer._surface_cache
	cache["SR/TitleBack"] = UrgalSurface.new(640, 480, Color8(23, 67, 105))
	cache["SR/SSelBG"] = UrgalSurface.new(640, 480, Color8(214, 182, 110))
	var button := UrgalSurface.new(126, 72, Color.LIGHT_BLUE)
	button.image.fill_rect(Rect2i(0, 24, 126, 24), Color.YELLOW)
	button.image.fill_rect(Rect2i(0, 48, 126, 24), Color.ORANGE)
	cache["SR/TitleFree"] = button
	cache["SR/TitleOption"] = button
	cache["SR/CfgBack"] = UrgalSurface.new(640, 480, Color.DARK_BLUE)
	var cfg := UrgalSurface.new(552, 224, Color.INDIGO)
	cfg.fill_rect(Rect2i(0, 56, 552, 28), FPS_SELECTED)
	cache["SR/CfgParts"] = cfg
	cache["SR/SSelBtnPlay"] = UrgalSurface.new(100, 162, Color.ORANGE)
	cache["SR/SSelBtnNext"] = UrgalSurface.new(100, 162, Color.INDIGO)
	var mask := UrgalSurface.new(640, 480, Color.WHITE)
	mask.image.fill_rect(Rect2i(200, 0, 200, 480), Color8(120, 120, 120))
	mask.image.fill_rect(Rect2i(400, 0, 240, 480), Color.BLACK)
	cache[WINDMILL] = mask
	cache["SR/FadeMask11_Star"] = UrgalSurface.new(640, 480, Color.BLACK)
	p.surface_renderer.set_title_form(Forms.title())
	p.enter_title()


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.free()
	p.framebuffer = Frame.new()
	p.add_child(p.framebuffer)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.framebuffer.configure(640, 480)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p._page_wipe = ManualWipe.new()
	if game.is_empty():
		_fixture(p)
	else:
		if p.boot_game(game) != OK:
			p.free()
			quit(2)
			return
		var deadline := Time.get_ticks_msec() + 15000
		while not p.audio_mgr.bgm_player.playing and Time.get_ticks_msec() < deadline:
			await process_frame
		_expect(p.extra_ui_renderer.uses_authored_form("TSongSelectMenu") and not p.saves.has_file("SRSys.sav"),
			"pinned original-resource test uses authored selector, no save seed")
	for fps in [0, 1, 2]:
		if game.is_empty():
			_select_option_fps(p, fps)
		_check_release(p, not game.is_empty(), fps)
		p.enter_title()
	if game.is_empty():
		var point := Vector2i(p.surface_renderer.title_rect("free_play").get_center())
		p.system_data.unlocked_bgm.clear()
		_mouse(point, true)
		_mouse(point, false)
		_expect(p.app_state == S.TITLE and not p._page_wipe.active() and p.selected_song_code().is_empty(),
			"no eligible songs means no transition to a blank selection")
		p.system_data.unlocked_bgm.assign([1])
		p.surface_renderer._surface_cache[WINDMILL] = UrgalSurface.new(639, 480, Color.WHITE)
		_mouse(point, true)
		_mouse(point, false)
		_expect(p.app_state == S.SONG_SELECT and not p._page_wipe.active() and p.selected_song_code() == "SR01",
			"bad dimensions fall back without a dead input gate")
		p.enter_title()
		_fixture(p)
		_expect(p.open_song_select("SR01") and not p._page_wipe.active(),
			"direct selector reopen is not a Title Free Play gesture")
		p.enter_title()
		# Fully white generated rule reaches the destination at p1, but must
		# still explicitly submit p32 and hold the terminal input barrier.
		_select_option_fps(p, 0)
		p.surface_renderer._surface_cache[WINDMILL] = UrgalSurface.new(640, 480, Color.WHITE)
		_mouse(point, true)
		_mouse(point, false)
		var fb := p.framebuffer as Frame
		var wipe = p._page_wipe
		var end: PackedByteArray = wipe._target
		wipe.advance(p, 0.030)
		_expect(not end.is_empty() and fb.surface.image.get_data() == end and wipe.active(),
			"early convergence is a raster result, not terminal presentation")
		_expect(fb.submitted_input_projection == 0 and p.observe_pointer_actions().is_empty(),
			"equal interior pixels do not attest the input projection")
		var count := fb.submissions
		wipe.advance(p, 1.035)
		_expect(wipe.active() and wipe._last_step == 255 and fb.submissions == count + 1
			and fb.surface.image.get_data() == end, "Windmill must explicitly present the identical p32 target")

	p.audio_mgr.stop_all()
	if not game.is_empty():
		# The real Dummy mixer still releases queued streams on its thread.
		await create_timer(0.5).timeout
	p.free()
	print("Hy Free Play entry Windmill failures=", failures)
	quit(0 if failures == 0 else 1)
