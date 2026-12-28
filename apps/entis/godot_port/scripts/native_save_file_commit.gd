extends RefCounted
## Local native profile transaction. A published redo directory contains
## only Cotomi files. Replay it before the next launch reads any slot.
## The caller exclusively owns this profile; no concurrent writers.
const Reader = preload("res://scripts/native_save_context.gd")
const Profiles = preload("res://scripts/native_profile_merge.gd")
const Format = preload("res://scripts/native_game_save_format.gd")
const Bounded = preload("res://scripts/bounded_file_reader.gd")
const SaveSandbox = preload("res://addons/urgal_core/save/save_sandbox.gd")

const REDO := ".cotomi-publish"

static func publish(directory: String, files: Dictionary, interrupt_before: int = -1) -> Dictionary:
	if not SaveSandbox.prepared_file_replacement_available():
		return Format.fail("Windows native save requires the Urgal native bridge (urgal_native.dll).")
	if directory.is_empty() or not _valid_batch(files):
		return Format.fail("Invalid Cotomi save transaction.")
	var recovered := recover(directory)
	if not recovered.get("ok", false):
		return recovered
	var root := ProjectSettings.globalize_path(directory)
	for name: String in files:
		var allowed := _inspect_target(root, name)
		if not allowed.get("ok", false):
			return allowed
	var stage := ".cotomi-stage-" + Crypto.new().generate_random_bytes(12).hex_encode()
	var folder := DirAccess.open(root)
	if folder == null or folder.make_dir(stage) != OK:
		return Format.fail("Cannot stage Cotomi transaction.")
	var stage_dir := DirAccess.open(root.path_join(stage))
	for name: String in files:
		if stage_dir == null or not _write(stage_dir, root.path_join(stage), name, files[name]):
			_clean_stage(folder, stage, files)
			return Format.fail("Cannot stage Cotomi file: " + name)
	if folder.is_link(REDO) or folder.dir_exists(REDO) or folder.file_exists(REDO) or folder.rename(stage, REDO) != OK:
		_clean_stage(folder, stage, files)
		return Format.fail("Cannot publish Cotomi redo transaction.")
	return recover(directory, interrupt_before)

static func recover(directory: String, interrupt_before: int = -1) -> Dictionary:
	if directory.is_empty():
		return Format.fail("Cannot recover a blank Cotomi profile path.")
	var root := ProjectSettings.globalize_path(directory)
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		return Format.fail("Cannot open Cotomi profile directory.")
	var folder := DirAccess.open(root)
	if folder == null or folder.is_link(REDO) or folder.file_exists(REDO):
		return Format.fail("Unexpected Cotomi recovery path.")
	if not folder.dir_exists(REDO):
		return {"ok": true}
	if not SaveSandbox.prepared_file_replacement_available():
		return Format.fail("Windows native save recovery requires the Urgal native bridge (urgal_native.dll).")
	var pending_path := root.path_join(REDO)
	var journal := DirAccess.open(pending_path)
	if journal == null:
		return Format.fail("Cannot open Cotomi recovery directory.")
	journal.include_hidden = true
	var leaves := journal.get_files()
	if journal.get_directories().size() != 0 or leaves.size() not in [1, 2]:
		return Format.fail("Unexpected Cotomi recovery inventory.")
	var files := {}
	for leaf: String in leaves:
		if journal.is_link(leaf):
			return Format.fail("Refusing a link in Cotomi recovery.")
		var data := Bounded.read(pending_path.path_join(leaf), Reader.MAX_BYTES)
		if not data.get("ok", false):
			return data
		files[leaf] = data["data"]
	if not _valid_batch(files):
		return Format.fail("Cotomi recovery data did not validate.")
	var order: Array = files.keys()
	if order.has("system.dat"):
		order.erase("system.dat")
		order.append("system.dat")
	for i in order.size():
		if i == interrupt_before:
			return Format.fail("Simulated interruption in native redo.")
		var name: String = order[i]
		# A redo directory is the authority after a crash. Discard partial
		# single-file staging from this transaction, not old committed files.
		for suffix: String in [".pending", ".bak.pending"]:
			var leaf := name + suffix
			if folder.is_link(leaf) or folder.dir_exists(leaf) or (folder.file_exists(leaf) and folder.remove(leaf) != OK):
				return Format.fail("Cannot recover interrupted native save: " + leaf)
		var result := _store(directory, name, files[name])
		if not result.get("ok", false):
			return result
	# A crash after this rename leaves a harmless, complete staging copy
	# instead of an incomplete redo directory that would block recovery.
	var finished := ".cotomi-finished-" + Crypto.new().generate_random_bytes(12).hex_encode()
	if folder.rename(REDO, finished) != OK:
		return Format.fail("Cannot retire Cotomi redo transaction.")
	_clean_stage(folder, finished, files)
	return {"ok": true}

