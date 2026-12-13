extends SceneTree
## A characterization of software PCM under competing keyboard samples.
## The 8-slot residue is measured current behavior, not a native parity claim.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const SPAN := 2048
const CLIP := SPAN * 72
const BACK_BIN := 11
const BINS := [29, 47, 67, 89, 113, 137, 163, 191, 227, 263]
const LEVEL := 0.035
const BACK := 0.17
const REPEAT_DC := 0.027
const REPEAT_LATE := SPAN * 9
const KEY_CODES := [KEY_A, KEY_S, KEY_D, KEY_F, KEY_G, KEY_H, KEY_J, KEY_K, KEY_L, KEY_Q]
var _p: KogadoHyMainPlayer
var _cap := AudioEffectCapture.new()
var _rate := 44100
var _failures := 0
var _observations := 0
var _work: DirAccess
var _negative := ""


class ChartEngine extends UrgalKogadoHyEngine:
	var rows := ""
	func load_song(_code: String) -> bool:
		return musicu.load_chart_bytes(rows.to_ascii_buffer())


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, why: String) -> void:
	if not ok:
		printerr("[FAIL] ", why)
		_failures += 1


func _samples(bin: int, amplitude: float, tone_n: int, repeat := false) -> PackedByteArray:
	var period := PackedByteArray()
	period.resize(SPAN * 4)
	for i in range(SPAN):
		period.encode_s16(i * 4, roundi(32768.0 * amplitude * sin(TAU * bin * i / SPAN)))
		period.encode_s16(i * 4 + 2, roundi(32768.0 * REPEAT_DC) if repeat else 0)
	var pcm := PackedByteArray()
	for _i in range(ceili(float(tone_n) / SPAN)):
		pcm.append_array(period)
	pcm.resize(tone_n * 4)
	if repeat:
		# An onset-only tag orthogonal to the left tone, plus signed steady
		# level on the right so two equal clips cannot phase-cancel there.
		for i in range(48, 112):
			pcm.encode_s16(i * 4 + 2, roundi(32768.0 * 0.13))
		for i in range(REPEAT_LATE, REPEAT_LATE + 64):
			pcm.encode_s16(i * 4 + 2, roundi(32768.0 * 0.23))
	return pcm


func _cue(index: int, repeat := false, truncate := false) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.stereo = true
	wav.mix_rate = _rate
	wav.data = _samples(BINS[index], LEVEL, SPAN if truncate else CLIP, repeat)
	return wav


func _backing(file: String) -> bool:
	var pcm := _samples(BACK_BIN, BACK, CLIP * 2)
	var wav := "524946460000000057415645666d742010000000010002000000000000000000040010006461746100000000".hex_decode()
	wav.encode_u32(4, pcm.size() + 36)
	wav.encode_u32(24, _rate)
	wav.encode_u32(28, _rate * 4)
	wav.encode_u32(40, pcm.size())
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(wav)
	f.store_buffer(pcm)
	f.close()
	return true


func _enter(rows: String, samples: Dictionary) -> bool:
	var a := _p.audio_mgr
	for kp in a.keysound_pool:
		kp.stop()
	(_p.engine as ChartEngine).rows = rows
	var started := _p.start_musicu_session("Cue", true)
	# The bank boundary is deliberately synthetic; everything after decoded
	# sample insertion is the live application transport, key path and mix.
	a.replace_keysound_bank(samples)
	return started and _p._performance.can_judge() and _p.engine.musicu.is_playing


func _push(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e, true)


func _read(count: int) -> PackedVector2Array:
	var watch := Time.get_ticks_msec() + 2500
	while not _cap.can_get_buffer(count) and Time.get_ticks_msec() < watch:
		await create_timer(0.008).timeout
	if not _cap.can_get_buffer(count):
		_check(false, "software capture watchdog for %d frames" % count)
		return PackedVector2Array()
	return _cap.get_buffer(count)


func _sustain() -> PackedVector2Array:
	_cap.clear_buffer()
	# Ignore an old mixer submission or a stream gain ramp. Logical judgment
	# remains stationary while this independent software mixer advances.
	var frames := await _read(SPAN * 6)
	return frames.slice(SPAN * 5)


func _amplitude(frames: PackedVector2Array, bin: int) -> float:
	var c := 0.0
	var s := 0.0
	for i in range(frames.size()):
		var angle := TAU * bin * i / SPAN
		c += frames[i].x * cos(angle)
		s += frames[i].x * sin(angle)
	return 2.0 * sqrt(c * c + s * s) / SPAN


