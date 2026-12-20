extends SceneTree

## Asset-free Phase 3 tests: local cover extraction & WebP offline cache,
## heuristic query cleaning, 4-source online cover search request/response
## handling (VNDB, Bangumi, NextMoe, SteamGridDB) with NSFW filtering,
## store persistence & rollback, and bookshelf/management UI integration.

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
		if fail_release:
			return false
		granted.erase(uri)
		if selected == uri:
			selected = String(granted.keys()[0]) if not granted.is_empty() else ""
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
	# Minimal 24-bit uncompressed BMP header + pixel payload.
	var row_stride := ((w * 3 + 3) / 4) * 4
	var img_size := row_stride * h
	var file_size := 54 + img_size
	var buf := PackedByteArray()
	buf.resize(file_size)
	buf.fill(0)
	buf[0] = 0x42 # 'B'
	buf[1] = 0x4D # 'M'
	buf.encode_u32(2, file_size)
	buf.encode_u32(10, 54)
	buf.encode_u32(14, 40) # DIB header size
	buf.encode_s32(18, w)
	buf.encode_s32(22, h)
	buf.encode_u16(26, 1) # planes
	buf.encode_u16(28, 24) # bpp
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
	ico[2] = 0x01 # ICO type
	ico[3] = 0x00
	ico[4] = 0x01 # 1 image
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


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var tmp_base := "user://test_phase3_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_base))

	_test_heuristic_query_cleaning()
	_test_cover_cache_local_and_normalization(tmp_base)
	_test_online_search_builders_and_parsers()
	_test_store_persistence_and_rollback(tmp_base)
	await _test_ui_integration(tmp_base)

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

	# Game A has both cover.png (1024x512) and Start.bmp -> must prioritize cover.png and resize to <= 512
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

	# Game B has only Start.bmp (case-insensitive)
	_write_bytes(game_b + "/START.BMP", _make_image_bmp(120, 90))
	var res_b := CoverCache.extract_local_cover(uri_b, game_b, cache_dir)
	_check(bool(res_b.get("ok", false)), "extract_local_cover should fall back to START.BMP")
	_check(String(res_b.get("matched_file", "")) == "START.BMP", "matched_file should preserve actual filename")

	# Game ICO has PNG-embedded icon.ico
	_write_bytes(game_ico + "/icon.ico", _make_png_ico(64, 64))
	var res_ico := CoverCache.extract_local_cover(uri_ico, game_ico, cache_dir)
	_check(bool(res_ico.get("ok", false)), "extract_local_cover should decode PNG-embedded icon.ico")

	# Reject tiny image & corrupt bytes
	var tiny_res := CoverCache.import_cover_bytes(uri_a, _make_image_png(8, 8), "tiny.png", cache_dir)
	_check(not bool(tiny_res.get("ok", true)), "import_cover_bytes must reject tiny <24px images")
	var bad_res := CoverCache.import_cover_bytes(uri_a, "not an image".to_utf8_buffer(), "bad.png", cache_dir)
	_check(not bool(bad_res.get("ok", true)), "import_cover_bytes must reject corrupt image data")

	# Safe deletion guardrail: cannot delete file outside cache_dir
	var outside_file := tmp_base + "/do_not_delete.txt"
	_write_bytes(outside_file, "keep".to_utf8_buffer())
	_check(not CoverCache.remove_cover(outside_file, cache_dir), "remove_cover must refuse deleting files outside cache_dir")
	_check(FileAccess.file_exists(outside_file), "outside file must still exist after rejected remove_cover")
	_check(CoverCache.remove_cover(String(res_b["path"]), cache_dir), "remove_cover should delete cached file inside cache_dir")
	_check(not FileAccess.file_exists(String(res_b["path"])), "deleted cached cover must no longer exist")


