extends SceneTree

## Slice D Verification: TMapUnit (0x80), TSongSelectMenu (17 Songs),
## TAlbumMenu (40 authored CG rows), and TMusicSelMenu (19-row BGM Jukebox) on 640x480 HAL.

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
	assert(player.engine.is_booted or player.boot_game(sr_dir) == OK, "Failed to boot Symphonic Rain")
	assert(player.get_child_count() == 3, "Zero fake Godot Control UI invariant violated")

	var extra := player.extra_ui_renderer
	for form in ["TMusicSelMenu", "TAlbumMenu", "TSongSelectMenu", "TMapUnit"]:
		assert(extra.uses_authored_form(form), "Original DFM unexpectedly fell back: " + form)

	# 1. Title BtnFreePlay -> cycle unlocked songs -> launch SR02 -> exit back
	player.system_data.unlock_bgm(2)
	assert(player.handle_logical_click(player.surface_renderer.title_rect("free_play").get_center(), MOUSE_BUTTON_LEFT) == "open_song_select", "FreePlay must open SONG_SELECT")
	var selector_deadline := Time.get_ticks_msec() + 4000
	while player._page_wipe.active() and Time.get_ticks_msec() < selector_deadline:
		await process_frame
	assert(not player._page_wipe.active(), "Wait for Title Windmill before selector input")
	assert(player.handle_logical_click(extra.component_rect("TSongSelectMenu", "BtnNext").get_center(), MOUSE_BUTTON_LEFT) == "ssel_next" and player.song_sel_index == 1, "BtnNext failed")
	assert(player.handle_logical_click(extra.component_rect("TSongSelectMenu", "BtnPlay").get_center(), MOUSE_BUTTON_LEFT) == "ssel_play_SR02" and player.app_state == KogadoHyMainPlayer.AppState.MUSICU, "BtnPlay SR02 failed")
	var ready_deadline := Time.get_ticks_msec() + 15000
	while player._performance.pending and Time.get_ticks_msec() < ready_deadline:
		await process_frame
	assert(player._performance.can_judge(), "Free Play must finish real preparation: " + player._performance.error)
	assert(player.musicu_song_code == "SR02" and player.engine.musicu.notes.size() > 100, "SR02 failed to load")
	player.finish_musicu_session(true)
	assert(player.app_state == KogadoHyMainPlayer.AppState.SONG_SELECT, "Expected return to SONG_SELECT")
	assert(player.handle_logical_click(extra.component_rect("TSongSelectMenu", "BtnExit").get_center(), MOUSE_BUTTON_LEFT) == "ssel_exit" and player.app_state == KogadoHyMainPlayer.AppState.TITLE, "SSelBtnExit failed")
	print("[PASS] 1. TSongSelectMenu (unlocked songs, SSelBG+songtitle+songdata) -> SR02 launch & exit verified")

	# 2. TAlbumMenu: Title BtnAlbum -> Page 2 -> View CG -> Close CG -> Exit
	assert(player.handle_logical_click(player.surface_renderer.title_rect("album").get_center(), MOUSE_BUTTON_LEFT) == "open_album" and player.app_state == KogadoHyMainPlayer.AppState.ALBUM_MENU, "Title BtnAlbum failed")
	var first_thumb := extra.component_rect("TAlbumMenu", "ThumbNail01").get_center()
	var hidden_page := Vector2i(430, 55)
	assert(player.handle_logical_click(hidden_page).is_empty() and player.album_page == 0, "Native PageBtn3 is hidden")
	assert(player.handle_logical_click(extra.component_rect("TAlbumMenu", "PageBtn2").get_center(), MOUSE_BUTTON_LEFT) == "album_page_1" and player.album_page == 1, "AlbumP2 click failed")
	assert(player.handle_logical_click(hidden_page).is_empty() and player.album_page == 1, "No blank third page from page 2")
	assert(player.handle_logical_click(first_thumb, MOUSE_BUTTON_LEFT).is_empty(), "Fresh page 2 slot must be locked")
	var album_row := extra.get_album_cg_variants(20)
	assert(not album_row.is_empty() and player.system_data.unlock_cg(album_row[0] - 500), "Stage the actual first CG in slot 20")
	assert(player.handle_logical_click(first_thumb, MOUSE_BUTTON_LEFT) == "album_view_20" and player.album_viewing_cg == 20, "Unlocked Album thumbnail click failed")
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) == "album_close_cg" and player.album_viewing_cg == -1, "PicturePanel close failed")
	assert(player.handle_logical_click(extra.component_rect("TAlbumMenu", "ExitBtn").get_center(), MOUSE_BUTTON_LEFT) == "album_exit"
		and preload("res://tests/kogado_hy/isolated_player.gd").finish_title_return(player), "AlbumBtnExit failed")
	print("[PASS] 2. TAlbumMenu (AlbumBG1/2 + authored CG rows + 640x480 PicturePanel) verified")

	# 3. TMusicSelMenu: a fresh title hides BtnMusic until SRSys flag 0x3C.
	player.system_data.set_global_flag(0x3C, false)
	player.enter_title()
	assert(player.handle_logical_click(player.surface_renderer.title_rect("music").get_center(), MOUSE_BUTTON_LEFT).is_empty(), "Locked title Music must not be clickable")
	player.system_data.set_global_flag(0x3C, true)
	player.enter_title()
	# Title BtnMusic -> Select row 4 -> Play -> Next -> Stop -> RepeatOne -> Exit
	assert(player.handle_logical_click(player.surface_renderer.title_rect("music").get_center(), MOUSE_BUTTON_LEFT) == "open_music" and player.app_state == KogadoHyMainPlayer.AppState.MUSIC_MODE, "Title BtnMusic failed")
	assert(player.handle_logical_click(extra._music_row_rect(4).get_center()) == "music_track_4" and player.music_sel_track == 4 and not player.music_sel_playing, "Stopped selection must not start audio")
	assert(player.handle_logical_click(extra._music_action_rect("play").get_center()) == "music_play" and player.music_sel_playing and player.audio_mgr.last_bgm_path.get_file() == "Track04.bgm", "Play selected native row")
	assert(player.handle_logical_click(extra._music_action_rect("next").get_center()) == "music_next" and player.music_sel_track == 5 and player.audio_mgr.last_bgm_path.get_file() == "Track05.bgm", "Next while playing")
	assert(player.handle_logical_click(extra._music_action_rect("stop").get_center()) == "music_stop" and not player.music_sel_playing, "MusicBtnStop failed")
	player.handle_logical_click(extra._music_row_rect(0).get_center())
	player.handle_logical_click(extra._music_action_rect("prev").get_center())
	assert(player.music_sel_track == 18 and not player.music_sel_playing, "Stopped previous wraps to last row")
	player.handle_logical_click(extra._music_action_rect("play").get_center())
	assert(player.music_sel_playing and player.audio_mgr.last_bgm_path.get_file() == "Track30.bgm", "Last row decodes original Track30")
	player.handle_logical_click(extra._music_action_rect("next").get_center())
	assert(player.music_sel_playing and player.audio_mgr.last_bgm_path.get_file() == "Track29.bgm", "First row decodes original Track29")
	player.handle_logical_click(extra._music_action_rect("stop").get_center())
	assert(player.handle_logical_click(extra._music_action_rect("repeat_one").get_center(), MOUSE_BUTTON_LEFT) == "music_repeat_one" and player.music_sel_repeat_one, "MusicBtnOneRep failed")
	assert(player.handle_logical_click(extra._music_action_rect("exit").get_center(), MOUSE_BUTTON_LEFT) == "music_exit" and player.app_state == KogadoHyMainPlayer.AppState.TITLE, "MusicBtnExit failed")
	print("[PASS] 3. TMusicSelMenu (19 rows; original Track04/05/30/29 + transport controls) verified")

	# 4. TMapUnit (0x80): AVG -> map_triggered -> MAP_SELECT -> click location pin #3 -> AVG handback
	assert(player.start_new_game("scr0001"), "Failed to start scr0001")
	# Controlled caller: the script, not the input handler, assigns ret_reg.
	var vm := player.engine.vm
	vm.reset_execution()
	vm.pc = 0
	vm.code = PackedByteArray([0x7d,0,0x7f,0,0x80,0,8,0,0x2a,0,2,0,0x2b,0,0x49,0])
	vm.stack.assign([37,3,1])
	vm.place_id = 44
	vm.ret_reg = 73
	vm.run_steps(3, false, false)
	assert(player.app_state == KogadoHyMainPlayer.AppState.MAP_SELECT, "0x80 must enter MAP_SELECT")
	# 42F48D: tag 3 at (360,343); tag 9 disabled in this fixture.
	assert(player.handle_logical_click(Vector2i(539, 117), MOUSE_BUTTON_LEFT) == "map_none" and vm.waiting_map)
	assert(player.handle_logical_click(Vector2i(375, 358), MOUSE_BUTTON_RIGHT) == "menu_open" and vm.waiting_map)
	for _i in range(13):
		player._process(1.0 / 30.0)
	assert(player.handle_logical_click(Vector2i(375, 358), MOUSE_BUTTON_RIGHT) == "menu_close" and vm.waiting_map)
	for _i in range(13):
		player._process(1.0 / 30.0)
	assert(not player.avg_menu_open and player.app_state == KogadoHyMainPlayer.AppState.MAP_SELECT and vm.stack == [37])
	player.handle_logical_move(Vector2i(375, 358))
	assert(player.map_hovered_place == 3, "Map pin hover mismatch")
	var mres := player.handle_logical_click(Vector2i(375, 358), MOUSE_BUTTON_LEFT)
	assert(mres == "map_place_3" and not player.engine.vm.waiting_map and player.engine.vm.ret_reg == 3 and player.app_state == KogadoHyMainPlayer.AppState.AVG, "0x80 map handback failed: " + mres)
	assert(vm.waiting_click and vm.stack == [37, 3] and vm.place_id == 44, "MAP answer must not change the caller place")
	print("[PASS] 4. TMapUnit 0x80 AVG -> MAP_SELECT -> script consumed tag 3")

	print("=== ALL SLICE D MAP & EXTRA UI VERIFICATION TESTS PASSED ===")
	player.free()
	await create_timer(0.6).timeout # Drain queued mixer releases.
	quit(0)
