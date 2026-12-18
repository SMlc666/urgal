class_name UrgalVFS
extends RefCounted

var _mounts: Array[Dictionary] = []
var _archive_overlays: Dictionary = {} # normalized archive_id -> Array[Dictionary]

func clear() -> void:
	_mounts.clear()
	_archive_overlays.clear()

func mount_directory(mount_point: String, physical_dir: String, priority: int = 0, label: String = "") -> void:
	_mounts.append({
		"kind": "dir",
		"mount_point": _norm_path(mount_point),
		"physical_dir": physical_dir.rstrip("/"),
		"priority": priority,
		"label": label,
	})
	_sort_mounts()

func mount_provider(mount_point: String, provider: RefCounted, priority: int = 10, label: String = "") -> void:
	_mounts.append({
		"kind": "provider",
		"mount_point": _norm_path(mount_point),
		"provider": provider,
		"priority": priority,
		"label": label,
	})
	_sort_mounts()

func mount_archive_overlay(archive_id: String, provider: RefCounted, priority: int = 100, inner_prefix: String = "", label: String = "") -> void:
	var key := _norm_archive_id(archive_id)
	if key == "" or provider == null:
		return
	var list: Array = _archive_overlays.get(key, [])
	list.append({
		"kind": "provider",
		"provider": provider,
		"inner_prefix": _norm_path(inner_prefix),
		"priority": priority,
		"label": label,
	})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) > int(b["priority"])
	)
	_archive_overlays[key] = list

func mount_archive_dir_overlay(archive_id: String, physical_dir: String, priority: int = 100, inner_prefix: String = "", label: String = "") -> void:
	var key := _norm_archive_id(archive_id)
	if key == "" or physical_dir.strip_edges().is_empty():
		return
	var list: Array = _archive_overlays.get(key, [])
	list.append({
		"kind": "dir",
		"physical_dir": physical_dir.rstrip("/"),
		"inner_prefix": _norm_path(inner_prefix),
		"priority": priority,
		"label": label,
	})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) > int(b["priority"])
	)
	_archive_overlays[key] = list

func get_mount_count() -> int:
	return _mounts.size()

func get_archive_overlay_count(archive_id: String = "") -> int:
	if archive_id == "":
		var total := 0
		for key in _archive_overlays.keys():
			total += (_archive_overlays[key] as Array).size()
		return total
	var key := _norm_archive_id(archive_id)
	return (_archive_overlays.get(key, []) as Array).size()

func describe_mounts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m in _mounts:
		out.append({
			"kind": m["kind"],
			"mount_point": m["mount_point"],
			"priority": int(m["priority"]),
			"label": str(m.get("label", "")),
		})
	return out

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

func has_archive_entry(archive_id: String, inner_path: String) -> bool:
	var key := _norm_archive_id(archive_id)
	var norm_inner := _norm_path(inner_path)
	if key == "" or norm_inner == "" or not _archive_overlays.has(key):
		return false
	for ov in (_archive_overlays[key] as Array):
		var rel := _strip_prefix(norm_inner, str(ov.get("inner_prefix", "")))
		if rel == "":
			continue
		if ov["kind"] == "dir":
			var full_p := UrgalResourcePath.child(ov["physical_dir"], rel)
			if not full_p.is_empty() and FileAccess.file_exists(full_p):
				return true
		elif ov["kind"] == "provider":
			var prov: RefCounted = ov["provider"]
			if prov.has_method("has_entry") and prov.call("has_entry", rel):
				return true
	return false

