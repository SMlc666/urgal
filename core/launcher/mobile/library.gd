extends Control
## One remembered folder. Keep the previous grant until a candidate actually
## launches. All controls remain ordinary focusable Godot buttons.

signal play_requested(path: String)
const BG := Color("#f7f5ed")
const INK := Color("#133d39")
const SOFT := Color("#496760")
const INVALID := Color("#9a3921")
const IMPORT_PATH := "res://engines/entis_gls/generated/scripts/android_game_import.gd"
const Probe := preload("res://core/launcher/mobile/probe.gd")
var grants: Variant
var current := ""
var candidate := ""
# The same URI can describe a stale persisted grant or freshly granted
# temporary picker access. Only the latter may recover a revoked folder.
var freshly_picked := false
var _checking_picker := false
# URI identity is retained for grants even if a provider maps its read root.
var read_root: Callable = func(tree: String) -> String: return tree
var _picker := false
var _check := Thread.new()
var _checking_path := ""
var _launch_after_check := false
var _scroll := ScrollContainer.new()
var _stack := VBoxContainer.new()
var _heading := Label.new()
var _description := Label.new()
var _message := Label.new()
var _primary := Button.new()
var _other := Button.new()
var _busy := false
var _type_button := Button.new()
var _font_button := Button.new()
var _font_panel := preload("res://core/launcher/mobile/font_panel.gd").new()
var _patch_button := Button.new()
var _patch_panel := preload("res://core/launcher/mobile/patch_panel.gd").new()
var _large := false
var gesture_insets := Vector4i.ZERO
const APPEARANCE := "user://urgal-appearance.cfg"


func _ready() -> void:
	if grants == null and ResourceLoader.exists(IMPORT_PATH):
		grants = load(IMPORT_PATH)
	var appearance := ConfigFile.new()
	if appearance.load(APPEARANCE) == OK:
		_large = bool(appearance.get_value("library", "large", false))
	if OS.has_feature("android"):
		var base := preload("res://addons/urgal_core/text/game_fonts.gd").bundled()
		if base != null:
			theme = Theme.new()
			theme.default_font = base
	_build()
	resized.connect(_fit)
	_fit()
	reload()


func reload() -> void:
	current = "" if grants == null else grants.selected_root()
	candidate = ""
	freshly_picked = false
	_present()
	if grants == null:
		_error("此安装包缺少目录选择功能，请更新 Urgal。")
		_primary.disabled = true
	elif not current.is_empty():
		if grants.has_read_grant(current):
			_validate(current)
		else:
			_error("已失去上次的目录权限。请重新选择游戏文件夹，存档仍保留在本机。")


func _present(title := "") -> void:
	_busy = false
	_primary.disabled = false
	_other.disabled = false
	_message.hide()
	_other.visible = not candidate.is_empty()
	if candidate.is_empty():
		_heading.text = "添加第一款游戏" if current.is_empty() else "重新连接游戏"
		_description.text = "选择解压后的游戏文件夹，不用逐个选择文件。游戏从原位置读取，存档另存于本机。"
		_primary.text = "选择游戏文件夹" if current.is_empty() else "重新选择文件夹"
	else:
		_heading.text = title
		_description.text = "上次打开 · 目录可用" if not freshly_picked and current == candidate else "已识别游戏。打开成功后会记住这个文件夹。"
		_primary.text = "打开游戏"
		_other.text = "选择其他文件夹"
	_primary.accessibility_name = _primary.text if candidate.is_empty() else "打开游戏：" + title
	_other.accessibility_name = _other.text


func _error(reason: String) -> void:
	_busy = false
	_primary.disabled = false
	_other.disabled = false
	_message.add_theme_color_override("font_color", INVALID)
	_message.text = reason
	_message.show()


func _working(message: String) -> void:
	_busy = true
	_primary.disabled = true
	_other.disabled = true
	_message.add_theme_color_override("font_color", SOFT)
	_message.text = message
	_message.show()


func _choose() -> void:
	if _busy or _picker:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_error("无法打开系统文件选择器。请启用系统的文件应用后重试。")
		return
	_picker = true
	_working("等待选择文件夹…")
	if DisplayServer.file_dialog_show("选择游戏文件夹", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, PackedStringArray(), _selected) != OK:
		_picker = false
		_error("无法打开系统文件选择器，请重试。")


