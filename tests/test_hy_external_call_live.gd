extends SceneTree
# Optional private corpus test. Start at each literal target PUSH, not at
# script entry: this tests the call/return edges, not route reachability.
class TestPlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass
	func _connect_vm_signals() -> void:
		pass # This test drives scene transfers explicitly.

var player := TestPlayer.new()
var checkpoints := 0
var returned := 0
var scenes := 0
var callers := {}

func probe(eng: UrgalKogadoHyEngine, sid: int, pos: int, branch: int) -> bool:
	if eng.load_scene("scr%04d" % sid).is_empty():
		return false
	var vm := eng.vm
	vm.pc = pos - 6
	vm.ret_reg = 88
	vm.vars[4] = 3 if branch == 1 else 0
	vm.vars[3] = 3 if branch == 2 else 0
	vm.run_steps(2)
	if not vm.has_named_call() or vm.call_stack != [pos + 2]:
		return false
	var target := vm.script_id
	if target == 180:
		var requested := []
		var callback := func(alias: String) -> void:
			requested.append(alias)
			eng.load_scene(alias)
		vm.scene_requested.connect(callback)
		vm.run_steps(25)
		vm.scene_requested.disconnect(callback)
		if requested != [["b06", "ba01", "bl01"][branch]] or vm.halted or vm.has_named_call() or vm.script_id == target:
			return false
		scenes += 1
		return true
	if target not in [182, 183]:
		return false
	if target == 182:
		vm.run_steps(128, false, false)
		if not vm.waiting_click and vm.wait_timer_ms <= 0:
			return false
	if player.save_slot(0) != OK:
		return false
	eng.vm = SR01ScriptVM.new()
	if not player.load_slot(0) or eng.vm.pc != vm.pc or eng.vm.call_stack != vm.call_stack or eng.vm.wait_timer_ms != vm.wait_timer_ms or eng.vm.waiting_click != vm.waiting_click:
		return false
	vm = eng.vm
	checkpoints += 1
	for i in range(4096):
		if vm.halted or not vm.has_named_call():
			break
		vm.run_steps(1)
	if vm.halted or vm.script_id != sid or vm.pc != pos + 2 or vm.ret_reg != 88 or not vm.call_stack.is_empty() or vm.stack != [0, 0]:
		print("Unexpected return: ", vm.script_id, ":", vm.pc, " ",vm.stack)
		return false
	returned += 1
	return true

func _initialize() -> void:
	var vfs := player.vfs
	var eng := player.engine
	player.saves.configure("hy_call_real_%d" % OS.get_process_id(), "user://regression")
	eng.bind_core(vfs, player.clock, null, player.input_bus, player.saves)
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty() or eng.boot(sr_dir) != OK:
		quit(2)
		return
	var errors := 0
	for path in vfs.list_entries("Script"):
		if not path.get_file().begins_with("scr"):
			continue
		var src := SR01ScriptVM.new()
		if not src.load_script(vfs.read_bytes(path)):
			quit(3)
			return
		for fn in src.functions:
			var pos := int(fn.entry_pc)
			while pos + 2 <= fn.end_pc:
				var op := src.code.decode_u16(pos)
				if op == 7:
					callers[src.script_id] = true
					var before := scenes
					if pos < 6 or src.code.decode_u16(pos - 6) != 1 or not probe(eng, src.script_id, pos, 0):
						print("FAIL caller ", src.script_id, ":", pos)
						errors += 1
					elif scenes > before:
						for branch in [1, 2]:
							if not probe(eng, src.script_id, pos, branch):
								print("FAIL caller ",src.script_id, ":", pos, " branch=", branch)
								errors += 1
				pos += 6 if op in SR01ScriptVM.IMM32_OPCODES else 2
	for name in player.saves.list_files():
		DirAccess.remove_absolute(player.saves.get_file_path(name))
	DirAccess.remove_absolute(player.saves.get_game_dir())
	player.audio_mgr.free()
	player.free()
	print("CALL_EXT checkpoints=", checkpoints, " callers=", callers.size(), " returns=", returned, " scene transitions=", scenes, " errors=", errors)
	quit(0 if callers.size() == 11 and returned == 11 and scenes == 12 and errors == 0 else 1)
