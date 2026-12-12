extends SceneTree
## Opt-in real-script witness: only the slot crosses between players.

class TestPlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass


func _initialize() -> void:
	var game_dir := OS.get_environment("URGAL_SR_DIR")
	if game_dir.is_empty() or not FileAccess.file_exists(game_dir.path_join("Script.pak")):
		printerr("Set URGAL_SR_DIR to the private original game directory.")
		quit(2)
		return
	var source := _player("write")
	var destination := _player("read")
	var failure := _check(source, destination, game_dir)
	for p in [source, destination]:
		for name in p.saves.list_files():
			DirAccess.remove_absolute(p.saves.get_file_path(name))
		DirAccess.remove_absolute(p.saves.get_game_dir())
		p.audio_mgr.free()
		p.free()
	if not failure.is_empty():
		printerr("FAIL hy_single_save_live: ", failure)
		quit(1)
		return
	print("PASS hy_single_save_live: one real a01 slot restores in a fresh player and matches three subsequent waits")
	quit(0)


func _player(suffix: String) -> TestPlayer:
	var p := TestPlayer.new()
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.saves.configure("hy_single_save_%d_%s" % [OS.get_process_id(), suffix], "user://regression")
	return p


func _check(source: TestPlayer, destination: TestPlayer, game_dir: String) -> String:
	if source.engine.boot(game_dir) != OK or not source.start_new_game("a01"):
		return "could not start a01"
	if destination.engine.boot(game_dir) != OK:
		return "destination did not boot"
	if not _wait_for_click(source):
		return "opening did not reach its first wait"
	source.advance_or_confirm()
	if not _wait_for_click(source) or source.engine.vm.pc == destination.engine.vm.pc:
		return "source did not advance beyond the destination’s initial state"
	var slot := "SR00.sav"
	if source.save_slot(0) != OK:
		return "could not write the opening slot"
	if source.saves.list_files() != PackedStringArray([slot]):
		return "the writer still needs more than one slot file"
	if not destination.saves.list_files().is_empty():
		return "destination was not empty"
	if DirAccess.copy_absolute(source.saves.get_file_path(slot), destination.saves.get_file_path(slot)) != OK:
		return "could not copy only the slot"
	destination.refresh_save_slots_meta()
	if not destination._listed_slot_exists(0) or not destination.load_slot(0):
		return "single file is not listed and loadable"
	if _state(source.engine.vm) != _state(destination.engine.vm):
		return "state diverged at the restored wait"
	for i in range(3):
		var previous_pc := source.engine.vm.pc
		for p in [source, destination]:
			p.advance_or_confirm()
			if not _wait_for_click(p):
				return "opening did not settle after a press at step %d" % i
		if source.engine.vm.pc == previous_pc or not source.engine.vm.waiting_click:
			return "opening did not reach the next dialogue wait at step %d" % i
		if _state(source.engine.vm) != _state(destination.engine.vm):
			return "state diverged after resuming at step %d" % i
	return ""


func _wait_for_click(p: TestPlayer) -> bool:
	for _tick in range(160):
		if p.engine.vm.waiting_click:
			return true
		p._process(0.125)
	return false


func _state(vm: SR01ScriptVM) -> Array:
	return [vm.script_id, vm.pc, vm.waiting_click, vm.stack.duplicate(), vm.call_frames.duplicate(true),
		vm.vars.duplicate(), vm.flags.duplicate(), vm.message_buffer, vm.dialogue_log.duplicate(true),
		vm.message_visible, vm.active_bg, vm.pending_bg, vm.active_chars.duplicate(true),
		vm.current_scene_alias]