func _test_online_search_builders_and_parsers() -> void:
	# 1. VNDB
	var vndb_req := CoverSearch.build_request(CoverSearch.SOURCE_VNDB, "Clannad", {"nsfw_filter": true})
	_check(bool(vndb_req.get("ok", false)) and String(vndb_req["url"]) == CoverSearch.VNDB_ENDPOINT, "VNDB request should target Kana v2 endpoint")
	_check(int(vndb_req["method"]) == HTTPClient.METHOD_POST, "VNDB request must use POST")
	var vndb_json := JSON.stringify({
		"results": [
			{"id": "v4", "title": "CLANNAD", "alttitle": "クラナド", "image": {"url": "https://t.vndb.org/cv/1.jpg", "thumbnail": "https://t.vndb.org/cv.t/1.jpg", "sexual": 0.0, "violence": 0.0}},
			{"id": "v99", "title": "Adult Title", "alttitle": "", "image": {"url": "https://t.vndb.org/cv/99.jpg", "thumbnail": "https://t.vndb.org/cv.t/99.jpg", "sexual": 1.5, "violence": 0.0}},
		]
	})
	var vndb_sfw := CoverSearch.parse_response(CoverSearch.SOURCE_VNDB, 200, vndb_json, {"nsfw_filter": true})
	_check(bool(vndb_sfw["ok"]) and (vndb_sfw["items"] as Array).size() == 1 and int(vndb_sfw["filtered_nsfw"]) == 1, "VNDB parser must filter NSFW when nsfw_filter=true")
	var vndb_all := CoverSearch.parse_response(CoverSearch.SOURCE_VNDB, 200, vndb_json, {"nsfw_filter": false})
	_check(bool(vndb_all["ok"]) and (vndb_all["items"] as Array).size() == 2 and bool((vndb_all["items"] as Array)[1]["nsfw"]), "VNDB parser must keep and tag NSFW when nsfw_filter=false")

	# 2. Bangumi
	var bgm_req := CoverSearch.build_request(CoverSearch.SOURCE_BANGUMI, "交响乐之雨", {"nsfw_filter": true})
	_check(bool(bgm_req["ok"]) and String(bgm_req["url"]).begins_with("https://api.bgm.tv/v0/search/subjects"), "Bangumi request should target v0 search endpoint")
	var bgm_body: Dictionary = JSON.parse_string(String(bgm_req["body"]))
	_check((bgm_body["filter"]["type"] as Array).size() == 1 and int((bgm_body["filter"]["type"] as Array)[0]) == 4 and bgm_body["filter"]["nsfw"] == false, "Bangumi request must filter type=[4] and nsfw=false when enabled")
	var bgm_json := JSON.stringify({
		"data": [
			{"id": 123, "name": "シンフォニック=レイン", "name_cn": "交响乐之雨", "nsfw": false, "images": {"large": "https://lain.bgm.tv/pic/cover/l/1.jpg", "common": "https://lain.bgm.tv/pic/cover/c/1.jpg"}},
			{"id": 456, "name": "NSFW Game", "name_cn": "", "nsfw": true, "images": {"large": "https://lain.bgm.tv/pic/cover/l/2.jpg", "common": "https://lain.bgm.tv/pic/cover/c/2.jpg"}},
		]
	})
	var bgm_parsed := CoverSearch.parse_response(CoverSearch.SOURCE_BANGUMI, 200, bgm_json, {"nsfw_filter": true})
	_check(bool(bgm_parsed["ok"]) and (bgm_parsed["items"] as Array).size() == 1 and String((bgm_parsed["items"] as Array)[0]["title"]) == "交响乐之雨", "Bangumi parser must prefer name_cn and filter NSFW")

	# 3. NextMoe
	var nm_req := CoverSearch.build_request(CoverSearch.SOURCE_NEXTMOE, "Clannad", {"nsfw_filter": true})
	_check(bool(nm_req["ok"]) and String(nm_req["url"]).begins_with(CoverSearch.NEXTMOE_ENDPOINT + "?q=Clannad"), "NextMoe request should hit /v2/catalog/works")
	var nm_json := JSON.stringify({
		"object": "list",
		"items": [
			{"id": "86", "display_name": "クラナド", "localized": {"zh-CN": "CLANNAD"}, "content_rating": "all_ages", "content_limit": "sfw", "cover": {"url": "https://image.example/clannad.webp", "sexual": null, "violence": null}},
			{"id": "87", "display_name": "R18 Work", "localized": {}, "content_rating": "r18", "content_limit": "nsfw", "cover": {"url": "https://image.example/r18.webp", "sexual": 2.0, "violence": 0.0}},
		]
	})
	var nm_parsed := CoverSearch.parse_response(CoverSearch.SOURCE_NEXTMOE, 200, nm_json, {"nsfw_filter": true})
	_check(bool(nm_parsed["ok"]) and (nm_parsed["items"] as Array).size() == 1 and String((nm_parsed["items"] as Array)[0]["title"]) == "CLANNAD", "NextMoe parser must prefer localized zh-CN and filter NSFW")

	# 4. SteamGridDB
	var sgdb_no_key := CoverSearch.build_request(CoverSearch.SOURCE_STEAMGRIDDB, "Clannad", {"steamgriddb_api_key": ""})
	_check(not bool(sgdb_no_key["ok"]), "SteamGridDB must require user-supplied API key")
	var sgdb_req := CoverSearch.build_request(CoverSearch.SOURCE_STEAMGRIDDB, "Clannad", {"steamgriddb_api_key": "test_key_123"})
	_check(bool(sgdb_req["ok"]) and (sgdb_req["headers"] as PackedStringArray).has("Authorization: Bearer test_key_123"), "SteamGridDB request must include Bearer token header")
	var sgdb_ac := CoverSearch.parse_steamgriddb_autocomplete(200, JSON.stringify({"success": true, "data": [{"id": 555, "name": "CLANNAD"}]}))
	_check(bool(sgdb_ac["ok"]) and (sgdb_ac["games"] as Array).size() == 1 and int((sgdb_ac["games"] as Array)[0]["id"]) == 555, "SteamGridDB autocomplete parser should extract game ID")
	var sgdb_grid_req := CoverSearch.build_steamgriddb_grids_request(555, {"steamgriddb_api_key": "test_key_123", "nsfw_filter": true})
	_check(bool(sgdb_grid_req["ok"]) and String(sgdb_grid_req["url"]).contains("nsfw=false"), "SteamGridDB grids request must pass nsfw=false when filtered")
	var sgdb_grids := CoverSearch.parse_response(CoverSearch.SOURCE_STEAMGRIDDB, 200, JSON.stringify({
		"success": true,
		"data": [
			{"id": 1001, "url": "https://cdn2.steamgriddb.com/grid/1.png", "thumb": "https://cdn2.steamgriddb.com/thumb/1.png", "width": 600, "height": 900, "nsfw": false},
			{"id": 1002, "url": "https://cdn2.steamgriddb.com/grid/2.png", "thumb": "https://cdn2.steamgriddb.com/thumb/2.png", "width": 600, "height": 900, "nsfw": true},
		]
	}), {"nsfw_filter": true, "game_name": "CLANNAD"})
	_check(bool(sgdb_grids["ok"]) and (sgdb_grids["items"] as Array).size() == 1 and int(sgdb_grids["filtered_nsfw"]) == 1, "SteamGridDB grids parser must filter NSFW")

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

	# Rollback when save fails (pointing path at a non-existent directory)
	reloaded.path = tmp_base + "/no_such_dir/sub/lib.cfg"
	_check(not reloaded.set_cover_nsfw_filter(true), "set_cover_nsfw_filter must return false on save failure")
	_check(reloaded.cover_nsfw_filter == false, "cover_nsfw_filter must roll back on save failure")
	_check(not reloaded.set_steamgriddb_api_key("other"), "set_steamgriddb_api_key must return false on save failure")
	_check(reloaded.steamgriddb_api_key == "my-secret-key", "steamgriddb_api_key must roll back on save failure")
	_check(not reloaded.set_game_cover("content://g1", "user://urgal_covers/new.webp", "local"), "set_game_cover must return false on save failure")
	_check(String(reloaded.get_game("content://g1").get("cover_path", "")) == "user://urgal_covers/abc.webp", "cover_path must roll back on save failure")


