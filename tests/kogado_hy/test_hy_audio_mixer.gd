extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
## AudioEffectCapture observes the real Godot mix, not playback calls or stream
## metadata. The four independent fixture tones are generated at the mixer rate.
## This tests the headless software mixer, not sound hardware or latency.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const LauncherFixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const VOICE_PCT := 75
const SE_PCT := 65
const BGM_PCT := 80
const SPAN := 4096
const BINS := [43, 79, 137, 211] # Title, script BGM, voice, script SE.
const QUIET := 0.002
const FULL := 0.28 # Three simultaneous fixtures stay below full-scale.
var _failures := 0
var _observations := 0
var _capture := AudioEffectCapture.new()


class LegacyVoiceReads extends RefCounted:
	var native_codec: Object
	var legacy_calls := 0
	func hypack_read_entry(path: String, name: String) -> PackedByteArray:
		legacy_calls += 1
		return native_codec.call("hypack_read_entry", path, name)


class SingleVoiceRead extends LegacyVoiceReads:
	var combined_calls := 0
	func hypack_read_first_nonempty(path: String, first: String, second: String) -> PackedByteArray:
		combined_calls += 1
		return native_codec.call("hypack_read_first_nonempty", path, first, second)


func _initialize() -> void:
	call_deferred("_run")


