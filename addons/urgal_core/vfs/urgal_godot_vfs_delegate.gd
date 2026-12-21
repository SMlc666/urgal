class_name UrgalGodotVfsDelegate
extends RefCounted

## Read-only Godot FileAccess/DirAccess VFS delegate for UrgalCoreHost.
## Routes Android SAF content:// tree URIs (and optional overlay trees/dirs)
## into native Layer-1 UrgalVfsV1 callbacks while preserving UrgalResourcePath
## traversal and URI-encoding protections.
##
## On Android, Godot's DirAccess cannot enumerate SAF content:// tree URIs and
## FileAccess.open("content://tree#sub/file") triggers O(N) DocumentFile.findFile
## scans per call. This delegate caches directory listings via DocumentsContract
## (with DocumentFile fallback) and opens files via direct document URIs
## (DocumentsContract.buildDocumentUriUsingTree) so SAFData opens them in O(1).

const ResourcePath := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")

const ERR_ENOENT := "\u0001ENOENT"
const ERR_ENOTDIR := "\u0001ENOTDIR"
const ERR_EIO := "\u0001EIO"
const MAX_OPEN_HANDLES := 256
const _SAF_DIR_MIME := "vnd.android.document/directory"
const _SAF_PROJECTION := [
	"document_id",
	"_display_name",
	"mime_type",
	"_size",
	"last_modified",
]

var _game_dir: String = ""
var _overlay_dir: String = ""
var _next_handle: int = 1
var _open_files: Dictionary = {} # int -> FileAccess

# Lazy Android SAF bridge + per-directory metadata cache.
var _saf_checked: bool = false
var _saf_ready: bool = false
var _saf_activity: Variant = null
var _saf_resolver: Variant = null
var _saf_uri_cls: Variant = null
var _saf_docs_cls: Variant = null
var _saf_doc_file_cls: Variant = null
var _saf_tree_uris: Dictionary = {} # tree_uri_str -> Java android.net.Uri
var _saf_root_doc_ids: Dictionary = {} # tree_uri_str -> String
var _saf_root_doc_files: Dictionary = {} # tree_uri_str -> Java DocumentFile
var _saf_dir_cache: Dictionary = {} # "tree_uri\ndoc_id" -> Dictionary(name -> entry)
var _saf_dir_failed: Dictionary = {} # "tree_uri\ndoc_id" -> bool
var _last_saf_error: String = ""


func _init(p_game_dir: String = "", p_overlay_dir: String = "") -> void:
	_game_dir = p_game_dir
	_overlay_dir = p_overlay_dir


func get_last_saf_error() -> String:
	return _last_saf_error


func close_all() -> void:
	for id: Variant in _open_files.keys():
		var f: FileAccess = _open_files[id]
		if f != null:
			f.close()
	_open_files.clear()
	_saf_dir_cache.clear()
	_saf_dir_failed.clear()
	_saf_tree_uris.clear()
	_saf_root_doc_ids.clear()
	_saf_root_doc_files.clear()
	_last_saf_error = ""


func get_open_handle_count() -> int:
	return _open_files.size()


func _ensure_saf_bridge() -> bool:
	if _saf_checked:
		return _saf_ready
	_saf_checked = true
	if not OS.has_feature("android") or not Engine.has_singleton("AndroidRuntime") \
			or not Engine.has_singleton("JavaClassWrapper"):
		return false
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	if activity == null:
		_last_saf_error = "AndroidRuntime.getActivity() returned null"
		return false
	var resolver: Variant = activity.getContentResolver()
	var jcw: Variant = Engine.get_singleton("JavaClassWrapper")
	var uri_cls: Variant = jcw.wrap("android.net.Uri")
	var docs_cls: Variant = jcw.wrap("android.provider.DocumentsContract")
	if resolver == null or uri_cls == null or docs_cls == null:
		_last_saf_error = "SAF bridge missing resolver/Uri/DocumentsContract"
		return false
	_saf_activity = activity
	_saf_resolver = resolver
	_saf_uri_cls = uri_cls
	_saf_docs_cls = docs_cls
	_saf_doc_file_cls = jcw.wrap("androidx.documentfile.provider.DocumentFile")
	_saf_ready = true
	return true


static func _split_saf_root(root: String) -> Array[String]:
	var norm := ResourcePath.canonical(root)
	if norm.is_empty() or not ResourcePath.is_saf(norm):
		return ["", ""]
	var hash_idx := norm.find("#")
	if hash_idx < 0:
		return [norm, ""]
	var tree_uri := norm.substr(0, hash_idx)
	var base_rel := ResourcePath.logical_path(norm)
	return [tree_uri, base_rel]