func _test_ui_integration(tmp_base: String) -> void:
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

	lib.store.upsert_game(uri, "Demo Title [v1.0]", "demo_eng", 2000, true, "demo")
	lib._rebuild_shelf()
	await process_frame
	_check(lib._shelf_list.get_child_count() == 1, "shelf should render 1 game card")
	_check(lib._shelf_list.get_child(0).find_child("CoverThumb", true, false) == null, "card without cover should not show CoverThumb")

	# Open manage panel: verify zero background HTTP requests & cleaned query prefill
	lib._open_manage(uri)
	await process_frame
	var mp := lib._manage_panel
	_check(mp._active_http.is_empty(), "opening manage panel must NEVER start background HTTP requests")
	_check(mp._cover_query_input.text == "Demo Title", "manage panel should pre-fill cleaned search query")

	# Extract local cover -> updates store + bookshelf CoverThumb
	var loc_res := mp.extract_local_cover_now()
	_check(bool(loc_res.get("ok", false)), "manage panel extract_local_cover_now should succeed")
	await process_frame
	_check(lib._shelf_list.get_child(0).find_child("CoverThumb", true, false) != null, "bookshelf card must display CoverThumb after local cover extraction")

	# Import custom cover
	var up_res := mp.import_cover_from_path(custom_png)
	_check(bool(up_res.get("ok", false)), "manage panel import_cover_from_path should succeed")
	_check(String(lib.store.get_game(uri).get("cover_source", "")) == "upload", "custom upload should record cover_source='upload'")

	# Apply downloaded bytes + render NSFW dimmed candidate card
	var dl_res := mp.apply_downloaded_cover_bytes(_make_image_png(160, 220), CoverSearch.SOURCE_NEXTMOE, "cover.png")
	_check(bool(dl_res.get("ok", false)), "apply_downloaded_cover_bytes should succeed")
	_check(String(lib.store.get_game(uri).get("cover_source", "")) == CoverSearch.SOURCE_NEXTMOE, "downloaded cover should record source id")
	mp.render_search_candidates([
		{"source": CoverSearch.SOURCE_VNDB, "source_label": "VNDB", "title": "NSFW Entry", "subtitle": "", "thumb_url": "", "image_url": "https://example/1.jpg", "nsfw": true},
	])
	await process_frame
	_check(mp._cover_results_list.get_child_count() == 1, "render_search_candidates should create 1 candidate card")

	# Clear cover removes cached file
	var cached_path := String(lib.store.get_game(uri).get("cover_path", ""))
	_check(FileAccess.file_exists(cached_path), "cached cover file must exist before clear")
	_check(mp.clear_cover_now(), "clear_cover_now should succeed")
	_check(not FileAccess.file_exists(cached_path), "clear_cover_now must delete cached cover file")

	# Re-extract cover, then remove game from shelf -> verify cover cleanup
	mp.extract_local_cover_now()
	var cached_path2 := String(lib.store.get_game(uri).get("cover_path", ""))
	mp.cancel()
	await process_frame
	_check(FileAccess.file_exists(cached_path2), "re-extracted cover must exist before shelf removal")
	lib._remove_saved_game(uri)
	await process_frame
	_check(not FileAccess.file_exists(cached_path2), "removing game from bookshelf must clean up unreferenced cached cover")

	# Settings panel NSFW toggle + SteamGridDB API key save/clear
	var sp := lib._settings_panel
	sp.open()
	sp._toggle_nsfw_filter()
	_check(lib.store.cover_nsfw_filter == false, "settings panel should toggle cover_nsfw_filter")
	sp._sgdb_input.text = "  abc-key-999  "
	sp._save_sgdb_key()
	_check(lib.store.steamgriddb_api_key == "abc-key-999", "settings panel should trim and persist steamgriddb_api_key")
	sp._clear_sgdb_key()
	_check(lib.store.steamgriddb_api_key.is_empty(), "settings panel should clear steamgriddb_api_key")

	lib.queue_free()
	await process_frame
