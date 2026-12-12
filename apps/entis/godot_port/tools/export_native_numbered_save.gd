extends SceneTree
## Explicit export of a new two-file test profile. Never write a source profile.

const Profile = preload("res://scripts/native_numbered_profile.gd")
const Writer = preload("res://scripts/native_save_writer.gd")
const Reader = preload("res://scripts/native_save_context.gd")
const Host = preload("res://scripts/csx_host.gd")
const Bounded = preload("res://scripts/bounded_file_reader.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or not _absolute(args[0]) or not _absolute(args[2]) or not args[1].is_valid_int() or args[1] != str(int(args[1])):
		_fail("usage: --script res://tools/export_native_numbered_save.gd -- /abs/project-profile ZERO_BASED_SLOT /abs/NEW-DIRECTORY")
		return
	var host := Host.new()
	host.save_dir = args[0]
	var ordinal := int(args[1])
	var filename := Profile.slot_filename(ordinal)
	var dest := args[2]
	if filename.is_empty():
		_fail("Select a zero-based numbered slot between 0 and 59.")
		return
	var story_path := host.get_save_path(filename)
	var system_path := host.get_save_path("system.dat")
	var thumb_path := host.get_thumbnail_path(filename)
	var paths: Array[String] = [story_path, system_path, thumb_path]
	var before := _fingerprints(paths)
	var story_snapshot := host.read_save_snapshot(story_path, false, true, false)
	var system_snapshot := host.read_save_snapshot(system_path, false, true, false)
	var thumbnail_document := host._read_thumbnail_document(story_path)
	var manifest: Dictionary = thumbnail_document.get("document", {})
	if before.size() != paths.size() or story_snapshot.is_empty() or system_snapshot.is_empty() or not manifest.get("thumbnail_sha256") is String or manifest["thumbnail_sha256"].is_empty() or not host.is_thumbnail_current(filename):
		_fail("Slot, project system data or its manifest-bound thumbnail is missing or invalid.")
		return
	var thumbnail := host.load_thumbnail_image(filename)
	if not thumbnail.get("ok", false):
		_fail(str(thumbnail.get("error", "Cannot read the project's thumbnail.")))
		return
	var projected := Profile.project_system_for_slot(system_snapshot["payload"], ordinal)
	if not projected.get("ok", false):
		_fail(projected["error"])
		return
	var projected_system: Dictionary = projected["payload"]
	var system := Writer.encode_system_save(projected_system)
	var slot := Profile.encode_slot(story_snapshot["payload"], thumbnail["image"])
	if not system.get("ok", false) or not slot.get("ok", false):
		_fail(str(system.get("error", slot.get("error", "Native profile conversion failed."))))
		return
	if _fingerprints(paths) != before:
		_fail("Source files changed during export.")
		return
	if DirAccess.make_dir_absolute(dest) != OK:
		_fail("Destination must be a NEW directory under an existing parent.")
		return
	var slot_pending := dest.path_join(filename + ".pending")
	var system_pending := dest.path_join("system.dat.pending")
	var slot_final := dest.path_join(filename)
	var system_final := dest.path_join("system.dat")
	var verified := _store(slot_pending, slot["data"]) and _store(system_pending, system["data"])
	verified = verified and _same_graph(slot_pending, story_snapshot["payload"]) and _same_graph(system_pending, projected_system) and _same_thumbnail(slot_pending, thumbnail["image"]) and _fingerprints(paths) == before
	# The index is published last so a partial output cannot advertise a slot.
	if not verified or DirAccess.rename_absolute(slot_pending, slot_final) != OK or DirAccess.rename_absolute(system_pending, system_final) != OK:
		for path: String in [slot_pending, system_pending, slot_final, system_final]:
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(dest)
		_fail("Native profile read-back or publication failed; nothing exported.")
		return
	print("PASS native numbered slot and index exported and reopened; source unchanged")
	quit(0)


func _same_graph(path: String, expected: Dictionary) -> bool:
	var recovered := Reader.read(path)
	if not recovered.get("ok", false):
		return false
	var a := Writer.pack_payload(expected)
	var b := Writer.pack_payload(recovered["payload"])
	return a.get("ok", false) and b.get("ok", false) and a["data"] == b["data"]


func _same_thumbnail(path: String, expected: Image) -> bool:
	var result := Reader.read_thumbnail(path)
	if not result.get("ok", false):
		return false
	var image: Image = result["image"]
	var reference: Image = expected.duplicate()
	reference.convert(Image.FORMAT_RGB8)
	return image.get_size() == reference.get_size() and image.get_data() == reference.get_data()


func _fingerprints(paths: Array[String]) -> Array[String]:
	var out: Array[String] = []
	for path: String in paths:
		var data := Bounded.read(path, Host.MAX_SAVE_DOCUMENT_BYTES)
		if not data.get("ok", false):
			return []
		var h := HashingContext.new()
		if h.start(HashingContext.HASH_SHA256) != OK or h.update(data["data"]) != OK:
			return []
		out.append(h.finish().hex_encode())
	return out


func _store(path: String, data: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(data)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok


func _absolute(path: String) -> bool:
	return path.is_absolute_path() and not path.contains("://")


func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
