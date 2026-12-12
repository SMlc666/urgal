extends RefCounted
## Cotomi format policy; no filesystem changes or JSON fallback.

const Reader = preload("res://scripts/native_save_context.gd")
const Writer = preload("res://scripts/native_save_writer.gd")
const Numbered = preload("res://scripts/native_numbered_profile.gd")

static func encode(name: String, source: Dictionary, thumbnail: Image = null) -> Dictionary:
	if name.is_empty() or name.ends_with(".bak") or name != Numbered.eligible_filename(name):
		return fail("Unsupported native save target: " + name)
	var payload := source
	var output: Dictionary
	match name:
		"system.dat":
			var projected := Numbered.normalize_system_clock_fields(payload)
			if not projected.get("ok", false):
				return projected
			payload = projected["payload"]
			output = Writer.encode_system_save(payload)
		"config.dat":
			if not payload.get("fields") is Dictionary:
				return fail("Invalid configuration fields.")
			payload = payload.duplicate(true)
			for field: String in ["volBgm", "volSe", "volSysSe", "volVoice"]:
				var value: Variant = payload["fields"].get(field)
				if not (value is float or value is int):
					return fail("Invalid configuration volume: " + field)
				payload["fields"][field] = float(value)
			output = Writer.encode_config_save(payload)
		"QSave.dat":
			output = Writer.encode_quick_save(payload)
		_:
			output = Numbered.encode_slot(payload, thumbnail)
	if not output.get("ok", false):
		return output
	var reopened := Reader.decode(output["data"])
	var expected := Writer.pack_payload(payload)
	var actual := Writer.pack_payload(reopened.get("payload"))
	if not expected.get("ok", false) or not actual.get("ok", false) or expected["data"] != actual["data"]:
		return fail("Cotomi payload read-back mismatch: " + name)
	if name.begins_with("Save"):
		var bmp := Reader.decode_thumbnail(output["data"])
		var image: Image = bmp.get("image")
		var reference := thumbnail.duplicate()
		reference.convert(Image.FORMAT_RGB8)
		if image == null or image.get_size() != reference.get_size() or image.get_data() != reference.get_data():
			return fail("Cotomi thumbnail read-back mismatch: " + name)
	return output

static func fail(error: String) -> Dictionary:
	return {"ok": false, "error": error}
