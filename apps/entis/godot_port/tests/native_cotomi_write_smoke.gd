extends "res://tests/native_save_slot_layout_smoke.gd"
const Context = preload("res://scripts/native_save_context.gd")

func _boot(game: String, title: bool) -> bool:
	player = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = game
	player.start_in_title = title
	player.start_scenario = "00_Z000"
	save_dir = TestSupport.configure_player_saves(player, "cotomi_candidate")
	player.use_cotomi_game_saves = true
	root.add_child(player)
	return await _wait(func() -> bool:
		return player.is_initialized and player.host != null and player.host.use_cotomi_game_saves and TestSupport.uses_isolated_saves(player.host, save_dir), 750)

func _exercise(game: String) -> String:
	var error := await super._exercise(game)
	if not error.is_empty():
		return error
	for name: String in ["system.dat", "config.dat", "QSave.dat", "Save001.dat"]:
		var path := save_dir.path_join(name)
		if not Context.read(path).get("ok", false):
			return "ordinary CSX dispatch did not write native " + name
	if not Context.read_thumbnail(save_dir.path_join("Save001.dat")).get("ok", false):
		return "ordinary CSX dispatch did not embed its captured BMP"
	print("PASS original CSX direct Cotomi write: system, config, numbered save and quicksave (isolated candidate)")
	return ""
