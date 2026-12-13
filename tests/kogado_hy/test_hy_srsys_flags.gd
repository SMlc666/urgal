extends SceneTree
## Independent SR10 bit probes; never write to a real player's profile.
var failures := 0


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _fixture(codec: Object, bits: Array) -> PackedByteArray:
	var raw := PackedByteArray()
	raw.resize(0x3470 + 8)
	raw.encode_u32(0x3470, 8)
	for bit: int in bits:
		raw[bit >> 3] |= 1 << (bit & 7)
	var out := "SR10".to_ascii_buffer()
	out.resize(8)
	out.encode_u32(4, raw.size())
	out.append_array(codec.call("range_encode", raw))
	return out


func _initialize() -> void:
	var profile := DirAccess.create_temp("urgal-hy-srsys")
	if profile == null or not ClassDB.class_exists("UrgalHyCodec"):
		push_error("SRSys test needs a temp profile and codec")
		quit(1)
		return
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	var sandbox := UrgalSaveSandbox.new()
	sandbox.configure("symphonic_rain", profile.get_current_dir())
	var data := HySystemData.new()
	# These are the actual nine checks in TAlbumMenu, not route ordinals.
	var good := [0x3C, 0x3B, 0x3A, 0x38, 0x36, 0x34]
	var bad := [0x39, 0x37, 0x35]
	for bit in range(64):
		var blob := _fixture(codec, [bit])
		_check(sandbox.write_bytes_atomic("SRSys.sav", blob) == OK, "write independent fixture")
		_check(data.load_from_sandbox(codec, sandbox), "load bit %02X" % bit)
		_check(data.get_good_end_count() == int(good.has(bit)) and data.get_bad_end_count() == int(bad.has(bit)),
			"Album count for single bit %02X" % bit)
		_check(data.has_global_flag(bit) and data.sys_global_flags.size() == 1, "one initial bit")
		_check(data.save_to_sandbox(codec, sandbox) == OK, "roundtrip bit")
		var second := HySystemData.new()
		_check(second.load_from_sandbox(codec, sandbox) and second.has_global_flag(bit) and second.sys_global_flags.size() == 1,
			"no invented flags after re-save of bit %02X" % bit)
		second.set_global_flag(bit, false)
		_check(second.save_to_sandbox(codec, sandbox) == OK and data.load_from_sandbox(codec, sandbox)
			and data.sys_global_flags.is_empty(), "cleared bit %02X must stay cleared" % bit)
	_check(sandbox.write_bytes_atomic("SRSys.sav", _fixture(codec, good + bad + [0x3D])) == OK, "all endings")
	_check(data.load_from_sandbox(codec, sandbox) and data.get_good_end_count() == 6 and data.get_bad_end_count() == 3,
		"multiple endings in the same byte must count independently")
	_check(sandbox.write_bytes_atomic("SRSys.sav", _fixture(codec, [0x3D])) == OK, "prepared Side flag")
	var player := KogadoHyMainPlayer.new()
	player.engine.vm = SR01ScriptVM.new()
	player.engine.codec = codec
	player.saves = sandbox
	player.system_data.load_from_sandbox(codec, sandbox)
	player._connect_vm_signals()
	var vm := player.engine.vm
	vm.code = PackedByteArray([0x23, 0, 0x22, 0, 0x23, 0, 0x22, 0, 0x23, 0, 0x22, 0, 0x23, 0])
	vm.stack.assign([0x3D])
	_check(vm.step() and vm.stack == [1], "VM reads an existing global from the loaded profile")
	vm.stack.assign([0x3C, -7])
	_check(vm.step() and player.system_data.dirty and player.system_data.has_global_flag(0x3C),
		"script unlock touches the active system profile")
	vm.stack.assign([0x3C])
	_check(vm.step() and vm.stack == [1], "system flags normalize nonzero to one")
	vm.stack.assign([0x3D, 0])
	_check(vm.step() and not player.system_data.has_global_flag(0x3D), "script clears one bit")
	vm.stack.assign([0x3D])
	_check(vm.step() and vm.stack == [0], "read back cleared bit")
	vm.stack.assign([64, 1])
	_check(vm.step(), "out of range write consumed")
	vm.stack.assign([64])
	_check(vm.step() and vm.stack == [0], "out of range global bit rejected")
	_check(player.system_data.save_to_sandbox(codec, sandbox) == OK and data.load_from_sandbox(codec, sandbox)
		and data.sys_global_flags == {0x3C: true} and data.get_good_end_count() == 1 and data.get_bad_end_count() == 0,
		"script write survives cold load with only the authored Good End bit")
	# The independent fixture intentionally has NO default song byte. Exercise
	# the real 0x90 dispatcher and decode the raw record without parse_srsys.
	_check(player.system_data.unlocked_bgm.is_empty(), "explicit zero song mask overrides fresh default")
	for id in [0, 7, 20, 21]:
		vm.code.append_array(PackedByteArray([0x90, 0]))
		vm.stack.assign([id])
		_check(vm.step() and vm.stack.is_empty(), "0x90 consumed %d" % id)
	var saved := sandbox.read_bytes("SRSys.sav")
	var raw: PackedByteArray = codec.call("range_decode", saved.slice(8), saved.decode_u32(4))
	_check(raw.size() >= 0x3470, "0x90 persisted native record")
	if raw.size() >= 0x3470:
		for offset in range(0x3458, 0x346E):
			_check(raw[offset] == int(offset in [0x345F, 0x346C]), "0x90 slot at %04X" % offset)
	_check(data.load_from_sandbox(codec, sandbox) and data.unlocked_bgm == [7, 20]
		and data.sys_global_flags == {0x3C: true}, "0x90 and route flags survive independently")
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty():
		game = OS.get_environment("KOGADO_SR_DIR")
	if not game.is_empty():
		_check_script_writes(game, player)
	player.audio_mgr.free()
	player.free()
	if failures == 0:
		print("[PASS] SRSys: 64 independent bit roundtrips, 6+3 Album counters, VM/profile synchronization")
	quit(1 if failures else 0)


