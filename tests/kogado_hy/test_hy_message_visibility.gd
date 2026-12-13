extends SceneTree
## SR.exe display changes yield to the dispatcher, not a click.

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var vm := SR01ScriptVM.new()
	vm.message_buffer = "keep"
	vm.code = PackedByteArray([0x44, 0, 0x43, 0, 0x43, 0, 0x44, 0, 0x44, 0, 0x49, 0])
	check(vm.run_steps(10, false, false) == 2 and vm.message_visible and vm.visibility_yield and not vm.waiting_click, "hidden→show only yields at change")
	check(vm.run_steps(10, false, false) == 2 and not vm.message_visible and vm.visibility_yield and not vm.waiting_click, "shown→hide only yields at change")
	check(vm.run_steps(10, false, false) == 2 and vm.waiting_click and not vm.visibility_yield, "duplicate hide reaches click")
	check(vm.message_buffer == "keep", "panel changes do not clear text")
	vm.reset_execution()
	vm.code = PackedByteArray([1, 0, 1, 0, 0, 0, 0x40, 0])
	vm.strings = PackedStringArray(["", "A"])
	vm.run_steps(2, false, false)
	check(vm.message_visible and vm.message_buffer == "A", "printing shows the panel")
	var p := KogadoHyMainPlayer.new()
	p.engine.vm = vm
	p.avg_mes_visible = false
	check(not p.build_avg_render_state().mes_visible and vm.message_visible, "user hide leaves script state intact")
	p.avg_mes_visible = true
	check(p.build_avg_render_state().mes_visible, "user can restore visible script panel")
	vm.message_visible = false
	check(not p.build_avg_render_state().mes_visible, "user restore cannot override script")
	p.audio_mgr.free()
	p.free()
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("SR01 visibility: failures=", failures)
	quit(1 if failures else 0)


func _real(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "Cannot isolate live test saves")
		p.free()
		return
	p.set_process(false)
	if (not p.engine.is_booted and p.boot_game(dir) != OK) or not p.start_side("dacapo"):
		check(false, "Da Capo boot")
		p.free()
		return
	var vm := p.engine.vm
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
	await create_timer(0.08).timeout # Let the mixer start opening voice before skipping ahead.
	# Start from the actual opening panel and probe a later, verified sequence.
	if vm.script_id != 1 or vm.code.decode_u16(0x2cc) != 0x49 or vm.code.decode_u16(0x2ce) != 0x44 or vm.code.decode_u16(0x2fe) != 0x43:
		check(false, "unexpected opening revision")
	else:
		vm.resume_click()
		vm.pc = 0x2cc
		p._step_vm_until_pause()
		check(vm.pc == 0x2ce and vm.waiting_click and p.build_avg_render_state().mes_visible, "opening wait")
		p.avg_visible_chars = vm.message_buffer.length()
		p.advance_or_confirm()
		for step in range(5, -1, -1):
			var state := p.build_avg_render_state()
			check(vm.pc == 0x2d0 and not vm.waiting_click and state.mes_visible and state.novel_panel_busy
				and state.novel_step == step, "hide step %d" % step)
			p._process(1.0 / 30)
		check(not p.build_avg_render_state().mes_visible and vm.pc == 0x2d0, "hidden before next dispatch")
		p._process(1.0 / 30)
		check(vm.pc == 0x2e0 and vm.wait_timer_ms == 2000, "next dispatch reaches first script timer")
		p._process(2.0)
		p._process(1.0 / 30)
		p._process(1.0 / 30)
		check(vm.pc == 0x2ee and vm.waiting_stage and vm.wait_timer_ms == 0, "stage before the second timer")
		p._process(32.0 / 30.0)
		check(vm.pc == 0x2f6 and vm.wait_timer_ms == 2000, "second script timer")
		p._process(2.0)
		p._process(1.0 / 30)
		p._process(1.0 / 30)
		check(vm.pc == 0x300 and not vm.novel_mode and vm.visibility_yield and p.build_avg_render_state().mes_visible, "MesWin show at 0x2fe yields")
		p._process(0.016)
		check(vm.pc == 0x30a and vm.message_buffer == vm._get_str(34), "next dispatch clears and prints")
		print("Da Capo visibility probe ended PC=", vm.pc)
	await create_timer(0.1).timeout
	p.audio_mgr.stop_all()
	p.free()
	await create_timer(0.15).timeout
