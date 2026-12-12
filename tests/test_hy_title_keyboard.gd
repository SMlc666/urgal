extends SceneTree

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		_failures += 1


func _key(p: KogadoHyMainPlayer, code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	p._input(event)


func _run() -> void:
	# An embedded entry never auto-boots a real game from KOGADO_SR_DIR.
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		quit(1)
		return
	p.engine.profile = SrTitleProfile.new()
	p.enter_title()
	_check(p.title_hovered.is_empty(), "Fresh title focus must start unassigned")
	_key(p, KEY_ENTER)
	_check(p.title_modal.is_empty(), "Enter with no focus cannot open the Start modal")
	_key(p, KEY_UP)
	_check(p.title_hovered == "start", "First arrow focuses the first visible action")
	_key(p, KEY_UP)
	_check(p.title_hovered == "start", "Up does not wrap above Start")
	_key(p, KEY_DOWN)
	_check(p.title_hovered == "load", "Down from Start focuses Load")
	_key(p, KEY_SPACE)
	_check(p.app_state == KogadoHyMainPlayer.AppState.LOAD_MENU, "Space dispatches focused Load")
	p.enter_title()
	for expected in ["start", "load", "album", "free_play", "ranking", "net_rank"]:
		_key(p, KEY_DOWN)
		_check(p.title_hovered == expected, "Expected focus " + expected + "; got " + p.title_hovered)
	_key(p, KEY_ENTER)
	_check(p.app_state == KogadoHyMainPlayer.AppState.TITLE and p.title_modal.is_empty(),
		"Unimplemented Internet Ranking remains inactive")
	_key(p, KEY_DOWN)
	_check(p.title_hovered == "config", "Down from Internet Ranking focuses Config")
	_key(p, KEY_ENTER)
	_check(p.app_state == KogadoHyMainPlayer.AppState.CONFIG_MENU, "Enter dispatches focused Config")

	p.system_data.set_global_flag(0x3C)
	p.enter_title()
	for expected in ["start", "load", "album", "music"]:
		_key(p, KEY_DOWN)
		_check(p.title_hovered == expected, "Music visibility must affect focus order")
	_key(p, KEY_ENTER)
	_check(p.app_state == KogadoHyMainPlayer.AppState.MUSIC_MODE, "Enter dispatches unlocked Music")

	p.enter_title()
	for i in range(20):
		_key(p, KEY_DOWN)
	_check(p.title_hovered == "exit", "Down does not wrap below Exit")
	_key(p, KEY_ENTER)
	_check(p.title_modal == "exit", "Enter dispatches the focused Exit action")
	p.free()
	if _failures == 0:
		print("[PASS] Root title keyboard shares visible action order and pointer dispatch")
	quit(1 if _failures > 0 else 0)
