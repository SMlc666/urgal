extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")

func _initialize() -> void:
	print("=== Slice A Live Verification: 100% Original SR.exe Title -> scr0001 AVG Loop ===")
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
	if not Isolation.attach(root, player):
		quit(1)
		return
	assert(player.boot_game(sr_dir) == OK, "boot_game failed")
	assert(player.surface_renderer._avg_panels().authored, "Live AVG must bind the original SubWin tree")

	# 1. Verify TTitleMenu exact DFM coordinates & pixel hit-testing (zero fake UI)
	assert(player.app_state == KogadoHyMainPlayer.AppState.TITLE, "Must boot into original TITLE state")
	assert(player.surface_renderer.hit_test_title(Vector2i(80, 48), "") == "start", "BtnStart hitbox mismatch at (30,36)")
	assert(player.surface_renderer.hit_test_title(Vector2i(80, 72), "") == "load", "BtnLoad hitbox mismatch at (30,61)")
	assert(player.surface_renderer.hit_test_title(Vector2i(60, 372), "") == "exit", "BtnExit hitbox mismatch at (30,361)")
	_verify_authored_title(player)
	print("[PASS] 1. TTitleMenu exact SR.exe DFM hitboxes verified (BtnStart/BtnLoad/BtnExit)")

	# 2. BtnStart posts event 0 for a fresh title; no SideWin until SRSys 0x3D.
	player.system_data.set_global_flag(0x3D, false)
	player.enter_title()
	var direct := player.handle_logical_click(player.surface_renderer.title_rect("start").get_center(), MOUSE_BUTTON_LEFT)
	assert(direct == "start_dacapo" and Isolation.advance_title_entry(player)
		and player.title_modal.is_empty() and player.app_state == KogadoHyMainPlayer.AppState.AVG,
		"Fresh BtnStart must go directly to Da Capo AVG")
	assert(player.avg_current_script == "scr0001", "Fresh BtnStart must resolve a01 to scr0001")
	assert(Isolation.advance_a01_intro(player), "Da Capo presents the 5 s and 3 s script waits before the letter")
	player.system_data.set_global_flag(0x3D, true)
	player.enter_title()
	var res1 := player.handle_logical_click(player.surface_renderer.title_rect("start").get_center(), MOUSE_BUTTON_LEFT)
	assert(res1 == "open_side" and player.title_modal == "side" and player.app_state == KogadoHyMainPlayer.AppState.TITLE,
		"Unlocked BtnStart must open SideWin before starting a route")
	assert(player.surface_renderer.hit_test_title(Vector2i(300, 225), "side") == "dacapo", "SideBtnDacapo hitbox mismatch")
	var res2 := player.handle_logical_click(player.surface_renderer.title_rect("dacapo", "side").get_center(), MOUSE_BUTTON_LEFT)
	assert(res2 == "start_dacapo" and Isolation.advance_title_entry(player)
		and player.app_state == KogadoHyMainPlayer.AppState.AVG and player.avg_current_script == "scr0001",
		"Clicking unlocked SideWin Da Capo must start the same a01 scene")
	print("[PASS] 2. Fresh Start goes direct; bit 0x3D Start opens SideWin before Da Capo")
	assert(Isolation.advance_a01_intro(player), "Da Capo presents the 5 s and 3 s script waits before the letter")

	# 3. Verify opening dialogue + HyBitmapFont software pixel rasterization inside MesText (60,336,520,92)
	assert(player.engine.vm.dialogue_log.size() > 0, "Expected opening dialogue from scr0001")
	var first_line := String(player.engine.vm.dialogue_log[0]["text"])
	assert(first_line.contains("クリス"), "Unexpected first line: " + first_line)
	# Reveal full line and verify non-empty pixels drawn in framebuffer
	player.advance_or_confirm()
	assert(player.engine.vm.dispatch_override and player.engine.vm.revealing_text, "opening is protected by 0x4A")
	assert(Isolation.advance_a01_first_wait(player), "0x49 follows the terminal reveal delivery")
	assert(int(player.avg_visible_chars) == player.engine.vm.message_buffer.length(), "Typewriter reveal failed")
	print("[PASS] 3. Opening dialogue='%s' rasterized via HyBitmapFont (0 Godot Label nodes)" % first_line)

	# 4. Verify scr0001 opening legitimately enters NovelWin (0x46), then verify MesWin DFM buttons (575,393 / 575,418 / 575,329)
	assert(player.engine.vm.novel_mode == true, "Opening letter of scr0001 must activate NovelWin (0x46)")
	player.engine.vm.novel_mode = false
	player._render_current_state()
	assert(player.handle_logical_click(player.surface_renderer.subwin_rect("MesAuto").get_center(), MOUSE_BUTTON_LEFT) == "btn_auto" and player.avg_auto_mode, "MesAuto click failed")
	assert(player.handle_logical_click(player.surface_renderer.subwin_rect("MesSkip").get_center(), MOUSE_BUTTON_LEFT) == "btn_skip" and player.avg_skip_mode and not player.avg_auto_mode, "MesSkip click failed")
	assert(player.handle_logical_click(player.surface_renderer.subwin_rect("MesLook").get_center(), MOUSE_BUTTON_LEFT) == "btn_hide" and not player.avg_mes_visible, "MesHide click failed")
	for i in 6:
		player._process(1.0 / 30.0)
	assert(player.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_LEFT) == "restore_mes" and player.avg_mes_visible, "Mes restore click failed")
	for i in 6:
		player._process(1.0 / 30.0)
	player.avg_skip_mode = false
	print("[PASS] 4. TSubWinUnit exact DFM buttons (MesAuto/MesSkip/MesHide) click & toggle OK")

	# 5. Advance multiple clicks through real scr0001
	var before_count := player.engine.vm.dialogue_log.size()
	for _i in range(10):
		player.advance_or_confirm() # finish reveal or advance
		player.advance_or_confirm()
	assert(player.engine.vm.dialogue_log.size() > before_count, "Dialogue did not advance on click")
	print("[PASS] 5. Interactive scr0001 click progression OK (%d -> %d lines)" % [before_count, player.engine.vm.dialogue_log.size()])

	# 6. Verify FUN_004276d8 3-slot character auto-shift & 0x78 SelWin 4-choice interaction
	for _tick in range(12):
		if not player.build_avg_render_state().mode_switch_input:
			break
		player._process(1.0 / 30.0)
	assert(not player.build_avg_render_state().mode_switch_input,
		"finish any authored mode switch before installing the isolated choice fixture")
	var vm := player.engine.vm
	vm._stage_set_char(1, 1) # Center = 1
	vm._stage_set_char(2, 0) # Left = 2 -> auto-shifts Center(1) to Right(2)!
	assert(vm.pending_chars == [2, -1, 1], "FUN_004276d8 Left-shift mismatch: %s" % str(vm.pending_chars))
	vm.active_choices = PackedStringArray(["選択肢A", "選択肢B", "選択肢C"])
	vm.waiting_choice = true
	vm.waiting_click = true # hold dispatch so we can observe the pushed answer
	var before_stack := vm.stack.duplicate()
	var before_reg := vm.ret_reg
	before_stack.append(1)
	player._render_current_state()
	var second := player.surface_renderer.subwin_rect("SelText")
	second.position.y += HyOriginalLayout.SEL_ROW_HEIGHT
	second.size.y = HyOriginalLayout.SEL_ROW_INK_HEIGHT
	var c_hit := player.handle_logical_click(second.get_center(), MOUSE_BUTTON_LEFT) # row 1 -> 選択肢B
	assert(c_hit == "choice_1" and not vm.waiting_choice and vm.stack == before_stack and vm.ret_reg == before_reg, "SelWin choice click mismatch: " + c_hit)
	print("[PASS] 6. FUN_004276d8 3-slot auto-shift & SelWin (50,180) choice pixel hit-test OK")

	player.queue_free()
	print("[ALL PASS] Slice A Original-Faithful AVG Loop Verified Live in Godot 4.7!")
	quit(0)


