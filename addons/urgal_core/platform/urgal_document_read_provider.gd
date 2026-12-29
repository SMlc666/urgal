class_name UrgalDocumentReadProvider
extends RefCounted

## Shared read provider. The backing tree is already selected and granted
## by Android. Document IDs are opaque; only display names are path segments.
## Never use FileAccess.file_exists or a fragment path as a metadata oracle.
const MAX_ENTRIES := 4096
const MAX_SEGMENTS := 128
const MAX_BYTES := 8192
const FILE := 1
const DIR := 2
const PathPolicy := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")

var _tree: RefCounted
var _observe := false
var owned_opened: Array[WeakRef] = []
var owned_open_count := 0
var opened: Array[WeakRef] = []
var opened_paths := {}
var last_error := ""
var error_counts := {}

func _init(tree: RefCounted, observe := false) -> void:
	_tree = tree
	_observe = observe

static func _valid_name(name: String) -> bool:
	return name.to_utf8_buffer().size() <= MAX_BYTES and not name.contains("/") \
		and not name.contains("\\") and PathPolicy.is_safe_relative(name)

static func _backend_failure(value: Variant, opening := false) -> String:
	# Only a fully enumerated directory can establish ENOENT. A backend
	# failure is not evidence that the document is absent.
	if value == "EACCES":
		return "EACCES"
	if opening and value in ["EMFILE", "ENOTSUP"]:
		return value
	return "EIO"

static func _valid_id(id: String) -> bool:
	if id.is_empty() or id.to_utf8_buffer().size() > MAX_BYTES:
		return false
	for i in id.length():
		if id.unicode_at(i) < 32 or id.unicode_at(i) == 127:
			return false
	return true

static func _row(row: Variant) -> bool:
	return row is Dictionary and row.size() == 5 \
		and row.get("id") is String and _valid_id(row["id"]) \
		and row.get("name") is String and row.get("kind") is int and row["kind"] in [FILE, DIR] \
		and row.get("size") is int and row["size"] >= -1 \
		and (row["kind"] != DIR or row["size"] == 0) \
		and row.get("mtime") is int and row["mtime"] >= 0

func _children(id: String) -> Variant:
	var entries: Variant = _tree.list_children(id)
	if not entries is Array:
		return _backend_failure(entries)
	if entries.size() > MAX_ENTRIES:
		return "EIO"
	var ids := {}
	var names := {}
	for row: Variant in entries:
		if not _row(row) or not _valid_name(row["name"]) or row["id"] == id \
				or ids.has(row["id"]) or names.has(row["name"]):
			return "EIO"
		ids[row["id"]] = true
		names[row["name"]] = true
	return entries

func _resolve(path: String) -> Variant:
	if not path.is_empty():
		if path.to_utf8_buffer().size() > MAX_BYTES or path.contains("\\") \
				or not PathPolicy.is_safe_relative(path) or path.get_slice_count("/") > MAX_SEGMENTS:
			return "EACCES"
		# The host owns this namespace; it is never read through the grant.
		if path == "@save" or path.begins_with("@save/"):
			return "EACCES"
	var granted: String = _tree.check_grant()
	if not granted.is_empty():
		return _backend_failure(granted)
	var current: Variant = _tree.root_row()
	if not _row(current):
		return _backend_failure(current)
	if current["kind"] != DIR:
		return "EIO"
	if path.is_empty():
		return current
	var visited := {current["id"]: true}
	for component in path.split("/"):
		if current["kind"] != DIR:
			return "ENOTDIR"
		var entries: Variant = _children(current["id"])
		if not entries is Array:
			return entries
		var found := false
		for row: Dictionary in entries:
			if row["name"] == component:
				current = row
				found = true
				break
		if not found:
			return "ENOENT" # only after a complete, qualified child query
		if visited.has(current["id"]):
			return "EIO"
		visited[current["id"]] = true
	return current