func _saf_tree_handle(tree_uri_str: String) -> Variant:
	if _saf_tree_uris.has(tree_uri_str):
		return _saf_tree_uris[tree_uri_str]
	var parsed: Variant = _saf_uri_cls.parse(tree_uri_str)
	if parsed != null:
		_saf_tree_uris[tree_uri_str] = parsed
	return parsed


func _saf_root_doc_id(tree_uri_str: String) -> String:
	if _saf_root_doc_ids.has(tree_uri_str):
		return str(_saf_root_doc_ids[tree_uri_str])
	var tree_uri: Variant = _saf_tree_handle(tree_uri_str)
	if tree_uri == null:
		return ""
	var doc_id := str(_saf_docs_cls.getTreeDocumentId(tree_uri))
	if not doc_id.is_empty():
		_saf_root_doc_ids[tree_uri_str] = doc_id
	return doc_id


func _saf_root_doc_file(tree_uri_str: String) -> Variant:
	if _saf_root_doc_files.has(tree_uri_str):
		return _saf_root_doc_files[tree_uri_str]
	if _saf_doc_file_cls == null or _saf_activity == null:
		return null
	var tree_uri: Variant = _saf_tree_handle(tree_uri_str)
	if tree_uri == null:
		return null
	var root_doc: Variant = _saf_doc_file_cls.fromTreeUri(_saf_activity, tree_uri)
	if root_doc != null:
		_saf_root_doc_files[tree_uri_str] = root_doc
	return root_doc


func _saf_query_children_cursor(children_uri: Variant) -> Variant:
	# Godot's JavaClassWrapper accepts null for Java object parameters (Bundle,
	# CancellationSignal) but rejects null for String and String[] parameters.
	# Prefer the 4-argument API 26+ overload:
	#   ContentResolver.query(Uri, String[], Bundle, CancellationSignal)
	var projection := PackedStringArray(_SAF_PROJECTION)
	var cursor: Variant = _saf_resolver.query(children_uri, projection, null, null)
	if cursor != null:
		return cursor
	return _saf_resolver.query(children_uri, projection, "", PackedStringArray(), "")


func _saf_list_children_via_doc_file(doc_obj: Variant) -> Dictionary:
	var entries: Dictionary = {}
	if doc_obj == null:
		return entries
	var files: Variant = doc_obj.listFiles()
	if not (files is Array):
		return entries
	for item: Variant in files:
		if item == null:
			continue
		var name := str(item.getName())
		if name.is_empty() or name == "." or name == ".." or not ResourcePath.is_safe_relative(name):
			continue
		var is_dir := bool(item.isDirectory())
		var sz := 0 if is_dir else maxi(0, int(item.length()))
		var mtime := int(item.lastModified())
		var item_doc_id := ""
		var item_doc_uri := ""
		var item_uri: Variant = item.getUri()
		if item_uri != null:
			item_doc_uri = str(item_uri.toString())
			if _saf_docs_cls != null:
				item_doc_id = str(_saf_docs_cls.getDocumentId(item_uri))
		entries[name] = {
			"doc_id": item_doc_id,
			"doc_uri": item_doc_uri,
			"doc_obj": item,
			"is_dir": is_dir,
			"size": sz,
			"mtime": mtime,
		}
	return entries


