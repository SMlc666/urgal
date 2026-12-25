extends SceneTree
## Asset-free player-boundary regression. The synthetic script pauses twice.
## The second pause is inside a call; load into a fresh VM must not replay the first pause.
class TestPlayer extends KogadoHyMainPlayer:
	var failing_writer := preload("res://tests/failing_save_sandbox.gd").new()

	func _init() -> void:
		saves = failing_writer

	func _render_current_state() -> void:
		pass # Render does not participate in this checkpoint.

class ResumeMixer extends HyAudioManager:
	var loops := []
	func play_bgm_file_async(path: String, loop: bool = true, _on_ready: Callable = Callable(), _vm_owned: bool = false) -> bool:
		loops.append([path.get_file(), loop])
		return true
	func play_env_id(id: int, loop: bool = true, pair: Vector2i = Vector2i.ZERO, _fade_in: bool = false) -> AudioStreamWAV:
		loops.append([id, loop, pair])
		return null # Absent media must not invalidate a valid slot.

class Source extends RefCounted:
	var script_bytes := PackedByteArray()
	var reads := 0
	func has_entry(path: String) -> bool:
		return path == "scr0001"
	func read_entry(_path: String) -> PackedByteArray:
		reads += 1
		return script_bytes

var failures := 0
func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1

func make_script() -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(52 + 14)
	data.encode_u32(0, 0x31305253) # "SR01"
	data.encode_u32(8, 1)
	data.encode_u32(12, 0x13579bdf)
	data.encode_u32(28, 52)
	data.encode_u32(36, 1)
	data.encode_u16(56, 2)
	data[64] = 65 # one two-byte "A\0" name
	var instructions := PackedByteArray([
		0x49, 0,                    # 14: first click boundary
		0x06, 0, 8, 0, 0, 0,       # 16: call target 24, return 22
		0x0f, 0,                    # 22: halt
		0x01, 0, 37, 0, 0, 0,      # 24: push 37
		0x49, 0,                    # 30: save here (next PC 32)
		0x2a, 0,                    # 32: register = pop
		0x0e, 0,                    # 34: return
	])
	data.encode_u32(32, 14 + instructions.size())
	data.encode_u32(52, 14 + instructions.size())
	data.encode_u32(60, instructions.size())
	data.append_array(instructions)
	return data

