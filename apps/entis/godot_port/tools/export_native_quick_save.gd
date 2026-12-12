extends SceneTree
## Explicit export only. The user's Windows profile is never the destination.

const Writer = preload("res://scripts/native_save_writer.gd")
const Reader = preload("res://scripts/native_save_context.gd")
const Host = preload("res://scripts/csx_host.gd")
const Bounded = preload("res://scripts/bounded_file_reader.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_absolute_path() or not args[1].is_absolute_path() or args[0].contains("://") or args[1].contains("://"):
		_fail("usage: --script res://tools/export_native_quick_save.gd -- /abs/project-story-save.dat /abs/NEW-DIRECTORY")
		return
	var source := args[0]
	var directory := args[1]
	var host := Host.new()
	var before := _source_fingerprint(source)
	var snapshot := host.read_save_snapshot(source, false, true, false)
	if before.is_empty() or snapshot.is_empty():
		_fail("Source is not a valid project-format Story save.")
		return
	var exported := Writer.encode_quick_save(snapshot["payload"])
	if not exported.get("ok", false):
		_fail(str(exported.get("error", "QuickSave export failed.")))
		return
	if _source_fingerprint(source) != before:
		_fail("Source changed during export.")
		return
	if DirAccess.make_dir_absolute(directory) != OK:
		_fail("Destination must be a NEW directory under an existing parent.")
		return
	var pending := directory.path_join("QSave.dat.pending")
	var output := FileAccess.open(pending, FileAccess.WRITE)
	var verified := false
	if output != null:
		output.store_buffer(exported["data"])
		output.flush()
		verified = output.get_error() == OK
		output.close()
	var reopened := Reader.read(pending) if verified else {}
	var raw := Writer.pack_payload(snapshot["payload"])
	var decoded := Writer.pack_payload(reopened.get("payload")) if reopened.get("ok", false) else {}
	verified = decoded.get("ok", false) and decoded["data"] == raw.get("data") and _source_fingerprint(source) == before
	if not verified or DirAccess.rename_absolute(pending, directory.path_join("QSave.dat")) != OK:
		DirAccess.remove_absolute(pending)
		DirAccess.remove_absolute(directory)
		_fail("Export read-back did not match the source; no QuickSave was published.")
		return
	print("PASS native QuickSave exported and reopened; source unchanged")
	quit(0)

func _source_fingerprint(path: String) -> String:
	var bounded := Bounded.read(path, Host.MAX_SAVE_DOCUMENT_BYTES)
	if not bounded.get("ok", false):
		return ""
	var hashing := HashingContext.new()
	if hashing.start(HashingContext.HASH_SHA256) != OK or hashing.update(bounded["data"]) != OK:
		return ""
	return hashing.finish().hex_encode()

func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
