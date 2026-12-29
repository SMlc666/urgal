extends SceneTree

## Pure tree-policy + actual generated local FileAccess tests. No Android
## permission, provider, JNI, or native Siglus acceptance is claimed here.
const Provider = preload("read_provider.gd")
const Android = preload("android_documents.gd")
const TreeGrant = preload("res://addons/urgal_core/platform/android_tree_grant.gd")
const EthornellProbe = preload("res://engines/ethornell/installation_probe.gd")
const ROOT := "opaque:some/root+%"
const FOLDER := "unrelated%id:37"
const EMPTY := "not/a/path-to-root"
const TEXT := "uid-of-text:+/"
const LARGE := "64-bit-file#data"
const EMPTY_FILE := "uid:zero"
const NAME := "譜面 +%.txt"
const OFFSET := (1 << 31) + 13
var _checks := 0
var _errors := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_errors += 1
		printerr("SAF contract failed: ", label)

static func _row(id: String, name: String, kind: int, size: int) -> Dictionary:
	return {"id": id, "name": name, "kind": kind, "size": size, "mtime": 0}

class FakeTree extends RefCounted:
	var rows := {}
	var paths := {}
	var grant := ""
	var queries: Array[String] = []
	var opens := 0
	var reused: FileAccess
	var last_open: WeakRef

	func check_grant() -> String:
		return grant

	func root_row() -> Variant:
		queries.append(ROOT)
		return {"id": ROOT, "name": "not used as a path", "kind": 2, "size": 0, "mtime": 0}

	func list_children(id: String) -> Variant:
		queries.append(id)
		return rows.get(id, "EIO")

	func open_document(id: String) -> Variant:
		opens += 1
		var file := reused if reused != null else FileAccess.open(paths[id], FileAccess.READ)
		if file == null:
			return "EIO"
		last_open = weakref(file)
		return file

# A fake Java transport checks the actual cursor classifier and closure
# paths on desktop. It cannot attest JNI overload selection on a handset.
class FakeJava extends RefCounted:
	var problem: Variant
	func get_exception() -> Variant:
		return problem

class FakeSecurityException extends RefCounted:
	func get_java_class() -> RefCounted:
		return self
	func get_java_class_name() -> String:
		return "java.lang.SecurityException"

class FakeExtras extends RefCounted:
	var loading: Variant = false
	var error: Variant = false
	func getBoolean(_key: String, _default: bool) -> Variant:
		return loading
	func containsKey(_key: String) -> Variant:
		return error

class FakeCursor extends RefCounted:
	var java: FakeJava
	var row := ["opaque:file", "file.txt", "text/plain", 4, null]
	var index := -1
	var closes := 0
	var mode := ""
	var jni_int := false
	var extras := FakeExtras.new()
	func getColumnIndex(name: String) -> int:
		return Android.PROJECTION.find(name)
	func moveToNext() -> Variant:
		index += 1
		if mode == "denied":
			java.problem = FakeSecurityException.new()
			return false
		if mode == "bad_move":
			return 2
		var more := index == 0 and mode != "empty"
		return int(more) if jni_int else more
	func getExtras() -> RefCounted:
		var loading := mode == "loading" or (mode == "late_loading" and index > 0)
		var error := mode == "error"
		extras.loading = int(loading) if jni_int else loading
		extras.error = int(error) if jni_int else error
		if mode == "bad_loading":
			extras.loading = 2
		if mode == "bad_error":
			extras.error = "0"
		return extras
	func getType(col: int) -> int:
		match typeof(row[col]):
			TYPE_NIL: return 0
			TYPE_INT: return 1
			TYPE_FLOAT: return 2
			TYPE_STRING: return 3
			_: return 4
	func getString(col: int) -> String:
		# Cursor accessors may coerce underlying values to another type.
		return str(row[col])
	func getLong(col: int) -> int:
		return int(row[col])
	func close() -> void:
		closes += 1
		java.problem = null

class FakeResolver extends RefCounted:
	var java: FakeJava
	var cursor: FakeCursor
	var null_denied := false
	var shape_ok := false
	func query(uri: Variant, projection: PackedStringArray, query_args: Variant, signal_arg: Variant) -> Variant:
		shape_ok = uri is RefCounted and projection == PackedStringArray(Android.PROJECTION) \
			and query_args == null and signal_arg == null
		java.problem = FakeSecurityException.new() if null_denied else null
		return cursor

