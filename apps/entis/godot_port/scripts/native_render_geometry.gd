extends RefCounted
## Shared validation at the boundary to rendering and input geometry.
## Sprite placement and invertibility are shared by paint, readback and picking.

const INT32_LIMIT := 2147483648.0
const EGL_FIXED_POSITION := 0x0040
const EGL_FIXED_UNITS := 65536.0


static func normalized_crossing(crossing_degrees: float) -> float:
	return fposmod(crossing_degrees, 360.0) if is_finite(crossing_degrees) else NAN


static func sprite_transform(anchor: Vector2i, center: Vector2i, scale: Vector2,
		rotation_degrees: float, crossing_degrees: float, flags: int = 0) -> Transform2D:
	if not scale.is_finite() or not is_finite(rotation_degrees) or not is_finite(crossing_degrees):
		return _invalid_transform()
	var crossing := normalized_crossing(crossing_degrees)
	var radians := deg_to_rad(fmod(rotation_degrees, 360.0))
	var cos_x := cos(radians)
	var sin_x := sin(radians)
	# Exact collinearity must stay singular under arbitrary scales.
	if crossing == 0.0 or crossing == 180.0 or scale.x == 0.0 or scale.y == 0.0:
		return Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2(anchor))
	var x_axis := Vector2(cos_x * scale.x, sin_x * scale.x)
	var y_axis: Vector2
	match crossing:
		90.0:
			y_axis = Vector2(-sin_x * scale.y, cos_x * scale.y)
		270.0:
			y_axis = Vector2(sin_x * scale.y, -cos_x * scale.y)
		_:
			var vertical := radians + deg_to_rad(crossing)
			y_axis = Vector2(cos(vertical) * scale.y, sin(vertical) * scale.y)
	if crossing == 90.0:
		# Retain the existing orthogonal projection; this path also needs no
		# scene-tree carrier extra above its Control.
		var orthogonal := Transform2D(x_axis, y_axis, Vector2(anchor))
		orthogonal.origin -= orthogonal.basis_xform(Vector2(center))
		return orthogonal
	# Original EImageSprite promotes transformed destination and center to
	# signed 16.16 before eglGetRevolvedAxes rounds the pivot-adjusted origin.
	# Explicit EGL_FIXED_POSITION already supplies those raw integer units.
	var units := 1.0 if (flags & EGL_FIXED_POSITION) != 0 else EGL_FIXED_UNITS
	if not (fits_int32(anchor.x * units) and fits_int32(anchor.y * units)
		and fits_int32(center.x * units) and fits_int32(center.y * units)):
		return _invalid_transform()
	var raw_x := (float(anchor.x) - float(x_axis.x) * center.x - float(y_axis.x) * center.y) * units
	var raw_y := (float(anchor.y) - float(x_axis.y) * center.x - float(y_axis.y) * center.y) * units
	if not is_finite(raw_x) or not is_finite(raw_y):
		return _invalid_transform()
	var rounded_x := _round_even(raw_x)
	var rounded_y := _round_even(raw_y)
	if not fits_int32(rounded_x) or not fits_int32(rounded_y):
		return _invalid_transform()
	return Transform2D(x_axis, y_axis, Vector2(rounded_x, rounded_y) / EGL_FIXED_UNITS)


static func _round_even(value: float) -> float:
	var lower := floorf(value)
	var fraction := value - lower
	return lower + 1.0 if (fraction > 0.5 or (fraction == 0.5 and (int(lower) & 1) != 0)) else lower


static func _invalid_transform() -> Transform2D:
	return Transform2D(Vector2(INF, 0), Vector2.ZERO, Vector2.ZERO)


static func is_invertible(transform: Transform2D, min_abs_det: float = 0.0) -> bool:
	if not transform.is_finite():
		return false
	var det := transform.determinant()
	return is_finite(det) and absf(det) > min_abs_det


static func inverse_or_null(transform: Transform2D, min_abs_det: float = 0.0) -> Variant:
	if not is_invertible(transform, min_abs_det):
		return null
	var inverse := transform.affine_inverse()
	return inverse if inverse.is_finite() else null


static func has_finite_area(rect: Rect2) -> bool:
	return rect.position.is_finite() and rect.size.is_finite() and rect.end.is_finite() and rect.has_area()


static func fits_int32(value: float) -> bool:
	return is_finite(value) and value >= -INT32_LIMIT and value < INT32_LIMIT


static func script_point_or_null(x: Variant, y: Variant) -> Variant:
	if not (x is int or x is float) or not (y is int or y is float):
		return null
	var fx := float(x)
	var fy := float(y)
	if not fits_int32(fx) or not fits_int32(fy):
		return null
	return Vector2i(int(fx), int(fy))


static func rounded_point_or_zero(point: Vector2) -> Vector2i:
	var x := roundf(point.x)
	var y := roundf(point.y)
	if not fits_int32(x) or not fits_int32(y):
		return Vector2i.ZERO
	return Vector2i(int(x), int(y))
