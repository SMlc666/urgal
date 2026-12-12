extends "res://tests/native_modal_focus_smoke.gd"
## Run in its own process: successful authored Exit closes this SceneTree.
const Migration = preload("res://tools/migrate_cotomi_profile.gd")

func _run() -> void:
	Engine.max_fps = 90
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_absolute_path() or not args[1].is_absolute_path():
		_failed("usage: -- /absolute/original-game /absolute/native-profile")
		return
	save_dir = TestSupport.new_save_dir("cotomi_exit")
	var destination := ProjectSettings.globalize_path(save_dir)
	if DirAccess.make_dir_recursive_absolute(destination.get_base_dir()) != OK:
		_failed("cannot prepare isolated test parent")
		return
	var staged := Migration.migrate(args[1], destination)
	if not staged.get("ok", false):
		_failed(str(staged.get("error")))
		return
	print("COTOMI_EXIT_PROFILE=", destination)
	print("COTOMI_EXIT_PREV_CONFIG=", FileAccess.get_sha256(save_dir.path_join("config.dat")))
	print("COTOMI_EXIT_PREV_SYSTEM=", FileAccess.get_sha256(save_dir.path_join("system.dat")))
	player = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = args[0]
	player.save_dir_override = save_dir
	player.use_cotomi_game_saves = true
	player.start_in_title = true
	root.add_child(player)
	if not await _wait(func() -> bool:
		return player.vm != null and player.host != null and player.is_title_mode and _stack("GetCommand") and _is_interactive(_button(_find("ID_START"))), 3600):
		_failed("Title did not become interactive")
		return
	if not _activate(_find("ID_START")) or not await _wait(_story_ready, 1800):
		_failed("Story did not enter the authored wait")
		return
	for i in 3:
		player._advance_line()
		if not await _wait(_story_ready, 450):
			_failed("Story did not progress")
			return
	if not _activate(_find("ID_CONFIG")):
		_failed("cannot open Story settings")
		return
	var page := await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	var slider := _slider(page.find_form_item("ID_VOL_BGM")) if page != null else null
	if slider == null or not slider.editable:
		_failed("authored BGM slider is not available")
		return
	var new_value := slider.value - 1 if slider.value > slider.min_value else slider.value + 1
	slider.value = new_value
	var expected := new_value / 256.0
	if not await _wait(func() -> bool:
		return is_equal_approx(float(player.vm.globals_by_name["cnfObj"].get_field("volBgm")), expected), 300):
		_failed("authored config did not apply slider value")
		return
	if not _activate(_find("ID_END")) or not await _wait(func() -> bool:
		return _stack("AskGameExit") and _is_interactive(_button(_find("ID_YES"))), 900):
		_failed("authored exit confirmation is not available")
		return
	print("COTOMI_EXIT_EXPECTED_BGM=", expected)
	_activate(_find("ID_YES"))
	await create_timer(12.0).timeout
	_failed("normal exit did not complete")

func _failed(message: String) -> void:
	printerr("FAIL Cotomi settings exit: ", message)
	quit(1)
