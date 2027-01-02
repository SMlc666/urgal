class_name UrgalHostInteractionModal
extends Control

## One ordinary engine-owned message. A focused default is not a response.
signal answered(request_id: int, generation: int, action: int)

var request_id := 0
var generation := 0
var _answered := false
var _ignore_held_enter := false
var _ignore_held_space := false

static func valid_message(message: Dictionary) -> bool:
	if message.size()!=6: return false
	for key: String in ["request_id","generation"]:
		if not message.get(key) is int or int(message[key])<=0: return false
	if not message.get("kind") is int or int(message["kind"]) not in [1,2,3] or not message.get("default_first") is bool:
		return false
	if message["kind"]==1 and not message["default_first"]: return false
	for key: String in ["caption","text"]:
		if not message.get(key) is String or String(message[key]).to_utf8_buffer().size()>64*1024:
			return false
	return true

func configure(message: Dictionary) -> void:
	request_id = message["request_id"]
	generation = message["generation"]
	name = "NativeHostInteraction"
	mouse_filter = MOUSE_FILTER_STOP
	z_index = 1000
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0,0,0,0.58)
	dim.mouse_filter = MOUSE_FILTER_IGNORE
	dim.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.mouse_filter = MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.mouse_filter = MOUSE_FILTER_STOP
	center.add_child(panel)
	var margin := MarginContainer.new()
	for edge: String in ["left","right","top","bottom"]:
		margin.add_theme_constant_override("margin_" + edge,16)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation",16)
	margin.add_child(column)
	var caption := Label.new()
	caption.text = String(message["caption"]) if not String(message["caption"]).is_empty() else "游戏提示"
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	content.add_child(caption)
	var label := Label.new()
	label.text = String(message["text"])
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(label)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(buttons)
	var kind := int(message["kind"])
	var first := Button.new()
	first.name = "Affirmative"
	first.text = "是" if kind == 2 else "确定"
	first.custom_minimum_size = Vector2(100,48)
	first.pressed.connect(_answer.bind(1))
	buttons.add_child(first)
	var second: Button
	if kind != 1:
		second = Button.new()
		second.name = "Negative"
		second.text = "否" if kind == 2 else "取消"
		second.custom_minimum_size = Vector2(100,48)
		second.pressed.connect(_answer.bind(0))
		buttons.add_child(second)
	# Resize the bounded scrollable body in both phone orientations.
	var fit := func() -> void:
		var width := clampf(size.x - 64.0,240.0,560.0)
		scroll.custom_minimum_size = Vector2(width,clampf(size.y * 0.38,64.0,300.0))
	resized.connect(fit)
	fit.call()
	_ignore_held_enter = Input.is_key_pressed(KEY_ENTER) or Input.is_key_pressed(KEY_KP_ENTER)
	_ignore_held_space = Input.is_key_pressed(KEY_SPACE)
	var default_button := first if kind == 1 or message["default_first"] else second
	_focus_default.call_deferred(default_button)

func _focus_default(button: Button) -> void:
	if is_inside_tree() and not _answered and is_instance_valid(button) and button.is_inside_tree():
		button.grab_focus()

func _input(event: InputEvent) -> void:
	# A key that opened the prompt (or its autorepeat) is not a new user
	# choice. Wait for an actual release before the focused button can use it.
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.keycode in [KEY_ENTER,KEY_KP_ENTER] and (_ignore_held_enter or key.echo):
			if not key.pressed: _ignore_held_enter = false
			get_viewport().set_input_as_handled()
		elif key.keycode == KEY_SPACE and (_ignore_held_space or key.echo):
			if not key.pressed: _ignore_held_space = false
			get_viewport().set_input_as_handled()

func _answer(action: int) -> void:
	if _answered: return
	_answered = true
	answered.emit(request_id,generation,action)
