extends SceneTree
## AudioEffectCapture observes the real Godot mix, not playback calls or stream
## metadata. The four independent fixture tones are generated at the mixer rate.
## This tests the headless software mixer, not sound hardware or latency.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const SPAN := 4096
const BINS := [43, 79, 137, 211] # Title, script BGM, voice, script SE.
const QUIET := 0.002
const FULL := 0.28 # Three simultaneous fixtures stay below full-scale.
var _failures := 0
var _observations := 0
var _capture := AudioEffectCapture.new()

class Art extends RefCounted:
	func has_entry(id: String) -> bool:
		return id in ["FixtureBackground", "FixtureButton", "ExitYes", "ExitNo", "Wait", "CfgParts"]

	func read_entry(id: String) -> PackedByteArray:
		match id:
			"FixtureBackground":
				return UrgalSurface.new(200, 100, Color.CORNFLOWER_BLUE).image.save_png_to_buffer()
			"FixtureButton", "ExitYes", "ExitNo":
				var tiles := UrgalSurface.new(18, 36, Color.ORANGE).image
				tiles.fill_rect(Rect2i(0, 12, 18, 12), Color.GREEN)
				tiles.fill_rect(Rect2i(0, 24, 18, 12), Color.CYAN)
				return tiles.save_png_to_buffer()
			"Wait":
				return UrgalSurface.new(240, 352, Color.WHITE).image.save_png_to_buffer()
			"CfgParts":
				return UrgalSurface.new(552, 224, Color.WHITE).image.save_png_to_buffer()
		return PackedByteArray()


func _initialize() -> void:
	call_deferred("_run")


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
	var rec := "001005".to_ascii_buffer()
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
	for folder in ["BGM", "Script", "Voice", "EvSE"]:
		_check(work.make_dir(folder) == OK, "fixture subdirectory " + folder)
	_write(base.path_join("BGM/Track14.bgm"), _tone(BINS[0], 1))
	_write(base.path_join("BGM/Track03.bgm"), _tone(BINS[1], 1))
	_voice_pak(base.path_join("Voice/srev001.PAK"), _tone(BINS[2], 32))
	_write(base.path_join("EvSE/srse045"), _tone(BINS[3], 32))
	_write(base.path_join("Script/a01"), _script())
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
	p.engine.game_dir = base
	p.engine.profile = SrTitleProfile.new()
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	p.audio_mgr.configure(p.engine.codec, p.vfs, p.engine.profile)
	p._connect_vm_signals()
	p.vfs.mount_provider("SR", Art.new())
	p.vfs.mount_directory("EvSE", base.path_join("EvSE"))
	p.vfs.mount_directory("Script", base.path_join("Script"))
	p.surface_renderer.set_title_form(HyDfmLoader.parse_tpf0_bytes(TitleFixture.form_bytes()))
	p.config_state.bgm_vol = 100
	p.apply_config()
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
	var deadline := Time.get_ticks_msec() + 2500 # Only a watchdog, never a performance assertion.
	while not _capture.can_get_buffer(SPAN * 2) and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	if not _capture.can_get_buffer(SPAN * 2):
		return PackedVector2Array()
	# Discard one full probe window to avoid judging gain-update/stop ramp edges.
	return _capture.get_buffer(SPAN * 2).slice(SPAN)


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


func _matches(spectrum: PackedFloat32Array, expected: Array) -> bool:
	for i in range(expected.size()):
		var target: float = expected[i]
		var tolerance := QUIET if target == 0.0 else maxf(QUIET, target * 0.2)
		if absf(spectrum[i] - target) > tolerance:
			return false
	return not expected.all(func(x): return x == 0.0) or spectrum[4] <= QUIET


func _probe(label: String, expected: Array) -> void:
	var frames := await _frames()
	if frames.size() != SPAN:
		_check(false, label + ": mixer did not deliver a fresh PCM window")
		return
	_observations += 1
	var values := _spectrum(frames)
	_check(_matches(values, expected), "%s: mixed PCM %s, expected %s" % [label, values, expected])


func _reject_probe(label: String, expected: Array, corrupted: Array) -> void:
	var frames := await _frames()
	if frames.size() != SPAN:
		_check(false, label + ": mixer did not deliver a fresh PCM window")
		return
	_observations += 1
	var values := _spectrum(frames)
	_check(not _matches(values, expected) and _matches(values, corrupted),
		"%s: missing-source mutation escaped sample oracle: %s" % [label, values])