func _saf_list_children(tree_uri_str: String, parent_doc_id: String, parent_doc_obj: Variant = null) -> Dictionary:
	var cache_key := tree_uri_str + "\n" + parent_doc_id
	if not parent_doc_id.is_empty() and _saf_dir_cache.has(cache_key):
		return _saf_dir_cache[cache_key]
	var entries: Dictionary = {}
	var tree_uri: Variant = _saf_tree_handle(tree_uri_str)
	if tree_uri == null:
		_last_saf_error = "Uri.parse returned null for tree"
		if not parent_doc_id.is_empty():
			_saf_dir_failed[cache_key] = true
		return entries

	var query_ok := false
	if not parent_doc_id.is_empty():
		var children_uri: Variant = _saf_docs_cls.buildChildDocumentsUriUsingTree(tree_uri, parent_doc_id)
		if children_uri == null:
			_last_saf_error = "buildChildDocumentsUriUsingTree returned null"
		else:
			var cursor: Variant = _saf_query_children_cursor(children_uri)
			if cursor != null:
				query_ok = true
				var col_id := int(cursor.getColumnIndex("document_id"))
				var col_name := int(cursor.getColumnIndex("_display_name"))
				var col_mime := int(cursor.getColumnIndex("mime_type"))
				var col_size := int(cursor.getColumnIndex("_size"))
				var col_mtime := int(cursor.getColumnIndex("last_modified"))
				while cursor.moveToNext():
					if col_id < 0 or col_name < 0:
						continue
					var doc_id := str(cursor.getString(col_id))
					var name := str(cursor.getString(col_name))
					if doc_id.is_empty() or name.is_empty() or name == "." or name == ".." \
							or not ResourcePath.is_safe_relative(name):
						continue
					var mime := str(cursor.getString(col_mime)) if (col_mime >= 0 and not cursor.isNull(col_mime)) else ""
					var is_dir := (mime == _SAF_DIR_MIME)
					var sz := int(cursor.getLong(col_size)) if (col_size >= 0 and not cursor.isNull(col_size)) else 0
					var mtime := int(cursor.getLong(col_mtime)) if (col_mtime >= 0 and not cursor.isNull(col_mtime)) else 0
					entries[name] = {
						"doc_id": doc_id,
						"is_dir": is_dir,
						"size": maxi(0, sz),
						"mtime": mtime,
					}
				cursor.close()
			else:
				_last_saf_error = "ContentResolver.query returned null for " + parent_doc_id

	if not query_ok:
		var doc_target: Variant = parent_doc_obj
		if doc_target == null and parent_doc_id == _saf_root_doc_id(tree_uri_str):
			doc_target = _saf_root_doc_file(tree_uri_str)
		if doc_target != null:
			entries = _saf_list_children_via_doc_file(doc_target)
			if not entries.is_empty():
				query_ok = true
				_last_saf_error = ""
			else:
				_last_saf_error += "; DocumentFile.listFiles empty"
		else:
			_last_saf_error += "; DocumentFile unavailable"

	if not parent_doc_id.is_empty():
		if query_ok:
			_saf_dir_failed.erase(cache_key)
			_saf_dir_cache[cache_key] = entries
		else:
			_saf_dir_failed[cache_key] = true
	return entries


func _saf_direct_doc_uri(entry: Dictionary) -> String:
	var cached := str(entry.get("doc_uri", ""))
	if not cached.is_empty():
		return cached
	var tree_uri_str := str(entry.get("tree_uri", ""))
	var doc_id := str(entry.get("doc_id", ""))
	if tree_uri_str.is_empty() or doc_id.is_empty() or _saf_docs_cls == null:
		return ""
	var tree_uri: Variant = _saf_tree_handle(tree_uri_str)
	if tree_uri == null:
		return ""
	var doc_uri: Variant = _saf_docs_cls.buildDocumentUriUsingTree(tree_uri, doc_id)
	if doc_uri == null:
		return ""
	return str(doc_uri.toString())


func _saf_resolve_entry(root: String, rel_path: String) -> Dictionary:
	var split := _split_saf_root(root)
	var tree_uri_str := split[0]
	var base_rel := split[1]
	if tree_uri_str.is_empty():
		return {"failed": true}
	var root_doc_id := _saf_root_doc_id(tree_uri_str)
	if root_doc_id.is_empty():
		_last_saf_error = "getTreeDocumentId returned empty"
		return {"failed": true}
	var combined := rel_path
	if not base_rel.is_empty():
		combined = base_rel if rel_path.is_empty() else (base_rel + "/" + rel_path)
	if combined.is_empty():
		return {
			"tree_uri": tree_uri_str,
			"doc_id": root_doc_id,
			"doc_obj": null,
			"is_dir": true,
			"size": 0,
			"mtime": 0,
		}
	var cur_doc_id := root_doc_id
	var cur_doc_obj: Variant = null
	var segments := combined.replace("\\", "/").split("/", false)
	var current_entry: Dictionary = {}
	for i in range(segments.size()):
		var seg := segments[i]
		var children := _saf_list_children(tree_uri_str, cur_doc_id, cur_doc_obj)
		var cache_key := tree_uri_str + "\n" + cur_doc_id
		if not children.has(seg):
			if _saf_dir_failed.has(cache_key):
				return {"failed": true}
			return {}
		current_entry = children[seg]
		if i < segments.size() - 1 and not bool(current_entry.get("is_dir", false)):
			return {"not_dir": true}
		cur_doc_id = str(current_entry.get("doc_id", ""))
		cur_doc_obj = current_entry.get("doc_obj", null)
	var out := current_entry.duplicate()
	out["tree_uri"] = tree_uri_str
	return out


func _resolve_path(root: String, rel_path: String) -> String:
	if root.is_empty():
		return ""
	if rel_path.is_empty():
		return root
	return ResourcePath.checked_child(root, rel_path)


func _stat_saf_via_file_access(root: String, rel_path: String, ov_flag: int) -> String:
	var saf_full := _resolve_path(root, rel_path)
	if not saf_full.is_empty() and FileAccess.file_exists(saf_full):
		var sf := FileAccess.open(saf_full, FileAccess.READ)
		if sf != null:
			var slen := sf.get_length()
			sf.close()
			return "1|%d|0|%d" % [slen, ov_flag]
	return ""


