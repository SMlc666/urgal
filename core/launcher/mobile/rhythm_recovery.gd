extends HBoxContainer
## Only release an action into the same player's same failed attempt.
## A new preparation, backgrounding or navigation cancels finger ownership.
signal chosen(retry: bool, owner: int, request: int)
var _owner := 0
var _request := -1
var _armed: Button
var _return: Button


func _ready() -> void:
	name = "Recovery"
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 16)
	_return = _button("Return", "返回选曲", false)
	_button("Retry", "重新加载", true)
	hide()


func _button(id: String, text: String, retry: bool) -> Button:
	var button := Button.new()
	button.name = id
	button.custom_minimum_size = Vector2(136, 112)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 28)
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
	add_child(button)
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
		hide()
		return
	var request: int = player._performance._request
	if _owner != player.get_instance_id() or _request != request:
		_armed = null
		_owner = player.get_instance_id()
		_request = request
		_return.text = "返回标题" if player.musicu_return_to_avg else "返回选曲"
		_return.accessibility_name = _return.text
	show()
