extends SceneTree
## Explicit conversion of one ConfigDataBase. Never edits a live profile.
const Writer = preload("res://scripts/native_save_writer.gd")
const Reader = preload("res://scripts/native_save_context.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const Bounded = preload("res://scripts/bounded_file_reader.gd")

const FILENAME := "config.dat"
const PENDING := "config.dat.pending"
const INT_FIELDS := [
	"automodeRemove", "automodeSpeed", "flgPlayBgm", "flgPlaySe", "flgPlaySysSe", "flgPlayVoice",
	"lockSkip", "messageSpeed", "readSkip", "screenEffect", "screenType", "updateHideMess",
	"voiceStopOnClick", "windowDepth",
]
const VOLUME_FIELDS := ["volBgm", "volSe", "volSysSe", "volVoice"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or args[0] not in ["import", "export"] or not _absolute(args[1]) or not _absolute(args[2]):
		_fail("usage: --script res://tools/transfer_native_config.gd -- import|export /abs/config.dat /abs/NEW-DIRECTORY")
		return
	var result := _transfer(args[0] == "import", args[1], args[2].simplify_path())
	if not result.get("ok", false):
		_fail(result["error"])
		return
	print("PASS config %s: all 19 fields verified on reopen; original input unchanged" % args[0])
	quit(0)


func _transfer(importing: bool, source: String, destination: String) -> Dictionary:
	var initial := Bounded.read(source, Host.MAX_SAVE_DOCUMENT_BYTES)
	if not initial.get("ok", false):
		return _error("Cannot read source within its size bound.")
	var host := Host.new()
	var parsed := Reader.read(source) if importing else host.read_save_snapshot(source, false, true, false)
	var payload: Variant = parsed.get("payload")
	if not _valid_config(payload):
		return _error("Source is not the verified 19-field configuration for this version.")
	var canonical := Writer.pack_payload(payload)
	if not canonical.get("ok", false):
		return canonical
	var vm := VM.new(host)
	var state := {"objects": {}, "strict_resources": true, "defer_runtime_bindings": true, "error": ""}
	var config: Variant = Host.deserialize_into(null, payload, vm, state) if importing else null
	var encoded := {} if importing else Writer.encode_config_save(payload)
	if importing and (not config is VM.CsxInstance or not str(state["error"]).is_empty()):
		return _error("Cannot hydrate original configuration.")
	if not importing and not encoded.get("ok", false):
		return encoded
	if not _source_matches(source, initial["data"]):
		return _error("Source changed during conversion.")
	# mkdir is the exclusive claim: even an existing empty directory is refused.
	if DirAccess.make_dir_absolute(destination) != OK:
		return _error("Destination must be a NEW directory under an existing parent.")
	var pending := destination.path_join(PENDING)
	host.save_dir = destination
	var staged := host.save_object_file(PENDING, config) if importing else _store(pending, encoded["data"])
	var reopened := {}
	if staged:
		reopened = host.read_save_snapshot(pending, false, true, false) if importing else Reader.read(pending)
	var verified := Writer.pack_payload(reopened.get("payload"))
	var equal: bool = verified.get("ok", false) and verified["data"] == canonical["data"]
	if not equal or not _source_matches(source, initial["data"]) or DirAccess.rename_absolute(pending, destination.path_join(FILENAME)) != OK:
		DirAccess.remove_absolute(pending)
		DirAccess.remove_absolute(destination)
		return _error("Read-back or source consistency failed; no config.dat published.")
	vm.shutdown_runtime()
	host.shutdown_runtime()
	return {"ok": true}


func _valid_config(payload: Variant) -> bool:
	if not payload is Dictionary or payload.get("__type__") != "CsxInstance" or payload.get("class_name") != "ConfigDataBase":
		return false
	var fields: Variant = payload.get("fields")
	if not fields is Dictionary or fields.size() != INT_FIELDS.size() + VOLUME_FIELDS.size() + 1:
		return false
	for name: String in INT_FIELDS:
		if not _is_integer(fields.get(name)):
			return false
	for name: String in VOLUME_FIELDS:
		var v: Variant = fields.get(name)
		# Project JSON can read an integral binary64 as int; normalize back to
		# the native floating type, not an Integer object record.
		if not (v is float or v is int) or not is_finite(float(v)) or v < 0.0 or v > 1.0:
			return false
		fields[name] = float(v)
	var details: Variant = fields.get("voiceDetails")
	if not details is Dictionary or details.get("__type__") != "Array":
		return false
	var items: Variant = details.get("items")
	if not items is Array or items.size() != 9:
		return false
	for value: Variant in items:
		if not _is_integer(value) or int(value["value"]) not in [-1, 0]:
			return false
	return true


func _is_integer(value: Variant) -> bool:
	return value is Dictionary and value.get("__type__") == "Integer" and Writer.PayloadWriter._is_int32_string(value.get("value"))


func _source_matches(source: String, expected: PackedByteArray) -> bool:
	var actual := Bounded.read(source, Host.MAX_SAVE_DOCUMENT_BYTES)
	return actual.get("ok", false) and actual["data"] == expected


func _store(path: String, content: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(content)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok


func _absolute(path: String) -> bool:
	return path.is_absolute_path() and not path.contains("://")


func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}


func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