func read_archive_entry(archive_id: String, inner_path: String, limit: int = -1) -> PackedByteArray:
	# Same fail-closed bounded-read contract as read_bytes().
	var key := _norm_archive_id(archive_id)
	var norm_inner := _norm_path(inner_path)
	if key == "" or norm_inner == "" or not _archive_overlays.has(key):
		return PackedByteArray()
	for ov in (_archive_overlays[key] as Array):
		var rel := _strip_prefix(norm_inner, str(ov.get("inner_prefix", "")))
		if rel == "":
			continue
		if ov["kind"] == "dir":
			var full: String = UrgalResourcePath.child(ov["physical_dir"], rel)
			if not full.is_empty() and FileAccess.file_exists(full):
				if limit >= 0:
					var file := FileAccess.open(full, FileAccess.READ)
					if file == null or file.get_length() <= 0 or file.get_length() > limit:
						return PackedByteArray()
					return file.get_buffer(file.get_length())
				return FileAccess.get_file_as_bytes(full)
		elif ov["kind"] == "provider":
			var prov: RefCounted = ov["provider"]
			if prov.has_method("has_entry") and prov.call("has_entry", rel):
				if limit >= 0:
					if not prov.has_method("read_entry_bounded"):
						return PackedByteArray()
					return prov.call("read_entry_bounded", rel, limit)
				return prov.call("read_entry", rel)
	return PackedByteArray()

func list_archive_entries(archive_id: String, prefix: String = "") -> PackedStringArray:
	var key := _norm_archive_id(archive_id)
	var norm_prefix := _norm_path(prefix)
	var seen := {}
	var out := PackedStringArray()
	if key == "" or not _archive_overlays.has(key):
		return out
	for ov in (_archive_overlays[key] as Array):
		var ip: String = str(ov.get("inner_prefix", ""))
		if ov["kind"] == "provider":
			var prov: RefCounted = ov["provider"]
			if prov.has_method("list_entries"):
				for e in prov.call("list_entries"):
					var full := (ip + "/" + str(e)) if ip != "" else str(e)
					if norm_prefix == "" or full.begins_with(norm_prefix):
						if not seen.has(full):
							seen[full] = true
							out.append(full)
		elif ov["kind"] == "dir":
			var rel_entries := PackedStringArray()
			_collect_dir_files(str(ov["physical_dir"]), "", rel_entries)
			for rel_e in rel_entries:
				var full := (ip + "/" + rel_e) if ip != "" else rel_e
				if norm_prefix == "" or full.begins_with(norm_prefix):
					if not seen.has(full):
						seen[full] = true
						out.append(full)
	return out

func list_entries(prefix: String = "") -> PackedStringArray:
	var norm_prefix := _norm_path(prefix)
	var seen := {}
	var out := PackedStringArray()
	for m in _mounts:
		var mp: String = m["mount_point"]
		if m["kind"] == "provider":
			var prov: RefCounted = m["provider"]
			if prov.has_method("list_entries"):
				for e in prov.call("list_entries"):
					var full := (mp + "/" + str(e)) if mp != "" else str(e)
					if norm_prefix == "" or full.begins_with(norm_prefix):
						if not seen.has(full):
							seen[full] = true
							out.append(full)
		elif m["kind"] == "dir":
			var rel_entries := PackedStringArray()
			_collect_dir_files(str(m["physical_dir"]), "", rel_entries)
			for rel_e in rel_entries:
				var full := (mp + "/" + rel_e) if mp != "" else rel_e
				if norm_prefix == "" or full.begins_with(norm_prefix):
					if not seen.has(full):
						seen[full] = true
						out.append(full)
	return out

func _collect_dir_files(root_dir: String, rel_dir: String, out: PackedStringArray) -> void:
	var target := root_dir if rel_dir == "" else UrgalResourcePath.child(root_dir, rel_dir)
	if target.is_empty():
		return
	var da := DirAccess.open(target)
	if da == null:
		return
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if name != "." and name != "..":
			var child_rel := name if rel_dir == "" else (rel_dir + "/" + name)
			if da.current_is_dir():
				_collect_dir_files(root_dir, child_rel, out)
			else:
				out.append(child_rel)
		name = da.get_next()
	da.list_dir_end()

func _sort_mounts() -> void:
	_mounts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) > int(b["priority"])
	)

static func _norm_archive_id(archive_id: String) -> String:
	return _norm_path(archive_id).to_lower()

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
