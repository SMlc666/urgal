extends RefCounted
## Merge verified native single-slot exports into a *copy* of a native profile.
## No host/game runtime state and no filesystem writes in the planner.

const Reader = preload("res://scripts/native_save_context.gd")
const Writer = preload("res://scripts/native_save_writer.gd")
const Numbered = preload("res://scripts/native_numbered_profile.gd")
const MAX_PROFILE_BYTES := 64 * 1024 * 1024

static func eligible_filename(name: String) -> String:
	return Numbered.eligible_filename(name)


static func plan(base: Dictionary, incoming: Array[Dictionary], replace_slots: Array[int]) -> Dictionary:
	if incoming.is_empty() or incoming.size() > Numbered.SLOT_COUNT:
		return _failure("Provide one to 60 native single-slot exports.")
	var budget := 0
	for catalog: Dictionary in [base] + incoming:
		for name: Variant in catalog:
			if not name is String or eligible_filename(name) != name or not catalog[name] is PackedByteArray:
				return _failure("Invalid native file inventory.")
			budget += catalog[name].size()
			if budget > MAX_PROFILE_BYTES:
				return _failure("Merge inputs exceed the 64 MiB aggregate byte budget.")
	var base_index := _choose(base, "system.dat")
	if not base_index.get("ok", false):
		return base_index
	var index: Dictionary = base_index["payload"].duplicate(true)
	var fields: Dictionary = index["fields"]
	var bookmarks: Array = fields["bookmark"]["items"]
	var files := {}
	var recovered: Array[String] = []
	var invalid_backups: Array[String] = []
	var changed: Array[int] = []
	var replaced: Array[int] = []
	var pending_permissions := replace_slots.duplicate()
	if base_index["used_backup"]:
		recovered.append("system.dat")
	elif base.has("system.dat.bak") and not base_index["valid_backup"]:
		invalid_backups.append("system.dat.bak")

	for name: String in ["QSave.dat", "config.dat"]:
		var present := base.has(name) or base.has(name + ".bak")
		if name == "QSave.dat" and present != _flag(fields["fQSave"]):
			return _failure("Quicksave file and native index disagree; refusing to hide or invent a quicksave.")
		if present:
			var attached := _copy_pair(base, name, files, recovered, invalid_backups)
			if not attached.get("ok", false):
				return attached

	for slot in Numbered.SLOT_COUNT:
		var name := Numbered.slot_filename(slot)
		var present := base.has(name) or base.has(name + ".bak")
		if present != _flag(bookmarks[slot]["fields"]["fSave"]):
			return _failure("Base index and file inventory disagree for %s; nothing was merged." % name)
		if present:
			var retained := _copy_pair(base, name, files, recovered, invalid_backups)
			if not retained.get("ok", false):
				return retained

	for source: Dictionary in incoming:
		var entry := _read_incoming(source)
		if not entry.get("ok", false):
			return entry
		var ordinal: int = entry["slot"]
		var name := Numbered.slot_filename(ordinal)
		if changed.has(ordinal):
			return _failure("More than one incoming export targets %s." % name)
		if files.has(name):
			if not pending_permissions.has(ordinal):
				return _failure("Occupied slot %s; use explicit --replace=%d to replace it in the new copy only." % [name, ordinal])
			pending_permissions.erase(ordinal)
			files[name + ".bak"] = files[name]
			replaced.append(ordinal)
		files[name] = entry["bytes"]
		bookmarks[ordinal] = entry["bookmark"].duplicate(true)
		fields["newBookmarkIndex"] = {"__type__": "Integer", "value": str(ordinal)}
		changed.append(ordinal)
	if not pending_permissions.is_empty():
		return _failure("A --replace permission did not match an occupied incoming slot.")

	var encoded := Writer.encode_system_save(index)
	if not encoded.get("ok", false):
		return encoded
	var decoded := Reader.decode(encoded["data"])
	var a := Writer.pack_payload(index)
	var b := Writer.pack_payload(decoded.get("payload"))
	if not a.get("ok", false) or not b.get("ok", false) or a["data"] != b["data"]:
		return _failure("Rebuilt native index failed independent read-back.")
	# The old index cannot safely be paired with the newly merged inventory.
	# Keep a second byte-identical copy of the new index for recovery.
	files["system.dat.bak"] = encoded["data"]
	files["system.dat"] = encoded["data"]
	var output_bytes := 0
	for bytes: PackedByteArray in files.values():
		output_bytes += bytes.size()
	if output_bytes > MAX_PROFILE_BYTES:
		return _failure("Merged output exceeds the 64 MiB aggregate byte budget.")
	return {"ok": true, "files": files, "changed": changed, "replaced": replaced, "recovered": recovered, "discarded_invalid_backups": invalid_backups}


