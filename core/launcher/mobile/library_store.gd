class_name UrgalMobileLibraryStore
extends RefCounted

## Persistent multi-game library entries, playtime records, per-game VFS patch
## preferences, cover metadata, appearance, and mobile gameplay habit preferences in user://.

const DEFAULT_PATH := "user://urgal-library.cfg"
const LEGACY_APPEARANCE := "user://urgal-appearance.cfg"
const VALID_THEMES := ["light", "dark", "system"]
const VALID_CUTOUTS := ["safe_area", "centered_full"]
const FilterCatalog := preload("res://addons/urgal_core/render/filters/filter_catalog.gd")

var path: String
var legacy_appearance_path: String
var large_text := false
var theme_mode := "light"
var keep_screen_on := true
var double_back_exit := false
var cutout_mode := "safe_area"
var cover_nsfw_filter := true
var steamgriddb_api_key := ""
var games: Dictionary = {} # uri -> Dictionary


func _init(p_path := DEFAULT_PATH, p_legacy_appearance := LEGACY_APPEARANCE) -> void:
	path = p_path
	legacy_appearance_path = p_legacy_appearance


func load_store() -> void:
	games.clear()
	large_text = false
	theme_mode = "light"
	keep_screen_on = true
	double_back_exit = false
	cutout_mode = "safe_area"
	cover_nsfw_filter = true
	steamgriddb_api_key = ""

	var legacy := ConfigFile.new()
	if not legacy_appearance_path.is_empty() and legacy.load(legacy_appearance_path) == OK:
		large_text = bool(legacy.get_value("library", "large", false))

	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return

	large_text = bool(cfg.get_value("appearance", "large_text", large_text))
	var saved_theme := str(cfg.get_value("appearance", "theme_mode", "light"))
	theme_mode = saved_theme if saved_theme in VALID_THEMES else "light"
	keep_screen_on = bool(cfg.get_value("habits", "keep_screen_on", true))
	double_back_exit = bool(cfg.get_value("habits", "double_back_exit", false))
	var saved_cutout := str(cfg.get_value("habits", "cutout_mode", "safe_area"))
	cutout_mode = saved_cutout if saved_cutout in VALID_CUTOUTS else "safe_area"
	cover_nsfw_filter = bool(cfg.get_value("covers", "nsfw_filter", true))
	steamgriddb_api_key = str(cfg.get_value("covers", "steamgriddb_api_key", "")).strip_edges()

	var count := maxi(0, int(cfg.get_value("games", "count", 0)))
	for i in count:
		var section := "game_%d" % i
		if not cfg.has_section(section):
			continue
		var uri := str(cfg.get_value(section, "uri", ""))
		if uri.is_empty():
			continue
		games[uri] = {
			"uri": uri,
			"title": str(cfg.get_value(section, "title", "")),
			"engine_id": str(cfg.get_value(section, "engine_id", "")),
			"game_id": str(cfg.get_value(section, "game_id", "")),
			"play_seconds": maxi(0, int(cfg.get_value(section, "play_seconds", 0))),
			"last_played_unix": maxi(0, int(cfg.get_value(section, "last_played_unix", 0))),
			"added_unix": maxi(0, int(cfg.get_value(section, "added_unix", 0))),
			"disabled_patches": _to_packed_strings(cfg.get_value(section, "disabled_patches", PackedStringArray())),
			"patch_order": _to_packed_strings(cfg.get_value(section, "patch_order", PackedStringArray())),
			"extra_patch_dirs": _to_packed_strings(cfg.get_value(section, "extra_patch_dirs", PackedStringArray())),
			"cover_path": str(cfg.get_value(section, "cover_path", "")),
			"cover_source": str(cfg.get_value(section, "cover_source", "")),
			"filter_preset": str(cfg.get_value(section, "filter_preset", FilterCatalog.PRESET_PASSTHROUGH)),
			"filter_chain": _decode_filter_chain(str(cfg.get_value(section, "filter_chain_json", "[]"))),
		}


