extends VBoxContainer

## Per-game management panel: one-click ZIP save backup/restore and VFS overlay
## patch management (enable/disable, priority ordering, external patch folders).

signal closed

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const SaveArchive := preload("res://addons/urgal_core/save/save_archive.gd")

var store: UrgalMobileLibraryStore
var registry: UrgalEngineRegistry
var grants: Variant
var read_root: Callable = func(tree: String) -> String: return tree
var save_root := "user://urgal_launcher_saves"

var active_uri := ""
var _resolved_engine_id := ""
var _resolved_game_id := ""
var _resolved_title := ""
var _sandbox: UrgalSaveSandbox
var _patch_items: Array[Dictionary] = []
var _picker_active := false

var _heading := Label.new()
var _subtitle := Label.new()
var _status_label := Label.new()
var _save_section_title := Label.new()
var _save_summary_label := Label.new()
var _export_btn := Button.new()
var _import_btn := Button.new()
var _save_hint := Label.new()
var _patch_section_title := Label.new()
var _patch_notice := Label.new()
var _patch_list := VBoxContainer.new()
var _add_patch_btn := Button.new()
var _back_btn := Button.new()
var _large := false
var _palette: Dictionary = ThemeUtil.LIGHT


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	_add_label(_heading, "游戏管理", 26, false)
	_add_label(_subtitle, "", 15, true)
	_add_label(_status_label, "", 15, false)
	_status_label.set_meta("status", true)
	_status_label.hide()

	_add_label(_save_section_title, "存档备份与恢复", 19, false)
	_add_label(_save_summary_label, "", 15, true)
	var save_row := HBoxContainer.new()
	save_row.add_theme_constant_override("separation", 8)
	add_child(save_row)
	_setup_button(_export_btn, "导出存档 (ZIP)", _request_export_dialog, save_row)
	_setup_button(_import_btn, "导入存档 (ZIP)", _request_import_dialog, save_row)
	_add_label(_save_hint, "通过系统文件选择器导出或恢复本机存档，原版游戏目录保持只读。", 13, true)

	_add_label(_patch_section_title, "汉化与补丁层（VFS Overlay）", 19, false)
	_add_label(_patch_notice, "", 14, true)
	_patch_notice.hide()
	_patch_list.add_theme_constant_override("separation", 10)
	add_child(_patch_list)
	_setup_button(_add_patch_btn, "添加外部补丁目录", _request_add_patch_dialog, self)

	_setup_button(_back_btn, "返回书架", cancel, self)
	_refresh_styles()


func open_game(uri: String) -> void:
	active_uri = uri
	_clear_status()
	_resolve_game_context()
	show()
	refresh()


func cancel() -> void:
	if _picker_active:
		return
	hide()
	closed.emit()


func apply_appearance(pal: Dictionary, large: bool) -> void:
	_palette = pal
	_large = large
	_refresh_styles()
	if visible and not active_uri.is_empty():
		_rebuild_patch_list()


func refresh() -> void:
	var entry := store.get_game(active_uri) if store != null else {}
	_resolved_title = String(entry.get("title", _resolved_title))
	if _resolved_title.is_empty():
		_resolved_title = "未命名游戏"
	_heading.text = _resolved_title
	var eng_text := Store.engine_label(_resolved_engine_id)
	_subtitle.text = (eng_text + " · 存档与补丁管理") if not eng_text.is_empty() else "存档与补丁管理"

	_refresh_save_summary()
	_refresh_patches()
	_refresh_styles()


func _resolve_game_context() -> void:
	_sandbox = null
	_resolved_engine_id = ""
	_resolved_game_id = ""
	_resolved_title = ""
	if store == null or active_uri.is_empty():
		return
	var entry := store.get_game(active_uri)
	_resolved_title = String(entry.get("title", ""))
	_resolved_engine_id = String(entry.get("engine_id", ""))
	_resolved_game_id = String(entry.get("game_id", ""))

	if (_resolved_engine_id.is_empty() or _resolved_game_id.is_empty()) and registry != null:
		var root_path := String(read_root.call(active_uri))
		if not root_path.is_empty():
			var det := registry.detect_game(root_path)
			if bool(det.get("matched", false)):
				_resolved_engine_id = String(det.get("engine_id", _resolved_engine_id))
				_resolved_game_id = String(det.get("game_id", _resolved_game_id))
				if _resolved_title.is_empty():
					_resolved_title = String(det.get("title", ""))
				store.upsert_game(active_uri, _resolved_title, _resolved_engine_id, -1, false, _resolved_game_id)

	if not _resolved_engine_id.is_empty() and not _resolved_game_id.is_empty():
		var sb := UrgalSaveSandbox.new()
		sb.root_dir = save_root.rstrip("/")
		sb.game_id = UrgalSaveSandbox.installation_id(_resolved_engine_id, _resolved_game_id, active_uri)
		_sandbox = sb


