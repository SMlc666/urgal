extends SceneTree
## Migrate a closed, local save profile into a NEW sibling-staged output.
## Never edit the source, the game's assets, or an existing destination.
const Host = preload("res://scripts/csx_host.gd")
const Format = preload("res://scripts/native_game_save_format.gd")
const Numbered = preload("res://scripts/native_numbered_profile.gd")
const Merge = preload("res://scripts/native_profile_merge.gd")
const Reader = preload("res://scripts/native_save_context.gd")
const Commit = preload("res://scripts/native_save_file_commit.gd")
const Bounded = preload("res://scripts/bounded_file_reader.gd")
const PROFILE_LIMIT := 64 * 1024 * 1024

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Usage: -- /absolute/source-profile /absolute/new-output")
		quit(2)
		return
	var result := migrate(args[0], args[1])
	if not result.get("ok", false):
		printerr("FAIL Cotomi profile migration: ", result["error"])
		quit(1)
		return
	print("PASS Cotomi profile migration: ", result["files"], " files, recovered=", result["recovered"], " (source unchanged)")
	quit(0)


static func migrate(source: String, dest: String, interrupt_after: int = -1) -> Dictionary:
	if not source.is_absolute_path() or not dest.is_absolute_path() or source.contains("://") or dest.contains("://"):
		return Format.fail("Use absolute local paths.")
	source = source.simplify_path().trim_suffix("/")
	dest = dest.simplify_path().trim_suffix("/")
	if source.is_empty() or dest.is_empty() or dest == source or dest.begins_with(source + "/") or not _link_free(source) or not _link_free(dest):
		return Format.fail("Output must be new, link-free and outside the source.")
	if _exists(dest):
		return Format.fail("Destination already exists.")
	var inventory := _inventory(source)
	if not inventory.get("ok", false):
		return inventory
	var fingerprints: Dictionary = inventory["names"]
	var existing: Dictionary = inventory["catalog"]
	var host := Host.new()
	host.save_dir = source
	var files := {}
	var recovered: Array[String] = []
	var primaries: Array[String] = ["system.dat", "config.dat", "QSave.dat"]
	for slot in Numbered.SLOT_COUNT:
		primaries.append(Numbered.slot_filename(slot))
	var total := 0
	for name: String in primaries:
		var backup := name + ".bak"
		if not existing.has(name) and not existing.has(backup):
			continue
		var result := _convert(host, name, str(existing.get(name, "")), fingerprints)
		var fallback := _convert(host, name, str(existing.get(backup, "")), fingerprints) if existing.has(backup) else {}
		# Invalid backups are not silently dropped. Report and leave the full
		# source intact instead of making a supposedly complete conversion.
		if existing.has(backup) and not fallback.get("ok", false):
			return Format.fail("%s: %s" % [backup, fallback.get("error", "invalid backup")])
		if not result.get("ok", false):
			if not fallback.get("ok", false):
				return Format.fail("%s: %s" % [name, result.get("error", "invalid save")])
			recovered.append(name)
			result = fallback
		files[name] = result["data"]
		total += files[name].size()
		if fallback.get("ok", false):
			files[backup] = fallback["data"]
			total += files[backup].size()
		if total > PROFILE_LIMIT:
			return Format.fail("Migrated profile is over the byte budget.")
	if not files.has("system.dat"):
		return Format.fail("Missing system.dat with bookmark inventory.")
	var parsed := Merge._inspect(files["system.dat"], "system.dat")
	if not parsed.get("ok", false):
		return parsed
	var fields: Dictionary = parsed["payload"]["fields"]
	var slots: Array = fields["bookmark"]["items"]
	for i in slots.size():
		var name := Numbered.slot_filename(i)
		if files.has(name) != Merge._flag(slots[i]["fields"]["fSave"]):
			return Format.fail("Index and slot disagree: " + name)
	if files.has("QSave.dat") != Merge._flag(fields["fQSave"]):
		return Format.fail("Index and quicksave disagree: QSave.dat")
	# A converted index backup must describe exactly the published inventory.
	# The original historical index remains intact in the source archive.
	if files.has("system.dat.bak"):
		files["system.dat.bak"] = files["system.dat"]
	var stage := dest + ".cotomi-stage-" + Crypto.new().generate_random_bytes(12).hex_encode()
	if DirAccess.make_dir_absolute(stage) != OK:
		return Format.fail("Cannot create a new sibling staging directory.")
	var written := 0
	for name: String in files:
		if not _write_checked(stage.path_join(name), files[name]):
			_remove_stage(stage, files)
			return Format.fail("Write or read-back failed: " + name)
		written += 1
		if interrupt_after == written:
			# Test hook models a dead process: no cleanup, no publication.
			return Format.fail("Simulated interruption before publication.")
	var again := _inventory(source)
	if not again.get("ok", false) or again["names"] != fingerprints or _exists(dest) or DirAccess.rename_absolute(stage, dest) != OK:
		_remove_stage(stage, files)
		return Format.fail("Source changed or final directory publication failed.")
	return {"ok": true, "files": files.size(), "recovered": recovered}


