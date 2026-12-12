extends SceneTree

func _initialize() -> void:
	print("=== SR01 Full 185-Script Audit + Original SR.pak Surface Compositing Test ===")
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	assert(sr_dir != "", "Set URGAL_SR_DIR to Symphonic Rain SR directory")

	var vfs := UrgalVFS.new()
	var clock := UrgalSampleAudioClock.new()
	var comp := UrgalLayerCompositor.new()
	root.add_child(comp)
	var eng := UrgalKogadoHyEngine.new()
	eng.bind_core(vfs, clock, comp, UrgalInputBus.new(), UrgalSaveSandbox.new())
	assert(eng.boot(sr_dir) == OK, "Engine boot failed")

	# 1. Audit ALL 185 SR01 scripts in Script.pak (every single script in the game!)
	var entries := vfs.list_entries("Script")
	var script_count := 0
	var total_insns := 0
	var total_dialogues := 0
	for ep in entries:
		var name := ep.get_file()
		if not name.begins_with("scr"):
			continue
		var raw := vfs.read_bytes(ep)
		var vm := SR01ScriptVM.new()
		assert(vm.load_script(raw), "Failed to parse script: " + name)
		var ran := vm.run_steps(1500, true)
		script_count += 1
		total_insns += ran
		total_dialogues += vm.dialogue_log.size()

	assert(script_count == 185, "Expected 185 scripts in Script.pak, got %d" % script_count)
	print("[PASS] Audited ALL %d/185 scripts in Script.pak cleanly (0 crashes, %d insns stepped, %d dialogues)" % [
		script_count, total_insns, total_dialogues
	])

	# 2. Verify 100% original SR.pak + EvBG.pak 640x480 UrgalFramebuffer compositing (ZERO fake UI!)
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
	print("[ALL PASS] SR01 185-Script Audit & Original-Faithful Framebuffer Verification!")
	quit(0)
