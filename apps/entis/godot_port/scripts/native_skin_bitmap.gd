extends RefCounted
## One ordinary skin-image descriptor resolver for live forms and hydrated
## form/button art. Decode through the same mounted archive and crop rules.

static func resolve(host: Variant, descriptor: Variant, prepared: Dictionary = {}) -> Dictionary:
	if host == null or not descriptor is Dictionary or descriptor.is_empty():
		return {}
	var filename: Variant = descriptor.get("filename", "")
	var archive_hint: Variant = descriptor.get("archive_hint", "")
	var crop: Variant = descriptor.get("crop", [0, 0, 0, 0])
	if not filename is String or filename.is_empty() or not archive_hint is String or not crop is Array or crop.size() != 4:
		return {}
	for component: Variant in crop:
		if not component is int and not (component is float and is_finite(component) and component == floorf(component)):
			return {}
	var result: Dictionary = host.load_image(filename, archive_hint) if prepared.is_empty() else host._load_image_internal(filename, archive_hint, prepared)
	if not result.get("ok", false) or result.get("image") == null:
		return {}
	var image: Image = result["image"]
	if int(crop[2]) > 0 and int(crop[3]) > 0:
		var bounded := Rect2i(int(crop[0]), int(crop[1]), int(crop[2]), int(crop[3])).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
		if bounded.size.x > 0 and bounded.size.y > 0:
			image = image.get_region(bounded)
	var texture := ImageTexture.create_from_image(image)
	return {"image": image, "texture": texture, "descriptor": descriptor} if texture != null else {}