func _stat_in_root(root: String, rel_path: String, is_overlay: bool) -> String:
	var ov_flag := 1 if is_overlay else 0
	if ResourcePath.is_saf(root):
		if _ensure_saf_bridge():
			var entry := _saf_resolve_entry(root, rel_path)
			if bool(entry.get("failed", false)):
				if rel_path.is_empty():
					return "2|0|0|%d" % ov_flag if ResourcePath.is_tree(root) else ""
				return _stat_saf_via_file_access(root, rel_path, ov_flag)
			if entry.is_empty() or bool(entry.get("not_dir", false)):
				# Authoritative cached directory listing confirmed non-existence.
				# Avoid falling back to FileAccess.file_exists(tree#path), which
				# triggers an O(N) DocumentFile.findFile scan per miss.
				return ""
			if bool(entry.get("is_dir", false)):
				return "2|0|0|%d" % ov_flag
			return "1|%d|%d|%d" % [int(entry.get("size", 0)), int(entry.get("mtime", 0)), ov_flag]
		if rel_path.is_empty():
			return "2|0|0|%d" % ov_flag if ResourcePath.is_tree(root) else ""
		return _stat_saf_via_file_access(root, rel_path, ov_flag)

	var full := _resolve_path(root, rel_path)
	if full.is_empty():
		return ""
	if rel_path.is_empty():
		var root_dir := DirAccess.open(full)
		if root_dir != null:
			return "2|0|0|%d" % ov_flag
		return ""
	if FileAccess.file_exists(full):
		var f := FileAccess.open(full, FileAccess.READ)
		if f != null:
			var length := f.get_length()
			f.close()
			var mtime_ms := int(FileAccess.get_modified_time(full)) * 1000
			return "1|%d|%d|%d" % [length, mtime_ms, ov_flag]
	var d := DirAccess.open(full)
	if d != null:
		return "2|0|0|%d" % ov_flag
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
		if ResourcePath.is_saf(root) and _ensure_saf_bridge():
			var entry := _saf_resolve_entry(root, rel_path)
			if entry.is_empty() or bool(entry.get("failed", false)):
				continue
			if bool(entry.get("not_dir", false)) or not bool(entry.get("is_dir", false)):
				if not found_any_dir:
					return ERR_ENOTDIR
				continue
			found_any_dir = true
			var tree_uri_str := str(entry.get("tree_uri", ""))
			var doc_id := str(entry.get("doc_id", ""))
			var doc_obj: Variant = entry.get("doc_obj", null)
			var children := _saf_list_children(tree_uri_str, doc_id, doc_obj)
			for child_name: Variant in children.keys():
				var name := str(child_name)
				if seen.has(name):
					continue
				seen[name] = true
				var child_entry: Dictionary = children[name]
				var prefix := "D\t" if bool(child_entry.get("is_dir", false)) else "F\t"
				lines.append(prefix + name)
			continue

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
		if ResourcePath.is_saf(root) and _ensure_saf_bridge():
			var entry := _saf_resolve_entry(root, rel_path)
			if bool(entry.get("failed", false)):
				var fallback_f := FileAccess.open(full, FileAccess.READ)
				if fallback_f == null:
					continue
				var flen := fallback_f.get_length()
				var fhandle := _next_handle
				_next_handle += 1
				_open_files[fhandle] = fallback_f
				return "%d|%d" % [fhandle, flen]
			if entry.is_empty() or bool(entry.get("not_dir", false)):
				continue
			if bool(entry.get("is_dir", false)):
				return "-21" # -EISDIR
			# Open via direct document URI (no #fragment) so Godot's SAFData
			# bypasses O(N) DocumentFile.findFile() directory scans.
			var direct_uri := _saf_direct_doc_uri(entry)
			var sf: FileAccess = null
			if not direct_uri.is_empty():
				sf = FileAccess.open(direct_uri, FileAccess.READ)
			if sf == null:
				sf = FileAccess.open(full, FileAccess.READ)
			if sf == null:
				return "-5" # -EIO
			var slen := sf.get_length()
			var shandle := _next_handle
			_next_handle += 1
			_open_files[shandle] = sf
			return "%d|%d" % [shandle, slen]

		if FileAccess.file_exists(full):
			var f := FileAccess.open(full, FileAccess.READ)
			if f == null:
				return "-5" # -EIO
			var length := f.get_length()
			var handle_id := _next_handle
			_next_handle += 1
			_open_files[handle_id] = f
			return "%d|%d" % [handle_id, length]
		if not ResourcePath.is_saf(root) and DirAccess.open(full) != null:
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