static func _valid_batch(files: Dictionary) -> bool:
	if files.size() not in [1, 2]:
		return false
	for name: Variant in files:
		if not name is String or name.is_empty() or name != Profiles.eligible_filename(name) or name.ends_with(".bak") or not files[name] is PackedByteArray or not Profiles._inspect(files[name], name).get("ok", false):
			return false
	if files.size() == 1:
		return files.has("system.dat") or files.has("config.dat")
	if not files.has("system.dat") or files.has("config.dat"):
		return false
	var state: Dictionary = Profiles._inspect(files["system.dat"], "system.dat")["payload"]["fields"]
	if files.has("QSave.dat"):
		return Profiles._flag(state["fQSave"])
	for name: String in files:
		if name.begins_with("Save"):
			var slot := int(name.substr(4, 3))
			return Profiles._flag(state["bookmark"]["items"][slot]["fields"]["fSave"])
	return false

static func _clean_stage(folder: DirAccess, directory: String, files: Dictionary) -> void:
	for name: String in files:
		folder.remove(directory.path_join(name))
	folder.remove(directory)

static func _store(directory: String, name: String, bytes: PackedByteArray) -> Dictionary:
	if directory.is_empty() or name != Profiles.eligible_filename(name) or name.ends_with(".bak") or not Profiles._inspect(bytes, name).get("ok", false):
		return Format.fail("Invalid native save output: " + name)
	var root := ProjectSettings.globalize_path(directory)
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		return Format.fail("Cannot open Cotomi profile directory.")
	var folder := DirAccess.open(root)
	if folder == null:
		return Format.fail("Cannot open Cotomi profile directory.")
	for suffix: String in ["", ".bak", ".pending", ".bak.pending"]:
		var leaf := name + suffix
		if folder.is_link(leaf) or folder.dir_exists(leaf):
			return Format.fail("Refusing non-regular save file: " + leaf)
		if suffix.ends_with(".pending") and folder.file_exists(leaf):
			return Format.fail("Unfinished save transaction: " + leaf)
	var target := _inspect_target(root, name)
	if not target.get("ok", false):
		return target
	var previous: PackedByteArray = target["previous"]
	if previous == bytes:
		return {"ok": true} # Idempotent replay; preserve the old backup.
	if not _write(folder, root, name + ".pending", bytes):
		folder.remove(name + ".pending")
		return Format.fail("Could not stage validated save: " + name)
	if not previous.is_empty():
		if not _write(folder, root, name + ".bak.pending", previous) or SaveSandbox.replace_prepared_file(root.path_join(name + ".bak.pending"), root.path_join(name + ".bak")) != OK:
			folder.remove(name + ".bak.pending")
			folder.remove(name + ".pending")
			return Format.fail("Could not retain existing Cotomi save: " + name)
	if SaveSandbox.replace_prepared_file(root.path_join(name + ".pending"), root.path_join(name)) != OK:
		folder.remove(name + ".pending")
		return Format.fail("Could not publish native save: " + name)
	return {"ok": true}

static func _inspect_target(root: String, name: String) -> Dictionary:
	var folder := DirAccess.open(root)
	if folder == null:
		return Format.fail("Cannot open the save directory.")
	for suffix: String in ["", ".bak", ".pending", ".bak.pending"]:
		var leaf := name + suffix
		if folder.is_link(leaf) or folder.dir_exists(leaf) or (suffix.ends_with(".pending") and folder.file_exists(leaf)):
			return Format.fail("Unsafe or unfinished native save: " + leaf)
	var previous := PackedByteArray()
	for suffix: String in ["", ".bak"]:
		if not folder.file_exists(name + suffix):
			continue
		var old := Bounded.read(root.path_join(name + suffix), Reader.MAX_BYTES)
		if not old.get("ok", false) or not Profiles._inspect(old["data"], name).get("ok", false):
			return Format.fail("Refusing to overwrite invalid or non-Cotomi save: " + name + suffix)
		if suffix.is_empty():
			previous = old["data"]
	return {"ok": true, "previous": previous}

static func _write(folder: DirAccess, root: String, leaf: String, bytes: PackedByteArray) -> bool:
	if folder.is_link(leaf) or folder.file_exists(leaf):
		return false
	var path := root.path_join(leaf)
	var output := FileAccess.open(path, FileAccess.WRITE)
	if output == null:
		return false
	output.store_buffer(bytes)
	output.flush()
	var complete := output.get_error() == OK
	output.close()
	var checked := Bounded.read(path, Reader.MAX_BYTES)
	return complete and checked.get("ok", false) and checked["data"] == bytes
