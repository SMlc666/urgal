extends RefCounted
## External font preferences own only metadata, never a persistent font copy.

const PREFS := "user://entis-font.cfg"
const MODE_MISSING := "missing"
const MODE_REPLACE := "replace"
const FACE_GOTHIC := "ms pgothic"
const FACE_MINCHO := "ms mincho"
const MAX_FONT_BYTES := 64 * 1024 * 1024
const MAX_LOCATION := 4096
const MAX_FACES := 64
const READ_GRANT := 1 # Intent.FLAG_GRANT_READ_URI_PERMISSION
const SETTINGS_VERSION := 1

static var _loaded := false
static var _settings: Dictionary = {}
static var _catalog: Dictionary = {}
static var _font: Font
static var _warning := ""
static var _revision := 0


static func revision() -> int:
	return _revision


static func settings() -> Dictionary:
	_ensure_loaded()
	return _settings.duplicate()


static func warning() -> String:
	_ensure_loaded()
	return _warning


static func catalog() -> Dictionary:
	_ensure_loaded()
	return _catalog.duplicate()


static func fallback_font() -> Font:
	_ensure_loaded()
	return _font if _settings.get("mode", "") == MODE_MISSING else null


static func replacement_font(family: String) -> Font:
	_ensure_loaded()
	if _settings.get("mode", "") == MODE_REPLACE and _settings.get("family", "") == family:
		return _font
	return null


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_settings = read_settings()
	if _settings.is_empty():
		return
	# Android may revoke access, or the selected document may move. Nothing in
	# the boot or game path depends on this optional resource being available.
	var location: String = _settings["location"]
	if OS.has_feature("android") and not _has_read_grant(location):
		_warning = "字体的读取权限已失效，正在使用默认字体。"
		return
	_catalog = read_font(location)
	_font = font_at(_catalog, _settings["face"])
	if _font == null:
		_warning = "所选字体或字型无法读取，正在使用默认字体。"
		_catalog.clear()


static func is_document_uri(location: String) -> bool:
	# A document may be returned below a tree, but a bare tree must never be
	# selected or persisted here. Android exposes the provider path encoded.
	if location.length() > MAX_LOCATION or not location.begins_with("content://") or location.contains("?") or location.contains("#"):
		return false
	var parts := location.trim_prefix("content://").split("/", true)
	return not parts[0].is_empty() and (
		(parts.size() == 3 and parts[1] == "document" and not parts[2].is_empty()) or
		(parts.size() == 5 and parts[1] == "tree" and not parts[2].is_empty() and parts[3] == "document" and not parts[4].is_empty()))


static func _usable_location(location: String) -> bool:
	if location.is_empty() or location.length() > MAX_LOCATION or location.contains("\n") or location.contains("\r"):
		return false
	if OS.has_feature("android"):
		return is_document_uri(location)
	# Treat desktop locations as local file paths, not protocols/resources.
	return location.is_absolute_path() and not location.contains("://") and location.get_extension().to_lower() in ["ttf", "otf", "ttc"]


static func read_font(location: String) -> Dictionary:
	if not _usable_location(location):
		return {"error": "请选择一个 TTF、OTF 或 TTC 字体文件。"}
	var file := FileAccess.open(location, FileAccess.READ)
	if file == null:
		return {"error": "无法读取字体，请重新选择本机上的文件。"}
	var length := file.get_length()
	if length < 12 or length > MAX_FONT_BYTES:
		file.close()
		return {"error": "字体大小不支持（上限 64 MiB），或文件无法随机读取。"}
	var header := file.get_buffer(12)
	var format := header.slice(0, 4).hex_encode()
	if header.size() != 12 or not format in ["00010000", "4f54544f", "74727565", "74746366"]:
		file.close()
		return {"error": "所选文件不是有效的 TTF、OTF 或 TTC 字体。"}
	var count := 1
	if format == "74746366":
		count = (int(header[8]) << 24) | (int(header[9]) << 16) | (int(header[10]) << 8) | int(header[11])
		if count < 1 or count > MAX_FACES or 12 + count * 4 > length:
			file.close()
			return {"error": "字体集合的字型数量不支持。"}
	file.seek(0)
	var bytes := file.get_buffer(length)
	file.close()
	if bytes.size() != length or bytes.slice(0, 12) != header:
		return {"error": "字体无法完整读取，请选择本机上的文件。"}
	var font := FontFile.new()
	font.allow_system_fallback = false
	font.data = bytes
	if font.get_face_count() != count:
		return {"error": "无法解析此字体，或字体集合已损坏。"}
	var faces: Array[String] = []
	for index in count:
		var selected := _face(bytes, index)
		var family := selected.get_font_name()
		var style := selected.get_font_style_name()
		faces.append(("%s · %s" % [family, style] if not style.is_empty() else family) if not family.is_empty() else "")
	if not faces.any(func(name: String) -> bool: return not name.is_empty()):
		return {"error": "字体未包含可显示的字型。"}
	return {"bytes": bytes, "faces": faces, "location": location}


