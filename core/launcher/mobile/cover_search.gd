class_name UrgalMobileCoverSearch
extends RefCounted

## On-demand heuristic online cover search across VNDB, Bangumi, NextMoe, and
## optional SteamGridDB. Strictly user-triggered; never transmits local paths
## or runs background requests.

const SOURCE_VNDB := "vndb"
const SOURCE_BANGUMI := "bangumi"
const SOURCE_NEXTMOE := "nextmoe"
const SOURCE_STEAMGRIDDB := "steamgriddb"
const ALL_SOURCES := [SOURCE_VNDB, SOURCE_BANGUMI, SOURCE_NEXTMOE, SOURCE_STEAMGRIDDB]

const VNDB_ENDPOINT := "https://api.vndb.org/kana/vn"
const BANGUMI_ENDPOINT := "https://api.bgm.tv/v0/search/subjects?limit=8&offset=0"
const NEXTMOE_ENDPOINT := "https://api.nextmoe.dev/v2/catalog/works"
const STEAMGRIDDB_SEARCH_BASE := "https://www.steamgriddb.com/api/v2/search/autocomplete/"
const STEAMGRIDDB_GRIDS_BASE := "https://www.steamgriddb.com/api/v2/grids/game/"

const USER_AGENT := "Urgal/1.0 (https://github.com/SMlc666/urgal)"
const DEFAULT_LIMIT := 8


static func _opt_str(v: Variant) -> String:
	if v == null:
		return ""
	if v is String:
		return (v as String).strip_edges()
	if v is int or v is float or v is bool:
		return str(v)
	return ""


static func _opt_float(v: Variant) -> float:
	if v is int or v is float:
		return float(v)
	return 0.0


static func source_label(source_id: String) -> String:
	match source_id:
		SOURCE_VNDB:
			return "VNDB"
		SOURCE_BANGUMI:
			return "Bangumi"
		SOURCE_NEXTMOE:
			return "NextMoe"
		SOURCE_STEAMGRIDDB:
			return "SteamGridDB"
		"local":
			return "本地提取"
		"upload":
			return "手动上传"
		_:
			return source_id


static func clean_search_query(engine_title: String, folder_uri_or_path := "") -> String:
	var raw := engine_title.strip_edges()
	if raw.is_empty() or raw == "未命名游戏":
		raw = _extract_folder_name(folder_uri_or_path)
	if raw.is_empty():
		return ""

	var cleaned := raw
	# Remove bracketed release/translation tags: [...], (...), 【...】, （...）
	var bracket_re := RegEx.new()
	bracket_re.compile("[\\[\\(【（][^[\\]\\)】）]{1,48}[\\]\\)】）]")
	var stripped := bracket_re.sub(cleaned, " ", true).strip_edges()
	if not stripped.is_empty():
		cleaned = stripped

	cleaned = cleaned.replace("_", " ").replace("　", " ")

	# Remove common version / packaging tokens
	var noise_re := RegEx.new()
	noise_re.compile("(?i)\\b(ver\\.?\\s*\\d+(?:\\.\\d+)*|v\\d+(?:\\.\\d+)+|chs|cht|jp|jpn|eng|cn|hd|full|repack|portable|steam)\\b")
	var denoised := noise_re.sub(cleaned, " ", true).strip_edges()
	if not denoised.is_empty():
		cleaned = denoised

	var ws_re := RegEx.new()
	ws_re.compile("\\s+")
	cleaned = ws_re.sub(cleaned, " ", true).strip_edges()
	return cleaned if not cleaned.is_empty() else raw


static func _extract_folder_name(uri_or_path: String) -> String:
	var s := uri_or_path.strip_edges()
	if s.is_empty():
		return ""
	s = s.uri_decode()
	s = s.rstrip("/")
	var slash := s.rfind("/")
	if slash >= 0 and slash + 1 < s.length():
		s = s.substr(slash + 1)
	var colon := s.rfind(":")
	if colon >= 0 and colon + 1 < s.length():
		s = s.substr(colon + 1)
	return s.strip_edges()


