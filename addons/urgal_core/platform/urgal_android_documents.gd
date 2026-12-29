class_name UrgalAndroidDocuments
extends RefCounted

## Shared read-only tree transport. Both the normal launcher and the
## opt-in device witness consume the same separately staged read grant.
## This transport never takes, releases or persists selection metadata.
## API 26's four-argument query permits
## two Java object nulls; Godot 4.7's Java bridge refuses null String/String[].
const PathPolicy := preload("res://addons/urgal_core/vfs/urgal_resource_path.gd")
const JavaValue := preload("android_java_value.gd")
const PROJECTION := ["document_id", "_display_name", "mime_type", "_size", "last_modified"]
const DIRECTORY := "vnd.android.document/directory"
const MAX_ENTRIES := 4096
const MAX_GRANTS := 1024

var _java: Variant
var _resolver: Variant
var _documents: Variant
var _tree: Variant
var _root_id := ""
var _uri_string := ""
var api_level := 0

func _exception() -> String:
	var exception: Variant = _java.get_exception()
	if exception == null:
		return ""
	var klass: Variant = exception.get_java_class()
	if klass != null and klass.get_java_class_name() == "java.lang.SecurityException":
		return "EACCES"
	return "EIO"

func setup(uri: String) -> String:
	if not OS.has_feature("android"):
		return "EACCES"
	if not PathPolicy.is_tree(uri) or _tree != null or not Engine.has_singleton("AndroidRuntime") \
			or not Engine.has_singleton("JavaClassWrapper"):
		return "EACCES"
	_java = Engine.get_singleton("JavaClassWrapper")
	var version: Variant = _java.wrap("android.os.Build$VERSION")
	if version == null or not version.SDK_INT is int:
		return "EIO"
	api_level = int(version.SDK_INT)
	if api_level < 26:
		return "UNSUPPORTED_API"
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	if activity == null or not _exception().is_empty():
		return "EIO"
	_resolver = activity.getContentResolver()
	if _resolver == null or not _exception().is_empty():
		return "EIO"
	var uri_class: Variant = _java.wrap("android.net.Uri")
	_documents = _java.wrap("android.provider.DocumentsContract")
	if uri_class == null or _documents == null:
		return "EIO"
	_tree = uri_class.parse(uri)
	if _tree == null or not _exception().is_empty():
		return "EIO"
	var is_tree: Variant = JavaValue.boolean(_documents.isTreeUri(_tree))
	if not _exception().is_empty() or is_tree != true:
		return "EACCES"
	var opaque: Variant = _documents.getTreeDocumentId(_tree)
	if not _exception().is_empty() or not opaque is String or opaque.is_empty():
		return "EIO"
	_root_id = opaque
	_uri_string = uri
	return check_grant()

func check_grant() -> String:
	if _resolver == null or _tree == null:
		return "EACCES"
	var permissions: Variant = _resolver.getPersistedUriPermissions()
	var error := _exception()
	if not error.is_empty():
		return error
	if permissions == null:
		return "EIO"
	var iterator: Variant = permissions.iterator()
	error = _exception()
	if iterator == null or not error.is_empty():
		return error if not error.is_empty() else "EIO"
	for i in range(MAX_GRANTS + 1):
		var more: Variant = JavaValue.boolean(iterator.hasNext())
		error = _exception()
		if not error.is_empty() or not more is bool:
			return error if not error.is_empty() else "EIO"
		if not more:
			return "EACCES"
		if i == MAX_GRANTS:
			return "EIO"
		var permission: Variant = iterator.next()
		error = _exception()
		if permission == null or not error.is_empty():
			return error if not error.is_empty() else "EIO"
		var readable: Variant = JavaValue.boolean(permission.isReadPermission())
		error = _exception()
		if not error.is_empty() or not readable is bool:
			return error if not error.is_empty() else "EIO"
		if not readable:
			continue
		var granted_uri: Variant = permission.getUri()
		error = _exception()
		if granted_uri == null or not error.is_empty():
			return error if not error.is_empty() else "EIO"
		var identity: Variant = granted_uri.toString()
		error = _exception()
		if not error.is_empty() or not identity is String:
			return error if not error.is_empty() else "EIO"
		if identity == _uri_string:
			return ""
	return "EIO"