func _selected(accepted: bool, paths: PackedStringArray, _index: int) -> void:
	_picker = false
	_present(_heading.text)
	if not accepted or paths.is_empty():
		return
	if paths.size() != 1 or not UrgalResourcePath.is_tree(paths[0]):
		_error("请选择本机存储中的一个游戏文件夹。")
		return
	_validate(paths[0], false, true)


func _open() -> void:
	if _busy:
		return
	if candidate.is_empty():
		_choose()
	elif not freshly_picked and candidate == current and not grants.has_read_grant(current):
		reload()
	else:
		_validate(candidate, true, freshly_picked)


func _validate(path: String, launch := false, picked := false) -> void:
	if _check.is_started():
		return
	_working("正在检查游戏文件…")
	_checking_path = path
	_checking_picker = picked
	_launch_after_check = launch
	if _check.start(Probe.inspect_folder.bind(read_root.call(path), grants)) != OK:
		_error("无法检查文件夹，请重试。")


func _process(_delta: float) -> void:
	if not _check.is_started() or _check.is_alive():
		return
	var result: Variant = _check.wait_to_finish()
	if not result is Dictionary or not result.get("ok", false):
		if _checking_path == candidate:
			candidate = ""
			freshly_picked = false
			_present()
		_error(result.reason if result is Dictionary else "无法读取文件，请重新选择本机文件夹。")
		return
	candidate = _checking_path
	freshly_picked = _checking_picker
	_present(result.title)
	_scroll.scroll_vertical = 0
	if _launch_after_check:
		_working("正在打开游戏…")
		await get_tree().process_frame
		play_requested.emit(candidate)


func _exit_tree() -> void:
	if _check.is_started():
		_check.wait_to_finish()


func _label(item: Label, words: String, pixels: int, color: Color) -> void:
	item.text = words
	item.add_theme_color_override("font_color", color)
	item.set_meta("pixels", pixels)
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stack.add_child(item)


func _button(item: Button, primary: bool, action: Callable) -> void:
	item.custom_minimum_size.y = 56
	item.set_meta("pixels", 17)
	item.add_theme_color_override("font_focus_color", BG if primary else INK)
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("#b35525")
	focus.set_border_width_all(3)
	focus.set_corner_radius_all(18)
	item.add_theme_stylebox_override("focus", focus)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(18)
		box.bg_color = INK if primary else Color("#e3ece4")
		if state == "pressed" or state == "hover":
			box.bg_color = Color("#285a53") if primary else Color("#d4e5dc")
		if state == "disabled":
			box.bg_color = Color("#d9dfd9")
		item.add_theme_stylebox_override(state, box)
		var key: String = "font_color" if state == "normal" else "font_%s_color" % state
		item.add_theme_color_override(key, BG if primary and state != "disabled" else INK)
	item.pressed.connect(action)
	_stack.add_child(item)