static func build_request(source_id: String, query: String, opts := {}) -> Dictionary:
	var q := query.strip_edges()
	if q.is_empty():
		return {"ok": false, "error": "搜索关键词为空。"}
	var nsfw_filter := bool(opts.get("nsfw_filter", true))
	var limit := clampi(int(opts.get("limit", DEFAULT_LIMIT)), 1, 20)

	match source_id:
		SOURCE_VNDB:
			var payload := {
				"filters": ["search", "=", q],
				"fields": "id,title,alttitle,image{url,thumbnail,sexual,violence}",
				"results": limit,
			}
			return {
				"ok": true,
				"source": SOURCE_VNDB,
				"method": HTTPClient.METHOD_POST,
				"url": VNDB_ENDPOINT,
				"headers": PackedStringArray([
					"Content-Type: application/json",
					"Accept: application/json",
					"User-Agent: " + USER_AGENT,
				]),
				"body": JSON.stringify(payload),
			}
		SOURCE_BANGUMI:
			var bgm_filter: Dictionary = {"type": [4]}
			if nsfw_filter:
				bgm_filter["nsfw"] = false
			var payload := {
				"keyword": q,
				"filter": bgm_filter,
			}
			return {
				"ok": true,
				"source": SOURCE_BANGUMI,
				"method": HTTPClient.METHOD_POST,
				"url": "https://api.bgm.tv/v0/search/subjects?limit=%d&offset=0" % limit,
				"headers": PackedStringArray([
					"Content-Type: application/json",
					"Accept: application/json",
					"User-Agent: " + USER_AGENT,
				]),
				"body": JSON.stringify(payload),
			}
		SOURCE_NEXTMOE:
			var nsfw_param := "false" if nsfw_filter else "true"
			return {
				"ok": true,
				"source": SOURCE_NEXTMOE,
				"method": HTTPClient.METHOD_GET,
				"url": "%s?q=%s&limit=%d&include=titles&nsfw=%s" % [NEXTMOE_ENDPOINT, q.uri_encode(), limit, nsfw_param],
				"headers": PackedStringArray([
					"Accept: application/json",
					"User-Agent: " + USER_AGENT,
				]),
				"body": "",
			}
		SOURCE_STEAMGRIDDB:
			var api_key := _opt_str(opts.get("steamgriddb_api_key", ""))
			if api_key.is_empty():
				return {"ok": false, "error": "未配置 SteamGridDB API Key，请在「游玩设置」中填写后使用。"}
			return {
				"ok": true,
				"source": SOURCE_STEAMGRIDDB,
				"method": HTTPClient.METHOD_GET,
				"url": STEAMGRIDDB_SEARCH_BASE + q.uri_encode(),
				"headers": PackedStringArray([
					"Authorization: Bearer " + api_key,
					"Accept: application/json",
					"User-Agent: " + USER_AGENT,
				]),
				"body": "",
			}
		_:
			return {"ok": false, "error": "未知的封面数据源：" + source_id}


static func build_steamgriddb_grids_request(game_id: int, opts := {}) -> Dictionary:
	var api_key := _opt_str(opts.get("steamgriddb_api_key", ""))
	if api_key.is_empty() or game_id <= 0:
		return {"ok": false, "error": "SteamGridDB 请求参数无效。"}
	var nsfw_filter := bool(opts.get("nsfw_filter", true))
	var nsfw_param := "false" if nsfw_filter else "any"
	return {
		"ok": true,
		"source": SOURCE_STEAMGRIDDB,
		"method": HTTPClient.METHOD_GET,
		"url": "%s%d?dimensions=600x900&types=static&nsfw=%s&limit=6" % [STEAMGRIDDB_GRIDS_BASE, game_id, nsfw_param],
		"headers": PackedStringArray([
			"Authorization: Bearer " + api_key,
			"Accept: application/json",
			"User-Agent: " + USER_AGENT,
		]),
		"body": "",
	}


static func parse_response(source_id: String, status_code: int, body_text: String, opts := {}) -> Dictionary:
	if status_code < 200 or status_code >= 300:
		return {
			"ok": false,
			"error": "%s 请求失败（HTTP %d）" % [source_label(source_id), status_code],
			"items": [],
			"raw_items": [],
			"filtered_nsfw": 0,
		}
	var parsed: Variant = JSON.parse_string(body_text)
	if parsed == null or not (parsed is Dictionary):
		return {
			"ok": false,
			"error": "%s 返回的数据格式无效。" % source_label(source_id),
			"items": [],
			"raw_items": [],
			"filtered_nsfw": 0,
		}

	var nsfw_filter := bool(opts.get("nsfw_filter", true))
	var raw_res: Dictionary
	match source_id:
		SOURCE_VNDB:
			raw_res = _parse_vndb(parsed as Dictionary)
		SOURCE_BANGUMI:
			raw_res = _parse_bangumi(parsed as Dictionary)
		SOURCE_NEXTMOE:
			raw_res = _parse_nextmoe(parsed as Dictionary)
		SOURCE_STEAMGRIDDB:
			raw_res = _parse_steamgriddb_grids(parsed as Dictionary, _opt_str(opts.get("game_name", "")))
		_:
			return {"ok": false, "error": "未知数据源：" + source_id, "items": [], "raw_items": [], "filtered_nsfw": 0}

	if not bool(raw_res.get("ok", false)):
		return raw_res
	var all_items: Array[Dictionary] = raw_res.get("raw_items", [])
	var filtered := filter_candidates(all_items, nsfw_filter)
	return {
		"ok": true,
		"error": "",
		"items": filtered["items"],
		"raw_items": all_items,
		"filtered_nsfw": int(filtered["filtered_nsfw"]),
	}