static func _read_incoming(source: Dictionary) -> Dictionary:
	if source.size() != 2 or not source.has("system.dat"):
		return _failure("Each incoming directory must contain a numbered file and its index from the single-slot exporter.")
	var index := _inspect(source["system.dat"], "system.dat")
	if not index.get("ok", false):
		return index
	var fields: Dictionary = index["payload"]["fields"]
	var slots: Array = fields["bookmark"]["items"]
	var active := -1
	if _flag(fields["fQSave"]):
		return _failure("Incoming quicksave is not a numbered export.")
	for i in slots.size():
		if _flag(slots[i]["fields"]["fSave"]):
			if active >= 0:
				return _failure("Incoming index advertises more than one slot.")
			active = i
	var filename := Numbered.slot_filename(active)
	if filename.is_empty() or not source.has(filename) or fields["newBookmarkIndex"]["value"] != str(active):
		return _failure("Incoming index does not match its numbered file.")
	var payload := _inspect(source[filename], filename)
	if not payload.get("ok", false):
		return payload
	return {"ok": true, "slot": active, "bytes": source[filename], "bookmark": slots[active]}


static func _copy_pair(source: Dictionary, name: String, out: Dictionary, recovered: Array[String], invalid_backups: Array[String]) -> Dictionary:
	var picked := _choose(source, name)
	if not picked.get("ok", false):
		return picked
	out[name] = picked["bytes"]
	if picked["valid_backup"]:
		out[name + ".bak"] = source[name + ".bak"]
	elif source.has(name + ".bak"):
		invalid_backups.append(name + ".bak")
	if picked["used_backup"]:
		recovered.append(name)
	return {"ok": true}


static func _choose(source: Dictionary, name: String) -> Dictionary:
	var original := _inspect(source.get(name, PackedByteArray()), name)
	var backup_path := name + ".bak"
	var backup := _inspect(source.get(backup_path, PackedByteArray()), name)
	if original.get("ok", false):
		return {"ok": true, "bytes": source[name], "payload": original["payload"], "valid_backup": backup.get("ok", false), "used_backup": false}
	if backup.get("ok", false):
		return {"ok": true, "bytes": source[backup_path], "payload": backup["payload"], "valid_backup": true, "used_backup": true}
	return _failure("No valid primary or backup for %s (%s / %s)." % [name, original.get("error", ""), backup.get("error", "")])


static func _inspect(bytes: PackedByteArray, name: String) -> Dictionary:
	if bytes.is_empty():
		return _failure("missing or empty")
	var parsed := Reader.decode(bytes)
	if not parsed.get("ok", false):
		return parsed
	var payload: Dictionary = parsed["payload"]
	var fields: Dictionary = payload["fields"]
	match name:
		"system.dat":
			if payload["class_name"] != "SystemObject" or not _valid_index(fields) or parsed.get("thumbnail_bytes", -1) != 0:
				return _failure("invalid native system index")
		"config.dat":
			if payload["class_name"] != "ConfigDataBase" or parsed.get("thumbnail_bytes", -1) != 0:
				return _failure("invalid native configuration")
		_:
			var step: Variant = fields.get("hitretCount")
			var scene: Variant = fields.get("scenarioCall")
			var thumbnail_size: int = parsed.get("thumbnail_bytes", 0)
			if payload["class_name"] != "ScenarioObject" or not scene is String or scene.is_empty() or not _integer(step) or int(step["value"]) < 0:
				return _failure("invalid native Story cursor")
			if (name == "QSave.dat" and thumbnail_size != 0) or (name != "QSave.dat" and thumbnail_size == 0):
				return _failure("slot has the wrong native thumbnail envelope")
	return parsed


static func _valid_index(fields: Dictionary) -> bool:
	var slots: Variant = fields.get("bookmark")
	if not slots is Dictionary or slots.get("__type__") != "Array" or not slots.get("items") is Array or slots["items"].size() != Numbered.SLOT_COUNT:
		return false
	if not _boolean(fields.get("fQSave")) or not _integer(fields.get("newBookmarkIndex")):
		return false
	for entry: Variant in slots["items"]:
		if not entry is Dictionary or entry.get("__type__") != "CsxInstance" or entry.get("class_name") != "Bookmark" or not entry.get("fields") is Dictionary:
			return false
		var record: Dictionary = entry["fields"]
		var time: Variant = record.get("time")
		if not _boolean(record.get("fSave")) or not record.get("comment") is String or not time is Dictionary or time.get("__type__") != "CsxInstance" or time.get("class_name") != "Time" or not time.get("fields") is Dictionary:
			return false
		for key: String in Numbered.TIME_FIELDS:
			if not _integer(time["fields"].get(key)):
				return false
	return true


static func _integer(value: Variant) -> bool:
	return value is Dictionary and value.get("__type__") == "Integer" and value.get("value") is String and value["value"].is_valid_int()


static func _boolean(value: Variant) -> bool:
	return _integer(value) and value["value"] in ["0", "-1"]


static func _flag(value: Dictionary) -> bool:
	return value["value"] == "-1"


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
