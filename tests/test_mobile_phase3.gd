extends SceneTree

## Asset-free Phase 3 tests: local cover extraction & WebP offline cache,
## heuristic query cleaning, 4-source online cover search request/response
## contracts (including real nullable fields), transactional cover replacement,
## out-of-order async download protection, immediate NSFW filter toggle,
## HTTP memory/size limits, and automatic local cover extraction on launch.

const Store := preload("res://core/launcher/mobile/library_store.gd")
const CoverCache := preload("res://core/launcher/mobile/cover_cache.gd")
const CoverSearch := preload("res://core/launcher/mobile/cover_search.gd")
const Library := preload("res://core/launcher/mobile/library.gd")
const SettingsPanel := preload("res://core/launcher/mobile/settings_panel.gd")
const ManagePanel := preload("res://core/launcher/mobile/game_manage_panel.gd")

var _failures := 0
var _checks := 0


class FakeGrants extends RefCounted:
	var selected := ""
	var granted := {}
	var fail_release := false

	func selected_root() -> String:
		return selected

	func has_read_grant(uri: String) -> bool:
		return granted.has(uri)

	func persisted_read_grants() -> Dictionary:
		return granted.duplicate()

	func release_tree(uri: String) -> bool:
		return release_game_tree(uri, false, PackedStringArray(granted.keys()))


	func release_game_tree(uri: String, retain_permission: bool, fallback: PackedStringArray) -> bool:
		if fail_release:
			return false
		if not retain_permission:
			granted.erase(uri)
		if selected == uri:
			selected = fallback[0] if not fallback.is_empty() else ""
		return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("FAIL: " + msg)
		print("FAIL: " + msg)


func _make_image_png(w: int, h: int, color := Color(0.2, 0.5, 0.7, 1.0)) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img.save_png_to_buffer()


func _make_image_bmp(w: int, h: int) -> PackedByteArray:
	var row_stride := ((w * 3 + 3) / 4) * 4
	var img_size := row_stride * h
	var file_size := 54 + img_size
	var buf := PackedByteArray()
	buf.resize(file_size)
	buf.fill(0)
	buf[0] = 0x42
	buf[1] = 0x4D
	buf.encode_u32(2, file_size)
	buf.encode_u32(10, 54)
	buf.encode_u32(14, 40)
	buf.encode_s32(18, w)
	buf.encode_s32(22, h)
	buf.encode_u16(26, 1)
	buf.encode_u16(28, 24)
	buf.encode_u32(34, img_size)
	for y in h:
		for x in w:
			var off := 54 + y * row_stride + x * 3
			buf[off] = 0x40
			buf[off + 1] = 0x80
			buf[off + 2] = 0xC0
	return buf


func _make_png_ico(w: int, h: int) -> PackedByteArray:
	var png := _make_image_png(w, h, Color(0.8, 0.3, 0.2, 1.0))
	var ico := PackedByteArray()
	ico.resize(22 + png.size())
	ico.fill(0)
	ico[0] = 0x00
	ico[1] = 0x00
	ico[2] = 0x01
	ico[3] = 0x00
	ico[4] = 0x01
	ico[5] = 0x00
	ico[6] = w if w < 256 else 0
	ico[7] = h if h < 256 else 0
	ico.encode_u32(14, png.size())
	ico.encode_u32(18, 22)
	for i in png.size():
		ico[22 + i] = png[i]
	return ico


func _write_bytes(path: String, data: PackedByteArray) -> void:
	var global_p := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(global_p.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null)
	f.store_buffer(data)
	f.close()


func _count_files(dir_path: String) -> int:
	var d := DirAccess.open(dir_path)
	if d == null:
		return 0
	var count := 0
	d.list_dir_begin()
	while true:
		var n := d.get_next()
		if n.is_empty():
			break
		if not d.current_is_dir() and not n.begins_with("."):
			count += 1
	d.list_dir_end()
	return count


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var tmp_base := "user://test_phase3_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_base))

	_test_heuristic_query_cleaning()
	_test_cover_cache_local_and_normalization(tmp_base)
	_test_online_search_builders_and_parsers()
	_test_store_persistence_and_rollback(tmp_base)
	await _test_ui_integration_and_regressions(tmp_base)
	await _test_shelf_reuse(tmp_base)
	await _test_cover_row_ownership(tmp_base)

	if _failures == 0:
		print("PASS mobile_phase3: %d checks" % _checks)
		quit(0)
	else:
		print("FAIL mobile_phase3: %d/%d failed" % [_failures, _checks])
		quit(1)


