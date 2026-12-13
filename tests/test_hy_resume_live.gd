extends SceneTree

class TestPlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass

func _initialize() -> void:
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty() or not FileAccess.file_exists(sr_dir.path_join("Script.pak")):
		printerr("Set URGAL_SR_DIR to a private directory containing Script.pak")
		quit(2)
		return
	var p := TestPlayer.new()
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	p.saves.configure("hy_resume_real_%d" % OS.get_process_id(), "user://regression")
	if p.engine.boot(sr_dir) != OK:
		quit(2)
		return
	var errors := 0
	for alias in ["a01", "t01"]:
		if not p.start_new_game(alias):
			quit(3)
			return
		for i in range(8):
			for _frame in range(256):
				if p.engine.vm.waiting_click:
					break
				p._process(0.125)
			if not p.engine.vm.waiting_click:
				print("FAIL: did not settle at click wait ", alias, ":", i)
				errors += 1
				break
			var vm := p.engine.vm
			if p.save_slot(1) != OK or not p.load_slot(1):
				print("FAIL: checkpoint ", alias, ":", i, " pc:",vm.pc," depth=", vm.stack.size())
				errors += 1
				break
			var loaded := p.engine.vm
			if vm.pc != loaded.pc or vm.stack != loaded.stack or vm.call_stack != loaded.call_stack or vm.dialogue_log != loaded.dialogue_log or vm.message_buffer != loaded.message_buffer or vm.active_chars != loaded.active_chars or vm.active_bg != loaded.active_bg or vm.pending_chars != loaded.pending_chars or vm.pending_bg != loaded.pending_bg or vm.rain_intensity != loaded.rain_intensity:
				print("FAIL: divergence ", alias, ":", i, " pc:", vm.pc," depth=", vm.stack.size(), " bg=", vm.active_bg,"/",loaded.active_bg," pend=",vm.pending_bg,"/",loaded.pending_bg)
				errors += 1
				break
			print("PASS: checkpoint ", alias, ":", i, " pc:",vm.pc," depth=", vm.stack.size())
			p.advance_or_confirm()
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
	p.audio_mgr.free()
	p.free()
	quit(errors)
