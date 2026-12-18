extends SceneTree
## Opt-in authored software mixer check. Only fixed phases leave the process.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const CLICK_CUE := "SR/SysSERain03.adp"
const BGM_BUS := &"HyTitleProbeBGM"
const UI_BUS := &"HyTitleProbeUI"
const QUIET := 0.0001
const ACTIVE := 0.003
var captures: Array[AudioEffectCapture] = []
var armed_drops: Array[int] = []
var player: KogadoHyMainPlayer

func _initialize() -> void:
	call_deferred("_run")

func _add_bus(name: StringName) -> void:
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, name)
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 3.0
	AudioServer.add_bus_effect(index, capture)
	captures.append(capture)

func _arm() -> void:
	armed_drops.clear()
	for capture in captures:
		capture.clear_buffer()
		armed_drops.append(capture.get_discarded_frames())

func _wait_until(predicate: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 4000
	while not predicate.call():
		if Time.get_ticks_msec() >= deadline:
			return false
		await process_frame
	return true

func _measure(seconds: float, bgm_on: bool, ui_on: bool) -> String:
	var frames := int(float(AudioServer.get_mix_rate()) * seconds)
	if frames <= 0 or not await _wait_until(func() -> bool:
		return captures[0].can_get_buffer(frames) and captures[1].can_get_buffer(frames)):
		return "mixer_frames_unavailable"
	for i in captures.size():
		var samples := captures[i].get_buffer(frames)
		if samples.size() != frames or captures[i].get_discarded_frames() != armed_drops[i]:
			return "mixer_capture_incomplete"
		var peak := 0.0
		for f: Vector2 in samples:
			if not is_finite(f.x) or not is_finite(f.y):
				return "mixer_nonfinite"
			peak = maxf(peak, maxf(absf(f.x), absf(f.y)))
		var on := bgm_on if i == 0 else ui_on
		if (on and peak < ACTIVE) or (not on and peak > QUIET):
			var lane := "bgm" if i == 0 else "ui"
			return lane + ("_missing_or_quiet" if on else "_unexpected_signal")
	return ""

func _send(event: InputEventMouse, point: Vector2i) -> bool:
	var rect := player.framebuffer.get_global_rect()
	var scale := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	event.position = rect.get_center() + (Vector2(point) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale
	if scale <= 0.0 or player.framebuffer.screen_to_logical(event.position) != point:
		return false
	player.get_viewport().push_input(event, true)
	return true

func _click_edge(point: Vector2i, pressed: bool) -> bool:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	return _send(e, point)

func _finish(why: String) -> void:
	if player != null:
		var a := player.audio_mgr
		for transport: AudioStreamPlayer in [a.bgm_player, a._fading_bgm, a.ui_se_player]:
			if transport != null:
				transport.stop()
		if captures.size() == 2:
			# Let the audio thread retire stopped playback before removing its buses.
			_arm()
			var frames := int(float(AudioServer.get_mix_rate()) * 0.10)
			await _wait_until(func() -> bool:
				return captures[0].can_get_buffer(frames) and captures[1].can_get_buffer(frames))
		player.free()
	for name in [UI_BUS, BGM_BUS]:
		var index := AudioServer.get_bus_index(name)
		if index > 0:
			AudioServer.remove_bus(index)
	print("HY_TITLE_SOFTWARE_MIX=", "pass" if why.is_empty() else why)
	quit(0 if why.is_empty() else 2)

func _closed_load() -> bool:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.pressed = pressed
		player.get_viewport().push_input(e, true)
	return player.app_state == player.AppState.TITLE

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0].is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty():
		_finish("fixture_unavailable")
		return
	_add_bus(BGM_BUS)
	_add_bus(UI_BUS)
	player = KogadoHyMainPlayer.new()
	if not Isolation.attach(root, player):
		_finish("isolated_player_unavailable")
		return
	player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var a := player.audio_mgr
	a.bgm_player.bus = BGM_BUS
	a._fading_bgm.bus = BGM_BUS
	a.ui_se_player.bus = UI_BUS
	if player.boot_game(args[0]) != OK or not player.is_title_boot_ready():
		_finish("title_unavailable")
		return
	var title_transport := a.bgm_player.get_stream_playback()
	var master := player.config_state.bgm_vol
	if not a.owns_title_bgm() or a.last_bgm_path.get_file() != "Track14.bgm" or title_transport == null or master <= 0:
		_finish("title_track_unavailable")
		return
	_arm()
	var problem := await _measure(0.95, true, false) # Track14 starts with ~0.50 seconds of silence.
	if not problem.is_empty():
		_finish("title_idle_" + problem)
		return

	player.config_state.bgm_vol = 0
	player.apply_config()
	if not await _wait_until(func() -> bool: return is_equal_approx(a.bgm_player.volume_db, -100.0)):
		_finish("bgm_mute_gain_unavailable")
		return
	# Drop the mixed tail from the previous gain ramp, then measure quiet frames.
	_arm()
	problem = await _measure(0.10, false, false)
	if problem == "mixer_frames_unavailable" or problem == "mixer_capture_incomplete" or problem == "mixer_nonfinite":
		_finish("bgm_mute_" + problem)
		return
	_arm()
	problem = await _measure(0.22, false, false)
	if not problem.is_empty():
		_finish("bgm_mute_" + problem)
		return
	player.config_state.bgm_vol = master
	player.apply_config()
	if not await _wait_until(func() -> bool: return is_equal_approx(a.bgm_player.volume_db, float(master - 100) * 0.4)):
		_finish("bgm_restore_gain_unavailable")
		return

	var r := player.surface_renderer
	var point := r.title_rect("load").get_center()
	var neutral := Vector2i(600, 20)
	if not r.has_touch_title_action("load") or not r.hit_test_title(neutral).is_empty():
		_finish("load_target_unavailable")
		return
	for muted in [false, true]:
		player.config_state.se_vol = 0 if muted else 100
		player.apply_config()
		if not _send(InputEventMouseMotion.new(), neutral) or not _send(InputEventMouseMotion.new(), point) \
				or player.title_hovered != "load":
			_finish("load_hover_unavailable")
			return
		# The authored pointer enter has its own cue. Never include its tail
		# in the activation window, which starts only at a matching release.
		if not await _wait_until(func() -> bool: return not a.ui_se_player.playing):
			_finish("hover_tail_unavailable")
			return
		_arm()
		if not _click_edge(point, true) or player.title_pressed != "load" or player.app_state != player.AppState.TITLE:
			_finish("load_press_unavailable")
			return
		problem = await _measure(0.16, true, false)
		if not problem.is_empty():
			_finish("down_no_click_" + problem)
			return
		_arm()
		if not _click_edge(point, false) or player.app_state != player.AppState.LOAD_MENU:
			_finish("load_release_unavailable")
			return
		var wav: AudioStreamWAV = a._ui_se_cache.get(CLICK_CUE)
		if wav == null or a.ui_se_player.stream != wav or not a.ui_se_player.playing \
				or a.ui_se_player.get_stream_playback() == null:
			_finish("load_click_transport_unavailable")
			return
		if a.bgm_player.get_stream_playback() != title_transport:
			_finish("load_restarted_title_track")
			return
		problem = await _measure(0.36, true, not muted)
		if not problem.is_empty():
			_finish(("muted_release_" if muted else "release_") + problem)
			return
		if not muted and not _closed_load():
			_finish("return_to_title_unavailable")
			return
	_finish("")