func _test_heuristic_query_cleaning() -> void:
	_check(
		CoverSearch.clean_search_query("Summer Pockets [v1.02] (汉化版)", "/storage/ignored") == "Summer Pockets",
		"clean_search_query should prioritize engine title and strip bracketed tags"
	)
	_check(
		CoverSearch.clean_search_query("【硬盘版】Symphonic_Rain_CHS_Ver.1.2", "") == "Symphonic Rain",
		"clean_search_query should strip CJK brackets, version/region tokens, and underscores"
	)
	_check(
		CoverSearch.clean_search_query("", "content://com.android.externalstorage.documents/tree/primary%3AGames%2FClannad%20%5BSteam%5D") == "Clannad",
		"clean_search_query should fall back to decoded SAF folder basename"
	)
	_check(
		CoverSearch.clean_search_query("未命名游戏", "/mnt/sdcard/VN/White_Album_2_HD/") == "White Album 2",
		"clean_search_query should fall back to folder name when engine title is placeholder"
	)


func _test_cover_cache_local_and_normalization(tmp_base: String) -> void:
	var cache_dir := tmp_base + "/covers"
	var game_a := tmp_base + "/game_a"
	var game_b := tmp_base + "/game_b"
	var game_ico := tmp_base + "/game_ico"
	var uri_a := "content://tree/game_a"
	var uri_b := "content://tree/game_b"
	var uri_ico := "content://tree/game_ico"

	_write_bytes(game_a + "/Start.bmp", _make_image_bmp(64, 64))
	_write_bytes(game_a + "/cover.png", _make_image_png(1024, 512))
	var res_a := CoverCache.extract_local_cover(uri_a, game_a, cache_dir)
	_check(bool(res_a.get("ok", false)), "extract_local_cover should succeed for game_a")
	_check(String(res_a.get("matched_file", "")).to_lower() == "cover.png", "cover.png must take priority over Start.bmp")
	_check(int(res_a.get("width", 0)) == 512 and int(res_a.get("height", 0)) == 256, "oversized cover must preserve aspect ratio at max 512px")
	var saved_bytes := FileAccess.get_file_as_bytes(String(res_a["path"]))
	_check(
		saved_bytes.size() >= 12 and saved_bytes[0] == 0x52 and saved_bytes[8] == 0x57 and saved_bytes[11] == 0x50,
		"cached cover must be valid WebP (RIFF....WEBP)"
	)
	var tex_a := CoverCache.load_cover_texture(String(res_a["path"]))
	_check(tex_a != null and tex_a.get_width() == 512 and tex_a.get_height() == 256, "cached WebP cover must load back as ImageTexture")

	# Two saves for the same URI produce distinct paths (transactional safety)
	var res_a2 := CoverCache.extract_local_cover(uri_a, game_a, cache_dir)
	_check(bool(res_a2.get("ok", false)) and String(res_a2["path"]) != String(res_a["path"]), "consecutive cover writes must use distinct unique cache paths")

	_write_bytes(game_b + "/START.BMP", _make_image_bmp(120, 90))
	var res_b := CoverCache.extract_local_cover(uri_b, game_b, cache_dir)
	_check(bool(res_b.get("ok", false)) and String(res_b.get("matched_file", "")) == "START.BMP", "extract_local_cover should fall back to START.BMP")

	_write_bytes(game_ico + "/icon.ico", _make_png_ico(64, 64))
	var res_ico := CoverCache.extract_local_cover(uri_ico, game_ico, cache_dir)
	_check(bool(res_ico.get("ok", false)), "extract_local_cover should decode PNG-embedded icon.ico")

	# Reject tiny image, huge pixel image (>16MP), & corrupt bytes
	var tiny_res := CoverCache.import_cover_bytes(uri_a, _make_image_png(8, 8), "tiny.png", cache_dir)
	_check(not bool(tiny_res.get("ok", true)), "import_cover_bytes must reject tiny <24px images")
	var huge_img := Image.create(4097, 4097, false, Image.FORMAT_L8)
	var huge_res := CoverCache.save_normalized_cover(uri_a, huge_img, cache_dir)
	_check(not bool(huge_res.get("ok", true)), "save_normalized_cover must reject >16MP decoded images")
	var bad_res := CoverCache.import_cover_bytes(uri_a, "not an image".to_utf8_buffer(), "bad.png", cache_dir)
	_check(not bool(bad_res.get("ok", true)), "import_cover_bytes must reject corrupt image data")

	# Safe deletion guardrail
	var outside_file := tmp_base + "/do_not_delete.txt"
	_write_bytes(outside_file, "keep".to_utf8_buffer())
	_check(not CoverCache.remove_cover(outside_file, cache_dir), "remove_cover must refuse deleting files outside cache_dir")
	_check(FileAccess.file_exists(outside_file), "outside file must still exist after rejected remove_cover")
	_check(CoverCache.remove_cover(String(res_b["path"]), cache_dir), "remove_cover should delete cached file inside cache_dir")
	_check(not FileAccess.file_exists(String(res_b["path"])), "deleted cached cover must no longer exist")