static func _convert(host: Host, canonical: String, leaf: String, fingerprints: Dictionary) -> Dictionary:
	if leaf.is_empty():
		return Format.fail("primary file missing")
	var path := host.get_save_path(leaf)
	var bytes := Bounded.read(path, Host.MAX_SAVE_DOCUMENT_BYTES)
	if not bytes.get("ok", false):
		return bytes
	var native := Merge._inspect(bytes["data"], canonical)
	if native.get("ok", false):
		return bytes
	if host._is_native_context_file(path):
		return native # No native-to-JSON fallback for an invalid native file.
	var snapshot := host.read_save_snapshot(path, false, true, false)
	if snapshot.is_empty():
		return Format.fail("invalid legacy save document")
	var thumbnail: Image
	if canonical.begins_with("Save"):
		var manifest: Dictionary = host._read_thumbnail_document(path).get("document", {})
		var thumb := str(manifest.get("thumbnail_file", ""))
		if thumb.is_empty() or not fingerprints.has(thumb) or not host.is_thumbnail_current(leaf):
			return Format.fail("missing or invalid manifest-bound thumbnail")
		var image := host.load_thumbnail_image(leaf)
		if not image.get("ok", false):
			return image
		thumbnail = image["image"]
	var encoded := Format.encode(canonical, snapshot["payload"], thumbnail)
	if not encoded.get("ok", false):
		return encoded
	var valid := Merge._inspect(encoded["data"], canonical)
	return encoded if valid.get("ok", false) else valid


static func _inventory(path: String) -> Dictionary:
	var dir := DirAccess.open(path)
	if dir == null:
		return Format.fail("Source profile is inaccessible.")
	dir.include_hidden = true
	var names := {}
	var catalog := {}
	var total := 0
	var leaves := dir.get_files()
	leaves.append_array(dir.get_directories())
	if leaves.size() > 4096:
		return Format.fail("Source directory is over the file-count budget.")
	for leaf: String in leaves:
		var lower := leaf.to_lower()
		if lower == Commit.REDO:
			return Format.fail("Recover the native transaction before exporting this profile.")
		var canonical := Numbered.eligible_filename(leaf)
		for suffix in [".tmp", ".pending"]:
			if lower.ends_with(suffix) and not Numbered.eligible_filename(leaf.trim_suffix(leaf.right(suffix.length()))).is_empty():
				return Format.fail("Unfinished save must be resolved first: " + leaf)
		if canonical.is_empty() and not lower.ends_with(".png"):
			continue
		if dir.is_link(leaf) or dir.dir_exists(leaf) or (not canonical.is_empty() and catalog.has(canonical)):
			return Format.fail("Link, directory or case collision: " + leaf)
		var limit := mini(Host.MAX_SAVE_DOCUMENT_BYTES, PROFILE_LIMIT - total)
		if limit <= 0:
			return Format.fail("Source profile is over the byte budget.")
		var loaded := Bounded.read(path.path_join(leaf), limit)
		if not loaded.get("ok", false):
			return Format.fail("Cannot read within the profile budget: " + leaf)
		var bytes: PackedByteArray = loaded["data"]
		total += bytes.size()
		names[leaf] = FormatDigest.digest(bytes)
		if not canonical.is_empty():
			catalog[canonical] = leaf
	return {"ok": true, "names": names, "catalog": catalog}


class FormatDigest:
	static func digest(bytes: PackedByteArray) -> String:
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(bytes)
		return hash.finish().hex_encode()


static func _link_free(path: String) -> bool:
	while path.get_base_dir() != path:
		var parent := DirAccess.open(path.get_base_dir())
		if parent == null or parent.is_link(path.get_file()):
			return false
		path = path.get_base_dir()
	return true

static func _exists(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)

static func _write_checked(path: String, contents: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(contents)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	var observed := Bounded.read(path, Reader.MAX_BYTES)
	return ok and observed.get("ok", false) and observed["data"] == contents

static func _remove_stage(stage: String, files: Dictionary) -> void:
	for name: String in files:
		DirAccess.remove_absolute(stage.path_join(name))
	DirAccess.remove_absolute(stage)
