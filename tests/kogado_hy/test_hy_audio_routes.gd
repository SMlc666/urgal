extends SceneTree
## Asset-free SR01 dispatch + player gain regression. Optional original-data
## checks use the actual player input and script, not direct mixer commands.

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
	var received := []
	vm.audio_command.connect(func(cmd: String, args: Array): received.append([cmd, args]))
	for item in [
		[0x4D, [0, -100]], [0x4B, [1005]], [0x4B, [1006]],
		[0x57, [-100, 100]], [0x54, [45]], [0x55, []],
		[0x5B, [12, -17]], [0x58, [11, 1]], [0x59, [0]], [0x8E, [12]], [0x8F, []],
		[0x4E, [7, 0]], [0x4F, [1]], [0x51, [8, 1]], [0x52, [0]],
		[0x8A, [13]], [0x8B, []], [0x8C, [19]], [0x8D, []],
		[0x45, [200]],
	]:
		dispatch(vm, item[0], item[1])
		if item[0] in [0x4E, 0x8A]:
			check(vm.looping_bgm_id == item[1][0], "persist loop id")
		elif item[0] in [0x4F, 0x51, 0x52, 0x8B, 0x8C, 0x8D]:
			check(vm.looping_bgm_id == -1, "one-shot/stop must not persist a loop")
		elif item[0] == 0x58:
			check(vm.active_env_id == 11 and vm.active_env_pair == Vector2i(12, -17), "active env pair")
		elif item[0] in [0x59, 0x8F]:
			check(vm.active_env_id == -1, "stop clears environment")
	check(received == [
		["VOICE_PLAY", [1005, Vector2i(0, -100)]], ["VOICE_PLAY", [1006, Vector2i.ZERO]],
		["SE_ONCE", [45, Vector2i(-100, 100)]], ["SE_STOP", []],
		["ENV_PLAY", [11, true, Vector2i(12, -17)]], ["ENV_STOP", [false]],
		["ENV_PLAY", [12, false, Vector2i.ZERO]], ["ENV_STOP", [true]],
		["BGM_PLAY", [7, true, false]], ["BGM_STOP", [true]],
		["BGM_PLAY", [8, false, true]], ["BGM_STOP", [false]],
		["BGM_PLAY", [13, true, true]], ["BGM_STOP", [true]],
		["BGM_PLAY", [19, false, true]], ["BGM_STOP", [true]],
	], "audio command order, flags, or one-use position pair changed")
	check(vm.pending_voice_id == 1006 and vm.text_speed == 200, "text speed cannot replace voice id")

	var player := KogadoHyMainPlayer.new()
	player.engine.vm = vm
	player._ensure_initialized()
	player.audio_mgr._ensure_players()
	player.config_state.bgm_vol = 80
	player.config_state.se_vol = 80
	player.config_state.voice_vol = 80
	player.config_state.rear_vol = 80
	vm.audio_command.connect(player._on_vm_audio)
	received.clear()
	for item in [[0x50, 70], [0x53, 25], [0x4C, 50], [0x56, 40], [0x5A, 75], [0x83, 0]]:
		dispatch(vm, item[0], [item[1]])
		dispatch(vm, item[0], [-1])
		dispatch(vm, item[0], [101])
	check(received.size() == 6 and vm.rain_volume_pct == 0, "reject invalid gain without clamping")
	player.apply_config()
	var audio := player.audio_mgr
	check(is_equal_approx(audio.bgm_player.volume_linear, 0.2), "BGM gain and rain independent")
	check(is_equal_approx(audio.voice_player.volume_linear, 0.4), "voice gain")
	check(is_equal_approx(audio.se_player.volume_linear, 0.32), "SE gain")
	check(is_equal_approx(audio.env_player.volume_linear, 0.6), "environment gain")
	var generation := audio._async_generation
	audio.stop_bgm()
	audio._finish_async_bgm("late", "late", AudioStreamWAV.new(), generation, Callable())
	check(audio.bgm_player.stream == null, "late asynchronous completion must not restart stopped BGM")
	var sample := AudioStreamWAV.new()
	audio._finish_async_bgm("vm", "vm", sample, audio._async_generation, Callable(), true)
	check(is_equal_approx(audio.bgm_player.volume_db, -32.0), "VM starts at 80 x 25 percent")
	dispatch(vm, 0x50, [0])
	audio._process(1.0 / 60.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -32.0), "half tick holds gain")
	audio._process(1.0 / 60.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -32.8), "second half tick advances gain")
	audio._process(1.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -100.0), "zero is native mute")
	dispatch(vm, 0x50, [51])
	audio._process(1.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -24.0), "integer target and clamped overshoot")
	audio._finish_async_bgm("ordinary", "ordinary", sample, audio._async_generation, Callable())
	audio._process(1.0)
	check(is_equal_approx(audio.bgm_player.volume_linear, 0.408), "non-VM playback retains its linear gain")
	player.free()

	var dir := OS.get_environment("URGAL_SR_DIR")
	if dir.is_empty():
		dir = OS.get_environment("KOGADO_SR_DIR")
	if not dir.is_empty():
		await _real_routes(dir)
		await create_timer(0.15).timeout # Allow the audio thread to retire stopped streams.
	print("SR01 audio routes: failures=", failures)
	quit(1 if failures else 0)