func _test_online_search_builders_and_parsers() -> void:
	# 1. VNDB — including real nullable fields (alttitle: null, thumbnail: null, sexual/violence: null)
	var vndb_req := CoverSearch.build_request(CoverSearch.SOURCE_VNDB, "Clannad", {"nsfw_filter": true})
	_check(bool(vndb_req.get("ok", false)) and String(vndb_req["url"]) == CoverSearch.VNDB_ENDPOINT, "VNDB request should target Kana v2 endpoint")
	_check(int(vndb_req["method"]) == HTTPClient.METHOD_POST, "VNDB request must use POST")
	var vndb_json := JSON.stringify({
		"results": [
			{"id": "v4", "title": "CLANNAD", "alttitle": null, "image": {"url": "https://t.vndb.org/cv/1.jpg", "thumbnail": null, "sexual": null, "violence": null}},
			{"id": "v99", "title": "Adult Title", "alttitle": "成人", "image": {"url": "https://t.vndb.org/cv/99.jpg", "thumbnail": "https://t.vndb.org/cv.t/99.jpg", "sexual": 1.5, "violence": 0.0}},
		]
	})
	var vndb_sfw := CoverSearch.parse_response(CoverSearch.SOURCE_VNDB, 200, vndb_json, {"nsfw_filter": true})
	_check(bool(vndb_sfw["ok"]) and (vndb_sfw["items"] as Array).size() == 1 and int(vndb_sfw["filtered_nsfw"]) == 1, "VNDB parser must handle alttitle=null and filter NSFW")
	_check(String((vndb_sfw["items"] as Array)[0]["title"]) == "CLANNAD" and String((vndb_sfw["items"] as Array)[0]["thumb_url"]) == "https://t.vndb.org/cv/1.jpg", "VNDB null alttitle/thumbnail must fall back cleanly to title/url")
	var vndb_all := CoverSearch.parse_response(CoverSearch.SOURCE_VNDB, 200, vndb_json, {"nsfw_filter": false})
	_check(bool(vndb_all["ok"]) and (vndb_all["items"] as Array).size() == 2 and bool((vndb_all["items"] as Array)[1]["nsfw"]), "VNDB parser must keep and tag NSFW when nsfw_filter=false")

	# 2. Bangumi — including nullable name_cn
	var bgm_req := CoverSearch.build_request(CoverSearch.SOURCE_BANGUMI, "交响乐之雨", {"nsfw_filter": true})
	_check(bool(bgm_req["ok"]) and String(bgm_req["url"]).begins_with("https://api.bgm.tv/v0/search/subjects"), "Bangumi request should target v0 search endpoint")
	var bgm_body: Dictionary = JSON.parse_string(String(bgm_req["body"]))
	_check((bgm_body["filter"]["type"] as Array).size() == 1 and int((bgm_body["filter"]["type"] as Array)[0]) == 4 and bgm_body["filter"]["nsfw"] == false, "Bangumi request must filter type=[4] and nsfw=false when enabled")
	var bgm_json := JSON.stringify({
		"data": [
			{"id": 123, "name": "シンフォニック=レイン", "name_cn": "交响乐之雨", "nsfw": false, "images": {"large": "https://lain.bgm.tv/pic/cover/l/1.jpg", "common": "https://lain.bgm.tv/pic/cover/c/1.jpg"}},
			{"id": 124, "name": "Fallback Name", "name_cn": null, "nsfw": false, "images": {"large": "https://lain.bgm.tv/pic/cover/l/3.jpg", "common": null}},
			{"id": 456, "name": "NSFW Game", "name_cn": null, "nsfw": true, "images": {"large": "https://lain.bgm.tv/pic/cover/l/2.jpg", "common": "https://lain.bgm.tv/pic/cover/c/2.jpg"}},
		]
	})
	var bgm_parsed := CoverSearch.parse_response(CoverSearch.SOURCE_BANGUMI, 200, bgm_json, {"nsfw_filter": true})
	_check(bool(bgm_parsed["ok"]) and (bgm_parsed["items"] as Array).size() == 2 and String((bgm_parsed["items"] as Array)[0]["title"]) == "交响乐之雨" and String((bgm_parsed["items"] as Array)[1]["title"]) == "Fallback Name", "Bangumi parser must prefer name_cn, tolerate null fields, and filter NSFW")

	# 3. NextMoe — real API contract: include=titles, nsfw=false|true, localized objects {"value": "..."}
	var nm_req_sfw := CoverSearch.build_request(CoverSearch.SOURCE_NEXTMOE, "Clannad", {"nsfw_filter": true})
	_check(bool(nm_req_sfw["ok"]) and String(nm_req_sfw["url"]).contains("include=titles") and String(nm_req_sfw["url"]).contains("nsfw=false"), "NextMoe SFW request must include include=titles&nsfw=false")
	var nm_req_nsfw := CoverSearch.build_request(CoverSearch.SOURCE_NEXTMOE, "Rance", {"nsfw_filter": false})
	_check(bool(nm_req_nsfw["ok"]) and String(nm_req_nsfw["url"]).contains("include=titles") and String(nm_req_nsfw["url"]).contains("nsfw=true"), "NextMoe unfiltered request must pass nsfw=true")
	var nm_json := JSON.stringify({
		"object": "list",
		"items": [
			{"id": "86", "display_name": "クラナド", "latin": null, "localized": {"zh-Hans": {"value": "CLANNAD | 克兰纳德", "is_machine": false}}, "content_rating": "all_ages", "content_limit": "sfw", "cover": {"url": "https://image.example/clannad.webp", "sexual": null, "violence": null}},
			{"id": "569", "display_name": "Rance X", "latin": null, "localized": {"zh-Hans": {"value": "兰斯10 决战", "is_machine": false}}, "content_rating": "r18", "content_limit": "sfw", "cover": {"url": "https://image.example/r18.webp", "sexual": null, "violence": null}},
		]
	})
	var nm_parsed := CoverSearch.parse_response(CoverSearch.SOURCE_NEXTMOE, 200, nm_json, {"nsfw_filter": true})
	_check(bool(nm_parsed["ok"]) and (nm_parsed["items"] as Array).size() == 1 and String((nm_parsed["items"] as Array)[0]["title"]) == "CLANNAD | 克兰纳德", "NextMoe parser must read localized['zh-Hans']['value'] and filter content_rating=r18")

	# 4. SteamGridDB — portrait dimensions=600x900
	var sgdb_no_key := CoverSearch.build_request(CoverSearch.SOURCE_STEAMGRIDDB, "Clannad", {"steamgriddb_api_key": ""})
	_check(not bool(sgdb_no_key["ok"]), "SteamGridDB must require user-supplied API key")
	var sgdb_req := CoverSearch.build_request(CoverSearch.SOURCE_STEAMGRIDDB, "Clannad", {"steamgriddb_api_key": "test_key_123"})
	_check(bool(sgdb_req["ok"]) and (sgdb_req["headers"] as PackedStringArray).has("Authorization: Bearer test_key_123"), "SteamGridDB request must include Bearer token header")
	var sgdb_ac := CoverSearch.parse_steamgriddb_autocomplete(200, JSON.stringify({"success": true, "data": [{"id": 555, "name": "CLANNAD"}]}))
	_check(bool(sgdb_ac["ok"]) and (sgdb_ac["games"] as Array).size() == 1 and int((sgdb_ac["games"] as Array)[0]["id"]) == 555, "SteamGridDB autocomplete parser should extract game ID")
	var sgdb_grid_req := CoverSearch.build_steamgriddb_grids_request(555, {"steamgriddb_api_key": "test_key_123", "nsfw_filter": true})
	_check(bool(sgdb_grid_req["ok"]) and String(sgdb_grid_req["url"]).contains("dimensions=600x900") and String(sgdb_grid_req["url"]).contains("nsfw=false"), "SteamGridDB grids request must request portrait dimensions=600x900 and nsfw=false")
	var sgdb_grids := CoverSearch.parse_response(CoverSearch.SOURCE_STEAMGRIDDB, 200, JSON.stringify({
		"success": true,
		"data": [
			{"id": 1001, "url": "https://cdn2.steamgriddb.com/grid/1.png", "thumb": "https://cdn2.steamgriddb.com/thumb/1.png", "width": 600, "height": 900, "nsfw": false},
			{"id": 1002, "url": "https://cdn2.steamgriddb.com/grid/2.png", "thumb": null, "width": 600, "height": 900, "nsfw": true},
		]
	}), {"nsfw_filter": true, "game_name": "CLANNAD"})
	_check(bool(sgdb_grids["ok"]) and (sgdb_grids["items"] as Array).size() == 1 and int(sgdb_grids["filtered_nsfw"]) == 1, "SteamGridDB grids parser must filter NSFW and tolerate null thumb")

	# Error handling
	var http_err := CoverSearch.parse_response(CoverSearch.SOURCE_VNDB, 503, "Service Unavailable", {})
	_check(not bool(http_err["ok"]), "non-2xx response must fail cleanly")
	var bad_json := CoverSearch.parse_response(CoverSearch.SOURCE_BANGUMI, 200, "{broken", {})
	_check(not bool(bad_json["ok"]), "invalid JSON must fail cleanly")


