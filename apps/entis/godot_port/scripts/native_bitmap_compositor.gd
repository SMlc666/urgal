extends RefCounted
## CPU bitmap composition independent of the VM, HostWindow and SceneTree.
## A readback paints one logical subtree in its own local coordinates; it is
## not a screenshot of the GPU renderer. Source images are never mutated.

const Geometry = preload("res://scripts/native_render_geometry.gd")
const BitmapTone = preload("res://scripts/native_bitmap_tone.gd")
const MAX_SURFACE_EDGE := 16_384
const MAX_SURFACE_PIXELS := 8_388_608
const MAX_LAYER_PIXELS := 16_777_216
const MAX_NODES := 1024
const MAX_DEPTH := 64

enum Status { OK, EMPTY, SURFACE_LIMIT, NODE_LIMIT, DEPTH_LIMIT, WORK_LIMIT, INVALID_TRANSFORM }
enum Omission { TEXT = 1, MOVIE = 2, SHADER = 4 }

class Layer extends RefCounted:
	var z_order := 0
	var visible := true
	var extent := Vector2i.ZERO
	var transform := Transform2D.IDENTITY
	var transparency := 0
	var background_enabled := false
	var background := Color.BLACK
	var bitmap: Image
	var tone: BitmapTone
	var text_bitmap: Image
	var mask: Image
	var mask_range := 256
	var mask_blend := 0
	var omitted_features := 0
	# A standalone tree holds Layers; an adapter can instead supply live
	# source records and resolve each only when the compositor visits it.
	var children: Array = []

class Readback extends RefCounted:
	var image: Image
	var status: int = Status.OK
	var omitted_features := 0

class Budget extends RefCounted:
	var surface_pixels := MAX_SURFACE_PIXELS
	var layer_pixels := MAX_LAYER_PIXELS
	var nodes := MAX_NODES
	var depth := MAX_DEPTH


static func ordered_for_paint(siblings: Array) -> Array:
	if siblings.size() <= 1:
		return siblings
	var order := paint_indices(siblings)
	var ordered: Array = []
	ordered.resize(siblings.size())
	for index in range(order.size()):
		ordered[index] = siblings[order[index]]
	return ordered


static func paint_indices(siblings: Array) -> Array[int]:
	# Original attachments insert *after* siblings at the same depth in the
	# native front-to-back list (upper_bound), then paint in reverse. Port
	# arrays retain insertion order; never rely on Godot's unstable tie sort.
	var order: Array[int] = []
	order.resize(siblings.size())
	for index in range(siblings.size()):
		order[index] = index
	order.sort_custom(func(a: int, b: int) -> bool:
		var za: int = siblings[a].z_order
		var zb: int = siblings[b].z_order
		return a > b if za == zb else za > zb)
	return order


static func opacity_for_transparency(transparency: int) -> float:
	return float(256 - clampi(transparency, 0, 256)) / 256.0


static func packed_rgb(rgb: int) -> Color:
	return Color(float((rgb >> 16) & 0xff) / 255.0, float((rgb >> 8) & 0xff) / 255.0, float(rgb & 0xff) / 255.0, 1.0)


# These limits apply before readback allocation, cropping and DrawImage resize.
static func surface_extent_allowed(extent: Vector2i, pixels: int = MAX_SURFACE_PIXELS) -> bool:
	return (extent.x > 0 and extent.y > 0 and extent.x <= MAX_SURFACE_EDGE and extent.y <= MAX_SURFACE_EDGE
		and extent.x * extent.y <= pixels)


static func checked_scaled_extent(extent: Vector2i, scale: Vector2) -> Vector2i:
	if not surface_extent_allowed(extent) or not scale.is_finite():
		return Vector2i.ZERO
	# Check floating dimensions before roundi/Vector2i can narrow them.
	var width := float(extent.x) * absf(scale.x)
	var height := float(extent.y) * absf(scale.y)
	if (not is_finite(width) or not is_finite(height)
		or width >= float(MAX_SURFACE_EDGE) + 0.5 or height >= float(MAX_SURFACE_EDGE) + 0.5):
		return Vector2i.ZERO
	var scaled := Vector2i(maxi(1, roundi(width)), maxi(1, roundi(height)))
	return scaled if surface_extent_allowed(scaled) else Vector2i.ZERO


