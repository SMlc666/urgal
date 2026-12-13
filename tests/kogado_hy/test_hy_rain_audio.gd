extends SceneTree
## SR01 native rain bank, dedicated gain and stereo ADP1 pair tests.

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func dispatch(vm: SR01ScriptVM, op: int, args: Array) -> void:
	vm.stack.assign([777])
	for arg in args:
		vm.stack.append(int(arg))
	vm.code = PackedByteArray([op, 0])
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack == [777], "stack mismatch for %02x" % op)


func _run() -> void:
	var vm := SR01ScriptVM.new()
	var events := []
	vm.audio_command.connect(func(cmd: String, args: Array): events.append([cmd, args[0]]))
	dispatch(vm, 0x76, [2])
	dispatch(vm, 0x62, [2360, 3])
	dispatch(vm, 0x62, [1585, 3])
	dispatch(vm, 0x64, [1])
	dispatch(vm, 0x83, [30])
	dispatch(vm, 0x91, [255])
	dispatch(vm, 0x93, [4])
	check(vm.rain_intensity == 255 and vm.rain_level == 4 and vm.rain_audio_id == 9, "highest tier and ignored invalid tier write")
	dispatch(vm, 0x76, [0])
	check(vm.rain_audio_id == 9, "place alone must not retarget")
	dispatch(vm, 0x62, [1234, 3])
	check(events == [["RAIN_PAIR", 2], ["RAIN_PAIR", 7], ["RAIN_VOLUME", 30], ["RAIN_PAIR", 9], ["RAIN_PAIR", -1]], "rain banks, blank retention and stop")
	dispatch(vm, 0x76, [2])
	dispatch(vm, 0x63, [1])
	check(vm.rain_audio_id == -1, "blank alone cannot start rain")
	dispatch(vm, 0x62, [8, 1])
	dispatch(vm, 0x98, [1])
	check(vm.rain_intensity == 199 and vm.rain_audio_id == 3, "cross down at least one tier")
	dispatch(vm, 0x97, [0])
	check(vm.rain_intensity == 200 and vm.rain_audio_id == 4, "cross up at least one tier")
	var a := HyAudioManager.new()
	a.codec = ClassDB.instantiate("UrgalHyCodec")
	var l := "414450310400000044ac0000010000001234".hex_decode()
	var r := "414450310400000044ac0000010000009abc".hex_decode()
	var wav := a._rain_pair_stream(l, r)
	var left: PackedByteArray = a.codec.call("decode_adp1_pcm", l)
	var right: PackedByteArray = a.codec.call("decode_adp1_pcm", r)
	check(wav != null and wav.stereo and wav.loop_end == 4 and wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "mono ADP1 pair produces one aligned loop")
	if wav != null:
		for i in range(4):
			check(wav.data.decode_s16(4*i) == left.decode_s16(2*i) and wav.data.decode_s16(4*i+2) == right.decode_s16(2*i), "preserve L/R sample order")
	check(a._rain_pair_stream(l, PackedByteArray()) == null and a._rain_pair_stream(l, r.slice(0, 17)) == null, "no partial pair")
	var first := a._cached_rain_pair(0, l, r)
	check(first != null and a._cached_rain_pair(0, l.duplicate(), r.duplicate()) == first, "unchanged compressed pair reuses WAV")
	var swapped := a._cached_rain_pair(0, r, l)
	check(swapped != null and swapped != first and a._rain_cache_bytes == 52, "replacement pair invalidates old WAV and byte charge")
	check(a._cached_rain_pair(0, l, PackedByteArray()) == null and a._rain_cache_bytes == 0, "no stale fallback on malformed replacement")
	a._cached_rain_pair(1, l, r)
	a.configure(a.codec, UrgalVFS.new(), SrTitleProfile.new())
	check(a._rain_cache.is_empty() and a._rain_cache_bytes == 0, "configuration invalidates pair cache")
	r.encode_u32(12, 2)
	check(a._rain_pair_stream(l, r) == null, "reject stereo sibling")
	a.free()
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("SR01 rain audio failures=", failures)
	quit(1 if failures else 0)


func _real(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "isolated profile")
		return
	p.set_process(false)
	if not p.engine.is_booted and p.boot_game(dir) != OK:
		check(false, "cannot boot original")
		p.free()
		return
	var a := p.audio_mgr
	a.set_process(false)
	for id in range(10):
		var paths := p.engine.profile.resolve_rain_pair(id)
		var wav := a._rain_pair_stream(p.vfs.read_bytes(paths[0]), p.vfs.read_bytes(paths[1]))
		check(wav != null and wav.stereo and wav.loop_end > 180000 and wav.mix_rate == 44100, "original pair %d" % id)
	var ids := []
	p.engine.vm.audio_command.connect(func(cmd: String, args: Array):
		if cmd == "RAIN_PAIR":
			ids.append(args[0]))
	p.config_state.rear_vol = 80
	check(p.start_side("dacapo"), "start Da Capo")
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
	print("Da Capo rain IDs ", ids, " current=", a.rain_id)
	check(ids == [2, 7] and a.rain_id == 7 and a.rain_player.playing, "actual rain03 to rain08")
	check(is_equal_approx(a.rain_player.volume_db, -8.0), "rear master")
	await create_timer(0.1).timeout
	check(p.save_slot(6) == OK, "save active rain")
	var parsed := HySaveFormat.parse_slot(p.engine.codec, p.saves.read_bytes("SR06.sav"))
	check(parsed.channels.rain_audio_id == 7 and parsed.place_id == 2, "native rain and place")
	var saved_stream := a.rain_player.stream
	a.stop_rain()
	check(p.load_slot(6) and a.rain_id == 7 and a.rain_player.playing, "resume saved pair")
	check(a.rain_player.stream == saved_stream, "load reuses original decoded pair")
	var vm := p.engine.vm
	# Step only the verified PUSH/0x83 sites, without replaying the whole route.
	check(vm.load_script(p.vfs.read_bytes("Script/scr0002")), "load original weather commands")
	_probe_gain(vm, 0x158e, 0)
	a._process(1.0 / 30.0)
	check(is_equal_approx(a.rain_player.volume_db, -8.8), "two percentage points per tick")
	a._process(2.0)
	check(a.rain_player.playing and is_equal_approx(a.rain_player.volume_db, -100.0), "mute retains active loop")
	_probe_gain(vm, 0x28a0, 100)
	a._process(2.0)
	check(is_equal_approx(a.rain_player.volume_db, -8.0), "unmute same loop")
	await create_timer(0.1).timeout
	a.stop_all()
	p.free()
	await create_timer(0.15).timeout


func _probe_gain(vm: SR01ScriptVM, pc: int, gain: int) -> void:
	if vm.code.decode_u16(pc) != 0x83 or vm.code.decode_u16(pc - 6) != 1 or vm.code.decode_s32(pc - 4) != gain:
		check(false, "unexpected script revision")
		return
	vm.pc = pc - 6
	check(vm.step() and vm.step() and vm.rain_volume_pct == gain, "original 0x83 at %x" % pc)
