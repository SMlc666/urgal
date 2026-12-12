extends SceneTree

func _initialize() -> void:
	print("=== Urgal Core Layer 0+2 Contracts Test ===")

	# 1. UrgalVFS priority overlay test
	var vfs := UrgalVFS.new()
	var tmp_base := OS.get_cache_dir() + "/urgal_test_vfs_base"
	var tmp_patch := OS.get_cache_dir() + "/urgal_test_vfs_patch"
	DirAccess.make_dir_recursive_absolute(tmp_base)
	DirAccess.make_dir_recursive_absolute(tmp_patch)
	var f1 := FileAccess.open(tmp_base + "/hello.txt", FileAccess.WRITE)
	f1.store_string("BASE")
	f1.close()
	var f2 := FileAccess.open(tmp_patch + "/hello.txt", FileAccess.WRITE)
	f2.store_string("PATCH")
	f2.close()
	vfs.mount_directory("res_test", tmp_base, 0)
	vfs.mount_directory("res_test", tmp_patch, 50)
	assert(vfs.exists("res_test/hello.txt"), "VFS exists failed")
	assert(vfs.read_bytes("res_test/hello.txt").get_string_from_ascii() == "PATCH", "VFS overlay priority failed")
	print("[PASS] UrgalVFS layered priority overlay OK")

	# 2. UrgalSampleAudioClock precision test (88,200 units/s)
	var clock := UrgalSampleAudioClock.new()
	clock.configure(44100, 88200, 0.0)
	clock.enable_manual_mode(0.0)
	clock.advance_manual(1.5)
	assert(clock.get_sample_position() == 66150, "Sample pos mismatch")
	assert(clock.get_units() == 132300, "Units pos mismatch")
	assert(absf(clock.units_to_ms(0x6E5) - 20.011337) < 0.01, "units_to_ms mismatch")
	print("[PASS] UrgalSampleAudioClock 44100Hz / 88200 units/s precision OK")

	# 3. UrgalInputBus ADV + 7-key rhythm dispatch test
	var ibus := UrgalInputBus.new()
	var ke_rhythm := InputEventKey.new()
	ke_rhythm.keycode = KEY_SPACE
	ke_rhythm.pressed = true
	var r1 := ibus.dispatch_event(ke_rhythm)
	assert(r1["type"] == "rhythm" and r1["lane"] == 3 and r1["pressed"] == true, "Rhythm key dispatch failed")

	var ke_adv := InputEventKey.new()
	ke_adv.keycode = KEY_ENTER
	ke_adv.pressed = true
	var r2 := ibus.dispatch_event(ke_adv)
	assert(r2["type"] == "action" and r2["action"] == "advance", "ADV key dispatch failed")
	print("[PASS] UrgalInputBus ADV + 7-key rhythm routing OK")

	# 4. UrgalSaveSandbox atomic write/read test
	var sb := UrgalSaveSandbox.new()
	sb.configure("symphonic_rain_test", OS.get_cache_dir() + "/urgal_test_saves")
	var payload := "SR10_SANDBOX_ATOMIC_TEST".to_utf8_buffer()
	assert(sb.write_bytes_atomic("SRSys.sav", payload) == OK, "Atomic save write failed")
	assert(sb.has_file("SRSys.sav"), "Save file missing")
	assert(sb.read_bytes("SRSys.sav") == payload, "Save readback mismatch")
	print("[PASS] UrgalSaveSandbox atomic write/read OK")

	# 5. Cp932Decoder test
	var sjis_bytes := PackedByteArray([0x83, 0x56, 0x83, 0x93, 0x83, 0x74, 0x83, 0x48, 0x83, 0x6A, 0x83, 0x62, 0x83, 0x4E])
	var decoded := Cp932Decoder.decode(sjis_bytes)
	assert(decoded == "シンフォニック", "CP932 decode mismatch: " + decoded)
	print("[PASS] Cp932Decoder Shift-JIS -> '%s' OK" % decoded)

	print("[ALL PASS] Urgal Core Layer 0+2 Contracts!")
	quit(0)
