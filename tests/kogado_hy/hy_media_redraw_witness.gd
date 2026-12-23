extends RefCounted

## Whole-frame generated check for unchanged presentations, not original
## media, hardware frames or playback time inferred from simulated deltas.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const Music := preload("res://tests/kogado_hy/hy_music_clock_witness.gd")
const Tick := HyEndingTimeline.TICK_SEC

class MediaPainter extends HyExtraUiRenderer:
	var logo_count := 0
	var credits_count := 0

	func render_opening_frame(elapsed: float, duration: float = 4.0) -> bool:
		logo_count += 1
		return super.render_opening_frame(elapsed, duration)

	func render_ending_frame(elapsed: float, duration: float = 0.0) -> bool:
		credits_count += 1
		return super.render_ending_frame(elapsed, duration)

class OwnedPlayer extends KogadoHyMainPlayer:
	func _ready() -> void:
		_ensure_initialized() # No ambient game lookup; caller boots the generated pack explicitly.


var _painter := MediaPainter.new()
var _p: OwnedPlayer
var _texture_updates := 0
var _clock_digest := HashingContext.new()
var _logo := Vector3i.ZERO
var _closing := Vector3i.ZERO
var _logo_deliveries := 0
var _closing_deliveries := 0
var _section_mismatches := 0
var _failures := 0


func _check(ok: bool, description: String) -> void:
	if not ok:
		_failures += 1
		printerr("Hy media paint: ", description)


static func _make_game(path: String, logo: bool) -> bool:
	Fixture._make_fixture(path, false)
	var art := {"TitleBack": UrgalSurface.new(640, 480, Color.NAVY_BLUE).image.save_png_to_buffer()}
	if logo:
		art["Cap_Logo"] = UrgalSurface.new(12, 12, Color.RED).image.save_png_to_buffer()
	var stripes := UrgalSurface.new(640, 480, Color.BLACK)
	for y in range(0, 480, 5):
		stripes.fill_rect(Rect2i(108, y, 60, 2), Color8(y % 255, y % 255, y % 255))
	art["ED_Credit01"] = stripes.image.save_png_to_buffer()
	var end := UrgalSurface.new(640, 480, Color.BLACK)
	end.fill_rect(Rect2i(290, 217, 61, 47), Color.WHITE)
	art["ED_Logo"] = end.image.save_png_to_buffer()
	var fairy := UrgalSurface.new(8, 48)
	for i in 4:
		fairy.fill_rect(Rect2i(0, 12 * i, 8, 12), Color8(225, 64 + i * 33, 12))
	art["ED_Phorni"] = fairy.image.save_png_to_buffer()
	Fixture._write_pack_entries(path.path_join("SR.pak"), art)
	# Owned real 0x79 -> PUSH 2 -> 0x7A -> 0x49. Neither media wait can
	# be dispatched twice or bypassed by a redraw.
	var code := PackedByteArray([0x79, 0, 1, 0, 2, 0, 0, 0, 0x7a, 0])
	Fixture._write_pack(path.path_join("Script.pak"), "a01", Fixture._fixture_script(true, "", code))
	return DirAccess.make_dir_absolute(path.path_join("BGM")) == OK 		and Music._write(path.path_join("BGM/Track28.bgm"), Music._wav(1800)) 		and Music._write(path.path_join("FixtureLayout.exe"), TitleFixture.serialize(Forms.title()))


func _observe(kind: String) -> void:
	var p := _p
	var timeline := _painter.ending_timeline
	_clock_digest.update(JSON.stringify([kind, p.app_state, p.opening_elapsed, p.opening_duration, p.opening_source,
		p.opening_stop, p.opening_dispatch_owner_matched, p.opening_frames_decoded, p.ending_elapsed,
		timeline.step_index, timeline.step_tick, timeline._time_accum, timeline.get_scroll_y(),
		timeline.get_bg_alpha(), timeline.is_finished, p.engine.vm.pc, p.engine.vm.waiting_media,
		p.audio_mgr.last_bgm_path.get_file(), p.audio_mgr._async_generation,
		p.audio_mgr.bgm_player.playing]).to_ascii_buffer())
	_clock_digest.update(p.framebuffer.surface.image.get_data())


func _counts(ending: bool) -> Vector3i:
	return Vector3i(_painter.credits_count if ending else _painter.logo_count,
		_p.framebuffer.perf_submit_sequence, _texture_updates)


func _sample_logo(delta: float, red: int, paints: int) -> void:
	var start := _counts(false)
	var elapsed := _p.opening_elapsed
	_p._process(delta)
	var changes := _counts(false) - start
	_logo += changes
	_logo_deliveries += 1
	_section_mismatches += int(changes != Vector3i(paints, paints, paints))
	var observed := _p.framebuffer.surface.image.get_pixel(320, 240).r8
	_check(_p.opening_elapsed == elapsed + delta and _p.app_state == _p.AppState.OPENING
		and observed == red, "logo at %.6fs must visibly be %d, got %d" % [_p.opening_elapsed, red, observed])
	_observe("logo")