static func filter_candidates(raw_items: Array[Dictionary], nsfw_filter: bool) -> Dictionary:
	var visible: Array[Dictionary] = []
	var filtered_nsfw := 0
	for item: Dictionary in raw_items:
		var is_nsfw := bool(item.get("nsfw", false))
		if nsfw_filter and is_nsfw:
			filtered_nsfw += 1
			continue
		visible.append(item)
	return {"items": visible, "filtered_nsfw": filtered_nsfw}


static func parse_steamgriddb_autocomplete(status_code: int, body_text: String) -> Dictionary:
	if status_code < 200 or status_code >= 300:
		return {"ok": false, "error": "SteamGridDB 搜索失败（HTTP %d）" % status_code, "games": []}
	var parsed: Variant = JSON.parse_string(body_text)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "SteamGridDB 返回格式无效。", "games": []}
	var root := parsed as Dictionary
	if not bool(root.get("success", false)):
		return {"ok": false, "error": "SteamGridDB 鉴权或查询失败，请检查 API Key。", "games": []}
	var games: Array[Dictionary] = []
	var data_var: Variant = root.get("data", [])
	if data_var is Array:
		for raw_item: Variant in data_var:
			if not (raw_item is Dictionary):
				continue
			var item := raw_item as Dictionary
			var gid := int(item.get("id", 0)) if item.get("id") != null else 0
			if gid <= 0:
				continue
			games.append({
				"id": gid,
				"name": _opt_str(item.get("name", "")),
			})
	return {"ok": true, "error": "", "games": games}


static func _parse_vndb(root: Dictionary) -> Dictionary:
	var items: Array[Dictionary] = []
	var results_var: Variant = root.get("results", [])
	if results_var is Array:
		for raw: Variant in results_var:
			if not (raw is Dictionary):
				continue
			var vn := raw as Dictionary
			var img_var: Variant = vn.get("image", null)
			if not (img_var is Dictionary):
				continue
			var img := img_var as Dictionary
			var full_url := _opt_str(img.get("url", ""))
			var thumb_url := _opt_str(img.get("thumbnail", ""))
			if full_url.is_empty():
				continue
			var sexual := _opt_float(img.get("sexual", 0.0))
			var violence := _opt_float(img.get("violence", 0.0))
			var is_nsfw := sexual >= 1.0 or violence >= 1.0
			var title := _opt_str(vn.get("alttitle", ""))
			var orig := _opt_str(vn.get("title", ""))
			if title.is_empty():
				title = orig
			items.append({
				"source": SOURCE_VNDB,
				"source_label": "VNDB",
				"id": _opt_str(vn.get("id", "")),
				"title": title,
				"subtitle": orig if orig != title else "",
				"thumb_url": thumb_url if not thumb_url.is_empty() else full_url,
				"image_url": full_url,
				"nsfw": is_nsfw,
			})
	return {"ok": true, "error": "", "raw_items": items}