func _build() -> void:
	var fill := ColorRect.new()
	fill.color = BG
	fill.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(fill)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.follow_focus = true
	add_child(_scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = SIZE_EXPAND_FILL
	center.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.add_child(center)
	center.add_child(_stack)
	_font_panel.hide()
	center.add_child(_font_panel)
	_font_panel.closed.connect(_close_fonts)
	_patch_panel.hide()
	center.add_child(_patch_panel)
	_patch_panel.closed.connect(_close_patches)
	_stack.add_theme_constant_override("separation", 16)
	var icon := TextureRect.new()
	icon.texture = load("res://core/launcher/mobile/book.svg")
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.custom_minimum_size = Vector2(72, 72)
	icon.size_flags_horizontal = SIZE_SHRINK_BEGIN
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_stack.add_child(icon)
	_label(Label.new(), "Urgal   /   我的游戏", 16, SOFT)
	_label(_heading, "", 31, INK)
	_label(_description, "", 17, SOFT)
	_label(_message, "", 16, INVALID)
	_button(_primary, true, _open)
	_button(_other, false, _choose)
	_label(Label.new(), "仅使用所选目录的读取权限", 14, SOFT)
	_type_button.flat = true
	_type_button.size_flags_horizontal = SIZE_SHRINK_BEGIN
	_type_button.custom_minimum_size = Vector2(100, 48)
	for key in ["font_color", "font_focus_color", "font_pressed_color", "font_hover_color"]:
		_type_button.add_theme_color_override(key, INK)
	_type_button.pressed.connect(_toggle_type)
	var options := HBoxContainer.new()
	_stack.add_child(options)
	_type_button.size_flags_horizontal = SIZE_EXPAND_FILL
	options.add_child(_type_button)
	_font_button.text = "游戏字体"
	_font_button.flat = true
	_font_button.custom_minimum_size = Vector2(100, 48)
	_font_button.size_flags_horizontal = SIZE_EXPAND_FILL
	for key in ["font_color", "font_focus_color", "font_pressed_color", "font_hover_color"]:
		_font_button.add_theme_color_override(key, INK)
	_font_button.pressed.connect(_open_fonts)
	options.add_child(_font_button)
	_patch_button.text = "补丁管理"
	_patch_button.flat = true
	_patch_button.custom_minimum_size = Vector2(100, 48)
	_patch_button.size_flags_horizontal = SIZE_EXPAND_FILL
	for key in ["font_color", "font_focus_color", "font_pressed_color", "font_hover_color"]:
		_patch_button.add_theme_color_override(key, INK)
	_patch_button.pressed.connect(_open_patches)
	_stack.add_child(_patch_button)
	_apply_type()


func _open_fonts() -> void:
	if _busy or _picker:
		return
	_stack.hide()
	_font_panel.open()
	_scroll.scroll_vertical = 0


func _close_fonts() -> void:
	_stack.show()
	_scroll.scroll_vertical = 0


func _open_patches() -> void:
	if _busy or _picker:
		return
	var target_dir := candidate if not candidate.is_empty() else current
	if not target_dir.is_empty():
		target_dir = String(read_root.call(target_dir))
	_stack.hide()
	_patch_panel.open(target_dir, "kogado_hy", "symphonic_rain")
	_scroll.scroll_vertical = 0


func _close_patches() -> void:
	_stack.show()
	_scroll.scroll_vertical = 0


func _toggle_type() -> void:
	_large = not _large
	_apply_type()
	var appearance := ConfigFile.new()
	appearance.set_value("library", "large", _large)
	if appearance.save(APPEARANCE) != OK:
		_message.text = "本次字号已调整，但无法保存偏好。"
		_message.show()


func _apply_type() -> void:
	for item: Control in _stack.get_children():
		if item.has_meta("pixels"):
			item.add_theme_font_size_override("font_size", roundi(float(item.get_meta("pixels")) * (1.25 if _large else 1.0)))
	_font_button.add_theme_font_size_override("font_size", 19 if _large else 15)
	_patch_button.add_theme_font_size_override("font_size", 19 if _large else 15)
	_type_button.text = "恢复标准字号" if _large else "放大文字"
	_type_button.accessibility_name = _type_button.text
	_type_button.add_theme_font_size_override("font_size", 19 if _large else 15)


func _fit() -> void:
	var safe := safe_rect(self, gesture_insets)
	_scroll.position = safe.position + Vector2(16, 12)
	_stack.custom_minimum_size.x = clampf(safe.size.x - 56, 1, 440)
	_font_panel.custom_minimum_size.x = _stack.custom_minimum_size.x
	_patch_panel.custom_minimum_size.x = _stack.custom_minimum_size.x
	_scroll.size = (safe.size - Vector2(32, 24)).max(Vector2.ONE)


static func safe_rect(surface: Control, gestures := Vector4i.ZERO) -> Rect2:
	var bounds := Rect2(Vector2.ZERO, surface.size)
	if OS.has_feature("android"):
		var layout: Variant = load("res://engines/entis_gls/generated/scripts/native_canvas_layout.gd")
		if layout != null:
			return layout.safe_rect(bounds, surface.get_screen_transform(), DisplayServer.window_get_size(),
				DisplayServer.get_display_safe_area(), gestures)
	return bounds
