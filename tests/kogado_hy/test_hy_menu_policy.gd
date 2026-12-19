extends SceneTree

## MenuWin native enable policy through the real AVG input entry point.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Main := preload("res://scenes/main.tscn")
const ALL := ["hide", "skip", "auto", "backlog", "save", "load", "config", "title", "exit"]
const SYSTEM_ONLY := ["save", "load", "config", "title", "exit"]
const READY_CHOICE := ["hide", "backlog", "save", "load", "config", "title", "exit"]
const TRANSIENT_PAUSE := ["skip", "auto", "title", "exit"]
var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _case(name: String, vm_fields: Dictionary, expected: Array, user_hidden: bool = false) -> void:
	var p := Main.instantiate() as KogadoHyMainPlayer
	if not Isolation.attach(root, p):
		_failures += 1
		return
	p.engine.vm = SR01ScriptVM.new()
	for key in vm_fields:
		p.engine.vm.set(key, vm_fields[key])
	p.app_state = KogadoHyMainPlayer.AppState.AVG
	p.avg_mes_visible = not user_hidden
	if p.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) != "menu_open":
		_failures += 1
		p.free()
		return
	for _tick in range(13):
		p._process(1.0 / 30.0)
	var menu := p.system_ui_renderer.menu_win
	var actual := menu.get_focus_ids()
	var mismatches := PackedStringArray()
	for row in menu.get_paint_rows():
		var action := String(row["id"])
		var rect: Rect2i = row["rect"]
		var should_enable := expected.has(action)
		if (menu.hit_test(rect.get_center()) == action) != should_enable or int(row["frame"]) != (0 if should_enable else 4):
			mismatches.append(action)
	if menu.is_ready() and actual == PackedStringArray(expected) and mismatches.is_empty():
		print("[PASS] ", name)
	else:
		print("[FAIL] ", name, " expected=", expected, " actual=", actual, " hit/frame=", mismatches)
		_failures += 1
	p.free()


func _missing_forms() -> void:
	var p := Main.instantiate() as KogadoHyMainPlayer
	if not Isolation.attach(root, p):
		_failures += 1
		return
	p.engine.vm = SR01ScriptVM.new()
	p.app_state = p.AppState.AVG
	p.system_ui_renderer.set_subwin_form({})
	p.system_ui_renderer.set_config_form({})
	p.open_backlog()
	if p.app_state != p.AppState.AVG or not p.ui_feature_error.contains("NovelWin"):
		_failures += 1
	p.open_config_menu()
	if p.app_state != p.AppState.AVG or not p.ui_feature_error.contains("TConfigMenu"):
		_failures += 1
	if p.handle_logical_click(Vector2i(320, 240), MOUSE_BUTTON_RIGHT) != "menu_unavailable" \
			or p.avg_menu_open or not p.ui_feature_error.contains("MenuWin"):
		_failures += 1
	p.free()


func _run() -> void:
	_missing_forms()
	_case("stable ordinary click wait", {"waiting_click": true}, ALL)
	_case("ready choice is not a timed pause", {
		"waiting_choice": true, "active_choices": PackedStringArray(["A", "B"]),
	}, READY_CHOICE)
	_case("hosted stage transition", {"waiting_stage": true}, ["title", "exit"])
	_case("script timer is not a click wait", {"wait_timer_ms": 500}, TRANSIENT_PAUSE)
	_case("text reveal is not a click wait", {"revealing_text": true, "message_buffer": "Line"}, TRANSIENT_PAUSE)
	_case("visibility dispatcher yield", {"visibility_yield": true}, TRANSIENT_PAUSE)
	_case("user-hidden overlay during stable click wait", {"waiting_click": true}, SYSTEM_ONLY, true)
	_case("script-hidden message is not the user overlay", {"waiting_click": true, "message_visible": false}, ALL)
	_case("untagged phase retains legacy compatibility", {}, ALL)
	_case("user hide and text reveal combine", {"revealing_text": true}, ["title", "exit"], true)
	print("MENU_POLICY_FAILURES=", _failures)
	quit(1 if _failures > 0 else 0)
