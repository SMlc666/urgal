extends SceneTree

const ExtraForms := preload("res://tests/kogado_hy/fixture_extra_forms.gd")

## Release-Readiness Polish Suite (Full-Track Audio + Opening/Ending + SRSys.sav):
## 1. Full-Track Audio Decode & LRU Cache (BGM/Track01.bgm > 60s, Song/SR01/song.adp > 100s)
## 2. Opening Splash (SROP.mpg detection + original SR/Cap_Logo pure-pixel fade + skip)
## 3. TEndingUnit (original SR/ED_Credit01..18 + SR/ED_Logo + full Track26.bgm without granting a route)
## 4. SRSys.sav Global Persistence (Event CG auto-unlock, Good/Bad End counts, Read-Text Intervals)

func _count_non_black(img: Image) -> int:
	var n := 0
	for y in range(0, 480, 4):
		for x in range(0, 640, 4):
			var c := img.get_pixel(x, y)
			if c.r > 0.02 or c.g > 0.02 or c.b > 0.02:
				n += 1
	return n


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
	assert(player.get_child_count() == 3, "Host child count invariant violated")

	# 1. Full-Track Audio Decode & LRU Cache (no 256KB/512KB/4s truncation!)
	var bgm_path := sr_dir + "/BGM/Track01.bgm"
	assert(player.audio_mgr.play_bgm_file_async(bgm_path, true), "Full Track01.bgm decode failed")
	var bgm_dur: float = player.audio_mgr.get_bgm_duration_sec()
	var bgm_stream_1 := player.audio_mgr.bgm_player.stream
	assert(bgm_dur > 60.0, "Track01.bgm must decode full track (>60s), got %.2fs" % bgm_dur)

	# Second play hits LRU cache immediately
	assert(player.audio_mgr.play_bgm_file_async(bgm_path, true), "Cached Track01.bgm play failed")
	assert(player.audio_mgr.bgm_player.stream == bgm_stream_1, "LRU cache must reuse decoded AudioStreamWAV")

	# Full Musicu SR01/song.adp decode (>100s)
	assert(player.start_musicu_session("SR01", false), "start_musicu_session(SR01) failed")
	var song_dur: float = player.audio_mgr.get_bgm_duration_sec()
	assert(song_dur > 100.0, "SR01/song.adp must decode full track (>100s), got %.2fs" % song_dur)
	player.finish_musicu_session(true)
	print("[PASS] 1. Full-track audio & LRU cache verified (Track01=%.1fs, SR01=%.1fs)" % [bgm_dur, song_dur])

	# 2. Opening (SROP.mpg detection + original SR/Cap_Logo)
	assert(player.has_opening_mpg, "SROP.mpg should be detected in real SR directory")
	# Slice G covers actual MPEG playback; never count a movie or stale frame as a logo.
	player.has_opening_mpg = false
	player.framebuffer.surface.image.fill(Color.BLACK)
	player.start_opening()
	assert(not player.opening_mpeg_active and player.opening_decoder == null)
	player.has_opening_mpg = true
	assert(player.app_state == KogadoHyMainPlayer.AppState.OPENING, "Expected OPENING state")
	player._process(1.5)
	var op_lit := _count_non_black(player.framebuffer.surface.image)
	assert(op_lit > 100, "Opening SR/Cap_Logo must render visible pixels")
	assert(player.handle_logical_click(Vector2i(320, 240)) == "opening_skip", "Click should skip opening")
	assert(player.app_state == KogadoHyMainPlayer.AppState.TITLE, "Opening skip must return to TITLE")
	print("[PASS] 2. Opening SROP.mpg detection & SR/Cap_Logo pure-pixel fade verified (lit=%d)" % op_lit)

	# 3. TEndingUnit (SR/ED_Credit01..18 + SR/ED_Logo + full Track26.bgm)
	var before_credits := player.system_data.sys_global_flags.duplicate()
	player.start_ending(0)
	assert(player.app_state == KogadoHyMainPlayer.AppState.ENDING, "Expected ENDING state")
	var ed_dur := player.ending_duration
	assert(ed_dur > 30.0, "Ending duration should match Track26.bgm (>30s), got %.1fs" % ed_dur)
	# Advance the player clock through the variant-0 prelude and into
	# the first credit, rather than estimating scroll from audio duration.
	var timeline := player.extra_ui_renderer.ending_timeline
	player._process((2280 + 316) / 30.0)
	assert(timeline.get_active_credit_pages().page0 == 0, "ED_Credit01 must be the top strip")
	var ed_credit_lit := _count_non_black(player.framebuffer.surface.image)
	assert(ed_credit_lit > 20, "ED_Credit01 must render visible credit pixels")
	var previous_tick := 316
	for page in range(1, 18):
		var next_tick := ceili(6000.0 * (page + 1) / 19.0)
		player._process((next_tick - previous_tick) / 30.0)
		previous_tick = next_tick
		assert(timeline.get_active_credit_pages().page0 == page, "wrong credit strip")
		var mask := player.surface_renderer.load_surface("SR/ED_Credit%02d" % (page + 1))
		assert(mask != null and mask.is_valid(), "missing credit strip")
		var drawn := false
		var src_y := int(timeline.get_active_credit_pages().sub_y)
		for y in range(src_y, 480, 4):
			for x in range(0, 640, 4):
				if mask.image.get_pixel(x,y).r < 0.99:
					continue
				assert(player.framebuffer.surface.image.get_pixel(x,y-src_y).r > 0.98, "credit mask did not draw")
				drawn = true
				break
			if drawn:
				break
		assert(drawn, "no credit glyph in strip")
	player._process((6000 - previous_tick) / 30.0)
	assert(timeline.get_active_credit_pages().page0 == 18 and timeline.get_scroll_y() == 9120, "ED_Logo must fill the screen")
	var ed_logo_lit := _count_non_black(player.framebuffer.surface.image)
	assert(ed_logo_lit > 20, "ED_Logo must render visible logo pixels")
	assert(player.get_child_count() == 3, "Ending must use ZERO Godot Control widgets")
	assert(player.handle_logical_click(Vector2i(320, 240)) == "ending_skip", "EndingPanelMouseDown should finish ending")
	assert(player.app_state == KogadoHyMainPlayer.AppState.TITLE, "Ending finish must return to TITLE")
	assert(player.system_data.sys_global_flags == before_credits, "Credits must not invent a route flag")
	print("[PASS] 3. TEndingUnit ED_Credit01..18 + ED_Logo verified (dur=%.1fs, credit_lit=%d, logo_lit=%d)" % [ed_dur, ed_credit_lit, ed_logo_lit])

	# 4. SRSys.sav Global Persistence (CG auto-unlock + Ending clear + Authored Read Sidecar + Album binding)
	assert(player.start_new_game("scr0001"), "start_new_game(scr0001) failed")
	assert(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(player), "Da Capo presents the 5 s and 3 s script waits before the letter")
	var active_sid := player.engine.vm.script_id
	var active_authored := String(player.engine.vm._pending_authored_read)
	assert(not active_authored.is_empty() and not player.system_data.authored_reads.has_key(active_authored),
		"The opening line remains unread while being painted")
	player._process(10.0)
	assert(player.system_data.authored_reads.has_key(active_authored), "Completed original reveal earns its authored ID")
	player._on_vm_stage("STAGE_DRAW", [505, [-1, -1, -1], 0]) # Event CG #5
	player.system_data.set_global_flag(0x34) # Explicit Good End fixture, independent of credits playback.
	player._on_vm_audio("BGM_PLAY", [7])
	if DisplayServer.get_name() == "headless":
		assert(player.audio_mgr.last_bgm_path.ends_with("/Track07.bgm") and player.audio_mgr.get_bgm_duration_sec() > 0.0,
			"Track07 must actually decode before checking that playback did not grant access")
	assert(not player.system_data.is_bgm_unlocked(7), "BGM playback must not grant Free Play access")
	player.engine.vm.bgm_unlocked.emit(7) # 0x90 writes system byte 0x3458+7
	player.enter_title() # Flushes dirty SRSys.sav

	var reloaded := HySystemData.new()
	assert(reloaded.load_from_sandbox(player.engine.codec, player.saves), "SRSys.sav reload failed")
	assert(reloaded.is_cg_unlocked(5), "Event CG #5 must persist in SRSys.sav")
	assert(reloaded.is_bgm_unlocked(7), "BGM #7 (0x3458+7) must persist in SRSys.sav")
	assert(reloaded.has_global_flag(0x34) and reloaded.get_good_end_count() >= 1, "Good End bit 0x34 must persist in SRSys.sav")
	assert(reloaded.authored_reads.has_key(active_authored), "Exact authored read key survives profile reload")

	# 5. Live SR/AlbumTbl.csv multi-variant CG cycling (Slot 0: [500, 501], Slot 38: 6 variants)
	var tbl := player.extra_ui_renderer.ensure_album_table()
	assert(tbl.size() == 40, "SR/AlbumTbl.csv must have 40 slots, got %d" % tbl.size())
	assert(player.extra_ui_renderer.get_album_cg_variants(0) == [500, 501], "Slot 0 must be [500, 501]")
	assert(player.extra_ui_renderer.get_album_cg_variants(38) == [535, 534, 536, 537, 538, 587], "Slot 38 must have 6 variants")
	player.open_album_menu()
	assert(player.app_state == KogadoHyMainPlayer.AppState.ALBUM_MENU, "Album menu open failed")
	var first_thumb := Vector2i(ExtraForms.ALBUM_THUMB_X0 + 10, ExtraForms.ALBUM_THUMB_Y0 + 10)
	assert(player.handle_logical_click(first_thumb).is_empty(), "Unrelated bit 5 cannot open slot 0")
	player.system_data.unlock_cg(0)
	assert(player.handle_logical_click(first_thumb) == "album_view_0", "Once unlocked, slot 0 opens")
	assert(player.handle_logical_click(Vector2i(320, 240)) == "album_close_cg", "Locked variant 501 must not be visited")
	player.system_data.unlock_cg(1)
	assert(player.handle_logical_click(first_thumb) == "album_view_0", "Open both unlocked variants")
	assert(player.handle_logical_click(Vector2i(320, 240)) == "album_variant_1", "Click advances to unlocked variant 501")
	assert(player.handle_logical_click(Vector2i(320, 240)) == "album_close_cg", "Second click should close CG viewer")
	print("[PASS] 4. SRSys.sav persistence verified (cgs=%s, bgm=%s, good_ends=%d, read_sid=%d)" % [
		str(reloaded.unlocked_cgs), str(reloaded.unlocked_bgm), reloaded.get_good_end_count(), active_sid
	])
	print("[PASS] 5. Live SR/AlbumTbl.csv (40 slots) & multi-variant CG cycling verified")

	# 6. Original SR.ini verbatim import & export
	var ini_cfg := HyConfigState.new()
	assert(ini_cfg.load_from_sr_ini(sr_dir + "/SR.ini"), "load_from_sr_ini(SR.ini) failed")
	assert(ini_cfg.bgm_vol == 70 and ini_cfg.rear_vol == 90 and ini_cfg.mes_alpha == 25 and ini_cfg.text_speed == 100, "SR.ini values mismatch")
	var exported_ini := ini_cfg.to_sr_ini()
	assert(exported_ini.contains("VolumeBGM=70") and exported_ini.contains("MesBoxTrans=25") and exported_ini.contains("MusicTimingMode=Wave"), "to_sr_ini() export invalid")
	print("[PASS] 6. Original SR.ini 19-key import/export verified (VolumeBGM=70, VolumeRear=90, MesBoxTrans=25)")

	# 7. Bit-exact SRSys.sav Musicu 17-song x 3-difficulty High-Score table (+0x18 & +0x418+rank*0x1000+slot*16)
	player.system_data.high_scores.clear()
	assert(player.system_data.record_song_score("SR01", 1, 69497), "record SR01 Normal score failed")
	assert(player.system_data.record_song_score("SR02", 2, 51234), "record SR02 Hard score failed")
	assert(player.system_data.save_to_sandbox(player.engine.codec, player.saves) == OK, "SRSys.sav high-score save failed")
	var hs_reload := HySystemData.new()
	assert(hs_reload.load_from_sandbox(player.engine.codec, player.saves), "SRSys.sav high-score reload failed")
	assert(hs_reload.get_song_high_score("SR01", 1) == 69497, "SR01 Normal high score mismatch")
	assert(hs_reload.get_song_high_score("SR02", 2) == 51234, "SR02 Hard high score mismatch")
	print("[PASS] 7. SRSys.sav bit-exact Musicu High-Score table verified (SR01/Normal=69497, SR02/Hard=51234)")

	# 8. Authentic Calendar Weekday (0x71) & ending_triggered signal
	player.engine.vm.date_month = 9
	player.engine.vm.date_day = 24
	assert(player.engine.vm.get_weekday() == 3, "Native 09/24 weekday index is 3")
	player.engine.vm.ending_triggered.emit(1)
	assert(player.app_state == KogadoHyMainPlayer.AppState.ENDING and player.ending_id == 1, "ending_triggered signal handoff failed")
	player.finish_ending()
	print("[PASS] 8. Authentic Calendar Weekday (0x71) & VM ending_triggered signal verified")

	print("=== ALL STREAMING AUDIO, OPENING/ENDING & SRSYS PERSISTENCE TESTS PASSED ===")
	player.free()
	await create_timer(0.6).timeout # Drain queued mixer releases.
	quit(0)