static func compose(root: Variant, describe: Callable = Callable(), limits: Budget = null) -> Readback:
	var result := Readback.new()
	var root_layer := _layer(root, null, describe)
	if root_layer == null:
		result.status = Status.EMPTY
		return result
	var budget := Budget.new()
	if limits != null:
		budget.surface_pixels = clampi(limits.surface_pixels, 0, MAX_SURFACE_PIXELS)
		budget.layer_pixels = clampi(limits.layer_pixels, 0, MAX_LAYER_PIXELS)
		budget.nodes = clampi(limits.nodes, 0, MAX_NODES)
		budget.depth = clampi(limits.depth, 0, MAX_DEPTH)
	var extent := root_layer.extent
	if (extent.x <= 0 or extent.y <= 0) and root_layer.bitmap != null:
		extent = root_layer.bitmap.get_size()
	if extent.x <= 0 or extent.y <= 0:
		result.status = Status.EMPTY
		return result
	if not surface_extent_allowed(extent, budget.surface_pixels):
		result.status = Status.SURFACE_LIMIT
		return result
	var target := Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)
	# Root placement/opacity is deliberately ignored: the outer DrawImage
	# SpriteParam applies it once when transferring this local bitmap.
	result.status = _paint_tree(root, root_layer, target, Transform2D.IDENTITY, 1.0, 0, budget, result, describe)
	if result.status == Status.OK:
		result.image = target
	return result


static func _layer(source: Variant, parent: Variant, describe: Callable) -> Layer:
	return describe.call(source, parent) as Layer if describe.is_valid() else source as Layer


static func _paint_tree(source: Variant, layer: Layer, target: Image, placement: Transform2D, opacity: float,
		depth: int, budget: Budget, result: Readback, describe: Callable) -> int:
	if depth >= budget.depth:
		return Status.DEPTH_LIMIT
	if budget.nodes <= 0:
		return Status.NODE_LIMIT
	budget.nodes -= 1
	result.omitted_features |= layer.omitted_features
	var extent := layer.extent
	if layer.mask != null and layer.mask_range > 0 and layer.mask_range < 256 and not layer.children.is_empty() and extent.x > 0 and extent.y > 0:
		# The original alpha-image is a local group composite. Applying it to
		# each child independently would blend overlapping children twice.
		var area := extent.x * extent.y
		if not surface_extent_allowed(extent, budget.surface_pixels):
			return Status.SURFACE_LIMIT
		budget.surface_pixels -= area
		var group := Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)
		var code := _paint_group_contents(source, layer, group, Transform2D.IDENTITY, 1.0, depth, budget, result, describe, false)
		if code != Status.OK:
			return code
		return _paint_layer(target, group, extent, placement, opacity, budget, Color.TRANSPARENT,
			layer.mask, layer.mask_range, layer.mask_blend)
	return _paint_group_contents(source, layer, target, placement, opacity, depth, budget, result, describe, true)


static func _paint_group_contents(source: Variant, layer: Layer, target: Image, placement: Transform2D, opacity: float,
		depth: int, budget: Budget, result: Readback, describe: Callable, mask_own_bitmap: bool) -> int:
	var extent := layer.extent
	if extent.x > 0 and extent.y > 0:
		if layer.background_enabled:
			var status := _paint_layer(target, null, extent, placement, opacity, budget, layer.background)
			if status != Status.OK:
				return status
		if layer.bitmap != null and not layer.bitmap.is_empty():
			var status := _paint_layer(target, layer.bitmap, extent, placement, opacity, budget, Color.TRANSPARENT,
				layer.mask if mask_own_bitmap and layer.mask_range > 0 and layer.mask_range < 256 else null,
				layer.mask_range, layer.mask_blend, layer.tone)
			if status != Status.OK:
				return status
	if layer.text_bitmap != null and not layer.text_bitmap.is_empty():
		var status := _paint_layer(target, layer.text_bitmap, layer.extent, placement, opacity, budget, Color.TRANSPARENT)
		if status != Status.OK:
			return status
	if layer.children.size() > budget.nodes:
		return Status.NODE_LIMIT
	for child_source: Variant in ordered_for_paint(layer.children):
		var child := _layer(child_source, source, describe)
		if child == null or not child.visible or child.transparency >= 256:
			continue
		if not child.transform.is_finite() or not is_finite(child.transform.determinant()):
			return Status.INVALID_TRANSFORM
		# A singular ancestor contributes no pixels, including its whole
		# subtree. Testing before composition avoids roundoff resurrecting it.
		if not Geometry.is_invertible(child.transform):
			continue
		var child_placement := placement * child.transform
		var child_opacity := opacity * opacity_for_transparency(child.transparency)
		var status := _paint_tree(child_source, child, target, child_placement, child_opacity, depth + 1, budget, result, describe)
		if status != Status.OK:
			return status
	return Status.OK


