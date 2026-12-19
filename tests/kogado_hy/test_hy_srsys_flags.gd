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


func _check_atomic_writes(sandbox: UrgalSaveSandbox) -> void:
	var first := "original save".to_ascii_buffer()
	var next := "new save".to_ascii_buffer()
	var tmp := sandbox.get_file_path("atomic.sav.tmp")
	var old_temp := FileAccess.open(tmp, FileAccess.WRITE)
	if old_temp == null:
		_check(false, "legacy temporary placeholder")
		return
	old_temp.store_buffer(first)
	old_temp.close()
	_check(sandbox.write_bytes_atomic("atomic.sav", first) == OK
		and sandbox.write_bytes_atomic("atomic.sav", next) == OK
		and sandbox.read_bytes("atomic.sav") == next, "write and replace one closed file")
	_check(FileAccess.get_file_as_bytes(tmp) == first, "never reuse a predictable temporary file")
	var blocked := sandbox.get_file_path("blocked.sav")
	_check(DirAccess.make_dir_absolute(blocked) == OK, "prepare unreplaceable directory")
	var sentinel_path := blocked.path_join("keep")
	var sentinel := FileAccess.open(sentinel_path, FileAccess.WRITE)
	if sentinel == null:
		_check(false, "prepare owned sentinel")
		return
	sentinel.store_buffer(first)
	sentinel.close()
	_check(sandbox.write_bytes_atomic("blocked.sav", next) != OK
		and FileAccess.get_file_as_bytes(sentinel_path) == first
		and sandbox.read_bytes("atomic.sav") == next, "failed replacement never erases existing data")
	_check(sandbox.read_bytes("atomic.sav", next.size()) == next
		and sandbox.read_bytes("atomic.sav", next.size() - 1).is_empty(),
		"reject an over-budget file before reading any payload")
	_check(sandbox.write_bytes_atomic("", next) == ERR_INVALID_PARAMETER, "reject empty save filename")
	for folder in DirAccess.get_directories_at(sandbox.get_game_dir()):
		_check(not folder.begins_with(".urgal-save-"), "clean this writer's staging")


func _check_format_bounds(codec: Object, sandbox: UrgalSaveSandbox) -> void:
	var fresh := HySystemData.new()
	fresh.read_intervals = {90: [[0, 20], [0xfffe, 0xffff]]}
	_check(fresh.save_to_sandbox(codec, sandbox) == OK, "native-width intervals persist")
	var native := sandbox.read_bytes("SRSys.sav")
	_check(native.slice(0, 4).get_string_from_ascii() == "SR10", "normal saves keep legacy format")
	var raw: PackedByteArray = codec.call("range_decode", native.slice(8), native.decode_u32(4))
	if raw.size() == 0x3470 + 28:
		_check(raw.decode_u16(0x3470 + 24) == 0xfffe and raw.decode_u16(0x3470 + 26) == 0xffff,
			"native pairs are still exactly two little-endian u16 values")
	else:
		_check(false, "native table size")
	var cold := HySystemData.new()
	_check(cold.load_from_sandbox(codec, sandbox) and cold.read_intervals == fresh.read_intervals,
		"legacy intervals round trip")
	fresh.read_intervals = {90: [[0xffff, 0x10000], [0x10001, 0x1000a], [0xffffffff, 0xffffffff]]}
	_check(fresh.save_to_sandbox(codec, sandbox) == OK, "wide intervals persist")
	var wide := sandbox.read_bytes("SRSys.sav")
	_check(wide.slice(0, 4).get_string_from_ascii() == "URS1"
		and cold.load_from_sandbox(codec, sandbox) and cold.read_intervals == fresh.read_intervals,
		"wide-interval profile cold reloads without wrap at either boundary")
	fresh.read_intervals = {90: [[0x10000, 0xffff]]}
	fresh.dirty = true
	_check(fresh.save_to_sandbox(codec, sandbox) == ERR_INVALID_DATA and fresh.dirty
		and sandbox.read_bytes("SRSys.sav") == wide, "invalid state does not overwrite an existing save")
	var oversized := wide.duplicate()
	oversized.encode_u32(4, HySaveFormat.MAX_SYSTEM_RAW_SIZE + 1)
	_check(not HySaveFormat.parse_srsys(null, oversized).get("ok", false),
		"reject impossible declared size before decoder")
	_check(not HySaveFormat.parse_srsys(codec, native.slice(0, native.size() - 1)).get("ok", false),
		"reject a truncated system save")


func _check_profile_replacement(root_path: String, is_leased: bool) -> void:
	var sandbox := UrgalSaveSandbox.new()
	var init := sandbox.configure("locked", root_path)
	_check(init == OK, "lease test sandbox returned %d (%s)" % [init, error_string(init)])
	var original := sandbox.read_bytes("record.sav")
	_check(not original.is_empty(), "the runner prepared a readable, nonempty save")
	var incoming := "replacement".to_ascii_buffer()
	var err := sandbox.write_bytes_atomic("record.sav", incoming)
	var after := sandbox.read_bytes("record.sav")
	if is_leased:
		_check(err == ERR_FILE_CANT_WRITE and after == original,
			"locked native replacement: got %d (%s), expected ERR_FILE_CANT_WRITE; original unchanged=%s"
			% [err, error_string(err), str(after == original)])
		if failures == 0:
			print("[PASS] locked profile replacement refused; original unchanged")
	else:
		_check(err == OK and after == incoming, "released profile replacement returned %d (%s)" % [err, error_string(err)])
		if failures == 0:
			print("[PASS] same profile replaced after releasing the file lease")
	quit(1 if failures else 0)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		if args.size() != 2 or args[0] not in ["protected-save", "unprotected-save"]:
			push_error("save contract expects -- [protected-save|unprotected-save] <profile root>")
			quit(1)
			return
		_check_profile_replacement(args[1], args[0] == "protected-save")
		return
	var profile := DirAccess.create_temp("urgal-hy-srsys")
	if profile == null or not ClassDB.class_exists("UrgalHyCodec"):
		push_error("SRSys test needs a temp profile and codec")
		quit(1)
		return
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	var sandbox := UrgalSaveSandbox.new()
	_check(sandbox.configure("symphonic_rain", profile.get_current_dir()) == OK, "save sandbox configured")
	_check_atomic_writes(sandbox)
	_check_format_bounds(codec, sandbox)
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
		print("[PASS] SRSys: 64 independent bit roundtrips, native/wide intervals, failed replace, 6+3 Album counters, VM/profile synchronization")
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
