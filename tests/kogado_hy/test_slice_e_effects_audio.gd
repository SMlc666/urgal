extends SceneTree

## Slice E Verification Suite:
## 1. Live FadeMask00..16 Rule-Wipe Stage Transitions (SR/FadeMask14_Windmill)
## 2. Live Pure-Pixel Sreffect Rain Overlay (0x69/0x6A/0x6B + effect_mode Normal vs Simple)
## 3. Complete 4-Channel Audio Routing (BGM RIFF + EvSE SE/Env + Voice MS-ADPCM srev001.PAK)
## 4. Musicu Timing Mode Sync (Sound vs Timer) + Multi-Script Progression (scr0001 -> scr0002)

func _count_diff_pixels(a: Image, b: Image) -> int:
	var diff := 0
	for y in range(0, 480, 4):
		for x in range(0, 640, 4):
			if a.get_pixel(x, y) != b.get_pixel(x, y):
				diff += 1
	return diff


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir.is_empty():
		sr_dir = OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty() or not DirAccess.dir_exists_absolute(sr_dir):
		push_error("Live test requires KOGADO_SR_DIR or URGAL_SR_DIR pointing to the game directory")
		quit(1)
		return

	var player := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
		quit(1)
		return
	assert(player.engine.is_booted or player.boot_game(sr_dir) == OK, "boot_game failed")
	assert(player.get_child_count() == 3, "Host child count invariant violated: %d" % player.get_child_count())

	# Start scr0001 in AVG mode
	assert(player.start_new_game("scr0001"), "start_new_game(scr0001) failed")
	player._process(32.0 / 30.0)
	assert(not player.engine.vm.waiting_stage and player.engine.vm.wait_timer_ms == 5000, "initial fade complete")
	player.avg_mes_visible = false # isolate stage pixels for transition & rain verification

	# 1. Live FadeMask14_Windmill Rule-Wipe Transition (srbg001 -> srbg002)
	player.engine.vm.active_bg = 10
	player.engine.vm.active_chars = [-1, -1, -1]
	player._last_committed_stage_state = {"bg_id": 10, "chars": [-1, -1, -1]}
	player.surface_renderer.set_transition_progress(1.0)
	player._render_current_state()
	var img_bg1: Image = player.framebuffer.surface.image.duplicate()

	# Commit srbg002 with FadeMask14_Windmill (trans = 14)
	player.engine.vm.active_bg = 11
	player._on_vm_stage("STAGE_DRAW", [11, [-1, -1, -1], 14])
	assert(player.surface_renderer.is_transition_active(), "Transition should be active after STAGE_DRAW")

	# Advance to mid-transition (progress ~ 0.5)
	player._process(0.175)
	var img_mid: Image = player.framebuffer.surface.image.duplicate()

	# Advance to completion (progress = 1.0)
	player._process(0.25)
	assert(not player.surface_renderer.is_transition_active(), "Transition should finish at progress 1.0")
	var img_bg2: Image = player.framebuffer.surface.image.duplicate()

	var diff_1_to_mid := _count_diff_pixels(img_bg1, img_mid)
	var diff_mid_to_2 := _count_diff_pixels(img_mid, img_bg2)
	print("SLICE_E_TRANSITION: bg1->mid diff=%d, mid->bg2 diff=%d" % [diff_1_to_mid, diff_mid_to_2])
	assert(diff_1_to_mid > 500, "Mid-transition must differ from bg1")
	assert(diff_mid_to_2 > 500, "Mid-transition must differ from bg2")

	# 2. Live Pure-Pixel Sreffect Rain Overlay (Normal vs Simple + Off)
	var img_dry: Image = player.framebuffer.surface.image.duplicate()
	player.engine.vm.rain_level = 4
	player.engine.vm.rain_active = true
	player.config_state.effect_mode = 0 # Normal (streaks + ripples)
	player._process(0.12)
	var img_rain_normal: Image = player.framebuffer.surface.image.duplicate()
	var diff_rain_normal := _count_diff_pixels(img_dry, img_rain_normal)

	player.config_state.effect_mode = 1 # Simple (fewer streaks, no ripples)
	player._render_current_state()
	var img_rain_simple: Image = player.framebuffer.surface.image.duplicate()
	var diff_rain_simple := _count_diff_pixels(img_dry, img_rain_simple)

	print("SLICE_E_RAIN: normal_diff=%d, simple_diff=%d, host_children=%d" % [diff_rain_normal, diff_rain_simple, player.get_child_count()])
	assert(diff_rain_normal > 20, "Rain Normal mode must draw visible streaks/ripples onto 640x480 stage")
	assert(diff_rain_simple > 5, "Rain Simple mode must draw visible streaks")
	assert(diff_rain_normal > diff_rain_simple, "Normal rain should affect more pixels than Simple rain")
	assert(player.get_child_count() == 3, "Rain overlay must use ZERO Godot Control nodes")

	player.engine.vm.rain_active = false
	player._render_current_state()
	var diff_after_off := _count_diff_pixels(img_dry, player.framebuffer.surface.image)
	assert(diff_after_off == 0, "Stage must restore cleanly when RAIN_OFF is active")

	# 3. Complete 4-Channel Audio Routing (BGM + SE + Env + Voice MS-ADPCM)
	player._on_vm_audio("BGM_PLAY", [1])
	assert(player.audio_mgr.bgm_player.stream != null, "BGM_PLAY Track01.bgm failed")
	var bgm_wav := player.audio_mgr.bgm_player.stream as AudioStreamWAV
	assert(bgm_wav != null and bgm_wav.data.size() > 10000, "BGM WAV data empty")

	player._on_vm_audio("SE_ONCE", [1, 0])
	assert(player.audio_mgr.se_player.stream != null, "SE_ONCE EvSE/srse001 failed")
	var se_wav := player.audio_mgr.se_player.stream as AudioStreamWAV
	assert(se_wav != null and se_wav.data.size() > 10000, "SE WAV data empty")

	player._on_vm_audio("ENV_PLAY", [2, 1])
	assert(player.audio_mgr.env_player.stream != null, "ENV_PLAY EvSE/srse002 failed")
	var env_wav := player.audio_mgr.env_player.stream as AudioStreamWAV
	assert(env_wav != null and env_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "ENV WAV should loop")

	player._on_vm_audio("VOICE_PLAY", [1001])
	assert(player.audio_mgr.voice_player.stream != null, "VOICE_PLAY srev001.PAK/001001 MS-ADPCM failed")
	var voice_wav := player.audio_mgr.voice_player.stream as AudioStreamWAV
	assert(voice_wav != null and voice_wav.data.size() > 10000 and not voice_wav.stereo, "Voice MS-ADPCM decode invalid")
	print("SLICE_E_AUDIO: bgm=%dB, se=%dB, env=%dB, voice_msadpcm=%dB (rate=%dHz)" % [
		bgm_wav.data.size(), se_wav.data.size(), env_wav.data.size(), voice_wav.data.size(), voice_wav.mix_rate
	])

	player.audio_mgr.stop_all()

	# 4. Musicu Timing Mode Sync (Sound vs Timer)
	assert(player.start_musicu_session("SR01", false), "start_musicu_session failed")
	player.config_state.timing_mode = 0 # Sound
	player.set_process(false)
	var deadline := Time.get_ticks_msec() + 3000
	while player.audio_mgr.bgm_player.get_playback_position() <= 0.0 and Time.get_ticks_msec() < deadline:
		await process_frame
	assert(player.audio_mgr.bgm_player.playing and player.audio_mgr.bgm_player.get_playback_position() > 0.0,
		"Sound uses actual playback, not elapsed time while decoding")
	player._process(0.05)
	var t1: float = float(player.engine.musicu.current_pcm_pos) / float(HyMusicuController.AUDIO_UNITS_PER_SEC)
	player.config_state.timing_mode = 1 # Timer
	player._process(0.05)
	var t2: float = float(player.engine.musicu.current_pcm_pos) / float(HyMusicuController.AUDIO_UNITS_PER_SEC)
	print("SLICE_E_MUSICU_CLOCK: t_sound=%.3f, t_timer=%.3f" % [t1, t2])
	assert(t1 > 0.0 and t2 > t1, "Musicu clock must advance monotonically under both Sound and Timer modes")
	player.finish_musicu_session(true)

	# 5. Multi-Script Progression (scr0001 -> scr0002 via scene_requested)
	assert(player.start_new_game("scr0001"), "restart scr0001 failed")
	player._on_vm_scene("scr0002")
	assert(player.avg_current_script == "scr0002", "Multi-script switch to scr0002 failed")
	assert(player.engine.vm.executed_insns > 0, "scr0002 must execute SR01 instructions")
	print("SLICE_E_MULTISCRIPT: active=%s, insns=%d, dialogues=%d" % [
		player.avg_current_script, player.engine.vm.executed_insns, player.engine.vm.dialogue_log.size()
	])

	print("SLICE_E_EFFECTS_AUDIO_TEST_PASSED")
	player.free()
	await create_timer(0.6).timeout # Drain queued mixer releases.
	quit(0)
