extends Control
## Multi-game mobile bookshelf with offline cached covers, playtime tracking,
## visible SAF permission status, light/dark paper themes, font picker, and
## mobile gameplay settings.

signal play_requested(path: String)
signal preferences_changed

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const CoverCache := preload("res://core/launcher/mobile/cover_cache.gd")

const BG := Color("#f7f5ed")
const INK := Color("#133d39")
const SOFT := Color("#496760")
const INVALID := Color("#9a3921")

var registry: UrgalEngineRegistry
var grants: Variant
var store := Store.new()
var cover_cache_dir := CoverCache.DEFAULT_CACHE_DIR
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
var _fill := ColorRect.new()
var _scroll := ScrollContainer.new()
var _stack := VBoxContainer.new()
var _brand_label := Label.new()
var _status_badge := PanelContainer.new()
var _status_badge_label := Label.new()
var _status_badge_kind := ""
var _heading := Label.new()
var _description := Label.new()
var _message := Label.new()
var _primary := Button.new()
var _other := Button.new()
var _footer_hint := Label.new()
var _shelf_box := VBoxContainer.new()
var _shelf_title := Label.new()
var _shelf_list := VBoxContainer.new()
var _shelf_cards: Dictionary[String, Dictionary] = {}
var _busy := false
var _type_button := Button.new()
var _font_button := Button.new()
var _settings_button := Button.new()
var _font_panel := preload("res://core/launcher/mobile/font_panel.gd").new()
var _settings_panel := preload("res://core/launcher/mobile/settings_panel.gd").new()
var _manage_panel := preload("res://core/launcher/mobile/game_manage_panel.gd").new()
var _filter_panel := preload("res://core/launcher/mobile/filter_panel.gd").new()
var _panels: Array[Control] = [_font_panel, _settings_panel, _manage_panel, _filter_panel]
var _active_page: Control = _stack
var _large := false
var _palette: Dictionary = ThemeUtil.LIGHT
var _applied_dark := false
var _last_title := ""
var _last_engine_id := ""
var _pending_registration: Dictionary[String, String] = {}
var gesture_insets := Vector4i.ZERO:
	set(value):
		gesture_insets = value
		if is_node_ready():
			_fit()
const APPEARANCE := "user://urgal-appearance.cfg"


func configure_host(engines: UrgalEngineRegistry, tree_grants: Variant, save_root: String, map_tree := Callable()) -> void:
	registry = engines
	grants = tree_grants
	_manage_panel.save_root = save_root
	if map_tree.is_valid():
		read_root = map_tree


func _ready() -> void:
	store.load_store()
	_large = store.large_text
	if OS.has_feature("android"):
		var base := preload("res://addons/urgal_core/text/game_fonts.gd").bundled()
		if base != null:
			theme = Theme.new()
			theme.default_font = base
	_build()
	if registry != null:
		registry.configure_mobile_library(self)
	resized.connect(_fit)
	_fit()
	reload()


func reload() -> void:
	current = "" if grants == null else grants.selected_root()
	candidate = ""
	freshly_picked = false
	_last_title = ""
	_last_engine_id = ""
	_present()
	_rebuild_shelf()
	if grants == null:
		show_error("此安装包缺少目录选择功能，请更新 Urgal。")
		_primary.disabled = true
	elif not current.is_empty():
		if grants.has_read_grant(current):
			_validate(current)
		else:
			show_error("已失去上次的目录权限。请重新选择游戏文件夹，存档仍保留在本机。")


# A running engine's failure is not evidence that Android revoked its read
# grant. The exact committed owner is already validated; no reload worker may
# overwrite this error or transiently describe a valid directory as revoked.
func present_runtime_error(path: String, reason: String) -> void:
	current = "" if grants == null else grants.selected_root()
	candidate = ""
	freshly_picked = false
	_last_title = ""
	_last_engine_id = ""
	if not path.is_empty() and path == current and grants != null and grants.has_read_grant(path):
		candidate = path
		var entry := store.get_game(path)
		_last_title = String(entry.get("title", ""))
		_last_engine_id = String(entry.get("engine_id", ""))
	_present()
	if candidate.is_empty() and not current.is_empty():
		# A failed query is not proof of revocation either. Actual admission
		# still requires a verified grant before the next normal launch.
		_set_status_badge("SAF 授权待核实", "warn")
	_rebuild_shelf()
	show_error(reason)


