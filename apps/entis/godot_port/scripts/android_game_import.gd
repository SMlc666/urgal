extends RefCounted
## Select a game directory and persist only its read-only SAF grant and URI.
## Game data is never copied; save paths remain independently under user://.

const SourcePath = preload("res://scripts/game_resource_path.gd")
const SELECTION := "user://entis-source.cfg"
const READ_GRANT := 1 # Android Intent.FLAG_GRANT_READ_URI_PERMISSION
const REQUIRED := [
	"data1.noa", "data2.noa", "sound.noa", "voice.noa",
	"system/frame.noa", "system/option.noa", "system/title.noa", "system/yosuga.csx",
]
const ENTIS_SIGNATURE := "456e7469731a0000"


static func is_usable_root(root: String) -> bool:
	return validate_root(root).is_empty()


static func validate_root(root: String) -> String:
	if root.is_empty() or (SourcePath.is_saf(root) and not SourcePath.is_tree(root)):
		return "请选择解压后的原版游戏目录。"
	for relative: String in REQUIRED:
		# ArchiveVfs.mount and the script loader prefer system/ if present.
		# Keep requiring the four root archives, but also check any file
		# which would shadow one before committing a different tree grant.
		var preferred := "system/" + relative.get_file()
		var has_preferred := FileAccess.file_exists(SourcePath.child(root, preferred))
		if not relative.begins_with("system/"):
			var root_error := _validate_member(root, relative)
			if not root_error.is_empty():
				return root_error
			if not has_preferred:
				continue
		var error := _validate_member(root, preferred if has_preferred else relative.get_file())
		if not error.is_empty():
			return error
	return ""


static func _validate_member(root: String, relative: String) -> String:
	var file := FileAccess.open(SourcePath.child(root, relative), FileAccess.READ)
	if file == null:
		return "无法读取 %s。请选择包含 data1.noa 和 system 的本地目录。" % relative
	var ok := _check_header(file, relative)
	file.close()
	if not ok:
		return "文件格式不匹配或不支持随机读取：%s。请先解压到本机存储。" % relative
	return ""


static func _check_header(file: FileAccess, relative: String) -> bool:
	var length := file.get_length()
	if length < 64 or file.get_buffer(8).hex_encode() != ENTIS_SIGNATURE:
		return false
	var id := file.get_32()
	file.get_32()
	var marker := file.get_buffer(40).get_string_from_ascii()
	# A provider might offer a pipe instead of a seekable local file.
	# Check a real rewind and read, not just directory permission.
	file.seek(length - 1)
	if file.get_position() != length - 1 or file.get_buffer(1).size() != 1:
		return false
	file.seek(0)
	if file.get_buffer(8).hex_encode() != ENTIS_SIGNATURE:
		return false
	if relative.get_extension() == "noa":
		return id == 0x02000400 and marker.begins_with("ERISA-Archive file")
	return relative.get_extension() == "csx" and id == 0xffffffff and marker.begins_with("Cotopha Image file")


static func selected_root(path := SELECTION) -> String:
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
	return uri if SourcePath.is_tree(uri) else ""


static func store_root(uri: String, path := SELECTION) -> bool:
	if not SourcePath.is_tree(uri):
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
	if not SourcePath.is_tree(uri) or not Engine.has_singleton("JavaClassWrapper"):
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


static func has_read_grant(uri: String) -> bool:
	var resolver: Variant = _resolver()
	return resolver != null and SourcePath.is_tree(uri) and _already_persisted(resolver, uri)


static func remember_tree(uri: String) -> String:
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
