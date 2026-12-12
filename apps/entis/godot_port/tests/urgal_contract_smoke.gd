extends SceneTree

func _initialize() -> void:
	print("=== EntisGLS-Godot Urgal Core API v1.0 Contract Smoke Test ===")

	# 1. Registry + Engine probe (root & system/ subdir)
	var reg := UrgalEngineRegistry.new()
	reg.register_engine("entis_gls", func() -> UrgalEngine: return UrgalEntisGlsEngine.new())
	assert(reg.list_engine_ids().size() == 1, "Expected entis_gls registered")

	var mock_game := OS.get_cache_dir() + "/entis_urgal_mock_game"
	DirAccess.make_dir_recursive_absolute(mock_game + "/system")
	var f1 := FileAccess.open(mock_game + "/system/system.noa", FileAccess.WRITE)
	f1.store_string("EntisMock")
	f1.close()
	var f2 := FileAccess.open(mock_game + "/yosuga.csx", FileAccess.WRITE)
	f2.store_string("Entis")
	f2.close()

	var det := reg.detect_game(mock_game)
	assert(bool(det["matched"]) and String(det["engine_id"]) == "entis_gls", "Auto-detect failed")
	assert(float(det["confidence"]) >= 0.99, "Confidence mismatch")
	print("[PASS] UrgalEngineRegistry auto-detected entis_gls (conf=%.2f)" % det["confidence"])

	# 2. Boot UrgalEntisGlsEngine with Core Layer 0 services
	var eng := reg.create_engine("entis_gls") as UrgalEntisGlsEngine
	var vfs := UrgalVFS.new()
	var clock := UrgalSampleAudioClock.new()
	var comp := UrgalLayerCompositor.new()
	root.add_child(comp)
	var ibus := UrgalInputBus.new()
	var sb := UrgalSaveSandbox.new()
	sb.configure("yosuga_no_sora_test", OS.get_cache_dir() + "/entis_urgal_saves")

	eng.bind_core(vfs, clock, comp, ibus, sb)
	assert(eng.boot(mock_game) == OK, "UrgalEntisGlsEngine.boot failed")
	var st := eng.get_runtime_status()
	assert(bool(st["booted"]) and st["resolution"] == Vector2i(1280, 800), "Runtime status mismatch")
	assert(eng.csx_vm != null, "CsxVm not instantiated")
	assert(vfs.exists("yosuga.csx"), "UrgalVFS physical mount lookup failed")
	print("[PASS] UrgalEntisGlsEngine booted: res=%s, noa_count=%d, csx_count=%d" % [
		str(st["resolution"]), int(st["noa_count"]), int(st["csx_count"])
	])

	# 3. UrgalCp932Decoder.decode compatibility
	var sjis := PackedByteArray([0x83, 0x88, 0x83, 0x58, 0x83, 0x4B]) # ヨスガ
	var txt := UrgalCp932Decoder.decode(sjis)
	assert(txt == "ヨスガ", "UrgalCp932Decoder.decode mismatch: " + txt)
	print("[PASS] UrgalCp932Decoder.decode('%s') OK" % txt)

	# 4. UrgalSaveSandbox atomic round-trip
	var sav := "COTOMI_SANDBOX_SAVE".to_utf8_buffer()
	assert(sb.write_bytes_atomic("slot01.dat", sav) == OK and sb.read_bytes("slot01.dat") == sav, "SaveSandbox mismatch")
	print("[PASS] UrgalSaveSandbox atomic write/read OK")

	# 5. Verify original adv_player.tscn still loads cleanly (0 regression)
	var adv_scene := load("res://scenes/adv_player.tscn") as PackedScene
	assert(adv_scene != null, "Failed to load res://scenes/adv_player.tscn")
	print("[PASS] Original scenes/adv_player.tscn intact & loadable")

	print("[ALL PASS] EntisGLS-Godot Urgal Core API v1.0 Contract Smoke Test!")
	print("PASS urgal_contract")
	quit(0)