func save_store() -> bool:
	var cfg := ConfigFile.new()
	cfg.set_value("appearance", "large_text", large_text)
	cfg.set_value("appearance", "theme_mode", theme_mode)
	cfg.set_value("habits", "keep_screen_on", keep_screen_on)
	cfg.set_value("habits", "double_back_exit", double_back_exit)
	cfg.set_value("habits", "cutout_mode", cutout_mode)
	cfg.set_value("covers", "nsfw_filter", cover_nsfw_filter)
	cfg.set_value("covers", "steamgriddb_api_key", steamgriddb_api_key)

	var entries := ordered_games()
	cfg.set_value("games", "count", entries.size())
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var section := "game_%d" % i
		cfg.set_value(section, "uri", String(entry.get("uri", "")))
		cfg.set_value(section, "title", String(entry.get("title", "")))
		cfg.set_value(section, "engine_id", String(entry.get("engine_id", "")))
		cfg.set_value(section, "game_id", String(entry.get("game_id", "")))
		cfg.set_value(section, "play_seconds", int(entry.get("play_seconds", 0)))
		cfg.set_value(section, "last_played_unix", int(entry.get("last_played_unix", 0)))
		cfg.set_value(section, "added_unix", int(entry.get("added_unix", 0)))
		cfg.set_value(section, "disabled_patches", _to_packed_strings(entry.get("disabled_patches", PackedStringArray())))
		cfg.set_value(section, "patch_order", _to_packed_strings(entry.get("patch_order", PackedStringArray())))
		cfg.set_value(section, "extra_patch_dirs", _to_packed_strings(entry.get("extra_patch_dirs", PackedStringArray())))
		cfg.set_value(section, "cover_path", String(entry.get("cover_path", "")))
		cfg.set_value(section, "cover_source", String(entry.get("cover_source", "")))
		cfg.set_value(section, "filter_preset", String(entry.get("filter_preset", FilterCatalog.PRESET_PASSTHROUGH)))
		cfg.set_value(section, "filter_chain_json", JSON.stringify(FilterCatalog.normalize_chain(entry.get("filter_chain", []))))

	var temp := path + ".new"
	if cfg.save(temp) != OK:
		return false
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
		return false

	if not legacy_appearance_path.is_empty():
		var legacy := ConfigFile.new()
		legacy.set_value("library", "large", large_text)
		legacy.save(legacy_appearance_path)
	return true


func upsert_game(
	uri: String,
	title: String,
	engine_id := "",
	now_unix := -1,
	touch_last_played := false,
	game_id := ""
) -> Dictionary:
	if uri.is_empty():
		return {}
	var stamp := now_unix if now_unix >= 0 else int(Time.get_unix_time_from_system())
	var entry: Dictionary = games.get(uri, {
		"uri": uri,
		"title": title,
		"engine_id": engine_id,
		"game_id": game_id,
		"play_seconds": 0,
		"last_played_unix": 0,
		"added_unix": stamp,
		"disabled_patches": PackedStringArray(),
		"patch_order": PackedStringArray(),
		"extra_patch_dirs": PackedStringArray(),
		"cover_path": "",
		"cover_source": "",
		"filter_preset": FilterCatalog.PRESET_PASSTHROUGH,
		"filter_chain": [],
	})
	if not title.is_empty():
		entry["title"] = title
	if not engine_id.is_empty():
		entry["engine_id"] = engine_id
	if not game_id.is_empty():
		entry["game_id"] = game_id
	if int(entry.get("added_unix", 0)) <= 0:
		entry["added_unix"] = stamp
	if touch_last_played:
		entry["last_played_unix"] = stamp
	if not entry.has("disabled_patches"):
		entry["disabled_patches"] = PackedStringArray()
	if not entry.has("patch_order"):
		entry["patch_order"] = PackedStringArray()
	if not entry.has("extra_patch_dirs"):
		entry["extra_patch_dirs"] = PackedStringArray()
	if not entry.has("cover_path"):
		entry["cover_path"] = ""
	if not entry.has("cover_source"):
		entry["cover_source"] = ""
	if not entry.has("filter_preset"):
		entry["filter_preset"] = FilterCatalog.PRESET_PASSTHROUGH
	if not entry.has("filter_chain"):
		entry["filter_chain"] = []
	games[uri] = entry
	save_store()
	return entry