func _initialize() -> void:
	# The mixer substitutes for media decoding but uses the real path resolver.
	var game_dir := DirAccess.create_temp("urgal-hy-vm-resume")
	if game_dir == null or game_dir.make_dir("BGM") != OK:
		push_error("could not prepare the isolated resume-audio fixture")
		quit(1)
		return
	var p := TestPlayer.new()
	p.audio_mgr.free()
	var mixer := ResumeMixer.new()
	p.audio_mgr = mixer
	var src := Source.new()
	src.script_bytes = make_script()
	p.vfs.mount_provider("Script", src)
	p.saves.configure("hy_vm_resume_%d" % OS.get_process_id(), "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	check(p.start_new_game("scr0001"), "synthetic script startup")
	p.engine.vm.resume_click()
	p.engine.vm.run_steps(12, false, false)
	var vm := p.engine.vm
	check(vm.pc == 32 and vm.waiting_click and vm.call_stack == [22] and vm.stack == [37], "nested click boundary")
	vm.rain_intensity = 137
	vm.rain_level = 2
	vm.flags[4] = 1
	vm.flags[511] = 1
	vm.vars[4] = -12345
	vm.vars[63] = 49
	vm.ret_reg = 23
	vm.dialogue_log.append({"speaker": "test", "text": "checkpoint"})
	vm.message_buffer = "checkpoint"
	vm.pending_bg = 8
	vm.pending_chars[2] = 11
	vm.active_bg = 7
	vm.active_chars[1] = 15
	vm.message_visible = true
	vm.novel_mode = false
	p.engine.game_dir = game_dir.get_current_dir()
	vm.text_speed = 1234
	vm.looping_bgm_id = 13
	vm.bgm_volume_pct = 37
	vm.voice_volume_pct = 53
	vm.pending_voice_pair = Vector2i(-50, 25)
	vm.se_volume_pct = 61
	vm.pending_se_pair = Vector2i(8, -4)
	vm.active_env_id = 12
	vm.env_volume_pct = 74
	vm.active_env_pair = Vector2i(9, -7)
	vm.pending_env_pair = Vector2i(-5, 11)
	vm.rain_volume_pct = 86
	check(p.save_slot(0) == OK, "write slot")
	p.system_data.set_global_flag(0x3D) # Global progress made after this slot.
	p.engine.vm = SR01ScriptVM.new()
	check(p.load_slot(0), "read slot into fresh VM")
	var resumed := p.engine.vm
	check(resumed.system_data == p.system_data and resumed.system_data.has_global_flag(0x3D),
		"slot load rebinds the current SRSys bank without rolling back global progress")
	check(mixer.loops == [["Track13.bgm", true], [12, true, Vector2i(9, -7)]], "resume BGM and active ENV, not pending placement")
	check(not p.system_data.unlocked_bgm.has(13), "restoring does not unlock music")
	mixer.loops.clear()
	var generation := mixer._async_generation
	check(resumed.message_visible and not resumed.novel_mode, "message panel restored")
	for key in HySaveFormat.CHANNEL_FIELDS.keys() + HySaveFormat.CHANNEL_PAIRS.keys():
		check(resumed.get(key) == vm.get(key), "restored channel field " + key)
	check(resumed.pc == 32 and resumed.waiting_click, "PC and click wait")
	check(resumed.executed_insns == 0 or resumed.executed_insns == vm.executed_insns, "no replay of first opcode")
	check(resumed.rain_intensity == 137 and resumed.rain_level == 2, "rain intensity and level")
	check(resumed.flags[4] == 1 and resumed.flags[511] == 1, "flag restored")
	check(resumed.vars[4] == -12345 and resumed.vars[63] == 49 and resumed.ret_reg == 23, "variables independent of flags and register")
	check(resumed.dialogue_log == vm.dialogue_log and resumed.message_buffer == vm.message_buffer, "visible checkpoint text")
	check(resumed.pending_bg == 8 and resumed.pending_chars[2] == 11, "pending stage")
	check(resumed.active_bg == 7 and resumed.active_chars[1] == 15, "active stage")
	check(resumed.stack == [37] and resumed.call_stack == [22], "operand and return stacks")
	for state: SR01ScriptVM in [vm, resumed]:
		state.resume_click()
		state.run_steps(2, false, false)
	check(resumed.ret_reg == 37 and resumed.pc == 22 and not resumed.halted, "same return and next PC as uninterrupted execution")
	check(resumed.pc == vm.pc and resumed.ret_reg == vm.ret_reg and resumed.halted == vm.halted, "execution parity after two instructions")
	var blob := p.saves.read_bytes("SR00.sav")
	var bytes: PackedByteArray = p.engine.codec.call("range_decode", HySaveFormat.unpack_checkpoint(blob).native_slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	check(bytes[0x13E0] == 0 and bytes[0x13E1] == 1, "message flags independent of background")
	check(bytes.decode_s32(0x1848) == 1234, "text speed independent of BGM gain")
	var native := [13, 37, 53, -50, 25, 61, 8, -4, 12, 74, 9, -7, -5, 11, -1, 86]
	for i in range(native.size()):
		check(bytes.decode_s32(0xE830 + i * 4) == native[i], "native audio word %d" % i)
	check(bytes[1] == 16 and bytes[64] == 128 and bytes.decode_s32(0x54) == -12345, "native bitfield and variable offsets")
	check(bytes.decode_s32(0x99c) == 37 and bytes.decode_s32(0xda0) == 1 and bytes.decode_s32(0x944) == 23, "native operand stack and register offsets")
	check(bytes.decode_s32(0x13b4) == 1 and bytes.decode_s32(0xdb4 + 8) == 22, "native caller frame")
	for field in [0xda8, 0xdac, 0xdb0, 0xda0, 0x13b4, 0xdb4 + 4]:
		var bad := bytes.duplicate()
		bad.encode_s32(field, 27 if field == 0xdac else 1000 if field != 0xdb0 else 1)
		var invalid := "SR10".to_ascii_buffer()
		invalid.append_array(p.engine.codec.call("range_encode", bad))
		p.saves.write_bytes_atomic("SR01.sav", invalid)
		check(not p.load_slot(1) and p.engine.vm == resumed and resumed.pc == 22, "reject invalid +0x%x without replacing live VM" % field)
	check(mixer.loops.is_empty() and mixer._async_generation == generation, "rejected slots leave mixer untouched")
	var changed := bytes.duplicate()
	changed.encode_s32(0xE830, -1)
	changed.encode_s32(0xE850, -1)
	changed.encode_s32(0x958, 48)
	var replacement := "SR10".to_ascii_buffer()
	replacement.append_array(p.engine.codec.call("range_encode", changed))
	var inner: PackedByteArray = HySaveFormat.unpack_checkpoint(blob).native_slot
	p.saves.write_bytes_atomic(p._companion_name("SR00.sav", inner), HySaveFormat.unpack_checkpoint(blob).state)
	p.saves.write_bytes_atomic("SR00.sav", replacement)
	check(p.load_slot(0) and p.engine.vm.rain_intensity == 48 and p.engine.vm.message_buffer.is_empty(), "replaced external slot ignores stale companion")
	check(p.engine.vm.call_stack == [22] and p.engine.vm.stack == [37] and p.engine.vm.vars[4] == -12345, "native-only restore uses original slot data")
	check(p.engine.vm.waiting_click, "native kind 1 re-enters the click wait")
	check(mixer.loops.is_empty() and mixer._async_generation != generation, "silent native slot cancels old playback without new loops")
	var live := p.engine.vm
	for sample in [[1, 1], [2, 0], [2, 1], [3, 1], [4, 1], [255, 0]]:
		var kind := int(sample[0])
		var snapshot := bytes.duplicate()
		snapshot[0] = kind
		snapshot[0xdb1] = sample[1]
		snapshot[0xe75c] = 65 # first of four 53-byte choice fields
		snapshot[0xe870 + 3] = 1 # map index 3
		snapshot.encode_s32(0xe880, 11)
		var slot_bytes := "SR10".to_ascii_buffer()
		slot_bytes.append_array(p.engine.codec.call("range_encode", snapshot))
		p.saves.write_bytes_atomic("SR02.sav", slot_bytes)
		var info := HySaveFormat.parse_slot(p.engine.codec, slot_bytes)
		if kind == 255:
			check(not info.ok, "unknown native kind rejected")
		else:
			check(info.ok and info.get("resume_kind") == kind and info.get("pending_result") == bool(sample[1]), "inspect native kind %d pending %d" % sample)
		check(not p.load_slot(2) and p.engine.vm == live and live.pc == 32 and live.stack == [37], "unsupported kind %d pending %d does not replace or advance VM" % sample)
		p.refresh_save_slots_meta()
		var row := p.save_slots_meta[2]
		check(not row.get("loadable", true) and not row.get("reason", "").is_empty() and not p._listed_slot_exists(2)
			and row.get("exists", false) == (kind != 255), "inspectable does not imply loadable: %d/%d" % sample)
		if kind == 4:
			check(row.get("reason") == "Type 4 N/A", "synthetic kind 4: unsupported, not a claim about original disk files")
	var before_audio := mixer._async_generation
	p.saves.write_bytes_atomic("SR03.sav", replacement)
	p.saves.write_bytes_atomic("SR05.sav", blob)
	src.reads = 0
	p.refresh_save_slots_meta()
	check(p.save_slots_meta[0].get("loadable", false) and p._listed_slot_exists(3) and p._listed_slot_exists(5) and src.reads == 1,
		"one script read across same-image rows per listing")
	check(p.engine.vm == live and mixer.loops.is_empty() and mixer._async_generation == before_audio,
		"listing causes no live VM or audio mutation")
	src.script_bytes.encode_u32(12, 42)
	p.refresh_save_slots_meta()
	check(not p._listed_slot_exists(0) and p.save_slots_meta[0].get("reason") == "Script N/A",
		"mismatched script is visible but cannot be selected")
	src.script_bytes = make_script()
	p.refresh_save_slots_meta()
	# A completed list scan must not lend its script image to commit.
	src.script_bytes.encode_u32(12, 42)
	src.reads = 0
	check(not p.load_slot(0) and src.reads == 1 and p.engine.vm == live
		and mixer._async_generation == before_audio, "commit rereads a script replaced after listing without mutating the live owner")
	src.script_bytes = make_script()
	p.refresh_save_slots_meta()
	p.app_state = p.AppState.LOAD_MENU
	p.save_selected_slot = 3
	p.saves.write_bytes_atomic("SR03.sav", blob)
	check(not p.load_slot(3) and p.engine.vm == live and p.save_selected_slot == -1
		and p.save_slots_meta[3].get("reason") == "Reselect" and mixer._async_generation == before_audio,
		"different valid file requires explicit reselection before commit")
	p.saves.write_bytes_atomic("SR03.sav", replacement)
	var side := p._companion_name("SR03.sav", replacement)
	p.saves.write_bytes_atomic(side, var_to_bytes({"version": 1}))
	check(not p.load_slot(3) and not p._listed_slot_exists(3) and p.save_slots_meta[3].get("reason") == "Bad state"
		and p.saves.read_bytes("SR03.sav") == replacement and p.engine.vm == live and mixer._async_generation == before_audio,
		"invalid companion disables row without writes or fallback")
	p.app_state = p.AppState.AVG
	p.engine.vm.waiting_click = false
	p.engine.vm.waiting_choice = true
	p.engine.vm.active_choices = PackedStringArray(["A", "B"])
	p.avg_selected_choice = 1
	check(p.save_slot(4) == OK and p.load_slot(4) and p.engine.vm.waiting_choice and not p.engine.vm.waiting_click and p.engine.vm.active_choices == PackedStringArray(["A", "B"]) and p.avg_selected_choice == 1, "Urgal checkpoint preserves pending selection")
	p.engine.vm.submit_choice(1)
	p.engine.vm.submit_choice(0)
	check(p.engine.vm.stack == [37, 1], "selection pushes one result only")
	for bg in [-2, -3, -1]:
		p.engine.vm.active_bg = bg
		p.engine.vm.pending_bg = -3 if bg == -2 else -2
		var expected_pending := p.engine.vm.pending_bg
		p.engine.vm.message_buffer = "stable"
		check(p.save_slot(3) == OK and p.load_slot(3) and p.engine.vm.active_bg == bg and p.engine.vm.pending_bg == expected_pending, "active and pending backgrounds %d" % bg)
		var slot := HySaveFormat.parse_slot(p.engine.codec, p.saves.read_bytes("SR03.sav"))
		check(slot.bg_id == (998 if bg == -2 else 999), "native black/white ids %d" % bg)
	var before := p.saves.read_bytes("SR03.sav")
	p.engine.vm.message_buffer = "not published"
	p.engine.vm.rain_intensity = 111
	p.failing_writer.fail_suffix = ".sav"
	check(p.save_slot(3) != OK and p.saves.read_bytes("SR03.sav") == before and p.load_slot(3) and p.engine.vm.message_buffer == "stable", "failed checkpoint write preserves old slot")
	p.failing_writer.fail_suffix = ""
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	p.audio_mgr.free()
	p.free()
	print("failures=", failures)
	quit(1 if failures else 0)
