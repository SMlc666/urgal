extends RefCounted
## The authored name remains unchanged, including bare names or a suffix
## unlike the actual decoder. Optional receipts distinguish successful
## typed loads; legacy saves keep their explicit extension behavior.

static func kind(data: Dictionary, name: String) -> String:
	return str(data.get("media_kind", name.get_extension().to_lower()))

static func record(data: Dictionary, loaded_kind: String) -> void:
	if not loaded_kind.is_empty():
		data["media_kind"] = loaded_kind

static func valid_optional(data: Dictionary, type_name: String) -> bool:
	if type_name not in ["HostSprite", "HostResource"] or not data.has("media_kind"):
		return true
	var loaded_kind: Variant = data["media_kind"]
	var name: Variant = data.get("filename" if type_name == "HostSprite" else "name", "")
	if not name is String or name.is_empty() or not loaded_kind is String:
		return false
	if type_name == "HostSprite":
		return loaded_kind == "eri" and data.get("attached_resource") == null and not data.has("skin_image_source")
	return loaded_kind in ["eri", "mio"]
