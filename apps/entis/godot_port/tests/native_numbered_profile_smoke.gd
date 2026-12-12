extends SceneTree
const Profile = preload("res://scripts/native_numbered_profile.gd")
const Reader = preload("res://scripts/native_save_context.gd")

func _initialize() -> void:
	if Profile.slot_filename(-1) != "" or Profile.slot_filename(0) != "Save000.dat" or Profile.slot_filename(59) != "Save059.dat" or Profile.slot_filename(60) != "":
		_fail("numbered slot bounds out of contract")
		return
	var image := Image.create_empty(120, 90, false, Image.FORMAT_RGBA8)
	image.fill(Color8(21, 37, 51, 255))
	image.set_pixel(0, 0, Color8(1, 2, 3, 4))
	image.set_pixel(0, 89, Color8(201, 202, 203, 204))
	var packed := Profile.pack_thumbnail(image)
	var bitmap: PackedByteArray = packed.get("data", PackedByteArray())
	var meta := Reader.inspect_thumbnail(bitmap)
	var top_row := 54 + 89 * 120 * 4
	if not meta.get("ok", false) or meta["end"] != 43254 or bitmap.slice(54, 58) != PackedByteArray([203, 202, 201, 255]) or bitmap.slice(top_row, top_row + 4) != PackedByteArray([3, 2, 1, 255]) or Profile.pack_thumbnail(Image.create_empty(119, 90, false, Image.FORMAT_RGB8)).get("ok", false):
		_fail("bitmap header, row order or BGR channel order differs")
		return

	var bookmarks: Array = []
	for i in 60:
		var date := _object("Time", {"nYear": _int(2026), "nMonth": _int(10), "nDay": _int(14), "nWeek": _int(3), "nHour": _int(12), "nMinute": _int(1), "nSecond": _int(2), "nMilliSecond": _int(123), "nDayOfWeek": _int(3)})
		bookmarks.append(_object("Bookmark", {"fSave": _int(-1 if i in [3, 7] else 0), "comment": "fixture %d" % i, "time": date}))
	var system := _object("SystemObject", {"bookmark": {"__type__": "Array", "items": bookmarks}, "newBookmarkIndex": _int(7), "fQSave": _int(-1), "gameClear": _int(7)})
	var preserved := system.duplicate(true)
	var valid := Profile.project_system_for_slot(system, 3)
	if not valid.get("ok", false) or system != preserved or Profile.project_system_for_slot(system, 0).get("ok", false):
		_fail("projection accepted an empty slot or mutated the source profile")
		return
	var exported: Dictionary = valid["payload"]["fields"]
	var kept: Dictionary = exported["bookmark"]["items"][3]["fields"]
	var cleared: Dictionary = exported["bookmark"]["items"][7]["fields"]
	if exported["newBookmarkIndex"] != _int(3) or exported["fQSave"] != _int(0) or exported["gameClear"] != _int(7) or kept["fSave"] != _int(-1) or kept["comment"] != "fixture 3" or kept["time"]["fields"].size() != 7 or kept["time"]["fields"]["nWeek"] != _int(3) or cleared["fSave"] != _int(0) or not cleared["comment"].is_empty() or cleared["time"]["fields"]["nYear"] != _int(0):
		_fail("selected index, date, comment or inactive metadata is wrong")
		return
	if ClassDB.class_exists("YzkCodec"):
		var story := _object("ScenarioObject", {"scenarioCall": "00_FIXTURE", "hitretCount": _int(1)})
		var slot := Profile.encode_slot(story, image)
		var path := "user://phase5-numbered-smoke-%d.dat" % OS.get_process_id()
		var f := FileAccess.open(path, FileAccess.WRITE)
		if not slot.get("ok", false) or f == null:
			_fail("native numbered file encode failed")
			return
		f.store_buffer(slot["data"])
		f.close()
		var decoded := Reader.read(path)
		var thumb := Reader.read_thumbnail(path)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		var original := image.duplicate()
		original.convert(Image.FORMAT_RGB8)
		if not decoded.get("ok", false) or decoded["payload"] != story or not thumb.get("ok", false) or thumb["image"].get_data() != original.get_data():
			_fail("independent native reader did not recover exact thumbnail and story")
			return
	print("PASS native numbered profile, bookmark isolation, and bitmap/Story contract")
	quit(0)

func _int(value: int) -> Dictionary:
	return {"__type__": "Integer", "value": str(value)}

func _object(type: String, fields: Dictionary) -> Dictionary:
	return {"__type__": "CsxInstance", "class_name": type, "fields": fields}

func _fail(message: String) -> void:
	printerr("FAIL " + message)
	quit(1)
