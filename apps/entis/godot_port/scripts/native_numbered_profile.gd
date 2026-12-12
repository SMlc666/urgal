extends RefCounted
## Build a standalone normal save slot and the original title's slot index.

const Writer = preload("res://scripts/native_save_writer.gd")
const Reader = preload("res://scripts/native_save_context.gd")
const WIDTH := 120
const HEIGHT := 90
const BMP_HEADER_BYTES := 54
const SLOT_COUNT := 60
const TIME_FIELDS := ["nYear", "nMonth", "nDay", "nHour", "nMinute", "nSecond", "nWeek"]

static func slot_filename(slot: int) -> String:
	return "Save%03d.dat" % slot if slot >= 0 and slot < SLOT_COUNT else ""


static func eligible_filename(name: String) -> String:
	var lower := name.to_lower()
	var suffix := ".bak" if lower.ends_with(".bak") else ""
	var stem := lower.trim_suffix(suffix) if not suffix.is_empty() else lower
	if stem == "system.dat" or stem == "config.dat":
		return stem + suffix
	if stem == "qsave.dat":
		return "QSave.dat" + suffix
	if stem.length() == 11 and stem.begins_with("save") and stem.ends_with(".dat"):
		var number := stem.substr(4, 3)
		if number.is_valid_int():
			var canonical := slot_filename(int(number))
			if canonical.to_lower() == stem:
				return canonical + suffix
	return ""


static func encode_slot(story: Variant, thumbnail: Image) -> Dictionary:
	var bmp := pack_thumbnail(thumbnail)
	if not bmp.get("ok", false):
		return bmp
	var story_context := Writer.encode_quick_save(story)
	if not story_context.get("ok", false):
		return story_context
	var bytes: PackedByteArray = bmp["data"]
	bytes.append_array(story_context["data"])
	var inspection := Reader.inspect_container(bytes)
	if not inspection.get("ok", false) or inspection.get("thumbnail_bytes") != BMP_HEADER_BYTES + WIDTH * HEIGHT * 4:
		return _fail("Native numbered slot has an invalid BMP/Cotomi boundary.")
	return {"ok": true, "data": bytes}


static func pack_thumbnail(image: Image) -> Dictionary:
	if image == null or image.get_size() != Vector2i(WIDTH, HEIGHT) or image.is_compressed() or image.has_mipmaps():
		return _fail("A decoded 120×90 thumbnail without mipmaps is required.")
	var rgb: Image = image.duplicate()
	rgb.convert(Image.FORMAT_RGB8)
	var source := rgb.get_data()
	var bytes := PackedByteArray()
	bytes.resize(BMP_HEADER_BYTES + WIDTH * HEIGHT * 4)
	bytes[0] = 0x42
	bytes[1] = 0x4d
	bytes.encode_u32(2, bytes.size())
	bytes.encode_u32(10, BMP_HEADER_BYTES)
	bytes.encode_u32(14, 40) # Windows BITMAPINFOHEADER
	bytes.encode_s32(18, WIDTH)
	bytes.encode_s32(22, HEIGHT)
	bytes.encode_u16(26, 1)
	bytes.encode_u16(28, 32) # BI_RGB is zero; the fourth byte is opaque.
	bytes.encode_u32(34, WIDTH * HEIGHT * 4)
	var at := BMP_HEADER_BYTES
	for y in range(HEIGHT - 1, -1, -1):
		var from := y * WIDTH * 3
		for x in WIDTH:
			bytes[at] = source[from + 2]
			bytes[at + 1] = source[from + 1]
			bytes[at + 2] = source[from]
			bytes[at + 3] = 255
			from += 3
			at += 4
	return {"ok": true, "data": bytes}


