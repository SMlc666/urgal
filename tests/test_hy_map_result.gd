extends SceneTree
## Native 16-byte mask vs 10 addressable MapUnit tags, no original files.
## 426CD4..426D52; 42FAE4..42FB39; 42FEBC; 437135 -> 4249F4.
var errors := 0


func check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		errors += 1


func held(idx: int) -> SR01ScriptVM:
	var vm := SR01ScriptVM.new()
	vm.ret_reg = 73
	vm.place_id = 44
	vm.stack.assign([37, idx, 1])
	# MAP_CLEAR, MAP_SET, MAP, DUP, SET_RET, POP, GET_RET, WAIT
	vm.code = PackedByteArray([0x7d, 0, 0x7f, 0, 0x80, 0, 8, 0, 0x2a, 0, 2, 0, 0x2b, 0, 0x49, 0])
	vm.run_steps(3, false, false)
	return vm


func _initialize() -> void:
	check(SR01ScriptVM.new().map_enabled.count(true) == 0, "native reset clears all 16")
	var vm := held(9)
	check(vm.waiting_map and vm.pc == 6 and vm.map_enabled[9] and vm.map_enabled.count(true) == 1, "raw tag 9 before answer")
	vm.submit_map_choice(0)
	check(vm.waiting_map and vm.stack == [37], "disabled zero inert when tag 9 enabled")
	vm = held(9)
	vm.submit_map_choice(9)
	check(not vm.waiting_map and vm.stack == [37, 9] and vm.ret_reg == 73 and vm.place_id == 44, "raw tag not TN 8, stage and register unchanged")
	vm.run_steps(5, false, false)
	check(vm.waiting_click and vm.stack == [37, 9] and vm.ret_reg == 9, "script assigns register then tests answer")
	vm.submit_map_choice(9)
	check(vm.stack == [37, 9], "second submit inert")
	vm = held(15)
	vm.submit_map_choice(15)
	check(vm.waiting_map and vm.stack == [37], "reserved tag 15 never clickable")
	vm = held(15)
	vm.submit_map_choice(0)
	check(not vm.waiting_map and vm.stack == [37, 0] and not vm.map_enabled[0] and vm.map_enabled[15], "empty effective mask enables zero without altering snapshot")
	for invalid in [-1, 10, 16]:
		vm = held(9)
		vm.submit_map_choice(invalid)
		check(vm.waiting_map and vm.stack == [37], "invalid tag %d ignored" % invalid)
	vm = held(9)
	vm.run_steps(3, true, false)
	check(not vm.waiting_map and vm.ret_reg == 9 and vm.stack == [37], "headless auto-answer chooses an enabled tag")
	vm = held(9)
	vm.reset_execution()
	check(vm.map_enabled.count(true) == 0, "reset clears all flags")
	vm.code = PackedByteArray([0x7e, 0, 0x7f, 0, 0x80, 0])
	vm.stack.assign([5, 0])
	vm.run_steps(3, false, false)
	check(vm.map_enabled[15] and not vm.map_enabled[5] and vm.map_enabled.count(true) == 15, "all-on includes reserved bytes; disable one tag")
	vm.submit_map_choice(5)
	check(vm.waiting_map and vm.stack.is_empty(), "disabled tag inert")
	vm.submit_map_choice(6)
	check(vm.stack == [6] and not vm.waiting_map, "tag 6 is not its thumbnail 5")
	test_panel()
	quit(1 if errors else 0)


class Source extends RefCounted:
	func has_entry(path: String) -> bool:
		return path in ["MapPoint", "MapTN"]

	func read_entry(path: String) -> PackedByteArray:
		if path == "MapPoint":
			var pin := UrgalSurface.new(30, 120, Color.TRANSPARENT)
			pin.image.set_pixel(15, 15, Color.RED)
			pin.image.set_pixel(15, 45, Color.GREEN)
			pin.image.set_pixel(16, 45, Color.GREEN)
			return pin.image.save_png_to_buffer()
		if path == "MapTN":
			var tn := UrgalSurface.new(176, 1224, Color.BLACK)
			tn.image.set_pixel(0, 8 * 136, Color.BLUE)
			tn.image.set_pixel(0, 5 * 136, Color.YELLOW)
			return tn.image.save_png_to_buffer()
		return PackedByteArray()


func test_panel() -> void:
	var p := KogadoHyMainPlayer.new()
	p.framebuffer = UrgalFramebuffer.new()
	p.framebuffer.configure(640, 480)
	p.vfs.mount_provider("SR", Source.new())
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.extra_ui_renderer.configure(p.surface_renderer)
	p.engine.vm = held(9)
	p.open_map_select()
	check(p.save_slot(0) == ERR_UNAVAILABLE, "map checkpoint still unavailable")
	check(p.engine.vm.event_log == [{"op": "MAP", "mask": 1 << 9}], "event logs effective tag 9, not thumbnail 8")
	var img := p.framebuffer.surface.image
	var center := Vector2i(539, 117)
	check(img.get_pixelv(center) == Color.RED and img.get_pixel(112, 434) != Color.RED and img.get_pixel(22, 173) != Color.BLUE, "only enabled pin drawn, preview initially hidden")
	p.handle_logical_move(center + Vector2i.RIGHT)
	check(p.map_hovered_place == -1, "normal transparent pixel ignored")
	p.handle_logical_move(center)
	check(p.map_hovered_place == 9 and img.get_pixelv(center) == Color.GREEN and img.get_pixel(22, 173) == Color.BLUE, "tag 9 hover uses focus and thumbnail 8")
	p.handle_logical_move(center + Vector2i.RIGHT)
	check(p.map_hovered_place == 9, "current focus alpha used")
	for pt in [Vector2i(112, 434), Vector2i(524, 102)]:
		check(p.handle_logical_click(pt) == "map_none" and p.engine.vm.waiting_map, "disabled or transparent point rejected")
	check(p.handle_logical_click(center, MOUSE_BUTTON_RIGHT) == "map_none" and p.app_state == p.AppState.MAP_SELECT, "right-click does not dispatch")
	check(p.handle_logical_click(center) == "map_place_9" and p.app_state == p.AppState.AVG and p.engine.vm.stack == [37, 9] and p.engine.vm.ret_reg == 9, "left-click returns raw tag 9 to caller")
	for tag in [5, 6]:
		p.engine.vm = held(tag)
		p.open_map_select()
		p.handle_logical_move(Vector2i(124, 149) if tag == 5 else Vector2i(82, 140))
		check(p.map_hovered_place == tag and img.get_pixel(442, 173) == Color.YELLOW, "shared thumbnail for tag %d" % tag)
	p.engine.vm = held(15)
	p.open_map_select()
	check(img.get_pixel(112, 434) == Color.RED and p.handle_logical_click(Vector2i(112, 434)) == "map_place_0", "reserved-only raw mask has clickable fallback zero")
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