func record_play_session(uri: String, elapsed_seconds: int, now_unix := -1) -> Dictionary:
	if uri.is_empty():
		return {}
	var stamp := now_unix if now_unix >= 0 else int(Time.get_unix_time_from_system())
	var entry: Dictionary = games.get(uri, {
		"uri": uri,
		"title": "",
		"engine_id": "",
		"game_id": "",
		"play_seconds": 0,
		"last_played_unix": 0,
		"added_unix": stamp,
		"disabled_patches": PackedStringArray(),
		"patch_order": PackedStringArray(),
		"extra_patch_dirs": PackedStringArray(),
		"cover_path": "",
		"cover_source": "",
		"filter_preset": FilterCatalog.PRESET_PASSTHROUGH,
		"filter_chain": [],
	})
	entry["play_seconds"] = maxi(0, int(entry.get("play_seconds", 0))) + maxi(0, elapsed_seconds)
	entry["last_played_unix"] = stamp
	games[uri] = entry
	save_store()
	return entry


func remove_game(uri: String) -> bool:
	if not games.has(uri):
		return false
	var previous: Dictionary = games[uri]
	games.erase(uri)
	if not save_store():
		games[uri] = previous
		return false
	return true


func restore_game(entry: Dictionary) -> bool:
	var uri := String(entry.get("uri", ""))
	if uri.is_empty():
		return false
	games[uri] = entry.duplicate(true)
	return save_store()


func get_game(uri: String) -> Dictionary:
	return games.get(uri, {})


func set_game_cover(uri: String, cover_path: String, cover_source := "") -> bool:
	if not games.has(uri):
		return false
	var entry: Dictionary = games[uri]
	var prev_path := String(entry.get("cover_path", ""))
	var prev_source := String(entry.get("cover_source", ""))
	entry["cover_path"] = cover_path
	entry["cover_source"] = cover_source if (not cover_path.is_empty() or cover_source == "cleared") else ""
	if not save_store():
		entry["cover_path"] = prev_path
		entry["cover_source"] = prev_source
		return false
	return true


func clear_game_cover(uri: String) -> bool:
	return set_game_cover(uri, "", "cleared")


func is_cover_referenced_elsewhere(exclude_uri: String, cover_path: String) -> bool:
	if cover_path.is_empty():
		return false
	for k: String in games.keys():
		if k == exclude_uri:
			continue
		if String(games[k].get("cover_path", "")) == cover_path:
			return true
	return false


func set_cover_nsfw_filter(enabled: bool) -> bool:
	var prev := cover_nsfw_filter
	cover_nsfw_filter = enabled
	if not save_store():
		cover_nsfw_filter = prev
		return false
	return true


func set_steamgriddb_api_key(api_key: String) -> bool:
	var prev := steamgriddb_api_key
	steamgriddb_api_key = api_key.strip_edges()
	if not save_store():
		steamgriddb_api_key = prev
		return false
	return true


func get_patch_options(uri: String, read_root := Callable()) -> Dictionary:
	var entry := get_game(uri)
	var extras := _to_packed_strings(entry.get("extra_patch_dirs", PackedStringArray()))
	var opts := {
		"disabled_ids": _to_packed_strings(entry.get("disabled_patches", PackedStringArray())),
		"priority_order": _to_packed_strings(entry.get("patch_order", PackedStringArray())),
		"extra_dirs": extras,
	}
	if read_root.is_valid():
		var source_uris := {}
		var mapped := PackedStringArray()
		for grant: String in extras:
			var path := String(read_root.call(grant)).strip_edges()
			if path.is_empty():
				path = grant
			mapped.append(path)
			# Removal needs the saved URI, not its mapped read path.
			source_uris.get_or_add(path, grant)
		opts["extra_dirs"] = mapped
		opts["source_uris"] = source_uris
	return opts


