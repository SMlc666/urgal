extends SceneTree
## Explicit one-way import into a new project save directory; no game launch.

const Reader = preload("res://scripts/native_save_context.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not _absolute(args[0]) or not _absolute(args[1]):
		_fail("usage: --script res://tools/import_native_system_save.gd -- /absolute/native/system.dat /absolute/NEW-DIRECTORY")
		return
	var source := FileAccess.open(args[0], FileAccess.READ)
	if source == null or source.get_length() > Reader.MAX_BYTES:
		_fail("Cannot open native source within its size limit.")
		return
	source.close()
	var source_hash := FileAccess.get_sha256(args[0])
	var parsed := Reader.read(args[0])
	if source_hash.is_empty() or not parsed.get("ok", false):
		_fail(str(parsed.get("error", "Cannot read native source.")))
		return
	var host := Host.new()
	var vm := VM.new(host)
	var payload: Dictionary = parsed["payload"]
	if payload.get("class_name") != "SystemObject" or not host._validate_save_graph(payload):
		_fail("Only the verified native SystemObject subset is supported.")
		return
	var context := {"objects": {}, "strict_resources": true, "defer_runtime_bindings": true, "error": ""}
	var staged: Variant = Host.deserialize_into(null, payload, vm, context)
	if not staged is VM.CsxInstance or not str(context["error"]).is_empty() or not staged.get_field("bookmark") is Array:
		_fail("Could not hydrate the native SystemObject.")
		return
	if FileAccess.get_sha256(args[0]) != source_hash:
		_fail("Native source changed during import.")
		return
	# A pre-existing destination (even empty) is never reusable.
	if DirAccess.make_dir_absolute(args[1]) != OK:
		_fail("Destination must be a new directory with an existing parent; nothing overwritten.")
		return
	host.save_dir = args[1]
	var reopened := VM.CsxInstance.new("SystemObject")
	if not host.save_object_file("system.dat", staged) or not host.load_object_file("system.dat", reopened, vm):
		_fail("Could not write and reopen the project SystemObject in the new directory.")
		return
	if FileAccess.get_sha256(args[0]) != source_hash or _normalize_graph(Host.serialize_value(reopened)) != payload:
		_fail("Source or reopened project graph did not match the import.")
		return
	print("PASS native SystemObject imported and reopened in a separate project directory; original unchanged")
	vm.shutdown_runtime()
	host.shutdown_runtime()
	quit(0)


func _normalize_graph(value: Variant) -> Variant:
	if not value is Dictionary:
		return value
	var copy: Dictionary = value.duplicate()
	copy.erase("__id__")
	if copy.get("__type__") == "Array":
		var children: Array = copy["items"]
		copy["items"] = children.map(_normalize_graph)
	elif copy.get("__type__") == "CsxInstance":
		var fields: Dictionary = copy["fields"].duplicate()
		for key in fields:
			fields[key] = _normalize_graph(fields[key])
		copy["fields"] = fields
	return copy


func _absolute(path: String) -> bool:
	return path.is_absolute_path() and not path.begins_with("user://") and not path.begins_with("res://")


func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