func refresh_grants() -> void:
	if _busy or _picker:
		return
	if not freshly_picked and not current.is_empty() and (grants == null or not grants.has_read_grant(current)):
		reload()
		return
	_rebuild_shelf()


func record_launch_success(path: String, title: String, engine_id := "", game_id := "") -> void:
	current = path
	freshly_picked = false
	_pending_registration = {
		"uri": path,
		"title": title if not title.is_empty() else _last_title,
		"engine_id": engine_id if not engine_id.is_empty() else _last_engine_id,
		"game_id": game_id,
	}
	_persist_registration(path)
	_rebuild_shelf()


func _persist_registration(path: String) -> bool:
	if _pending_registration.is_empty() or _pending_registration["uri"] != path:
		return true
	# A launched game keeps its detected identity until storage recovers;
	# a time-only checkpoint must not create an unnamed replacement row.
	if store.upsert_game(path, _pending_registration["title"], _pending_registration["engine_id"],
			-1, true, _pending_registration["game_id"]).is_empty():
		return false
	_pending_registration.clear()
	_maybe_auto_extract_local_cover(path)
	return true


func _maybe_auto_extract_local_cover(uri: String) -> void:
	var entry := store.get_game(uri)
	if entry.is_empty():
		return
	var existing_path := String(entry.get("cover_path", ""))
	var existing_source := String(entry.get("cover_source", ""))
	if not existing_path.is_empty() or existing_source == "cleared":
		return
	var mapped_root := String(read_root.call(uri))
	if mapped_root.is_empty():
		return
	var res := CoverCache.extract_local_cover(uri, mapped_root, cover_cache_dir)
	if not bool(res.get("ok", false)):
		return
	var new_path := String(res["path"])
	if not store.set_game_cover(uri, new_path, "local"):
		CoverCache.remove_cover(new_path, cover_cache_dir)


func record_session_duration(path: String, elapsed_seconds: int) -> bool:
	if not _persist_registration(path) or store.record_play_session(path, elapsed_seconds).is_empty():
		return false
	_rebuild_shelf()
	return true


func is_dark_theme() -> bool:
	return ThemeUtil.resolve_dark(store.theme_mode)


func sync_system_theme() -> void:
	if store.theme_mode != "system":
		return
	var dark := is_dark_theme()
	if dark != _applied_dark:
		_apply_appearance()
		preferences_changed.emit()


func _present(title := "") -> void:
	_busy = false
	_primary.disabled = false
	_other.disabled = false
	_message.hide()
	_other.visible = not candidate.is_empty()
	if not title.is_empty():
		_last_title = title
	if candidate.is_empty():
		_heading.text = "添加第一款游戏" if current.is_empty() else "重新连接游戏"
		_description.text = "选择解压后的游戏文件夹，不用逐个选择文件。游戏从原位置读取，存档另存于本机。"
		_primary.text = "选择游戏文件夹" if current.is_empty() else "重新选择文件夹"
		if current.is_empty():
			_set_status_badge("", "")
		else:
			_set_status_badge("SAF 权限已失效", "warn")
	else:
		var entry := store.get_game(candidate)
		var display_title := title if not title.is_empty() else String(entry.get("title", _last_title))
		_heading.text = display_title
		var parts := PackedStringArray()
		var preview_engine := _last_engine_id if not _last_engine_id.is_empty() else String(entry.get("engine_id", ""))
		var eng_label := Store.engine_label(preview_engine)
		if not eng_label.is_empty():
			parts.append(eng_label)
		var play_sec := int(entry.get("play_seconds", 0))
		if play_sec > 0:
			parts.append("已游玩 " + Store.format_playtime(play_sec))
		var last_ts := int(entry.get("last_played_unix", 0))
		if last_ts > 0:
			parts.append(Store.format_last_played(last_ts))
		if not freshly_picked and current == candidate:
			parts.append("目录可用")
			_set_status_badge("SAF 权限正常", "ok")
		else:
			parts.append("打开成功后会加入书架")
			_set_status_badge("待确认授权", "new")
		_description.text = " · ".join(parts)
		_primary.text = "打开游戏"
		_other.text = "选择其他文件夹"
	_primary.accessibility_name = _primary.text if candidate.is_empty() else "打开游戏：" + _heading.text
	_other.accessibility_name = _other.text


