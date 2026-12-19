extends RefCounted
## Select a game directory and persist only its read-only SAF grant and URI.
## Game data is never copied; save paths remain independently under user://.

const SourcePath = preload("res://scripts/game_resource_path.gd")
const TreeGrant = preload("res://addons/urgal_core/platform/android_tree_grant.gd")
const SELECTION := "user://entis-source.cfg"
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
	return TreeGrant.new(path).selected_root()


static func store_root(uri: String, path := SELECTION) -> bool:
	return TreeGrant.new(path).store_root(uri)


static func has_read_grant(uri: String) -> bool:
	return TreeGrant.new(SELECTION).has_read_grant(uri)


static func remember_tree(uri: String) -> String:
	return TreeGrant.new(SELECTION).remember_tree(uri)
