extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const EXIT := Vector2(574, 443)
const BGM_CENTER := Vector2(205, 86)

# Retain the port's current logical geometry; this fixture isn't a claim of
# recovered native control rectangles.
const SLIDERS := [
	["bgm_vol", "BGMV", Vector2(205, 86), 0, 100],
	["voice_vol", "VoiceV", Vector2(205, 103), 0, 100],
	["se_vol", "SEV", Vector2(205, 120), 0, 100],
	["rear_vol", "RearV", Vector2(205, 137), 0, 100],
	["text_speed", "Speed", Vector2(205, 297), 1, 100],
	["mes_alpha", "MesBox", Vector2(205, 353), 0, 100],
	["auto_delay", "ASkip", Vector2(205, 384), 0, 5000],
	["main_vol", "MainV", Vector2(525, 94), 0, 100],
	["key_vol", "KeyV", Vector2(525, 111), 0, 100],
]

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	_case("")
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		_case(game)
	print("Hy Config drag failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _case(game: String) -> void:
	var p := KogadoHyMainPlayer.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	var had_old := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, p)
	if had_old:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		_expect(false, "attach isolated Config player")
		p.free()
		return
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	if not game.is_empty():
		if p.boot_game(game) != OK:
			_expect(false, "boot original game")
			p.free()
			return
		_check_authored_callbacks(p.engine.get_dfm_form("TConfigMenu"))
	p.open_config_menu(p.AppState.TITLE)
	var cfg := p.config_state
	_check_percent_arrows(p)
	for slider in SLIDERS:
		var id := String(slider[0])
		var center: Vector2 = slider[2]
		var before := cfg.to_dict()
		_mouse(p, center, MOUSE_BUTTON_LEFT)
		_expect(p._config_slider_capture == id and p.cfg_hovered_id == id, "originating track owns %s" % id)
		# Cross both adjacent rows and the right side on the captured track.
		_move(p, Vector2(629, 446), true)
		_expect(cfg.get_slider_value(id) == int(slider[4]), "original owner reaches max %s" % id)
		_move(p, Vector2(-1, -1), true)
		_expect(cfg.get_slider_value(id) == int(slider[4]), "outside viewport doesn't jump %s" % id)
		_mouse(p, Vector2(523, 111), MOUSE_BUTTON_MIDDLE)
		_mouse(p, Vector2(523, 111), MOUSE_BUTTON_LEFT) # duplicate press
		_move(p, Vector2(15, 445), true)
		_expect(cfg.get_slider_value(id) == int(slider[3]) and p._config_slider_capture == id,
			"crossing other controls does not retarget %s" % id)
		_mouse(p, EXIT, MOUSE_BUTTON_LEFT, false)
		var after := cfg.to_dict()
		var key := "auto_delay_ms" if id == "auto_delay" else id
		after.erase(key)
		before.erase(key)
		_expect(p._config_slider_capture.is_empty() and p.app_state == p.AppState.CONFIG_MENU
			and before == after, "release over Exit leaves neighboring settings unchanged for %s" % id)
		_move(p, Vector2(630, 448), true)
		_expect(cfg.get_slider_value(id) == int(slider[3]), "unpaired held movement doesn't arm %s" % id)

	cfg.bgm_vol = 67
	_mouse(p, BGM_CENTER, MOUSE_BUTTON_MIDDLE)
	_move(p, Vector2(630, 448), true)
	_expect(cfg.bgm_vol == 67 and p._config_slider_capture.is_empty(), "middle mouse never starts slider capture")
	_mouse(p, Vector2(139, 86), MOUSE_BUTTON_LEFT)
	_expect(p._config_slider_capture.is_empty(), "volume arrow remains a discrete action")
	_mouse(p, BGM_CENTER, MOUSE_BUTTON_LEFT)
	_mouse(p, EXIT, MOUSE_BUTTON_LEFT, false, true)
	_expect(p._config_slider_capture.is_empty() and cfg.bgm_vol == 50 and p.app_state == p.AppState.CONFIG_MENU,
		"canceled release neither updates nor closes")
	_mouse(p, BGM_CENTER, MOUSE_BUTTON_LEFT)
	_move(p, Vector2(630, 448))
	_expect(p._config_slider_capture.is_empty() and cfg.bgm_vol == 50, "lost button mask clears capture")
	_mouse(p, BGM_CENTER, MOUSE_BUTTON_LEFT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_move(p, Vector2(630, 448), true)
	_mouse(p, EXIT, MOUSE_BUTTON_LEFT, false)
	_expect(p._config_slider_capture.is_empty() and cfg.bgm_vol == 50 and p.app_state == p.AppState.CONFIG_MENU,
		"focus loss clears capture and stale release cannot dispatch")
	_mouse(p, Vector2(205, 384), MOUSE_BUTTON_LEFT)
	_move(p, Vector2(630, 448), true)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	p._input(esc)
	_expect(p._config_slider_capture.is_empty() and p.app_state == p.AppState.TITLE,
		"dialog closure clears capture")
	var restored := HyConfigState.new()
	_expect(restored.load_from_sandbox(p.saves) and restored.auto_delay == 5000,
		"captured AutoSkipWait survives closure in milliseconds")
	if not game.is_empty():
		print("Original TConfigMenu has all nine drag callbacks; exercised with original panel assets")
	p.free()


func _check_percent_arrows(p: KogadoHyMainPlayer) -> void:
	for slider in SLIDERS:
		var id := String(slider[0])
		if id in ["text_speed", "auto_delay"]:
			continue
		var center: Vector2 = slider[2]
		var original := p.config_state.get_slider_value(id)
		for direction in [-1, 1]:
			var arrow := center + Vector2(66 * direction, 0)
			for start in [0, 50, 100]:
				p.config_state.set_slider_value(id, start)
				_mouse(p, arrow, MOUSE_BUTTON_LEFT)
				_mouse(p, arrow, MOUSE_BUTTON_LEFT, false)
				_expect(p.config_state.get_slider_value(id) == clampi(start + direction, 0, 100)
					and p._config_slider_capture.is_empty(), "%s arrow %d at %d is one bounded step" % [id, direction, start])
		p.config_state.set_slider_value(id, original)


func _check_authored_callbacks(form: Dictionary) -> void:
	var props := {}
	for child in form.get("children", []):
		props[child.name] = child.props
	for slider in SLIDERS:
		var name := String(slider[1]) + "Slider"
		var node: Dictionary = props.get(name, {})
		_expect(node.get("Parent") == "ConfigPanel" and node.get("OnMouseDown") == name + "MouseDown"
			and node.get("OnMouseMove") == name + "MouseMove", "authored %s mouse bindings" % name)


func _mouse(p: KogadoHyMainPlayer, pos: Vector2, button: int, down: bool = true, canceled: bool = false) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.button_index = button
	e.pressed = down
	e.canceled = canceled
	p._input(e)


func _move(p: KogadoHyMainPlayer, pos: Vector2, held: bool = false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	p._input(e)
