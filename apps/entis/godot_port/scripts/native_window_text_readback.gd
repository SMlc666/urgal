extends RefCounted
## Bounded, synchronous rendition of authored label text for Window bitmap
## reads. The viewport still owns ordinary presentation. This is not a GPU
## screenshot, nor a promise of identical platform font rasterization.

const Style = preload("res://scripts/native_text_style.gd")
const MAX_EXTENT := 2048

class Budget extends RefCounted:
	var surface_pixels := 2_097_152
	var raster_pixels := 2_097_152
	var characters := 8192
	var glyph_ops := 16384
	var atlases: Dictionary = {}
	var glyphs_in_atlas: Dictionary = {}


static func make_surface(extent: Vector2i, budget: Budget) -> Image:
	if extent.x <= 0 or extent.y <= 0 or extent.x > MAX_EXTENT or extent.y > MAX_EXTENT:
		return null
	var area := extent.x * extent.y
	if area > budget.surface_pixels:
		return null
	budget.surface_pixels -= area
	return Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)


static func paint(target: Image, content: String, origin: Vector2i, authored: Dictionary,
		border: bool, visible_count: int, reveal: Vector3, budget: Budget, message: bool = false) -> bool:
	if content.is_empty() or visible_count == 0:
		return true
	if content.length() > budget.characters or target == null:
		return false
	if origin.x < -MAX_EXTENT or origin.y < -MAX_EXTENT:
		return false
	if origin.x >= target.get_width() or origin.y >= target.get_height():
		return true
	budget.characters -= content.length()
	var layout := Style.layout_run(content, maxi(1, target.get_width() - origin.x), authored, message)
	return _paint_layout(target, layout, origin, authored, border, visible_count, reveal, budget)


static func _paint_layout(target: Image, layout: Dictionary, origin: Vector2i, authored: Dictionary,
		border: bool, visible_count: int, reveal: Vector3, budget: Budget) -> bool:
	if not layout.get("ok", false):
		return false
	var server := TextServerManager.get_primary_interface()
	var foreground := Style._color(authored.get("text", {}))
	var shadow: Dictionary = authored.get("shadow", {})
	var shadow_color := Style._color(shadow) if not shadow.is_empty() else Color.TRANSPARENT
	var shadow_x := int(shadow.get("x", 0))
	var shadow_y := int(shadow.get("y", 0))
	if shadow_x < -MAX_EXTENT or shadow_x > MAX_EXTENT or shadow_y < -MAX_EXTENT or shadow_y > MAX_EXTENT:
		return false
	var shadow_offset := Vector2i(shadow_x, shadow_y)
	var complete := true
	for entry: Dictionary in layout.placements:
		var glyph: Dictionary = entry.glyph
		var at := origin + Vector2i(entry.at)
		if at.y > target.get_height() + 256:
			break
		var index: int = entry.index
		if visible_count >= 0 and index >= visible_count:
			continue
		var fade := clampf((reveal.x - float(index) * reveal.y) / reveal.z, 0.0, 1.0) if reveal.z > 0.0 else 1.0
		if fade <= 0.0:
			continue
		if budget.glyph_ops <= 0:
			return false
		budget.glyph_ops -= 1
		if not glyph.has("font_rid"):
			complete = false
			continue
		var pos := Vector2(at) + Vector2(glyph.offset)
		var fg := foreground
		var outline := shadow_color
		fg.a *= fade
		outline.a *= fade
		if outline.a > 0.0:
			complete = _glyph(server, target, glyph, pos + Vector2(shadow_offset), outline, 0, budget) and complete
			if border:
				complete = _glyph(server, target, glyph, pos, outline, 2, budget) and complete
		complete = _glyph(server, target, glyph, pos, fg, 0, budget) and complete
	return complete


static func _glyph(server: TextServer, target: Image, glyph: Dictionary, pos: Vector2,
		color: Color, outline: int, budget: Budget) -> bool:
	var rid: RID = glyph["font_rid"]
	var flags := int(glyph["flags"])
	if (flags & (TextServer.GRAPHEME_IS_SPACE | TextServer.GRAPHEME_IS_VIRTUAL)) != 0:
		return true
	if not rid.is_valid():
		return false
	var glyph_index := int(glyph["index"])
	var glyph_size := Vector2i(int(glyph["font_size"]), outline)
	server.font_render_glyph(rid, glyph_size, glyph_index)
	var atlas_index := server.font_get_glyph_texture_idx(rid, glyph_size, glyph_index)
	if atlas_index < 0:
		return false
	var key := [rid, glyph_size, atlas_index]
	var glyph_key := [rid, glyph_size, glyph_index]
	var uv := Rect2i(server.font_get_glyph_uv_rect(rid, glyph_size, glyph_index))
	var atlas: Image = budget.atlases.get(key)
	# Refresh for every novel glyph even when it fits inside an already
	# cached atlas. Some TextServer implementations may return a snapshot.
	if not budget.glyphs_in_atlas.has(glyph_key) or not _atlas_contains(atlas, uv):
		if not budget.atlases.has(key) and budget.atlases.size() >= 64:
			return false
		atlas = server.font_get_texture_image(rid, glyph_size, atlas_index)
		if not _atlas_contains(atlas, uv):
			return false
		budget.atlases[key] = atlas
		budget.glyphs_in_atlas[glyph_key] = true
	var at := Vector2i((pos + server.font_get_glyph_offset(rid, glyph_size, glyph_index)).round())
	var clipped := Rect2i(at, uv.size).intersection(Rect2i(Vector2i.ZERO, target.get_size()))
	budget.raster_pixels -= clipped.get_area()
	if budget.raster_pixels < 0:
		return false
	for y in range(clipped.position.y, clipped.end.y):
		for x in range(clipped.position.x, clipped.end.x):
			var alpha := atlas.get_pixel(x - at.x + uv.position.x, y - at.y + uv.position.y).a * color.a
			if alpha > 0.0:
				var over := color
				over.a = alpha
				target.set_pixel(x, y, target.get_pixel(x, y).blend(over))
	return true

static func _atlas_contains(atlas: Image, rect: Rect2i) -> bool:
	# A regular grayscale atlas stores coverage in alpha. Color and distance
	# field atlases are a different rendering contract, not flat alpha masks.
	return (atlas != null and atlas.get_format() == Image.FORMAT_LA8
		and atlas.get_width() <= MAX_EXTENT and atlas.get_height() <= MAX_EXTENT
		and Rect2i(Vector2i.ZERO, atlas.get_size()).encloses(rect))