func _refresh_save_summary() -> void:
	if _sandbox == null:
		_save_summary_label.text = "尚未完成引擎识别，打开一次游戏后即可管理存档。"
		_export_btn.disabled = true
		_import_btn.disabled = true
		return
	var summary := SaveArchive.summarize_sandbox(_sandbox)
	var count := int(summary.get("file_count", 0))
	var total := int(summary.get("total_bytes", 0))
	if count == 0:
		_save_summary_label.text = "暂无本机存档（可先导入已有备份）。"
	else:
		_save_summary_label.text = "已有 %d 个存档文件，共 %s。" % [count, _format_bytes(total)]
	_export_btn.disabled = count == 0
	_import_btn.disabled = false


func _refresh_patches() -> void:
	_patch_items.clear()
	_patch_notice.hide()
	if store == null or active_uri.is_empty():
		_rebuild_patch_list()
		return
	var mapped_root := String(read_root.call(active_uri))
	var raw_opts := store.get_patch_options(active_uri)
	var mapped_extras := PackedStringArray()
	for extra_uri: String in raw_opts.get("extra_dirs", PackedStringArray()):
		var mapped := String(read_root.call(extra_uri))
		mapped_extras.append(mapped if not mapped.is_empty() else extra_uri)
	var inspect_opts := {
		"disabled_ids": raw_opts.get("disabled_ids", PackedStringArray()),
		"priority_order": raw_opts.get("priority_order", PackedStringArray()),
		"extra_dirs": mapped_extras,
	}
	var report := UrgalPatchCatalog.inspect(mapped_root, _resolved_engine_id, _resolved_game_id, inspect_opts)
	var items_var: Variant = report.get("items", [])
	if items_var is Array:
		for raw_item: Variant in items_var:
			if raw_item is Dictionary:
				var item: Dictionary = (raw_item as Dictionary).duplicate(true)
				# Map source_root back to original extra_uri when present
				var src_root := String(item.get("source_root", ""))
				if not src_root.is_empty():
					var raw_extras: PackedStringArray = raw_opts.get("extra_dirs", PackedStringArray())
					for idx in mapped_extras.size():
						if mapped_extras[idx] == src_root and idx < raw_extras.size():
							item["extra_uri"] = raw_extras[idx]
							break
				_patch_items.append(item)

	var notices := PackedStringArray()
	var resolve_errs: PackedStringArray = report.get("resolve_errors", PackedStringArray())
	var load_errs: PackedStringArray = report.get("load_errors", PackedStringArray())
	for e: String in load_errs:
		notices.append("清单错误：" + e)
	for e: String in resolve_errs:
		notices.append("补丁校验提示：" + e)
	if not _engine_supports_hosted_patches() and not _patch_items.is_empty():
		notices.append("提示：当前游戏的引擎尚未接入托管补丁层，启用状态将在引擎支持后生效。")
	if not notices.is_empty():
		_patch_notice.text = "\n".join(notices)
		_patch_notice.show()
	_rebuild_patch_list()


func _engine_supports_hosted_patches() -> bool:
	if registry == null or _resolved_engine_id.is_empty():
		return true
	var eng := registry.create_engine(_resolved_engine_id)
	if eng == null:
		return true
	return eng.supports_hosted_patches()


