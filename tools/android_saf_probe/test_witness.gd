extends SceneTree

## Optional desktop control using the same generated folder + native core as
## the actual handset diagnostic. This cannot qualify Android transport.
const Provider = preload("read_provider.gd")
const Witness = preload("witness.gd")

class GeneratedLocalTree extends RefCounted:
	var _root: String
	var _paths := {}
	var wrong_marker := false
	var reads := []

	func _init(root: String) -> void:
		_root = root

	func check_grant() -> String:
		return ""

	func _row(path: String, is_dir: bool) -> Dictionary:
		var id := "opaque:" + path.sha256_text() # intentionally not a filesystem path
		_paths[id] = path
		return {"id": id, "name": path.get_file(), "kind": 2 if is_dir else 1,
			"size": 0 if is_dir else FileAccess.get_size(path), "mtime": 0}

	func root_row() -> Variant:
		return _row(_root, true)

	func list_children(id: String) -> Variant:
		var path: String = _paths[id]
		var dir := DirAccess.open(path)
		if dir == null:
			return "EIO"
		var rows := []
		for name in dir.get_files():
			rows.append(_row(path.path_join(name), false))
		for name in dir.get_directories():
			rows.append(_row(path.path_join(name), true))
		return rows

	func open_document(id: String) -> Variant:
		var path: String = _paths[id]
		reads.append(path.get_file())
		if wrong_marker and path.get_file() == Witness.MARKER:
			path = _root.path_join("slot.txt")
		var file := FileAccess.open(path, FileAccess.READ)
		return file if file != null else "EIO"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		printerr("Expected generated fixture directory, trusted manifest, and native library")
		quit(1)
		return
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	var wrong_tree := GeneratedLocalTree.new(args[0])
	wrong_tree.wrong_marker = true
	var wrong := Witness.new().run(Provider.new(wrong_tree), "content://generated.local/tree/fixture", manifest, args[2])
	if wrong.get("metadata") != "fail" or wrong.get("metadata_reason") != "marker" \
			or wrong.get("provider_last_error") != "open:EIO" or wrong.get("native_load") != "not_run" \
			or wrong_tree.reads != [Witness.MARKER]:
		printerr("Wrong fixture marker did not refuse before native or further reads")
		quit(1)
		return
	var invalid: Dictionary = manifest.duplicate(true)
	invalid["files"]["Scene.pck"]["sha256"] = "0".repeat(64)
	var bad := Witness.new().run(Provider.new(GeneratedLocalTree.new(args[0])), "content://generated.local/tree/fixture", invalid, args[2])
	if bad.get("metadata") != "fail" or bad.get("metadata_reason") != "file_read_or_digest" \
			or bad.get("metadata_fixture_ordinal") != Witness.FILES.find("Scene.pck") \
			or bad.get("provider_last_error") != "" or bad.get("native_load") != "not_run":
		printerr("Wrong trusted digest did not refuse before native")
		quit(1)
		return
	var provider := Provider.new(GeneratedLocalTree.new(args[0]))
	var witness := Witness.new()
	var report := witness.run(provider, "content://generated.local/tree/fixture", manifest, args[2])
	print("SAF_NATIVE_GENERATED_CONTROL=", JSON.stringify(report))
	quit(0 if report.get("status") == "pass" else 1)
