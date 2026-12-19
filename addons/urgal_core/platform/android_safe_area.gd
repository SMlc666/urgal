class_name UrgalAndroidSafeArea
extends RefCounted
## Reads Android's system-gesture exclusion on the UI thread. The gameplay
## thread receives only an immutable value; no Android views are held here.

static func request_gesture_insets(deliver: Callable) -> void:
	if not OS.has_feature("android") or not Engine.has_singleton("AndroidRuntime"):
		return
	var runtime: Variant = Engine.get_singleton("AndroidRuntime")
	var activity: Variant = runtime.getActivity()
	if activity == null:
		deliver.call_deferred(Vector4i.ZERO)
		return
	var sample := func() -> void:
		var padding := Vector4i.ZERO
		# getSystemGestureInset* are available starting at API 29. The
		# version string is not an API level, so check the methods instead.
		var window: Variant = activity.getWindow()
		var decor: Variant = window.getDecorView() if window != null else null
		var insets: Variant = decor.getRootWindowInsets() if decor != null else null
		if insets != null and insets.has_java_method("getSystemGestureInsetLeft"):
			padding = Vector4i(insets.getSystemGestureInsetLeft(), insets.getSystemGestureInsetTop(),
				insets.getSystemGestureInsetRight(), insets.getSystemGestureInsetBottom())
		if deliver.is_valid():
			deliver.call_deferred(padding)
	activity.runOnUiThread(runtime.createRunnableFromGodotCallable(sample))


static func safe_rect(viewport: Rect2, window_from_viewport: Transform2D,
		window_size: Vector2i, display_safe: Rect2i, gestures: Vector4i) -> Rect2:
	if not viewport.is_finite() or not viewport.has_area():
		return Rect2()
	if not window_from_viewport.is_finite() or not is_finite(window_from_viewport.determinant()) \
			or window_from_viewport.determinant() == 0.0:
		return viewport
	var inverse := window_from_viewport.affine_inverse()
	if not inverse.is_finite() or window_size.x <= 0 or window_size.y <= 0:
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