# Hold only the speculative provider. A blocking join on early input or
# teardown would deadlock; synchronous reads still use the real fixture.
class VoiceProvider extends RefCounted:
	var native: Object = ClassDB.instantiate("UrgalHyCodec")
	var gate: Semaphore
	var fail := false
	var reads := 0

	func hypack_read_entry_bounded(path: String, entry: String, cap: int) -> PackedByteArray:
		if gate != null:
			gate.wait()
		if fail or cap != 4 * 1024 * 1024:
			return PackedByteArray()
		return native.call("hypack_read_entry_bounded", path, entry, cap)

	func hypack_read_entry(path: String, entry: String) -> PackedByteArray:
		reads += 1
		return native.call("hypack_read_entry", path, entry)


func _wait_ticket(ticket: HyAudioManager.VoiceTicket) -> void:
	for i in range(180):
		if ticket == null or ticket.done:
			break
		await process_frame
	_check(ticket != null and ticket.done, "worker settled without playback or a synchronous join")


func _voice_prefetch(base: String) -> void:
	var p := _player(base)
	var vm := p.engine.vm
	var a := p.audio_mgr
	var provider := VoiceProvider.new()
	provider.gate = Semaphore.new()
	a.configure(provider, p.vfs, p.engine.profile)
	p.app_state = p.AppState.AVG
	vm.script_id = 1
	vm.date_month = 11
	vm.date_day = 27
	vm.novel_mode = true
	vm.message_visible = true
	vm.strings = PackedStringArray(["", "A", "B"])
	# TEXT; WAIT_CLICK; newline x2; PUSH 1005; VOICE_PLAY; TEXT; WAIT_CLICK.
	vm.code = PackedByteArray([1,0,1,0,0,0,0x40,0,0x49,0,0x41,0,0x41,0,1,0,0xed,3,0,0,0x4b,0,1,0,2,0,0,0,0x40,0,0x49,0])
	vm.pending_voice_pair = Vector2i(3, 5)
	p._step_vm_until_pause()
	var ticket := a._voice_ticket
	_check(vm.pc == 8 and vm.next_wait_voice() == 1005 and ticket != null, "novel reveal warms literal voice")
	vm.functions.append({"entry_pc":0, "end_pc":21})
	_check(vm.next_wait_voice() == 0, "lookahead cannot read the next function")
	vm.functions.clear()
	for op in [0x48, 0x4a, 0x01]:
		vm.code[10] = op
		_check(vm.next_wait_voice() == 0, "no speculative timer, override or stack execution")
	vm.code[10] = 0x41
	p._process(1.0)
	_check(vm.waiting_click and vm.pc == 10 and p.save_slot(0) == OK, "pending voice permits a checkpoint")
	var before := p.saves.read_bytes("SR00.sav")
	provider.gate.post()
	await _wait_ticket(ticket)
	provider.gate = null
	_check(not before.is_empty() and p.save_slot(0) == OK and before == p.saves.read_bytes("SR00.sav"), "prepared bytes never enter saves")
	_check(not a.voice_player.playing and vm.pending_voice_pair == Vector2i(3, 5), "silent until VOICE_PLAY")
	_click(p, Vector2i(320, 240))
	_check(vm.pc == 30 and vm.revealing_text and vm.message_buffer == "A\n\nB", "click enters the next reveal, not the next wait")
	_check(provider.reads == 0 and a.voice_player.playing and a.voice_player.stream.data == _tone(BINS[2], 32).slice(44), "ready voice is identical without a second read")
	_check(vm.pending_voice_pair == Vector2i.ZERO and a.voice_placement.raw == Vector2i(3, 5), "placement committed only on playback")
	a.stop_voice()
	provider.gate = Semaphore.new()
	a.prepare_voice(1005, base, 1)
	ticket = a._voice_ticket
	a.prepare_voice(1006, base, 1)
	_check(a._voice_ticket == ticket and a.play_voice_id(1005, base) != null and provider.reads == 1, "one slot; early tap falls back immediately")
	a.stop_voice()
	provider.gate.post()
	await _wait_ticket(ticket)
	provider.gate = null
	_check(not a.voice_player.playing and ticket != null and ticket.wav == null, "late completion discarded")
	provider.fail = true
	a.prepare_voice(1005, base, 1)
	await _wait_ticket(a._voice_ticket)
	_check(a.play_voice_id(1005, base) != null and provider.reads == 2, "failed bounded read retries normally")
	a.stop_voice()
	provider.fail = false
	a.prepare_voice(1005, base, 1)
	await _wait_ticket(a._voice_ticket)
	_check(a.play_voice_id(1006, base) == null and not a.voice_player.playing, "neighboring entry cannot consume a ticket")
	a.prepare_voice(1005, base, 1)
	await _wait_ticket(a._voice_ticket)
	p.avg_skip_mode = true
	p._on_vm_audio("VOICE_PLAY", [1005, Vector2i.ZERO])
	_check(a._voice_ticket == null and not a.voice_player.playing, "ordinary skip drops prepared voice")
	vm.dispatch_override = true
	p._on_vm_audio("VOICE_PLAY", [1005, Vector2i.ZERO])
	_check(a.voice_player.playing, "protected dispatch still plays")
	a.stop_voice()
	provider.gate = Semaphore.new()
	a.prepare_voice(1005, base, 1)
	ticket = a._voice_ticket
	a.configure(provider, p.vfs, p.engine.profile)
	p.free()
	provider.gate.post()
	await _wait_ticket(ticket)
	_check(ticket != null and ticket.wav == null, "remount and teardown with a live job")