func _set_status_badge(text: String, kind: String) -> void:
	_status_badge_kind = kind
	if text.is_empty():
		_status_badge.hide()
		return
	_status_badge_label.text = text
	ThemeUtil.style_badge(_status_badge, _status_badge_label, kind, _palette)
	_status_badge.show()


func show_error(reason: String) -> void:
	_busy = false
	_primary.disabled = false
	_other.disabled = false
	_message.add_theme_color_override("font_color", _palette["invalid"])
	_message.text = reason
	_message.show()


func _working(message: String) -> void:
	_busy = true
	_primary.disabled = true
	_other.disabled = true
	_message.add_theme_color_override("font_color", _palette["soft"])
	_message.text = message
	_message.show()


func _choose() -> void:
	if _busy or _picker:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		show_error("无法打开系统文件选择器。请启用系统的文件应用后重试。")
		return
	_picker = true
	_working("等待选择文件夹…")
	if DisplayServer.file_dialog_show("选择游戏文件夹", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, PackedStringArray(), _selected) != OK:
		_picker = false
		show_error("无法打开系统文件选择器，请重试。")


func _selected(accepted: bool, paths: PackedStringArray, _index: int) -> void:
	_picker = false
	_present(_heading.text if not candidate.is_empty() else "")
	if not accepted or paths.is_empty():
		return
	if paths.size() != 1 or not UrgalResourcePath.is_tree(paths[0]):
		show_error("请选择本机存储中的一个游戏文件夹。")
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


func _select_saved_game(uri: String, launch_now := false) -> void:
	if _busy or _picker:
		return
	if grants == null or not grants.has_read_grant(uri):
		show_error("该游戏目录权限已失效，请重新选择对应的游戏文件夹。")
		_choose()
		return
	_validate(uri, launch_now, false)


func _remove_saved_game(uri: String) -> void:
	if _busy or _picker:
		return
	var backup: Dictionary = store.get_game(uri).duplicate(true)
	if backup.is_empty():
		return
	if not store.remove_game(uri):
		show_error("无法移除书架条目：保存配置失败，目录授权未改动。")
		return
	if grants != null and grants.has_method("release_game_tree"):
		var remaining := PackedStringArray()
		if grants.selected_root() == uri:
			var grant_set: Variant = _grant_snapshot()
			for entry: Dictionary in store.ordered_games():
				var other := String(entry.get("uri", ""))
				if _has_grant(other, grant_set):
					remaining.append(other)
		if not bool(grants.release_game_tree(uri, store.is_tree_referenced(uri), remaining)):
			var restored := store.restore_game(backup)
			_rebuild_shelf()
			show_error("无法更新目录授权，已保留该书架条目。" if restored
				else "目录授权仍保留，但无法恢复书架配置。请重新打开游戏。")
			return
	if grants != null and grants.has_method("release_tree"):
		for extra_dir: String in backup.get("extra_patch_dirs", PackedStringArray()):
			if extra_dir != uri and UrgalResourcePath.is_tree(extra_dir) and not store.is_tree_referenced(extra_dir):
				grants.release_tree(extra_dir)
	var old_cover := String(backup.get("cover_path", ""))
	if not old_cover.is_empty() and not store.is_cover_referenced_elsewhere(uri, old_cover):
		CoverCache.remove_cover(old_cover, cover_cache_dir)
	var removed_current := current == uri
	if candidate == uri:
		candidate = ""
		freshly_picked = false
	if removed_current:
		current = "" if grants == null else grants.selected_root()
	_present()
	_rebuild_shelf()
	if removed_current and candidate.is_empty() and not current.is_empty():
		if grants != null and grants.has_read_grant(current):
			_validate(current)
		else:
			show_error("已失去上次的目录权限。请重新选择游戏文件夹，存档仍保留在本机。")