func _check_script_writes(game: String, player: KogadoHyMainPlayer) -> void:
	# Real instruction fragments, not a claim of uninterrupted route completion.
	# Each location is the SET_SYS instruction after two pushes, DUP and ROT.
	player.system_data.reset()
	var vm := player.engine.vm
	for row in [
		[138, 16028, 0x3C], [140, 1452, 0x3B], [108, 1496, 0x3A],
		[157, 4370, 0x38], [167, 10884, 0x36], [174, 4888, 0x34],
		[156, 2202, 0x39], [167, 12578, 0x37], [90, 5924, 0x35], [108, 1576, 0x3D],
	]:
		var raw: PackedByteArray = player.engine.codec.call("hypack_read_entry",
			game.path_join("Script.pak"), "scr%04d" % row[0])
		if not vm.load_script(raw) or vm.code.size() < row[1] + 4 or vm.code.decode_u16(row[1]) != 0x22:
			_check(false, "missing authored system-flag site %s" % str(row))
			return
		vm.pc = row[1] - 16
		_check(vm.run_steps(6, false, false) == 6 and vm.pc == row[1] + 4 and vm.stack.is_empty()
			and player.system_data.has_global_flag(row[2]), "authored set and pop %s" % str(row))
	var cold := HySystemData.new()
	_check(player.system_data.save_to_sandbox(player.engine.codec, player.saves) == OK
		and cold.load_from_sandbox(player.engine.codec, player.saves) and cold.sys_global_flags.size() == 10
		and cold.get_good_end_count() == 6 and cold.get_bad_end_count() == 3
		and cold.has_global_flag(0x3D), "all nine authored ending bits plus Side survive cold reload")
	if failures == 0:
		print("[PASS] SRSys: 10 original script fragments and cold profile reload")