func _real_routes(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "Cannot isolate live test saves")
		p.free()
		return
	p.set_process(false)
	if (not p.engine.is_booted and p.boot_game(dir) != OK) or not p.start_side("dacapo"):
		check(false, "cannot boot Da Capo")
		p.free()
		return
	var vm := p.engine.vm
	var a := p.audio_mgr
	if p.engine.vm.dispatch_override and p.engine.vm.revealing_text:
		p._process(10.0) # first line ignores early advances
	for i in range(40):
		if a.last_voice_id == 1005 or vm.halted:
			break
		p.advance_or_confirm()
	check(a.last_voice_id == 1005 and a.voice_player.stream != null, "Da Capo input must load original voice 1005")
	print("Da Capo reached voice ", a.last_voice_id, " at PC ", vm.pc)
	# Probe later commands independently; verify code boundaries/arguments first.
	for site in [[0x3c2, 0x8E, 12], [0x436, 0x8A, 13], [0x812, 0x54, 45]]:
		var pc := int(site[0])
		if vm.script_id != 1 or vm.code.decode_u16(pc) != site[1] or vm.code.decode_u16(pc - 6) != 1 or vm.code.decode_s32(pc - 4) != site[2]:
			check(false, "unexpected scr0001 revision at %x" % pc)
			break
		vm.resume_click()
		vm.pc = pc - 6
		check(vm.step() and vm.step(), "unable to step original command at %x" % pc)
	check(a.last_env_id == 12 and a.env_player.stream != null, "environment 12")
	check(a.last_bgm_path.get_file() == "Track13.bgm" and a.bgm_player.stream != null, "BGM 13")
	check(a.last_se_id == 45 and a.se_player.stream != null, "SE 45")
	print("Original channels: ", a.last_bgm_path.get_file(), " / SE ", a.last_se_id, " / env ", a.last_env_id)
	if a.bgm_player.stream is AudioStreamWAV:
		check(a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD, "0x8A must loop")
	await create_timer(0.08).timeout
	# The probed PC is on a real instruction boundary. Save with two loops,
	# switch to different audio, then load without executing another opcode.
	vm.bgm_volume_pct = 37
	vm.env_volume_pct = 74
	vm.pending_env_pair = Vector2i(7, 99)
	p.config_state.bgm_vol = 80
	p.config_state.se_vol = 50
	p.config_state.rear_vol = 20
	var pc_before := vm.pc
	check(p.save_slot(7) == OK, "save real loops")
	a.stop_bgm()
	a.play_env_id(12, true, Vector2i(7, 99))
	a.play_se_id(45)
	a.play_voice_id(1005, dir, 1)
	await create_timer(0.08).timeout
	var stale_generation := a._async_generation
	check(p.load_slot(7), "restore real loops")
	vm = p.engine.vm
	check(vm.pc == pc_before and vm.event_log.is_empty(), "no opcode replay")
	check(a.bgm_player.playing and a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and a.last_bgm_path.get_file() == "Track13.bgm", "real looping Track13 resumed")
	check(a.env_player.playing and a.env_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and a.last_env_id == 12 and a.env_placement.raw == Vector2i.ZERO, "restore active environment placement")
	check(vm.pending_env_pair == Vector2i(7, 99) and not a.voice_player.playing and not a.se_player.playing, "keep pending pair, stop transient channels")
	check(is_equal_approx(a.bgm_player.volume_db, -28.4) and is_equal_approx(a.env_player.volume_linear, 0.37), "restore loop gain sources")
	var active_env := a.env_player.stream
	await create_timer(0.08).timeout
	check(p.load_slot(7) and a.env_player.stream == active_env, "reuse identical active environment")
	vm = p.engine.vm
	check(a._async_generation != stale_generation, "invalidate pending pre-load BGM")
	await create_timer(0.08).timeout
	a.set_process(false)
	var active_track := a.bgm_player.stream
	p.config_state.bgm_vol = 100
	check(vm.load_script(p.vfs.read_bytes("Script/scr0002")), "original BGM gain script")
	vm.bgm_volume_pct = 100
	p.apply_config()
	a._process(2.0)
	for site in [[0x50ac, 50, 0.0, -0.8, -20.0], [0x5156, 100, -20.0, -19.2, 0.0]]:
		var pos := int(site[0])
		if vm.code.decode_u16(pos) != 0x50 or vm.code.decode_u16(pos - 6) != 1 or vm.code.decode_s32(pos - 4) != site[1]:
			check(false, "unexpected scr0002 gain site %x" % pos)
			break
		vm.pc = pos - 6
		check(vm.step() and vm.step() and vm.bgm_volume_pct == site[1], "step original 0x50")
		check(is_equal_approx(a.bgm_player.volume_db, site[2]), "command only sets target")
		a._process(1.0 / 30.0)
		check(is_equal_approx(a.bgm_player.volume_db, site[3]), "first BGM tick")
		a._process(24.0 / 30.0)
		check(is_equal_approx(a.bgm_player.volume_db, site[4]), "25th BGM tick")
		check(a.bgm_player.stream == active_track and a.bgm_player.playing, "same playing loop throughout")
	dispatch(vm, 0x8B, [])
	check(not a.bgm_player.playing, "0x8B must stop BGM")
	dispatch(vm, 0x8C, [13])
	check(a.bgm_player.stream is AudioStreamWAV and a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED, "0x8C must not loop")
	await create_timer(0.08).timeout
	dispatch(vm, 0x8D, [])
	dispatch(vm, 0x55, [])
	dispatch(vm, 0x8F, [])
	check(not a.bgm_player.playing and not a.se_player.playing and not a.env_player.playing, "stop routes")
	a.stop_all()
	p.free()