func _validate(path: String, launch := false, picked := false) -> void:
	if _check.is_started():
		return
	_working("正在检查游戏文件…")
	_checking_path = path
	_checking_picker = picked
	_launch_after_check = launch
	if registry == null or _check.start(registry.inspect_mobile_directory.bind(read_root.call(path), false)) != OK:
		show_error("无法检查文件夹，请重试。")


func _process(_delta: float) -> void:
	if not _check.is_started() or _check.is_alive():
		return
	var result: Variant = _check.wait_to_finish()
	# The worker just recognized the installation. Verify the selected
	# adapter's actual platform/runtime capability before presenting it or
	# emitting play_requested. No persisted-grant mutation happens here.
	if result is Dictionary and result.get("ok", false):
		var capability := registry.verify_mobile_runtime(String(result.get("runtime_factory", result.get("engine_id", ""))))
		if not bool(capability.get("ok", false)):
			result = capability
	if not result is Dictionary or not result.get("ok", false):
		if _checking_path == candidate:
			candidate = ""
			freshly_picked = false
			_present()
		show_error(String(result.get("reason", "无法检查游戏的运行条件。")) if result is Dictionary else "无法读取文件，请重新选择本机文件夹。")
		return
	candidate = _checking_path
	freshly_picked = _checking_picker
	_last_engine_id = String(result.get("engine_id", ""))
	_present(String(result.get("title", "")))
	_rebuild_shelf()
	_scroll.scroll_vertical = 0
	if _launch_after_check:
		_working("正在打开游戏…")
		await get_tree().process_frame
		play_requested.emit(candidate)


func _exit_tree() -> void:
	if _check.is_started():
		_check.wait_to_finish()


func _label(item: Label, words: String, pixels: int, soft := false) -> void:
	item.text = words
	item.set_meta("pixels", pixels)
	item.set_meta("soft", soft)
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stack.add_child(item)


func add_shelf_button(item: Button, primary: bool, action: Callable) -> void:
	item.custom_minimum_size.y = 56
	item.set_meta("pixels", 17)
	item.set_meta("primary", primary)
	item.pressed.connect(action)
	_stack.add_child(item)


