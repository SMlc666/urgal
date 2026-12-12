extends SceneTree
const Merge = preload("res://scripts/native_profile_merge.gd")
const Numbered = preload("res://scripts/native_numbered_profile.gd")
const Writer = preload("res://scripts/native_save_writer.gd")
const Reader = preload("res://scripts/native_save_context.gd")
var thumb: Image

func _initialize() -> void:
	if Merge.eligible_filename("sAvE012.DAT.BAK") != "Save012.dat.bak" or Merge.eligible_filename("Save060.dat") != "" or Merge.eligible_filename("Save-01.dat") != "" or Merge.eligible_filename("system.dat.tmp") != "":
		_fail("native inventory accepted wrong filenames")
		return
	if not ClassDB.class_exists("YzkCodec"):
		print("PASS native merge filename contract")
		quit(0)
		return
	thumb = Image.create_empty(120, 90, false, Image.FORMAT_RGB8)
	thumb.fill(Color8(21, 37, 54))
	var primary := _slot(1)
	var additional := _slot(2)
	var further := _slot(3)
	var replacement := _slot(4)
	var quick: PackedByteArray = Writer.encode_quick_save(_story(5))["data"]
	var cfg: PackedByteArray = Writer._encode_context(_object("ConfigDataBase", {"volume": 0.5}))["data"]
	var index := _index([0], 0, true)
	var corrupt := PackedByteArray([0x42, 0x4d, 1])
	var base := {
		"system.dat": corrupt, "system.dat.bak": index,
		"Save000.dat": corrupt, "Save000.dat.bak": primary,
		"QSave.dat": quick, "config.dat": cfg, "config.dat.bak": corrupt
	}
	var base_before := base.duplicate(true)
	var together: Array[Dictionary] = [_incoming(3, additional), _incoming(12, further)]
	var r := Merge.plan(base, together, [])
	if not r.get("ok", false) or base != base_before:
		_fail("valid backup merge failed or mutated input: " + str(r.get("error", "")))
		return
	var files: Dictionary = r["files"]
	if files["Save000.dat"] != primary or files["Save000.dat.bak"] != primary or files["Save003.dat"] != additional or files["Save012.dat"] != further or files["QSave.dat"] != quick or files["config.dat"] != cfg or files["system.dat"] != files["system.dat.bak"] or files.has("config.dat.bak") or r["recovered"] != ["system.dat", "Save000.dat"] or r["discarded_invalid_backups"] != ["config.dat.bak"]:
		_fail("merge lost an unrelated file or selected the wrong backup")
		return
	var recovered_index := Reader.decode(files["system.dat"])
	var flags: Dictionary = recovered_index["payload"]["fields"]
	if flags["newBookmarkIndex"] != _int(12) or flags["gameClear"] != _int(9) or flags["fQSave"] != _int(-1):
		_fail("merge modified unrelated global state")
		return
	for i in 60:
		var expected := -1 if i in [0, 3, 12] else 0
		if flags["bookmark"]["items"][i]["fields"]["fSave"] != _int(expected):
			_fail("merged index has wrong occupied slots")
			return
	var incoming: Array[Dictionary] = [_incoming(0, replacement)]
	if Merge.plan(files, incoming, []).get("ok", false) or Merge.plan(files, incoming, [1]).get("ok", false):
		_fail("occupied slot replacement happened without exact permission")
		return
	var overwritten := Merge.plan(files, incoming, [0])
	if not overwritten.get("ok", false) or overwritten["files"]["Save000.dat"] != replacement or overwritten["files"]["Save000.dat.bak"] != primary or overwritten["files"]["Save003.dat"] != additional or overwritten["files"]["Save012.dat"] != further:
		_fail("explicit replacement did not preserve the predecessor and other slots")
		return
	var invalid_base := base.duplicate(true)
	invalid_base["Save000.dat.bak"] = corrupt
	var orphan := base.duplicate(true)
	orphan["Save005.dat"] = additional
	var duplicate: Array[Dictionary] = [together[0], together[0]]
	if Merge.plan(invalid_base, together, []).get("ok", false) or Merge.plan(orphan, together, []).get("ok", false) or Merge.plan(base, duplicate, []).get("ok", false):
		_fail("both-bad, orphan or duplicate input unexpectedly accepted")
		return
	print("PASS native multi-slot merge, explicit backup/overwrite, native index and isolation")
	quit(0)

func _incoming(slot: int, bytes: PackedByteArray) -> Dictionary:
	return {"system.dat": _index([slot], slot, false), Numbered.slot_filename(slot): bytes}

func _index(occupied: Array, newest: int, quick: bool) -> PackedByteArray:
	var slots := []
	var date := {}
	for key: String in Numbered.TIME_FIELDS:
		date[key] = _int(0)
	for i in 60:
		slots.append(_object("Bookmark", {"comment": "slot %d" % i, "time": _object("Time", date), "fSave": _int(-1 if i in occupied else 0)}))
	var state := _object("SystemObject", {"bookmark": {"__type__": "Array", "items": slots}, "newBookmarkIndex": _int(newest), "gameClear": _int(9), "fQSave": _int(-1 if quick else 0)})
	return Writer.encode_system_save(state)["data"]

func _slot(step: int) -> PackedByteArray:
	return Numbered.encode_slot(_story(step), thumb)["data"]

func _story(step: int) -> Dictionary:
	return _object("ScenarioObject", {"scenarioCall": "00_FIXTURE", "hitretCount": _int(step)})

func _int(value: int) -> Dictionary:
	return {"__type__": "Integer", "value": str(value)}

func _object(kind: String, fields: Dictionary) -> Dictionary:
	return {"__type__": "CsxInstance", "class_name": kind, "fields": fields}

func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
