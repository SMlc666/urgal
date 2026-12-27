extends SceneTree

const CsxVMReader = preload("res://scripts/csx_vm.gd")
const CsxHostClass = preload("res://scripts/csx_host.gd")
const HostWindowCommandOutput = preload("res://scripts/host_window_command_output.gd")
const TestSupport = preload("res://tests/test_support.gd")

var _owned_player: Node = null
var _test_save_dir := ""
var _finish_started := false


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("FAIL Pass game directory after --")
		await _finish(1)
		return

	var game_dir: String = args[0]
	var csx_path := game_dir.path_join("system/yosuga.csx")
	var data1_path := game_dir.path_join("data1.noa")
	var sound_path := game_dir.path_join("sound.noa")
	var title_noa_path := game_dir.path_join("system/title.noa")

	var csx_hash_before := FileAccess.get_sha256(csx_path)
	var data1_hash_before := FileAccess.get_sha256(data1_path)
	var sound_hash_before := FileAccess.get_sha256(sound_path)
	var title_hash_before := FileAccess.get_sha256(title_noa_path)

	print("[1/6] Launching AdvPlayer in Title Screen mode (--title) ...")
	var scene_res = load("res://scenes/adv_player.tscn")
	if scene_res == null:
		printerr("FAIL Could not load adv_player.tscn")
		await _finish(1)
		return

	var player = scene_res.instantiate()
	_owned_player = player
	player.game_dir = game_dir
	player.start_in_title = true
	var test_save_dir: String = TestSupport.new_save_dir("title_saveload")
	_test_save_dir = test_save_dir
	player.save_dir_override = test_save_dir
	root.add_child(player)

	var wait_frames := 0
	while not player.is_initialized and wait_frames < 200:
		await process_frame
		wait_frames += 1

	if not player.is_initialized:
		printerr("FAIL AdvPlayer failed to initialize in %d frames" % wait_frames)
		await _finish(1)
		return
	if not TestSupport.uses_isolated_saves(player.host, test_save_dir):
		printerr("FAIL AdvPlayer did not use isolated test saves: %s" % player.host.save_dir)
		await _finish(1)
		return
	print("  AdvPlayer initialized in %d frames" % wait_frames)

	# Verify Title Screen state
	if not player.is_title_mode:
		printerr("FAIL Expected is_title_mode == true")
		await _finish(1)
		return
	if not player.title_panel.visible:
		printerr("FAIL Expected title_panel.visible == true")
		await _finish(1)
		return

	# Verify that the original CSX Title() script created the visible title tree.
	var title_window = null
	var title_wait_frames := 0
	var title_deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < title_deadline:
		await process_frame
		title_wait_frames += 1
		if player.vm.data_vars.size() > 4:
			title_window = player.vm.data_vars[4].get("value", null)
			if title_window is CsxHostClass.HostWindow and _find_button_sprite(title_window.root_sprites, "ID_START") != null:
				break
	if not (title_window is CsxHostClass.HostWindow):
		printerr("FAIL Native Title() did not create a HostWindow")
		await _finish(1)
		return
	var title_bg_sprite = _find_sprite_by_size(title_window.root_sprites, Vector2i(800, 600))
	var title_logo_sprite = _find_sprite_by_size(title_window.root_sprites, Vector2i(354, 75))
	if title_bg_sprite == null or title_bg_sprite.texture == null:
		printerr("FAIL Native title tree has no 800x600 background texture")
		await _finish(1)
		return
	if title_logo_sprite == null or title_logo_sprite.texture == null:
		printerr("FAIL Native title tree has no 354x75 logo texture")
		await _finish(1)
		return
	print("  Native Title() background: %s (%dx%d), logo: (%dx%d)" % [
		title_bg_sprite.filename,
		title_bg_sprite.texture.get_width(), title_bg_sprite.texture.get_height(),
		title_logo_sprite.texture.get_width(), title_logo_sprite.texture.get_height()
	])
	if player.host_window_layer == null or not player.host_window_layer.visible:
		printerr("FAIL Native HostWindow renderer is hidden")
		await _finish(1)
		return
	if player.title_panel.get_child_count() != 0:
		printerr("FAIL Authored Title must not have hand-painted controls or artwork")
		await _finish(1)
		return

	# Verify title BGM
	print("  Current Title BGM: %s" % player.host.current_bgm)
	if player.host.current_bgm.to_lower() != "bgm07.mio":
		printerr("FAIL Expected title theme BGM07.mio, got %s" % player.host.current_bgm)
		await _finish(1)
		return

	var title_stream := player.bgm_player.stream as AudioStreamWAV
	if title_stream == null or title_stream.loop_mode != AudioStreamWAV.LOOP_FORWARD or title_stream.loop_begin != 161922 or title_stream.loop_end != 4973038:
		printerr("FAIL Original Title() must start the BGM07 PCM loop from the CSX parameters")
		await _finish(1)
		return

	print("[2/6] Transitioning from Title to New Game ...")
	if not player._activate_runtime_entry("ScenarioLoop", [player.start_scenario], "test-direct-scenario"):
		await _finish(1)
		return
	player._native_application_running = false
	player._exit_title_to_game()
	if player.is_title_mode or player.title_panel.visible:
		printerr("FAIL Title panel should be hidden after start game")
		await _finish(1)
		return

	# Advance scenario to build dialogue history
	var dialogues_seen := 0
	var frames := 0
	while dialogues_seen < 6 and frames < 300:
		await process_frame
		frames += 1
		if player.host != null and player.host.text_history.size() > dialogues_seen:
			dialogues_seen = player.host.text_history.size()
			var last_line: Dictionary = player.host.text_history[-1]
			print("  Dialogue %d: [%s] %s" % [dialogues_seen, last_line.get("speaker", ""), last_line.get("text", "")])
		if player.host != null and player.host.is_waiting_input:
			player._advance_line()

	if dialogues_seen < 4:
		printerr("FAIL Expected at least 4 dialogue lines before save, got %d" % dialogues_seen)
		await _finish(1)
		return

	print("[3/6] Saving to Slot 3 without an alternate UI ...")
	var ok_save = player.save_to_slot(3)
	if not ok_save:
		printerr("FAIL save_to_slot(3) failed")
		await _finish(1)
		return
	var saved_sc_obj: Variant = player.vm.globals_by_name.get("scObj", null)
	if not saved_sc_obj is CsxVMReader.CsxInstance:
		printerr("FAIL Original scObj must remain available after Save003")
		await _finish(1)
		return
	var saved_native_scenario_call := str(saved_sc_obj.get_field("scenarioCall"))
	if saved_native_scenario_call.is_empty():
		printerr("FAIL Save003 must retain its original scenarioCall")
		await _finish(1)
		return

	var info3: Dictionary = player.get_slot_info(3)
	print("  Slot 3 metadata present: %s" % info3["exists"])
	if not info3["exists"]:
		printerr("FAIL Slot 3 reported non-existent after save")
		await _finish(1)
		return
	if info3["comment"].is_empty():
		printerr("FAIL Slot 3 comment is empty")
		await _finish(1)
		return
	if info3["thumbnail"] == null:
		printerr("FAIL Slot 3 thumbnail is null")
		await _finish(1)
		return

	print("[5/6] Testing Return to Title and Loading Slot 3 ...")
	# Return to title screen
	player._show_title_screen()
	if not player.is_title_mode:
		printerr("FAIL Return to title screen failed")
		await _finish(1)
		return

	var slot_path: String = player.host.get_save_path("Save003.dat")
	var absolute_slot := ProjectSettings.globalize_path(slot_path)
	if DirAccess.rename_absolute(absolute_slot, absolute_slot + ".bak") != OK:
		printerr("FAIL Could not simulate interrupted slot commit")
		await _finish(1)
		return
	var corrupt_file := FileAccess.open(player.host.get_save_path("Save004.dat"), FileAccess.WRITE)
	corrupt_file.store_string("{}")
	corrupt_file.close()
	if player.get_slot_info(4)["exists"]:
		printerr("FAIL Corrupt slot without a backup must be empty in the slot list")
		await _finish(1)
		return
	if DirAccess.rename_absolute(absolute_slot + ".bak", absolute_slot) != OK:
		printerr("FAIL Could not restore slot 3 for native LoadSaveWindow selection")
		await _finish(1)
		return

	# Use the actual title button and slot-card confirmation.
	var continue_button: TextureButton
	var continue_deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < continue_deadline:
		await process_frame
		var window = player.vm.data_vars[4].get("value")
		if window is CsxHostClass.HostWindow:
			for sprite in window.root_sprites:
				if sprite.fields.get("form_page_id") != "ID_PAGE_MENU":
					continue
				for child in sprite.children:
					if child.btn_id == "ID_CONTINUE":
						var wrapper: Control = player.host_sprite_controls.get(child.get_instance_id())
						if wrapper != null and wrapper.is_visible_in_tree():
							continue_button = wrapper.get_node("NativeButton")
		if continue_button != null and not continue_button.disabled and continue_button.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			break
		continue_button = null
	if continue_button == null:
		printerr("FAIL Title Continue is missing")
		await _finish(1)
		return
	_click(continue_button)
	var native_save_load_root: CsxHostClass.HostSprite
	var native_save_load_wrapper: Control
	var native_host_window: CsxHostClass.HostWindow
	for frame in range(180):
		await process_frame
		var native_window: Variant = player.vm.data_vars[4].get("value", null) if player.vm.data_vars.size() > 4 else null
		if _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run") and native_window is CsxHostClass.HostWindow:
			native_host_window = native_window
			for candidate: CsxHostClass.HostSprite in native_window.root_sprites:
				if (
					candidate.size.x >= 600 and candidate.size.x <= 800
					and candidate.size.y >= 500 and candidate.size.y <= 600
					and _find_button_sprite(candidate.children, "ID_QSAVE") != null
				):
					native_save_load_root = candidate
					break
		if native_save_load_root != null:
			native_save_load_wrapper = player.host_sprite_controls.get(native_save_load_root.get_instance_id(), null)
			if native_save_load_wrapper != null and native_save_load_wrapper.is_visible_in_tree():
				break
	if native_save_load_root == null or native_save_load_wrapper == null or not native_save_load_wrapper.is_visible_in_tree():
		printerr("FAIL Original Title Continue must display LoadSaveWindow::run with a visible HostWindow tree (vm_error='%s', host_error='%s')" % [player.vm.last_error, player.host.last_error])
		await _finish(1)
		return
	if native_save_load_root.size != Vector2i(690, 574) or native_save_load_root.position != Vector2i(400, 300):
		printerr("FAIL Original LoadSaveWindow geometry mismatch: size=%s position=%s" % [native_save_load_root.size, native_save_load_root.position])
		await _finish(1)
		return
	if _find_button_sprite(native_save_load_root.children, "ID_QSAVE") == null:
		printerr("FAIL Original LoadSaveWindow must expose its ID_QSAVE control")
		await _finish(1)
		return
	print("  Original Title Continue opened the native LoadSaveWindow HostWindow tree.")
	var native_load_page: CsxHostClass.HostSprite = _find_host_sprite_by_form_page(native_host_window.root_sprites, "ID_PAGE_LOAD")
	var native_slot_page: CsxHostClass.HostSprite = native_load_page.find_form_item("ID_SELECT04") if native_load_page != null else null
	if native_slot_page == null or native_slot_page.position != Vector2i(0, 203) or native_slot_page.size != Vector2i(220, 170):
		printerr("FAIL Native LoadSaveWindow must render slot 04 (Save003) at its original card geometry: sprite=%s position=%s size=%s" % [str(native_slot_page), str(native_slot_page.position) if native_slot_page != null else "null", str(native_slot_page.size) if native_slot_page != null else "null"])
		await _finish(1)
		return
	var native_slot_button_sprite: CsxHostClass.HostSprite = native_slot_page.find_form_item("ID_SELECT")
	var native_slot_number: CsxHostClass.HostSprite = native_slot_page.find_form_item("ID_NUMBER")
	var native_slot_date: CsxHostClass.HostSprite = native_slot_page.find_form_item("ID_DATE")
	var native_slot_comment: CsxHostClass.HostSprite = native_slot_page.find_form_item("ID_COMMENT")
	if native_slot_button_sprite == null or native_slot_number == null or native_slot_date == null or native_slot_comment == null:
		printerr("FAIL Native Save003 card must expose select, number, date, and comment items")
		await _finish(1)
		return
	if native_slot_button_sprite.full_btn_id != "ID_PAGE_LOAD\\\\ID_SELECT04\\\\ID_SELECT":
		printerr("FAIL Native Save003 button command path mismatch: %s" % native_slot_button_sprite.full_btn_id)
		await _finish(1)
		return
	var native_slot_captures: Array = []
	var native_slot_usage: String = player.vm._is_match_usage(HostWindowCommandOutput.sprite_command_ids(native_slot_button_sprite).get("full_id", ""), "%s&\\\\ID_SELECT&(<0-9>*)&\\\\ID_SELECT&", native_slot_captures)
	if native_slot_usage != "" or native_slot_captures != ["04"]:
		printerr("FAIL Original LoadSaveWindow selector must preserve its zero-padded slot capture: usage='%s' captures=%s" % [native_slot_usage, str(native_slot_captures)])
		await _finish(1)
		return
	if native_slot_number.text_content != "０４" or native_slot_date.text_content.is_empty() or native_slot_comment.text_content != str(info3["comment"]):
		printerr("FAIL Native Save003 metadata mismatch: number='%s' date='%s' comment='%s'" % [native_slot_number.text_content, native_slot_date.text_content, native_slot_comment.text_content])
		await _finish(1)
		return
	var native_slot_thumbnail: CsxHostClass.HostSprite = _find_host_sprite_by_geometry(native_host_window.root_sprites, Vector2i(120, 90), Vector2i(95, 208))
	if native_slot_thumbnail == null or native_slot_thumbnail.children.size() != 1:
		printerr("FAIL Native Save003 thumbnail overlay is missing")
		await _finish(1)
		return
	var native_slot_thumbnail_image: CsxHostClass.HostSprite = native_slot_thumbnail.children[0]
	if native_slot_thumbnail_image.filename.to_lower() != "save003.dat" or native_slot_thumbnail_image.texture == null or native_slot_thumbnail_image.image == null or native_slot_thumbnail_image.image.get_size() != Vector2i(120, 90):
		printerr("FAIL Native Save003 thumbnail did not load from the isolated save slot: filename='%s' size=%s" % [native_slot_thumbnail_image.filename, str(native_slot_thumbnail_image.size)])
		await _finish(1)
		return
	print("  Native Save003 card shows the original command path, metadata, and 120x90 thumbnail.")
	if OS.get_environment("Y2K_DUMP_NATIVE_SAVELOAD") == "1":
		var native_buttons: Array[String] = []
		_collect_native_buttons(native_host_window.root_sprites, native_buttons)
		print("  Native Save/Load controls:\n    " + "\n    ".join(native_buttons))
		var stack_names: Array[String] = []
		for frame: Variant in player.vm.call_stack:
			stack_names.append(str(frame.name))
		print("  VM state halted=%s running=%s vm_error='%s' host_error='%s' stack=%s" % [str(player.vm.is_halted), str(player.is_running), player.vm.last_error, player.host.last_error, str(stack_names)])
		_dump_native_sprite_tree(native_host_window.root_sprites, 0)
		var resource_manager: Variant = native_save_load_root.form_resources
		if resource_manager == null:
			print("  Native LoadSave HostSprite has no form resource manager reference.")
		else:
			print("  Form resource archive=%s pages=%s" % [resource_manager.loaded_archive_name, str(resource_manager.skin_pages.keys())])
			for page_id in ["ID_PAGE_LOAD", "ID_PAGE_SAVE"]:
				var page: Dictionary = resource_manager.skin_pages.get(page_id, {})
				var page_buttons: Array[String] = []
				for button: Dictionary in page.get("buttons", []):
					page_buttons.append(str(button.get("id", "")))
				print("  Skin page %s present=%s buttons=%s" % [page_id, not page.is_empty(), str(page_buttons)])
	var native_slot_wrapper: Control = player.host_sprite_controls.get(native_slot_button_sprite.get_instance_id(), null)
	var native_slot_button: TextureButton = native_slot_wrapper.get_node_or_null("NativeButton") if native_slot_wrapper != null else null
	if native_slot_button == null or native_slot_button.disabled:
		printerr("FAIL Native Save003 selector must be enabled and rendered as a TextureButton")
		await _finish(1)
		return
	_click(native_slot_button)
	var native_confirm_window: CsxHostClass.HostWindow = null
	var native_confirm_page: CsxHostClass.HostSprite = null
	var native_confirm_yes_sprite: CsxHostClass.HostSprite = null
	var native_confirm_no_sprite: CsxHostClass.HostSprite = null
	var native_confirm_yes_wrapper: Control = null
	var native_confirm_no_wrapper: Control = null
	var native_confirm_yes_button: TextureButton = null
	var native_confirm_no_button: TextureButton = null
	for frame in range(120):
		await process_frame
		var active_window: Variant = player.vm.data_vars[4].get("value", null) if player.vm.data_vars.size() > 4 else null
		if active_window is CsxHostClass.HostWindow:
			native_confirm_window = active_window
			native_confirm_page = _find_host_sprite_by_form_page(native_confirm_window.root_sprites, "ID_PAGE_CONFIRM")
			native_confirm_yes_sprite = _find_button_sprite(native_confirm_window.root_sprites, "ID_YES")
			native_confirm_no_sprite = _find_button_sprite(native_confirm_window.root_sprites, "ID_NO")
			native_confirm_yes_wrapper = player.host_sprite_controls.get(native_confirm_yes_sprite.get_instance_id(), null) if native_confirm_yes_sprite != null else null
			native_confirm_no_wrapper = player.host_sprite_controls.get(native_confirm_no_sprite.get_instance_id(), null) if native_confirm_no_sprite != null else null
			native_confirm_yes_button = native_confirm_yes_wrapper.get_node_or_null("NativeButton") if native_confirm_yes_wrapper != null else null
			native_confirm_no_button = native_confirm_no_wrapper.get_node_or_null("NativeButton") if native_confirm_no_wrapper != null else null
		if (
			_native_stack_has(player.vm.call_stack, "Confirm")
			and native_confirm_page != null
			and native_confirm_yes_button != null and native_confirm_yes_button.is_visible_in_tree() and not native_confirm_yes_button.disabled
			and native_confirm_no_button != null and native_confirm_no_button.is_visible_in_tree() and not native_confirm_no_button.disabled
		):
			break
	if (
		not _native_stack_has(player.vm.call_stack, "Confirm")
		or native_confirm_page == null
		or native_confirm_yes_button == null or not native_confirm_yes_button.is_visible_in_tree()
		or native_confirm_no_button == null or not native_confirm_no_button.is_visible_in_tree()
	):
		var native_stack_after_click: Array[String] = []
		for stack_frame: Variant in player.vm.call_stack:
			native_stack_after_click.append(str(stack_frame.name))
		printerr("FAIL Selecting native Save003 must show original CSX ID_PAGE_CONFIRM with interactive ID_YES/ID_NO (active_window=%s page=%s yes=%s no=%s title=%s custom_modal=%s stack=%s vm_error='%s' host_error='%s')" % [str(native_confirm_window.get_instance_id()) if native_confirm_window != null else "null", str(native_confirm_page), str(native_confirm_yes_button), str(native_confirm_no_button), str(player.is_title_mode), str(player.find_child("ConfirmModal", true, false) != null), str(native_stack_after_click), player.vm.last_error, player.host.last_error])
		await _finish(1)
		return
	_click(native_confirm_no_button)
	for frame in range(120):
		await process_frame
		if not _native_stack_has(player.vm.call_stack, "Confirm"):
			break
	if _native_stack_has(player.vm.call_stack, "Confirm") or not _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run") or player.host.pending_confirmation_active:
		printerr("FAIL Rejecting native CSX confirmation must return to the live LoadSaveWindow")
		await _finish(1)
		return
	await create_timer(0.45).timeout
	for pressed in [true, false]:
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = pressed
		root.push_input(esc)
	var close_load_deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < close_load_deadline:
		await process_frame
		if not _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run"):
			break
	if _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run") or not player.is_title_mode:
		printerr("FAIL Original LoadSaveWindow must return to the Title() loop on its authored Esc")
		await _finish(1)
		return
	if DirAccess.rename_absolute(absolute_slot, absolute_slot + ".bak") != OK:
		printerr("FAIL Could not re-create interrupted slot commit for backup recovery test")
		await _finish(1)
		return
	if not player.load_from_slot(3):
		printerr("FAIL Direct isolated backup restore must recover Slot 3")
		await _finish(1)
		return

	if player.is_title_mode or player.title_panel.visible:
		printerr("FAIL Loading save did not exit title mode")
		await _finish(1)
		return

	# Advance scenario again to confirm story continues
	var post_load_dialogues := 0
	frames = 0
	while post_load_dialogues < 3 and frames < 200:
		await process_frame
		frames += 1
		if player.host != null and player.host.is_waiting_input:
			post_load_dialogues += 1
			player._advance_line()

	if post_load_dialogues < 3:
		printerr("FAIL Story did not advance after loading Slot 3")
		await _finish(1)
		return
	print("  Successfully progressed %d steps after loading Slot 3" % post_load_dialogues)

	print("[6/7] Testing accepted native Title Continue load ...")
	player._show_title_screen()
	var reload_continue_button: TextureButton
	var reload_title_deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < reload_title_deadline:
		await process_frame
		var reload_title_window: Variant = player.vm.data_vars[4].get("value", null) if player.vm.data_vars.size() > 4 else null
		if reload_title_window is CsxHostClass.HostWindow:
			for sprite: CsxHostClass.HostSprite in reload_title_window.root_sprites:
				if sprite.fields.get("form_page_id") != "ID_PAGE_MENU":
					continue
				var continue_sprite := sprite.find_form_item("ID_CONTINUE")
				var continue_wrapper: Control = player.host_sprite_controls.get(continue_sprite.get_instance_id(), null) if continue_sprite != null else null
				if continue_wrapper != null and continue_wrapper.is_visible_in_tree():
					reload_continue_button = continue_wrapper.get_node_or_null("NativeButton")
		if reload_continue_button != null and not reload_continue_button.disabled and reload_continue_button.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			break
		reload_continue_button = null
	if reload_continue_button == null:
		printerr("FAIL Re-entered Title() must expose Continue for the native accepted-load path")
		await _finish(1)
		return
	_click(reload_continue_button)
	var accepted_slot_button: TextureButton
	var accepted_card_deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < accepted_card_deadline:
		await process_frame
		var candidate_window: Variant = player.vm.native_ui_host_window()
		if not _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run") or not candidate_window is CsxHostClass.HostWindow:
			continue
		for owned: CsxHostClass.HostSprite in player.vm.native_modal_surfaces(player.vm.front_native_modal_frame()):
			if owned.get_root_window() != candidate_window or owned.fields.get("form_page_id") != "ID_PAGE_LOAD":
				continue
			var slot_page := owned.find_form_item("ID_SELECT04")
			var slot := slot_page.find_form_item("ID_SELECT") if slot_page != null else null
			if slot == null or not player._can_deliver_native_sprite_input(slot):
				continue
			var wrapper: Control = player.host_sprite_controls.get(slot.get_instance_id(), null)
			accepted_slot_button = wrapper.get_node_or_null("NativeButton") if wrapper != null else null
			if accepted_slot_button != null and accepted_slot_button.is_visible_in_tree() and not accepted_slot_button.disabled:
				break
			accepted_slot_button = null
		if accepted_slot_button != null:
			break
	if accepted_slot_button == null or accepted_slot_button.disabled:
		printerr("FAIL Native LoadSaveWindow must enable the populated Save003 slot")
		await _finish(1)
		return
	_click(accepted_slot_button)
	var accepted_confirm_window: CsxHostClass.HostWindow = null
	var accepted_confirm_page: CsxHostClass.HostSprite = null
	var accepted_confirm_yes_sprite: CsxHostClass.HostSprite = null
	var accepted_confirm_no_sprite: CsxHostClass.HostSprite = null
	var accepted_confirm_yes_wrapper: Control = null
	var accepted_confirm_no_wrapper: Control = null
	var accepted_confirm_yes_button: TextureButton = null
	var accepted_confirm_no_button: TextureButton = null
	for frame in range(120):
		await process_frame
		var accepted_active_window: Variant = player.vm.data_vars[4].get("value", null) if player.vm.data_vars.size() > 4 else null
		if accepted_active_window is CsxHostClass.HostWindow:
			accepted_confirm_window = accepted_active_window
			accepted_confirm_page = _find_host_sprite_by_form_page(accepted_confirm_window.root_sprites, "ID_PAGE_CONFIRM")
			accepted_confirm_yes_sprite = _find_button_sprite(accepted_confirm_window.root_sprites, "ID_YES")
			accepted_confirm_no_sprite = _find_button_sprite(accepted_confirm_window.root_sprites, "ID_NO")
			accepted_confirm_yes_wrapper = player.host_sprite_controls.get(accepted_confirm_yes_sprite.get_instance_id(), null) if accepted_confirm_yes_sprite != null else null
			accepted_confirm_no_wrapper = player.host_sprite_controls.get(accepted_confirm_no_sprite.get_instance_id(), null) if accepted_confirm_no_sprite != null else null
			accepted_confirm_yes_button = accepted_confirm_yes_wrapper.get_node_or_null("NativeButton") if accepted_confirm_yes_wrapper != null else null
			accepted_confirm_no_button = accepted_confirm_no_wrapper.get_node_or_null("NativeButton") if accepted_confirm_no_wrapper != null else null
		if (
			_native_stack_has(player.vm.call_stack, "Confirm")
			and accepted_confirm_page != null
			and accepted_confirm_yes_button != null and accepted_confirm_yes_button.is_visible_in_tree() and not accepted_confirm_yes_button.disabled
			and accepted_confirm_no_button != null and accepted_confirm_no_button.is_visible_in_tree() and not accepted_confirm_no_button.disabled
		):
			break
	if (
		not _native_stack_has(player.vm.call_stack, "Confirm")
		or accepted_confirm_page == null
		or accepted_confirm_yes_button == null or not accepted_confirm_yes_button.is_visible_in_tree()
		or accepted_confirm_no_button == null or not accepted_confirm_no_button.is_visible_in_tree()
		or player.host.pending_confirmation_active
	):
		printerr("FAIL Accepted native slot selection must show original CSX ID_PAGE_CONFIRM with enabled ID_YES/ID_NO controls (window=%s page=%s yes=%s no=%s host_confirm_pending=%s)" % [str(accepted_confirm_window.get_instance_id()) if accepted_confirm_window != null else "null", str(accepted_confirm_page), str(accepted_confirm_yes_button), str(accepted_confirm_no_button), str(player.host.pending_confirmation_active)])
		await _finish(1)
		return
	var pre_load_sc_obj: Variant = player.vm.globals_by_name.get("scObj", null)
	if not pre_load_sc_obj is CsxVMReader.CsxInstance:
		printerr("FAIL Native Title load must begin with an original scObj instance")
		await _finish(1)
		return
	var native_load_mutation := "__NATIVE_TITLE_LOAD_MUTATION__"
	pre_load_sc_obj.set_field("scenarioCall", native_load_mutation)
	if pre_load_sc_obj.get_field("scenarioCall") != native_load_mutation:
		printerr("FAIL Could not inject the native-load restore discriminator")
		await _finish(1)
		return
	_click(accepted_confirm_yes_button)
	for frame in range(240):
		await process_frame
		if not player.is_title_mode and not _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run"):
			break
	if player.is_title_mode or player.title_panel.visible or _native_stack_has(player.vm.call_stack, "LoadSaveWindow::run") or player.vm.awaiting_host_confirmation:
		var accepted_stack_names: Array[String] = []
		for accepted_frame: Variant in player.vm.call_stack:
			accepted_stack_names.append(str(accepted_frame.name))
		var accepted_active_window: Variant = player.vm.data_vars[4].get("value", null) if player.vm.data_vars.size() > 4 else null
		printerr("FAIL Accepting native Save003 confirmation must resume loaded scenario (title=%s title_panel=%s loadsave_frame=%s confirm_frame=%s awaiting_host_confirm=%s running=%s waiting_input=%s active_window=%s stack=%s ip=0x%X vm_error='%s' host_error='%s')" % [str(player.is_title_mode), str(player.title_panel.visible), str(_native_stack_has(player.vm.call_stack, "LoadSaveWindow::run")), str(_native_stack_has(player.vm.call_stack, "Confirm")), str(player.vm.awaiting_host_confirmation), str(player.is_running), str(player.host.is_waiting_input), str(accepted_active_window.get_instance_id()) if accepted_active_window is Object else "null", str(accepted_stack_names), player.vm.ip, player.vm.last_error, player.host.last_error])
		await _finish(1)
		return
	var restored_native_sc_obj: Variant = player.vm.globals_by_name.get("scObj", null)
	if (
		not restored_native_sc_obj is CsxVMReader.CsxInstance
		or str(restored_native_sc_obj.get_field("scenarioCall")) != saved_native_scenario_call
		or not _native_stack_has(player.vm.call_stack, "Starting")
		or not _native_stack_has(player.vm.call_stack, "ScenarioLoop")
	):
		printerr("FAIL Native Title load must restore Save003 scenarioCall and invoke the continuation inside the original application (expected='%s' actual='%s' ip=0x%X pending=%s)" % [saved_native_scenario_call, str(restored_native_sc_obj.get_field("scenarioCall")) if restored_native_sc_obj is CsxVMReader.CsxInstance else "invalid", player.vm.ip, str(player.vm.pending_call_args)])
		await _finish(1)
		return
	print("  Native Title load restored Save003 scenarioCall '%s' after an in-memory mutation." % saved_native_scenario_call)
	var native_load_dialogues := 0
	frames = 0
	while native_load_dialogues < 2 and frames < 200:
		await process_frame
		frames += 1
		if player.host != null and player.host.is_waiting_input:
			native_load_dialogues += 1
			player._advance_line()
	if native_load_dialogues < 2 or not player.vm.last_error.is_empty():
		printerr("FAIL Native LoadSaveWindow load did not resume and advance story dialogue")
		await _finish(1)
		return
	print("  Native Title Continue loaded Save003 and resumed story input.")

	print("[7/7] Testing ToneFilter Shader Effects & Integrity Check ...")
	# Test ToneFilter transitions
	player.host.set_tone_filter("SEPIA")
	var sepia_mode = player.tone_material.get_shader_parameter("filter_mode")
	print("  SEPIA filter mode: %s (expected 1)" % sepia_mode)
	if int(sepia_mode) != 1:
		printerr("FAIL Expected filter_mode 1 for SEPIA, got ", sepia_mode)
		await _finish(1)
		return

	player.host.set_tone_filter("MONO")
	var mono_mode = player.tone_material.get_shader_parameter("filter_mode")
	print("  MONO filter mode: %s (expected 2)" % mono_mode)
	if int(mono_mode) != 2:
		printerr("FAIL Expected filter_mode 2 for MONO, got ", mono_mode)
		await _finish(1)
		return

	player.host.set_tone_filter("NORMAL")
	var normal_mode = player.tone_material.get_shader_parameter("filter_mode")
	print("  NORMAL filter mode: %s (expected 0)" % normal_mode)
	if int(normal_mode) != 0:
		printerr("FAIL Expected filter_mode 0 for NORMAL, got ", normal_mode)
		await _finish(1)
		return

	# Integrity verification of original assets
	print("  Verifying pristine status of local game assets...")
	var csx_hash_after := FileAccess.get_sha256(csx_path)
	var data1_hash_after := FileAccess.get_sha256(data1_path)
	var sound_hash_after := FileAccess.get_sha256(sound_path)
	var title_hash_after := FileAccess.get_sha256(title_noa_path)

	if csx_hash_before != csx_hash_after:
		printerr("FAIL csx file modified! Before: %s, After: %s" % [csx_hash_before, csx_hash_after])
		await _finish(1)
		return
	if data1_hash_before != data1_hash_after:
		printerr("FAIL data1.noa file modified! Before: %s, After: %s" % [data1_hash_before, data1_hash_after])
		await _finish(1)
		return
	if sound_hash_before != sound_hash_after:
		printerr("FAIL sound.noa file modified! Before: %s, After: %s" % [sound_hash_before, sound_hash_after])
		await _finish(1)
		return
	if title_hash_before != title_hash_after:
		printerr("FAIL title.noa file modified! Before: %s, After: %s" % [title_hash_before, title_hash_after])
		await _finish(1)
		return

	print("  All local game archives remain 100% pristine and unmodified.")
	print("PASS Title Screen, Native LoadSaveWindow, Multi-Slot Save/Load and ToneFilter Smoke Test!")
	await _finish(0)


