extends SceneTree

# Read the actual top-level dispatch labels so an unused opcode cannot look
# implemented merely because the bounded runtime smoke never reaches it.
func _dispatch_cases() -> Dictionary:
	var source := FileAccess.get_file_as_string("res://engines/kogado_hy/sr01_vm.gd")
	var start := source.find("\n\tmatch op:\n", source.find("func step()"))
	var stop := source.find("\n\t\t_:\n", start)
	if start < 0 or stop <= start:
		return {}
	var pattern := RegEx.create_from_string("(?m)^\\t\\t(0x[0-9A-Fa-f]+(?:, 0x[0-9A-Fa-f]+)*):")
	var cases := {}
	for matched in pattern.search_all(source.substr(start, stop - start)):
		for label in matched.get_string(1).split(", "):
			cases[label.hex_to_int()] = true
	return cases


func _initialize() -> void:
	print("=== SR01 original script opcode inventory, bounded smoke and compositing ===")
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	assert(sr_dir != "", "Set URGAL_SR_DIR to Symphonic Rain SR directory")

	var vfs := UrgalVFS.new()
	var clock := UrgalSampleAudioClock.new()
	var comp := UrgalLayerCompositor.new()
	root.add_child(comp)
	var eng := UrgalKogadoHyEngine.new()
	eng.bind_core(vfs, clock, comp, UrgalInputBus.new(), UrgalSaveSandbox.new())
	assert(eng.boot(sr_dir) == OK, "Engine boot failed")

	var cases := _dispatch_cases()
	if cases.is_empty():
		printerr("[FAIL] Cannot identify the VM dispatch labels")
		quit(1)
		return
	var script_count := 0
	var function_count := 0
	var static_insns := 0
	var observed := {}
	var total_steps := 0
	var total_dialogues := 0
	for ep in vfs.list_entries("Script"):
		var name := ep.get_file()
		if not name.begins_with("scr"):
			continue
		var raw := vfs.read_bytes(ep)
		var vm := SR01ScriptVM.new()
		if not vm.load_script(raw) or vm.functions.size() != raw.decode_u32(36):
			printerr("[FAIL] Cannot parse all functions in ", name)
			quit(1)
			return
		script_count += 1
		for f in vm.functions:
			var pc: int = f.entry_pc
			var limit: int = f.end_pc
			if pc < 0 or limit < pc or limit > vm.code.size():
				printerr("[FAIL] Invalid function bounds in ", name)
				quit(1)
				return
			function_count += 1
			while pc + 2 <= limit:
				var op := vm.code.decode_u16(pc)
				if not cases.has(op):
					printerr("[FAIL] No VM dispatch case for 0x%02X in %s at %d" % [op, name, pc])
					quit(1)
					return
				observed[op] = true
				static_insns += 1
				pc += 6 if op in SR01ScriptVM.IMM32_OPCODES else 2
			if pc != limit:
				printerr("[FAIL] Truncated instruction in ", name, " at function end")
				quit(1)
				return
		total_steps += vm.run_steps(1500, true)
		total_dialogues += vm.dialogue_log.size()
		if not vm.unimplemented_opcodes.is_empty():
			printerr("[FAIL] Smoke hit unknown opcodes in ", name, ": ", vm.unimplemented_opcodes)
			quit(1)
			return
	if script_count != 185:
		printerr("[FAIL] Expected 185 scripts, got ", script_count)
		quit(1)
		return
	print("[PASS] %d scripts, %d functions, %d encoded instructions, %d distinct opcodes with dispatch cases" % [
		script_count, function_count, static_insns, observed.size()
	])
	print("[PASS] Bounded smoke: %d executed instructions, %d dialogues, 0 unknown opcodes" % [total_steps, total_dialogues])

	# Compositing smoke; this is not a full original-pixel comparison.
	var fb := UrgalFramebuffer.new()
	root.add_child(fb)
	var renderer := HySurfaceRenderer.new()
	renderer.configure(vfs, fb)

	assert(renderer.composite_original_title(), "Failed to composite original SR/TitleBack + TitleStart")
	assert(renderer.composite_original_adv_frame("srbg010", true), "Failed to composite EvBG/srbg010 + SR/MesBack + SR/MesFrame")
	assert(renderer.composite_original_music_screen(), "Failed to composite original SR/MusicScreen")
	assert(renderer.apply_rule_wipe("srbg010", "FadeMask14_Windmill", 128), "Failed FadeMask14_Windmill rule wipe")
	assert(fb.surface.get_width() == 640 and fb.surface.get_height() == 480, "Framebuffer size mismatch")
	print("[PASS] Original SR.pak UI compositing (TitleBack, MesBack, MesFrame, MusicScreen, FadeMask14_Windmill) -> 640x480 OK")

	fb.queue_free()
	print("[ALL PASS] SR01 inventory, bounded dispatch smoke and asset compositing")
	quit(0)
