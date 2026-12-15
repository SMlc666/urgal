extends SceneTree
## SR01 row replacement and typewriter regression, with optional Da Capo input.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func dispatch(vm: SR01ScriptVM, op: int, args: Array) -> void:
	vm.stack.assign([777])
	for arg in args:
		vm.stack.append(int(arg))
	vm.code = PackedByteArray([op, 0])
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack == [777], "stack mismatch for %02x" % op)


func _run() -> void:
	var vm := SR01ScriptVM.new()
	vm.strings = PackedStringArray(["", "A", "雨"])
	dispatch(vm, 0x47, [2, 8])
	dispatch(vm, 0x40, [1])
	check(vm.message_buffer == "\n".repeat(8) + "　　A", "placement on same row")
	check(vm.dialogue_log[0].text == "A", "no padding in history")
	vm.resume_click()
	dispatch(vm, 0x42, [])
	check(vm.message_buffer.is_empty() and not vm.waiting_click, "clear must not steal a click")
	dispatch(vm, 0x40, [1])
	vm.resume_click()
	dispatch(vm, 0x47, [1, 1])
	check(vm.message_buffer == "A\n　", "forward retains earlier rows")
	dispatch(vm, 0x40, [2])
	vm.resume_click()
	dispatch(vm, 0x47, [2, 1])
	check(vm.message_buffer == "A\n　　", "equal column replaces current row only")
	dispatch(vm, 0x47, [1, 1])
	check(vm.message_buffer == "\n　", "backwards column clears page")
	dispatch(vm, 0x47, [25, 15])
	var limit := "\n　" + "\n".repeat(14) + "　".repeat(25)
	check(vm.message_buffer == limit, "last valid position")
	for pos in [[26, 0], [0, 16], [0, -1], [-1, 0]]:
		dispatch(vm, 0x47, pos)
		check(vm.message_buffer == limit, "reject invalid position %s" % [pos])
	dispatch(vm, 0x47, [0, 0])
	check(vm.message_buffer.is_empty(), "backwards row resets page")
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		var p := KogadoHyMainPlayer.new()
		if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
			quit(1)
			return
		p.set_process(false)
		if (not p.engine.is_booted and p.boot_game(dir) != OK) or not p.start_side("dacapo"):
			check(false, "cannot start Da Capo")
		else:
			var live := p.engine.vm
			check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
			check(live.pc == 0x84 and live.novel_mode and live.message_buffer == "\n".repeat(8) + "　　" + live._get_str(1), "opening placement at 0x7a")
			check(p.avg_visible_chars == 10.0, "instant layout prefix")
			p.advance_or_confirm()
			check(live.pc == 0x84 and live.dispatch_override and live.revealing_text, "opening ignores early advance")
			check(Isolation.advance_a01_first_wait(p), "authored reveal reaches first WAIT after a separate release")
			check(Isolation.advance_a01_second_line(p), "one confirm and the mode switch start the second line")
			check(live.pc == 0xac and not live.novel_mode and live.message_buffer == live._get_str(2), "second message at origin")
			print("Da Capo second message PC: ", live.pc)
			await create_timer(0.08).timeout
			p.audio_mgr.stop_all()
		p.free()
		# The audio thread retires stopped WAV playback in real time.
		var deadline := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < deadline:
			await process_frame
	print("SR01 text position: failures=", failures)
	quit(1 if failures else 0)