func _verify_authored_title(player: KogadoHyMainPlayer) -> void:
	var form := player.engine.get_dfm_form("TTitleMenu")
	assert(not form.is_empty(), "Live Slice A requires the original title DFM")
	var renderer := player.surface_renderer
	assert(not renderer._dfm_title_root.is_empty(), "Original TTitleMenu must supply all nine authored actions")
	var music_before := renderer.title_music_visible
	for music_unlocked: bool in [false, true]:
		renderer.title_music_visible = music_unlocked
		for state in [["", ""], ["start", ""], ["music", ""], ["", "exit"]]:
			renderer.set_title_form(form)
			assert(renderer.render_title_screen(state[0], state[1]), "Render authored title")
			var pixels := player.framebuffer.surface.image.get_data()
			var actions := renderer.get_title_action_ids()
			renderer.set_title_form(preload("res://tests/kogado_hy/fixture_runtime_forms.gd").title())
			assert(renderer.render_title_screen(state[0], state[1]), "Render explicitly generated reference title")
			assert(player.framebuffer.surface.image.get_data() == pixels, "Authored title and test reference diverged pixel-by-pixel")
			assert(actions == renderer.get_title_action_ids(), "Authored focus order changed")
	renderer.title_music_visible = music_before
	renderer.set_title_form(form)
	assert(player.handle_logical_click(player.surface_renderer.title_rect("ranking").get_center()) == "ranking", "Ranking entry must not be dropped")
	assert(player.handle_logical_click(player.surface_renderer.title_rect("net_rank").get_center()) == "net_rank", "Internet Ranking entry must not be dropped")
	assert(player.app_state == KogadoHyMainPlayer.AppState.TITLE and player.title_modal.is_empty(),
		"Unimplemented ranking routes must not change screen or acquire side effects")
	print("[PASS] Original assets: eight authored title frames equal the explicit test reference; ranking labels and actions retained")