func _rebuild_patch_list() -> void:
	for child: Node in _patch_list.get_children():
		child.queue_free()
	if _patch_items.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "未发现游戏内补丁。可点击下方按钮添加包含 urgal_patch.toml 的外部补丁目录。"
		empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(14, _large))
		empty_lbl.add_theme_color_override("font_color", _palette["soft"])
		_patch_list.add_child(empty_lbl)
		return

	var known_ids := PackedStringArray()
	for it: Dictionary in _patch_items:
		known_ids.append(String(it.get("id", "")))

	for i in _patch_items.size():
		var item: Dictionary = _patch_items[i]
		var pid := String(item.get("id", ""))
		var enabled := bool(item.get("enabled", false))
		var valid := bool(item.get("valid", false))
		var external := bool(item.get("external", false))

		var card := PanelContainer.new()
		ThemeUtil.style_card(card, _palette, 14, 12, enabled and valid)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 6)
		card.add_child(box)

		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", 8)
		box.add_child(top)
		var name_lbl := Label.new()
		var ver := String(item.get("version", ""))
		name_lbl.text = String(item.get("name", pid)) + ((" v" + ver) if not ver.is_empty() else "")
		name_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
		name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(16, _large))
		name_lbl.add_theme_color_override("font_color", _palette["ink"])
		top.add_child(name_lbl)

		var badge := PanelContainer.new()
		badge.size_flags_vertical = SIZE_SHRINK_CENTER
		var badge_lbl := Label.new()
		var badge_kind := "ok" if (valid and enabled) else ("warn" if not valid else "new")
		badge_lbl.text = "已启用" if (valid and enabled) else ("异常" if not valid else "已停用")
		badge_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(12, _large))
		ThemeUtil.style_badge(badge, badge_lbl, badge_kind, _palette)
		badge.add_child(badge_lbl)
		top.add_child(badge)

		var meta := Label.new()
		var src_tag := "外部目录" if external else "游戏内目录"
		meta.text = "ID: %s · 优先级 #%d · %d 个覆盖层 · %s" % [pid, i + 1, int(item.get("overlay_count", 0)), src_tag]
		meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		meta.add_theme_font_size_override("font_size", ThemeUtil.scale_px(13, _large))
		meta.add_theme_color_override("font_color", _palette["soft"])
		box.add_child(meta)

		var actions := HBoxContainer.new()
		actions.add_theme_constant_override("separation", 6)
		box.add_child(actions)

		if valid:
			var toggle_btn := Button.new()
			toggle_btn.text = "停用" if enabled else "启用"
			toggle_btn.custom_minimum_size.y = 40
			toggle_btn.size_flags_horizontal = SIZE_EXPAND_FILL
			toggle_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(14, _large))
			ThemeUtil.style_button(toggle_btn, not enabled, _palette, 12)
			toggle_btn.pressed.connect(_toggle_patch.bind(pid, not enabled))
			actions.add_child(toggle_btn)

			var up_btn := Button.new()
			up_btn.text = "降序"
			up_btn.tooltip_text = "降低覆盖优先级"
			up_btn.disabled = i == 0
			up_btn.custom_minimum_size = Vector2(64, 40)
			up_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(13, _large))
			ThemeUtil.style_flat_button(up_btn, _palette)
			up_btn.pressed.connect(_move_patch.bind(pid, -1, known_ids))
			actions.add_child(up_btn)

			var down_btn := Button.new()
			down_btn.text = "提权"
			down_btn.tooltip_text = "提高覆盖优先级"
			down_btn.disabled = i == _patch_items.size() - 1
			down_btn.custom_minimum_size = Vector2(64, 40)
			down_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(13, _large))
			ThemeUtil.style_flat_button(down_btn, _palette)
			down_btn.pressed.connect(_move_patch.bind(pid, 1, known_ids))
			actions.add_child(down_btn)

		if external:
			var extra_uri := String(item.get("extra_uri", item.get("source_root", "")))
			var rm_btn := Button.new()
			rm_btn.text = "移除"
			rm_btn.custom_minimum_size = Vector2(64, 40)
			rm_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(13, _large))
			ThemeUtil.style_flat_button(rm_btn, _palette)
			rm_btn.pressed.connect(remove_external_patch_dir.bind(extra_uri))
			actions.add_child(rm_btn)

		_patch_list.add_child(card)


func _toggle_patch(patch_id: String, enabled: bool) -> void:
	if store == null or active_uri.is_empty():
		return
	if not store.set_patch_enabled(active_uri, patch_id, enabled):
		_show_status("无法保存补丁开关状态，请检查存储空间。", true)
		return
	_clear_status()
	_refresh_patches()


