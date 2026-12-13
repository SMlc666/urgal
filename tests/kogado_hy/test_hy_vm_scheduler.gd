extends SceneTree
## Production dispatch must preserve timed phases and resume exhausted batches.
class ProbePlayer extends KogadoHyMainPlayer:
	var frames: Array = []
	func _render_current_state() -> void:
		frames.append([engine.vm.pc, engine.vm.wait_timer_ms])

var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	var p := ProbePlayer.new()
	p._ensure_initialized()
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	var vm := p.engine.vm
	for route in ["click", "choice", "choice-row", "map", "rhythm"]:
		p.app_state = p.AppState.AVG
		vm.reset_execution()
		vm.code = PackedByteArray([1,0,0xe8,3,0,0, 0x48,0, 0x49,0])
		p.frames.clear()
		match route:
			"click":
				vm.waiting_click = true
				p._handle_key(KEY_ENTER)
			"choice", "choice-row":
				vm.active_choices = PackedStringArray(["first"])
				vm.waiting_choice = true
				if route == "choice-row":
					p._actions.avg({"type": "choice", "index": 0})
				else:
					p.advance_or_confirm()
			"map":
				vm.waiting_map = true
				p.app_state = p.AppState.MAP_SELECT
				check(p._actions.choose_map(0), "map choice accepted")
			"rhythm":
				vm.waiting_rhythm = true
				p.app_state = p.AppState.MUSICU
				p.musicu_return_to_avg = true
				p.finish_musicu_session(true)
		check(p.frames.has([8, 1000]) and vm.pc == 8 and vm.wait_timer_ms == 1000, route + ": present full timer before next click")
		p.advance_or_confirm()
		p._process(0.999)
		check(vm.pc == 8 and vm.wait_timer_ms == 1, route + ": wait is not a click")
		p._process(0.001)
		check(vm.pc == 8 and vm.pause_ticks == 0 and not vm.step(), "zero remains blocked")
		p._process(1.0 / 30.0)
		check(vm.pc == 8 and vm.pause_phase == vm.Pause.RELEASED and not vm.step(), "unlock does not dispatch")
		p._process(1.0 / 30.0)
		check(vm.pc == 10 and vm.waiting_click, route + ": resume after unlock")
	p.engine.profile = SrTitleProfile.new()
	# A stage fade owns the controller before the script can even issue
	# its next timer. Exercise different refresh rates and a modal pause.
	for row in [[1, 32], [2, 16], [3, 32]]:
		for fps in [30, 60, 120]:
			vm.reset_execution()
			vm.code = PackedByteArray([1,0,row[0],0,0,0, 0x64,0, 1,0,0xe8,3,0,0, 0x48,0, 0x49,0])
			p._last_committed_stage_state = {"bg_id": -2, "chars": [-1, -1, -1]}
			p._step_vm_until_pause()
			var tag := "transition %d at %d Hz" % [row[0], fps]
			check(vm.pc == 8 and vm.wait_timer_ms == 0 and not vm.step(), tag + ": stage is a barrier")
			p.app_state = p.AppState.CONFIG_MENU
			p._process(2.0)
			p.app_state = p.AppState.AVG
			check(vm.pc == 8 and p.surface_renderer.is_transition_active(), tag + ": modal suspends fade")
			for i in range(row[1] * fps / 30 - 1):
				p._process(1.0 / float(fps))
			check(vm.pc == 8 and vm.wait_timer_ms == 0, tag + ": no early timer")
			p._process(1.0 / float(fps))
			check(vm.pc == 16 and vm.wait_timer_ms == 1000 and not p.surface_renderer.is_transition_active(),
				tag + ": timer starts whole after fade")
			p._process(1.0)
			check(vm.pc == 16 and vm.pause_ticks == 0 and not vm.step(), "zero remains blocked")
			p._process(1.0 / 30.0)
			check(vm.pc == 16 and vm.pause_phase == vm.Pause.RELEASED and not vm.step(), "unlock does not dispatch")
			p._process(1.0 / 30.0)
			check(vm.pc == 18 and vm.waiting_click, tag + ": timer alone releases click")
	# Held input, analysis fast-forward, and modal actions cannot dispatch
	# through an active fade. Skip can shorten it only when unprotected.
	for protected in [true, false]:
		vm.reset_execution()
		vm.dispatch_override = protected
		p.avg_skip_mode = true
		p._step_vm_until_pause()
		if protected:
			var enter := InputEventKey.new()
			enter.keycode = KEY_ENTER
			enter.pressed = true
			p._input(enter)
			enter.echo = true
			p._input(enter)
			var ctrl := InputEventKey.new()
			ctrl.keycode = KEY_CTRL
			ctrl.physical_keycode = KEY_CTRL
			ctrl.location = KEY_LOCATION_LEFT
			ctrl.pressed = true
			p._input(ctrl)
			p._process(0.5)
			check(vm.run_steps(1, true) == 0 and vm.pc == 8 and vm.waiting_stage and p.avg_skip_mode
				and p._forms.ctrl_skip_held() and not p._skip_unprotected(),
				"protected stage ignores held skip, repeated confirmation and analysis driver")
			ctrl.pressed = false
			p._input(ctrl)
			check(p.avg_skip_mode and not p._forms.ctrl_skip_held(), "protected Ctrl release preserves the latch")
			p._process(1.0)
		check(vm.pc == 16 and vm.wait_timer_ms == 1000 and not vm.waiting_stage,
			"skip does not charge elapsed transition time to the next timer")
	p.avg_skip_mode = false
	p.engine.profile = HyTitleProfile.new()
	vm.reset_execution()
	p._last_committed_stage_state = {"bg_id": -2, "chars": [-1, -1, -1]}
	p._step_vm_until_pause()
	check(vm.pc == 16 and vm.wait_timer_ms == 1000 and not vm.waiting_stage,
		"generic Hy does not inherit SR stage numbering")
	p.surface_renderer.set_transition_progress(1.0)
	for fps in [30, 60, 120, 144, 240]:
		vm.reset_execution()
		vm.code = PackedByteArray([1,0,0xe8,3,0,0, 0x48,0, 0x49,0])
		p._step_vm_until_pause()
		for frame in range(fps - 1):
			p._process(1.0 / float(fps))
		check(vm.wait_timer_ms > 0 and vm.pc == 8, "not early at %d Hz" % fps)
		p._process(1.0 / float(fps))
		check(vm.pc == 8 and vm.pause_ticks == 0 and not vm.step(), "zero remains blocked")
		p._process(1.0 / 30.0)
		check(vm.pc == 8 and vm.pause_phase == vm.Pause.RELEASED and not vm.step(), "unlock does not dispatch")
		p._process(1.0 / 30.0)
		check(vm.waiting_click and vm.pc == 10, "timer dispatch at %d Hz" % fps)
	# A short wait rounds down to one tick. A delayed frame can unblock
	# the controller, but it cannot run the next instruction in that update.
	for ms in [0, 1, 65]:
		vm.reset_execution()
		vm.code = PackedByteArray([1,0,ms,0,0,0, 0x48,0, 0x49,0])
		p._step_vm_until_pause()
		check(vm.pc == 8 and vm.pause_ticks == 1, "minimum tick for %d ms" % ms)
		p._process(0.3)
		check(vm.pc == 8 and not vm.step(), "late frame only unlocks")
		p._process(1.0 / 60)
		check(vm.pc == 8, "sub-tick cannot dispatch")
		p._process(1.0 / 60)
		check(vm.waiting_click and vm.pc == 10, "next whole tick dispatches")
	vm.reset_execution()
	vm.strings = PackedStringArray(["","ABC"])
	vm.code = PackedByteArray([1,0,0xe8,3,0,0, 0x48,0, 1,0,1,0,0,0, 0x40,0, 0x49,0])
	p._step_vm_until_pause()
	p._process(1.0)
	check(vm.pc == 8 and vm.pause_ticks == 0 and not vm.step(), "zero remains blocked")
	p._process(1.0 / 30.0)
	check(vm.pc == 8 and vm.pause_phase == vm.Pause.RELEASED and not vm.step(), "unlock does not dispatch")
	p._process(1.0 / 30.0)
	check(vm.pc == 16 and vm.revealing_text and p.avg_visible_chars == 0.0, "elapsed wait is not spent twice on a new reveal")
	vm.reset_execution()
	vm.novel_mode = true
	vm.code = PackedByteArray([1,0,1,0,0,0, 0x40,0, 0x49,0])
	p._step_vm_until_pause()
	p.advance_or_confirm()
	check(vm.pc == 8 and vm.dialogue_log.is_empty() and p.save_slot(0) == ERR_UNAVAILABLE,
		"pending Novel output cannot be skipped or saved without its text")
	p.app_state = p.AppState.CONFIG_MENU
	p._process(1.0)
	p.app_state = p.AppState.AVG
	for i in range(6):
		check(p.build_avg_render_state().novel_step == i and vm.message_buffer.is_empty(),
			"opening step %d is visible before text" % i)
		p._process(0.1)
	check(vm.message_buffer.is_empty() and not vm.revealing_text, "unlock without append")
	p._process(1.0 / 30)
	check(vm.message_buffer == "ABC" and vm.revealing_text and vm.dialogue_log.size() == 1,
		"exactly one deferred append")
	vm.reset_execution()
	vm.code.resize(0)
	vm.code.append_array(PackedByteArray([0x43,0]))
	vm.code.resize(2 + 2 * 130)
	vm.code.append_array(PackedByteArray([0x49,0, 0x49,0]))
	p._step_vm_until_pause()
	check(vm.visibility_yield and vm.pc == 2, "preserve visibility boundary")
	p._process(0.01)
	check(vm.pc == 130 and not vm.waiting_click, "bounded dispatch after visibility change")
	p.app_state = p.AppState.CONFIG_MENU
	p._process(0.2)
	check(vm.pc == 130, "modal suspends pending work")
	p.app_state = p.AppState.AVG
	p._process(0.01)
	check(vm.pc == 258 and not vm.waiting_click, "second budget without user input")
	p._process(0.01)
	check(vm.pc == 264 and vm.waiting_click, "budget resumes to authored pause")
	p._process(0.01)
	check(vm.pc == 264 and vm.waiting_click, "never consume an explicit wait")
	vm.reset_execution()
	vm.code = PackedByteArray([0,0,0,0,0x49,0])
	p._step_vm_until_pause(1)
	var replacement := SR01ScriptVM.new()
	replacement.code = PackedByteArray([0x49,0])
	p.engine.vm = replacement
	p._process(0.01)
	check(replacement.pc == 0 and not replacement.waiting_click, "no stale budget callback on replacement VM")
	p.free()
	print("hy_vm_scheduler: failures=", failures)
	quit(1 if failures else 0)
