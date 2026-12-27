extends SceneTree
## Asset-free 0x4a span, player/mixer boundary, and SR10 byte regression.
class ProbePlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

class MixerSpy extends HyAudioManager:
	var played := []
	func play_voice_id(id: int, _dir: String, _script: int = 1, _profile: HyTitleProfile = null, _pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
		played.append(id)
		return null
	func play_se_id(id: int, _loop: bool = false, _pair: Vector2i = Vector2i.ZERO) -> AudioStreamWAV:
		played.append(id)
		return null

class Source extends RefCounted:
	var data := PackedByteArray()
	func has_entry(path: String) -> bool:
		return path == "scr0001"
	func read_entry(_path: String) -> PackedByteArray:
		return data

var failures := 0

func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1

func _initialize() -> void:
	var source := Source.new()
	var code := PackedByteArray([
		1,0,2,0,0,0, 0x4a,0, # a nonzero operand enables the override
		1,0,1,0,0,0, 0x40,0, 0x49,0,
		1,0,2,0,0,0, 0x4b,0, 1,0,3,0,0,0, 0x54,0, 0x49,0,
	])
	var data := PackedByteArray()
	data.resize(66)
	data.encode_u32(0, 0x31305253)
	data.encode_u32(8, 1)
	data.encode_u32(12, 0x11223344)
	data.encode_u32(28, 52)
	data.encode_u32(32, code.size() + 14)
	data.encode_u32(36, 1)
	data.encode_u32(40, code.size() + 66)
	data.encode_u32(44, 13)
	data.encode_u32(48, 1)
	data.encode_u32(52, code.size() + 14)
	data.encode_u16(56, 2)
	data.encode_u32(60, code.size())
	data[64] = 65
	data.append_array(code)
	data.append_array(PackedByteArray([13, 0]))
	data.append_array("0123456789".to_ascii_buffer())
	data.append(0)
	source.data = data
	var p := ProbePlayer.new()
	p.audio_mgr.free()
	var spy := MixerSpy.new()
	p.audio_mgr = spy
	p.vfs.mount_provider("Script", source)
	p.saves.configure("hy_override_%d" % OS.get_process_id(), "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.config_state.text_speed = 1
	check(p.start_new_game("scr0001"), "synthetic boot")
	var vm := p.engine.vm
	check(vm.get("dispatch_override") == true and vm.revealing_text and vm.stack.is_empty(), "nonzero operand protects current reveal")
	p._process(0.2)
	check(is_equal_approx(p.avg_visible_chars, 2.0), "speed 100 reveals two authored cells in six ticks")
	p.config_state.text_speed = 100
	p._process(0.2)
	check(is_equal_approx(p.avg_visible_chars, 4.0), "configuration change does not change protected speed")
	p.advance_or_confirm()
	check(vm.revealing_text and vm.pc == 30, "advance does not finish protected reveal")
	check(p.save_slot(0) == OK, "mid-span save")
	var blob := p.saves.read_bytes("SR00.sav")
	var raw: PackedByteArray = p.engine.codec.call("range_decode", HySaveFormat.unpack_checkpoint(blob).native_slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	check(raw[0x13e5] == 1, "native override byte")
	check(p.load_slot(0) and p.engine.vm.get("dispatch_override") == true and p.engine.vm.revealing_text, "load protected span")
	vm = p.engine.vm
	p.avg_skip_mode = true
	p._on_vm_audio("VOICE_PLAY", [7])
	p._on_vm_audio("SE_ONCE", [8])
	check(spy.played == [7, 8], "allow protected voice and SE despite skip")
	p._process(0.1)
	check(vm.revealing_text, "late skip cannot fast-forward protected reveal")
	p._process(1.0)
	check(vm.waiting_click and vm.get("dispatch_override") == false and vm.pc == 32, "0x49 resets before accepting a click")
	check(p.save_slot(1) == OK, "save explicit wait")
	blob = p.saves.read_bytes("SR01.sav")
	raw = p.engine.codec.call("range_decode", HySaveFormat.unpack_checkpoint(blob).native_slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
	check(raw[0x13e5] == 0, "reset reflected in native snapshot")
	# Observe the real scheduled Skip release at its normal delivery;
	# a user's ordinary confirmation intentionally cancels the button.
	p._process(p.SKIP_ADVANCE_DELAY)
	check(spy.played == [7, 8] and vm.pc == 50 and vm.waiting_click and p.avg_skip_mode,
		"scheduled Skip suppresses both plays without cancelling the selected mode")
	p.avg_skip_mode = false
	p._on_vm_audio("VOICE_PLAY", [9])
	check(spy.played == [7, 8, 9], "ordinary playback resumes after skip")
	# The direct dispatch probe is still a valid SR01 function. Reusing
	# the old function table with four unrelated raw bytes would correctly
	# fail before an opcode could read the supplied operands.
	var override_only := data.slice(0, 66)
	override_only.encode_u32(32, 18)
	override_only.encode_u32(40, 0)
	override_only.encode_u32(44, 0)
	override_only.encode_u32(48, 0)
	override_only.encode_u32(52, 18)
	override_only.encode_u32(60, 4)
	override_only.append_array(PackedByteArray([0x4a, 0, 0x4a, 0]))
	check(vm.load_script(override_only), "standalone override function parses")
	vm.stack.assign([0, -1])
	vm.step()
	check(vm.dispatch_override, "negative nonzero operand also enables override")
	vm.step()
	check(not vm.dispatch_override and vm.stack.is_empty(), "explicit zero clears override without waiting")
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	spy.free()
	p.free()
	quit(1 if failures else 0)