func _find_button_sprite(sprites: Array, button_id: String):
	for sprite in sprites:
		if sprite is CsxHostClass.HostSprite:
			if sprite.btn_id == button_id:
				return sprite
			var child_match = _find_button_sprite(sprite.children, button_id)
			if child_match != null:
				return child_match
	return null


func _find_sprite_by_size(sprites: Array, size: Vector2i):
	for sprite in sprites:
		if sprite is CsxHostClass.HostSprite:
			if sprite.size == size:
				return sprite
			var child_match = _find_sprite_by_size(sprite.children, size)
			if child_match != null:
				return child_match
	return null


func _collect_native_buttons(sprites: Array, output: Array[String]) -> void:
	for sprite: CsxHostClass.HostSprite in sprites:
		var form_page_id := str(sprite.fields.get("form_page_id", ""))
		var form_item_id := str(sprite.fields.get("form_item_id", ""))
		var control_type := str(sprite.fields.get("control_type", ""))
		if sprite.is_button or not sprite.btn_id.is_empty() or not sprite.full_btn_id.is_empty() or not form_page_id.is_empty() or not form_item_id.is_empty() or not control_type.is_empty():
			output.append("button=%s full=%s page=%s item=%s control=%s text=%s size=%s enabled=%s visible=%s" % [
				sprite.btn_id, sprite.full_btn_id, form_page_id, form_item_id, control_type, sprite.display_text(), str(sprite.size), str(sprite.is_enabled), str(sprite.is_visible)
			])
		_collect_native_buttons(sprite.children, output)


