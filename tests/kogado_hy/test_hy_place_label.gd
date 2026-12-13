extends SceneTree

class Source extends RefCounted:
	func has_entry(path: String) -> bool:
		return path == "AvgPlace05"
	func read_entry(path: String) -> PackedByteArray:
		if not has_entry(path):
			return PackedByteArray()
		return UrgalSurface.new(100, 32, Color.RED).image.save_png_to_buffer()

var failures := 0

func check(ok: bool, label: String) -> void:
	print("[", "PASS" if ok else "FAIL", "] ", label)
	if not ok:
		failures += 1

func _initialize() -> void:
	var p := KogadoHyMainPlayer.new()
	p.vfs.mount_provider("SR", Source.new())
	p.framebuffer = UrgalFramebuffer.new()
	p.framebuffer.configure(640, 480)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var vm := p.engine.vm
	vm.place_id = 17
	vm.code = PackedByteArray([1,0,5,0,0,0,0x6c,0,0x49,0])
	vm.run_steps(3, false, false)
	check(vm.waiting_click and vm.stack.is_empty() and vm.place_id == 17 and vm.get("place_label_id") == 5, "0x6c writes only the label, not the map location")
	var img := p.framebuffer.surface.image
	for tick in range(80):
		if tick > 0:
			p._process(1.0 / 30.0)
		if tick in [0, 6, 8, 70, 72, 79]:
			p.surface_renderer.render_avg_frame(p.build_avg_render_state())
			var x := -100 if tick in [0,79] else 24 if tick in [6,72] else 65
			var pos := img.get_pixel(65, 65)
			check(pos == (Color.BLACK if x < 0 else Color.RED), "label visibility at tick %d" % tick)
			if x >= 0:
				check(img.get_pixel(x, 65) == Color.RED and img.get_pixel(x - 1, 65) == Color.BLACK and img.get_pixel(x, 64) == Color.BLACK, "label offset at tick %d" % tick)
	# 00433840 counts AVG ticks, not host render frames. Check elapsed
	# time at integer seconds; 144 Hz also exercises fractional remainder.
	for hz in [30, 60, 120, 144]:
		p._on_vm_stage("PLACE_LABEL", [5])
		for i in range(3 * hz):
			p._process(1.0 / hz)
			if i + 1 == hz or i + 1 == 2 * hz:
				check(p.avg_place_tick == 30 * ((i + 1) / hz), "same label phase at %d / %d" % [i + 1, hz])
		check(p.avg_place_tick == -1, "label eventually clears at %d Hz" % hz)
	p._on_vm_stage("PLACE_LABEL", [5])
	p._process(0.5)
	check(p.avg_place_tick == 15 and img.get_pixel(65, 65) == Color.RED, "catch-up crosses slide into hold and draws settled frame")
	p._process(2.2)
	check(p.avg_place_tick == -1 and img.get_pixel(65, 65) == Color.BLACK, "long frame crosses hold and clears last label pixels")
	p._on_vm_stage("PLACE_LABEL", [5])
	p._process(1.0 / 60.0)
	p._on_vm_stage("PLACE_LABEL", [5])
	p._process(1.0 / 60.0)
	check(p.avg_place_tick == 0, "new label discards old fractional tick")
	p.config_state.place_show = 0
	vm.pc = 0
	vm.resume_click()
	vm.run_steps(3, false, false)
	p.config_state.place_show = 1
	for _i in range(8):
		p._process(1.0 / 30.0)
	check(img.get_pixel(65, 65) == Color.BLACK, "re-enabling does not replay a suppressed command")
	var dir := OS.get_environment("URGAL_SR_DIR")
	if not dir.is_empty():
		_real(p, dir)
	p.framebuffer.free()
	p.audio_mgr.free()
	p.free()
	print("Place label failures=", failures)
	quit(1 if failures else 0)

func _real(p: KogadoHyMainPlayer, dir: String) -> void:
	p.vfs = UrgalVFS.new()
	p.engine.bind_core(p.vfs, p.clock, null, p.input_bus, p.saves)
	if p.engine.boot(dir) != OK:
		check(false, "boot")
		return
	p.surface_renderer = HySurfaceRenderer.new()
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p._connect_vm_signals()
	p.saves.configure("hy_place_%d" % OS.get_process_id(), "user://regression")
	for sample in [[4, 0x4b8, 5], [167, 0x1dae, 25]]:
		if p.engine.load_scene("scr%04d" % sample[0]).is_empty():
			check(false, "load scene")
			return
		var vm := p.engine.vm
		vm.pc = sample[1] - 6
		vm.run_steps(2, false, false)
		check(vm.get("place_label_id") == sample[2] and vm.stack.is_empty(), "real label id %d" % sample[2])
		for _i in range(8):
			p._process(1.0 / 30.0)
		var actual := p.framebuffer.surface.image.get_region(Rect2i(65, 65, 100, 32))
		var expected := UrgalSurface.new(100, 32, Color.BLACK)
		if sample[2] == 5:
			var art := UrgalSurface.from_bytes(p.vfs.read_bytes("SR/AvgPlace05"))
			expected.blit_alpha(art, Rect2i(0, 0, 100, 32), Vector2i.ZERO)
		else:
			check(not p.vfs.exists("SR/AvgPlace25"), "missing original art")
		check(actual.get_data() == expected.image.get_data(), "real rendered label region %d" % sample[2])
		if sample[2] == 5:
			check(p.save_slot(0) == OK, "save active label")
			var blob := p.saves.read_bytes("SR00.sav")
			var raw: PackedByteArray = p.engine.codec.call("range_decode", HySaveFormat.unpack_checkpoint(blob).native_slot.slice(4), HySaveFormat.SLOT_RAW_SIZE)
			check(raw.decode_s32(0x13e8) == 5, "native +13E8")
			p.avg_place_tick = -1
			check(p.load_slot(0) and p.engine.vm.place_label_id == 5 and p.avg_place_tick == 8, "resume mid-label")
	for name in p.saves.list_files():
		DirAccess.remove_absolute(p.saves.get_file_path(name))
	DirAccess.remove_absolute(p.saves.get_game_dir())
