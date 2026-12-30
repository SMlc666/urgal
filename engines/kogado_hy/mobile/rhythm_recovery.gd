extends VBoxContainer
## Only release an action into the same player's same failed attempt.
## A new preparation, backgrounding or navigation cancels finger ownership.
signal chosen(retry: bool, owner: int, request: int)
var _owner := 0
var _request := -1
var _armed: Button
var _return: Button
var _reason: Label
var _buttons: HBoxContainer

# The preparation/transport uses finite internal error labels. Never show
# a future arbitrary worker string or a local path in the game overlay.
static func public_reason(error: String) -> String:
	if error in ["Chart unavailable", "Song image unavailable", "Keysounds unavailable",
			"Audio unavailable", "Audio request interrupted", "Audio did not start",
			"Audio replaced", "Audio ended early", "Audio stopped", "Song preparation failed"]:
		return error
	const PREFIX := "Song choreography unavailable: "
	if error.begins_with(PREFIX):
		var code := error.substr(PREFIX.length())
		if code.begins_with("anime_") and code.length() <= 64:
			var safe := true
			for ch in code:
				if not "abcdefghijklmnopqrstuvwxyz_".contains(ch):
					safe = false
					break
			if safe:
				return error
	return "Song preparation failed"


func _ready() -> void:
	name = "Recovery"
	alignment = BoxContainer.ALIGNMENT_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 8)
	_reason = Label.new()
	_reason.name = "Reason"
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Match the two-button row's usable minimum width before any text is
	# assigned. A hidden, initially zero-width wrapping label otherwise
	# reports one-character lines and can enlarge the whole Container
	# past the real mobile viewport before its first sort.
	_reason.custom_minimum_size.x = 256
	_reason.size.x = 256
	_reason.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_reason.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reason.add_theme_color_override("font_color", Color("#f7f5ed"))
	_reason.add_theme_color_override("font_outline_color", Color("#15211f"))
	_reason.add_theme_constant_override("outline_size", 6)
	_reason.add_theme_font_size_override("font_size", 20)
	add_child(_reason)
	_buttons = HBoxContainer.new()
	_buttons.name = "Buttons"
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_buttons.add_theme_constant_override("separation", 16)
	add_child(_buttons)
	_return = _button("Return", "返回选曲", false)
	_button("Retry", "重新加载", true)
	hide()


func _button(id: String, text: String, retry: bool) -> Button:
	var button := Button.new()
	button.name = id
	button.custom_minimum_size = Vector2(124, 56)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 24)
	button.text = text
	button.accessibility_name = text
	for state in ["normal", "pressed", "hover"]:
		var style := StyleBoxFlat.new()
		style.set_corner_radius_all(18)
		style.bg_color = Color("#133d39") if retry else Color("#e3ece4")
		if state != "normal":
			style.bg_color = Color("#285a53") if retry else Color("#bcd7cc")
		button.add_theme_stylebox_override(state, style)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(key, Color("#f7f5ed") if retry else Color("#133d39"))
	button.button_down.connect(_arm.bind(button))
	button.pressed.connect(_release.bind(button, retry))
	_buttons.add_child(button)
	return button


func _arm(button: Button) -> void:
	if is_visible_in_tree() and not get_tree().paused:
		_armed = button


func _release(button: Button, retry: bool) -> void:
	if not is_visible_in_tree() or _armed != button or get_tree().paused:
		return
	_armed = null
	hide()
	chosen.emit(retry, _owner, _request)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_VISIBILITY_CHANGED]:
		_armed = null


func sync(player: KogadoHyMainPlayer) -> void:
	if player == null or player._performance.pending or player._performance.error.is_empty():
		if _owner == 0 and _request == -1 and not visible:
			return
		_armed = null
		_owner = 0
		_request = -1
		_reason.text = ""
		_reason.accessibility_name = ""
		_reason.tooltip_text = ""
		hide()
		return
	var request: int = player._performance._request
	if _owner != player.get_instance_id() or _request != request:
		_armed = null
		_owner = player.get_instance_id()
		_request = request
		_return.text = "返回标题" if player.musicu_return_to_avg else "返回选曲"
		_return.accessibility_name = _return.text
	var description := public_reason(player._performance.error)
	if _reason.text != description:
		_reason.text = description
		_reason.tooltip_text = description
		_reason.accessibility_name = description
	show()
