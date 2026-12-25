class_name UrgalAndroidTreeGrant
extends RefCounted

## Stores the active tree plus all remembered library trees, keeping existing
## grants intact when switching games and releasing only when explicitly removed.
# The standalone asset-free entry points run without an editor class cache.
const ResourcePath := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")
const READ_GRANT := 1 # Android Intent.FLAG_GRANT_READ_URI_PERMISSION
var path: String


func _init(p_path := "user://urgal-source.cfg") -> void:
	path = p_path


static func is_document_uri(location: String) -> bool:
	if location.length() > 4096 or not location.begins_with("content://") \
			or location.contains("?") or location.contains("#") or location.contains("\\"):
		return false
	var parts := location.trim_prefix("content://").split("/", true)
	return not parts[0].is_empty() and (
		(parts.size() == 3 and parts[1] == "document" and not parts[2].is_empty()) or
		(parts.size() == 5 and parts[1] == "tree" and not parts[2].is_empty()
			and parts[3] == "document" and not parts[4].is_empty()))


func _load_config() -> ConfigFile:
	var metadata := ConfigFile.new()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return metadata
	var length := file.get_length()
	file.close()
	if length <= 0 or length > 65536 or metadata.load(path) != OK:
		return ConfigFile.new()
	return metadata


func _save_config(metadata: ConfigFile) -> bool:
	var temporary := path + ".new"
	if metadata.save(temporary) != OK:
		return false
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary))
		return false
	return true


func selected_root() -> String:
	var metadata := _load_config()
	var uri := str(metadata.get_value("game", "tree", ""))
	return uri if ResourcePath.is_tree(uri) else ""


func remembered_trees() -> PackedStringArray:
	var metadata := _load_config()
	var result := PackedStringArray()
	var seen := {}
	var active := str(metadata.get_value("game", "tree", ""))
	if ResourcePath.is_tree(active):
		result.append(active)
		seen[active] = true
	var stored: Variant = metadata.get_value("game", "trees", PackedStringArray())
	if stored is PackedStringArray or stored is Array:
		for raw: Variant in stored:
			var uri := str(raw)
			if ResourcePath.is_tree(uri) and not seen.has(uri):
				result.append(uri)
				seen[uri] = true
	return result


func store_root(uri: String) -> bool:
	return store_tree(uri, true)


func store_tree(uri: String, make_active := true) -> bool:
	if not ResourcePath.is_tree(uri):
		return false
	var trees := remembered_trees()
	if not trees.has(uri):
		trees.append(uri)
	return _save_tree_state(uri if make_active else selected_root(), trees)


func _save_tree_state(active: String, trees: PackedStringArray) -> bool:
	var metadata := ConfigFile.new()
	if not active.is_empty():
		metadata.set_value("game", "tree", active)
	metadata.set_value("game", "trees", trees)
	return _save_config(metadata)


static func _resolver() -> Variant:
	if not OS.has_feature("android") or not Engine.has_singleton("AndroidRuntime"):
		return null
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	return activity.getContentResolver() if activity != null else null


static func _java_uri(uri: String) -> Variant:
	if not ResourcePath.is_tree(uri) or not Engine.has_singleton("JavaClassWrapper"):
		return null
	var uri_class: Variant = Engine.get_singleton("JavaClassWrapper").wrap("android.net.Uri")
	return uri_class.parse(uri) if uri_class != null else null


static func _collect_persisted_read_grants(resolver: Variant) -> Dictionary:
	var result := {}
	if resolver == null:
		return result
	var permissions: Variant = resolver.getPersistedUriPermissions()
	if permissions == null:
		return result
	var cursor: Variant = permissions.iterator()
	if cursor == null:
		return result
	while cursor.hasNext():
		var permission: Variant = cursor.next()
		if permission != null and permission.isReadPermission():
			var granted: Variant = permission.getUri()
			if granted != null:
				var uri := str(granted.toString())
				if ResourcePath.is_tree(uri):
					result[uri] = true
	return result


static func _already_persisted(resolver: Variant, uri: String) -> bool:
	return _collect_persisted_read_grants(resolver).has(uri)


func persisted_read_grants() -> Dictionary:
	return _collect_persisted_read_grants(_resolver())


func has_read_grant(uri: String) -> bool:
	var resolver: Variant = _resolver()
	return resolver != null and ResourcePath.is_tree(uri) and _already_persisted(resolver, uri)


func remember_tree(uri: String, make_active := true) -> String:
	var resolver: Variant = _resolver()
	var document: Variant = _java_uri(uri)
	if resolver == null or document == null:
		return "系统目录授权不可用。"
	var existing := _already_persisted(resolver, uri)
	if not existing:
		resolver.takePersistableUriPermission(document, READ_GRANT)
		if not _already_persisted(resolver, uri):
			return "无法保留此目录的读取权限。请用系统文件选择器选本机目录。"
	if not store_tree(uri, make_active):
		if not existing:
			resolver.releasePersistableUriPermission(document, READ_GRANT)
		return "无法保存目录选择。原文件和存档都没有改动。"
	return ""


func remember_auxiliary_tree(uri: String) -> String:
	return remember_tree(uri, false)


func release_tree(uri: String) -> bool:
	return _remove_tree_role(uri, false)


## The shelf supplies only remaining playable games, never auxiliary patch trees.
## A directory can lose its game role while other entries keep using its grant.
func release_game_tree(uri: String, retain_permission: bool, fallback_games: PackedStringArray) -> bool:
	return _remove_tree_role(uri, retain_permission, fallback_games)


func _remove_tree_role(uri: String, retain_permission: bool, fallback_games: Variant = null) -> bool:
	if not ResourcePath.is_tree(uri):
		return false
	var kept := remembered_trees()
	if not retain_permission:
		var at := kept.find(uri)
		if at >= 0:
			kept.remove_at(at)
	var next_active := selected_root()
	if next_active == uri:
		next_active = ""
		var eligible: PackedStringArray = kept if fallback_games == null else fallback_games
		for item: String in eligible:
			if item != uri and kept.has(item):
				next_active = item
				break
	if not _save_tree_state(next_active, kept):
		return false
	if not retain_permission:
		var resolver: Variant = _resolver()
		if resolver != null and _already_persisted(resolver, uri):
			var doc: Variant = _java_uri(uri)
			if doc != null:
				resolver.releasePersistableUriPermission(doc, READ_GRANT)
	return true