func _sample_credits(delta: float, phase: int, tick: int, paints: int) -> void:
	var start := _counts(true)
	var elapsed := _p.ending_elapsed
	var audio := _p.audio_mgr.bgm_player.get_stream_playback()
	var generation := _p.audio_mgr._async_generation
	_p._process(delta)
	var changes := _counts(true) - start
	_closing += changes
	_closing_deliveries += 1
	_section_mismatches += int(changes != Vector3i(paints, paints, paints))
	var timeline := _painter.ending_timeline
	_check(_p.ending_elapsed == elapsed + delta and _p.app_state == _p.AppState.ENDING
		and timeline.step_index == phase and timeline.step_tick == tick
		and audio != null and _p.audio_mgr.bgm_player.get_stream_playback() == audio
		and _p.audio_mgr._async_generation == generation, "credits tick/phase and same mixer owner")
	_observe("credits")


func _send(event: InputEventMouse) -> void:
	event.position = _p.framebuffer.get_global_rect().get_center()
	_p.get_viewport().push_input(event, true)


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	_p.get_viewport().push_input(event, true)


func _mouse(button: MouseButton, down: bool = true) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = down
	_send(event)


func run(tree: SceneTree) -> int:
	var area := DirAccess.create_temp("urgal-hy-media-paint")
	if area == null or not _make_game(area.get_current_dir().path_join("shown"), true) 			or not _make_game(area.get_current_dir().path_join("missing"), false):
		_check(false, "could not stage the owned Hy packs")
		return _failures
	var p := OwnedPlayer.new()
	_p = p
	p.extra_ui_renderer = _painter
	p.saves.configure("symphonic_rain", area.get_current_dir().path_join("saves"))
	p.hosted_by_launcher = true
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	tree.root.add_child(p)
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.set_process(false)
	if p.boot_game(area.get_current_dir().path_join("shown")) != OK or not p.is_title_boot_ready():
		_check(false, "owned media fixture must boot the authored game and codec")
		p.free()
		return _failures
	await tree.process_frame
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.framebuffer.perf_sample = true
	p.framebuffer.texture.changed.connect(func(): _texture_updates += 1)
	_clock_digest.start(HashingContext.HASH_SHA256)

	p.app_state = p.AppState.AVG
	var first := _counts(false)
	var vm := p.engine.vm
	var entry_pc := vm.pc
	p._step_vm_until_pause()
	_check(p.app_state == p.AppState.OPENING and vm.waiting_media == vm.Media.OPENING and vm.pc == entry_pc + 2
		and p.opening_elapsed == 0.0 and _counts(false) - first == Vector3i.ONE
		and p.framebuffer.surface.image.get_pixel(320, 240).r8 == 8,
		"0x79 immediately presents the first Hy tick without consuming time")
	_observe("logo_start")
	_sample_logo(0.0, 8, 0)
	_sample_logo(1.0 / 128.0, 8, 0)
	_sample_logo(7.0 / 128.0, 15, 1)
	_sample_logo(1.0 / 8192.0, 15, 0)
	_sample_logo(0.0625 - 1.0 / 8192.0, 31, 1)
	_sample_logo(0.375, 127, 1)
	_sample_logo(0.5, 255, 1)
	for _i in 64:
		_sample_logo(0.03125, 255, 0)
	_sample_logo(0.0, 255, 0)
	_sample_logo(0.25, 191, 1)
	_sample_logo(0.25, 127, 1)
	_sample_logo(0.25, 63, 1)
	_sample_logo(0.125, 31, 1)
	_sample_logo(0.0625, 15, 1)
	first = _counts(true)
	p._process(0.0625)
	var t := _painter.ending_timeline
	_check(p.opening_elapsed == 4.0 and p.opening_stop == p.OpeningStop.LOGO_DEADLINE
		and p.opening_dispatch_owner_matched and p.opening_frames_decoded == 0
		and p.app_state == p.AppState.ENDING and vm.waiting_media == vm.Media.ENDING
		and vm.pc == entry_pc + 10 and p.ending_elapsed == 0.0 and p.ending_id == 2
		and _counts(true) - first == Vector3i.ONE and p.audio_mgr.bgm_player.playing
		and p.audio_mgr.last_bgm_path.get_file() == "Track28.bgm", "logo deadline resumes 0x7A and submits credits with real audio")
	_observe("end_start")
	if p.app_state != p.AppState.ENDING:
		p.free()
		return _failures

	for i in 4:
		_sample_credits(Tick * 0.25, t.STEP_INIT, int(i == 3), int(i == 3))
	_sample_credits(0.0, t.STEP_INIT, 1, 0)
	first = _counts(true)
	_send(InputEventMouseMotion.new())
	_check(_counts(true) - first == Vector3i.ONE and t.step_tick == 1, "existing mouse-motion redraw is still an independent delivery")
	_observe("end_hover")
	_mouse(MOUSE_BUTTON_WHEEL_DOWN)
	_check(p.app_state == p.AppState.ENDING and vm.pc == entry_pc + 10, "wheel cannot dismiss active credits")
	_sample_credits(Tick * (t.intro_ticks - 2), t.STEP_INIT, t.intro_ticks - 1, 1)
	_sample_credits(Tick * 0.5, t.STEP_INIT, t.intro_ticks - 1, 0)
	_sample_credits(Tick * 0.5, t.STEP_CREDITS_ROLL, 0, 1)
	_sample_credits(Tick, t.STEP_CREDITS_ROLL, 1, 1)
	_sample_credits(Tick * (t.SCROLL_TICKS_MAX - 1), t.STEP_CREDITS_ROLL, t.SCROLL_TICKS_MAX, 1)
	_check(p.framebuffer.surface.image.get_pixel(320, 240) == Color.WHITE, "real final logo field is now visible")
	_sample_credits(Tick * (t.STEP1_END_TICK - t.SCROLL_TICKS_MAX), t.STEP_CREDITS_ROLL, t.STEP1_END_TICK, 1)
	_sample_credits(Tick, t.STEP_CLOSING_HOLD, 0, 1)
	_sample_credits(Tick, t.STEP_CLOSING_HOLD, 1, 1)
	_check(p.framebuffer.surface.image.get_pixel(320, 240).r8 in range(245, 250), "first closing step visibly dims the logo")
	_sample_credits(Tick * 0.75, t.STEP_CLOSING_HOLD, 1, 0)
	_sample_credits(Tick * 0.25, t.STEP_CLOSING_HOLD, 2, 1)
	_sample_credits(Tick * 29, t.STEP_CLOSING_HOLD, 31, 1)
	_check(p.framebuffer.surface.image.get_pixel(320, 240).r8 in range(6, 10), "last visible closing step is not suppressed")
	_sample_credits(Tick * 0.5, t.STEP_CLOSING_HOLD, 31, 0)
	var count := _painter.credits_count
	p._process(Tick * 0.5)
	_check(t.is_finished and t.step_index == t.STEP_DONE and _painter.credits_count == count
		and p.app_state == p.AppState.AVG and vm.waiting_click and vm.pc == entry_pc + 12 and not p.audio_mgr.bgm_player.playing,
		"ending closure resumes once without an extra closing frame or audio")
	_observe("end_terminal")

	p.start_opening()
	first = _counts(false)
	_send(InputEventMouseMotion.new())
	_check(_counts(false) == first, "opening mouse motion does not transfer ownership")
	_key(KEY_ESCAPE)
	_check(p.app_state == p.AppState.TITLE and p.opening_stop == p.OpeningStop.KEY_DISMISS, "opening keyboard dismissal")
	p.start_opening()
	_mouse(MOUSE_BUTTON_LEFT)
	_check(p.app_state == p.AppState.TITLE and p.opening_stop == p.OpeningStop.MOUSE_DISMISS, "opening mouse dismissal")
	p.start_ending(2)
	_key(KEY_ENTER)
	_check(p.app_state == p.AppState.TITLE and not p.audio_mgr.bgm_player.playing, "ending keyboard dismissal")
	p.start_ending(2)
	_mouse(MOUSE_BUTTON_LEFT)
	_check(p.app_state == p.AppState.TITLE and not p.audio_mgr.bgm_player.playing, "ending mouse dismissal")
	_observe("input_terminal")

	if p.boot_game(area.get_current_dir().path_join("missing")) == OK:
		p.start_opening()
		first = _counts(false)
		p._process(0.0)
		_check(_counts(false) - first == Vector3i.ONE and p.framebuffer.surface.image.get_pixel(320, 240) == Color.BLACK,
			"missing logo still attempts its existing redraw and asset lookup")
	else:
		_check(false, "missing-logo control fixture boot")
	_observe("missing")

	print("Hy media paint trace=", _clock_digest.finish().hex_encode(),
		" logo deliveries=", _logo_deliveries, " counts=", _logo,
		" credits deliveries=", _closing_deliveries, " counts=", _closing)
	_check(_section_mismatches == 0 and _logo == Vector3i(9, 9, 9) and _closing == Vector3i(10, 10, 10),
		"unchanged media delivers no CPU/texture work, mismatches=%d" % _section_mismatches)
	p.audio_mgr.stop_all()
	p.free()
	await tree.create_timer(0.12).timeout
	return _failures