func _run() -> void:
	var work := _fixtures()
	if work != null and ClassDB.class_exists("UrgalHyCodec"):
		await _voice_prefetch(work.get_current_dir())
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
	p.enter_title()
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

	_click(p, _title_control(p, "start"))
	_check(p.app_state == p.AppState.TITLE_ENTRY and a._fading_bgm == initial
		and not a.bgm_player.playing, "actual Start owns Wait page and the outgoing player")
	a._process(25.0 / 30.0)
	await _probe("Title fading tail remains audible but reduced", [FULL * 0.1, 0.0, 0.0, 0.0])
	a._process(1.0)
	_check(Isolation.advance_title_entry(p) and p.engine.vm.waiting_click, "Start enters authored script WAIT")
	await _probe("old Title leaves no PCM after its fade", [0.0, 0.0, 0.0, 0.0])

	_key(KEY_SPACE)
	_check(p.engine.vm.waiting_click and a.last_voice_id == 1005 and a.last_se_id == 45,
		"actual advance dispatched both synthetic native-format assets (pc=%d, voice=%d, se=%d)" % [p.engine.vm.pc, a.last_voice_id, a.last_se_id])
	var talking_pixels := p.framebuffer.surface.image.get_data()
	var voice_bus := a.voice_player.bus
	AudioServer.add_bus()
	var muted := AudioServer.bus_count - 1
	AudioServer.set_bus_name(muted, "TestMutedVoice")
	AudioServer.set_bus_mute(muted, true)
	if OS.get_cmdline_user_args().has("wrong-voice-bus"):
		a.voice_player.bus = "TestMutedVoice"
	await _probe("actual mix contains independent script BGM, packed voice and SE", [0.0, FULL, FULL, FULL])
	a.voice_player.bus = "TestMutedVoice"
	await _reject_probe("negative: wrong bus loses only voice", [0.0, FULL, FULL, FULL], [0.0, FULL, 0.0, FULL])
	_check(a.voice_player.playing and p.framebuffer.surface.image.get_data() == talking_pixels,
		"wrong-bus mutation did not replace visual state or stop playback")
	a.voice_player.bus = voice_bus
	AudioServer.remove_bus(muted)
	_key(KEY_SPACE)
	await _probe("script voice mute and SE stop leave BGM exactly intact", [0.0, FULL, 0.0, 0.0])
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
	# No process frame between provider release and quit: the root must
	# still reap the orphaned pool task before script shutdown.
	var orphan := HyAudioManager.new()
	root.add_child(orphan)
	var provider := VoiceProvider.new()
	provider.fail = true
	provider.gate = Semaphore.new()
	orphan.configure(provider, null, SrTitleProfile.new())
	orphan.prepare_voice(1005, work.get_current_dir(), 1)
	_check(orphan._voice_ticket != null, "shutdown fixture starts worker")
	orphan.free()
	provider.gate.post()
	print("Hy mixed audio: observations=", _observations, " samples_per_observation=", SPAN, " failures=", _failures)
	quit(0 if _failures == 0 and _observations == 15 else 1)