func _test_store_persistence_and_rollback(tmp_base: String) -> void:
	var store_path := tmp_base + "/lib.cfg"
	var s := Store.new(store_path, "")
	s.upsert_game("content://g1", "Game One", "demo_engine", 1000, false, "g1")
	_check(s.set_game_cover("content://g1", "user://urgal_covers/abc.webp", "vndb"), "set_game_cover should succeed")
	_check(s.set_cover_nsfw_filter(false), "set_cover_nsfw_filter should succeed")
	_check(s.set_steamgriddb_api_key("my-secret-key"), "set_steamgriddb_api_key should succeed")

	var reloaded := Store.new(store_path, "")
	reloaded.load_store()
	_check(String(reloaded.get_game("content://g1").get("cover_path", "")) == "user://urgal_covers/abc.webp", "cover_path must persist across reload")
	_check(String(reloaded.get_game("content://g1").get("cover_source", "")) == "vndb", "cover_source must persist across reload")
	_check(reloaded.cover_nsfw_filter == false, "cover_nsfw_filter must persist across reload")
	_check(reloaded.steamgriddb_api_key == "my-secret-key", "steamgriddb_api_key must persist across reload")

	reloaded.path = tmp_base + "/no_such_dir/sub/lib.cfg"
	_check(not reloaded.set_cover_nsfw_filter(true), "set_cover_nsfw_filter must return false on save failure")
	_check(reloaded.cover_nsfw_filter == false, "cover_nsfw_filter must roll back on save failure")
	_check(not reloaded.set_steamgriddb_api_key("other"), "set_steamgriddb_api_key must return false on save failure")
	_check(reloaded.steamgriddb_api_key == "my-secret-key", "steamgriddb_api_key must roll back on save failure")
	_check(not reloaded.set_game_cover("content://g1", "user://urgal_covers/new.webp", "local"), "set_game_cover must return false on save failure")
	_check(String(reloaded.get_game("content://g1").get("cover_path", "")) == "user://urgal_covers/abc.webp", "cover_path must roll back on save failure")


