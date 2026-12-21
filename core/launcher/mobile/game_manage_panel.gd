extends VBoxContainer

## Per-game management panel: cover art management (local auto-extract, manual
## upload, on-demand 4-source online search with offline WebP caching), one-click
## ZIP save backup/restore, and VFS overlay patch management.

signal closed
signal cover_changed
signal filter_panel_requested(uri: String)

const ThemeUtil := preload("res://core/launcher/mobile/theme_palette.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const SaveArchive := preload("res://addons/urgal_core/save/save_archive.gd")
const CoverCache := preload("res://core/launcher/mobile/cover_cache.gd")
const CoverSearch := preload("res://core/launcher/mobile/cover_search.gd")
const FilterPanel := preload("res://core/launcher/mobile/filter_panel.gd")

const HTTP_TIMEOUT_SEC := 12.0
const SEARCH_BODY_LIMIT_BYTES := 2 * 1024 * 1024 # 2 MiB JSON API limit
const THUMB_BODY_LIMIT_BYTES := 4 * 1024 * 1024 # 4 MiB thumbnail limit
const MAX_CONCURRENT_THUMBS := 2

var store: UrgalMobileLibraryStore
var registry: UrgalEngineRegistry
var grants: Variant
var read_root: Callable = func(tree: String) -> String: return tree
var save_root := "user://urgal_launcher_saves"
var cover_cache_dir := CoverCache.DEFAULT_CACHE_DIR

var active_uri := ""
var _resolved_engine_id := ""
var _resolved_game_id := ""
var _resolved_title := ""
var _sandbox: UrgalSaveSandbox
var _patch_items: Array[Dictionary] = []
var _picker_active := false

var _selected_source := CoverSearch.SOURCE_VNDB
var _raw_search_candidates: Array[Dictionary] = []
var _search_candidates: Array[Dictionary] = []
var _last_search_source := ""
var _search_gen := 0
var _cover_op_gen := 0
var _active_search_http: Array[HTTPRequest] = []
var _active_thumb_http: Array[HTTPRequest] = []
var _thumb_queue: Array[Dictionary] = []
var _cover_download_http: HTTPRequest = null

var _heading := Label.new()
var _subtitle := Label.new()
var _status_label := Label.new()

# Cover section widgets
var _cover_section_title := Label.new()
var _cover_preview := TextureRect.new()
var _cover_summary_label := Label.new()
var _cover_local_btn := Button.new()
var _cover_upload_btn := Button.new()
var _cover_clear_btn := Button.new()
var _cover_query_input := LineEdit.new()
var _source_buttons: Dictionary = {} # source_id -> Button
var _cover_search_btn := Button.new()
var _cover_nsfw_btn := Button.new()
var _cover_search_status := Label.new()
var _cover_results_list := VBoxContainer.new()
var _cover_hint := Label.new()

# Save & patch section widgets
var _save_section_title := Label.new()
var _save_summary_label := Label.new()
var _export_btn := Button.new()
var _import_btn := Button.new()
var _save_hint := Label.new()
var _patch_section_title := Label.new()
var _patch_notice := Label.new()
var _patch_list := VBoxContainer.new()
var _add_patch_btn := Button.new()
var _filter_section_title := Label.new()
var _filter_summary_label := Label.new()
var _filter_btn := Button.new()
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

	# --- Cover Art Section ---
	_add_label(_cover_section_title, "游戏封面（离线缓存）", 19, false)
	var cover_top := HBoxContainer.new()
	cover_top.add_theme_constant_override("separation", 12)
	add_child(cover_top)
	_cover_preview.custom_minimum_size = Vector2(64, 88)
	_cover_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_cover_preview.hide()
	cover_top.add_child(_cover_preview)
	_cover_summary_label.size_flags_horizontal = SIZE_EXPAND_FILL
	_cover_summary_label.size_flags_vertical = SIZE_SHRINK_CENTER
	_cover_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cover_summary_label.set_meta("pixels", 14)
	_cover_summary_label.set_meta("soft", true)
	cover_top.add_child(_cover_summary_label)

	var cover_local_row := HBoxContainer.new()
	cover_local_row.add_theme_constant_override("separation", 8)
	add_child(cover_local_row)
	_setup_button(_cover_local_btn, "提取本地封面", extract_local_cover_now, cover_local_row)
	_setup_button(_cover_upload_btn, "上传自定义", _request_upload_cover_dialog, cover_local_row)
	_setup_button(_cover_clear_btn, "清除", clear_cover_now, cover_local_row)
	_cover_clear_btn.size_flags_horizontal = SIZE_SHRINK_END
	_cover_clear_btn.custom_minimum_size = Vector2(72, 48)

	_cover_query_input.placeholder_text = "输入作品名称进行按需在线搜索"
	_cover_query_input.custom_minimum_size.y = 44
	_cover_query_input.set_meta("pixels", 15)
	add_child(_cover_query_input)

	var source_row := HBoxContainer.new()
	source_row.add_theme_constant_override("separation", 6)
	add_child(source_row)
	for src_id: String in CoverSearch.ALL_SOURCES:
		var btn := Button.new()
		_setup_button(btn, CoverSearch.source_label(src_id), _select_source.bind(src_id), source_row)
		btn.custom_minimum_size.y = 40
		btn.set_meta("pixels", 13)
		_source_buttons[src_id] = btn

	var search_row := HBoxContainer.new()
	search_row.add_theme_constant_override("separation", 8)
	add_child(search_row)
	_setup_button(_cover_search_btn, "在线搜索封面", _start_online_search, search_row)
	_setup_button(_cover_nsfw_btn, "", _toggle_nsfw_filter, search_row)
	_cover_nsfw_btn.custom_minimum_size.y = 48

	_add_label(_cover_search_status, "", 13, true)
	_cover_search_status.hide()
	_cover_results_list.add_theme_constant_override("separation", 8)
	add_child(_cover_results_list)
	_add_label(_cover_hint, "联网搜索仅在您点击搜索时触发，绝不上传本地路径；选定封面会压缩为本地 WebP 缓存。", 13, true)

	# --- Save Backup Section ---
	_add_label(_save_section_title, "存档备份与恢复", 19, false)
	_add_label(_save_summary_label, "", 15, true)
	var save_row := HBoxContainer.new()
	save_row.add_theme_constant_override("separation", 8)
	add_child(save_row)
	_setup_button(_export_btn, "导出存档 (ZIP)", _request_export_dialog, save_row)
	_setup_button(_import_btn, "导入存档 (ZIP)", _request_import_dialog, save_row)
	_add_label(_save_hint, "通过系统文件选择器导出或恢复本机存档，原版游戏目录保持只读。", 13, true)

	# --- Patch Layer Section ---
	_add_label(_patch_section_title, "汉化与补丁层（VFS Overlay）", 19, false)
	_add_label(_patch_notice, "", 14, true)
	_patch_notice.hide()
	_patch_list.add_theme_constant_override("separation", 10)
	add_child(_patch_list)
	_setup_button(_add_patch_btn, "添加外部补丁目录", _request_add_patch_dialog, self)

	# --- Post-Processing Filter & SR Section ---
	_add_label(_filter_section_title, "画面滤镜与超分（GPU 离线）", 19, false)
	_add_label(_filter_summary_label, "", 14, true)
	_setup_button(_filter_btn, "配置画面滤镜与超分", _request_filter_panel, self)

	_setup_button(_back_btn, "返回书架", cancel, self)
	_refresh_styles()


func _exit_tree() -> void:
	_cancel_all_http()


func open_game(uri: String) -> void:
	_cancel_all_http()
	_raw_search_candidates.clear()
	_search_candidates.clear()
	_last_search_source = ""
	_cover_search_status.hide()
	active_uri = uri
	_clear_status()
	_resolve_game_context()
	_cover_query_input.text = CoverSearch.clean_search_query(_resolved_title, active_uri)
	show()
	refresh()


func cancel() -> void:
	if _picker_active:
		return
	_cancel_all_http()
	hide()
	closed.emit()


func apply_appearance(pal: Dictionary, large: bool) -> void:
	_palette = pal
	_large = large
	_refresh_styles()
	if visible and not active_uri.is_empty():
		_rebuild_cover_results()
		_rebuild_patch_list()


func refresh() -> void:
	var entry := store.get_game(active_uri) if store != null else {}
	_resolved_title = String(entry.get("title", _resolved_title))
	if _resolved_title.is_empty():
		_resolved_title = "未命名游戏"
	_heading.text = _resolved_title
	var eng_text := Store.engine_label(_resolved_engine_id)
	_subtitle.text = (eng_text + " · 封面、存档与补丁管理") if not eng_text.is_empty() else "封面、存档与补丁管理"

	_refresh_cover_summary()
	_rebuild_cover_results()
	_refresh_save_summary()
	_refresh_patches()
	_refresh_filter_summary()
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


# ---------------------------------------------------------------------------
# Cover art management (transactional replacement + independent op generation)
# ---------------------------------------------------------------------------

func _begin_cover_op() -> int:
	_cover_op_gen += 1
	if _cover_download_http != null:
		if is_instance_valid(_cover_download_http):
			_cover_download_http.cancel_request()
			_cover_download_http.queue_free()
		_cover_download_http = null
	return _cover_op_gen


func _commit_cover_result(res: Dictionary, source_id: String, success_msg: String) -> Dictionary:
	var prev_path := String(store.get_game(active_uri).get("cover_path", ""))
	var new_path := String(res["path"])
	if not store.set_game_cover(active_uri, new_path, source_id):
		# Roll back ONLY the newly written cache file; previous cover remains untouched.
		if new_path != prev_path:
			CoverCache.remove_cover(new_path, cover_cache_dir)
		_show_status("封面已缓存但无法写入书架配置，已保留原有封面。", true)
		return {"ok": false, "error": "配置保存失败。"}
	# Store committed; safely recycle previous cover file if replaced & unreferenced.
	if not prev_path.is_empty() and prev_path != new_path and not store.is_cover_referenced_elsewhere(active_uri, prev_path):
		CoverCache.remove_cover(prev_path, cover_cache_dir)
	_refresh_cover_summary()
	_show_status(success_msg, false)
	cover_changed.emit()
	return res


func _refresh_cover_summary() -> void:
	var entry := store.get_game(active_uri) if store != null else {}
	var cover_path := String(entry.get("cover_path", ""))
	var cover_source := String(entry.get("cover_source", ""))
	var tex := CoverCache.load_cover_texture(cover_path) if not cover_path.is_empty() else null
	if tex != null:
		_cover_preview.texture = tex
		_cover_preview.show()
		var src_name := CoverSearch.source_label(cover_source) if not cover_source.is_empty() else "本地缓存"
		_cover_summary_label.text = "已缓存离线封面（来源：%s，%dx%d）。" % [src_name, tex.get_width(), tex.get_height()]
		_cover_clear_btn.disabled = false
	else:
		_cover_preview.texture = null
		_cover_preview.hide()
		_cover_summary_label.text = "尚未设置封面。可优先从游戏目录自动提取，或手动上传、按需在线搜索。"
		_cover_clear_btn.disabled = cover_path.is_empty()


func extract_local_cover_now() -> Dictionary:
	_begin_cover_op()
	if store == null or active_uri.is_empty():
		var fail := {"ok": false, "error": "游戏条目无效。"}
		_show_status(fail["error"], true)
		return fail
	var mapped_root := String(read_root.call(active_uri))
	var res := CoverCache.extract_local_cover(active_uri, mapped_root, cover_cache_dir)
	if not bool(res.get("ok", false)):
		_show_status(String(res.get("error", "未找到可用本地封面。")), true)
		return res
	return _commit_cover_result(
		res,
		"local",
		"已从游戏目录提取封面（%s）并缓存为离线 WebP。" % String(res.get("matched_file", ""))
	)


func _request_upload_cover_dialog() -> void:
	if _picker_active:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_show_status("无法打开系统文件选择器，请在支持系统文件应用的设备上上传封面。", true)
		return
	_picker_active = true
	if DisplayServer.file_dialog_show("选择自定义封面图片", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
			PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.bmp, *.ico ; 封面图片"]),
			_on_upload_cover_selected) != OK:
		_picker_active = false
		_show_status("无法打开图片选择对话框，请重试。", true)


func _on_upload_cover_selected(accepted: bool, paths: PackedStringArray, _index: int) -> void:
	_picker_active = false
	if not accepted or paths.is_empty():
		return
	import_cover_from_path(paths[0])


func import_cover_from_path(src_path: String) -> Dictionary:
	_begin_cover_op()
	if store == null or active_uri.is_empty():
		var fail := {"ok": false, "error": "游戏条目无效。"}
		_show_status(fail["error"], true)
		return fail
	var res := CoverCache.import_cover_file(active_uri, src_path, cover_cache_dir)
	if not bool(res.get("ok", false)):
		_show_status(String(res.get("error", "导入自定义封面失败。")), true)
		return res
	return _commit_cover_result(res, "upload", "已导入自定义封面并压缩为离线 WebP 缓存。")


func apply_downloaded_cover_bytes(bytes: PackedByteArray, source_id: String, hint := "") -> Dictionary:
	var op_gen := _begin_cover_op()
	return complete_cover_download(op_gen, active_uri, bytes, source_id, hint)


func complete_cover_download(
	op_gen: int,
	target_uri: String,
	bytes: PackedByteArray,
	source_id: String,
	hint := ""
) -> Dictionary:
	if op_gen != _cover_op_gen or target_uri != active_uri:
		return {"ok": false, "stale": true, "error": "封面下载已过期，已忽略。"}
	if store == null or active_uri.is_empty():
		var fail := {"ok": false, "error": "游戏条目无效。"}
		_show_status(fail["error"], true)
		return fail
	var res := CoverCache.import_cover_bytes(active_uri, bytes, hint, cover_cache_dir)
	if not bool(res.get("ok", false)):
		_show_status(String(res.get("error", "封面图片解码失败。")), true)
		return res
	return _commit_cover_result(
		res,
		source_id,
		"已保存来自 %s 的离线封面。" % CoverSearch.source_label(source_id)
	)


func clear_cover_now() -> bool:
	_begin_cover_op()
	if store == null or active_uri.is_empty():
		return false
	var entry := store.get_game(active_uri)
	var old_path := String(entry.get("cover_path", ""))
	if not store.clear_game_cover(active_uri):
		_show_status("无法清除封面配置，请检查存储空间。", true)
		return false
	if not old_path.is_empty() and not store.is_cover_referenced_elsewhere(active_uri, old_path):
		CoverCache.remove_cover(old_path, cover_cache_dir)
	_refresh_cover_summary()
	_show_status("已清除封面并删除本地缓存。", false)
	cover_changed.emit()
	return true


func _select_source(source_id: String) -> void:
	_selected_source = source_id
	_refresh_styles()


func _toggle_nsfw_filter() -> void:
	if store == null:
		return
	if not store.set_cover_nsfw_filter(not store.cover_nsfw_filter):
		_show_status("无法保存敏感封面过滤设置。", true)
		return
	# Cancel any in-flight search using the previous filter setting and re-filter immediately.
	_cancel_search_http()
	_refresh_styles()
	if not _raw_search_candidates.is_empty():
		_apply_current_nsfw_filter(-1)


func _apply_current_nsfw_filter(fetch_thumbs_gen: int) -> void:
	var nsfw_on := true if store == null else store.cover_nsfw_filter
	var filtered := CoverSearch.filter_candidates(_raw_search_candidates, nsfw_on)
	var visible_items: Array[Dictionary] = filtered["items"]
	var hidden_count := int(filtered["filtered_nsfw"])
	var src_label := CoverSearch.source_label(_last_search_source) if not _last_search_source.is_empty() else "搜索结果"
	if visible_items.is_empty():
		if hidden_count > 0:
			_cover_search_status.text = "%s 返回的 %d 项结果均被敏感过滤隐藏，可关闭敏感过滤后重试。" % [src_label, hidden_count]
		else:
			_cover_search_status.text = "%s 未找到匹配封面，可尝试精简关键词或切换数据源。" % src_label
	else:
		var suffix := "（已过滤 %d 项敏感结果）" % hidden_count if hidden_count > 0 else ""
		_cover_search_status.text = "%s 找到 %d 个候选封面%s：" % [src_label, visible_items.size(), suffix]
	_cover_search_status.show()
	_search_candidates = visible_items
	_rebuild_cover_results(fetch_thumbs_gen)


func _cancel_search_http() -> void:
	_search_gen += 1
	_thumb_queue.clear()
	for req: HTTPRequest in _active_search_http:
		if is_instance_valid(req):
			req.cancel_request()
			req.queue_free()
	_active_search_http.clear()
	for req: HTTPRequest in _active_thumb_http:
		if is_instance_valid(req):
			req.cancel_request()
			req.queue_free()
	_active_thumb_http.clear()


func _cancel_all_http() -> void:
	_cancel_search_http()
	_begin_cover_op()


func has_active_http() -> bool:
	return not _active_search_http.is_empty() or not _active_thumb_http.is_empty() or _cover_download_http != null


func _spawn_http(body_limit: int) -> HTTPRequest:
	var req := HTTPRequest.new()
	req.timeout = HTTP_TIMEOUT_SEC
	req.max_redirects = 4
	req.body_size_limit = body_limit
	add_child(req)
	return req


func _release_search_http(req: HTTPRequest) -> void:
	_active_search_http.erase(req)
	if is_instance_valid(req):
		req.queue_free()


func _start_online_search() -> void:
	var query := _cover_query_input.text.strip_edges()
	if query.is_empty():
		query = CoverSearch.clean_search_query(_resolved_title, active_uri)
		_cover_query_input.text = query
	if query.is_empty():
		_show_status("请先输入作品名称再搜索。", true)
		return

	_cancel_search_http()
	var gen := _search_gen
	_raw_search_candidates.clear()
	_search_candidates.clear()
	_last_search_source = _selected_source
	_rebuild_cover_results()

	var opts := {
		"nsfw_filter": true if store == null else store.cover_nsfw_filter,
		"steamgriddb_api_key": "" if store == null else store.steamgriddb_api_key,
	}
	var spec := CoverSearch.build_request(_selected_source, query, opts)
	if not bool(spec.get("ok", false)):
		_cover_search_status.text = String(spec.get("error", "无法构建搜索请求。"))
		_cover_search_status.show()
		return

	_cover_search_status.text = "正在从 %s 搜索「%s」…" % [CoverSearch.source_label(_selected_source), query]
	_cover_search_status.show()

	var req := _spawn_http(SEARCH_BODY_LIMIT_BYTES)
	_active_search_http.append(req)
	var source_id := _selected_source
	req.request_completed.connect(func(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		_release_search_http(req)
		if gen != _search_gen:
			return
		if result != HTTPRequest.RESULT_SUCCESS:
			_cover_search_status.text = "%s 网络请求失败（错误码 %d），请检查网络连接。" % [CoverSearch.source_label(source_id), result]
			_cover_search_status.show()
			return
		var text := body.get_string_from_utf8()
		if source_id == CoverSearch.SOURCE_STEAMGRIDDB:
			var ac := CoverSearch.parse_steamgriddb_autocomplete(response_code, text)
			if not bool(ac.get("ok", false)):
				_cover_search_status.text = String(ac.get("error", "SteamGridDB 搜索失败。"))
				_cover_search_status.show()
				return
			var games_arr: Array = ac.get("games", [])
			if games_arr.is_empty():
				_cover_search_status.text = "SteamGridDB 未找到匹配作品。"
				_cover_search_status.show()
				return
			var top_game: Dictionary = games_arr[0]
			_fetch_steamgriddb_grids(int(top_game["id"]), String(top_game["name"]), opts, gen)
			return
		var parsed := CoverSearch.parse_response(source_id, response_code, text, opts)
		_present_search_result(source_id, parsed, gen)
	)
	var err := req.request(String(spec["url"]), spec["headers"], int(spec["method"]), String(spec["body"]))
	if err != OK:
		_release_search_http(req)
		_cover_search_status.text = "无法发起网络请求（错误码 %d）。" % err
		_cover_search_status.show()


func _fetch_steamgriddb_grids(game_id: int, game_name: String, opts: Dictionary, gen: int) -> void:
	var spec := CoverSearch.build_steamgriddb_grids_request(game_id, opts)
	if not bool(spec.get("ok", false)):
		_cover_search_status.text = String(spec.get("error", "无法获取 SteamGridDB 封面列表。"))
		_cover_search_status.show()
		return
	var req := _spawn_http(SEARCH_BODY_LIMIT_BYTES)
	_active_search_http.append(req)
	req.request_completed.connect(func(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		_release_search_http(req)
		if gen != _search_gen:
			return
		if result != HTTPRequest.RESULT_SUCCESS:
			_cover_search_status.text = "SteamGridDB 封面拉取失败（错误码 %d）。" % result
			_cover_search_status.show()
			return
		var parse_opts := opts.duplicate()
		parse_opts["game_name"] = game_name
		var parsed := CoverSearch.parse_response(CoverSearch.SOURCE_STEAMGRIDDB, response_code, body.get_string_from_utf8(), parse_opts)
		_present_search_result(CoverSearch.SOURCE_STEAMGRIDDB, parsed, gen)
	)
	var err := req.request(String(spec["url"]), spec["headers"], int(spec["method"]), "")
	if err != OK:
		_release_search_http(req)
		_cover_search_status.text = "无法发起 SteamGridDB 封面请求（错误码 %d）。" % err
		_cover_search_status.show()


func _present_search_result(source_id: String, parsed: Dictionary, gen: int) -> void:
	if not bool(parsed.get("ok", false)):
		_cover_search_status.text = String(parsed.get("error", "搜索失败。"))
		_cover_search_status.show()
		return
	var raw_var: Variant = parsed.get("raw_items", parsed.get("items", []))
	var raw_items: Array[Dictionary] = []
	if raw_var is Array:
		for it: Variant in raw_var:
			if it is Dictionary:
				raw_items.append(it as Dictionary)
	_last_search_source = source_id
	_raw_search_candidates = raw_items
	_apply_current_nsfw_filter(gen)


func render_search_candidates(items: Array[Dictionary], fetch_thumbs_gen := -1) -> void:
	_raw_search_candidates = items.duplicate(true)
	_apply_current_nsfw_filter(fetch_thumbs_gen)


func _rebuild_cover_results(fetch_thumbs_gen := -1) -> void:
	for child: Node in _cover_results_list.get_children():
		child.queue_free()
	if _search_candidates.is_empty():
		return

	for i in mini(_search_candidates.size(), 8):
		var item: Dictionary = _search_candidates[i]
		var is_nsfw := bool(item.get("nsfw", false))
		var card := PanelContainer.new()
		ThemeUtil.style_card(card, _palette, 12, 10, false)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		card.add_child(row)

		var thumb := TextureRect.new()
		thumb.custom_minimum_size = Vector2(48, 66)
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		if is_nsfw:
			thumb.modulate = Color(0.35, 0.35, 0.35, 0.55)
		row.add_child(thumb)

		var col := VBoxContainer.new()
		col.size_flags_horizontal = SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 4)
		row.add_child(col)

		var title_lbl := Label.new()
		var prefix := "[敏感] " if is_nsfw else ""
		title_lbl.text = prefix + String(item.get("title", "未命名"))
		title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		title_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(14, _large))
		title_lbl.add_theme_color_override("font_color", _palette["ink"])
		col.add_child(title_lbl)

		var sub_parts := PackedStringArray([String(item.get("source_label", ""))])
		var sub := String(item.get("subtitle", ""))
		if not sub.is_empty():
			sub_parts.append(sub)
		var sub_lbl := Label.new()
		sub_lbl.text = " · ".join(sub_parts)
		sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub_lbl.add_theme_font_size_override("font_size", ThemeUtil.scale_px(12, _large))
		sub_lbl.add_theme_color_override("font_color", _palette["soft"])
		col.add_child(sub_lbl)

		var pick_btn := Button.new()
		pick_btn.text = "设为封面"
		pick_btn.custom_minimum_size = Vector2(82, 40)
		pick_btn.size_flags_vertical = SIZE_SHRINK_CENTER
		pick_btn.add_theme_font_size_override("font_size", ThemeUtil.scale_px(13, _large))
		ThemeUtil.style_button(pick_btn, true, _palette, 12)
		pick_btn.pressed.connect(_download_and_apply_cover.bind(item))
		row.add_child(pick_btn)

		_cover_results_list.add_child(card)

		if fetch_thumbs_gen == _search_gen and fetch_thumbs_gen > 0:
			var thumb_url := String(item.get("thumb_url", ""))
			if not thumb_url.is_empty():
				_enqueue_thumbnail(thumb_url, thumb, fetch_thumbs_gen)


func _enqueue_thumbnail(url: String, target: TextureRect, gen: int) -> void:
	_thumb_queue.append({"url": url, "target": target, "gen": gen})
	_pump_thumb_queue()


func _pump_thumb_queue() -> void:
	while _active_thumb_http.size() < MAX_CONCURRENT_THUMBS and not _thumb_queue.is_empty():
		var job: Dictionary = _thumb_queue.pop_front()
		var gen := int(job["gen"])
		var target: Variant = job["target"]
		if gen != _search_gen or not is_instance_valid(target):
			continue
		var url := String(job["url"])
		var req := _spawn_http(THUMB_BODY_LIMIT_BYTES)
		_active_thumb_http.append(req)
		req.request_completed.connect(func(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
			_active_thumb_http.erase(req)
			if is_instance_valid(req):
				req.queue_free()
			if gen == _search_gen and is_instance_valid(target) and result == HTTPRequest.RESULT_SUCCESS \
					and response_code >= 200 and response_code < 300:
				var img := CoverCache.decode_image_bytes(body, url.get_file())
				if img != null and not img.is_empty() and img.get_width() * img.get_height() <= CoverCache.MAX_DECODED_PIXELS:
					(target as TextureRect).texture = ImageTexture.create_from_image(img)
			_pump_thumb_queue()
		)
		if req.request(url, PackedStringArray(["User-Agent: " + CoverSearch.USER_AGENT])) != OK:
			_active_thumb_http.erase(req)
			req.queue_free()


func _download_and_apply_cover(item: Dictionary) -> void:
	var image_url := String(item.get("image_url", ""))
	var source_id := String(item.get("source", ""))
	if image_url.is_empty():
		_show_status("该候选条目没有可用的图片链接。", true)
		return
	var op_gen := _begin_cover_op()
	var target_uri := active_uri
	_show_status("正在下载封面并写入本地离线缓存…", false)
	var req := _spawn_http(CoverCache.MAX_INPUT_BYTES)
	_cover_download_http = req
	req.request_completed.connect(func(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		if _cover_download_http == req:
			_cover_download_http = null
		if is_instance_valid(req):
			req.queue_free()
		if op_gen != _cover_op_gen or target_uri != active_uri:
			return
		if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300:
			var reason := "图片超过 16 MB 限制" if result == HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED else "HTTP %d" % response_code
			_show_status("下载封面失败（%s），请重试或更换候选。" % reason, true)
			return
		complete_cover_download(op_gen, target_uri, body, source_id, image_url.get_file())
	)
	if req.request(image_url, PackedStringArray(["User-Agent: " + CoverSearch.USER_AGENT])) != OK:
		if _cover_download_http == req:
			_cover_download_http = null
		req.queue_free()
		_show_status("无法发起封面下载请求。", true)


# ---------------------------------------------------------------------------
# Save backup & patch management
# ---------------------------------------------------------------------------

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
	var nsfw_on := true if store == null else store.cover_nsfw_filter
	_cover_nsfw_btn.text = "敏感过滤：开" if nsfw_on else "敏感过滤：关"
	_cover_nsfw_btn.accessibility_name = _cover_nsfw_btn.text

	ThemeUtil.style_button(_cover_local_btn, false, _palette, 14)
	ThemeUtil.style_button(_cover_upload_btn, false, _palette, 14)
	ThemeUtil.style_flat_button(_cover_clear_btn, _palette)
	for src_id: String in _source_buttons.keys():
		var btn: Button = _source_buttons[src_id]
		ThemeUtil.style_button(btn, src_id == _selected_source, _palette, 12)
	ThemeUtil.style_button(_cover_search_btn, true, _palette, 14)
	ThemeUtil.style_button(_cover_nsfw_btn, nsfw_on, _palette, 14)

	ThemeUtil.style_button(_export_btn, true, _palette, 16)
	ThemeUtil.style_button(_import_btn, false, _palette, 16)
	ThemeUtil.style_button(_add_patch_btn, false, _palette, 16)
	ThemeUtil.style_button(_filter_btn, false, _palette, 16)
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
		if child != _patch_list and child != _cover_results_list:
			_apply_node_typography(child)


static func _format_bytes(total: int) -> String:
	if total < 1024:
		return "%d B" % total
	if total < 1024 * 1024:
		return "%.1f KB" % (float(total) / 1024.0)
	return "%.2f MB" % (float(total) / (1024.0 * 1024.0))

func _refresh_filter_summary() -> void:
	if store == null or active_uri.is_empty():
		_filter_summary_label.text = "当前：原版直通（零开销）"
		return
	_filter_summary_label.text = "当前：" + FilterPanel.summarize_config(store.get_filter_config(active_uri))


func _request_filter_panel() -> void:
	if not active_uri.is_empty():
		filter_panel_requested.emit(active_uri)
