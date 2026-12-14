class_name UrgalVFS
extends RefCounted

var _mounts: Array[Dictionary] = []

func clear() -> void:
	_mounts.clear()

func mount_directory(mount_point: String, physical_dir: String, priority: int = 0) -> void:
	_mounts.append({
		"kind": "dir",
		"mount_point": _norm_path(mount_point),
		"physical_dir": physical_dir.rstrip("/"),
		"priority": priority,
	})
	_sort_mounts()

func mount_provider(mount_point: String, provider: RefCounted, priority: int = 10) -> void:
	_mounts.append({
		"kind": "provider",
		"mount_point": _norm_path(mount_point),
		"provider": provider,
		"priority": priority,
	})
	_sort_mounts()

func unmount_provider(provider: RefCounted) -> void:
	if provider == null:
		return
	for i in range(_mounts.size() - 1, -1, -1):
		if _mounts[i].get("kind") == "provider" and _mounts[i].get("provider") == provider:
			_mounts.remove_at(i)

func get_mount_count() -> int:
	return _mounts.size()

func exists(virtual_path: String) -> bool:
	var norm := _norm_path(virtual_path)
	for m in _mounts:
		var rel := _strip_prefix(norm, m["mount_point"])
		if rel == "":
			continue
		if m["kind"] == "dir":
			var full_p := UrgalResourcePath.child(m["physical_dir"], rel)
			if not full_p.is_empty() and FileAccess.file_exists(full_p):
				return true
		elif m["kind"] == "provider":
			var prov: RefCounted = m["provider"]
			if prov.has_method("has_entry") and prov.call("has_entry", rel):
				return true
	return false

func read_bytes(virtual_path: String, limit: int = -1) -> PackedByteArray:
	# A limited probe must not allocate an entire unknown resource, or
	# silently fall through to a lower-priority copy when rejected.
	var norm := _norm_path(virtual_path)
	for m in _mounts:
		var rel := _strip_prefix(norm, m["mount_point"])
		if rel == "":
			continue
		if m["kind"] == "dir":
			var full: String = UrgalResourcePath.child(m["physical_dir"], rel)
			if not full.is_empty() and FileAccess.file_exists(full):
				if limit >= 0:
					var file := FileAccess.open(full, FileAccess.READ)
					if file == null or file.get_length() <= 0 or file.get_length() > limit:
						return PackedByteArray()
					return file.get_buffer(file.get_length())
				return FileAccess.get_file_as_bytes(full)
		elif m["kind"] == "provider":
			var prov: RefCounted = m["provider"]
			if prov.has_method("has_entry") and prov.call("has_entry", rel):
				if limit >= 0:
					if not prov.has_method("read_entry_bounded"):
						return PackedByteArray()
					return prov.call("read_entry_bounded", rel, limit)
				return prov.call("read_entry", rel)
	return PackedByteArray()

func list_entries(prefix: String = "") -> PackedStringArray:
	var norm_prefix := _norm_path(prefix)
	var seen := {}
	var out := PackedStringArray()
	for m in _mounts:
		if m["kind"] == "provider":
			var prov: RefCounted = m["provider"]
			if prov.has_method("list_entries"):
				var mp: String = m["mount_point"]
				for e in prov.call("list_entries"):
					var full := (mp + "/" + str(e)) if mp != "" else str(e)
					if norm_prefix == "" or full.begins_with(norm_prefix):
						if not seen.has(full):
							seen[full] = true
							out.append(full)
	return out

func _sort_mounts() -> void:
	_mounts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) > int(b["priority"])
	)

static func _norm_path(p: String) -> String:
	var s := p.replace("\\", "/").strip_edges()
	while s.begins_with("/"):
		s = s.substr(1)
	while s.ends_with("/"):
		s = s.substr(0, s.length() - 1)
	return s

static func _strip_prefix(path: String, mount_point: String) -> String:
	if mount_point == "":
		return path
	if path == mount_point:
		return ""
	var prefix := mount_point + "/"
	if path.begins_with(prefix):
		return path.substr(prefix.length())
	return ""