static func _face(bytes: PackedByteArray, index: int) -> FontFile:
	# Create the face before assigning font bytes. Pinned Godot opens face
	# zero if its cache sees TTC bytes before its selected index is set.
	# PackedByteArray data remains logically immutable and copy-on-write.
	var result := FontFile.new()
	result.set_face_index(0, index)
	result.data = bytes
	result.allow_system_fallback = false
	return result


static func font_at(data: Dictionary, index: int) -> Font:
	var faces: Array = data.get("faces", [])
	if index < 0 or index >= faces.size() or str(faces[index]).is_empty():
		return null
	return _face(data["bytes"], index)


static func read_settings(path := PREFS) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var length := file.get_length()
	file.close()
	var config := ConfigFile.new()
	if length <= 0 or length > 16384 or config.load(path) != OK:
		return {}
	var value := {
		"location": config.get_value("font", "location", ""),
		"face": config.get_value("font", "face", -1),
		"mode": config.get_value("font", "mode", ""),
		"family": config.get_value("font", "family", ""),
	}
	return value if config.get_value("font", "version", 0) == SETTINGS_VERSION and _valid_settings(value) else {}


static func _valid_settings(value: Dictionary) -> bool:
	if not value.get("location") is String or not _usable_location(value["location"]):
		return false
	if not value.get("face") is int or value["face"] < 0 or value["face"] >= MAX_FACES:
		return false
	return (value.get("mode") in [MODE_MISSING, MODE_REPLACE]
		and value.get("family") in [FACE_GOTHIC, FACE_MINCHO])


static func _store(value: Dictionary, path := PREFS) -> bool:
	var config := ConfigFile.new()
	config.set_value("font", "version", SETTINGS_VERSION)
	for key: String in value:
		config.set_value("font", key, value[key])
	var temporary := path + ".new"
	if config.save(temporary) != OK:
		return false
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path)) == OK


static func save_font(data: Dictionary, index: int, mode: String, family: String) -> String:
	_ensure_loaded()
	var next := {"location": data.get("location", ""), "face": index, "mode": mode, "family": family}
	var selected := font_at(data, index)
	if selected == null or not _valid_settings(next):
		return "没有可保存的字体，请检查字型。"
	var location: String = next["location"]
	var acquired := false
	if OS.has_feature("android") and not _has_read_grant(location):
		var resolver: Variant = _resolver()
		var uri: Variant = _java_uri(location)
		if resolver == null or uri == null:
			return "此设备无法保留字体读取权限。"
		resolver.takePersistableUriPermission(uri, READ_GRANT)
		acquired = _has_read_grant(location)
		if not acquired:
			return "无法保留读取权限，请在系统文件选择器中选择本机字体。"
	if not _store(next):
		if acquired:
			_release_read_grant(location)
		return "无法保存字体设置，已保留原设置。"
	var previous := str(_settings.get("location", ""))
	if previous != location:
		_release_read_grant(previous)
	_settings = next
	_catalog = data.duplicate()
	_font = selected
	_warning = ""
	_revision += 1
	return ""


static func reset_font() -> String:
	_ensure_loaded()
	var error := DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS)) if FileAccess.file_exists(PREFS) else OK
	if error != OK:
		return "无法重置字体设置，已保留原设置。"
	_release_read_grant(str(_settings.get("location", "")))
	_settings.clear()
	_catalog.clear()
	_font = null
	_warning = ""
	_revision += 1
	return ""


static func _resolver() -> Variant:
	if not OS.has_feature("android") or not Engine.has_singleton("AndroidRuntime"):
		return null
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	return activity.getContentResolver() if activity != null else null


static func _java_uri(location: String) -> Variant:
	if not is_document_uri(location) or not Engine.has_singleton("JavaClassWrapper"):
		return null
	var uri_class: Variant = Engine.get_singleton("JavaClassWrapper").wrap("android.net.Uri")
	return uri_class.parse(location) if uri_class != null else null


static func _has_read_grant(location: String) -> bool:
	if not is_document_uri(location):
		return false
	var resolver: Variant = _resolver()
	if resolver == null:
		return false
	var permissions: Variant = resolver.getPersistedUriPermissions()
	if permissions == null:
		return false
	var cursor: Variant = permissions.iterator()
	if cursor == null:
		return false
	while cursor.hasNext():
		var permission: Variant = cursor.next()
		if permission != null and permission.isReadPermission():
			var uri: Variant = permission.getUri()
			if uri != null and str(uri.toString()) == location:
				return true
	return false


static func _release_read_grant(location: String) -> void:
	if not OS.has_feature("android") or not _has_read_grant(location):
		return
	var resolver: Variant = _resolver()
	var uri: Variant = _java_uri(location)
	if resolver != null and uri != null:
		resolver.releasePersistableUriPermission(uri, READ_GRANT)
