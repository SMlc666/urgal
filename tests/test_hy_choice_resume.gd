extends SceneTree
## Native kind 2 without a companion. No game files or user profile needed.
class Player extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

class Source extends RefCounted:
	func has_entry(path: String) -> bool:
		return path == "scr0001"
	func read_entry(_path: String) -> PackedByteArray:
		var data := PackedByteArray()
		data.resize(66)
		data.encode_u32(0, 0x31305253)
		data.encode_u32(8, 1)
		data.encode_u32(12, 0x13579bdf)
		data.encode_u32(28, 52)
		data.encode_u32(36, 1)
		data.encode_u16(56, 2)
		data[64] = 65
		# SEL, DUP, SET_RET, POP, GET_RET, WAIT. Saved PC follows SEL.
		var ops := PackedByteArray([0x78,0, 8,0, 0x2a,0, 2,0, 0x2b,0, 0x49,0])
		data.encode_u32(32, 14 + ops.size())
		data.encode_u32(52, 14 + ops.size())
		data.encode_u32(60, ops.size())
		data.append_array(ops)
		return data

var failures := 0
var p := Player.new()

func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1

func encode(raw: PackedByteArray) -> PackedByteArray:
	var blob := "SR10".to_ascii_buffer()
	blob.append_array(p.engine.codec.call("range_encode", raw))
	return blob

func rejected(blob: PackedByteArray, label: String) -> void:
	var old := p.engine.vm
	var pos := old.pc
	check(p.saves.write_bytes_atomic("SR01.sav", blob) == OK and not p.load_slot(1) and p.engine.vm == old and old.pc == pos, label)

func _initialize() -> void:
	p.vfs.mount_provider("Script", Source.new())
	p.saves.configure("hy_native_choice_%d" % OS.get_process_id(), "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	var base := HySaveFormat.build_slot(p.engine.codec, 11, 1, 10, 0, 100, 1, 16, {}, {
		"script_checksum": 0x13579bdf, "stack": [37], "ret_reg": 73})
	var raw: PackedByteArray = p.engine.codec.call("range_decode", base.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	raw[0] = 2
	raw[0xdb1] = 1
	raw[0xe75c] = 0x82
	raw[0xe75d] = 0xa0 # CP932 あ
	raw[0xe75c + 2 * 53] = 67
	raw[0xe75c + 3 * 53] = 68
	var blob := encode(raw)
	var bad := blob.duplicate()
	bad[0] = 0
	rejected(bad, "wrong header")
	rejected(blob.slice(0, blob.size() - 1), "truncated compressed snapshot")
	for item in [[0xdb1, 0], [0xdb1, 2], [0xda8, 1], [0xdac, 18], [0xe75d, 0]]:
		bad = raw.duplicate()
		bad[item[0]] = item[1]
		rejected(encode(bad), "invalid field %04x=%d" % item)
	bad = raw.duplicate()
	for i in range(53):
		bad[0xe75c + i] = 65
	rejected(encode(bad), "unterminated row must not read the next field")
	bad = raw.duplicate()
	bad.encode_s32(0xda0, 256)
	rejected(encode(bad), "no stack cell available for pending result")
	p.saves.write_bytes_atomic("SR00.sav", blob)
	var loaded := p.load_slot(0)
	check(loaded, "restore native choice")
	if loaded:
		var vm := p.engine.vm
		var receipts: Array[int] = []
		vm.choice_wait_consumed.connect(func(_epoch: int, slot: int) -> void: receipts.append(slot))
		check(vm.authored_choice_wait().is_empty(), "restored view has no executed authored offer")
		check(vm.pc == 16 and vm.waiting_choice and not vm.waiting_click and vm.active_choices == PackedStringArray(["あ", "", "C", "D"]) and p.avg_selected_choice == 0, "exact slots and initial cursor")
		p._handle_key(KEY_UP)
		check(p.avg_selected_choice == 0, "up does not wrap")
		p._handle_key(KEY_DOWN)
		check(p.avg_selected_choice == 2, "down skips empty slot")
		p._handle_key(KEY_UP)
		check(p.avg_selected_choice == 0, "up skips empty slot")
		for y in [20, 24]:
			p.handle_logical_click(Vector2i(100, 194 + y), MOUSE_BUTTON_LEFT)
			check(vm.waiting_choice and vm.stack == [37], "gap or empty slot is inert")
		vm.submit_choice(1)
		vm.submit_choice(4)
		check(vm.waiting_choice and vm.stack == [37], "invalid answers do not consume wait")
		vm.submit_choice(2)
		vm.submit_choice(3)
		check(not vm.waiting_choice and vm.stack == [37, 2] and vm.ret_reg == 73, "one answer, original slot id, register unchanged")
		check(receipts.is_empty(), "restored selection consumes normally without an authored receipt")
		vm.run_steps(5, false, false)
		check(vm.waiting_click and vm.ret_reg == 2 and vm.stack == [37, 2], "script, not input, assigns register")
		check(p.load_slot(0) and p.handle_logical_click(Vector2i(100, 194 + 72), MOUSE_BUTTON_LEFT) == "choice_3" and p.engine.vm.ret_reg == 3, "click fourth authored row")
		var live := SR01ScriptVM.new()
		live.code = PackedByteArray([0x78, 0])
		live.strings = PackedStringArray(["", "あ", "C", "D"])
		live.stack.assign([1, 0, 2, 3])
		live.step()
		check(live.active_choices == PackedStringArray(["あ", "", "C", "D"]), "live SEL uses the same authored row ids")
		live.submit_choice(3)
		check(live.stack == [3], "live SEL does not compact answer indexes")
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	p.audio_mgr.free()
	p.free()
	quit(1 if failures else 0)
