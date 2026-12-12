extends SceneTree
## Optional private resources. Exercise real mask setup and result consumption,
## not a claim that these flag states are reached on a complete route.
class Player extends KogadoHyMainPlayer:
	func _step_vm_until_pause(_limit: int = 64, _skip_waits: bool = false) -> void:
		# Stop after the caller's own DUP, SET_RET, POP.
		engine.vm.run_steps(3, false, false)

var game := "hy_map_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
var p := Player.new()
var failures := 0

func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1


func boot() -> bool:
	var dir := OS.get_environment("URGAL_SR_DIR")
	p.saves.configure(game, "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	if dir.is_empty() or p.engine.boot(dir) != OK:
		return false
	p.framebuffer = UrgalFramebuffer.new()
	p.framebuffer.configure(640, 480)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p._connect_vm_signals()
	return true


func _initialize() -> void:
	if not boot():
		quit(2)
		return
	var panel := p.extra_ui_renderer
	check(panel.hit_test_map(Vector2i(130, 158), (1 << 5) | (1 << 8), -1) == 8 and panel.hit_test_map(Vector2i(130, 158), 1 << 5, -1) == 5, "topmost visible overlapping pin wins")
	check(panel.hit_test_map(Vector2i(539, 102), 1 << 9, -1) == -1 and panel.hit_test_map(Vector2i(539, 102), 1 << 9, 9) == 9, "real normal and focus alpha differ")
	for sample in [[8, 1430], [9, 426], [10, 492], [11, 924]]:
		if p.engine.load_scene("scr%04d" % sample[0]).is_empty():
			check(false, "load script")
			continue
		var vm := p.engine.vm
		vm.pc = sample[1]
		vm.flags.fill(0)
		vm.flags[72] = 1
		vm.place_id = 4
		vm.ret_reg = 73
		vm.run_steps(80, false, false)
		var saved_pc := vm.pc
		check(vm.event_log.back().get("mask", 0) == 1 << 9, "map event preserved tag 9")
		check(p.app_state == p.AppState.MAP_SELECT and vm.waiting_map and vm.effective_map_mask() == 1 << 9 and vm.stack.is_empty(), "script %d only tag 9" % sample[0])
		check(p.save_slot(7) == OK, "port checkpoint at actual MAP")
		# Reconstruct native bytes at the real post-MAP PC before submitting.
		# This is not a save produced by SR.exe or the Urgal writer.
		var slot := HySaveFormat.build_slot(p.engine.codec, 11, 1, 10, 0, 100, vm.script_id, saved_pc, {72: 1}, {
			"script_checksum": vm.script_checksum, "ret_reg": vm.ret_reg,
			"bg_id": vm.active_bg, "pending_bg": vm.pending_bg, "chars": vm.active_chars,
			"pending_chars": vm.pending_chars})
		var raw: PackedByteArray = p.engine.codec.call("range_decode", slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
		# Native display and history are independent of the pending answer.
		raw[0x14F1] = 0x82
		raw[0x14F2] = 0xA0
		raw[0x184C] = 0x82
		raw[0x184D] = 0xA2
		raw[0] = 3
		raw[0xdb1] = 1
		raw.encode_s32(0x13b8, 4)
		for tag in range(16):
			raw[0xe870 + tag] = int(vm.map_enabled[tag])
		var blob := "SR10".to_ascii_buffer()
		blob.append_array(p.engine.codec.call("range_encode", raw))
		answer(vm, saved_pc)
		var loaded := p.saves.write_bytes_atomic("SR00.sav", blob) == OK and p.load_slot(0)
		check(loaded and p.engine.vm != vm and p.engine.vm.pc == saved_pc and p.engine.vm.event_log.is_empty()
			and p.engine.vm.map_enabled == vm.map_enabled and p.engine.vm.waiting_map and p.engine.vm.ret_reg == 73, "native reconstruction, no MAP replay")
		if not loaded:
			continue
		check(p.engine.vm.message_buffer == "あ" and p.engine.vm.native_history == PackedStringArray(["い"])
			and p.engine.vm.dialogue_log.is_empty() and p.engine.vm.pending_voice_id == -1, "map rows without voice or dialogue replay")
		answer(p.engine.vm, saved_pc)
		p.framebuffer.free()
		p.audio_mgr.free()
		p.free()
		p = Player.new()
		if not boot():
			quit(2)
			return
		var restored := p.load_slot(7)
		check(restored and p.engine.vm.script_id == sample[0] and p.engine.vm.pc == saved_pc
			and p.engine.vm.waiting_map and p.engine.vm.effective_map_mask() == 512
			and p.engine.vm.event_log.is_empty(), "fresh player restored one tag without replay")
		if restored:
			answer(p.engine.vm, saved_pc)
			check(not p.engine.vm.submit_map_choice(9) and p.engine.vm.stack.is_empty(), "ignore second answer")
	for name in DirAccess.get_files_at(ProjectSettings.globalize_path(p.saves.get_game_dir())):
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	quit(1 if failures else 0)


func answer(vm: SR01ScriptVM, saved_pc: int) -> void:
	check(p.handle_logical_click(Vector2i(112, 434)) == "map_none" and vm.waiting_map and vm.pc == saved_pc, "disabled pin stays pending")
	var pt := Vector2i(539, 117)
	p.handle_logical_move(pt)
	check(p.map_hovered_place == 9, "actual pin 9 hover")
	p._map_button(pt, true)
	p.handle_logical_move(Vector2i.ZERO)
	check(vm.pc == saved_pc and vm.waiting_map and p.map_hovered_place == 9, "capture freezes target without advancing")
	check(p._map_button(Vector2i(554, 117), false) == "map_none" and vm.waiting_map, "right edge cancels")
	p._map_button(pt, true)
	check(p._map_button(Vector2i(524, 102), false) == "map_place_9" and p.app_state == p.AppState.AVG, "transparent corner release submits captured tag")
	check(vm.pc == saved_pc + 6 and vm.ret_reg == 9 and vm.place_id == 4 and vm.stack.is_empty() and not vm.waiting_map, "caller consumed raw tag 9")
