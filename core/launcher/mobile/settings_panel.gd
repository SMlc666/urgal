extends VBoxContainer

## Mobile appearance, gameplay habit, and cover search preferences panel.

signal closed
signal preferences_changed

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")

var store: UrgalMobileLibraryStore
var _heading := Label.new()
var _error_label := Label.new()
var _theme_title := Label.new()
var _theme_hint := Label.new()
var _theme_light := Button.new()
var _theme_dark := Button.new()
var _theme_system := Button.new()
var _keep_on_btn := Button.new()
var _keep_on_hint := Label.new()
var _double_back_btn := Button.new()
var _double_back_hint := Label.new()
var _cutout_btn := Button.new()
var _cutout_hint := Label.new()
var _cover_section_title := Label.new()
var _nsfw_btn := Button.new()
var _nsfw_hint := Label.new()
var _sgdb_label := Label.new()
var _sgdb_input := LineEdit.new()
var _sgdb_save_btn := Button.new()
var _sgdb_clear_btn := Button.new()
var _sgdb_hint := Label.new()
var _back := Button.new()
var _large := false
var _palette: Dictionary = ThemeUtil.LIGHT


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	_setup_label(_heading, "游玩与外观设置", 28, false)
	_setup_label(_error_label, "", 15, false)
	_error_label.set_meta("error", true)
	_error_label.hide()
	_setup_label(_theme_title, "书架主题", 17, false)
	var theme_row := HBoxContainer.new()
	theme_row.add_theme_constant_override("separation", 8)
	add_child(theme_row)
	_setup_button(_theme_light, "日间纸本", func() -> void: _set_theme("light"), theme_row)
	_setup_button(_theme_dark, "夜读深绿", func() -> void: _set_theme("dark"), theme_row)
	_setup_button(_theme_system, "跟随系统", func() -> void: _set_theme("system"), theme_row)
	_setup_label(_theme_hint, "夜读深绿适合夜间环境，不影响游戏原版画面。", 14, true)

	_setup_button(_keep_on_btn, "", _toggle_keep_screen_on)
	_setup_label(_keep_on_hint, "游玩视觉小说期间保持屏幕常亮，避免自动息屏。", 14, true)

	_setup_button(_double_back_btn, "", _toggle_double_back)
	_setup_label(_double_back_hint, "开启后，通过系统返回键退回书架时需连续按两次确认，不影响游戏内的返回操作。", 14, true)

	_setup_button(_cutout_btn, "", _toggle_cutout)
	_setup_label(_cutout_hint, "控制横屏游玩时画面是避让挖孔/手势区，还是居中铺满屏幕。", 14, true)

	_setup_label(_cover_section_title, "封面搜索设置", 17, false)
	_setup_button(_nsfw_btn, "", _toggle_nsfw_filter)
	_setup_label(_nsfw_hint, "开启后在线搜索封面将自动过滤成人/敏感分级结果；所有联网查询仅在手动点击搜索时触发。", 14, true)

	_setup_label(_sgdb_label, "SteamGridDB API Key（可选）", 15, false)
	_sgdb_input.placeholder_text = "输入个人免费 API Key 以启用 SteamGridDB"
	_sgdb_input.secret = true
	_sgdb_input.custom_minimum_size.y = 44
	_sgdb_input.set_meta("pixels", 15)
	add_child(_sgdb_input)
	var sgdb_row := HBoxContainer.new()
	sgdb_row.add_theme_constant_override("separation", 8)
	add_child(sgdb_row)
	_setup_button(_sgdb_save_btn, "保存 Key", _save_sgdb_key, sgdb_row)
	_setup_button(_sgdb_clear_btn, "清除 Key", _clear_sgdb_key, sgdb_row)
	_setup_label(_sgdb_hint, "仅保存在本机配置文件，用于按需拉取 SteamGridDB 竖版封面。", 13, true)

	_setup_button(_back, "返回书架", cancel, self)
	_refresh()


func open() -> void:
	_clear_error()
	if store != null:
		_sgdb_input.text = store.steamgriddb_api_key
	show()
	_refresh()


func cancel() -> void:
	hide()
	closed.emit()


func apply_appearance(pal: Dictionary, large: bool) -> void:
	_palette = pal
	_large = large
	_refresh()


func _show_error(message: String) -> void:
	_error_label.text = message
	_error_label.add_theme_color_override("font_color", _palette["invalid"])
	_error_label.show()


func _clear_error() -> void:
	_error_label.text = ""
	_error_label.hide()


func _setup_label(item: Label, words: String, base_px: int, soft: bool) -> void:
	item.text = words
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item.set_meta("pixels", base_px)
	item.set_meta("soft", soft)
	add_child(item)


func _setup_button(button: Button, words: String, callback: Callable, parent: Control = self) -> void:
	button.text = words
	button.accessibility_name = words
	button.custom_minimum_size.y = 48
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.set_meta("pixels", 16)
	button.pressed.connect(callback)
	parent.add_child(button)


func _set_theme(mode: String) -> void:
	if store == null or store.theme_mode == mode:
		return
	var previous := store.theme_mode
	store.theme_mode = mode
	if not store.save_store():
		store.theme_mode = previous
		_show_error("无法保存主题设置，请检查存储空间后重试。")
		_refresh()
		return
	_clear_error()
	preferences_changed.emit()


