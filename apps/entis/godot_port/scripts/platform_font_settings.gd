extends Control
## Platform-level setting, not a replacement for any authored game form.

signal closed
const Profile = preload("res://scripts/custom_font_profile.gd")
const Style = preload("res://scripts/native_text_style.gd")
const INK := Color("#f9eddf")
const QUIET := Color("#dad1cf")
const ACCENT := Color("#ffc8a6")

class Preview extends Control:
	var layout: Dictionary = {}
	func _draw() -> void:
		var server := TextServerManager.get_primary_interface()
		for entry: Dictionary in layout.get("placements", []):
			var g: Dictionary = entry["glyph"]
			var rid: RID = g.get("font_rid", RID())
			if rid.is_valid() and int(g.get("index", 0)) > 0:
				server.font_draw_glyph(rid, get_canvas_item(), g["font_size"],
					Vector2(entry["at"]) + Vector2(g["offset"]) + Vector2(2, 5), g["index"], INK)

var _card: PanelContainer
var _status: Label
var _file_name: Label
var _choose: Button
var _mode: OptionButton
var _family: OptionButton
var _faces: OptionButton
var _save: Button
var _reset: Button
var _gothic: Preview
var _mincho: Preview
var _coverage: Label
var _candidate: Dictionary = {}
var _picking := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	var scrim := ColorRect.new()
	scrim.color = Color("#111923")
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scrim)

	var inset := MarginContainer.new()
	for side: String in ["left", "top", "right", "bottom"]:
		inset.add_theme_constant_override("margin_" + side, 18)
	inset.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(inset)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	inset.add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	_card = PanelContainer.new()
	_card.add_theme_stylebox_override("panel", _panel(Color("#212d40"), 24))
	center.add_child(_card)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 11)
	_card.add_child(stack)
	stack.add_child(_label("ENTIS / FONT", 14, ACCENT))
	stack.add_child(_label("游戏字体", 29, INK))
	stack.add_child(_label("原版字号和排版规则不变。选择一个 TTF、OTF 或 TTC；只从原文件读取，不复制字体。", 17, QUIET))

	_choose = _button("选择字体文件", _pick_font)
	stack.add_child(_choose)
	_file_name = _label("", 16, QUIET)
	stack.add_child(_file_name)
	_faces = _options(stack, "TTC 字型", _changed)
	_mode = _options(stack, "使用方式", _changed)
	_mode.add_item("只补原版字体缺字")
	_mode.add_item("替换一个原版字体族")
	_family = _options(stack, "替换的字体族", _changed)
	_family.add_item("MS PGothic（ＭＳ Ｐゴシック）")
	_family.add_item("MS Mincho（ＭＳ 明朝）")

	var preview_card := PanelContainer.new()
	preview_card.add_theme_stylebox_override("panel", _panel(Color("#151f30"), 11))
	stack.add_child(preview_card)
	var previews := VBoxContainer.new()
	previews.add_theme_constant_override("separation", 4)
	preview_card.add_child(previews)
	_gothic = _preview(previews, "MS PGothic · 全角数字、简体")
	_mincho = _preview(previews, "MS Mincho · 日文及混排")
	_coverage = _label("", 14, QUIET)
	previews.add_child(_coverage)
	_status = _label("", 16, ACCENT)
	stack.add_child(_status)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	stack.add_child(actions)
	actions.add_child(_button("返回", func() -> void: request_cancel()))
	_reset = _button("恢复默认", _reset_font)
	actions.add_child(_reset)
	_save = _button("保存", _commit_font, true)
	actions.add_child(_save)

	resized.connect(_fit)
	_gothic.resized.connect(_refresh_previews)
	_mincho.resized.connect(_refresh_previews)
	_fit()
	var current := Profile.settings()
	_mode.select(1 if current.get("mode", "") == Profile.MODE_REPLACE else 0)
	_family.select(1 if current.get("family", "") == Profile.FACE_MINCHO else 0)
	_show_catalog(Profile.catalog(), int(current.get("face", 0)))
	_show_status(Profile.warning())
	_choose.grab_focus.call_deferred()


func request_cancel() -> bool:
	# The OS picker owns its own Back; don't close the parent on its behalf.
	if not _picking and not is_queued_for_deletion():
		_close()
	return true


func _close() -> void:
	queue_free()
	closed.emit()


func _fit() -> void:
	if _card != null:
		_card.custom_minimum_size.x = clampf(size.x - 40.0, 240.0, 620.0)


