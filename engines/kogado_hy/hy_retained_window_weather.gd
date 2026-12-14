extends RefCounted
## Paint only the damage of a new Type 5 phase into the retained stage.
## The immutable upper planes are replayed in their original paint order.

class UpperPlanes extends UrgalSurface:
	var blits: Array[Array] = []

	func blit_rect(src: UrgalSurface, rect: Rect2i, pos: Vector2i) -> void:
		blits.append([src, rect, pos, -1])
		super.blit_rect(src, rect, pos)

	func blit_alpha(src: UrgalSurface, rect: Rect2i, pos: Vector2i, alpha_255: int = 255) -> void:
		blits.append([src, rect, pos, alpha_255])
		super.blit_alpha(src, rect, pos, alpha_255)

	func repaint(dst: UrgalSurface, damage: Rect2i) -> void:
		for layer in blits:
			var src: UrgalSurface = layer[0]
			var rect: Rect2i = layer[1]
			var pos: Vector2i = layer[2]
			if rect.size == Vector2i.ZERO:
				rect.size = Vector2i(src.get_width(), src.get_height())
			var clipped := damage.intersection(Rect2i(pos, rect.size))
			if not clipped.has_area():
				continue
			rect = Rect2i(rect.position + clipped.position - pos, clipped.size)
			if layer[3] >= 0:
				dst.blit_alpha(src, rect, clipped.position, layer[3])
			else:
				dst.blit_rect(src, rect, clipped.position)


var base: Image
var particles: HyRainEffect
var _mask: Image
var _unmasked_ink := false
var _bounds: Rect2i
var _level: int
var _count: int
var _upper: UpperPlanes
var _top: PackedInt32Array
var _bottom: PackedInt32Array


func _init(source: HyRainEffect, mask: Image, level: int, unmasked_ink := false) -> void:
	particles = HyRainEffect.new(0, true, source)
	_mask = mask
	_unmasked_ink = unmasked_ink
	_bounds = mask.get_used_rect() if mask != null else Rect2i(0, 0, HyRainEffect.SCREEN_W, HyRainEffect.SCREEN_H)
	_level = level
	_count = int((clampi(level, 0, 4) + 1) * HyRainEffect.MAX_DROPS / 5)
	_top.resize(_bounds.size.x)
	_bottom.resize(_bounds.size.x)


func record(target: UrgalSurface) -> UrgalSurface:
	_upper = UpperPlanes.new()
	_upper.image = target.image
	return _upper


func _mark(x: PackedInt32Array, y: PackedInt32Array) -> void:
	for i in _count:
		var col := x[i] - _bounds.position.x
		if col < 0 or col >= _bounds.size.x:
			continue
		var top := maxi(y[i], _bounds.position.y)
		var bottom := mini(y[i] + HyRainEffect.STREAK_LEN + 1, _bounds.end.y)
		if top < bottom:
			_top[col] = mini(_top[col], top)
			_bottom[col] = maxi(_bottom[col], bottom)


func advance(target: UrgalSurface, ticks: int) -> bool:
	if particles.tick_counter + ticks < 2:
		particles.advance_ticks(ticks)
		return false
	var unmasked := _mask == null
	if unmasked and (not _unmasked_ink or not _can_repair_unmasked(target)):
		# The original old field still spends its share of the joint
		# generator even when the frame has no drawable color change.
		particles.advance_ticks(ticks)
		return false
	_top.fill(_bounds.end.y)
	_bottom.fill(_bounds.position.y)
	_mark(particles.x, particles.y)
	var old_x := particles.x.slice(0, _count) if unmasked else PackedInt32Array()
	var old_y := particles.y.slice(0, _count) if unmasked else PackedInt32Array()
	particles.advance_ticks(ticks)
	if unmasked and old_x == particles.x.slice(0, _count) and old_y == particles.y.slice(0, _count):
		return false
	_mark(particles.x, particles.y)
	var before := target.image.get_data() if unmasked else PackedByteArray()
	var spans: Array[Rect2i] = []
	for i in _bounds.size.x:
		if _top[i] >= _bottom[i]:
			continue
		var pos := Vector2i(_bounds.position.x + i, _top[i])
		var span := Rect2i(pos, Vector2i(1, _bottom[i] - _top[i]))
		target.image.blit_rect(base, span, pos)
		spans.append(span)
	if spans.is_empty():
		return false
	if unmasked:
		particles.render_unmasked_window(target, _level)
	else:
		particles.render_masked_window(target, _mask, _level, _bounds)
	for span in spans:
		_upper.repaint(target, span)
	# Regions may be saturated or covered by immutable opaque foreground.
	# Compare the final bytes, not the fact that a particle was moved.
	return not unmasked or target.image.get_data() != before


func _can_repair_unmasked(target: UrgalSurface) -> bool:
	if target == null or not target.is_valid() or base == null or _upper == null:
		return false
	var image := target.image
	return image.get_size() == _bounds.size and base.get_size() == _bounds.size \
		and image.get_format() == Image.FORMAT_RGBA8 and base.get_format() == Image.FORMAT_RGBA8 \
		and not image.has_mipmaps() and not base.has_mipmaps()