func _test_cursor() -> void:
	var backend := Android.new()
	var java := FakeJava.new()
	var resolver := FakeResolver.new()
	resolver.java = java
	backend._java = java
	backend._resolver = resolver
	var uri := RefCounted.new()
	for mode in ["", "empty", "loading", "late_loading", "error", "denied", "malformed", "unknown_length", "numeric_id", "text_size", "float_size"]:
		var cursor := FakeCursor.new()
		cursor.java = java
		cursor.mode = mode
		if mode == "malformed":
			cursor.row[1] = null
		if mode == "unknown_length":
			cursor.row[3] = null
		if mode == "numeric_id":
			cursor.row[0] = 123
		if mode == "text_size":
			cursor.row[3] = "4"
		if mode == "float_size":
			cursor.row[3] = 4.0
		resolver.cursor = cursor
		var result: Variant = backend._query(uri)
		match mode:
			"", "unknown_length":
				var size := 4 if mode.is_empty() else -1
				_check(result == [{"id": "opaque:file", "name": "file.txt", "kind": 1,
					"size": size, "mtime": 0}], "typed complete cursor row")
			"empty":
				_check(result == [], "complete cursor can be empty")
			"denied":
				_check(result == "EACCES", "cursor permission exception")
			_:
				_check(result == "EIO", "partial or malformed cursor is not absence")
		_check(cursor.closes == 1 and resolver.shape_ok, "four-argument query and cursor close")
	resolver.cursor = null
	_check(backend._query(uri) == "EIO", "null cursor is not empty")
	resolver.null_denied = true
	_check(backend._query(uri) == "EACCES", "null cursor with SecurityException")

# Typed fake Java calls verify the ownership contract on desktop. Only the
# actual Android witness below can establish JNI/provider ABI behavior.
class FakeUri extends RefCounted:
	var text: String
	func _init(value: String) -> void: text = value
	func toString() -> String: return text

class FakePermission extends RefCounted:
	var uri: FakeUri
	var readable: Variant = true
	func isReadPermission() -> Variant: return readable
	func getUri() -> RefCounted: return uri

class FakeIterator extends RefCounted:
	var values: Array
	var pos := 0
	var jni_int := false
	var malformed := false
	func _init(items: Array, as_int: bool, bad: bool) -> void:
		values = items
		jni_int = as_int
		malformed = bad
	func hasNext() -> Variant:
		if malformed: return 2
		return int(pos < values.size()) if jni_int else pos < values.size()
	func next() -> Variant:
		var result: Variant = values[pos]
		pos += 1
		return result

class FakePermissions extends RefCounted:
	var values: Array
	var jni_int := false
	var malformed := false
	func iterator() -> RefCounted: return FakeIterator.new(values, jni_int, malformed)

class FakeDocumentClass extends RefCounted:
	var tree: FakeUri
	var wanted_id := ""
	var invalid := false
	func buildDocumentUriUsingTree(root: FakeUri, id: String) -> RefCounted:
		tree = root
		wanted_id = id
		return FakeUri.new("content://provider/tree/root/document/.." if invalid else "content://provider/tree/root/document/opaque%2Fid")

class FakePfd extends RefCounted:
	var java: FakeJava
	var reported_size: Variant = 4
	var fd: Variant = 47
	var close_calls := 0
	var size_error := false
	var fd_error := false
	var close_error := false
	func getStatSize() -> Variant:
		java.problem = FakeSecurityException.new() if size_error else null
		return reported_size
	func getFd() -> Variant:
		java.problem = FakeSecurityException.new() if fd_error else null
		return fd
	func close() -> void:
		close_calls += 1
		java.problem = FakeSecurityException.new() if close_error else null

class OwnedResolver extends RefCounted:
	var java: FakeJava
	var permission_list := FakePermissions.new()
	var pfd: FakePfd
	var open_calls := 0
	var denied := false
	var exact_read := false
	func getPersistedUriPermissions() -> RefCounted: return permission_list
	func openFileDescriptor(uri: FakeUri, mode: String) -> Variant:
		open_calls += 1
		exact_read = uri.text == "content://provider/tree/root/document/opaque%2Fid" and mode == "r"
		java.problem = FakeSecurityException.new() if denied else null
		return pfd

