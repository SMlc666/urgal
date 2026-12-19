class_name UrgalVFS
extends RefCounted

const MAX_DIRECTORY_ENUM_DEPTH := 64

var _mounts: Array[Dictionary] = []
var _archive_overlays: Dictionary = {} # normalized archive_id -> Array[Dictionary]
var _mount_seq: int = 0

func clear() -> void:
	_mounts.clear()
	_archive_overlays.clear()
	_mount_seq = 0

func mount_directory(mount_point: String, physical_dir: String, priority: int = 0, label: String = "") -> void:
	var clean_dir := _clean_dir(physical_dir)
	if clean_dir.is_empty():
		return
	var norm_mp := _norm_mount_point(mount_point)
	if not mount_point.strip_edges().is_empty() and norm_mp.is_empty():
		return
	_mount_seq += 1
	_mounts.append({
		"kind": "dir",
		"mount_point": norm_mp,
		"physical_dir": clean_dir,
		"priority": priority,
		"seq": _mount_seq,
		"label": label,
	})
	_sort_mounts()

func mount_provider(mount_point: String, provider: RefCounted, priority: int = 10, label: String = "") -> void:
	if provider == null:
		return
	var norm_mp := _norm_mount_point(mount_point)
	if not mount_point.strip_edges().is_empty() and norm_mp.is_empty():
		return
	_mount_seq += 1
	_mounts.append({
		"kind": "provider",
		"mount_point": norm_mp,
		"provider": provider,
		"priority": priority,
		"seq": _mount_seq,
		"label": label,
	})
	_sort_mounts()

func mount_archive_overlay(archive_id: String, provider: RefCounted, priority: int = 100, inner_prefix: String = "", label: String = "") -> void:
	var key := _norm_archive_id(archive_id)
	if key == "" or provider == null:
		return
	var norm_ip := _norm_mount_point(inner_prefix)
	if not inner_prefix.strip_edges().is_empty() and norm_ip.is_empty():
		return
	_mount_seq += 1
	var list: Array = _archive_overlays.get(key, [])
	list.append({
		"kind": "provider",
		"provider": provider,
		"inner_prefix": norm_ip,
		"priority": priority,
		"seq": _mount_seq,
		"label": label,
	})
	_sort_priority_list(list)
	_archive_overlays[key] = list

func mount_archive_dir_overlay(archive_id: String, physical_dir: String, priority: int = 100, inner_prefix: String = "", label: String = "") -> void:
	var key := _norm_archive_id(archive_id)
	var clean_dir := _clean_dir(physical_dir)
	if key == "" or clean_dir.is_empty():
		return
	var norm_ip := _norm_mount_point(inner_prefix)
	if not inner_prefix.strip_edges().is_empty() and norm_ip.is_empty():
		return
	_mount_seq += 1
	var list: Array = _archive_overlays.get(key, [])
	list.append({
		"kind": "dir",
		"physical_dir": clean_dir,
		"inner_prefix": norm_ip,
		"priority": priority,
		"seq": _mount_seq,
		"label": label,
	})
	_sort_priority_list(list)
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
	if norm.is_empty():
		return false
	for m in _mounts:
		var rel := _strip_prefix(norm, m["mount_point"])
		if rel == "":
			continue
		if m["kind"] == "dir":
			var full_p := UrgalResourcePath.checked_child(m["physical_dir"], rel)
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
	if norm.is_empty():
		return PackedByteArray()
	for m in _mounts:
		var rel := _strip_prefix(norm, m["mount_point"])
		if rel == "":
			continue
		if m["kind"] == "dir":
			var full: String = UrgalResourcePath.checked_child(m["physical_dir"], rel)
			if not full.is_empty() and FileAccess.file_exists(full):
				if limit >= 0:
					return _read_bounded_file(full, limit)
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
			var full_p := UrgalResourcePath.checked_child(ov["physical_dir"], rel)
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
			var full: String = UrgalResourcePath.checked_child(ov["physical_dir"], rel)
			if not full.is_empty() and FileAccess.file_exists(full):
				if limit >= 0:
					return _read_bounded_file(full, limit)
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
	var norm_prefix := _norm_mount_point(prefix)
	var seen := {}
	var out := PackedStringArray()
	if key == "" or not _archive_overlays.has(key):
		return out
	if not prefix.strip_edges().is_empty() and norm_prefix.is_empty():
		return out
	for ov in (_archive_overlays[key] as Array):
		var ip: String = str(ov.get("inner_prefix", ""))
		if ov["kind"] == "provider":
			var prov: RefCounted = ov["provider"]
			if prov.has_method("list_entries"):
				for e in prov.call("list_entries"):
					var rel := _norm_path(str(e))
					if rel.is_empty():
						continue
					var full := (ip + "/" + rel) if ip != "" else rel
					if _matches_prefix(full, norm_prefix) and not seen.has(full):
						seen[full] = true
						out.append(full)
		elif ov["kind"] == "dir":
			var rel_entries := PackedStringArray()
			_collect_dir_files(str(ov["physical_dir"]), "", rel_entries)
			for rel_e in rel_entries:
				var full := (ip + "/" + rel_e) if ip != "" else rel_e
				if _matches_prefix(full, norm_prefix) and not seen.has(full):
					seen[full] = true
					out.append(full)
	return out