func _dump_native_sprite_tree(sprites: Array, depth: int) -> void:
	for sprite: CsxHostClass.HostSprite in sprites:
		var manager_name := "null"
		if sprite.form_resources != null:
			manager_name = str(sprite.form_resources.loaded_archive_name)
		print("%sSPR id=%d button=%s full=%s page=%s item=%s control=%s size=%s pos=%s visible=%s enabled=%s children=%d image=%s texture=%s manager=%s scroll=%s range=%s text='%s'" % [
			"  ".repeat(depth), sprite.get_instance_id(), sprite.btn_id, sprite.full_btn_id,
			str(sprite.fields.get("form_page_id", "")), str(sprite.fields.get("form_item_id", "")),
			str(sprite.fields.get("control_type", "")), str(sprite.size), str(sprite.position),
			str(sprite.is_visible), str(sprite.is_enabled), sprite.children.size(),
			str(sprite.image != null), str(sprite.texture != null), manager_name,
			str(sprite.fields.get("scroll_position", "")), str(sprite.fields.get("scroll_range", "")), sprite.display_text()
		])
		_dump_native_sprite_tree(sprite.children, depth + 1)


func _find_host_sprite_by_form_page(sprites: Array, page_id: String) -> CsxHostClass.HostSprite:
	for sprite in sprites:
		if not sprite is CsxHostClass.HostSprite:
			continue
		if str(sprite.fields.get("form_page_id", "")) == page_id:
			return sprite
		var nested_match := _find_host_sprite_by_form_page(sprite.children, page_id)
		if nested_match != null:
			return nested_match
	return null


