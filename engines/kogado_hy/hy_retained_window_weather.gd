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
var _bounds: Rect2i
var _level: int
var _count: int
var _upper: UpperPlanes
var _top: PackedInt32Array
var _bottom: PackedInt32Array


func _init(source: HyRainEffect, mask: Image, level: int) -> void:
	particles = HyRainEffect.new(0, true, source)
	_mask = mask
	_bounds = mask.get_used_rect()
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
		return particles.advance_ticks(ticks)
	_top.fill(_bounds.end.y)
	_bottom.fill(_bounds.position.y)
	_mark(particles.x, particles.y)
	particles.advance_ticks(ticks)
	_mark(particles.x, particles.y)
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
	particles.render_masked_window(target, _mask, _level, _bounds)
	for span in spans:
		_upper.repaint(target, span)
	return true
