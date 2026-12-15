extends SceneTree
## SR.exe 0x40 paints text; 0x49 alone requests a click.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


class ProbePlayer extends KogadoHyMainPlayer:
	func _render_current_state() -> void:
		pass


func _run() -> void:
	var p := ProbePlayer.new()
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	p._ensure_initialized()
	p._connect_vm_signals()
	p.app_state = KogadoHyMainPlayer.AppState.AVG
	vm.strings = PackedStringArray(["", "AAA", "BBB"])
	vm.code = PackedByteArray([
		1, 0, 1, 0, 0, 0, 0x40, 0, 0x41, 0,
		1, 0, 2, 0, 0, 0, 0x40, 0, 0x49, 0,
		0x44, 0, 0x43, 0, 0x49, 0,
	])
	p._step_vm_until_pause()
	check(vm.pc == 8 and not p.build_avg_render_state().waiting_click, "painting is not waiting for input")
	p._process(10.0)
	check(vm.pc == 18 and vm.message_buffer == "AAA\nBBB" and not vm.waiting_click, "next row reveals without input")
	p._process(10.0)
	check(vm.pc == 20 and vm.waiting_click, "pause only at explicit WAIT")
	p.advance_or_confirm()
	check(vm.pc == 22 and not vm.message_visible, "one confirm reaches hide")
	p._process(0.01)
	check(vm.pc == 24 and vm.message_visible, "show yields independently of clicks")
	p._process(0.01)
	check(vm.pc == 26 and vm.waiting_click, "standalone WAIT remains effective")
	vm.reset_execution()
	vm.code = PackedByteArray([1, 0, 1, 0, 0, 0, 0x40, 0, 0x49, 0, 0x44, 0])
	p._step_vm_until_pause()
	p.advance_or_confirm()
	check(vm.pc == 10 and vm.waiting_click and p.avg_visible_chars == 3.0, "early press only reveals")
	vm.reset_execution()
	p.avg_auto_mode = true
	p._step_vm_until_pause()
	p._process(10.0)
	check(vm.pc == 10 and vm.waiting_click, "reveal delta must not also consume AUTO delay")
	p._process(10.0)
	check(vm.pc == 12 and not vm.message_visible, "AUTO progresses after its own delay")
	p.free()
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("SR01 reveal/wait: failures=", failures)
	quit(1 if failures else 0)


func _real(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "isolated profile")
		return
	p.set_process(false)
	if (not p.engine.is_booted and p.boot_game(dir) != OK) or not p.start_side("dacapo"):
		check(false, "Da Capo boot")
		p.free()
		return
	await create_timer(0.1).timeout
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
	var vm := p.engine.vm
	p._process(0.025)
	var partial := p.avg_visible_chars
	check(partial > 10.0 and partial < vm.message_buffer.length(), "mid-reveal fixture")
	check(p.save_slot(0) == OK and p.load_slot(0), "mid-reveal save and load")
	vm = p.engine.vm
	check(vm.revealing_text and p.avg_visible_chars == partial, "restore fractional reveal position")
	check(vm.pc == 0x84 and vm.code.decode_u16(0x84) == 0x49 and not vm.waiting_click, "opening reveal before WAIT")
	check(Isolation.advance_a01_first_wait(p), "natural reveal enters first WAIT after a separate release")
	print("Natural completion PC=", vm.pc, " lines=", vm.dialogue_log.size())
	check(p.save_slot(0) == OK and p.load_slot(0), "explicit WAIT save and load")
	vm = p.engine.vm
	check(vm.waiting_click and not vm.revealing_text, "restore input state")
	check(Isolation.advance_a01_second_line(p), "one confirm and the mode switch start the second line")
	print("One confirm PC=", vm.pc, " lines=", vm.dialogue_log.size())
	p.advance_or_confirm()
	check(vm.pc == 0xae and vm.waiting_click and vm.dialogue_log.size() == 2, "early click reveals without skipping second WAIT")
	# A transient fade has no serializable previous frame. It cannot
	# overwrite a stable slot; loading that slot cancels the old fade.
	check(p.start_side("dacapo") and p.engine.vm.waiting_stage, "restart on fresh stage")
	check(p.save_slot(0) == ERR_UNAVAILABLE and p.load_slot(0), "in-flight fade cannot overwrite WAIT")
	p._process(2.0)
	check(p.engine.vm.waiting_click and p.engine.vm.pc == 0x86 and not p.surface_renderer.is_transition_active(),
		"no stale stage callback after replacing VM")
	await create_timer(0.1).timeout
	p.audio_mgr.stop_all()
	p.free()
	await create_timer(0.15).timeout