func _near(got: float, expected: float) -> bool:
	# 32x the worst quantization of a 16-bit generated input; less than
	# one tenth of even the attenuated cue and not dependent on device time.
	return absf(got - expected) < 0.00098


func _expect_bins(frames: PackedVector2Array, ids: Array, gain: float, label: String) -> void:
	var observed: Array[float] = []
	var ok := frames.size() == SPAN
	for i in range(BINS.size()):
		var got := _amplitude(frames, BINS[i])
		observed.append(got)
		ok = ok and _near(got, LEVEL * gain if i in ids else 0.0)
	var backing := _amplitude(frames, BACK_BIN)
	_check(ok and _near(backing, BACK), "%s: cue levels %s; backing %f" % [label, observed, backing])
	print("Keysound PCM ", label, " bins=", observed, " backing=", backing)
	_observations += 1


func _right_mean(frames: PackedVector2Array) -> float:
	var sum := 0.0
	for frame in frames:
		sum += frame.y
	return sum / maxf(1.0, frames.size())


func _onset(frames: PackedVector2Array, threshold: float, upper := 1.0) -> int:
	var candidate := -1
	var run := 0
	for i in range(frames.size()):
		if frames[i].y > threshold and frames[i].y < upper:
			if run == 0:
				candidate = i
			run += 1
			if run == 16:
				return candidate
		else:
			run = 0
	return -1


func _expect_notes(count: int, at: int, phase: String) -> void:
	var mc := _p.engine.musicu
	var great := 0
	for n in mc.notes:
		great += 1 if n.judged and n.judgment == mc.Judgment.GREAT else 0
	_check(mc.current_pcm_pos == at and great == count and mc.score == 10 * count * (count + 1) + 15 * count,
		"%s: clock=%d GREAT=%d score=%d" % [phase, mc.current_pcm_pos, great, mc.score])
	print("Keysound judgment ", phase, " timer_pcm=", mc.current_pcm_pos, " great=", great, " score=", mc.score)


func _distinct() -> void:
	var bank := {}
	var rows := ""
	var chars := "asdfghjklq"
	for i in range(chars.length()):
		rows += "%d,0,tag%d,%s\n" % [0 if i < 8 else 8820, i, chars[i]]
		bank["tag%d" % i] = _cue(i, false, _negative == "truncate-survivor" and i == 5)
	_check(_enter(rows, bank), "distinct cues: real transport owns backing")
	var stable := await _sustain()
	_expect_bins(stable, [], 1.0, "backing alone, before a down")
	var audio := _p.audio_mgr
	for i in range(8):
		_push(KEY_CODES[i])
	_expect_notes(8, 0, "eight distinct down events")
	stable = await _sustain()
	_expect_bins(stable, [0, 1, 2, 3, 4, 5, 6, 7], 1.0, "eight independent simultaneous tails")
	_check(_p._performance.tick(0.1), "live Timer route advances between chord groups")
	_push(KEY_CODES[8])
	_push(KEY_CODES[9])
	_expect_notes(10, 8820, "tenth down still judges")
	stable = await _sustain()
	_expect_bins(stable, [2, 3, 4, 5, 6, 7, 8, 9], 1.0, "ten scored, first two tails replaced")
	var gain := 0.31622776601683794 # Keyboard 75 corresponds to −10 dB, not ×0.75.
	_p.config_state.key_vol = 75
	_p.apply_config()
	stable = await _sustain()
	_expect_bins(stable, [2, 3, 4, 5, 6, 7, 8, 9], gain, "keyboard 75 attenuates only cues")
	_p.config_state.key_vol = 0
	_p.apply_config()
	stable = await _sustain()
	_expect_bins(stable, [], 0.0, "keyboard zero leaves backing unmuted")
	_p.config_state.key_vol = 100
	_p.apply_config()
	stable = await _sustain()
	_expect_bins(stable, [2, 3, 4, 5, 6, 7, 8, 9], 1.0, "keyboard restore keeps same surviving samples")
	_check(audio._pool_cursor == 10, "one allocator action for each successful distinct down")