func _test_ui_integration_and_regressions(tmp_base: String) -> void:
	var cache_dir := tmp_base + "/ui_covers"
	var game_dir := tmp_base + "/ui_game"
	var custom_png := tmp_base + "/custom_cover.png"
	var uri := "content://tree/ui_game"
	_write_bytes(game_dir + "/Start.bmp", _make_image_bmp(96, 128))
	_write_bytes(custom_png, _make_image_png(200, 300, Color(0.1, 0.7, 0.4, 1.0)))

	var lib := Library.new()
	lib.store = Store.new(tmp_base + "/ui_lib.cfg", "")
	lib.cover_cache_dir = cache_dir
	var grants := FakeGrants.new()
	grants.selected = uri
	grants.granted[uri] = true
	lib.grants = grants
	lib.read_root = func(u: String) -> String: return game_dir if u == uri else u
	root.add_child(lib)
	await process_frame

	# 1. Auto-extract local cover on record_launch_success (without opening manage panel!)
	lib.record_launch_success(uri, "Demo Title [v1.0]", "demo_eng", "demo")
	await process_frame
	var auto_entry := lib.store.get_game(uri)
	var auto_cover_path := String(auto_entry.get("cover_path", ""))
	_check(not auto_cover_path.is_empty() and String(auto_entry.get("cover_source", "")) == "local", "record_launch_success must auto-extract local cover when game has none")
	_check(lib._shelf_list.get_child(0).find_child("CoverThumb", true, false) != null, "bookshelf card must immediately show auto-extracted CoverThumb")

	# 2. Open manage panel: verify zero background HTTP requests & cleaned query prefill
	lib._open_manage(uri)
	await process_frame
	var mp := lib._manage_panel
	_check(not mp.has_active_http(), "opening manage panel must NEVER start background HTTP requests")
	_check(mp._cover_query_input.text == "Demo Title", "manage panel should pre-fill cleaned search query")

	# 3. [P1 Regression] Replacing cover when store save fails MUST keep original file byte-identical & leave no orphan!
	var orig_bytes := FileAccess.get_file_as_bytes(auto_cover_path)
	var good_store_path := lib.store.path
	lib.store.path = tmp_base + "/unwritable_missing/lib.cfg"
	var failed_replace := mp.import_cover_from_path(custom_png)
	_check(not bool(failed_replace.get("ok", true)), "import_cover_from_path must fail when store save fails")
	_check(String(lib.store.get_game(uri).get("cover_path", "")) == auto_cover_path, "failed replace must keep original cover_path")
	_check(String(lib.store.get_game(uri).get("cover_source", "")) == "local", "failed replace must keep original cover_source")
	_check(FileAccess.get_file_as_bytes(auto_cover_path) == orig_bytes, "failed replace must leave original cover file byte-identical on disk")
	_check(_count_files(cache_dir) == 1, "failed replace must clean up new temp cache file leaving zero orphans")
	lib.store.path = good_store_path

	# 4. Successful replacement deletes old cache file and writes new unique cache file
	var up_res := mp.import_cover_from_path(custom_png)
	_check(bool(up_res.get("ok", false)), "manage panel import_cover_from_path should succeed")
	var uploaded_path := String(lib.store.get_game(uri).get("cover_path", ""))
	_check(uploaded_path != auto_cover_path and not FileAccess.file_exists(auto_cover_path), "successful replace must switch to new path and delete previous cover file")
	_check(String(lib.store.get_game(uri).get("cover_source", "")) == "upload", "custom upload should record cover_source='upload'")

	# 5. [P2 Regression] Out-of-order async cover downloads: A starts -> B starts -> B finishes -> A finishes late (ignored)
	var op_a := mp._begin_cover_op()
	var op_b := mp._begin_cover_op()
	var res_b := mp.complete_cover_download(op_b, uri, _make_image_png(160, 220, Color(0.9, 0.2, 0.2)), CoverSearch.SOURCE_BANGUMI, "b.png")
	_check(bool(res_b.get("ok", false)) and String(lib.store.get_game(uri).get("cover_source", "")) == CoverSearch.SOURCE_BANGUMI, "latest cover download B should succeed")
	var path_after_b := String(lib.store.get_game(uri).get("cover_path", ""))
	var res_a_late := mp.complete_cover_download(op_a, uri, _make_image_png(160, 220, Color(0.2, 0.2, 0.9)), CoverSearch.SOURCE_VNDB, "a.png")
	_check(not bool(res_a_late.get("ok", true)) and bool(res_a_late.get("stale", false)), "stale out-of-order download A must be ignored")
	_check(String(lib.store.get_game(uri).get("cover_source", "")) == CoverSearch.SOURCE_BANGUMI and String(lib.store.get_game(uri).get("cover_path", "")) == path_after_b, "stale download A must not overwrite B")

	# 6. [P2 Regression] Late download after clear_cover_now() is ignored, and cleared state prevents auto-re-extract
	var op_c := mp._begin_cover_op()
	_check(mp.clear_cover_now(), "clear_cover_now should succeed")
	_check(not FileAccess.file_exists(path_after_b), "clear_cover_now must delete cached cover file")
	var res_c_late := mp.complete_cover_download(op_c, uri, _make_image_png(160, 220), CoverSearch.SOURCE_NEXTMOE, "c.png")
	_check(bool(res_c_late.get("stale", false)) and String(lib.store.get_game(uri).get("cover_path", "")).is_empty(), "late download after clear must be ignored")
	lib.record_launch_success(uri, "Demo Title [v1.0]", "demo_eng", "demo")
	_check(String(lib.store.get_game(uri).get("cover_path", "")).is_empty(), "record_launch_success must NOT re-extract cover after user explicitly cleared it")

	# 7. [P2 Regression] Immediate NSFW filter toggle re-filters visible candidate list
	lib.store.set_cover_nsfw_filter(false)
	mp.render_search_candidates([
		{"source": CoverSearch.SOURCE_VNDB, "source_label": "VNDB", "title": "SFW Entry", "subtitle": "", "thumb_url": "", "image_url": "https://example/1.jpg", "nsfw": false},
		{"source": CoverSearch.SOURCE_VNDB, "source_label": "VNDB", "title": "NSFW Entry", "subtitle": "", "thumb_url": "", "image_url": "https://example/2.jpg", "nsfw": true},
	])
	await process_frame
	_check(mp._cover_results_list.get_child_count() == 2, "with NSFW filter OFF both candidates should render")
	mp._toggle_nsfw_filter()
	await process_frame
	_check(lib.store.cover_nsfw_filter == true and mp._cover_results_list.get_child_count() == 1, "toggling NSFW filter ON must immediately hide NSFW candidates")
	mp._toggle_nsfw_filter()
	await process_frame
	_check(lib.store.cover_nsfw_filter == false and mp._cover_results_list.get_child_count() == 2, "toggling NSFW filter OFF must immediately restore candidates")

	# 8. [P2 Regression] HTTPRequest body_size_limit enforcement
	var test_req := mp._spawn_http(CoverCache.MAX_INPUT_BYTES)
	_check(test_req.body_size_limit == CoverCache.MAX_INPUT_BYTES, "HTTPRequest must enforce explicit body_size_limit")
	test_req.queue_free()

	# 9. Re-extract manually, then remove game from shelf -> verify cover cleanup
	mp.extract_local_cover_now()
	var cached_path2 := String(lib.store.get_game(uri).get("cover_path", ""))
	mp.cancel()
	await process_frame
	_check(FileAccess.file_exists(cached_path2), "re-extracted cover must exist before shelf removal")
	lib._remove_saved_game(uri)
	await process_frame
	_check(not FileAccess.file_exists(cached_path2), "removing game from bookshelf must clean up unreferenced cached cover")

	# 10. Settings panel NSFW toggle + SteamGridDB API key save/clear
	var sp := lib._settings_panel
	sp.open()
	var before_nsfw := lib.store.cover_nsfw_filter
	sp._toggle_nsfw_filter()
	_check(lib.store.cover_nsfw_filter != before_nsfw, "settings panel should toggle cover_nsfw_filter")
	sp._sgdb_input.text = "  abc-key-999  "
	sp._save_sgdb_key()
	_check(lib.store.steamgriddb_api_key == "abc-key-999", "settings panel should trim and persist steamgriddb_api_key")
	sp._clear_sgdb_key()
	_check(lib.store.steamgriddb_api_key.is_empty(), "settings panel should clear steamgriddb_api_key")

	lib.queue_free()
	await process_frame