static func project_system_for_slot(system: Variant, slot: int) -> Dictionary:
	if slot_filename(slot).is_empty() or not system is Dictionary or system.get("__type__") != "CsxInstance" or system.get("class_name") != "SystemObject" or not system.get("fields") is Dictionary:
		return _fail("A valid numbered slot and serialized SystemObject are required.")
	var fields: Dictionary = system["fields"]
	var bookmark: Variant = fields.get("bookmark")
	if not bookmark is Dictionary or bookmark.get("__type__") != "Array" or not bookmark.get("items") is Array or bookmark["items"].size() != SLOT_COUNT:
		return _fail("SystemObject does not have the expected 60-entry bookmark table.")
	var items: Array = []
	for i in SLOT_COUNT:
		var entry: Variant = bookmark["items"][i]
		if not entry is Dictionary or entry.get("__type__") != "CsxInstance" or entry.get("class_name") != "Bookmark" or not entry.get("fields") is Dictionary:
			return _fail("Invalid native Bookmark record.")
		var record: Dictionary = entry["fields"]
		var flag := _script_flag(record.get("fSave"))
		if flag == 1 or (i == slot and flag != -1):
			return _fail("The project system save does not mark this slot as occupied.")
		var projected_time := _project_time(record.get("time"), i == slot)
		if record.size() != 3 or projected_time.is_empty() or not record.get("comment") is String:
			return _fail("Invalid native bookmark date or comment.")
		items.append({
			"__type__": "CsxInstance", "class_name": "Bookmark",
			"fields": {"fSave": _integer(-1 if i == slot else 0), "comment": record["comment"] if i == slot else "", "time": projected_time}
		})
	if _script_flag(fields.get("fQSave")) == 1 or not _is_integer(fields.get("newBookmarkIndex")):
		return _fail("SystemObject lacks native quicksave or last-slot metadata.")
	# Export is a new single-slot profile, not a merge into a user's profile.
	# Other bookmarks must be empty rather than point to unshipped files.
	var out: Dictionary = system.duplicate(true)
	var out_fields: Dictionary = out["fields"]
	out_fields["fQSave"] = _integer(0)
	out_fields["newBookmarkIndex"] = _integer(slot)
	out_fields["bookmark"]["items"] = items
	return {"ok": true, "payload": out}


## Keep the whole index. Only remove the two port-only clock extensions.
static func normalize_system_clock_fields(system: Dictionary) -> Dictionary:
	if system.get("__type__") != "CsxInstance" or system.get("class_name") != "SystemObject" or not system.get("fields") is Dictionary:
		return _fail("Expected a serialized SystemObject.")
	var copy := system.duplicate(true)
	var bookmark: Variant = copy["fields"].get("bookmark")
	if not bookmark is Dictionary or bookmark.get("__type__") != "Array" or not bookmark.get("items") is Array or bookmark["items"].size() != SLOT_COUNT:
		return _fail("SystemObject is missing its original bookmark table.")
	for entry: Variant in bookmark["items"]:
		if not entry is Dictionary or entry.get("__type__") != "CsxInstance" or entry.get("class_name") != "Bookmark" or not entry.get("fields") is Dictionary:
			return _fail("Invalid Bookmark in the original bookmark table.")
		var time: Variant = entry["fields"].get("time")
		var projected := _project_time(time, true)
		if projected.is_empty():
			return _fail("Invalid Bookmark::time; system data was not changed.")
		entry["fields"]["time"] = projected
	return {"ok": true, "payload": copy}


static func _project_time(value: Variant, selected: bool) -> Dictionary:
	if not value is Dictionary or value.get("__type__") != "CsxInstance" or value.get("class_name") != "Time" or not value.get("fields") is Dictionary:
		return {}
	for key: Variant in value["fields"]:
		if key not in TIME_FIELDS and key not in ["nDayOfWeek", "nMilliSecond"]:
			return {}
	var out := {}
	for key: String in TIME_FIELDS:
		if not _is_integer(value["fields"].get(key)):
			return {}
		out[key] = value["fields"][key] if selected else _integer(0)
	# Native Bookmark Time stores seconds and nWeek, not the port-only
	# duplicate day-of-week and millisecond fields.
	return {"__type__": "CsxInstance", "class_name": "Time", "fields": out}


static func _is_integer(value: Variant) -> bool:
	return value is Dictionary and value.get("__type__") == "Integer" and value.get("value") is String and value["value"].is_valid_int()


static func _script_flag(value: Variant) -> int:
	if value is Dictionary and value.get("__type__") == "Integer":
		match value.get("value"):
			"0": return 0
			"-1": return -1
	return 1 # Unsupported representation (not a CSX boolean).


static func _integer(value: int) -> Dictionary:
	return {"__type__": "Integer", "value": str(value)}


static func _fail(error: String) -> Dictionary:
	return {"ok": false, "error": error}