class OwnedTree extends FakeTree:
	var backend: UrgalAndroidDocuments
	var owned_id := ""
	var owned_size := -1
	func check_grant() -> String: return backend.check_grant()
	func open_owned_document(id: String, expected: int) -> Variant:
		owned_id = id
		owned_size = expected
		return backend.open_owned_document(id, expected)

func _test_owned_descriptor() -> void:
	var java := FakeJava.new()
	var backend := Android.new()
	var root := FakeUri.new("content://provider/tree/root")
	var permission := FakePermission.new()
	permission.uri = root
	var documents := FakeDocumentClass.new()
	var resolver := OwnedResolver.new()
	resolver.java = java
	resolver.permission_list.values = [permission]
	backend._java = java
	backend._tree = root
	backend._uri_string = root.text
	backend._resolver = resolver
	backend._documents = documents
	var tree := OwnedTree.new()
	tree.backend = backend
	tree.rows[ROOT] = [_row(TEXT, "file.bin", 1, 4)]
	var provider := Provider.new(tree)
	var pfd := FakePfd.new()
	pfd.java = java
	resolver.pfd = pfd
	var lease: Variant = provider.vfs_open_owned("file.bin")
	_check(lease is RefCounted and lease.urgal_owned_fd() == 47 and lease.urgal_owned_size() == 4 and pfd.close_calls == 0,
		"borrowed fd lease retains exact Java original")
	_check(documents.tree == root and documents.wanted_id == TEXT and tree.owned_id == TEXT and tree.owned_size == 4 and resolver.exact_read,
		"opaque ID, exact tree, known size and read-only PFD")
	if lease is RefCounted:
		_check(lease.urgal_owned_close() and lease.urgal_owned_close() and pfd.close_calls == 1 and lease.urgal_owned_fd() == -1,
			"explicit close idempotent, original closes once")
	lease = null
	_check(pfd.close_calls == 1 and provider.owned_opened[0].get_ref() == null, "closed lease cannot escape")
	for kind: String in ["unknown", "mismatch", "bad_size", "size_denied", "bad_fd", "fd_denied", "open_denied"]:
		pfd = FakePfd.new()
		pfd.java = java
		resolver.pfd = pfd
		resolver.denied = kind == "open_denied"
		match kind:
			"unknown": pfd.reported_size = -1
			"mismatch": pfd.reported_size = 5
			"bad_size": pfd.reported_size = "4"
			"size_denied": pfd.size_error = true
			"bad_fd": pfd.fd = -1
			"fd_denied": pfd.fd_error = true
		var result: Variant = provider.vfs_open_owned("file.bin")
		var expected := "ENOTSUP" if kind == "unknown" else ("EACCES" if kind.ends_with("denied") else "EIO")
		_check(result == expected and pfd.close_calls == 1, "rejected PFD closes: " + kind)
	resolver.denied = false
	resolver.pfd = null
	_check(provider.vfs_open_owned("file.bin") == "EIO", "null PFD refused")
	documents.invalid = true
	var before := resolver.open_calls
	_check(provider.vfs_open_owned("file.bin") == "EIO" and resolver.open_calls == before, "malformed document URI refused before PFD")
	documents.invalid = false
	tree.rows[ROOT] = [_row(TEXT, "file.bin", 1, -1)]
	_check(provider.vfs_open_owned("file.bin") == "ENOTSUP" and resolver.open_calls == before, "unknown metadata size refused before PFD")
	tree.rows[ROOT] = [_row(TEXT, "file.bin", 1, 4)]
	permission.readable = false
	_check(provider.vfs_open_owned("file.bin") == "EACCES" and resolver.open_calls == before, "revoked grant refuses new descriptor")
	# A closed-on-destruction lease must not expose a borrowed fd after caller abort.
	permission.readable = true
	pfd = FakePfd.new()
	pfd.java = java
	resolver.pfd = pfd
	lease = provider.vfs_open_owned("file.bin")
	lease = null
	_check(pfd.close_calls == 1, "unconsumed lease closes its original")
	# Production does not record raw logical names or a historical descriptor list.
	pfd = FakePfd.new()
	pfd.java = java
	resolver.pfd = pfd
	var production := UrgalDocumentReadProvider.new(tree)
	lease = production.vfs_open_owned("file.bin")
	_check(lease is RefCounted and production.owned_opened.is_empty() and production.owned_open_count == 0,
		"production has no diagnostic ownership history")
	lease = null
	_check(pfd.close_calls == 1, "production abort closes original")
	# Exactly the maximum complete list is absence, overflow is a query failure.
	resolver.permission_list.values.resize(Android.MAX_GRANTS)
	resolver.permission_list.values.fill(permission)
	permission.readable = false
	_check(backend.check_grant() == "EACCES", "complete grant list at cap establishes absence")
	resolver.permission_list.values.append(permission)
	_check(backend.check_grant() == "EIO", "incomplete grant list beyond cap fails closed")


