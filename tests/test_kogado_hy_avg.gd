extends SceneTree

func _initialize() -> void:
	print("=== Urgal Kogado Hy AVG + Stageu + Saves Live Test ===")
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	assert(sr_dir != "", "Set URGAL_SR_DIR to Symphonic Rain SR directory")

	var vfs := UrgalVFS.new()
	var clock := UrgalSampleAudioClock.new()
	var comp := UrgalLayerCompositor.new()
	root.add_child(comp)
	var ibus := UrgalInputBus.new()
	var sb := UrgalSaveSandbox.new()
	sb.configure("symphonic_rain", OS.get_cache_dir() + "/urgal_test_saves")

	var eng := UrgalKogadoHyEngine.new()
	eng.bind_core(vfs, clock, comp, ibus, sb)
	assert(eng.boot(sr_dir) == OK, "UrgalKogadoHyEngine.boot failed")
	assert(eng.mounted_paks.size() >= 4, "Expected >=4 mounted HyPack archives")

	# 1. Verify SR01 VM execution on live scr0001
	assert(eng.vm != null and eng.vm.script_id > 0 and eng.vm.strings.size() > 10, "scr0001 not loaded")
	var steps := eng.vm.run_steps(400, true)
	assert(steps > 50, "VM executed too few steps: %d" % steps)
	assert(eng.vm.dialogue_log.size() > 0, "Expected dialogue lines emitted from scr0001")
	print("[PASS] SR01 VM live scr0001: %d steps executed, %d dialogue lines, first='%s'" % [
		steps, eng.vm.dialogue_log.size(), String(eng.vm.dialogue_log[0]["text"]).substr(0, 32)
	])

	# 2. Verify the real Stage framebuffer and the VM intensity-to-tier path.
	var bg_entries := vfs.list_entries("EvBG")
	assert(bg_entries.size() > 0, "EvBG entries empty")
	var first_bg := bg_entries[0].get_file()
	var fb := UrgalFramebuffer.new()
	root.add_child(fb)
	var renderer := HySurfaceRenderer.new()
	renderer.configure(vfs, fb)
	renderer.blend_codec = eng.codec
	assert(comp.logical_size == Vector2i(640, 480), "Shared host geometry must remain configured")
	assert(preload("res://tests/kogado_hy/isolated_player.gd").smoke_stage_rain(renderer, first_bg),
		"Real Stage failed to decode EvBG or render the tier-2 rain state")
	assert(fb.surface.image.get_size() == Vector2i(640, 480), "Real Stage size mismatch")
	print("[PASS] Stage framebuffer live EvBG/%s decoded; generated intensity 100 selects tier 2 (38 drops/layer)" % first_bg)
	fb.queue_free()

	# 3. Verify SRSys.sav + SR00.sav round-trip inside SaveSandbox
	var sys_blob := HySaveFormat.build_srsys(eng.codec, [0, 1, 7, 42, 127], {0x34: true, 0x36: true, 0x3C: true}, {1: [[1, 6], [10, 12]]})
	assert(sb.write_bytes_atomic("SRSys.sav", sys_blob) == OK, "SRSys write failed")
	var sys_parsed := HySaveFormat.parse_srsys(eng.codec, sb.read_bytes("SRSys.sav"))
	assert(bool(sys_parsed["ok"]) and sys_parsed["cg_ids"] == [0, 1, 7, 42, 127], "SRSys round-trip mismatch")

	var slot_blob := HySaveFormat.build_slot(eng.codec, 11, 14, 18, 30, 150, 12, 0x4A2, {0: 1, 7: 85, 63: -1})
	assert(sb.write_bytes_atomic("SR00.sav", slot_blob) == OK, "SR00 write failed")
	var slot_parsed := HySaveFormat.parse_slot(eng.codec, sb.read_bytes("SR00.sav"))
	assert(bool(slot_parsed["ok"]) and slot_parsed["raw_size"] == 0x1D110 and slot_parsed["script_id"] == 12, "SR00 round-trip mismatch")
	print("[PASS] Save Codec live round-trip: SRSys.sav (%dB->%dB), SR00.sav (%dB->%dB)" % [
		sys_parsed["raw_size"], sys_parsed["compressed_size"],
		slot_parsed["raw_size"], slot_parsed["compressed_size"]
	])

	print("[ALL PASS] Urgal Kogado Hy AVG + Stageu + Saves!")
	quit(0)