static func _paint_layer(target: Image, source: Image, extent: Vector2i, placement: Transform2D, opacity: float,
		budget: Budget, fill: Color, mask: Image = null, mask_range: int = 256, mask_blend: int = 0, tone: BitmapTone = null) -> int:
	if not placement.is_finite() or not is_finite(placement.determinant()):
		return Status.INVALID_TRANSFORM
	if not Geometry.is_invertible(placement):
		return Status.OK
	var surface := Rect2i(Vector2i.ZERO, target.get_size())
	# Integer, full-opacity copies retain their existing Godot native blit.
	if placement.x == Vector2.RIGHT and placement.y == Vector2.DOWN and placement.origin.is_equal_approx(placement.origin.round()):
		var rounded := placement.origin.round()
		# Clip in floating coordinates before converting a translated origin.
		if rounded.x >= surface.size.x or rounded.y >= surface.size.y or rounded.x <= -float(extent.x) or rounded.y <= -float(extent.y):
			return Status.OK
		var origin := Vector2i(rounded)
		var visible := Rect2i(origin, extent).intersection(surface)
		if not visible.has_area():
			return Status.OK
		if (opacity == 1.0 and mask == null and tone != null and tone.can_remap_bytes()
			and source != null and source.get_size() == extent
			and source.get_format() in [Image.FORMAT_RGB8, Image.FORMAT_RGBA8]
			and visible.get_area() <= budget.surface_pixels):
			if visible.get_area() > budget.layer_pixels:
				return Status.WORK_LIMIT
			# Work only on the clipped region, never duplicate the original
			# frame or allocate an image based on its offscreen extent.
			var clip := source.get_region(Rect2i(visible.position - origin, visible.size))
			budget.layer_pixels -= visible.get_area()
			clip.convert(Image.FORMAT_RGBA8)
			tone.remap_bytes(clip)
			var clip_rect := Rect2i(Vector2i.ZERO, visible.size)
			_blend_bitmap_region(target, clip, clip_rect, visible.position)
			return Status.OK
		if (0.0 < opacity and opacity < 1.0 and placement.origin == rounded and mask == null and tone == null
				and source != null and source.get_size() == extent and source.get_format() == Image.FORMAT_RGBA8
				and visible.get_area() >= 16_384 and visible.get_area() <= budget.layer_pixels
				and ClassDB.class_exists("YzkCodec") and ClassDB.class_has_method("YzkCodec", "blend_translated_rgba8")):
			var codec: RefCounted = ClassDB.instantiate("YzkCodec")
			if codec.call("blend_translated_rgba8", target, source,
					Rect2i(visible.position - origin, visible.size), visible.position, opacity) == true:
				budget.layer_pixels -= visible.get_area()
				return Status.OK
		if opacity == 1.0 and mask == null and tone == null:
			budget.layer_pixels -= visible.get_area()
			if budget.layer_pixels < 0:
				return Status.WORK_LIMIT
			if source == null:
				target.fill_rect(visible, fill)
				return Status.OK
			if source.get_size() == extent:
				var raster := source
				if source.get_format() != Image.FORMAT_RGBA8:
					raster = source.duplicate()
					raster.convert(Image.FORMAT_RGBA8)
				_blend_bitmap_region(target, raster, Rect2i(visible.position - origin, visible.size), visible.position)
				return Status.OK
	return _blend_affine(target, source, extent, placement, opacity, budget, fill, mask, mask_range, mask_blend, false, tone)