func _build() -> void:
	_fill.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(_fill)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.follow_focus = true
	add_child(_scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = SIZE_EXPAND_FILL
	center.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.add_child(center)
	center.add_child(_stack)

	_settings_panel.store = store
	for panel: Control in _panels:
		panel.hide()
		center.add_child(panel)
		var parent: Control = _manage_panel if panel == _filter_panel else _stack
		panel.connect(&"closed", _on_page_closed.bind(panel, parent))
	_settings_panel.preferences_changed.connect(_on_preferences_changed)
	_manage_panel.cover_changed.connect(_rebuild_shelf)
	_manage_panel.filter_panel_requested.connect(_open_filter_panel)

	_stack.add_theme_constant_override("separation", 14)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	_stack.add_child(header)
	var icon := TextureRect.new()
	icon.texture = load("res://core/launcher/mobile/book.svg")
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.custom_minimum_size = Vector2(56, 56)
	icon.size_flags_horizontal = SIZE_SHRINK_BEGIN
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	header.add_child(icon)
	var brand_col := VBoxContainer.new()
	brand_col.size_flags_horizontal = SIZE_EXPAND_FILL
	brand_col.size_flags_vertical = SIZE_SHRINK_CENTER
	brand_col.add_theme_constant_override("separation", 6)
	header.add_child(brand_col)
	_brand_label.text = "Urgal   /   我的游戏"
	_brand_label.set_meta("pixels", 16)
	_brand_label.set_meta("soft", true)
	brand_col.add_child(_brand_label)
	_status_badge.size_flags_horizontal = SIZE_SHRINK_BEGIN
	_status_badge_label.set_meta("pixels", 13)
	_status_badge.add_child(_status_badge_label)
	_status_badge.hide()
	brand_col.add_child(_status_badge)

	_label(_heading, "", 31, false)
	_label(_description, "", 17, true)
	_label(_message, "", 16, false)
	add_shelf_button(_primary, true, _open)
	add_shelf_button(_other, false, _choose)
	_label(_footer_hint, "仅使用所选目录的读取权限", 14, true)

	_shelf_box.add_theme_constant_override("separation", 10)
	_shelf_title.text = "游戏书架"
	_shelf_title.set_meta("pixels", 18)
	_shelf_title.set_meta("soft", false)
	_shelf_box.add_child(_shelf_title)
	_shelf_list.add_theme_constant_override("separation", 10)
	_shelf_box.add_child(_shelf_list)
	_shelf_box.hide()
	_stack.add_child(_shelf_box)

	var options := HBoxContainer.new()
	options.add_theme_constant_override("separation", 4)
	_stack.add_child(options)
	_type_button.custom_minimum_size = Vector2(96, 48)
	_type_button.size_flags_horizontal = SIZE_EXPAND_FILL
	_type_button.pressed.connect(_toggle_type)
	options.add_child(_type_button)

	_font_button.text = "游戏字体"
	_font_button.accessibility_name = "游戏字体"
	_font_button.custom_minimum_size = Vector2(96, 48)
	_font_button.size_flags_horizontal = SIZE_EXPAND_FILL
	_font_button.pressed.connect(_open_fonts)
	options.add_child(_font_button)

	_settings_button.text = "游玩设置"
	_settings_button.accessibility_name = "游玩设置"
	_settings_button.custom_minimum_size = Vector2(96, 48)
	_settings_button.size_flags_horizontal = SIZE_EXPAND_FILL
	_settings_button.pressed.connect(_open_settings)
	options.add_child(_settings_button)

	_apply_appearance()


func _grant_snapshot() -> Variant:
	return grants.persisted_read_grants() if grants != null and grants.has_method("persisted_read_grants") else null


func _has_grant(uri: String, snapshot: Variant) -> bool:
	return snapshot.has(uri) if snapshot is Dictionary else grants != null and bool(grants.has_read_grant(uri))


func _rebuild_shelf() -> void:
	var grant_set: Variant = _grant_snapshot()
	var retained: Dictionary[String, Dictionary] = {}
	for entry: Dictionary in store.ordered_games():
		var uri := String(entry.get("uri", ""))
		if uri.is_empty():
			continue
		var title := String(entry.get("title", "未命名游戏"))
		var cover_path := String(entry.get("cover_path", ""))
		var details := _shelf_details(entry)
		var has_grant := _has_grant(uri, grant_set)
		var is_active := uri == (current if candidate.is_empty() else candidate)
		var cover_stamp := 0 if cover_path.is_empty() else FileAccess.get_modified_time(cover_path)
		var key := [title, details, cover_path, cover_stamp, has_grant, is_active, _large, _applied_dark]
		var cached: Dictionary = _shelf_cards.get(uri, {})
		if cached.get("key") != key:
			if not cached.is_empty():
				_retire_shelf_card(cached["node"])
			var card := _make_shelf_card(uri, title, details, cover_path, has_grant, is_active)
			_shelf_list.add_child(card)
			cached = {"key": key, "node": card}
		var node: PanelContainer = cached["node"]
		if node.get_index() != retained.size():
			_shelf_list.move_child(node, retained.size())
		retained[uri] = cached
	for uri: String in _shelf_cards:
		if not retained.has(uri):
			_retire_shelf_card(_shelf_cards[uri]["node"])
	_shelf_cards = retained
	_shelf_box.visible = not retained.is_empty()
	_shelf_title.text = "游戏书架（%d）" % retained.size()


func _retire_shelf_card(card: PanelContainer) -> void:
	_shelf_list.remove_child(card)
	card.queue_free()


func _shelf_action(card: PanelContainer, action: Callable) -> Callable:
	return func() -> void:
		if card.get_parent() == _shelf_list:
			action.call()


static func _shelf_details(entry: Dictionary) -> String:
	var fields := PackedStringArray()
	var eng_name := Store.engine_label(String(entry.get("engine_id", "")))
	if not eng_name.is_empty():
		fields.append(eng_name)
	fields.append("游玩 " + Store.format_playtime(int(entry.get("play_seconds", 0))))
	var last_ts := int(entry.get("last_played_unix", 0))
	if last_ts > 0:
		fields.append(Store.format_last_played(last_ts))
	return " · ".join(fields)


func _make_shelf_card(uri: String, title: String, details: String, cover_path: String,
		has_grant: bool, is_active: bool) -> PanelContainer:
	var card := PanelContainer.new()
	ThemeUtil.style_card(card, _palette, 16, 12, is_active)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)

	var cover_tex := CoverCache.load_cover_texture(cover_path) if not cover_path.is_empty() else null
	if cover_tex != null:
		var card_row := HBoxContainer.new()
		card_row.add_theme_constant_override("separation", 12)
		var cover_rect := TextureRect.new()
		cover_rect.name = "CoverThumb"
		cover_rect.texture = cover_tex
		cover_rect.custom_minimum_size = Vector2(56, 76)
		cover_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		cover_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		cover_rect.size_flags_vertical = SIZE_SHRINK_CENTER
		card_row.add_child(cover_rect)
		card_row.add_child(box)
		card.add_child(card_row)
	else:
		card.add_child(box)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	box.add_child(top_row)
	var title_lbl := Label.new()
	title_lbl.text = title
	title_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(18, _large))
	title_lbl.add_theme_color_override("font_color", _palette["ink"])
	top_row.add_child(title_lbl)

	var badge := PanelContainer.new()
	badge.size_flags_vertical = SIZE_SHRINK_CENTER
	var badge_lbl := Label.new()
	badge_lbl.text = "已授权" if has_grant else "需重新授权"
	badge_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(12, _large))
	ThemeUtil.style_badge(badge, badge_lbl, "ok" if has_grant else "warn", _palette)
	badge.add_child(badge_lbl)
	top_row.add_child(badge)

	var meta_lbl := Label.new()
	meta_lbl.text = details
	meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meta_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(14, _large))
	meta_lbl.add_theme_color_override("font_color", _palette["soft"])
	box.add_child(meta_lbl)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)
	var play_btn := Button.new()
	play_btn.text = "继续游玩" if has_grant else "重新授权"
	play_btn.accessibility_name = play_btn.text + "：" + title_lbl.text
	play_btn.custom_minimum_size.y = 44
	play_btn.size_flags_horizontal = SIZE_EXPAND_FILL
	play_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(15, _large))
	ThemeUtil.style_button(play_btn, is_active and has_grant, _palette, 14)
	play_btn.pressed.connect(_shelf_action(card, _select_saved_game.bind(uri, has_grant)))
	actions.add_child(play_btn)

	var manage_btn := Button.new()
	manage_btn.text = "管理"
	manage_btn.accessibility_name = "管理封面、存档与补丁：" + title_lbl.text
	manage_btn.custom_minimum_size = Vector2(68, 44)
	manage_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(14, _large))
	ThemeUtil.style_flat_button(manage_btn, _palette)
	manage_btn.pressed.connect(_shelf_action(card, _open_manage.bind(uri)))
	actions.add_child(manage_btn)

	var remove_btn := Button.new()
	remove_btn.text = "移除"
	remove_btn.accessibility_name = "从书架移除：" + title_lbl.text
	remove_btn.custom_minimum_size = Vector2(72, 44)
	remove_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(14, _large))
	ThemeUtil.style_flat_button(remove_btn, _palette)
	remove_btn.pressed.connect(_shelf_action(card, _remove_saved_game.bind(uri)))
	actions.add_child(remove_btn)

	return card


