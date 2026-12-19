class_name UrgalAndroidTreeGrant
extends RefCounted

## Stores only the last selected tree, and keeps its grant until the
## replacement's permission and metadata have both been committed.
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


func selected_root() -> String:
	var metadata := ConfigFile.new()
	# The only metadata saved here is a single directory identifier.
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var length := file.get_length()
	file.close()
	if length <= 0 or length > 16384 or metadata.load(path) != OK:
		return ""
	var uri := str(metadata.get_value("game", "tree", ""))
	return uri if ResourcePath.is_tree(uri) else ""


func store_root(uri: String) -> bool:
	if not ResourcePath.is_tree(uri):
		return false
	var metadata := ConfigFile.new()
	metadata.set_value("game", "tree", uri)
	var temporary := path + ".new"
	if metadata.save(temporary) != OK:
		return false
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path)) == OK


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


static func _already_persisted(resolver: Variant, uri: String) -> bool:
	var permissions: Variant = resolver.getPersistedUriPermissions()
	if permissions == null:
		return false
	var cursor: Variant = permissions.iterator()
	if cursor == null:
		return false
	while cursor.hasNext():
		var permission: Variant = cursor.next()
		if permission != null and permission.isReadPermission():
			var granted: Variant = permission.getUri()
			if granted != null and str(granted.toString()) == uri:
				return true
	return false


func has_read_grant(uri: String) -> bool:
	var resolver: Variant = _resolver()
	return resolver != null and ResourcePath.is_tree(uri) and _already_persisted(resolver, uri)


func remember_tree(uri: String) -> String:
	var resolver: Variant = _resolver()
	var document: Variant = _java_uri(uri)
	if resolver == null or document == null:
		return "系统目录授权不可用。"
	var previous := selected_root()
	var existing := _already_persisted(resolver, uri)
	if not existing:
		resolver.takePersistableUriPermission(document, READ_GRANT)
		if not _already_persisted(resolver, uri):
			return "无法保留此目录的读取权限。请用系统文件选择器选本机目录。"
	if not store_root(uri):
		if not existing:
			resolver.releasePersistableUriPermission(document, READ_GRANT)
		return "无法保存目录选择。原文件和存档都没有改动。"
	if previous != uri and not previous.is_empty() and _already_persisted(resolver, previous):
		var old_document: Variant = _java_uri(previous)
		if old_document != null:
			resolver.releasePersistableUriPermission(old_document, READ_GRANT)
	return ""
