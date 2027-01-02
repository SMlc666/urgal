class_name UrgalAndroidTreeGrant
extends RefCounted

## Stores the active tree plus all remembered library trees, keeping existing
## grants intact when switching games and releasing only when explicitly removed.
# The standalone asset-free entry points run without an editor class cache.
const ResourcePath := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")
const JavaValue := preload("android_java_value.gd")
const READ_GRANT := 1 # Android Intent.FLAG_GRANT_READ_URI_PERMISSION
const MAX_GRANTS := 1024
const GRANT_UNKNOWN := -1
const GRANT_ABSENT := 0
const GRANT_PRESENT := 1
var path: String

# The normal mobile host stages exactly one launch on its scene thread.
# Authority and selected-root/library metadata have different lifetimes.
var _stage_serial := 0
var _stage_token := 0
var _stage_uri := ""
var _stage_acquired := false
var _cleanup_pending := false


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


static func _java_bridge() -> Variant:
	return Engine.get_singleton("JavaClassWrapper") if Engine.has_singleton("JavaClassWrapper") else null


static func _java_failed() -> bool:
	var java: Variant = _java_bridge()
	return java == null or java.get_exception() != null


## Unknown permission state is not proof that no prior grant existed.
static func _query_persisted_read_grants(resolver: Variant, java: Variant) -> Variant:
	var result := {}
	if resolver == null or java == null:
		return null
	var permissions: Variant = resolver.getPersistedUriPermissions()
	if permissions == null or java.get_exception() != null:
		return null
	var cursor: Variant = permissions.iterator()
	if cursor == null or java.get_exception() != null:
		return null
	for i in range(MAX_GRANTS + 1):
		var more: Variant = JavaValue.boolean(cursor.hasNext())
		if java.get_exception() != null or not more is bool:
			return null
		if not more:
			return result
		if i == MAX_GRANTS:
			return null
		var permission: Variant = cursor.next()
		if permission == null or java.get_exception() != null:
			return null
		var readable: Variant = JavaValue.boolean(permission.isReadPermission())
		if java.get_exception() != null or not readable is bool:
			return null
		if not readable:
			continue
		var granted: Variant = permission.getUri()
		if granted == null or java.get_exception() != null:
			return null
		var uri: Variant = granted.toString()
		if java.get_exception() != null or not uri is String:
			return null
		if ResourcePath.is_tree(uri):
			result[uri] = true
	return null


static func _collect_persisted_read_grants(resolver: Variant) -> Dictionary:
	var grants: Variant = _query_persisted_read_grants(resolver, _java_bridge())
	return grants if grants is Dictionary else {}


static func _already_persisted(resolver: Variant, uri: String) -> bool:
	return _collect_persisted_read_grants(resolver).has(uri)


func persisted_read_grants() -> Dictionary:
	return _collect_persisted_read_grants(_resolver())


func _permission_state(uri: String) -> int:
	var grants: Variant = _query_persisted_read_grants(_resolver(), _java_bridge())
	if not grants is Dictionary:
		return GRANT_UNKNOWN
	return GRANT_PRESENT if grants.has(uri) else GRANT_ABSENT


func has_read_grant(uri: String) -> bool:
	return ResourcePath.is_tree(uri) and _permission_state(uri) == GRANT_PRESENT


# Transport-only operations; the actual launch transaction below decides
# whether acquisition/release is necessary and when to commit metadata.
func _take_read_permission(uri: String) -> String:
	var resolver: Variant = _resolver()
	var document: Variant = _java_uri(uri)
	if resolver == null or document == null or _java_failed():
		return "系统目录授权不可用。"
	resolver.takePersistableUriPermission(document, READ_GRANT)
	return "无法保留此目录的读取权限。请用系统文件选择器选本机目录。" if _java_failed() else ""


func _release_read_permission(uri: String) -> bool:
	if _permission_state(uri) == GRANT_ABSENT:
		return true
	var resolver: Variant = _resolver()
	var document: Variant = _java_uri(uri)
	if resolver == null or document == null or _java_failed():
		return false
	resolver.releasePersistableUriPermission(document, READ_GRANT)
	return not _java_failed() and _permission_state(uri) == GRANT_ABSENT


func _clear_stage() -> void:
	_stage_token = 0
	_stage_uri = ""
	_stage_acquired = false
	_cleanup_pending = false


## Persist the exact selected tree before native initialization, but leave
## the selected-root and all remembered library roles untouched.
func stage_tree(uri: String) -> Dictionary:
	if _stage_token != 0:
		if not _cleanup_pending or not rollback_staged_tree(_stage_token).is_empty():
			return {"ok": false, "error": "上次目录授权尚未结束，请重试。"}
	if not ResourcePath.is_tree(uri):
		return {"ok": false, "error": "系统目录授权不可用。"}
	var before := _permission_state(uri)
	if before not in [GRANT_ABSENT, GRANT_PRESENT]:
		return {"ok": false, "error": "无法验证现有目录授权，请重试。"}
	_stage_serial += 1
	_stage_token = _stage_serial
	_stage_uri = uri
	_stage_acquired = false
	if before == GRANT_ABSENT:
		var reason := _take_read_permission(uri)
		if not reason.is_empty():
			_clear_stage()
			return {"ok": false, "error": reason}
		# A successful take after a qualified absence belongs to this
		# operation, including the case where subsequent verification fails.
		_stage_acquired = true
		if _permission_state(uri) != GRANT_PRESENT:
			var cleanup := rollback_staged_tree(_stage_token)
			return {"ok": false, "error": "无法确认此次目录读取授权。" + cleanup}
	return {"ok": true, "token": _stage_token}


## A failed commit leaves the stage owned by the caller, so it may close
## the booted player/provider before rolling back its new permission.
func commit_staged_tree(token: int, make_active := true) -> String:
	if token == 0 or token != _stage_token or _cleanup_pending:
		return "目录授权事务已失效。"
	if _permission_state(_stage_uri) != GRANT_PRESENT:
		return "目录读取权限已失效。"
	if not store_tree(_stage_uri, make_active):
		return "无法保存目录选择。已取消本次启动。"
	_clear_stage()
	return ""


## Stale tokens and pre-existing permissions are never released. Retain a
## failed cleanup for a bounded retry when the next launch is attempted.
func rollback_staged_tree(token: int) -> String:
	if token == 0 or token != _stage_token:
		return "目录授权事务已失效。"
	_cleanup_pending = true
	if _stage_acquired and not _release_read_permission(_stage_uri):
		return "此次临时读取权限未能撤回，请重试。"
	_clear_stage()
	return ""


func remember_tree(uri: String, make_active := true) -> String:
	var stage := stage_tree(uri)
	if not stage.ok:
		return String(stage.error)
	var token := int(stage.token)
	var reason := commit_staged_tree(token, make_active)
	if not reason.is_empty():
		reason += rollback_staged_tree(token)
	return reason


func remember_auxiliary_tree(uri: String) -> String:
	return remember_tree(uri, false)


func release_tree(uri: String) -> bool:
	return _remove_tree_role(uri, false)


## The shelf supplies only remaining playable games, never auxiliary patch trees.
## A directory can lose its game role while other entries keep using its grant.
func release_game_tree(uri: String, retain_permission: bool, fallback_games: PackedStringArray) -> bool:
	return _remove_tree_role(uri, retain_permission, fallback_games)


func _remove_tree_role(uri: String, retain_permission: bool, fallback_games: Variant = null) -> bool:
	if not ResourcePath.is_tree(uri) or (_stage_token != 0 and uri == _stage_uri):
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
