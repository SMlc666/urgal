extends SceneTree

func _initialize() -> void:
	print("=== Urgal Multi-Engine Registry & Auto-Detection Test ===")
	var sr_dir := OS.get_environment("URGAL_SR_DIR")
	var synthetic_hy := sr_dir.is_empty()
	if synthetic_hy:
		# Detection only: no original assets or archive bodies required.
		sr_dir = OS.get_cache_dir().path_join("urgal_mock_hy_%d" % OS.get_process_id())
		var err := DirAccess.make_dir_recursive_absolute(sr_dir.path_join("Song"))
		if err != OK:
			push_error("Unable to create synthetic Hy probe fixture: %s" % error_string(err))
			quit(1)
			return
		for archive_name in ["Script.pak", "SR.pak"]:
			var header := FileAccess.open(sr_dir.path_join(archive_name), FileAccess.WRITE)
			if header == null:
				push_error("Unable to write synthetic Hy probe archive header")
				quit(1)
				return
			header.store_string("HyPack")
			header.close()

	var reg := UrgalEngineRegistry.new()
	reg.register_engine("kogado_hy", func() -> UrgalEngine: return UrgalKogadoHyEngine.new())
	reg.register_engine("entis_gls", func() -> UrgalEngine: return UrgalEntisGlsEngine.new())
	assert(reg.list_engine_ids().size() == 2, "Expected 2 registered engines")

	# 1. Detect synthetic or original Symphonic Rain directory -> kogado_hy (confidence 1.0)
	var det_hy := reg.detect_game(sr_dir)
	assert(bool(det_hy["matched"]) and String(det_hy["engine_id"]) == "kogado_hy", "Failed to auto-detect kogado_hy")
	assert(float(det_hy["confidence"]) >= 0.99, "Unexpected kogado_hy confidence")
	print("[PASS] Auto-detected Symphonic Rain (%s) -> engine='%s' (conf=%.2f)" % [
		"synthetic headers" if synthetic_hy else "original", det_hy["engine_id"], det_hy["confidence"]])
	if synthetic_hy:
		for leaf in ["Script.pak", "SR.pak", "Song", ""]:
			DirAccess.remove_absolute(sr_dir.path_join(leaf) if not leaf.is_empty() else sr_dir)

	# 2. Detect mock EntisGLS directory (*.noa + *.csx) -> entis_gls (confidence 1.0)
	var mock_entis := OS.get_cache_dir() + "/urgal_mock_entis_game"
	DirAccess.make_dir_recursive_absolute(mock_entis)
	var f1 := FileAccess.open(mock_entis + "/archive.noa", FileAccess.WRITE)
	f1.store_string("Entis")
	f1.close()
	var f2 := FileAccess.open(mock_entis + "/start.csx", FileAccess.WRITE)
	f2.store_string("CSX")
	f2.close()

	var det_entis := reg.detect_game(mock_entis)
	assert(bool(det_entis["matched"]) and String(det_entis["engine_id"]) == "entis_gls", "Failed to auto-detect entis_gls")
	var eng2 := reg.create_engine("entis_gls")
	var comp := UrgalLayerCompositor.new()
	root.add_child(comp)
	eng2.bind_core(UrgalVFS.new(), UrgalSampleAudioClock.new(), comp, UrgalInputBus.new(), UrgalSaveSandbox.new())
	assert(eng2.boot(mock_entis) == OK, "EntisGLS adapter boot failed")
	var st2 := eng2.get_runtime_status()
	assert(st2["resolution"] == Vector2i(1280, 800) and int(st2["noa_count"]) == 1, "EntisGLS status mismatch")
	print("[PASS] Auto-detected EntisGLS mock -> engine='%s' (conf=%.2f, res=%s)" % [
		det_entis["engine_id"], det_entis["confidence"], str(st2["resolution"])
	])

	# 3. Verify main scene urgal_main.tscn loads cleanly
	var main_packed := load("res://scenes/urgal_main.tscn") as PackedScene
	assert(main_packed != null, "Failed to load urgal_main.tscn")
	var inst := main_packed.instantiate()
	assert(inst is UrgalLauncher, "urgal_main.tscn root is not UrgalLauncher")
	inst.free()
	print("[PASS] scenes/urgal_main.tscn instantiated cleanly")

	print("[ALL PASS] Urgal Multi-Engine Registry & Dual-Engine Verification!")
	quit(0)
