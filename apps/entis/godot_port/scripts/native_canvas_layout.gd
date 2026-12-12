extends RefCounted
## One mapping between the Entis 800x600 canvas and the current viewport.
## Visual projection and script-visible cursor queries use the same transform.
const Geometry = preload("res://scripts/native_render_geometry.gd")
const LOGICAL_SIZE := Vector2(800.0, 600.0)


static func fit(viewport_size: Vector2) -> Transform2D:
	return fit_rect(Rect2(Vector2.ZERO, viewport_size))


static func fit_rect(bounds: Rect2) -> Transform2D:
	if not bounds.is_finite() or not bounds.has_area():
		return Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)
	var factor := minf(bounds.size.x / LOGICAL_SIZE.x, bounds.size.y / LOGICAL_SIZE.y)
	var origin := bounds.position + (bounds.size - LOGICAL_SIZE * factor) * 0.5
	return Transform2D(Vector2(factor, 0.0), Vector2(0.0, factor), origin)


static func safe_rect(viewport: Rect2, window_from_viewport: Transform2D,
		window_size: Vector2i, display_safe: Rect2i, gestures: Vector4i) -> Rect2:
	if not viewport.is_finite() or not viewport.has_area():
		return Rect2()
	var inverse: Variant = Geometry.inverse_or_null(window_from_viewport)
	if inverse == null or window_size.x <= 0 or window_size.y <= 0:
		return viewport
	var full := Rect2i(Vector2i.ZERO, window_size)
	var safe := full.intersection(display_safe) if display_safe.has_area() else full
	# Cutouts and gesture margins can overlap. Intersect rather than add.
	var start := Vector2i(maxi(0, gestures.x), maxi(0, gestures.y))
	var end := window_size - Vector2i(maxi(0, gestures.z), maxi(0, gestures.w))
	if end.x > start.x and end.y > start.y:
		safe = safe.intersection(Rect2i(start, end - start))
	var result := viewport.intersection(inverse * Rect2(safe)) if safe.has_area() else Rect2()
	# Insets can briefly describe the old orientation during a surface resize.
	return result if result.has_area() else viewport


static func logical_cursor(viewport_size: Vector2, viewport_point: Vector2) -> Vector2i:
	return cursor_from_fit(fit(viewport_size), viewport_point)


static func cursor_from_fit(layout: Transform2D, viewport_point: Vector2) -> Vector2i:
	var inverse: Variant = Geometry.inverse_or_null(layout)
	if inverse == null or not viewport_point.is_finite():
		return Vector2i.ZERO
	return Geometry.rounded_point_or_zero(inverse * viewport_point)
