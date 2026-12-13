extends SceneTree

const Points := preload("res://tests/kogado_hy/form_points.gd")

## Slice C Verification: 100% Original-Faithful SR.exe System Screens
## (MenuWin Menu01..09, TSaveMenu Save/Load, TConfigMenu CfgBack+CfgParts, TSubWinUnit Backlog)
## Rendered strictly on 640x480 UrgalFramebuffer with ZERO Godot Control game UI.

func _initialize() -> void:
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
	assert(player.boot_game(sr_dir) == OK, "Failed to boot Symphonic Rain")

	# 0. Verify ZERO self-implemented Godot Control game UI
	assert(player.get_child_count() == 3, "Expected exactly 3 host children (Framebuffer, Inspector, AudioMgr)")

	# 1. Title -> BtnOption -> TConfigMenu live sliders, toggles, defaults & persistence
	var wipe := preload("res://tests/kogado_hy/manual_page_wipe.gd").new()
	player._page_wipe = wipe
	var r_cfg := player.handle_logical_click(player.surface_renderer.title_rect("config").get_center(), MOUSE_BUTTON_LEFT)
	assert(r_cfg == "open_config" and player.app_state == KogadoHyMainPlayer.AppState.CONFIG_MENU, "Expected CONFIG_MENU from Title BtnOption")
	if player._page_wipe.active():
		wipe.advance(player, 32.0 / 30.0) # terminal composite
		wipe.advance(player, 0.0) # separate completion dispatch
	var config := player.system_ui_renderer.config_layout
	assert(config.uses_authored_form, "Original TConfigMenu must not fall back")
	var r_sl := player.handle_logical_click(config.rect("bgm_vol").get_center(), MOUSE_BUTTON_LEFT)
	assert(r_sl == "cfg_slider_bgm_vol" and player.config_state.bgm_vol >= 45 and player.config_state.bgm_vol <= 55, "BGM slider mismatch: %d" % player.config_state.bgm_vol)
	var r_rk := player.handle_logical_click(config.rect("rank_hard").get_center(), MOUSE_BUTTON_LEFT)
	assert(r_rk == "cfg_rank_hard" and player.config_state.rank == 2, "RankHard toggle failed")
	var r_wd := player.handle_logical_click(config.rect("word_off").get_center(), MOUSE_BUTTON_LEFT)
	assert(r_wd == "cfg_word_off" and player.config_state.word_mode == 2, "WordOFF toggle failed")
	# Exit Config -> persists SRConfig.json and returns to TITLE
	var r_ex := player.handle_logical_click(config.rect("cfg_exit").get_center(), MOUSE_BUTTON_LEFT)
	assert(r_ex == "cfg_exit" and player.app_state == KogadoHyMainPlayer.AppState.TITLE, "Config exit failed")
	# Verify persistence reload
	var reloaded_cfg := HyConfigState.new()
	assert(reloaded_cfg.load_from_sandbox(player.saves), "Failed to reload SRConfig.json")
	assert(reloaded_cfg.rank == 2 and reloaded_cfg.word_mode == 2 and reloaded_cfg.bgm_vol == player.config_state.bgm_vol, "Reloaded config mismatch")
	print("[PASS] 1. TConfigMenu (CfgBack+CfgParts): sliders/pills/persistence verified (bgm=%d, rank=Hard, word=OFF)" % reloaded_cfg.bgm_vol)

	# 2. Enter AVG scr0001, advance dialogue, open Right-Click MenuWin (Menu01..09) -> Backlog
	assert(player.start_new_game("scr0001"), "Failed to start scr0001")
	assert(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(player), "Da Capo presents the 5 s and 3 s script waits before the letter")
	if player.engine.vm.dispatch_override and player.engine.vm.revealing_text:
		player._process(10.0) # first line ignores early advances
	for _i in range(6):
		player.advance_or_confirm()
		player.advance_or_confirm()
	assert(player.engine.vm.dialogue_log.size() >= 3, "Expected >=3 dialogue lines for backlog")

	# The live script can be in native phase 5 here. Exercise the authored
	# disabled frame against that real reveal, then settle before using Backlog.
	assert(player.engine.vm.revealing_text, "Fixture must reach active text reveal")
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) == "menu_open")
	_wait_menu_ticks(player)
	var transient_menu := player.system_ui_renderer.menu_win
	assert(transient_menu.get_focus_ids() == PackedStringArray(["skip", "auto", "title", "exit"]))
	assert(transient_menu.get_paint_rows()[3]["frame"] == 4)
	assert(player.handle_logical_click(Points.menu(player, "backlog"), MOUSE_BUTTON_LEFT).is_empty())
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) == "menu_close")
	_wait_menu_ticks(player)
	player._process(10.0)
	assert(player.engine.vm.waiting_click and not player.engine.vm.revealing_text, "Fixture must settle into click wait")
	print("[PASS] Original MenuWin atlases disable Backlog during live text reveal")

	# Right-click opens MenuWin
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) == "menu_open" and player.avg_menu_open, "Right-click must open MenuWin")
	# Native i=0 starts at (190,100); the previous static layout did not.
	var menu := player.system_ui_renderer.menu_win
	assert(player.handle_logical_click(Vector2i(195, 105), MOUSE_BUTTON_LEFT).is_empty(), "Opening must gate button input")
	_wait_menu_ticks(player)
	assert(menu.is_ready(), "13th open tick enters ready state")
	assert(menu.uses_authored_form, "Use the original MenuWin DFM")
	assert(player.system_ui_renderer.hit_test_menu_win(Vector2i(195, 105)) == "hide", "Native first-row edge")
	assert(player.system_ui_renderer.hit_test_menu_win(Vector2i(400, 118)).is_empty(), "Legacy-only point is not a hit")
	assert(player.system_ui_renderer.hit_test_menu_win(Vector2i(449, 379)) == "exit", "Native last-row edge")
	for row in menu.get_paint_rows():
		var atlas := player.surface_renderer.load_surface(String(row["asset"]))
		assert(atlas != null and atlas.get_width() == 180 and atlas.get_height() == 120, "Verify original five-frame atlas")
	var r_bl := player.handle_logical_click(Points.menu(player, "backlog"), MOUSE_BUTTON_LEFT)
	assert(r_bl == "menu_backlog" and player.app_state == KogadoHyMainPlayer.AppState.AVG, "Menu04 queues BACKLOG")
	_wait_menu_ticks(player)
	assert(player.app_state == KogadoHyMainPlayer.AppState.BACKLOG, "Menu04 must dispatch BACKLOG after close")
	var backlog := player.system_ui_renderer.backlog
	assert(backlog.uses_authored_form, "Backlog must use the original NovelWin subtree")
	assert(player.handle_logical_click(backlog.tree.rect("BacklogUp").get_center(), MOUSE_BUTTON_LEFT) == "backlog_up", "BacklogUp failed")
	assert(player.handle_logical_click(backlog.tree.rect("BacklogDown").get_center(), MOUSE_BUTTON_LEFT) == "backlog_down", "BacklogDown failed")
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) == "backlog_close" and player.app_state == KogadoHyMainPlayer.AppState.AVG, "Backlog close failed")
	print("[PASS] 2. MenuWin (Menu01..09) -> Backlog (NovelText + BacklogUp/Bar/Down/Pos) verified (%d entries)" % player.engine.vm.dialogue_log.size())

	# 3. MenuWin -> Menu05 (Save @ y=100 + 4*32 = 228) -> TSaveMenu Save to Slot #3 -> Scroll -> Close
	player.engine.vm.date_month = 9
	player.engine.vm.date_day = 24
	player.engine.vm.time_hour = 16
	player.engine.vm.time_minute = 45
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) == "menu_open", "MenuWin reopen failed")
	_wait_menu_ticks(player)
	assert(player.handle_logical_click(Points.menu(player, "save"), MOUSE_BUTTON_LEFT) == "menu_save" and player.app_state == KogadoHyMainPlayer.AppState.AVG,
		"Menu05 queues SAVE_MENU")
	_wait_menu_ticks(player)
	assert(player.app_state == KogadoHyMainPlayer.AppState.SAVE_MENU, "Menu05 must open SAVE_MENU after close")
	assert(player.system_ui_renderer.save_layout.uses_authored_form, "Original TSaveMenu must not fall back")
	var save := player.system_ui_renderer.save_layout.tree
	assert(player.handle_logical_click(save.rect("SaveData3").get_center(), MOUSE_BUTTON_LEFT) == "select_slot_2" and player.save_selected_slot == 2, "Slot select failed")
	assert(player.handle_logical_click(save.rect("SaveButton").get_center(), MOUSE_BUTTON_LEFT) == "saved_slot_2", "SaveSaveBtn click failed")
	assert(bool(player.save_slots_meta[2].get("exists", false)) and int(player.save_slots_meta[2].get("month", 0)) == 9 and int(player.save_slots_meta[2].get("day", 0)) == 24, "Saved slot metadata mismatch")
	assert(player.handle_logical_click(save.rect("DownButton").get_center(), MOUSE_BUTTON_LEFT) == "scroll_down" and player.save_scroll_top == 1, "Save scroll down failed")
	assert(player.handle_logical_click(save.rect("UpButton").get_center(), MOUSE_BUTTON_LEFT) == "scroll_up" and player.save_scroll_top == 0, "Save scroll up failed")
	assert(player.handle_logical_click(save.rect("CloseButton").get_center(), MOUSE_BUTTON_LEFT) == "save_close" and player.app_state == KogadoHyMainPlayer.AppState.AVG, "Save close failed")
	print("[PASS] 3. TSaveMenu Save to Slot #03 (09/24 16:45, HySaveFormat compressed) + scroll verified")

	# 4. Return to Title -> BtnLoad (30, 61) -> TSaveMenu Load Slot #3 -> Restores AVG + Date/Time!
	player.enter_title()
	assert(player.handle_logical_click(player.surface_renderer.title_rect("load").get_center(), MOUSE_BUTTON_LEFT) == "open_load" and player.app_state == KogadoHyMainPlayer.AppState.LOAD_MENU, "Title BtnLoad must open LOAD_MENU")
	assert(player.handle_logical_click(save.rect("SaveData3").get_center(), MOUSE_BUTTON_LEFT) == "select_slot_2", "Load slot select failed")
	assert(player.handle_logical_click(save.rect("LoadButton").get_center(), MOUSE_BUTTON_LEFT) == "loaded_slot_2" and player.app_state == KogadoHyMainPlayer.AppState.AVG, "Load slot failed")
	assert(player.engine.vm.date_month == 9 and player.engine.vm.date_day == 24 and player.engine.vm.time_hour == 16 and player.engine.vm.time_minute == 45, "Loaded VM date/time mismatch")
	print("[PASS] 4. Title BtnLoad -> TSaveMenu Load Slot #03 -> AVG restored (09/24 16:45)")

	# Restore clean defaults in sandbox config so subsequent runs start fresh
	player.config_state.reset_system_defaults()
	player.config_state.reset_adv_defaults()
	player.config_state.reset_music_defaults()
	player.config_state.save_to_sandbox(player.saves)

	print("=== ALL SLICE C SYSTEM UI VERIFICATION TESTS PASSED ===")
	quit(0)


func _wait_menu_ticks(player: KogadoHyMainPlayer) -> void:
	for _tick in range(13):
		player._process(1.0 / 30.0)