static func _blend_bitmap_region(target: Image, source: Image, region: Rect2i, position: Vector2i) -> void:
	if source.detect_alpha() == Image.ALPHA_NONE:
		target.blit_rect(source, region, position)
	else:
		target.blend_rect(source, region, position)


static func draw_affine_bitmap(target: Image, source: Image, placement: Transform2D, transparency: int) -> int:
	# Legacy transformed DrawImage always writes even hidden transparent RGB;
	# preserve this and its direct nearest sample independently of readback.
	if not placement.is_finite() or not is_finite(placement.determinant()):
		return Status.INVALID_TRANSFORM
	if not Geometry.is_invertible(placement):
		return Status.OK
	return _blend_affine(target, source, source.get_size(), placement, opacity_for_transparency(transparency),
		null, Color.TRANSPARENT, null, 256, 0, true)


static func _blend_affine(target: Image, source: Image, extent: Vector2i, placement: Transform2D, opacity: float,
		budget: Budget, fill: Color, mask: Image, mask_range: int, mask_blend: int, plain_draw: bool, tone: BitmapTone = null) -> int:
	var dimensions := Vector2(extent)
	var inverse_value: Variant = Geometry.inverse_or_null(placement)
	if inverse_value == null:
		return Status.INVALID_TRANSFORM
	var inverse: Transform2D = inverse_value
	var bounds := Rect2(placement.origin, Vector2.ZERO)
	for corner: Vector2 in [Vector2(dimensions.x, 0), dimensions, Vector2(0, dimensions.y)]:
		var projected := placement * corner
		if not projected.is_finite():
			return Status.INVALID_TRANSFORM
		bounds = bounds.expand(projected)
	if not bounds.size.is_finite() or not bounds.end.is_finite():
		return Status.INVALID_TRANSFORM
	# Clip in floating space before floori/ceili, including plain DrawImage.
	bounds = bounds.intersection(Rect2(Vector2.ZERO, Vector2(target.get_size())))
	if not bounds.has_area():
		return Status.OK
	var x0 := maxi(0, floori(bounds.position.x))
	var x1 := mini(target.get_width(), ceili(bounds.end.x))
	var y0 := maxi(0, floori(bounds.position.y))
	var y1 := mini(target.get_height(), ceili(bounds.end.y))
	if x1 <= x0 or y1 <= y0:
		return Status.OK
	if budget != null:
		budget.layer_pixels -= (x1 - x0) * (y1 - y0)
		if budget.layer_pixels < 0:
			return Status.WORK_LIMIT
	var raster_size := Vector2(source.get_size()) if source != null else Vector2.ZERO
	var mask_size := Vector2(mask.get_size()) if mask != null else Vector2.ZERO
	var alpha_base := 256.0 - (mask_range * 256.0 + 256.0) * clampi(mask_blend, 0, 256) / 256.0
	for y in range(y0, y1):
		for x in range(x0, x1):
			var point := inverse * Vector2(x + 0.5, y + 0.5)
			if not point.is_finite() or point.x < 0.0 or point.y < 0.0 or point.x >= dimensions.x or point.y >= dimensions.y:
				continue
			var uv := Vector2.ZERO if plain_draw else point / dimensions
			var sample := Vector2i(point) if plain_draw else Vector2i(uv * raster_size)
			var color := source.get_pixelv(sample) if source != null else fill
			if tone != null:
				color = tone.apply(color)
			if mask != null:
				var mask_value := mask.get_pixelv(Vector2i(uv * mask_size)).r * 255.0
				color.a *= clampf(floorf(mask_value * mask_range + 0.5) + alpha_base, 0.0, 255.0) / 255.0
			color.a *= opacity
			if plain_draw or color.a > 0.0:
				var blended := target.get_pixel(x, y).blend(color)
				target.set_pixel(x, y, tone.quantize(blended) if tone != null else blended)
	return Status.OK
