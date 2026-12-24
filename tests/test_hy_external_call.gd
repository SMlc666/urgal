extends SceneTree

class TestPlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

class Source extends RefCounted:
	var scripts: Dictionary = {}
	var reads: Dictionary = {}
	var limits: Array[int] = []
	func has_entry(path: String) -> bool:
		return scripts.has(path)
	func read_entry(path: String) -> PackedByteArray:
		reads[path] = int(reads.get(path, 0)) + 1
		return scripts.get(path, PackedByteArray())
	func read_entry_bounded(path: String, limit: int) -> PackedByteArray:
		limits.append(limit)
		var raw: PackedByteArray = scripts.get(path, PackedByteArray())
		return read_entry(path) if raw.size() <= limit else PackedByteArray()

var failures := 0
func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1

func image(sid: int, functions: Dictionary, strings: Array) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(52)
	data.encode_u32(0, 0x31305253)
	data.encode_u32(8, sid)
	data.encode_u32(12, 0xf0123400 + sid)
	data.encode_u32(28, 52)
	data.encode_u32(36, functions.size())
	for name: String in functions:
		var raw_name := name.to_ascii_buffer()
		raw_name.append(0)
		var instructions: PackedByteArray = functions[name]
		var start := data.size()
		data.resize(start + 12)
		data.encode_u32(start, 12 + raw_name.size() + instructions.size())
		data.encode_u16(start + 4, raw_name.size())
		data.encode_u32(start + 8, instructions.size())
		data.append_array(raw_name)
		data.append_array(instructions)
	data.encode_u32(32, data.size() - 52)
	var strings_start := data.size()
	data.encode_u32(40, strings_start)
	for s: String in strings:
		var raw := s.to_ascii_buffer()
		raw.append(0)
		var pos := data.size()
		data.resize(pos + 2)
		data.encode_u16(pos, raw.size() + 2)
		data.append_array(raw)
	data.encode_u32(44, data.size() - strings_start)
	data.encode_u32(48, strings.size())
	return data

