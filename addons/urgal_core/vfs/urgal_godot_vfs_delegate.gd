class_name UrgalGodotVfsDelegate
extends RefCounted

## Read-only Godot FileAccess/DirAccess VFS delegate for UrgalCoreHost.
## Routes Android SAF content:// tree URIs (and optional overlay trees/dirs)
## into native Layer-1 UrgalVfsV1 callbacks while preserving UrgalResourcePath
## traversal and URI-encoding protections.

const ResourcePath := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")

const ERR_ENOENT := "\u0001ENOENT"
const ERR_ENOTDIR := "\u0001ENOTDIR"
const ERR_EIO := "\u0001EIO"
const MAX_OPEN_HANDLES := 256

var _game_dir: String = ""
var _overlay_dir: String = ""
var _next_handle: int = 1
var _open_files: Dictionary = {} # int -> FileAccess


func _init(p_game_dir: String = "", p_overlay_dir: String = "") -> void:
	_game_dir = p_game_dir
	_overlay_dir = p_overlay_dir


func close_all() -> void:
	for id: Variant in _open_files.keys():
		var f: FileAccess = _open_files[id]
		if f != null:
			f.close()
	_open_files.clear()


func get_open_handle_count() -> int:
	return _open_files.size()


func _resolve_path(root: String, rel_path: String) -> String:
	if root.is_empty():
		return ""
	if rel_path.is_empty():
		return root
	return ResourcePath.checked_child(root, rel_path)


func _stat_in_root(root: String, rel_path: String, is_overlay: bool) -> String:
	var full := _resolve_path(root, rel_path)
	if full.is_empty():
		return ""
	if rel_path.is_empty():
		var root_dir := DirAccess.open(full)
		if root_dir != null:
			return "2|0|0|%d" % (1 if is_overlay else 0)
		return ""
	if FileAccess.file_exists(full):
		var f := FileAccess.open(full, FileAccess.READ)
		if f != null:
			var length := f.get_length()
			f.close()
			var mtime_ms := int(FileAccess.get_modified_time(full)) * 1000
			return "1|%d|%d|%d" % [length, mtime_ms, 1 if is_overlay else 0]
	var d := DirAccess.open(full)
	if d != null:
		return "2|0|0|%d" % (1 if is_overlay else 0)
	return ""


func vfs_stat(rel_path: String) -> String:
	if not _overlay_dir.is_empty():
		var ov := _stat_in_root(_overlay_dir, rel_path, true)
		if not ov.is_empty():
			return ov
	return _stat_in_root(_game_dir, rel_path, false)


func vfs_read_dir(rel_path: String) -> String:
	var roots: Array[String] = []
	if not _overlay_dir.is_empty():
		roots.append(_overlay_dir)
	if not _game_dir.is_empty():
		roots.append(_game_dir)

	var found_any_dir := false
	var lines := PackedStringArray()
	var seen := {}

	for root: String in roots:
		var full := _resolve_path(root, rel_path)
		if full.is_empty():
			continue
		var d := DirAccess.open(full)
		if d == null:
			if not found_any_dir and not rel_path.is_empty() and FileAccess.file_exists(full):
				return ERR_ENOTDIR
			continue
		found_any_dir = true
		d.include_hidden = false
		d.include_navigational = false
		if d.list_dir_begin() != OK:
			return ERR_EIO
		while true:
			var name := d.get_next()
			if name.is_empty():
				break
			if name == "." or name == ".." or seen.has(name):
				continue
			if not ResourcePath.is_safe_relative(name):
				continue
			seen[name] = true
			var prefix := "D\t" if d.current_is_dir() else "F\t"
			lines.append(prefix + name)
		d.list_dir_end()

	if not found_any_dir:
		return ERR_ENOENT
	return "\n".join(lines)


func vfs_open(rel_path: String) -> String:
	if rel_path.is_empty():
		return "-21" # -EISDIR
	if _open_files.size() >= MAX_OPEN_HANDLES:
		return "-24" # -EMFILE

	var roots: Array[String] = []
	if not _overlay_dir.is_empty():
		roots.append(_overlay_dir)
	if not _game_dir.is_empty():
		roots.append(_game_dir)

	for root: String in roots:
		var full := _resolve_path(root, rel_path)
		if full.is_empty():
			continue
		if FileAccess.file_exists(full):
			var f := FileAccess.open(full, FileAccess.READ)
			if f == null:
				return "-5" # -EIO
			var length := f.get_length()
			var handle_id := _next_handle
			_next_handle += 1
			_open_files[handle_id] = f
			return "%d|%d" % [handle_id, length]
		if DirAccess.open(full) != null:
			return "-21" # -EISDIR
	return ""


func vfs_read(handle_id: int, count: int) -> PackedByteArray:
	if count <= 0 or not _open_files.has(handle_id):
		return PackedByteArray()
	var f: FileAccess = _open_files[handle_id]
	if f == null:
		return PackedByteArray()
	return f.get_buffer(count)


func vfs_seek(handle_id: int, offset: int) -> int:
	if offset < 0 or not _open_files.has(handle_id):
		return -9 # -EBADF
	var f: FileAccess = _open_files[handle_id]
	if f == null:
		return -9
	f.seek(offset)
	return int(f.get_position())


func vfs_close(handle_id: int) -> void:
	if not _open_files.has(handle_id):
		return
	var f: FileAccess = _open_files[handle_id]
	_open_files.erase(handle_id)
	if f != null:
		f.close()
