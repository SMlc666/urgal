extends SceneTree
## Copy-and-merge transaction. Windows reads the new profile, never a live edit.

const Merge = preload("res://scripts/native_profile_merge.gd")
const Reader = preload("res://scripts/native_save_context.gd")
const Bounded = preload("res://scripts/bounded_file_reader.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3:
		_fail("usage: -- /existing/native-base /NEW-output [--replace=ZERO_BASED_SLOT] /incoming-native-export [...]")
		return
	var base := args[0].simplify_path()
	var dest := args[1].simplify_path()
	var sources: Array[String] = [base]
	var permissions: Array[int] = []
	for i in range(2, args.size()):
		var arg := args[i]
		if arg.begins_with("--replace="):
			var n := arg.trim_prefix("--replace=")
			if not n.is_valid_int() or n != str(int(n)) or int(n) not in range(60) or permissions.has(int(n)):
				_fail("Replacement slots must be unique zero-based indices 0 through 59.")
				return
			permissions.append(int(n))
		else:
			sources.append(arg.simplify_path())
	if sources.size() < 2 or sources.size() > 61 or not _absolute(dest) or not _link_free(dest):
		_fail("Provide an absolute destination and one to 60 single-slot source directories.")
		return
	if DirAccess.dir_exists_absolute(dest) or FileAccess.file_exists(dest):
		_fail("Destination already exists; no files changed.")
		return

	var inventory := _inventory(sources, dest)
	if not inventory.get("ok", false):
		_fail(inventory["error"])
		return
	var catalogs: Array[Dictionary] = inventory["catalogs"]
	var first: Dictionary = catalogs.pop_front()
	var planned := Merge.plan(first, catalogs, permissions)
	if not planned.get("ok", false):
		_fail(planned["error"])
		return
	var files: Dictionary = planned["files"]
	var again := _inventory(sources, dest)
	if not again.get("ok", false) or again["fingerprints"] != inventory["fingerprints"]:
		_fail("A source changed while the merge was prepared; nothing published.")
		return
	if DirAccess.make_dir_absolute(dest) != OK:
		_fail("Destination must be a NEW directory under an existing parent.")
		return
	var keys: Array = files.keys()
	keys.sort()
	keys.erase("system.dat")
	keys.append("system.dat") # Publish the new index last.
	var ok := true
	for name: String in keys:
		if not _write_checked(dest.path_join(name + ".pending"), files[name]):
			ok = false
			break
	if ok:
		for name: String in keys:
			if DirAccess.rename_absolute(dest.path_join(name + ".pending"), dest.path_join(name)) != OK:
				ok = false
				break
	if not ok:
		for name: String in keys:
			for suffix: String in ["", ".pending"]:
				if FileAccess.file_exists(dest.path_join(name + suffix)):
					DirAccess.remove_absolute(dest.path_join(name + suffix))
		DirAccess.remove_absolute(dest)
		_fail("The new profile could not be published; source profiles were not changed.")
		return
	print("PASS native profile merge ", JSON.stringify({
		"selected_zero_based": planned["changed"],
		"replaced_zero_based": planned["replaced"],
		"recovered_from_backup": planned["recovered"],
		"discarded_invalid_backups": planned["discarded_invalid_backups"]
	}))
	quit(0)


func _inventory(sources: Array[String], dest: String) -> Dictionary:
	var catalogs: Array[Dictionary] = []
	var fingerprints: Array[Dictionary] = []
	var seen := {}
	var total := 0
	for dir: String in sources:
		if not _absolute(dir) or not _link_free(dir) or _under(dest, dir) or seen.has(dir):
			return {"ok": false, "error": "Sources must be distinct, link-free absolute directories; output cannot be inside them."}
		seen[dir] = true
		var handle := DirAccess.open(dir)
		if handle == null:
			return {"ok": false, "error": "A source directory is not accessible."}
		var catalog := {}
		var entries := {}
		var names: Array[String] = []
		names.assign(handle.get_files())
		names.append_array(handle.get_directories())
		for leaf: String in names:
			var name := Merge.eligible_filename(leaf)
			if name.is_empty():
				for suffix: String in [".pending", ".tmp"]:
					if leaf.to_lower().ends_with(suffix) and not Merge.eligible_filename(leaf.left(-suffix.length())).is_empty():
						return {"ok": false, "error": "Unfinished save file present; close the game or resolve the pending save first."}
				continue
			if catalog.has(name) or handle.is_link(leaf) or handle.dir_exists(leaf):
				return {"ok": false, "error": "Ambiguous case, link or directory for " + name}
			var loaded := Bounded.read(dir.path_join(leaf), mini(Reader.MAX_BYTES, Merge.MAX_PROFILE_BYTES - total))
			if not loaded.get("ok", false):
				return {"ok": false, "error": "Could not snapshot " + name + " within merge bounds."}
			var bytes: PackedByteArray = loaded["data"]
			catalog[name] = bytes
			total += bytes.size()
			entries[name] = [leaf, _digest(bytes)]
		catalogs.append(catalog)
		fingerprints.append(entries)
	return {"ok": true, "catalogs": catalogs, "fingerprints": fingerprints}


func _link_free(path: String) -> bool:
	var part := path
	while part.get_base_dir() != part:
		var parent := DirAccess.open(part.get_base_dir())
		if parent == null or parent.is_link(part.get_file()):
			return false
		part = part.get_base_dir()
	return true


func _under(path: String, directory: String) -> bool:
	var root := directory.trim_suffix("/")
	return path == root or path.begins_with(root + "/")


func _absolute(path: String) -> bool:
	return path.is_absolute_path() and not path.contains("://")


func _digest(data: PackedByteArray) -> String:
	var hashing := HashingContext.new()
	if hashing.start(HashingContext.HASH_SHA256) != OK or hashing.update(data) != OK:
		return ""
	return hashing.finish().hex_encode()


func _write_checked(path: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.flush()
	var good := f.get_error() == OK
	f.close()
	var observed := Bounded.read(path, Reader.MAX_BYTES)
	return good and observed.get("ok", false) and bytes == observed["data"]


func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