func list_entries(prefix: String = "") -> PackedStringArray:
	var norm_prefix := _norm_mount_point(prefix)
	var seen := {}
	var out := PackedStringArray()
	if not prefix.strip_edges().is_empty() and norm_prefix.is_empty():
		return out
	for m in _mounts:
		var mp: String = m["mount_point"]
		if m["kind"] == "provider":
			var prov: RefCounted = m["provider"]
			if prov.has_method("list_entries"):
				for e in prov.call("list_entries"):
					var rel := _norm_path(str(e))
					if rel.is_empty():
						continue
					var full := (mp + "/" + rel) if mp != "" else rel
					if _matches_prefix(full, norm_prefix) and not seen.has(full):
						seen[full] = true
						out.append(full)
		elif m["kind"] == "dir":
			var rel_entries := PackedStringArray()
			_collect_dir_files(str(m["physical_dir"]), "", rel_entries)
			for rel_e in rel_entries:
				var full := (mp + "/" + rel_e) if mp != "" else rel_e
				if _matches_prefix(full, norm_prefix) and not seen.has(full):
					seen[full] = true
					out.append(full)
	return out

static func _read_bounded_file(path: String, limit: int) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var length := file.get_length()
	if length < 0 or length > limit:
		return PackedByteArray()
	var data := file.get_buffer(length)
	return data if data.size() == length else PackedByteArray()


func _collect_dir_files(root_dir: String, rel_dir: String, out: PackedStringArray, depth: int = 0) -> void:
	if depth >= MAX_DIRECTORY_ENUM_DEPTH or UrgalResourcePath.is_saf(root_dir):
		# Android SAF tree enumeration requires the platform SAF enumerator rather than DirAccess.open.
		return
	var target := UrgalResourcePath.checked_directory(root_dir) if rel_dir == "" \
		else UrgalResourcePath.checked_child(root_dir, rel_dir)
	if target.is_empty():
		return
	var da := DirAccess.open(target)
	if da == null:
		return
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if name != "." and name != ".." and not da.is_link(name):
			var child_rel := name if rel_dir == "" else (rel_dir + "/" + name)
			if da.current_is_dir():
				_collect_dir_files(root_dir, child_rel, out, depth + 1)
			else:
				var norm := _norm_path(child_rel)
				# Desktop DirAccess checks the link above; Android local
				# listings need the same native check as actual reads.
				if not norm.is_empty() and (not OS.has_feature("android") \
						or not UrgalResourcePath.checked_child(root_dir, child_rel).is_empty()):
					out.append(norm)
		name = da.get_next()
	da.list_dir_end()

func _sort_mounts() -> void:
	_sort_priority_list(_mounts)

static func _sort_priority_list(list: Array) -> void:
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a["priority"])
		var pb := int(b["priority"])
		if pa != pb:
			return pa > pb
		return int(a.get("seq", 0)) > int(b.get("seq", 0))
	)

static func _matches_prefix(full: String, norm_prefix: String) -> bool:
	if norm_prefix.is_empty():
		return true
	return full == norm_prefix or full.begins_with(norm_prefix + "/")

static func _clean_dir(physical_dir: String) -> String:
	return UrgalResourcePath.checked_directory(physical_dir)

static func _norm_archive_id(archive_id: String) -> String:
	return _norm_path(archive_id).to_lower()

static func _norm_mount_point(p: String) -> String:
	var trimmed := p.strip_edges()
	if trimmed.is_empty():
		return ""
	return _norm_path(trimmed)

static func _norm_path(p: String) -> String:
	if p.to_utf8_buffer().has(0):
		return ""
	var s := p.replace("\\", "/").strip_edges()
	while s.begins_with("/"):
		s = s.substr(1)
	while s.ends_with("/"):
		s = s.substr(0, s.length() - 1)
	if s.is_empty():
		return ""
	var out := PackedStringArray()
	for part: String in s.split("/", true):
		if part.is_empty():
			continue
		if part == "." or part == ".." or part.contains(":"):
			return ""
		out.append(part)
	return "/".join(out)

static func _strip_prefix(path: String, mount_point: String) -> String:
	if mount_point == "":
		return path
	if path == mount_point:
		return ""
	var prefix := mount_point + "/"
	if path.begins_with(prefix):
		return path.substr(prefix.length())
	return ""