func _document_uri(id: String, children: bool) -> Variant:
	var error := check_grant()
	if not error.is_empty():
		return error
	# Never append a display name to a URI or infer the provider's ID syntax.
	var uri: Variant
	if children:
		uri = _documents.buildChildDocumentsUriUsingTree(_tree, id)
	else:
		uri = _documents.buildDocumentUriUsingTree(_tree, id)
	error = _exception()
	if not error.is_empty():
		return error
	return uri if uri != null else "EIO"

func _extras_status(cursor: Variant) -> String:
	var extras: Variant = cursor.getExtras()
	var error := _exception()
	if not error.is_empty() or extras == null:
		return error if not error.is_empty() else "EIO"
	var loading: Variant = JavaValue.boolean(extras.getBoolean("loading", false))
	error = _exception()
	if not error.is_empty() or not loading is bool or loading:
		return error if not error.is_empty() else "EIO"
	var has_error: Variant = JavaValue.boolean(extras.containsKey("error"))
	error = _exception()
	if not error.is_empty() or not has_error is bool or has_error:
		return error if not error.is_empty() else "EIO"
	return ""

func _read_rows(cursor: Variant) -> Variant:
	var columns := []
	for name in PROJECTION:
		var column: Variant = cursor.getColumnIndex(name)
		var error := _exception()
		if not error.is_empty() or not column is int:
			return error if not error.is_empty() else "EIO"
		columns.append(column)
	if columns[0] < 0 or columns[1] < 0 or columns[2] < 0:
		return "EIO"
	var initial := _extras_status(cursor)
	if not initial.is_empty():
		return initial
	var rows := []
	for i in range(MAX_ENTRIES + 1):
		var more: Variant = JavaValue.boolean(cursor.moveToNext())
		var error := _exception()
		if not error.is_empty():
			return error
		if not more is bool:
			return "EIO"
		if not more:
			var final := _extras_status(cursor)
			return rows if final.is_empty() else final
		if i == MAX_ENTRIES:
			return "EIO"
		var strings := []
		for col in columns.slice(0, 3):
			# Cursor getters may coerce numeric/blob fields. Admit the actual
			# Cursor.FIELD_TYPE_STRING before reading an opaque ID/name/MIME.
			var field_type: Variant = cursor.getType(col)
			error = _exception()
			if not error.is_empty() or not field_type is int or field_type != 3:
				return error if not error.is_empty() else "EIO"
			var val: Variant = cursor.getString(col)
			error = _exception()
			if not error.is_empty():
				return error
			if not val is String or val.is_empty():
				return "EIO"
			strings.append(val)
		var is_dir: bool = strings[2] == DIRECTORY
		var numbers := []
		for col in columns.slice(3):
			var number := -1
			if col >= 0:
				var field_type: Variant = cursor.getType(col)
				error = _exception()
				# Size/time are nullable INTEGER fields, not text/float coerced
				# to longs. NULL is unknown, not a measured zero length.
				if not error.is_empty() or not field_type is int or field_type not in [0, 1]:
					return error if not error.is_empty() else "EIO"
				if field_type == 1:
					var value: Variant = cursor.getLong(col)
					error = _exception()
					if not error.is_empty() or not value is int or value < 0:
						return error if not error.is_empty() else "EIO"
					number = value
			numbers.append(number)
		rows.append({"id": strings[0], "name": strings[1], "kind": 2 if is_dir else 1,
			"size": 0 if is_dir else numbers[0], "mtime": maxi(0, numbers[1])})
	return "EIO"

func _query(uri: Variant) -> Variant:
	if uri is String:
		return uri
	var cursor: Variant = _resolver.query(uri, PackedStringArray(PROJECTION), null, null)
	var error := _exception()
	if cursor == null:
		return error if not error.is_empty() else "EIO"
	var result: Variant = _read_rows(cursor) if error.is_empty() else error
	cursor.close()
	error = _exception()
	return result if error.is_empty() else error