func _initialize() -> void:
	var src := Source.new()
	src.scripts["scr0001"] = image(1, {"A": PackedByteArray([1,0,1,0,0,0,7,0,2,0,0x49,0,0xf,0])}, ["SCR0002::C"])
	src.scripts["scr0002"] = image(2, {
		"B": PackedByteArray([0xf,0]),
		"C": PackedByteArray([0x49,0,1,0,43,0,0,0,1,0,77,0,0,0,0xe,0]),
	}, [])
	var eng := UrgalKogadoHyEngine.new()
	var vfs := UrgalVFS.new()
	vfs.mount_provider("Script", src)
	eng.bind_core(vfs, UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	eng.vm = SR01ScriptVM.new()
	check(not eng.load_scene("scr0001").is_empty(), "load caller")
	var vm := eng.vm
	vm.stack.append(100)
	vm.ret_reg = 88
	vm.flags[99] = 1
	vm.active_bg = 12
	var caller_image := vm._image()
	var caller_pc := vm.pc
	var reads := src.reads.duplicate()
	src.scripts["scr0003"] = PackedByteArray([0])
	check(eng.can_enter_scene("scr0001") and src.reads == reads, "Current-scene preflight needs no second script read")
	check(eng.can_enter_scene("scr0002") and src.reads.get("scr0002") == 1, "Other-scene preflight parses exactly one script")
	check(not eng.can_enter_scene("scr0003") and src.reads.get("scr0003") == 1
		and not eng.can_enter_scene("missing") and src.limits == [4 * 1024 * 1024, 4 * 1024 * 1024],
		"Malformed and absent preflight refuses; provider keeps exact 4 MiB bound")
	src.scripts.erase("scr0003")
	check(eng.vm == vm and vm._image() == caller_image and vm.pc == caller_pc and vm.stack == [100]
		and vm.ret_reg == 88 and vm.flags[99] == 1 and vm.active_bg == 12,
		"Scene preflight never installs an image or modifies caller execution")
	vm.run_steps(3, false, false)
	check(vm.script_id == 2 and vm.pc == 32 and vm.waiting_click, "resolve second named function and enter callee")
	check(vm.call_stack == [22] and vm.call_frames.size() == 1 and vm.call_frames[0] == PackedInt32Array([1, 0xf0123401, 22, 0, 2, 88]), "capture caller frame before target pop")
	check(vm.stack == [100] and vm.ret_reg == 0 and vm.flags[99] == 1 and vm.active_bg == 12, "preserve world, reset register")
	vm.resume_click()
	vm.run_steps(3, false, false)
	check(vm.script_id == 1 and vm.pc == 22 and vm.ret_reg == 88 and vm.call_stack.is_empty(), "restore caller identity, PC and register")
	check(vm.stack == [100, 43, 77], "restore saved depth and push return value")
	vm.run_steps(2, false, false)
	check(vm.stack == [100, 43] and vm.waiting_click and not vm.halted, "caller continues after result POP")
	for name in ["SCR0003::C", "SCR0002::Missing", "SCRx002::C"]:
		eng.load_scene("scr0001")
		vm.strings[1] = name
		vm.run_steps(2, false, false)
		check(vm.halted and vm.script_id == 1 and vm.call_stack.is_empty(), "refuse unresolved target " + name)
	# Two nested calls. The deepest callee overwrites then pops a cell
	# below both saved depths. Its RET must not invent a zero there.
	src.scripts["scr0001"] = image(1, {"A": PackedByteArray([1,0,1,0,0,0,7,0,2,0,0x49,0,0xf,0])}, ["SCR0002::B"])
	src.scripts["scr0002"] = image(2, {
		"B": PackedByteArray([1,0,1,0,0,0,7,0,2,0,0xe,0]),
		"C": PackedByteArray([1,0,43,0,0,0,2,0,0x49,0,0xe,0]),
	}, ["::C"])
	var p := TestPlayer.new()
	p.engine = eng
	p.vfs = vfs
	p.saves.configure("hy_call_%d" % OS.get_process_id(), "user://regression")
	eng.codec = ClassDB.instantiate("UrgalHyCodec")
	eng.load_scene("scr0001")
	vm.stack.append(100)
	vm.ret_reg = 88
	vm.run_steps(7, false, false)
	check(vm.script_id == 2 and vm.waiting_click and vm.call_stack == [22, 22] and vm.stack == [100], "nested named checkpoint with dormant cell")
	check(p.save_slot(0) == OK, "save active named calls")
	var blob := p.saves.read_bytes("SR00.sav")
	if not blob.is_empty():
		vm._popped_cells.erase(1)
		check(p.save_slot(0) == ERR_INVALID_DATA and p.saves.read_bytes("SR00.sav") == blob, "missing dormant cell cannot damage prior slot")
		vm._popped_cells[1] = 43
		var raw: PackedByteArray = eng.codec.call("range_decode", HySaveFormat.unpack_checkpoint(blob).native_slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
		check(raw.decode_s32(0xda0) == 1 and raw.decode_s32(0x9a0) == 43, "native SP excludes dormant cell but native array retains it")
		eng.vm = SR01ScriptVM.new()
		var initial := eng.vm
		var changed: PackedByteArray = src.scripts.scr0001.duplicate()
		changed.encode_u32(12, 7)
		var original: PackedByteArray = src.scripts.scr0001
		src.scripts.scr0001 = changed
		check(not p.load_slot(0) and eng.vm == initial, "reject changed outer caller checksum before replacing VM")
		src.scripts.scr0001 = original
		p.saves.write_bytes_atomic("SR01.sav", HySaveFormat.unpack_checkpoint(blob).native_slot)
		check(not p.load_slot(1) and eng.vm == initial, "native-only named slot lacks verified pause state")
		check(p.load_slot(0) and eng.vm != vm and eng.vm.waiting_click and eng.vm.stack == [100] and eng.vm.call_stack == [22, 22], "fresh VM rebuilds both caller images and wait")
		for state: SR01ScriptVM in [vm, eng.vm]:
			state.resume_click()
			state.run_steps(3, false, false)
			check(state.script_id == 1 and state.pc == 22 and state.stack == [100, 43, 0] and state.ret_reg == 88 and not state.has_named_call(), "same nested return including dormant cell and register")
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	p.audio_mgr.free()
	p.free()
	print("external call failures=", failures)
	quit(1 if failures else 0)
