class_name NoaVFSProvider
extends RefCounted

## UrgalVFS Archive Provider wrapping entis-gls-godot's ArchiveVfs & NoaArchiveReader.
## Bridges Cotopha/EntisGLS .noa archives (including .eri/.mio extension fallback)
## into the unified UrgalVFS layer without mutating original game directories.

const ArchiveVfsScript = preload("res://scripts/archive_vfs.gd")

var archive_vfs: RefCounted = null
var mounted_archives: PackedStringArray = PackedStringArray()


func _init() -> void:
	archive_vfs = ArchiveVfsScript.new()


func mount_game_dir(game_dir: String) -> int:
	mounted_archives.clear()
	if archive_vfs == null:
		return 0
	archive_vfs.call("clear")

	var base := game_dir.rstrip("/")
	var candidates: PackedStringArray = PackedStringArray()
	_collect_noa_files(base, candidates)
	_collect_noa_files(base + "/system", candidates)

	for noa_path in candidates:
		var reader = archive_vfs.call("mount", base, noa_path)
		if reader != null:
			mounted_archives.append(noa_path.get_file())
	return mounted_archives.size()


func mount_single_noa(game_dir: String, noa_filename: String) -> bool:
	if archive_vfs == null:
		return false
	var reader = archive_vfs.call("mount", game_dir, noa_filename)
	if reader != null:
		mounted_archives.append(noa_filename.get_file())
		return true
	return false


func has_entry(rel_path: String) -> bool:
	if archive_vfs == null:
		return false
	var matches: Array = archive_vfs.call("lookup", rel_path)
	return not matches.is_empty()


func read_entry(rel_path: String) -> PackedByteArray:
	if archive_vfs == null:
		return PackedByteArray()
	var res: Dictionary = archive_vfs.call("read", rel_path)
	if bool(res.get("ok", false)) and res.has("bytes"):
		return res["bytes"]
	return PackedByteArray()


func list_entries() -> PackedStringArray:
	var out := PackedStringArray()
	if archive_vfs == null:
		return out
	var idx: Dictionary = archive_vfs.get("vfs_index")
	for k in idx.keys():
		out.append(str(k))
	out.sort()
	return out


static func _collect_noa_files(dir_path: String, out: PackedStringArray) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	while true:
		var fn := d.get_next()
		if fn == "":
			break
		if not d.current_is_dir() and fn.to_lower().ends_with(".noa"):
			out.append(dir_path.rstrip("/") + "/" + fn)
	d.list_dir_end()
