extends RefCounted
## Owns the mounted archive index and its ordered resolution policy. CSX host
## media caches and user-facing errors are separate from this index.

const NoaArchiveReader = preload("res://scripts/noa_archive.gd")
const GameResourcePath = preload("res://scripts/game_resource_path.gd")

var archives: Dictionary = {} # Case-sensitive physical path -> open index
var vfs_index: Dictionary = {} # Normalized name -> ordered candidate Array
var vfs_warned_conflicts: Dictionary = {}
var last_error := ""
var _conflict_names: Array[String] = []


func clear() -> void:
	archives.clear()
	vfs_index.clear()
	_conflict_names.clear()
	vfs_warned_conflicts.clear()
	last_error = ""


func mount(game_dir: String, archive_filename: String) -> NoaArchiveReader:
	var normalized_request := archive_filename.replace("\\", "/")
	var archive_file := normalized_request.get_file()
	var candidate_paths: Array[String] = []
	if GameResourcePath.is_saf(game_dir):
		# The selected tree is the only game resource root for this session.
		candidate_paths.assign([
			GameResourcePath.child(game_dir, "system/" + archive_file),
			GameResourcePath.child(game_dir, archive_file),
		])
	else:
		# An explicitly supplied filesystem path is authoritative on desktop.
		if normalized_request.is_absolute_path() or normalized_request.begins_with("res://") or normalized_request.begins_with("user://"):
			candidate_paths.append(normalized_request)
		candidate_paths.append_array([
			game_dir.path_join("system").path_join(archive_file),
			game_dir.path_join(archive_file),
			"res://assets/system/".path_join(archive_file),
			"res://assets/".path_join(archive_file),
			"user://game/system/".path_join(archive_file),
			"user://game/".path_join(archive_file),
			"user://assets/system/".path_join(archive_file),
			"user://assets/".path_join(archive_file)
		])
		if not candidate_paths.has(normalized_request):
			candidate_paths.append(normalized_request)
	var found_path := ""
	for path in candidate_paths:
		if not path.is_empty() and FileAccess.file_exists(path):
			found_path = path
			break

	if found_path.is_empty():
		last_error = "未找到资源归档: %s" % archive_filename
		return null
	# Keep filesystem identity case-sensitive. Virtual entry names are normalized
	# separately; lowercasing a physical archive path aliases distinct Linux files.
	var canonical_path := GameResourcePath.canonical(found_path)
	if archives.has(canonical_path):
		return archives[canonical_path]

	var noa := NoaArchiveReader.new()
	var res: Dictionary = noa.inspect(found_path)
	if not res.get("ok", false):
		last_error = "无法读取资源归档 %s: %s" % [found_path, res.get("error", "未知错误")]
		return null

	archives[canonical_path] = noa
	for i in range(noa.entries.size()):
		var entry: Dictionary = noa.entries[i]
		if str(entry.get("kind", "")) != "file":
			continue
		var en := normalize_path(str(entry.get("name", "")))
		if en.is_empty():
			continue
		var candidate := {
			"reader": noa,
			"index": i,
			"archive": canonical_path,
			"entry_name": en,
		}
		var candidates: Array = vfs_index.get(en, [])
		candidates.append(candidate)
		vfs_index[en] = candidates
		# Record only the second occurrence. Diagnostics retain discovery order
		# without doing a search or serializing every candidate on each mount.
		if candidates.size() == 2:
			_conflict_names.append(en)
	return noa


static func normalize_path(path: String) -> String:
	return path.replace("\\", "/").simplify_path().trim_prefix("./").to_lower()


func _describe_vfs_candidates(candidates: Array) -> Array[Dictionary]:
	var descriptions: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		descriptions.append({
			"archive": str(candidate.get("archive", "")),
			"entry": str(candidate.get("entry_name", "")),
			"index": int(candidate.get("index", -1)),
		})
	return descriptions


func conflict_report() -> Array[Dictionary]:
	var report: Array[Dictionary] = []
	for entry_name in _conflict_names:
		var candidates: Array = vfs_index.get(entry_name, [])
		if candidates.size() > 1:
			report.append({
				"entry": entry_name,
				"candidates": _describe_vfs_candidates(candidates),
			})
	return report