func _toggle_keep_screen_on() -> void:
	if store == null:
		return
	var previous := store.keep_screen_on
	store.keep_screen_on = not previous
	if not store.save_store():
		store.keep_screen_on = previous
		_show_error("无法保存屏幕常亮设置，请检查存储空间后重试。")
		_refresh()
		return
	_clear_error()
	_refresh()
	preferences_changed.emit()


func _toggle_double_back() -> void:
	if store == null:
		return
	var previous := store.double_back_exit
	store.double_back_exit = not previous
	if not store.save_store():
		store.double_back_exit = previous
		_show_error("无法保存返回键防误触设置，请检查存储空间后重试。")
		_refresh()
		return
	_clear_error()
	_refresh()
	preferences_changed.emit()


func _toggle_cutout() -> void:
	if store == null:
		return
	var previous := store.cutout_mode
	store.cutout_mode = "centered_full" if previous == "safe_area" else "safe_area"
	if not store.save_store():
		store.cutout_mode = previous
		_show_error("无法保存横屏区域设置，请检查存储空间后重试。")
		_refresh()
		return
	_clear_error()
	_refresh()
	preferences_changed.emit()


func _toggle_nsfw_filter() -> void:
	if store == null:
		return
	if not store.set_cover_nsfw_filter(not store.cover_nsfw_filter):
		_show_error("无法保存敏感封面过滤设置，请检查存储空间后重试。")
		_refresh()
		return
	_clear_error()
	_refresh()
	preferences_changed.emit()


func _save_sgdb_key() -> void:
	if store == null:
		return
	var key := _sgdb_input.text.strip_edges()
	if not store.set_steamgriddb_api_key(key):
		_show_error("无法保存 SteamGridDB API Key，请检查存储空间后重试。")
		_refresh()
		return
	_clear_error()
	_refresh()
	preferences_changed.emit()


func _clear_sgdb_key() -> void:
	if store == null:
		return
	if not store.set_steamgriddb_api_key(""):
		_show_error("无法清除 SteamGridDB API Key，请检查存储空间后重试。")
		_refresh()
		return
	_sgdb_input.text = ""
	_clear_error()
	_refresh()
	preferences_changed.emit()


func _refresh() -> void:
	var mode := "light" if store == null else store.theme_mode
	var keep_on := true if store == null else store.keep_screen_on
	var dbl_back := false if store == null else store.double_back_exit
	var cutout := "safe_area" if store == null else store.cutout_mode
	var nsfw_filter := true if store == null else store.cover_nsfw_filter
	var has_sgdb := store != null and not store.steamgriddb_api_key.is_empty()

	_keep_on_btn.text = "游玩时屏幕常亮：已开启" if keep_on else "游玩时屏幕常亮：已关闭"
	_keep_on_btn.accessibility_name = _keep_on_btn.text
	_double_back_btn.text = "返回键防误触（双击退出）：已开启" if dbl_back else "返回键防误触（双击退出）：已关闭"
	_double_back_btn.accessibility_name = _double_back_btn.text
	_cutout_btn.text = "横屏区域：避让挖孔与手势区" if cutout == "safe_area" else "横屏区域：居中铺满"
	_cutout_btn.accessibility_name = _cutout_btn.text
	_nsfw_btn.text = "在线封面敏感过滤：已开启" if nsfw_filter else "在线封面敏感过滤：已关闭"
	_nsfw_btn.accessibility_name = _nsfw_btn.text
	_sgdb_label.text = "SteamGridDB API Key（已配置）" if has_sgdb else "SteamGridDB API Key（可选，未配置）"

	ThemeUtil.style_button(_theme_light, mode == "light", _palette, 16)
	ThemeUtil.style_button(_theme_dark, mode == "dark", _palette, 16)
	ThemeUtil.style_button(_theme_system, mode == "system", _palette, 16)
	ThemeUtil.style_button(_keep_on_btn, keep_on, _palette, 18)
	ThemeUtil.style_button(_double_back_btn, dbl_back, _palette, 18)
	ThemeUtil.style_button(_cutout_btn, false, _palette, 18)
	ThemeUtil.style_button(_nsfw_btn, nsfw_filter, _palette, 18)
	ThemeUtil.style_button(_sgdb_save_btn, false, _palette, 14)
	ThemeUtil.style_button(_sgdb_clear_btn, false, _palette, 14)
	ThemeUtil.style_button(_back, true, _palette, 18)

	for child: Node in get_children():
		_apply_node_typography(child)


func _apply_node_typography(node: Node) -> void:
	if node is Control and node.has_meta("pixels"):
		var px := ThemeUtil.scale_px(int(node.get_meta("pixels")), _large)
		node.add_theme_font_size_override("font_size", px)
		if node is Label:
			if bool(node.get_meta("error", false)):
				node.add_theme_color_override("font_color", _palette["invalid"])
			else:
				var is_soft := bool(node.get_meta("soft", false))
				node.add_theme_color_override("font_color", _palette["soft"] if is_soft else _palette["ink"])
	for child: Node in node.get_children():
		_apply_node_typography(child)