func _show_page(page: Control) -> void:
	if _active_page != page:
		_active_page.hide()
		_active_page = page
	page.show()
	_scroll.scroll_vertical = 0


func _on_page_closed(page: Control, parent: Control) -> void:
	if page != _active_page:
		return # A delayed close belongs to the page that issued it.
	_show_page(parent)
	if parent == _manage_panel:
		_manage_panel.refresh()


## True means the library owns Back (including an in-flight file picker).
## The session only decides whether to quit if the shelf declines it.
func handle_back_request() -> bool:
	if _busy or _picker:
		return true
	if _active_page == _stack:
		return false
	_active_page.call(&"cancel")
	return true


func _open_fonts() -> void:
	if _busy or _picker:
		return
	_show_page(_font_panel)
	_font_panel.open()


func _open_settings() -> void:
	if _busy or _picker:
		return
	_show_page(_settings_panel)
	_settings_panel.open()


func _open_manage(uri: String) -> void:
	if _busy or _picker:
		return
	_manage_panel.store = store
	_manage_panel.registry = registry
	_manage_panel.grants = grants
	_manage_panel.read_root = read_root
	_manage_panel.cover_cache_dir = cover_cache_dir
	_show_page(_manage_panel)
	_manage_panel.open_game(uri)


func _on_preferences_changed() -> void:
	_apply_appearance()
	preferences_changed.emit()