func _move_patch(patch_id: String, delta: int, known_ids: PackedStringArray) -> void:
	if store == null or active_uri.is_empty():
		return
	if not store.move_patch_priority(active_uri, patch_id, delta, known_ids):
		_show_status("无法保存补丁优先级排序，请检查存储空间。", true)
		return
	_clear_status()
	_refresh_patches()


func _request_export_dialog() -> void:
	if _picker_active or _sandbox == null:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_show_status("无法打开系统文件选择器，请在支持系统文件应用的设备上导出。", true)
		return
	_picker_active = true
	var default_name := "%s-saves.zip" % (_resolved_game_id if not _resolved_game_id.is_empty() else "urgal")
	if DisplayServer.file_dialog_show("导出存档备份", "", default_name, false,
			DisplayServer.FILE_DIALOG_MODE_SAVE_FILE, PackedStringArray(["*.zip"]), _on_export_selected) != OK:
		_picker_active = false
		_show_status("无法打开保存对话框，请重试。", true)


func _on_export_selected(accepted: bool, paths: PackedStringArray, _index: int) -> void:
	_picker_active = false
	if not accepted or paths.is_empty():
		return
	export_saves_to_path(paths[0])


func export_saves_to_path(dest_path: String) -> Dictionary:
	if _sandbox == null:
		var err := {"ok": false, "error": "当前游戏尚未初始化存档目录。"}
		_show_status(err["error"], true)
		return err
	var res := SaveArchive.export_sandbox(_sandbox, dest_path, {
		"engine_id": _resolved_engine_id,
		"game_id": _resolved_game_id,
		"title": _resolved_title,
	})
	if not bool(res.get("ok", false)):
		_show_status(String(res.get("error", "导出存档失败。")), true)
	else:
		_show_status("已导出 %d 个存档文件（%s）。" % [int(res["file_count"]), _format_bytes(int(res["archive_bytes"]))], false)
	return res


func _request_import_dialog() -> void:
	if _picker_active or _sandbox == null:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_show_status("无法打开系统文件选择器，请在支持系统文件应用的设备上导入。", true)
		return
	_picker_active = true
	if DisplayServer.file_dialog_show("导入存档备份", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(["*.zip"]), _on_import_selected) != OK:
		_picker_active = false
		_show_status("无法打开文件选择对话框，请重试。", true)


func _on_import_selected(accepted: bool, paths: PackedStringArray, _index: int) -> void:
	_picker_active = false
	if not accepted or paths.is_empty():
		return
	import_saves_from_path(paths[0])


func import_saves_from_path(src_path: String) -> Dictionary:
	if _sandbox == null:
		var err := {"ok": false, "error": "当前游戏尚未初始化存档目录。"}
		_show_status(err["error"], true)
		return err
	var res := SaveArchive.import_to_sandbox(_sandbox, src_path, {
		"engine_id": _resolved_engine_id,
		"game_id": _resolved_game_id,
	})
	if not bool(res.get("ok", false)):
		_show_status(String(res.get("error", "导入存档失败。")), true)
	else:
		_refresh_save_summary()
		_show_status("已成功恢复 %d 个存档文件。" % int(res["file_count"]), false)
	return res


func _request_add_patch_dialog() -> void:
	if _picker_active:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_show_status("无法打开系统文件夹选择器。", true)
		return
	_picker_active = true
	if DisplayServer.file_dialog_show("选择外部补丁目录", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, PackedStringArray(), _on_patch_dir_selected) != OK:
		_picker_active = false
		_show_status("无法打开目录选择对话框，请重试。", true)


func _on_patch_dir_selected(accepted: bool, paths: PackedStringArray, _index: int) -> void:
	_picker_active = false
	if not accepted or paths.is_empty():
		return
	add_external_patch_dir(paths[0])