func _repeat() -> void:
	var a := _p.audio_mgr
	var quiet := await _sustain()
	_check(absf(_right_mean(quiet)) < 0.00098, "no right-hand marker before retrigger sequence")
	_cap.clear_buffer()
	_push(KEY_A)
	_expect_notes(1, 0, "A starts the first sample")
	# The same physical key can produce a different sample. Conversely the
	# third note deliberately changes both physical key and name case.
	_check(_p._performance.tick(0.1), "distinct clock advances")
	_push(KEY_A)
	_expect_notes(2, 8820, "same key starts independent B")
	var attack := await _read(SPAN * 6)
	var first := _onset(attack, 0.08, 0.19)
	_check(first >= 0 and _near(_right_mean(attack.slice(-SPAN)), REPEAT_DC)
		and _onset(attack, 0.19) < 0, "first onset and one tail, before the late sentinel")
	var before := a._pool_cursor
	var b_voice := a.keysound_pool[(before - 1) % a.keysound_pool.size()]
	var b_stream := b_voice.stream
	_check(_p._performance.tick(0.1), "repeat clock advances")
	_cap.clear_buffer()
	_push(KEY_D)
	_expect_notes(3, 17640, "different key and case retrigger first sample")
	attack = await _read(SPAN * 6)
	var second := _onset(attack, 0.08, 0.19)
	_check(second >= 0, "restart emits a new attack")
	_check(_onset(attack, 0.19) < 0, "old sample's late marker must not leak after restart")
	_check(_near(_right_mean(attack.slice(-SPAN)), REPEAT_DC), "one tail after restart, not two")
	_check(a._pool_cursor == before and b_voice.playing and b_voice.stream == b_stream,
		"restart did not consume a slot or rebind unrelated B")
	_check(_near(_amplitude(attack.slice(-SPAN), BINS[2]), LEVEL)
		and _near(_amplitude(attack.slice(-SPAN), BACK_BIN), BACK), "independent B and backing are audible through restart")
	_observations += 2
	_cap.clear_buffer()
	_push(KEY_D)
	_expect_notes(3, 17640, "unmatched fourth down")
	attack = await _read(SPAN * 6)
	_check(a._pool_cursor == before and _onset(attack, 0.08, 0.19) < 0
		and _onset(attack, 0.19) >= 0 and _near(_right_mean(attack.slice(-SPAN)), REPEAT_DC),
		"new tail reaches its own late marker; unmatched input contributes no attack")
	_observations += 1
	print("Keysound PCM restart capture-local attacks=", [first, second], " tail=", _right_mean(attack.slice(-SPAN)))
	_p._performance.retire()
	_check(a.get_keysound_stream("repeat") == null and a.get_keysound_stream("between") == null
		and a._keysound_ids.count("") == a.keysound_pool.size(), "retirement discards prior-bank ownership")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_negative = args[0] if not args.is_empty() else ""
	_rate = roundi(AudioServer.get_mix_rate())
	_work = DirAccess.create_temp("urgal-key-cues")
	if _work == null or _work.make_dir_recursive("Song/Cue") != OK:
		quit(1)
		return
	var song := _work.get_current_dir().path_join("Song/Cue")
	var archive := FileAccess.open(song.path_join("Song.pak"), FileAccess.WRITE)
	if archive == null or not _backing(song.path_join("song.adp")):
		quit(1)
		return
	archive.store_buffer("48795061636b030000000000000000000000".hex_decode()) # Empty exported fixture archive.
	archive.close()
	_p = KogadoHyMainPlayer.new()
	_p.engine = ChartEngine.new()
	_p.engine.musicu = HyMusicuController.new()
	_p.engine.profile = SrTitleProfile.new()
	_p.engine.vm = SR01ScriptVM.new()
	if not Isolation.attach(root, _p):
		quit(1)
		return
	_p.set_process(false)
	_p.audio_mgr.set_process(false)
	_p.engine.game_dir = _work.get_current_dir()
	_p.config_state.rank = 2
	_p.config_state.auto_adv = 0
	_p.config_state.main_vol = 100
	_p.config_state.key_vol = 100
	_p.config_state.timing_mode = 1
	_p.apply_config()
	var master := AudioServer.get_bus_index("Master")
	var slot := AudioServer.get_bus_effect_count(master)
	_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(master, _cap)
	await _distinct()
	_check(_enter("0,0,repeat,a\n8820,0,between,a\n17640,0,RePeAt,d\n",
		{"repeat": _cue(1, true), "between": _cue(2)}), "repeat transport ready with new chart")
	await _repeat()
	AudioServer.remove_bus_effect(master, slot)
	_p.free()
	await create_timer(0.12).timeout
	print("Hy keysound polyphony: observations=", _observations, " failures=", _failures)
	quit(0 if _failures == 0 and _observations == 9 else 1)
