class_name UrgalMobileLibraryStore
extends RefCounted

## Persistent multi-game library entries, playtime records, appearance, and
## mobile gameplay habit preferences stored in user://.

const DEFAULT_PATH := "user://urgal-library.cfg"
const LEGACY_APPEARANCE := "user://urgal-appearance.cfg"
const VALID_THEMES := ["light", "dark", "system"]
const VALID_CUTOUTS := ["safe_area", "centered_full"]

var path: String
var legacy_appearance_path: String
var large_text := false
var theme_mode := "light"
var keep_screen_on := true
var double_back_exit := false
var cutout_mode := "safe_area"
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
			"play_seconds": maxi(0, int(cfg.get_value(section, "play_seconds", 0))),
			"last_played_unix": maxi(0, int(cfg.get_value(section, "last_played_unix", 0))),
			"added_unix": maxi(0, int(cfg.get_value(section, "added_unix", 0))),
		}


func save_store() -> bool:
	var cfg := ConfigFile.new()
	cfg.set_value("appearance", "large_text", large_text)
	cfg.set_value("appearance", "theme_mode", theme_mode)
	cfg.set_value("habits", "keep_screen_on", keep_screen_on)
	cfg.set_value("habits", "double_back_exit", double_back_exit)
	cfg.set_value("habits", "cutout_mode", cutout_mode)

	var entries := ordered_games()
	cfg.set_value("games", "count", entries.size())
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var section := "game_%d" % i
		cfg.set_value(section, "uri", String(entry.get("uri", "")))
		cfg.set_value(section, "title", String(entry.get("title", "")))
		cfg.set_value(section, "engine_id", String(entry.get("engine_id", "")))
		cfg.set_value(section, "play_seconds", int(entry.get("play_seconds", 0)))
		cfg.set_value(section, "last_played_unix", int(entry.get("last_played_unix", 0)))
		cfg.set_value(section, "added_unix", int(entry.get("added_unix", 0)))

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


func upsert_game(uri: String, title: String, engine_id := "", now_unix := -1, touch_last_played := false) -> Dictionary:
	if uri.is_empty():
		return {}
	var stamp := now_unix if now_unix >= 0 else int(Time.get_unix_time_from_system())
	var entry: Dictionary = games.get(uri, {
		"uri": uri,
		"title": title,
		"engine_id": engine_id,
		"play_seconds": 0,
		"last_played_unix": 0,
		"added_unix": stamp,
	})
	if not title.is_empty():
		entry["title"] = title
	if not engine_id.is_empty():
		entry["engine_id"] = engine_id
	if int(entry.get("added_unix", 0)) <= 0:
		entry["added_unix"] = stamp
	if touch_last_played:
		entry["last_played_unix"] = stamp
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
		"play_seconds": 0,
		"last_played_unix": 0,
		"added_unix": stamp,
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