func _record(operation: String, result: Variant) -> Variant:
	# Only finite typed outcomes leave the diagnostic. Never expose a raw
	# provider exception, URI, document ID or logical game path.
	last_error = ""
	if result is String:
		var code: String = result if result in ["ENOENT", "ENOTDIR", "EISDIR", "EACCES", "EMFILE", "ENOTSUP", "EIO"] else "EIO"
		last_error = operation + ":" + code
		if _observe:
			error_counts[last_error] = int(error_counts.get(last_error, 0)) + 1
		return code
	return result

func vfs_stat(path: String) -> Variant:
	return _record("stat", _stat(path))

func vfs_read_dir(path: String) -> Variant:
	return _record("list", _read_dir(path))

func vfs_open(path: String) -> Variant:
	return _record("open", _open(path))

func vfs_open_owned(path: String) -> Variant:
	return _record("owned", _open_owned(path))

func _stat(path: String) -> Variant:
	var row: Variant = _resolve(path)
	if not row is Dictionary:
		return row
	if row["size"] < 0:
		return "EIO"
	return [row["kind"], row["size"], row["mtime"], 0]

func _read_dir(path: String) -> Variant:
	var row: Variant = _resolve(path)
	if not row is Dictionary:
		return row
	if row["kind"] != DIR:
		return "ENOTDIR"
	var entries: Variant = _children(row["id"])
	if not entries is Array:
		return entries
	var result := []
	for item: Dictionary in entries:
		if path.is_empty() and item["name"] == "@save":
			continue
		result.append_array([item["kind"], item["name"]])
	return result

func _open(path: String) -> Variant:
	var row: Variant = _resolve(path)
	if not row is Dictionary:
		return row
	if row["kind"] == DIR:
		return "EISDIR"
	if row["size"] < 0:
		return "EIO"
	var result: Variant = _tree.open_document(row["id"])
	if not result is FileAccess:
		return _backend_failure(result, true)
	var file: FileAccess = result
	var live: Array[WeakRef] = []
	for lease: WeakRef in opened:
		var original: Variant = lease.get_ref()
		if original != null:
			live.append(lease)
		if original == file:
			# An erroneously reused lease belongs to its first caller. Do not
			# seek or close it while refusing the second request.
			return "EIO"
	if not _observe:
		opened = live
	if opened.size() >= MAX_ENTRIES:
		file.close()
		return "EMFILE"
	if not file.is_open() or file.get_length() != row["size"]:
		file.close()
		return "EIO"
	# Godot's Android FileChannel adapter suppresses seek exceptions. A zero
	# position alone is not proof. Test a nonzero position on THIS descriptor
	# even for a known empty file (a read-only seek beyond EOF writes nothing).
	file.seek(1)
	if file.get_position() != 1:
		file.close()
		return "EIO"
	file.seek(0)
	if file.get_position() != 0 or file.get_length() != row["size"]:
		file.close()
		return "EIO"
	# Weak references and bounded names are diagnostic-only; never retain or
	# reuse the FileAccess lease passed to the actual native core.
	opened.append(weakref(file))
	if _observe and opened_paths.size() < MAX_ENTRIES:
		opened_paths[path] = true
	return file


func _open_owned(path: String) -> Variant:
	var row: Variant = _resolve(path)
	if not row is Dictionary:
		return row
	if row["kind"] == DIR:
		return "EISDIR"
	if row["size"] < 0 or not _tree.has_method("open_owned_document"):
		return "ENOTSUP"
	var result: Variant = _tree.open_owned_document(row["id"], row["size"])
	if not result is RefCounted:
		return _backend_failure(result, true)
	for method: String in ["urgal_owned_fd", "urgal_owned_size", "urgal_owned_close"]:
		if not result.has_method(method):
			if result.has_method("urgal_owned_close"):
				result.urgal_owned_close()
			return "EIO"
	if _observe:
		if owned_opened.size() >= MAX_ENTRIES:
			result.urgal_owned_close()
			return "EMFILE"
		owned_opened.append(weakref(result))
		owned_open_count += 1
	return result