func _test_shelf_reuse(tmp_base: String) -> void:
	var lib := Library.new()
	lib.store = Store.new(tmp_base.path_join("retained_shelf.cfg"), "")
	var grants := FakeGrants.new()
	lib.grants = grants
	root.add_child(lib)
	var uris := PackedStringArray()
	for i in range(16):
		var uri := "content://synthetic/tree/storage%%3Ashelf%d" % i
		uris.append(uri)
		lib.store.upsert_game(uri, "Shelf %02d" % i, "generated", i + 1)
		grants.granted[uri] = true
		var cover := tmp_base.path_join("shelf-%02d.webp" % i)
		var img := Image.create(256, 384, false, Image.FORMAT_RGBA8)
		img.fill(Color.from_hsv(float(i) / 16.0, 0.4, 0.8))
		_check(img.save_webp(cover) == OK and lib.store.set_game_cover(uri, cover, "generated"),
			"Create real WebP cover and persisted shelf entry %d" % i)
	lib._rebuild_shelf()
	await process_frame
	var first_cards := lib._shelf_list.get_children()
	var first_textures := []
	for card: Node in first_cards:
		first_textures.append((card.find_child("CoverThumb", true, false) as TextureRect).texture)
	var elapsed: Array[int] = []
	var missing_identity := 0
	var rebuilt_textures := 0
	var duplicate_boxes := 0
	for _i in range(8):
		var started := Time.get_ticks_usec()
		lib.refresh_grants()
		elapsed.append(Time.get_ticks_usec() - started)
		duplicate_boxes += maxi(0, lib._shelf_list.get_child_count() - 16)
		await process_frame
		for row in range(16):
			var card := lib._shelf_list.get_child(row)
			if not is_instance_valid(first_cards[row]) or card != first_cards[row]:
				missing_identity += 1
			if (card.find_child("CoverThumb", true, false) as TextureRect).texture != first_textures[row]:
				rebuilt_textures += 1
	elapsed.sort()
	print("SHELF_REUSE cards_recreated=", missing_identity, " textures_recreated=", rebuilt_textures,
		" duplicate_rows=", duplicate_boxes, " median_us=", elapsed[elapsed.size() / 2])
	_check(missing_identity == 0 and rebuilt_textures == 0 and duplicate_boxes == 0,
		"Eight unchanged shelf resumes reuse all 16 cards and WebP textures, with no duplicate rows")
	grants.granted.erase(uris[-1])
	var unaffected := lib._shelf_list.get_child(1).get_instance_id()
	lib.refresh_grants()
	_check(lib._shelf_list.get_child_count() == 16 and lib._shelf_list.get_child(1).get_instance_id() == unaffected
		and String((lib._shelf_list.get_child(0).find_children("*", "Button", true, false)[0] as Button).text) == "重新授权",
		"A revoked grant immediately replaces only its own card and disables Continue")
	var path := String(lib.store.get_game(uris[-2]).cover_path)
	_check(DirAccess.remove_absolute(path) == OK, "Create a missing cached WebP")
	lib.refresh_grants()
	_check(lib._shelf_list.get_child(1).find_child("CoverThumb", true, false) == null,
		"A removed cached cover never appears as a retained thumbnail")
	lib.store.record_play_session(uris[1], 50, 10000)
	var prior := lib._shelf_list.get_child(2).get_instance_id()
	lib.refresh_grants()
	_check(lib._shelf_list.get_child_count() == 16
		and String((lib._shelf_list.get_child(0).find_children("*", "Label", true, false)[0] as Label).text) == "Shelf 01"
		and lib._shelf_list.get_child(3).get_instance_id() == prior,
		"Moving the most-recently played row preserves the unaffected card identities and correct ordering")
	lib.queue_free()
	await process_frame