func _sha256(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	return hash.finish().hex_encode()


func _check(ok: bool, label: String) -> void:
	if not ok:
		printerr("[FAIL] ", label)
		_failures += 1


func _write(path: String, data: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_check(false, "cannot write temporary fixture " + path.get_file())
		return
	f.store_buffer(data)
	f.close()


func _tone(bin: int, cycles: int) -> PackedByteArray:
	var period := PackedByteArray()
	period.resize(SPAN * 2)
	for i in range(SPAN):
		period.encode_s16(i * 2, roundi(FULL * 32768.0 * sin(TAU * bin * i / SPAN)))
	var pcm := PackedByteArray()
	for _cycle in range(cycles):
		pcm.append_array(period)
	var rate := roundi(AudioServer.get_mix_rate())
	var wav := "524946460000000057415645666d742010000000010001000000000000000000020010006461746100000000".hex_decode()
	wav.encode_u32(4, pcm.size() + 36)
	wav.encode_u32(24, rate)
	wav.encode_u32(28, rate * 2)
	wav.encode_u32(40, pcm.size())
	wav.append_array(pcm)
	return wav


func _voice_pak(file: String, wav: PackedByteArray) -> void:
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		_check(false, "cannot write temporary native-format voice pack")
		return
	f.store_string("HyPack")
	f.store_16(3)
	f.store_32(wav.size())
	f.store_32(1)
	f.store_buffer(wav)
	# The native fixture deliberately needs the qualified fallback.
	var rec := "001005.wav".to_ascii_buffer()
	rec.resize(48)
	rec.encode_u32(28, wav.size())
	rec.encode_u32(32, wav.size())
	rec[36] = 0 # Stored uncompressed; no CRC field for this generated input.
	f.store_buffer(rec)
	f.store_16(0)
	f.close()


func _script() -> PackedByteArray:
	# WAIT; click starts script BGM, Voice 1005 and SE 45; next click
	# silences voice through its authored 0x4c gain and stops the SE.
	# The final click stops only the script BGM. No event is emitted by the test.
	var ops := PackedByteArray([
		0x49, 0,
		0x01, 0, BGM_PCT, 0, 0, 0, 0x50, 0,
		0x01, 0, VOICE_PCT, 0, 0, 0, 0x4c, 0,
		0x01, 0, SE_PCT, 0, 0, 0, 0x56, 0,
		0x01, 0, 3, 0, 0, 0, 0x01, 0, 0, 0, 0, 0, 0x4e, 0,
		0x01, 0, 0xed, 3, 0, 0, 0x4b, 0,
		0x01, 0, 45, 0, 0, 0, 0x54, 0, 0x49, 0,
		0x01, 0, 0, 0, 0, 0, 0x4c, 0, 0x55, 0, 0x49, 0,
		0x01, 0, 0, 0, 0, 0, 0x4f, 0, 0x49, 0,
	])
	var data := PackedByteArray()
	data.resize(66)
	data.encode_u32(0, 0x31305253) # SR01
	data.encode_u32(8, 1)
	data.encode_u32(12, 0x13579bdf)
	data.encode_u32(28, 52)
	data.encode_u32(32, 14 + ops.size())
	data.encode_u32(36, 1)
	data.encode_u32(52, 14 + ops.size())
	data.encode_u16(56, 2)
	data.encode_u32(60, ops.size())
	data[64] = 65
	data.append_array(ops)
	return data


func _fixtures() -> DirAccess:
	var work := DirAccess.create_temp("urgal-mixer-fixture")
	if work == null:
		_check(false, "fixture directory")
		return null
	var base := work.get_current_dir()
	for folder in ["BGM", "Voice"]:
		_check(work.make_dir(folder) == OK, "fixture subdirectory " + folder)
	_write(base.path_join("BGM/Track14.bgm"), _tone(BINS[0], 1))
	_write(base.path_join("BGM/Track03.bgm"), _tone(BINS[1], 1))
	_voice_pak(base.path_join("Voice/srev001.PAK"), _tone(BINS[2], 128))
	LauncherFixture._write_pack(base.path_join("EvSE.pak"), "srse045", _tone(BINS[3], 128))
	LauncherFixture._write_pack(base.path_join("Script.pak"), "a01", _script())
	var tiles := UrgalSurface.new(18, 36, Color.ORANGE).image
	tiles.fill_rect(Rect2i(0, 12, 18, 12), Color.GREEN)
	tiles.fill_rect(Rect2i(0, 24, 18, 12), Color.CYAN)
	var art := {"FixtureBackground": UrgalSurface.new(200, 100, Color.CORNFLOWER_BLUE).image.save_png_to_buffer(),
		"FixtureButton": tiles.save_png_to_buffer(), "ExitYes": tiles.save_png_to_buffer(), "ExitNo": tiles.save_png_to_buffer(),
		"ExitFrame": UrgalSurface.new(208, 108, Color.WHITE).image.save_png_to_buffer(),
		"Wait": UrgalSurface.new(240, 352, Color.WHITE).image.save_png_to_buffer(),
		"CfgBack": UrgalSurface.new(640, 480, Color.DARK_BLUE).image.save_png_to_buffer(),
		"CfgParts": UrgalSurface.new(552, 224, Color.WHITE).image.save_png_to_buffer(),
		"SysSEClick06.adp": _tone(BINS[3], 16)}
	var menu := UrgalSurface.new(180, 120, Color.LIGHT_STEEL_BLUE).image.save_png_to_buffer()
	for i in Forms.Menu.ACTIONS.size():
		art["Menu%02d" % (i + 1)] = menu
	LauncherFixture._write_pack_entries(base.path_join("SR.pak"), art)
	var title := Forms.with_title_modals(HyDfmLoader.parse_tpf0_bytes(TitleFixture.form_bytes()))
	_write(base.path_join("FixtureRuntime.exe"), TitleFixture.serialize(title)
		+ TitleFixture.serialize(Forms.subwin()) + TitleFixture.serialize(Forms.config()))
	_write(base.path_join("SR.ini"), "[SR]\nVolumeBGM=100\nVolumeVoice=100\nVolumeSE=100\n".to_ascii_buffer())
	return work


func _player(base: String) -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		_check(false, "attach real viewport")
		p.free()
		return null
	p.set_process(false)
	p.audio_mgr.set_process(false) # Advance gain/transition ticks at deterministic boundaries.
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2(23, 19)
	p.framebuffer.size = Vector2(901, 687)
	if p.boot_game(base) != OK or not p.is_title_boot_ready():
		_check(false, "boot actual generated HyPack and DFM files")
		p.free()
		return null

	return p


func _mouse(p: KogadoHyMainPlayer, at: Vector2, down: bool, canceled := false) -> void:
	var e := InputEventMouseButton.new()
	var rect := p.framebuffer.get_global_rect()
	var scale := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	_check(scale > 0.0, "nonempty actual viewport")
	e.position = rect.get_center() + (at + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.canceled = canceled
	root.push_input(e, true)


func _click(p: KogadoHyMainPlayer, at: Vector2i) -> void:
	_mouse(p, Vector2(at), true)
	_mouse(p, Vector2(at), false)


func _title_control(p: KogadoHyMainPlayer, name: String, modal := "") -> Vector2i:
	var rect := p.surface_renderer.title_rect(name, modal)
	_check(rect.has_area(), "drawable title control: " + name)
	return rect.get_center()


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e, true)


func _frames() -> PackedVector2Array:
	_capture.clear_buffer()
	var discarded := _capture.get_discarded_frames()
	var deadline := Time.get_ticks_msec() + 2500 # Only a watchdog, never a performance assertion.
	while not _capture.can_get_buffer(SPAN * 2) and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	if not _capture.can_get_buffer(SPAN * 2):
		return PackedVector2Array()
	var samples := _capture.get_buffer(SPAN * 2)
	if _capture.get_discarded_frames() != discarded:
		return PackedVector2Array()
	# Discard one full probe window to avoid judging gain-update/stop ramp edges.
	return samples.slice(SPAN)


func _spectrum(frames: PackedVector2Array) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	for bin: int in BINS:
		var s := 0.0
		var c := 0.0
		for i in range(frames.size()):
			var y := (frames[i].x + frames[i].y) * 0.5
			var phase := TAU * bin * i / SPAN
			s += y * sin(phase)
			c += y * cos(phase)
		result.append(2.0 * sqrt(s * s + c * c) / SPAN)
	var peak := 0.0
	for frame in frames:
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	result.append(peak)
	return result


func _matches(spectrum: PackedFloat32Array, expected: Array, strict := false) -> bool:
	for i in range(expected.size()):
		var target: float = expected[i]
		var tolerance := QUIET if target == 0.0 else (maxf(0.0002, target * 0.02) if strict
			else maxf(QUIET, target * 0.2))
		if not is_finite(spectrum[i]) or absf(spectrum[i] - target) > tolerance:
			return false
	return not expected.all(func(x): return x == 0.0) or spectrum[4] <= QUIET


func _probe(label: String, expected: Array, strict := false) -> PackedFloat32Array:
	var frames := await _frames()
	if frames.size() != SPAN:
		_check(false, label + ": mixer did not deliver a fresh PCM window")
		return PackedFloat32Array()
	_observations += 1
	var values := _spectrum(frames)
	_check(_matches(values, expected, strict), "%s: mixed PCM %s, expected %s" % [label, values, expected])
	return values


func _reject_probe(label: String, expected: Array, corrupted: Array) -> void:
	var frames := await _frames()
	if frames.size() != SPAN:
		_check(false, label + ": mixer did not deliver a fresh PCM window")
		return
	_observations += 1
	var values := _spectrum(frames)
	_check(not _matches(values, expected) and _matches(values, corrupted),
		"%s: missing-source mutation escaped sample oracle: %s" % [label, values])


static func _story_expected(masters: Array) -> Array:
	# The authored script percentages above independently set the target:
	# native BGM attenuation is 0.4 dB per point, voice and SE are linear.
	var bgm := int(float(masters[0]) * BGM_PCT / 100.0)
	return [0.0, 0.0 if bgm == 0 else FULL * pow(10.0, (bgm - 100) / 50.0),
		FULL * VOICE_PCT * int(masters[1]) / 10000.0, FULL * SE_PCT * int(masters[2]) / 10000.0]


func _story_config(p: KogadoHyMainPlayer) -> bool:
	_key(KEY_ESCAPE)
	Isolation.deliver_menu_phases(p)
	for row: Dictionary in p.system_ui_renderer.menu_win.get_paint_rows():
		if row.id == "config" and row.interactive:
			_click(p, row.rect.get_center())
			Isolation.deliver_menu_phases(p)
			return p.app_state == p.AppState.CONFIG_MENU and p.sys_return_state == p.AppState.AVG \
				and p.system_ui_renderer.config_layout.uses_authored_form
	return false


func _story_rail(p: KogadoHyMainPlayer, id: String, value: int) -> void:
	var layout := p.system_ui_renderer.config_layout
	var rail := layout.rect(id)
	var point := rail.get_center()
	if value in [0, 100]:
		point.x = rail.position.x if value == 0 else rail.end.x - 1
	if not rail.has_area() or layout.hit_test(point) != {"type": "slider_set", "id": id, "value": value}:
		_check(false, "fresh Story Config rail unavailable: " + id)
		return
	_click(p, point)
	_check(p.config_state.get_slider_value(id) == value and not layout.has_capture(), "real Config rail gesture: " + id)


static func _playing_story(p: KogadoHyMainPlayer) -> Array:
	var audio := p.audio_mgr
	var result := []
	for stream: AudioStreamPlayer in [audio.bgm_player, audio.voice_player, audio.se_player]:
		var playback := stream.get_stream_playback()
		if not stream.playing or playback == null:
			return []
		result.append(playback)
	return result


func _story_master_mix(p: KogadoHyMainPlayer) -> void:
	var vm := p.engine.vm
	var epoch := vm.click_wait_epoch
	var playing := _playing_story(p)
	if playing.size() != 3 or not _story_config(p):
		_check(false, "actual Story MenuWin must offer Config while all three sources play")
		return
	var ids := ["bgm_vol", "voice_vol", "se_vol"]
	var levels := [100, 100, 100]
	for step in [[1, 50], [2, 50], [2, 0], [0, 50]]:
		levels[step[0]] = step[1]
		_story_rail(p, ids[step[0]], step[1])
		p.audio_mgr._process(2.0) # Settle the actual native BGM ramp before judging PCM.
		var outcome := await _probe("Story Config only changes selected " + ids[step[0]], _story_expected(levels), true)
		_check(p.app_state == p.AppState.CONFIG_MENU and _playing_story(p) == playing \
			and vm.waiting_click and p.engine.vm == vm and vm.click_wait_epoch == epoch,
			"Each setting preserves the other sources, live transports, and authored wait")
		print("Hy Story Config real mix ", ids[step[0]], " ", levels, " amplitudes=", outcome)
	_key(KEY_ESCAPE)
	var persisted := HyConfigState.new()
	_check(p.app_state == p.AppState.AVG and persisted.load_from_sandbox(p.saves)
		and [persisted.bgm_vol, persisted.voice_vol, persisted.se_vol] == levels,
		"Real Config closes into the same Story and persists all three independent masters")
	if not _story_config(p):
		_check(false, "same authored Story wait can rediscover Config")
		return
	for id: String in ids:
		_story_rail(p, id, 100)
	_key(KEY_ESCAPE)
	p.audio_mgr._process(2.0)
	await _probe("restored masters retain the running authored script gains", _story_expected([100, 100, 100]), true)
	_check(_playing_story(p) == playing and p.engine.vm == vm and vm.click_wait_epoch == epoch
		and p.app_state == p.AppState.AVG and vm.waiting_click, "return does not replace the sources or advance the story")


func _run() -> void:
	var work := _fixtures()
	var p := _player(work.get_current_dir()) if work != null else null
	if p == null or p.engine.codec == null:
		_check(false, "actual HyPack extension must be available")
		if p != null:
			p.free()
		quit(1)
		return
	var count := AudioServer.get_bus_effect_count(0)
	_capture.buffer_length = 0.5
	AudioServer.add_bus_effect(0, _capture)
	var a := p.audio_mgr
	var initial := a.bgm_player
	var initial_stream := initial.stream as AudioStreamWAV
	_check(initial_stream != null and initial_stream.loop_mode == AudioStreamWAV.LOOP_FORWARD
		and initial_stream.loop_end == SPAN, "authored short Title loop, not a one-shot")
	var title_pixels := p.framebuffer.surface.image.get_data()
	var title_db := initial.volume_db
	if OS.get_cmdline_user_args().has("mute-title"):
		# Deliberate negative. Does not affect routing, playback flags, or presentation.
		initial.volume_db = -100.0
	await _probe("Title starts audible and loops across more than one period", [FULL, 0.0, 0.0, 0.0])
	initial.volume_db = -100.0
	await _reject_probe("negative: visually identical playing Title is muted", [FULL, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0])
	_check(initial.playing and p.framebuffer.surface.image.get_data() == title_pixels,
		"muted Title has unchanged presentation and playback flag")
	initial.volume_db = title_db

	var option := _title_control(p, "config")
	var start := _title_control(p, "start")
	_mouse(p, Vector2(option), true)
	_mouse(p, Vector2(start), false)
	_check(p.app_state == p.AppState.TITLE, "cross-target release leaves UI unchanged")
	await _probe("cancel contains only the retained title tone", [FULL, 0.0, 0.0, 0.0])
	_click(p, option)
	_check(p.app_state == p.AppState.CONFIG_MENU and a.bgm_player == initial
		and initial.stream == initial_stream, "actual Option gesture retains playback")
	var rail := p.system_ui_renderer.config_layout.rect("bgm_vol")
	_click(p, rail.get_center())
	_check(p.config_state.bgm_vol >= 49 and p.config_state.bgm_vol <= 51, "actual slider reaches middle")
	a._process(1.0)
	var middle := FULL * db_to_linear((p.config_state.bgm_vol - 100) * 0.4)
	await _probe("settings alter the same mixed tone instead of replaying or muting", [middle, 0.0, 0.0, 0.0])
	_click(p, Vector2i(rail.end.x - 1, rail.get_center().y))
	_check(p.config_state.bgm_vol == 100, "actual slider reaches end: %d" % p.config_state.bgm_vol)
	a._process(1.0)
	_key(KEY_ESCAPE)
	_check(p.app_state == p.AppState.TITLE and a.bgm_player == initial
		and initial.stream == initial_stream, "back retains the scaled Title stream")
	await _probe("back has no spurious script/voice/SE tone", [FULL, 0.0, 0.0, 0.0])

	var running := initial.get_stream_playback()
	_click(p, option)
	_click(p, Vector2i(rail.position.x, rail.get_center().y))
	_check(p.app_state == p.AppState.CONFIG_MENU and p.config_state.bgm_vol == 0,
		"actual BGM rail reaches mute")
	a._process(2.0)
	_check(running != null and initial.playing and initial.get_stream_playback() == running,
		"mute does not stop or replace the playing Title instance")
	var return_button := p.system_ui_renderer.config_layout.rect("cfg_exit")
	_check(return_button.has_area(), "Config Return button is available")
	_click(p, return_button.get_center())
	_check(p.app_state == p.AppState.TITLE, "actual Config Return closes while BGM is muted")
	# Bin 3 is the generated system click here; the script SE is not active until Start.
	await _probe("Config Return remains audible while only Title BGM is muted", [0.0, 0.0, 0.0, FULL])
	a.ui_se_player.stop() # Finish the deliberately long observation tone before the next probe.

	_click(p, option)
	_click(p, Vector2i(rail.end.x - 1, rail.get_center().y))
	_check(p.app_state == p.AppState.CONFIG_MENU and p.config_state.bgm_vol == 100,
		"actual BGM rail restores full volume")
	a._process(2.0)
	_key(KEY_ESCAPE)
	await _probe("unmuting restores Title without a spurious system click", [FULL, 0.0, 0.0, 0.0])
	_check(p.app_state == p.AppState.TITLE and a.bgm_player == initial and initial.stream == initial_stream
		and initial.playing and initial.get_stream_playback() == running,
		"unmute and return retain the same Title playback, not merely the same decoded buffer")

	_click(p, _title_control(p, "start"))
	_check(p.app_state == p.AppState.TITLE_ENTRY and a._fading_bgm == initial
		and not a.bgm_player.playing, "actual Start owns Wait page and the outgoing player")
	a._process(25.0 / 30.0)
	await _probe("Title fading tail remains audible but reduced", [FULL * 0.1, 0.0, 0.0, 0.0])
	a._process(1.0)
	_check(Isolation.advance_title_entry(p) and p.engine.vm.waiting_click, "Start enters authored script WAIT")
	await _probe("old Title leaves no PCM after its fade", [0.0, 0.0, 0.0, 0.0])

	var old_codec := a.codec
	var legacy := OS.get_cmdline_user_args().has("legacy-voice-read")
	var meter: LegacyVoiceReads = LegacyVoiceReads.new() if legacy else SingleVoiceRead.new()
	meter.native_codec = old_codec
	_check(legacy or old_codec.has_method("hypack_read_first_nonempty"), "native combined entry available")
	if legacy or old_codec.has_method("hypack_read_first_nonempty"):
		a.codec = meter
	_key(KEY_SPACE)
	a.codec = old_codec
	_check(meter.legacy_calls == (2 if legacy else 0) and (legacy or (meter as SingleVoiceRead).combined_calls == 1),
		"legacy fallback uses two old calls; combined uses one and no retry")
	_check(p.engine.vm.waiting_click and a.last_voice_id == 1005 and a.last_se_id == 45,
		"actual advance dispatched both synthetic native-format assets (pc=%d, voice=%d, se=%d)" % [p.engine.vm.pc, a.last_voice_id, a.last_se_id])
	var talking_pixels := p.framebuffer.surface.image.get_data()
	var voice_wav := a.voice_player.stream as AudioStreamWAV
	if voice_wav != null:
		print("Hy voice fixture: pc=%d wait=%d pcm=%s rate=%d format=%d stereo=%d rgba=%s" % [
			p.engine.vm.pc, int(p.engine.vm.waiting_click), _sha256(voice_wav.data), voice_wav.mix_rate,
			voice_wav.format, int(voice_wav.stereo), _sha256(talking_pixels)])
	var voice_bus := a.voice_player.bus
	AudioServer.add_bus()
	var muted := AudioServer.bus_count - 1
	AudioServer.set_bus_name(muted, "TestMutedVoice")
	AudioServer.set_bus_mute(muted, true)
	if OS.get_cmdline_user_args().has("wrong-voice-bus"):
		a.voice_player.bus = "TestMutedVoice"
	var story := _story_expected([100, 100, 100])
	await _probe("actual mix contains independent script BGM, packed voice and SE", story)
	a.voice_player.bus = "TestMutedVoice"
	await _reject_probe("negative: wrong bus loses only voice", story, _story_expected([100, 0, 100]))
	_check(a.voice_player.playing and p.framebuffer.surface.image.get_data() == talking_pixels,
		"wrong-bus mutation did not replace visual state or stop playback")
	a.voice_player.bus = voice_bus
	AudioServer.remove_bus(muted)
	await _story_master_mix(p)
	_key(KEY_SPACE)
	await _probe("script voice mute and SE stop leave BGM exactly intact", _story_expected([100, 0, 0]))
	_key(KEY_SPACE)
	await _probe("script stop leaves no old samples", [0.0, 0.0, 0.0, 0.0])

	p.enter_title()
	await _probe("Title re-entry restarts only its tone", [FULL, 0.0, 0.0, 0.0])
	_click(p, _title_control(p, "exit"))
	_check(p.title_modal == "exit", "actual exit modal")
	_click(p, _title_control(p, "no", "exit"))
	await _probe("canceled exit leaves Title audible", [FULL, 0.0, 0.0, 0.0])
	_click(p, _title_control(p, "exit"))
	_click(p, _title_control(p, "yes", "exit"))
	await _probe("confirmed Exit cuts every audible Title sample", [0.0, 0.0, 0.0, 0.0])

	p.engine.game_dir = work.get_current_dir().path_join("not-present")
	p.enter_title()
	_check(p.app_state == p.AppState.TITLE and p.framebuffer.surface.image.get_data() == title_pixels,
		"missing Title file still presents the same Title")
	await _probe("missing file never leaks stale playback", [0.0, 0.0, 0.0, 0.0])
	AudioServer.remove_bus_effect(0, count)
	p.free()
	await create_timer(0.15).timeout # Allow the mixer to retire stopped streams.
	print("Hy mixed audio: observations=", _observations, " samples_per_observation=", SPAN, " failures=", _failures)
	quit(0 if _failures == 0 and _observations == 22 else 1)
