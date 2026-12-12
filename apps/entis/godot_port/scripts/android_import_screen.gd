extends Control
## Android directory selection only; game UI remains original.

signal imported(path: String)
signal font_settings_requested
const Importer = preload("res://scripts/android_game_import.gd")
const SourcePath = preload("res://scripts/game_resource_path.gd")
const ICON_PATH := "res://platform/android/art/entis_icon.svg"
const PAPER := Color("#f9eddf")
const SECONDARY := Color("#d9cecc")
const ACCENT := Color("#ffcdab")

var _scroll: ScrollContainer
var _card: PanelContainer
var _status: Label
var _choose: Button
var _picker_active := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var fill := TextureRect.new()
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([Color("#26324b"), Color("#111a29")])
	var tint := GradientTexture2D.new()
	tint.gradient = gradient
	tint.width = 16
	tint.height = 16
	tint.fill_from = Vector2(0.0, 0.0)
	tint.fill_to = Vector2(0.9, 1.0)
	fill.texture = tint
	fill.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(fill)

	var inset := MarginContainer.new()
	for side: String in ["left", "top", "right", "bottom"]:
		inset.add_theme_constant_override("margin_" + side, 20)
	inset.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(inset)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	inset.add_child(_scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(center)

	_card = PanelContainer.new()
	_card.add_theme_stylebox_override("panel", _style(Color("#222d41"), Color("#495369"), 22, 1, 26))
	center.add_child(_card)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 14)
	_card.add_child(stack)

	var masthead := HBoxContainer.new()
	masthead.add_theme_constant_override("separation", 16)
	stack.add_child(masthead)
	var mark := TextureRect.new()
	mark.texture = _brand_texture()
	mark.custom_minimum_size = Vector2(64, 64)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	masthead.add_child(mark)
	var brand := VBoxContainer.new()
	brand.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand.add_theme_constant_override("separation", 1)
	masthead.add_child(brand)
	brand.add_child(_label("ENTIS / ANDROID", 14, ACCENT, false))
	brand.add_child(_label("选择原版游戏目录", 29, PAPER))

	stack.add_child(_label("请选择解压后的游戏目录，里面应有 data1.noa 和 system 文件夹。", 18, PAPER))
	stack.add_child(_label("从选中的文件夹直接读取，不会复制或修改原件。验证后进入原版主菜单。", 16, SECONDARY))

	_status = _label("", 16, ACCENT)
	_status.hide()
	stack.add_child(_status)
	_choose = _button("选择游戏目录", true)
	_choose.pressed.connect(_pick_directory)
	stack.add_child(_choose)
	var fonts := _button("字体设置（可选）", false)
	fonts.pressed.connect(func() -> void: font_settings_requested.emit())
	stack.add_child(fonts)
	stack.add_child(_label("无需联网 · 不会删除已有存档", 14, SECONDARY))
	resized.connect(_fit_card)
	_fit_card()
	set_process(false)


func _fit_card() -> void:
	_card.custom_minimum_size.x = clampf(size.x - 64.0, 240.0, 544.0)


func _brand_texture() -> Texture2D:
	if ResourceLoader.exists(ICON_PATH, "Texture2D"):
		return load(ICON_PATH) as Texture2D
	var image := Image.new()
	if image.load_svg_from_string(FileAccess.get_file_as_string(ICON_PATH), 0.25) == OK:
		return ImageTexture.create_from_image(image)
	return null


func _label(text: String, font_size: int, color: Color, wrap := true) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _style(background: Color, border: Color, radius: int, width: int, margin: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = background
	box.border_color = border
	box.set_border_width_all(width)
	box.set_corner_radius_all(radius)
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		box.set_content_margin(side, margin)
	return box


func _button(text: String, primary: bool) -> Button:
	var result := Button.new()
	result.text = text
	result.custom_minimum_size.y = 56.0
	result.add_theme_font_size_override("font_size", 20)
	var ink := Color("#202232") if primary else PAPER
	for setting: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		result.add_theme_color_override(setting, ink)
	var base := Color("#f2bb9a") if primary else Color("#303d55")
	result.add_theme_stylebox_override("normal", _style(base, base, 12, 0, 12))
	result.add_theme_stylebox_override("hover", _style(base.lightened(0.1), base, 12, 0, 12))
	result.add_theme_stylebox_override("pressed", _style(base.darkened(0.12), base, 12, 0, 12))
	var focus := _style(Color.TRANSPARENT, PAPER, 12, 2, 0)
	focus.draw_center = false
	result.add_theme_stylebox_override("focus", focus)
	return result


func show_status(message: String) -> void:
	_status.text = message
	_status.visible = not message.is_empty()


func _pick_directory() -> void:
	if _picker_active:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		show_status("此设备未提供系统文件选择器。请在支持 Android 文件选择器的设备上重试。")
		return
	_picker_active = true
	_choose.disabled = true
	var result := DisplayServer.file_dialog_show(
		"选择游戏目录", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_DIR,
		PackedStringArray(), _directory_selected
	)
	if result != OK:
		_picker_active = false
		_choose.disabled = false
		show_status("无法打开系统文件选择器，请重试。")


func _directory_selected(accepted: bool, paths: PackedStringArray, _filter_index: int) -> void:
	_picker_active = false
	_choose.disabled = false
	if not accepted or paths.is_empty():
		show_status("")
		return
	if paths.size() != 1 or not SourcePath.is_tree(paths[0]):
		show_status("系统未返回可读目录。请从本机存储中选择解压后的文件夹。")
		return
	var uri := paths[0]
	var error := Importer.validate_root(uri)
	if error.is_empty():
		error = Importer.remember_tree(uri)
	if not error.is_empty():
		show_status(error)
		return
	show_status("目录已就绪，正在启动原版主菜单…")
	imported.emit(uri)