func _test_cover_row_ownership(tmp_base: String) -> void:
	var panel := ManagePanel.new()
	panel.store = Store.new(tmp_base.path_join("cover-rows.cfg"), "")
	panel.cover_cache_dir = tmp_base.path_join("cover-rows")
	var a := tmp_base.path_join("offline-game-a")
	var b := tmp_base.path_join("offline-game-b")
	for uri: String in [a, b]:
		panel.store.upsert_game(uri, uri.get_file(), "generated", 1, false, "game")
	root.add_child(panel)
	var server := TCPServer.new()
	if server.listen(0, "127.0.0.1") != OK:
		_check(false, "Generated local cover server must listen")
		panel.queue_free()
		return
	var item := {"source": CoverSearch.SOURCE_VNDB, "source_label": "VNDB", "title": "Generated cover",
		"subtitle": "", "thumb_url": "", "image_url": "http://127.0.0.1:%d/cover.png" % server.get_local_port(), "nsfw": false}
	var items: Array[Dictionary] = [item]
	panel.open_game(a)
	panel.render_search_candidates(items)
	var old_a := panel._cover_results_list.get_child(0).find_children("*", "Button", true, false)[0] as Button
	panel.open_game(b)
	old_a.pressed.emit() # A scheduled old tap can run in the frame its row was retired.
	_check(not panel.has_active_http() and String(panel.store.get_game(b).cover_path).is_empty(),
		"A retired result row from A cannot start a cover request for B")
	panel.open_game(b)
	await process_frame
	var peer: StreamPeerTCP
	for _i in 5:
		if server.is_connection_available():
			peer = server.take_connection()
			peer.disconnect_from_host()
		await create_timer(0.01).timeout
	panel.render_search_candidates(items)
	var old_b := panel._cover_results_list.get_child(0).find_children("*", "Button", true, false)[0] as Button
	panel.render_search_candidates(items)
	old_b.pressed.emit()
	_check(not panel.has_active_http() and panel._cover_results_list.get_child_count() == 1,
		"Rebuilding the same panel also retires its old buttons immediately")
	panel.open_game(b)
	await process_frame
	for _i in 5:
		if server.is_connection_available():
			peer = server.take_connection()
			peer.disconnect_from_host()
		await create_timer(0.01).timeout
	panel.render_search_candidates(items)
	var live := panel._cover_results_list.get_child(0).find_children("*", "Button", true, false)[0] as Button
	live.pressed.emit()
	var png := _make_image_png(40, 64)
	var response := ("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % png.size()).to_ascii_buffer()
	response.append_array(png)
	peer = null
	var wrote := false
	for _i in range(120):
		if server.is_connection_available():
			peer = server.take_connection()
		if peer != null and not wrote:
			peer.poll()
			if peer.get_available_bytes() > 0:
				peer.get_data(peer.get_available_bytes())
				wrote = peer.put_data(response) == OK
		if not panel.has_active_http():
			break
		await create_timer(0.01).timeout
	_check(wrote and String(panel.store.get_game(a).cover_path).is_empty()
		and String(panel.store.get_game(b).cover_source) == CoverSearch.SOURCE_VNDB
		and FileAccess.file_exists(String(panel.store.get_game(b).cover_path)),
		"The live row uses real HTTPRequest, decodes the PNG and commits only B's local cover")
	if peer != null:
		peer.disconnect_from_host()
	server.stop()
	panel.queue_free()
	await process_frame