func add_external_patch_dir(dir_uri: String) -> Dictionary:
	if store == null or active_uri.is_empty() or dir_uri.is_empty():
		var fail := {"ok": false, "error": "无效的补丁目录。"}
		_show_status(fail["error"], true)
		return fail
	var mapped := String(read_root.call(dir_uri))
	var check := UrgalPatchCatalog.validate_patch_dir(mapped if not mapped.is_empty() else dir_uri)
	if not bool(check.get("ok", false)):
		var msg := String(check.get("error", "补丁目录校验失败。"))
		_show_status(msg, true)
		return {"ok": false, "error": msg}

	var remembered_here := false
	if grants != null and UrgalResourcePath.is_tree(dir_uri) and (grants.has_method("remember_auxiliary_tree") or grants.has_method("remember_tree")):
		var had_before := bool(grants.has_read_grant(dir_uri))
		var reason := String(grants.remember_auxiliary_tree(dir_uri)) if grants.has_method("remember_auxiliary_tree") else String(grants.remember_tree(dir_uri))
		if not reason.is_empty():
			_show_status(reason, true)
			return {"ok": false, "error": reason}
		remembered_here = not had_before

	if not store.add_extra_patch_dir(active_uri, dir_uri):
		if remembered_here and grants != null and grants.has_method("release_tree"):
			grants.release_tree(dir_uri)
		var msg := "无法保存外部补丁目录配置，请检查存储空间。"
		_show_status(msg, true)
		return {"ok": false, "error": msg}

	_show_status("已添加外部补丁目录。", false)
	_refresh_patches()
	return {"ok": true, "error": ""}


func remove_external_patch_dir(dir_uri: String) -> bool:
	if store == null or active_uri.is_empty() or dir_uri.is_empty():
		return false
	if not store.remove_extra_patch_dir(active_uri, dir_uri):
		_show_status("无法移除外部补丁目录：保存配置失败。", true)
		return false
	if grants != null and UrgalResourcePath.is_tree(dir_uri) and grants.has_method("release_tree") \
			and not store.is_patch_dir_referenced_elsewhere(active_uri, dir_uri):
		if not bool(grants.release_tree(dir_uri)):
			store.add_extra_patch_dir(active_uri, dir_uri)
			_show_status("无法释放补丁目录授权，已保留该条目。", true)
			_refresh_patches()
			return false
	_show_status("已移除外部补丁目录。", false)
	_refresh_patches()
	return true


func _show_status(message: String, is_error: bool) -> void:
	_status_label.text = message
	_status_label.set_meta("is_error", is_error)
	_status_label.add_theme_color_override("font_color", _palette["invalid"] if is_error else _palette["ink"])
	_status_label.show()


func _clear_status() -> void:
	_status_label.text = ""
	_status_label.hide()


func _add_label(item: Label, words: String, px: int, soft: bool) -> void:
	item.text = words
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item.set_meta("pixels", px)
	item.set_meta("soft", soft)
	add_child(item)


func _setup_button(button: Button, words: String, callback: Callable, parent: Control) -> void:
	button.text = words
	button.accessibility_name = words
	button.custom_minimum_size.y = 48
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.set_meta("pixels", 15)
	button.pressed.connect(callback)
	parent.add_child(button)


func _refresh_styles() -> void:
	ThemeUtil.style_button(_export_btn, true, _palette, 16)
	ThemeUtil.style_button(_import_btn, false, _palette, 16)
	ThemeUtil.style_button(_add_patch_btn, false, _palette, 16)
	ThemeUtil.style_button(_back_btn, true, _palette, 18)
	for child: Node in get_children():
		_apply_node_typography(child)


func _apply_node_typography(node: Node) -> void:
	if node is Control and node.has_meta("pixels"):
		var px := ThemeUtil.scale_px(int(node.get_meta("pixels")), _large)
		node.add_theme_font_size_override("font_size", px)
		if node is Label:
			if bool(node.get_meta("status", false)):
				var is_err := bool(node.get_meta("is_error", false))
				node.add_theme_color_override("font_color", _palette["invalid"] if is_err else _palette["ink"])
			else:
				var is_soft := bool(node.get_meta("soft", false))
				node.add_theme_color_override("font_color", _palette["soft"] if is_soft else _palette["ink"])
	for child: Node in node.get_children():
		if child != _patch_list:
			_apply_node_typography(child)


static func _format_bytes(total: int) -> String:
	if total < 1024:
		return "%d B" % total
	if total < 1024 * 1024:
		return "%.1f KB" % (float(total) / 1024.0)
	return "%.2f MB" % (float(total) / (1024.0 * 1024.0))