static func _parse_bangumi(root: Dictionary) -> Dictionary:
	var items: Array[Dictionary] = []
	var data_var: Variant = root.get("data", [])
	if data_var is Array:
		for raw: Variant in data_var:
			if not (raw is Dictionary):
				continue
			var subj := raw as Dictionary
			var is_nsfw := bool(subj.get("nsfw", false))
			var imgs_var: Variant = subj.get("images", null)
			if not (imgs_var is Dictionary):
				continue
			var imgs := imgs_var as Dictionary
			var full_url := _opt_str(imgs.get("large", ""))
			if full_url.is_empty():
				full_url = _opt_str(imgs.get("common", ""))
			var thumb_url := _opt_str(imgs.get("common", ""))
			if thumb_url.is_empty():
				thumb_url = _opt_str(imgs.get("medium", ""))
			if full_url.is_empty():
				continue
			var name_cn := _opt_str(subj.get("name_cn", ""))
			var name_orig := _opt_str(subj.get("name", ""))
			var title := name_cn if not name_cn.is_empty() else name_orig
			items.append({
				"source": SOURCE_BANGUMI,
				"source_label": "Bangumi",
				"id": _opt_str(subj.get("id", "")),
				"title": title,
				"subtitle": name_orig if name_orig != title else "",
				"thumb_url": thumb_url if not thumb_url.is_empty() else full_url,
				"image_url": full_url,
				"nsfw": is_nsfw,
			})
	return {"ok": true, "error": "", "raw_items": items}


static func _extract_localized_value(entry: Variant) -> String:
	if entry is Dictionary:
		return _opt_str((entry as Dictionary).get("value", ""))
	return _opt_str(entry)


static func _parse_nextmoe(root: Dictionary) -> Dictionary:
	var items: Array[Dictionary] = []
	var raw_items: Variant = root.get("items", [])
	if raw_items is Array:
		for raw: Variant in raw_items:
			if not (raw is Dictionary):
				continue
			var work := raw as Dictionary
			var cover_var: Variant = work.get("cover", null)
			if not (cover_var is Dictionary):
				continue
			var cover := cover_var as Dictionary
			var full_url := _opt_str(cover.get("url", ""))
			if full_url.is_empty():
				continue
			var content_limit := _opt_str(work.get("content_limit", "")).to_lower()
			var content_rating := _opt_str(work.get("content_rating", "")).to_lower()
			var sexual := _opt_float(cover.get("sexual", 0.0))
			var violence := _opt_float(cover.get("violence", 0.0))
			var is_nsfw := content_limit == "nsfw" \
				or content_rating in ["r18", "adult", "nsfw", "18+"] \
				or sexual >= 1.0 or violence >= 1.0
			var display := _opt_str(work.get("display_name", ""))
			var localized_title := ""
			var loc_var: Variant = work.get("localized", null)
			if loc_var is Dictionary:
				var loc := loc_var as Dictionary
				for key: String in ["zh-Hans", "zh-CN", "zh", "zh-Hant", "zh-TW"]:
					if not loc.has(key):
						continue
					var cand := _extract_localized_value(loc[key])
					if not cand.is_empty():
						localized_title = cand
						break
			var title := localized_title if not localized_title.is_empty() else display
			items.append({
				"source": SOURCE_NEXTMOE,
				"source_label": "NextMoe",
				"id": _opt_str(work.get("id", "")),
				"title": title,
				"subtitle": display if display != title else "",
				"thumb_url": full_url,
				"image_url": full_url,
				"nsfw": is_nsfw,
			})
	return {"ok": true, "error": "", "raw_items": items}


static func _parse_steamgriddb_grids(root: Dictionary, game_name: String) -> Dictionary:
	if not bool(root.get("success", false)):
		return {"ok": false, "error": "SteamGridDB 封面列表获取失败。", "items": [], "raw_items": [], "filtered_nsfw": 0}
	var items: Array[Dictionary] = []
	var data_var: Variant = root.get("data", [])
	if data_var is Array:
		for raw: Variant in data_var:
			if not (raw is Dictionary):
				continue
			var grid := raw as Dictionary
			var is_nsfw := bool(grid.get("nsfw", false)) or bool(grid.get("epilepsy", false))
			var full_url := _opt_str(grid.get("url", ""))
			var thumb_url := _opt_str(grid.get("thumb", ""))
			if full_url.is_empty():
				continue
			var w := int(grid.get("width", 0)) if grid.get("width") != null else 0
			var h := int(grid.get("height", 0)) if grid.get("height") != null else 0
			var dims := "%dx%d" % [w, h]
			items.append({
				"source": SOURCE_STEAMGRIDDB,
				"source_label": "SteamGridDB",
				"id": _opt_str(grid.get("id", "")),
				"title": game_name if not game_name.is_empty() else "SteamGridDB 封面",
				"subtitle": dims,
				"thumb_url": thumb_url if not thumb_url.is_empty() else full_url,
				"image_url": full_url,
				"nsfw": is_nsfw,
			})
	return {"ok": true, "error": "", "raw_items": items}
