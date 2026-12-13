extends RefCounted
## The Android player shares a single read-only font face between hosts.
## Keep the user's font inside the app. No document URI/grant or save mutation.
const BUNDLED := "res://assets/fonts/NotoSansCJKjp-Regular.rawfont"
const LOCAL := "user://urgal-reader-font.bin"
const MAX_BYTES := 32 * 1024 * 1024
const SAMPLE := "クリス。今も、雨が降っていますか？"
static var _local_path := LOCAL
static var _loaded := false
static var _base: FontFile
static var _custom: FontFile
static var warning := ""


static func load_once() -> void:
	if _loaded:
		return
	_loaded = true
	_base = decode(read_bytes(BUNDLED))
	if _base == null:
		warning = "此安装包未包含日文字体，请选择本机字体。"
	if FileAccess.file_exists(_local_path):
		_custom = decode(read_bytes(_local_path))
		if _custom == null:
			warning = "保存的字体无法读取，已改用默认字体。"


static func bundled() -> FontFile:
	load_once()
	return _base


static func selected() -> FontFile:
	load_once()
	return _custom


static func stack(preferred: Font) -> Array[Font]:
	var result: Array[Font] = []
	if preferred != null:
		result.append(preferred)
	if bundled() != null and _base != preferred:
		result.append(_base)
	return result


static func read_bytes(path: String) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var size := file.get_length()
	if size < 12 or size > MAX_BYTES:
		return PackedByteArray()
	var data := file.get_buffer(size)
	return data if data.size() == size else PackedByteArray()


static func _be(data: PackedByteArray, at: int) -> int:
	return (int(data[at]) << 24) | (int(data[at + 1]) << 16) | (int(data[at + 2]) << 8) | data[at + 3]


static func decode(data: PackedByteArray) -> FontFile:
	# Only standalone TrueType or OpenType. Reject partial or out-of-range
	# SFNT tables before giving bytes to the platform's font parser.
	if data.size() < 12 or data.size() > MAX_BYTES or _be(data, 0) not in [0x10000, 0x4f54544f]:
		return null
	var count := (int(data[4]) << 8) | data[5]
	if count > 256 or 12 + 16 * count > data.size():
		return null
	var tags := {}
	for i in count:
		var at := 12 + i * 16
		var tag := data.slice(at, at + 4).get_string_from_ascii()
		var offset := _be(data, at + 8)
		var length := _be(data, at + 12)
		if tags.has(tag) or offset < 12 + 16 * count or offset + length > data.size():
			return null
		tags[tag] = length
	if not tags.has_all(["head", "cmap", "name", "maxp"]) or not (tags.has("glyf") or tags.has("CFF ") or tags.has("CFF2")):
		return null
	var face := FontFile.new()
	face.allow_system_fallback = false
	# Hy copies atlas pixels into a fixed 640 × 480 CPU image, before
	# the final fit to the Android viewport. Never scale twice for DPI.
	face.oversampling = 1.0
	face.data = data
	if face.get_face_count() != 1 or face.get_font_name().is_empty():
		return null
	for ch in "あア雨":
		if not face.has_char(ch.unicode_at(0)):
			return null
	return face


static func commit(face: FontFile) -> bool:
	load_once()
	var path := ProjectSettings.globalize_path(_local_path)
	if face == null:
		if FileAccess.file_exists(_local_path) and DirAccess.remove_absolute(path) != OK:
			return false
	else:
		var temp := path + ".new"
		var file := FileAccess.open(temp, FileAccess.WRITE)
		if file == null:
			return false
		var ok := file.store_buffer(face.data)
		file.close()
		if not ok or read_bytes(temp) != face.data or DirAccess.rename_absolute(temp, path) != OK:
			DirAccess.remove_absolute(temp)
			return false
	_custom = face
	warning = "" if _base != null or face != null else "此安装包未包含日文字体，请选择本机字体。"
	return true