func _find_host_sprite_by_geometry(sprites: Array, target_size: Vector2i, target_position: Vector2i) -> CsxHostClass.HostSprite:
	for sprite in sprites:
		if not sprite is CsxHostClass.HostSprite:
			continue
		if sprite.size == target_size and sprite.position == target_position and sprite.is_visible:
			return sprite
		var nested_match = _find_host_sprite_by_geometry(sprite.children, target_size, target_position)
		if nested_match != null:
			return nested_match
	return null


func _native_stack_has(stack: Array, function_name: String) -> bool:
	for frame: Variant in stack:
		if frame.name == function_name:
			return true
	return false


func _click(control: Control) -> void:
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = control.get_global_rect().get_center()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		root.push_input(click, true)


func _finish(exit_code: int) -> void:
	if _finish_started:
		return
	_finish_started = true
	if is_instance_valid(_owned_player):
		if _owned_player.has_method("_shutdown_runtime_session"):
			_owned_player.call("_shutdown_runtime_session")
		_owned_player.queue_free()
		await process_frame
		# WAV playbacks are released asynchronously by AudioServer; drain before
		# process exit so ObjectDB diagnostics distinguish test teardown from leaks.
		await create_timer(0.25).timeout
	if not _test_save_dir.is_empty():
		TestSupport.remove_test_saves(_test_save_dir)
	quit(exit_code)