# Godot 4.7 returns JNI jboolean (uint8_t) through Variant's integer
# overload. Exercise the actual production stage and provider classifiers
# with those values, including an empty permission list on first use.
func _test_jni_boolean_transport() -> void:
	var java := FakeJava.new()
	var backend := Android.new()
	var resolver := OwnedResolver.new()
	resolver.java = java
	resolver.permission_list.jni_int = true
	var root := FakeUri.new("content://provider/tree/exact")
	var permission := FakePermission.new()
	permission.uri = root
	backend._java = java
	backend._resolver = resolver
	backend._tree = root
	backend._uri_string = root.text
	_check(TreeGrant._query_persisted_read_grants(resolver, java) == {}, "JNI empty permission list is qualified absence")
	_check(backend.check_grant() == "EACCES", "JNI empty permission list cannot grant access")
	resolver.permission_list.values = [permission]
	permission.readable = 0
	_check(TreeGrant._query_persisted_read_grants(resolver, java) == {}, "JNI unreadable exact grant is absence")
	_check(backend.check_grant() == "EACCES", "JNI unreadable grant denies provider")
	permission.readable = 1
	_check(TreeGrant._query_persisted_read_grants(resolver, java) == {root.text: true}, "JNI readable exact grant is present")
	_check(backend.check_grant() == "", "JNI readable exact grant admits provider")
	permission.uri = FakeUri.new("content://provider/tree/unrelated")
	_check(backend.check_grant() == "EACCES", "JNI unrelated grant cannot admit selected tree")
	permission.uri = root
	for malformed: Variant in [null, -1, 2, 0.0, "1", [], {}]:
		permission.readable = malformed
		_check(TreeGrant._query_persisted_read_grants(resolver, java) == null, "malformed Java read flag cannot establish absence")
		_check(backend.check_grant() == "EIO", "malformed Java read flag cannot grant")
	permission.readable = 1
	resolver.permission_list.malformed = true
	_check(TreeGrant._query_persisted_read_grants(resolver, java) == null, "malformed iterator flag cannot establish absence")
	_check(backend.check_grant() == "EIO", "malformed iterator flag cannot grant")
	resolver.permission_list.malformed = false
	java.problem = FakeSecurityException.new()
	_check(TreeGrant._query_persisted_read_grants(resolver, java) == null, "permission query exception remains unknown")
	_check(backend.check_grant() == "EACCES", "permission query exception remains denied")
	java.problem = null
	var query := FakeResolver.new()
	query.java = java
	backend._resolver = query
	for mode: String in ["", "empty", "loading", "late_loading", "error", "bad_loading", "bad_error", "bad_move"]:
		var cursor := FakeCursor.new()
		cursor.java = java
		cursor.jni_int = true
		cursor.mode = mode
		query.cursor = cursor
		var rows: Variant = backend._query(root)
		match mode:
			"":
				_check(rows is Array and rows == [{"id": "opaque:file", "name": "file.txt", "kind": 1, "size": 4, "mtime": 0}], "JNI integer cursor and extras complete")
			"empty":
				_check(rows is Array and rows == [], "JNI cursor false ends complete empty query")
			_:
				_check(rows is String and rows == "EIO", "JNI loading/error/malformed bool refuses partial rows: " + mode)
		_check(cursor.closes == 1, "JNI shape closes cursor: " + mode)


