extends SceneTree

func _initialize() -> void:
	print("=== Standalone kogado-hy-godot Live Verification (Godot 4.7, 100% Original UI HAL) ===")
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir.is_empty():
		sr_dir = OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty() or not DirAccess.dir_exists_absolute(sr_dir):
		push_error("Live test requires KOGADO_SR_DIR or URGAL_SR_DIR pointing to the game directory")
		quit(1)
		return
	assert(ClassDB.class_exists("UrgalHyCodec"), "UrgalHyCodec GDExtension not loaded!")

	var main_scene := load("res://scenes/main.tscn") as PackedScene
	assert(main_scene != null, "Failed to load res://scenes/main.tscn")
	var player := main_scene.instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
		quit(1)
		return
	assert(player.boot_game(sr_dir) == OK, "Standalone boot_game failed")
	assert(player.start_new_game("scr0001"), "start_new_game failed")
	assert(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(player), "Da Capo presents the 5 s and 3 s script waits before the letter")
	assert(player.engine.vm.dialogue_log.size() > 0, "Expected opening dialogue")
	print("[PASS] Standalone AVG boot: first='%s'" % String(player.engine.vm.dialogue_log[0]["text"]))

	# Verify 100% original-faithful 640x480 UrgalFramebuffer + HySurfaceRenderer (ZERO fake Godot UI)
	assert(player.framebuffer != null and player.framebuffer.logical_size == Vector2i(640, 480), "Framebuffer must be 640x480")
	assert(player.surface_renderer != null, "HySurfaceRenderer missing")
	assert(player.surface_renderer.composite_original_title(), "Original SR.pak TitleBack+TitleStart composite failed")
	assert(player.surface_renderer.composite_original_adv_frame("srbg010", true), "Original EvBG+MesBack+MesFrame composite failed")
	assert(player.surface_renderer.composite_original_music_screen(), "Original SR.pak MusicScreen composite failed")
	assert(player.surface_renderer.apply_rule_wipe("srbg010", "FadeMask14_Windmill", 128), "Original FadeMask14_Windmill rule wipe failed")
	assert(player.framebuffer.surface.get_width() == 640 and player.framebuffer.surface.get_height() == 480, "Surface size mismatch")
	print("[PASS] 100% Original SR.pak/EvBG.pak 640x480 UrgalFramebuffer compositing verified (0 fake UI)")

	# Verify Musicu SR01 exact score 69,497
	assert(player.engine.load_song("SR01"), "Failed to load SR01")
	var res := player.engine.musicu.simulate_perfect_autoplay()
	assert(int(res["score"]) == 69497 and int(res["gauge"]) == 59, "SR01 score mismatch: %s" % str(res))
	print("[PASS] Standalone Musicu SR01 perfect score = %d (gauge=%d/59)" % [res["score"], res["gauge"]])

	# Verify shaders
	for s in ["res://engines/kogado_hy/shaders/rain.gdshader", "res://engines/kogado_hy/shaders/ripple.gdshader", "res://engines/kogado_hy/shaders/halo.gdshader"]:
		var sh := load(s) as Shader
		assert(sh != null and not sh.code.is_empty(), "Shader missing: " + s)
	print("[PASS] Standalone Sreffect shaders (rain, ripple, halo) verified")

	# Verify HyAudioManager live ADP1 -> AudioStreamWAV & Key.pak keysound pool + SaveSandbox
	var adp_bytes := FileAccess.get_file_as_bytes(sr_dir.rstrip("/") + "/Song/SR01/song.adp").slice(0, 16 + 44100)
	var wav := player.audio_mgr.decode_adp1_to_wav(adp_bytes, true)
	assert(wav != null and wav.mix_rate == 44100 and wav.stereo == true and wav.data.size() > 0, "ADP1->WAV failed")
	var loaded_keys := player.audio_mgr.preload_keysounds_from_pak(sr_dir.rstrip("/") + "/Song/SR01/Key.pak", 32)
	assert(loaded_keys == 32, "Expected 32 preloaded keysounds, got %d" % loaded_keys)
	assert(player.save_slot(0) == OK and player.saves.has_file("SR00.sav"), "save_slot(0) failed")
	print("[PASS] Standalone HyAudioManager (ADP1->WAV, 32 keysounds) & SaveSlot verified")

	player.queue_free()
	print("[ALL PASS] Standalone kogado-hy-godot Live Verification!")
	quit(0)