static func candidate_key(entry: Dictionary) -> String:
	return "%s::%s#%d" % [
		str(entry.get("archive", "")),
		str(entry.get("entry_name", "")),
		int(entry.get("index", -1)),
	]


func _archive_matches_hint(archive_path: String, archive_hint: String) -> bool:
	if GameResourcePath.is_saf(archive_path):
		if GameResourcePath.is_saf(archive_hint):
			return archive_path == archive_hint
		var member := GameResourcePath.logical_path(archive_path).to_lower()
		var hint := archive_hint.replace("\\", "/").simplify_path().to_lower()
		return member == hint or (not hint.contains("/") and member.get_file() == hint)
	if GameResourcePath.is_saf(archive_hint):
		return false
	var normalized_hint := archive_hint.replace("\\", "/").simplify_path()
	if normalized_hint.is_empty():
		return false
	var canonical_archive := archive_path.replace("\\", "/").simplify_path()
	var is_physical_hint := normalized_hint.is_absolute_path() or normalized_hint.begins_with("res://") or normalized_hint.begins_with("user://") or FileAccess.file_exists(normalized_hint)
	if is_physical_hint:
		var physical_hint := ProjectSettings.globalize_path(normalized_hint).replace("\\", "/").simplify_path()
		return canonical_archive == physical_hint
	var folded_hint := normalized_hint.to_lower()
	var folded_archive := canonical_archive.to_lower()
	if folded_hint.contains("/"):
		return folded_archive == folded_hint or folded_archive.ends_with("/" + folded_hint)
	return folded_archive.get_file() == folded_hint.get_file()


func lookup(filename: String, archive_hint: String = "") -> Array[Dictionary]:
	var raw := normalize_path(filename)
	var base := raw.get_file()
	var candidates: Array[String] = [
		raw,
		raw + ".eri",
		raw + ".mio",
		base,
		base + ".eri",
		base + ".mio"
	]
	var matches: Array[Dictionary] = []
	var seen: Dictionary = {}
	var saw_candidate := false
	for c in candidates:
		if vfs_index.has(c):
			saw_candidate = true
			var entries: Array = vfs_index[c] if vfs_index[c] is Array else [vfs_index[c]]
			if archive_hint.is_empty() and entries.size() > 1 and not vfs_warned_conflicts.has(c):
				vfs_warned_conflicts[c] = true
				push_warning("VFS 条目有多个归档候选，按加载顺序选择首项: %s；请查阅 get_vfs_conflict_report()" % c)
			for entry: Dictionary in entries:
				if not archive_hint.is_empty() and not _archive_matches_hint(str(entry.get("archive", "")), archive_hint):
					continue
				var cache_key := candidate_key(entry)
				if not seen.has(cache_key):
					seen[cache_key] = true
					matches.append(entry)
	if matches.is_empty():
		if not archive_hint.is_empty() and saw_candidate:
			last_error = "VFS 归档提示与条目候选不匹配: %s (%s)" % [filename, archive_hint]
		else:
			last_error = "VFS entry not found: %s" % filename
	return matches


func read_candidate(entry: Dictionary) -> Dictionary:
	var reader: NoaArchiveReader = entry.get("reader")
	if reader == null:
		return {"ok": false, "error": "VFS 候选没有有效归档读取器。"}
	var result: Dictionary = reader.read_entry(int(entry.get("index", -1)))
	if result.get("ok", false):
		result["archive"] = str(entry.get("archive", ""))
		result["entry_name"] = str(entry.get("entry_name", ""))
		result["entry_index"] = int(entry.get("index", -1))
		result["cache_key"] = candidate_key(entry)
	return result


func read(filename: String, archive_hint: String = "") -> Dictionary:
	var entries := lookup(filename, archive_hint)
	if entries.is_empty():
		return {"ok": false, "error": last_error if not last_error.is_empty() else "VFS entry not found: %s" % filename}
	var last_read_error := ""
	for entry in entries:
		var result := read_candidate(entry)
		if result.get("ok", false):
			return result
		last_read_error = str(result.get("error", "VFS candidate read failed"))
	last_error = last_read_error
	return {"ok": false, "error": last_read_error}