func _toggle_type() -> void:
	_large = not _large
	store.large_text = _large
	_apply_appearance()
	if not store.save_store():
		_message.text = "本次字号已调整，但无法保存偏好。"
		_message.show()



func _open_filter_panel(uri: String) -> void:
	if _active_page != _manage_panel or uri != _manage_panel.active_uri:
		return
	_filter_panel.store = store
	_show_page(_filter_panel)
	_filter_panel.open_game(uri)


func _apply_appearance() -> void:
	_applied_dark = is_dark_theme()
	_palette = ThemeUtil.palette(_applied_dark)
	_fill.color = _palette["bg"]

	_brand_label.add_theme_font_size_override("font_size", ThemeUtil.scale_px(16, _large))
	_brand_label.add_theme_color_override("font_color", _palette["soft"])
	_status_badge_label.add_theme_font_size_override("font_size", ThemeUtil.scale_px(13, _large))
	if _status_badge.visible and not _status_badge_kind.is_empty():
		ThemeUtil.style_badge(_status_badge, _status_badge_label, _status_badge_kind, _palette)
	_shelf_title.add_theme_font_size_override("font_size", ThemeUtil.scale_px(18, _large))
	_shelf_title.add_theme_color_override("font_color", _palette["ink"])

	for item: Control in _stack.get_children():
		if item.has_meta("pixels"):
			item.add_theme_font_size_override("font_size", ThemeUtil.scale_px(int(item.get_meta("pixels")), _large))
			if item is Label and item != _message:
				var is_soft := bool(item.get_meta("soft", false))
				item.add_theme_color_override("font_color", _palette["soft"] if is_soft else _palette["ink"])

	ThemeUtil.style_button(_primary, true, _palette, 18)
	ThemeUtil.style_button(_other, false, _palette, 18)
	ThemeUtil.style_flat_button(_type_button, _palette)
	ThemeUtil.style_flat_button(_font_button, _palette)
	ThemeUtil.style_flat_button(_settings_button, _palette)

	var opt_px := 19 if _large else 15
	_font_button.add_theme_font_size_override("font_size", opt_px)
	_settings_button.add_theme_font_size_override("font_size", opt_px)
	_type_button.text = "恢复标准字号" if _large else "放大文字"
	_type_button.accessibility_name = _type_button.text
	_type_button.add_theme_font_size_override("font_size", opt_px)

	if _message.visible:
		_message.add_theme_color_override("font_color", _palette["soft"] if _busy else _palette["invalid"])

	_font_panel.apply_appearance(_palette, _large)
	_settings_panel.apply_appearance(_palette, _large)
	_manage_panel.apply_appearance(_palette, _large)
	_filter_panel.apply_appearance(_palette, _large)
	_rebuild_shelf()


func _fit() -> void:
	var safe := safe_rect(self, gesture_insets)
	_scroll.position = safe.position + Vector2(16, 12)
	_stack.custom_minimum_size.x = clampf(safe.size.x - 56, 1, 440)
	for panel: Control in _panels:
		panel.custom_minimum_size.x = _stack.custom_minimum_size.x
	_scroll.size = (safe.size - Vector2(32, 24)).max(Vector2.ONE)


static func safe_rect(surface: Control, gestures := Vector4i.ZERO) -> Rect2:
	var bounds := Rect2(Vector2.ZERO, surface.size)
	if OS.has_feature("android"):
		return UrgalAndroidSafeArea.safe_rect(bounds, surface.get_screen_transform(), DisplayServer.window_get_size(),
			DisplayServer.get_display_safe_area(), gestures)
	return bounds