func set_patch_enabled(uri: String, patch_id: String, enabled: bool) -> bool:
	if not games.has(uri) or patch_id.is_empty():
		return false
	var entry: Dictionary = games[uri]
	var prev := _to_packed_strings(entry.get("disabled_patches", PackedStringArray()))
	var next := PackedStringArray()
	for pid: String in prev:
		if pid != patch_id:
			next.append(pid)
	if not enabled:
		next.append(patch_id)
	entry["disabled_patches"] = next
	if not save_store():
		entry["disabled_patches"] = prev
		return false
	return true


func move_patch_priority(uri: String, patch_id: String, delta: int, known_ids: PackedStringArray) -> bool:
	if not games.has(uri) or patch_id.is_empty() or delta == 0:
		return false
	var entry: Dictionary = games[uri]
	var prev := _to_packed_strings(entry.get("patch_order", PackedStringArray()))
	var order := PackedStringArray()
	for pid: String in prev:
		if known_ids.has(pid) and not order.has(pid):
			order.append(pid)
	for pid: String in known_ids:
		if not order.has(pid):
			order.append(pid)
	var idx := order.find(patch_id)
	if idx < 0:
		return false
	var target := clampi(idx + delta, 0, order.size() - 1)
	if target == idx:
		return true
	var swapped := order[target]
	order[target] = order[idx]
	order[idx] = swapped
	entry["patch_order"] = order
	if not save_store():
		entry["patch_order"] = prev
		return false
	return true


func add_extra_patch_dir(uri: String, dir_uri: String) -> bool:
	if not games.has(uri) or dir_uri.is_empty():
		return false
	var entry: Dictionary = games[uri]
	var prev := _to_packed_strings(entry.get("extra_patch_dirs", PackedStringArray()))
	if prev.has(dir_uri):
		return true
	var next := prev.duplicate()
	next.append(dir_uri)
	entry["extra_patch_dirs"] = next
	if not save_store():
		entry["extra_patch_dirs"] = prev
		return false
	return true


func remove_extra_patch_dir(uri: String, dir_uri: String) -> bool:
	if not games.has(uri) or dir_uri.is_empty():
		return false
	var entry: Dictionary = games[uri]
	var prev := _to_packed_strings(entry.get("extra_patch_dirs", PackedStringArray()))
	if not prev.has(dir_uri):
		return false
	var next := PackedStringArray()
	for item: String in prev:
		if item != dir_uri:
			next.append(item)
	entry["extra_patch_dirs"] = next
	if not save_store():
		entry["extra_patch_dirs"] = prev
		return false
	return true


func is_patch_dir_referenced_elsewhere(exclude_uri: String, dir_uri: String) -> bool:
	for k: String in games.keys():
		if k == exclude_uri:
			continue
		if k == dir_uri:
			return true
		var extras := _to_packed_strings(games[k].get("extra_patch_dirs", PackedStringArray()))
		if extras.has(dir_uri):
			return true
	return false


func get_filter_config(uri: String) -> Dictionary:
	var entry := get_game(uri)
	var preset := String(entry.get("filter_preset", FilterCatalog.PRESET_PASSTHROUGH))
	if preset.is_empty():
		preset = FilterCatalog.PRESET_PASSTHROUGH
	var chain := FilterCatalog.normalize_chain(entry.get("filter_chain", []))
	if chain.is_empty() and preset != FilterCatalog.PRESET_PASSTHROUGH and preset != FilterCatalog.PRESET_CUSTOM:
		chain = FilterCatalog.preset_chain(preset)
	return {
		"preset": preset,
		"chain": chain,
	}