func root_row() -> Variant:
	var rows: Variant = _query(_document_uri(_root_id, false))
	if rows is String:
		return rows
	if not rows is Array or rows.size() != 1 or rows[0]["id"] != _root_id:
		return "EIO"
	return rows[0]

func list_children(id: String) -> Variant:
	return _query(_document_uri(id, true))

static func _direct_document_uri(location: String) -> bool:
	# FileAccessFilesystemJAndroid runs simplify_path() before JNI open.
	# Never hand it a document ID which would be interpreted as a navigation
	# component (for example a provider's opaque ID literally equal to "..").
	if not location.begins_with("content://") or location.contains("#") or location.contains("?") \
			or location.contains("\\") or location.simplify_path() != location:
		return false
	var parts := location.trim_prefix("content://").split("/", true)
	return parts.size() == 5 and not parts[0].is_empty() and parts[1] == "tree" \
		and not parts[2].is_empty() and parts[3] == "document" and not parts[4].is_empty()

func open_document(id: String) -> Variant:
	var uri: Variant = _document_uri(id, false)
	if uri is String:
		return uri
	var location: Variant = uri.toString()
	var error := _exception()
	if not error.is_empty() or not location is String or not _direct_document_uri(location):
		return error if not error.is_empty() else "EIO"
	# Godot's SAFData directly reads this tree-bound document URI. Unlike a
	# fragment path this does not redo findFile or choose a duplicate name.
	var file := FileAccess.open(location, FileAccess.READ)
	if file != null:
		if file.get_path() != location or file.get_path_absolute() != location:
			file.close()
			return "EIO"
		return file
	error = check_grant()
	return "EACCES" if error == "EACCES" else "EIO"


# The Java original stays strongly owned until native duplicates its borrowed
# fd. It is never detached as a raw integer across a Variant boundary.
class OwnedDocumentLease extends RefCounted:
	var _java: Variant
	var _pfd: Variant
	var _fd := -1
	var _size := -1

	func _init(java: Variant, pfd: Variant, fd: int, size: int) -> void:
		_java = java
		_pfd = pfd
		_fd = fd
		_size = size

	func urgal_owned_fd() -> int:
		return _fd if _pfd != null else -1

	func urgal_owned_size() -> int:
		return _size if _pfd != null else -1

	func urgal_owned_close() -> bool:
		if _pfd == null:
			return true
		_pfd.close()
		if _java.get_exception() != null:
			return false
		_pfd = null
		_fd = -1
		_size = -1
		return true

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and _pfd != null:
			# Godot has detached this script instance during PREDELETE; do
			# not dispatch another script method on the dying RefCounted.
			_pfd.close()
			_pfd = null
			_fd = -1
			_size = -1


func open_owned_document(id: String, expected_size: int) -> Variant:
	if expected_size < 0:
		return "ENOTSUP"
	var uri: Variant = _document_uri(id, false)
	if uri is String:
		return uri
	var location: Variant = uri.toString()
	var error := _exception()
	if not error.is_empty() or not location is String or not _direct_document_uri(location):
		return error if not error.is_empty() else "EIO"
	var pfd: Variant = _resolver.openFileDescriptor(uri, "r")
	error = _exception()
	if pfd == null:
		return error if not error.is_empty() else "EIO"
	if not error.is_empty():
		var rejected := OwnedDocumentLease.new(_java, pfd, -1, -1)
		rejected.urgal_owned_close()
		return error
	var size: Variant = pfd.getStatSize()
	error = _exception()
	if not error.is_empty() or not size is int or size != expected_size:
		var rejected := OwnedDocumentLease.new(_java, pfd, -1, -1)
		if not rejected.urgal_owned_close():
			return "EIO"
		if not error.is_empty():
			return error
		return "ENOTSUP" if size is int and size < 0 else "EIO"
	var fd: Variant = pfd.getFd()
	error = _exception()
	if not error.is_empty() or not fd is int or fd < 0:
		var rejected := OwnedDocumentLease.new(_java, pfd, -1, -1)
		return error if rejected.urgal_owned_close() and not error.is_empty() else "EIO"
	return OwnedDocumentLease.new(_java, pfd, fd, size)