func _panel(fill: Color, padding: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.set_corner_radius_all(16)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		box.set_content_margin(side, padding)
	return box


func _label(value: String, px: int, color: Color) -> Label:
	var result := Label.new()
	result.text = value
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result.add_theme_font_size_override("font_size", px)
	result.add_theme_color_override("font_color", color)
	return result


func _button(value: String, pressed: Callable, primary := false) -> Button:
	var result := Button.new()
	result.text = value
	result.custom_minimum_size.y = 51
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	result.add_theme_font_size_override("font_size", 18)
	var fill := Color("#f4c1a2") if primary else Color("#35415a")
	var ink := Color("#272230") if primary else INK
	for variant: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		result.add_theme_color_override(variant, ink)
	result.add_theme_stylebox_override("normal", _panel(fill, 8))
	result.add_theme_stylebox_override("hover", _panel(fill.lightened(0.1), 8))
	result.add_theme_stylebox_override("pressed", _panel(fill.darkened(0.12), 8))
	result.pressed.connect(pressed)
	return result


func _options(parent: VBoxContainer, title: String, changed: Callable) -> OptionButton:
	var options := OptionButton.new()
	options.custom_minimum_size.y = 49
	options.fit_to_longest_item = false
	options.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	options.add_theme_font_size_override("font_size", 17)
	options.get_popup().add_theme_font_size_override("font_size", 17)
	options.get_popup().add_theme_constant_override("v_separation", 18)
	options.tooltip_text = title
	options.item_selected.connect(changed)
	parent.add_child(options)
	return options


func _preview(parent: VBoxContainer, title: String) -> Preview:
	parent.add_child(_label(title, 14, ACCENT))
	var preview := Preview.new()
	preview.custom_minimum_size.y = 68
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview.clip_contents = true
	parent.add_child(preview)
	return preview


func _pick_font() -> void:
	if _picking:
		return
	_picking = true
	_choose.disabled = true
	var filters := PackedStringArray(["*.ttf,*.otf,*.ttc;字体"])
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		# Some Android providers label these files application/octet-stream.
		# Allow choosing a *single* document; validate its own header and size.
		if OS.has_feature("android"):
			filters.clear()
		var error := DisplayServer.file_dialog_show("选择字体文件", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, _picked_font)
		if error == OK:
			return
	if not OS.has_feature("android") and DisplayServer.get_name() != "headless":
		var dialog := FileDialog.new()
		dialog.title = "选择字体文件"
		dialog.access = FileDialog.ACCESS_FILESYSTEM
		dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		dialog.filters = filters
		dialog.file_selected.connect(func(path: String) -> void:
			_picked_font(true, PackedStringArray([path]), 0)
			dialog.queue_free())
		dialog.canceled.connect(func() -> void:
			_picked_font(false, PackedStringArray(), 0)
			dialog.queue_free())
		add_child(dialog)
		dialog.popup_centered_ratio(0.75)
		return
	_picked_font(false, PackedStringArray(), 0)
	_show_status("无法打开系统文件选择器，请重试。")


func _picked_font(accepted: bool, paths: PackedStringArray, _filter: int) -> void:
	_picking = false
	_choose.disabled = false
	if not accepted:
		return
	if paths.size() != 1:
		_show_status("请选择一个字体文件。")
		return
	var catalog := Profile.read_font(paths[0])
	if catalog.has("error"):
		_show_status(catalog["error"])
		return
	_show_catalog(catalog, 0)
	_show_status("已载入预览，点保存才会应用。")


func _show_catalog(catalog: Dictionary, selected: int) -> void:
	_candidate = catalog
	_faces.clear()
	var faces: Array = catalog.get("faces", [])
	var first := -1
	for index in faces.size():
		var face: String = faces[index]
		_faces.add_item("%d · %s" % [index + 1, face if not face.is_empty() else "不可用字型"])
		_faces.set_item_disabled(index, face.is_empty())
		if first < 0 and not face.is_empty():
			first = index
	if first >= 0:
		_faces.select(selected if selected >= 0 and selected < faces.size() and not str(faces[selected]).is_empty() else first)
	_faces.visible = faces.size() > 1
	_file_name.text = ("当前预览：%s" % str(faces[_faces.selected])) if first >= 0 else "没有可用的自定义字体"
	_changed(0)


func _changed(_index: int) -> void:
	if _save == null:
		return
	_family.visible = _mode.selected == 1
	var font := Profile.font_at(_candidate, _faces.selected)
	_save.disabled = font == null
	_reset.disabled = Profile.settings().is_empty()
	if font != null:
		_file_name.text = "当前预览：%s" % str(_candidate["faces"][_faces.selected])
	_refresh_previews()


func _refresh_previews() -> void:
	if _coverage == null:
		return
	var font := Profile.font_at(_candidate, _faces.selected)
	_show_preview(_gothic, "２０斤以上。\n２４小时", Style.DEFAULT_FACE, font)
	_show_preview(_mincho, "「明朝」ひらがな・漢字\n汉化，ＡＢＣ 123", "ＭＳ 明朝", font)
	if font == null:
		_coverage.text = "正在预览默认字体。"
		return
	var missing := ""
	for c in "２０４斤小时汉化，。":
		if not font.has_char(c.unicode_at(0)) and not missing.contains(c):
			missing += c
	_coverage.text = "所选字型覆盖全部诊断字符。" if missing.is_empty() else "所选字型本身缺少：%s。缺字仍会回退。" % missing


func _show_preview(view: Preview, phrase: String, authored: String, font: Font) -> void:
	view.layout = Style.preview_run(phrase, maxi(1, floori(view.size.x - 4)),
		{"size": -23, "face": authored}, font, _selected_mode(), _selected_family())
	var last_line: Vector2i = view.layout.get("caret", Vector2i.ZERO)
	view.custom_minimum_size.y = maxi(68, last_line.y + int(view.layout.get("line_step", 31)) + 10)
	view.queue_redraw()


func _selected_mode() -> String:
	return Profile.MODE_REPLACE if _mode.selected == 1 else Profile.MODE_MISSING


func _selected_family() -> String:
	return Profile.FACE_MINCHO if _family.selected == 1 else Profile.FACE_GOTHIC


func _commit_font() -> void:
	var error := Profile.save_font(_candidate, _faces.selected, _selected_mode(), _selected_family())
	if error.is_empty():
		_close()
	else:
		_show_status(error)


func _reset_font() -> void:
	var error := Profile.reset_font()
	if error.is_empty():
		_mode.select(0)
		_family.select(0)
		_show_catalog({}, 0)
		_show_status("已恢复默认字体。")
	else:
		_show_status(error)


func _show_status(message: String) -> void:
	_status.text = message
	_status.visible = not message.is_empty()
