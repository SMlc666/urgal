class_name UrgalSaveSandbox
extends RefCounted

const _ResourcePath := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")

var root_dir: String = "user://urgal_saves"
var game_id: String = "default"

func configure(p_game_id: String, p_root_dir: String = "user://urgal_saves") -> Error:
	game_id = _sanitize_id(p_game_id)
	root_dir = p_root_dir.rstrip("/")
	return DirAccess.make_dir_recursive_absolute(get_game_dir())

## No legacy shared profile is imported implicitly: the contents cannot be
## attributed to the currently selected installation.
func configure_installation(engine_id: String, title_id: String, game_root: String,
		save_root: String = "user://urgal_saves", create_directory := true) -> Error:
	if game_root.is_empty() or (_ResourcePath.is_saf(game_root) and not _ResourcePath.is_tree(game_root)):
		return ERR_INVALID_PARAMETER
	game_id = installation_id(engine_id, title_id, game_root)
	root_dir = save_root.rstrip("/")
	# The management screen may locate an offline save without creating it.
	if not create_directory or DirAccess.dir_exists_absolute(get_game_dir()):
		return OK
	return DirAccess.make_dir_recursive_absolute(get_game_dir())


static func installation_id(engine_id: String, title_id: String, game_root: String) -> String:
	var identity := _ResourcePath.canonical(game_root).rstrip("/")
	if _ResourcePath.is_tree(identity):
		var tree := identity.split("/")
		identity = "content://%s/tree/%s" % [tree[2].to_lower(), tree[4].uri_decode().uri_encode()]
	var disc := ("%s
%s
%s" % [engine_id, title_id, identity]).sha256_text().left(32)
	return "%s-%s" % [_sanitize_id(title_id).left(48), disc]


func get_game_dir() -> String:
	return root_dir + "/" + game_id

func get_file_path(filename: String) -> String:
	return get_game_dir() + "/" + filename.get_file()

## Windows product callers can refuse before staging any write when the
## native one-operation replacement was not packaged/loaded.
static func prepared_file_replacement_available() -> bool:
	return OS.get_name() != "Windows" or (ClassDB.class_exists("UrgalCoreHost") \
		and ClassDB.class_has_method("UrgalCoreHost", "replace_file_same_fs"))


## Replace a fully written file without ever removing the destination first.
## Windows Godot 4.7 DirAccess.rename removes the destination before MoveFileW.
## The native operation must therefore replace in one move, or fail closed.
static func replace_prepared_file(from: String, to: String) -> Error:
	if OS.get_name() != "Windows":
		return DirAccess.rename_absolute(from, to)
	if not prepared_file_replacement_available():
		return ERR_UNAVAILABLE
	return ClassDB.class_call_static("UrgalCoreHost", "replace_file_same_fs", ProjectSettings.globalize_path(from),
		ProjectSettings.globalize_path(to))


func write_bytes_atomic(filename: String, data: PackedByteArray) -> Error:
	if filename.is_empty() or filename != filename.get_file() or filename in [".", ".."] \
			or filename.contains("\\"):
		return ERR_INVALID_PARAMETER
	return write_local_bytes_atomic(get_file_path(filename), data)


## Shared local commit for numbered saves, nested restore entries and exported
## backups. Only SAF document targets need a separate provider write.
static func write_local_bytes_atomic(target: String, data: PackedByteArray) -> Error:
	if target.is_empty() or _ResourcePath.is_saf(target) or target.get_file() in ["", ".", ".."]:
		return ERR_INVALID_PARAMETER
	var folder := target.get_base_dir()
	if folder.is_empty():
		return ERR_INVALID_PARAMETER
	if not prepared_file_replacement_available():
		return ERR_UNAVAILABLE
	var err := DirAccess.make_dir_recursive_absolute(folder)
	if err != OK:
		return err
	# Reserve an exclusive direct child directory on the target filesystem.
	# Native replacement also checks the .urgal-save-*/payload.tmp scope.
	# Opening a predictable .tmp with WRITE could truncate another writer.
	var staging := ""
	for attempt in range(8):
		var candidate := folder.path_join(".urgal-save-%d-%d-%d" % [
			OS.get_process_id(), Time.get_ticks_usec(), attempt])
		err = DirAccess.make_dir_absolute(candidate)
		if err == OK:
			staging = candidate
			break
		if err != ERR_ALREADY_EXISTS:
			return err
	if staging.is_empty():
		return ERR_CANT_CREATE
	var tmp := staging.path_join("payload.tmp")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		err = FileAccess.get_open_error()
		if err == OK:
			err = ERR_CANT_OPEN
	else:
		var stored := f.store_buffer(data)
		f.flush()
		err = f.get_error()
		f.close()
		# Godot flush/close return void. Check the closed file as well, since
		# an OS short write can show up only when the buffer gets flushed.
		if err == OK and (not stored or FileAccess.get_size(tmp) != data.size()):
			err = ERR_FILE_CANT_WRITE
	if err == OK:
		err = replace_prepared_file(tmp, target)
	if FileAccess.file_exists(tmp) and DirAccess.remove_absolute(tmp) != OK:
		push_warning("Could not remove an uncommitted save payload")
	if DirAccess.remove_absolute(staging) != OK:
		push_warning("Could not remove an empty save staging directory")
	return err


func read_bytes(filename: String, max_bytes: int = -1) -> PackedByteArray:
	var f := FileAccess.open(get_file_path(filename), FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var length := f.get_length()
	if max_bytes >= 0 and length > max_bytes:
		f.close()
		return PackedByteArray()
	var bytes := f.get_buffer(length)
	f.close()
	return bytes if bytes.size() == length else PackedByteArray()

func has_file(filename: String) -> bool:
	return FileAccess.file_exists(get_file_path(filename))

func list_files() -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(get_game_dir())
	if d == null:
		return out
	d.list_dir_begin()
	while true:
		var fn := d.get_next()
		if fn == "": break
		if not d.current_is_dir() and not fn.ends_with(".tmp"):
			out.append(fn)
	d.list_dir_end()
	out.sort()
	return out

static func _sanitize_id(raw: String) -> String:
	var s := raw.strip_edges().to_lower()
	var out := ""
	for i in range(s.length()):
		var ch := s[i]
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-":
			out += ch
		else:
			out += "_"
	return out if out != "" else "default"
