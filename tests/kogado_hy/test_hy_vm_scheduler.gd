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
		check(vm.pc == 10 and vm.waiting_click, route + ": resume at expiry")
	for fps in [30, 60, 120, 144, 240]:
		vm.reset_execution()
		vm.code = PackedByteArray([1,0,0xe8,3,0,0, 0x48,0, 0x49,0])
		p._step_vm_until_pause()
		for frame in range(fps - 1):
			p._process(1.0 / float(fps))
		check(vm.wait_timer_ms > 0 and vm.pc == 8, "not early at %d Hz" % fps)
		p._process(1.0 / float(fps))
		check(vm.waiting_click and vm.pc == 10, "one second at %d Hz" % fps)
	vm.reset_execution()
	vm.strings = PackedStringArray(["","ABC"])
	vm.code = PackedByteArray([1,0,0xe8,3,0,0, 0x48,0, 1,0,1,0,0,0, 0x40,0, 0x49,0])
	p._step_vm_until_pause()
	p._process(1.0)
	check(vm.pc == 16 and vm.revealing_text and p.avg_visible_chars == 0.0, "elapsed wait is not spent twice on a new reveal")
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
