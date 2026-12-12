extends "res://tests/native_modal_focus_smoke.gd"
## Start the actual application and hit independent sibling panels in one
## original gallery receiver. Tab selection and cancellation must reach CSX.

func _run() -> void:
	Engine.max_fps = 100
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	var original: Array[String] = _original_hashes(game) if not game.is_empty() else []
	var failure := await _verify_gallery(game)
	await _teardown()
	if not game.is_empty() and (original.has("") or original != _original_hashes(game)):
		failure = "original resource hashes changed"
	if not failure.is_empty():
		printerr("FAIL authored gallery receiver: ", failure)
		quit(1)
	else:
		print("PASS authored gallery tab input and authored Esc work across receiver-owned sibling panels")
		quit(0)


func _verify_gallery(game: String) -> String:
	if game.is_empty() or not await _boot(game, true):
		return "original application did not boot"
	if not await _wait(func() -> bool: return _stack("Logo"), 1000):
		return "original application did not enter logo"
	# Seed the actual authored unlock only within the test's isolated saves.
	if not player.vm.call_function_sync("OnGameClear", [], 100000).get("ok", false):
		return "could not author the isolated gallery unlock"
	if not await _wait(func() -> bool: return _is_interactive(_button(_find("ID_APPRECIATION"))), 1800):
		return "authored title never enabled its unlocked gallery button"
	_pointer_click(_button(_find("ID_APPRECIATION")))
	if not await _wait(func() -> bool:
		return player.native_appreciation_mode and _is_interactive(_button(_find("ID_REC"))), 1200):
		return "gallery tab pane never took authored input: " + _describe_state()

	var tabs := _find("ID_REC")
	var tab_surface := tabs.parent_sprite
	var frame: Variant = player.vm.front_native_modal_frame()
	var surfaces: Array = player.vm.native_modal_surfaces(frame)
	if not surfaces.has(tab_surface):
		return "tab pane is not in its receiver's active surface group"
	_pointer_click(_button(tabs))
	if not await _wait(func() -> bool:
		for active in player.vm.call_stack:
			if active.name == "Appreciation":
				var viewer: Variant = active.get_local("view")
				if viewer != null and viewer.get_field("selPage") == 3:
					return _is_interactive(_button(_find("ID_CLOSE")))
		return false, 700):
		return "clicking the authored recollection tab did not switch pages"

	var close := _find("ID_CLOSE")
	if close.parent_sprite == tab_surface or not player.vm.native_modal_surfaces(player.vm.front_native_modal_frame()).has(close.parent_sprite):
		return "independent close pane is not in the same authored input group"
	_tap(KEY_ESCAPE)
	if not await _wait(func() -> bool:
		return player.is_title_mode and not player.native_appreciation_mode and _is_interactive(_button(_find("ID_APPRECIATION"))), 1200):
		return "authored gallery Esc did not return to an interactive title"
	return ""
