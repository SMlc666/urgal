class_name UrgalSaveSandbox
extends RefCounted

var root_dir: String = "user://urgal_saves"
var game_id: String = "default"

func configure(p_game_id: String, p_root_dir: String = "user://urgal_saves") -> void:
	game_id = _sanitize_id(p_game_id)
	root_dir = p_root_dir.rstrip("/")
	DirAccess.make_dir_recursive_absolute(get_game_dir())

func get_game_dir() -> String:
	return root_dir + "/" + game_id

func get_file_path(filename: String) -> String:
	return get_game_dir() + "/" + filename.get_file()

func write_bytes_atomic(filename: String, data: PackedByteArray) -> Error:
	DirAccess.make_dir_recursive_absolute(get_game_dir())
	var target := get_file_path(filename)
	var tmp := target + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(data)
	f.flush()
	f.close()
	var err := DirAccess.rename_absolute(tmp, target)
	if err != OK:
		var f2 := FileAccess.open(target, FileAccess.WRITE)
		if f2 == null:
			return FileAccess.get_open_error()
		f2.store_buffer(data)
		f2.flush()
		f2.close()
		DirAccess.remove_absolute(tmp)
	return OK

func read_bytes(filename: String) -> PackedByteArray:
	var target := get_file_path(filename)
	if not FileAccess.file_exists(target):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(target)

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
