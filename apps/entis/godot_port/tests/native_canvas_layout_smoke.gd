extends "res://tests/smoke_test_base.gd"
const Adv = preload("res://scripts/adv_player.gd")
const Geometry = preload("res://scripts/native_render_geometry.gd")
const Layout = preload("res://scripts/native_canvas_layout.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	expect(root.content_scale_aspect == Window.CONTENT_SCALE_ASPECT_EXPAND,
		"Godot must not letterbox before Entis fits its own canvas")
	for scenario: Array in [
		[Vector2(800, 600), Vector2.ZERO, 1.0],
		[Vector2(1280, 960), Vector2.ZERO, 1.6],
		[Vector2(1280, 800), Vector2(106.6666667, 0), 4.0 / 3.0],
		[Vector2(800, 1000), Vector2(0, 200), 1.0],
		[Vector2(1600, 900), Vector2(200, 0), 1.5],
	]:
		var viewport: Vector2 = scenario[0]
		var transform := Layout.fit(viewport)
		expect(transform.origin.is_equal_approx(scenario[1]) and is_equal_approx(transform.x.x, scenario[2]),
			"Fit must preserve the aspect ratio and apply only the required bars: %s" % viewport)
		var logical := Vector2(127, 401)
		expect(Layout.logical_cursor(viewport, transform * logical) == Vector2i(logical),
			"Hit-test cursor must invert the exact visual placement: %s" % viewport)
	expect(Layout.logical_cursor(Vector2.ZERO, Vector2(5, 17)) == Vector2i.ZERO,
		"A minimized or uninitialized viewport must not divide by zero")
	var non_finite := Transform2D.IDENTITY
	non_finite.origin.x = NAN
	var zero := Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)
	expect(Layout.fit(Vector2(INF, 100)).is_finite(), "Invalid dimensions cannot publish a non-finite canvas")
	expect(Layout.logical_cursor(Vector2(800, 600), Vector2(NAN, 0)) == Vector2i.ZERO,
		"Non-finite pointer coordinates cannot narrow into script coordinates")
	expect(Geometry.inverse_or_null(non_finite) == null and Geometry.inverse_or_null(zero) == null,
		"An invalid or singular transform has no inverse")
	var rect := Rect2(0, 0, 800, 600)
	expect(not Adv._transformed_rect_covers_rect(non_finite, rect, rect)
		and not Adv._transformed_rect_covers_rect(zero, rect, rect)
		and not Adv._transformed_rect_covers_rect(Transform2D.IDENTITY, rect, Rect2()),
		"Invalid geometry and zero extent never certify background occlusion")
	_check_android_safe_area()
	finish_success("PASS single native canvas fit, window aspect policy and cursor round trip")


func _check_android_safe_area() -> void:
	var viewport := Rect2(0, 0, 1200, 600)
	var pixels := Vector2i(2400, 1200)
	var window_from_viewport := Transform2D(0.0, Vector2(2, 2), 0.0, Vector2.ZERO)
	var cutout_safe := Rect2i(104, 0, 2296, 1200)
	var gestures := Vector4i(52, 0, 80, 72)
	var safe := Layout.safe_rect(viewport, window_from_viewport, pixels, cutout_safe, gestures)
	expect(safe.is_equal_approx(Rect2(52, 0, 1108, 564)),
		"Cutout overlaps the left gesture zone; right/bottom are excluded independently")
	var layout := Layout.fit_rect(safe)
	var footprint := Rect2(layout.origin, Layout.LOGICAL_SIZE * layout.x.x)
	expect(safe.encloses(footprint), "Projected controls are entirely inside the combined Android safe rectangle")
	var corner := Vector2(799, 599)
	expect(Layout.cursor_from_fit(layout, layout * corner) == Vector2i(corner),
		"Asymmetric insets cannot separate native drawing from script input coordinates")
	expect(not footprint.has_point(Vector2(20, 250)), "Gesture gutter is outside the interactive canvas")
	expect(Layout.safe_rect(viewport, window_from_viewport, pixels, Rect2i(), Vector4i.ZERO) == viewport,
		"Missing Android insets retain the ordinary canvas")
	expect(Layout.safe_rect(viewport, window_from_viewport, pixels, Rect2i(4000, 0, 100, 100), Vector4i.ZERO) == viewport,
		"Stale orientation insets cannot permanently collapse the canvas")
	expect(Layout.safe_rect(Rect2(), window_from_viewport, pixels, cutout_safe, gestures) == Rect2(),
		"Destroyed Android surfaces have no usable area")
