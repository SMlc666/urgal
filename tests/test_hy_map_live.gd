extends SceneTree
## Optional private resources. Exercise real mask setup and result consumption,
## not a claim that these flag states are reached on a complete route.
class Player extends KogadoHyMainPlayer:
	func _step_vm_until_pause(_limit: int = 64, _skip_waits: bool = false) -> void:
		# Stop after the caller's own DUP, SET_RET, POP.
		engine.vm.run_steps(3, false, false)

var p := Player.new()
var failures := 0

func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1


func _initialize() -> void:
	var dir := OS.get_environment("URGAL_SR_DIR")
	p.saves.configure("hy_map_%d" % OS.get_process_id(), "user://regression")
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	if dir.is_empty() or p.engine.boot(dir) != OK:
		quit(2)
		return
	p.framebuffer = UrgalFramebuffer.new()
	p.framebuffer.configure(640, 480)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p._connect_vm_signals()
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
		vm.place_id = 44
		vm.ret_reg = 73
		vm.run_steps(80, false, false)
		var saved_pc := vm.pc
		check(vm.event_log.back().get("mask", 0) == 1 << 9, "map event preserved tag 9")
		check(p.app_state == p.AppState.MAP_SELECT and vm.waiting_map and vm.effective_map_mask() == 1 << 9 and vm.stack.is_empty(), "script %d only tag 9" % sample[0])
		check(p.handle_logical_click(Vector2i(112, 434)) == "map_none" and vm.waiting_map and vm.pc == saved_pc, "disabled pin stays pending")
		var pt := Vector2i(539, 117)
		p.handle_logical_move(pt)
		check(p.map_hovered_place == 9 and p.handle_logical_click(pt) == "map_place_9" and p.app_state == p.AppState.AVG, "actual pin 9 hover and click")
		check(vm.pc == saved_pc + 6 and vm.ret_reg == 9 and vm.place_id == 44 and vm.stack.is_empty() and not vm.waiting_map, "caller consumed raw tag 9")
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	quit(1 if failures else 0)