func _initialize() -> void:
	_test_cursor()
	_test_owned_descriptor()
	_test_jni_boolean_transport()
	_check(Android._direct_document_uri("content://provider/tree/root%3Aid/document/opaque%2F%2B%25"), "direct tree-bound encoded document")
	for bad_uri in ["content://provider/tree/root/document/..", "content://provider/document/opaque",
			"content://provider/tree/root/document/opaque#x", "content://provider/tree/root/document/opaque?x",
			"content://provider/tree/root/document/foo\\bar"]:
		_check(not Android._direct_document_uri(bad_uri), "refuse direct URI normalization or non-tree document")
	var root := "user://generated-saf-contract"
	DirAccess.make_dir_recursive_absolute(root)
	var text := root.path_join("tiny.bin")
	var large := root.path_join("sparse.bin")
	var empty := root.path_join("empty.bin")
	var writer := FileAccess.open(text, FileAccess.WRITE)
	writer.store_buffer("PACK".to_utf8_buffer())
	writer.close()
	writer = FileAccess.open(large, FileAccess.WRITE)
	writer.store_8(17)
	writer.seek(OFFSET)
	writer.store_8(93)
	writer.close()
	writer = FileAccess.open(empty, FileAccess.WRITE)
	writer.close()
	writer = null
	_check(FileAccess.get_size(large) == OFFSET + 1, "generated >2 GiB sparse length")
	var tree := FakeTree.new()
	tree.paths = {TEXT: text, LARGE: large, EMPTY_FILE: empty}
	tree.rows = {ROOT: [_row(FOLDER, "probe", 2, 0), _row(EMPTY, "empty", 2, 0),
		_row(EMPTY_FILE, "empty.bin", 1, 0), _row(LARGE, "sparse.bin", 1, OFFSET + 1),
		_row("reserved", "@save", 2, 0)], FOLDER: [_row(TEXT, NAME, 1, 4)], EMPTY: []}
	var provider := Provider.new(tree)
	_check(Android.new().setup("content://test/tree/fixture") == "EACCES", "no non-Android setup")
	_check(not UrgalNativeCoreSupport.document_read_provider("content://test/tree/fixture").ok,
		"production provider cannot pretend to have a desktop Android grant")
	_check(provider.vfs_stat("") == [2, 0, 0, 0], "root directory")
	_check(provider.vfs_read_dir("") == [2, "probe", 2, "empty", 1, "empty.bin", 1, "sparse.bin"], "root listing excludes @save")
	_check(provider.vfs_read_dir("empty") == [], "qualified empty directory")
	_check(provider.vfs_stat("probe/" + NAME) == [1, 4, 0, 0], "Unicode/plus/percent display name")
	_check(tree.queries.has(FOLDER) and not tree.queries.has("probe"), "opaque child IDs not reconstructed")
	_check(provider.vfs_stat("empty/missing") == "ENOENT", "missing after complete enumeration")
	_check(provider.vfs_read_dir("probe/" + NAME) == "ENOTDIR", "file cannot be listed")
	_check(provider.vfs_open("probe") == "EISDIR", "directory cannot be opened")
	for bad in ["../x", "probe/../x", "/probe", "probe//x", "probe\\x", "@save", "@save/slot.txt"]:
		_check(provider.vfs_stat(bad) == "EACCES", "refuse invalid/reserved logical path")
	_check(provider.vfs_stat("probe/" + NAME.uri_encode()) == "ENOENT", "no URI percent decoding of logical names")

	var first: Variant = provider.vfs_open("probe/" + NAME)
	var second: Variant = provider.vfs_open("probe/" + NAME)
	_check(first is FileAccess and second is FileAccess and first != second, "independent actual descriptors")
	if first is FileAccess and second is FileAccess:
		_check(first.get_buffer(1) == "P".to_utf8_buffer(), "actual first cursor")
		second.seek(2)
		_check(second.get_buffer(2) == "CK".to_utf8_buffer(), "actual second seek")
		_check(first.get_buffer(3) == "ACK".to_utf8_buffer(), "first cursor unchanged")
		tree.reused = first
		first.seek(1)
		_check(provider.vfs_open("probe/" + NAME) == "EIO" and first.get_position() == 1 and first.is_open(), "reuse refused without touching first")
		tree.reused = null
		first.close()
		second.close()
	first = null
	second = null
	_check(provider.opened.size() == 2 and provider.opened[0].get_ref() == null \
			and provider.opened[1].get_ref() == null, "released descriptor references")

	var production := UrgalDocumentReadProvider.new(tree)
	for i in 12:
		var item: Variant = production.vfs_open("probe/" + NAME)
		_check(item is FileAccess and production.opened.size() == 1 and production.opened_paths.is_empty(),
			"production weak list tracks only live descriptors")
		if item is FileAccess:
			item.close()
		item = null
	_check(production.vfs_open_owned("probe/" + NAME) == "ENOTSUP", "legacy provider explicitly has no detached descriptor")
	var archive := root.path_join("bootstrap.bin")
	writer = FileAccess.open(archive, FileAccess.WRITE)
	writer.store_buffer("BURIKO ARC20".to_ascii_buffer())
	writer.close()
	writer = null
	var original_root: Array = tree.rows[ROOT]
	tree.rows[ROOT] = [_row(TEXT, "SYSTEM.JP.ARC", 1, 12)]
	tree.paths[TEXT] = archive
	_check(EthornellProbe.provider_markers(production) == PackedStringArray(["SYSTEM.JP.ARC"]),
		"production detects recognized BGI marker using exact provider identity")
	tree.rows[ROOT] = "EIO"
	_check(EthornellProbe.provider_markers(production).is_empty(), "incomplete metadata not recognized as BGI")
	tree.rows[ROOT] = original_root
	tree.paths[TEXT] = text
	DirAccess.remove_absolute(archive)
	var big: Variant = provider.vfs_open("sparse.bin")
	_check(big is FileAccess, "length and real nonzero seek accepted")
	if big is FileAccess:
		big.seek(OFFSET)
		_check(big.get_position() == OFFSET and big.get_8() == 93, "64-bit position and tail sentinel")
		big.seek(0)
		_check(big.get_8() == 17, "seek back to distinct value")
		big.close()
	var zero: Variant = provider.vfs_open("empty.bin")
	_check(zero is FileAccess and zero.get_length() == 0, "empty seekable descriptor")
	if zero is FileAccess:
		zero.close()

	var valid: Array = tree.rows[FOLDER]
	tree.rows[FOLDER] = [_row(TEXT, NAME, 1, -1)]
	_check(provider.vfs_read_dir("probe") == [1, NAME], "unknown size permits listing only")
	var before := tree.opens
	_check(provider.vfs_stat("probe/" + NAME) == "EIO" and provider.vfs_open("probe/" + NAME) == "EIO" and tree.opens == before, "unknown length refused before opening")
	tree.rows[FOLDER] = [_row(TEXT, NAME, 1, 3)]
	_check(provider.vfs_open("probe/" + NAME) == "EIO" and tree.last_open.get_ref() == null, "size mismatch closes descriptor")
	if OS.get_name() == "Linux":
		tree.paths[TEXT] = "/dev/null"
		tree.rows[FOLDER] = [_row(TEXT, NAME, 1, 0)]
		_check(provider.vfs_open("probe/" + NAME) == "EIO", "local nonseekable zero-position negative")
		tree.paths[TEXT] = text
	for broken in ["ENOENT", "EIO", null, [valid[0], valid[0]], [_row(TEXT, "..", 1, 4)],
			[_row(TEXT, NAME, 1, 4), _row(TEXT, "different", 1, 4)],
			[_row(FOLDER, "loop", 2, 0)]]:
		tree.rows[FOLDER] = broken
		_check(provider.vfs_stat("probe/missing") == "EIO" and provider.vfs_read_dir("probe") == "EIO", "malformed or failed list is not absence")
	tree.rows[FOLDER] = [_row(ROOT, "parent", 2, 0)]
	_check(provider.vfs_stat("probe/parent") == "EIO", "refuse ancestor cycle")
	tree.rows[FOLDER] = "EACCES"
	_check(provider.vfs_read_dir("probe") == "EACCES", "explicit denied cursor is not empty")
	tree.rows[FOLDER] = valid
	tree.grant = "EACCES"
	before = tree.queries.size()
	_check(provider.vfs_stat("") == "EACCES" and provider.vfs_open("probe/" + NAME) == "EACCES" \
			and provider.vfs_read_dir("probe") == "EACCES" and tree.queries.size() == before, "revoked grant refuses before queries")

	for path in [text, large, empty]:
		DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(root)
	print("SAF read-provider contract: %d checks; failures=%d (not Android)" % [_checks, _errors])
	quit(0 if _errors == 0 else 1)
