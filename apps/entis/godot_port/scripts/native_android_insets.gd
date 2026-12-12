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