func get_effective_filter_chain(uri: String) -> Array[Dictionary]:
	var cfg := get_filter_config(uri)
	var raw: Variant = cfg.get("chain", [])
	var out: Array[Dictionary] = []
	if raw is Array:
		for item: Variant in raw:
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


func set_game_filter_preset(uri: String, preset_id: String) -> bool:
	if not games.has(uri):
		return false
	var p := FilterCatalog.get_preset(preset_id)
	var resolved_id := String(p.get("id", FilterCatalog.PRESET_PASSTHROUGH))
	return set_game_filter_chain(uri, FilterCatalog.preset_chain(resolved_id), resolved_id)


func set_game_filter_chain(uri: String, chain: Array, preset_id := FilterCatalog.PRESET_CUSTOM) -> bool:
	if not games.has(uri):
		return false
	var entry: Dictionary = games[uri]
	var prev_preset := String(entry.get("filter_preset", FilterCatalog.PRESET_PASSTHROUGH))
	var prev_chain: Variant = entry.get("filter_chain", [])
	var prev_chain_copy: Array = (prev_chain as Array).duplicate(true) if prev_chain is Array else []
	var normalized := FilterCatalog.normalize_chain(chain)
	entry["filter_preset"] = preset_id if not preset_id.is_empty() else FilterCatalog.PRESET_CUSTOM
	entry["filter_chain"] = normalized
	if not save_store():
		entry["filter_preset"] = prev_preset
		entry["filter_chain"] = prev_chain_copy
		return false
	return true


static func _decode_filter_chain(raw_json: String) -> Array[Dictionary]:
	if raw_json.strip_edges().is_empty():
		return []
	var parsed: Variant = JSON.parse_string(raw_json)
	return FilterCatalog.normalize_chain(parsed)


func ordered_games() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for uri: String in games.keys():
		result.append(games[uri])
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var la := int(a.get("last_played_unix", 0))
		var lb := int(b.get("last_played_unix", 0))
		if la != lb:
			return la > lb
		var aa := int(a.get("added_unix", 0))
		var ab := int(b.get("added_unix", 0))
		if aa != ab:
			return aa > ab
		return String(a.get("title", "")) < String(b.get("title", ""))
	)
	return result


static func _to_packed_strings(raw: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if raw is PackedStringArray or raw is Array:
		for item: Variant in raw:
			var s := str(item).strip_edges()
			if not s.is_empty() and not out.has(s):
				out.append(s)
	return out


static func format_playtime(seconds: int) -> String:
	if seconds <= 0:
		return "尚未游玩"
	if seconds < 60:
		return "不足 1 分钟"
	var total_minutes := int(seconds / 60)
	if total_minutes < 60:
		return "%d 分钟" % total_minutes
	var hours := int(total_minutes / 60)
	var mins := total_minutes % 60
	if mins == 0:
		return "%d 小时" % hours
	return "%d 小时 %d 分钟" % [hours, mins]


static func format_last_played(unix_ts: int, now_unix := -1) -> String:
	if unix_ts <= 0:
		return "未开始"
	var now := now_unix if now_unix >= 0 else int(Time.get_unix_time_from_system())
	var diff := maxi(0, now - unix_ts)
	if diff < 60:
		return "刚刚"
	if diff < 3600:
		return "%d 分钟前" % int(diff / 60)
	if diff < 86400:
		return "%d 小时前" % int(diff / 3600)
	if diff < 86400 * 14:
		return "%d 天前" % int(diff / 86400)
	var dt := Time.get_datetime_dict_from_unix_time(unix_ts)
	return "%04d-%02d-%02d" % [int(dt.year), int(dt.month), int(dt.day)]


static func engine_label(engine_id: String) -> String:
	return engine_id.replace("_", " ").capitalize() if not engine_id.is_empty() else ""
