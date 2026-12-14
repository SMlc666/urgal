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


func _actor_opcode_stage_selectors(p: ProbePlayer, vm: SR01ScriptVM) -> void:
	var events := []
	var record := func(cmd, args):
		if cmd == "STAGE_DRAW":
			events.append(args)
	vm.stage_command.connect(record)
	for row in [[0x65, [4, 2, 1], [2, 3, 4], 2, 1, 16, false],
			[0x66, [2, 1], [2, 3, -1], 2, 1, 16, false],
			[0x65, [4, 2, 0], [2, 3, 4], 0, -1, 0, false],
			[0x66, [2, 0], [2, 3, -1], 0, -1, 0, false],
			[0x61, [1], [2, 3, 3], 1, 0, 32, false],
			[0x65, [4, 2, 1], [2, 3, 4], 2, 1, 0, true],
			[0x66, [2, 1], [2, 3, -1], 2, 1, 0, true]]:
		var tag := "actor stage opcode %02x operands %s skip %s" % [row[0], row[1], row[6]]
		var ticks := int(row[5])
		vm.reset_execution()
		p.avg_skip_mode = row[6]
		events.clear()
		vm.active_bg = -2
		vm.pending_bg = -3
		vm.active_chars.assign([1, 2, 3])
		vm.pending_chars.assign([2, 3, 3])
		vm._char_shift_mode = 1 # The center/trailing donors would match on an actor-only move.
		p.surface_renderer.stage_actors.reset()
		p.surface_renderer.commit_stage_actors(vm.active_chars)
		var center_donor = p.surface_renderer.stage_actors._slots[1]
		var trailing_donor = p.surface_renderer.stage_actors._slots[2]
		p._last_committed_stage_state = {"bg_id": -2, "stage_asset": -2, "chars": [1, 2, 3]}
		vm.code = PackedByteArray()
		for value in row[1]:
			var push := PackedByteArray([1, 0, 0, 0, 0, 0])
			push.encode_s32(2, int(value))
			vm.code.append_array(push)
		vm.code.append_array(PackedByteArray([row[0], 0]))
		var stage_end := vm.code.size()
		vm.code.append_array(PackedByteArray([1, 0, 0xe8, 3, 0, 0, 0x48, 0, 0x49, 0]))
		p._step_vm_until_pause()
		check(events.size() == 1 and events[0].slice(0, 4) == [-3, row[2], row[3], 0],
			tag + ": exact full-stage event, no actor transfer")
		check(vm.active_bg == -3 and vm.active_chars == row[2] and vm._char_shift_mode == 0
			and p._last_committed_stage_state.bg_id == -3, tag + ": background and actors commit together")
		check(p.surface_renderer.stage_actors._slots[0].actor_id == 2
			and p.surface_renderer.stage_actors._slots[0] != center_donor
			and p.surface_renderer.stage_actors._slots[1].actor_id == 3
			and p.surface_renderer.stage_actors._slots[1] != trailing_donor, tag + ": no donated actor records")
		if ticks > 0:
			var effect := p.surface_renderer._stage_effect
			check(effect != null and effect.kernel == row[4] and effect.ticks == ticks
				and effect.paint == HyStageTransition.Paint.UNIFORM, tag + ": correct existing uniform kernel/duration")
			check(vm.pc == stage_end and vm.waiting_stage and not vm.step(), tag + ": next opcode blocked")
			var midpoint := ticks >> 1
			p._process(midpoint / 30.0)
			p.surface_renderer.render_avg_frame(p.build_avg_render_state())
			check(p.framebuffer.surface.image.get_pixel(40, 180) == Color8(127, 127, 127), tag + ": uniform midpoint")
			p._process((midpoint - 1) / 30.0)
			check(vm.pc == stage_end and vm.waiting_stage and vm.wait_timer_ms == 0,
				tag + ": penultimate logical tick still owns dispatch")
			p._process(1.0 / 30.0)
		check(vm.pc == stage_end + 8 and vm.wait_timer_ms == 1000 and not vm.waiting_stage
			and not p.surface_renderer.is_transition_active(), tag + ": full next timer after fade or cut")
		p.surface_renderer.render_avg_frame(p.build_avg_render_state())
		check(p.framebuffer.surface.image.get_pixel(40, 180) == Color.WHITE, tag + ": terminal new background")
	p.avg_skip_mode = false
	vm.stage_command.disconnect(record)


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
	_actor_opcode_stage_selectors(p, vm)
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
