class_name UrgalRenderBackend
extends RefCounted

## Runtime rendering backend detection & Vulkan-priority / GLES3-fallback helper.
##
## Reports whether the active Godot session is running on a RenderingDevice
## backend (Vulkan `mobile` / `forward_plus`) or fell back to OpenGL ES 3
## (`gl_compatibility`) or headless mode, and exposes capability queries for
## GPU compute shaders and MRT-class accelerated paths.

const BACKEND_VULKAN_MOBILE := "vulkan_mobile"
const BACKEND_GLES3 := "gl_compatibility"
const BACKEND_HEADLESS := "headless"

static var _test_override: Dictionary = {}


static func set_test_override(override: Dictionary) -> void:
	_test_override = override.duplicate(true)


static func clear_test_override() -> void:
	_test_override.clear()


static func has_test_override() -> bool:
	return not _test_override.is_empty()


static func get_configured_rendering_method(mobile := false) -> String:
	var key := "rendering/renderer/rendering_method.mobile" if mobile \
		else "rendering/renderer/rendering_method"
	return String(ProjectSettings.get_setting(key, "gl_compatibility"))


static func is_opengl3_fallback_enabled() -> bool:
	return bool(ProjectSettings.get_setting(
		"rendering/rendering_device/fallback_to_opengl3", true
	))


static func is_gles_fallback_enabled() -> bool:
	return bool(ProjectSettings.get_setting(
		"rendering/gl_compatibility/fallback_to_gles", true
	))


static func has_rendering_device() -> bool:
	if _test_override.has("has_rendering_device"):
		return bool(_test_override["has_rendering_device"])
	return RenderingServer.get_rendering_device() != null


static func get_active_rendering_method() -> String:
	if _test_override.has("rendering_method"):
		return String(_test_override["rendering_method"])
	if DisplayServer.get_name() == "headless":
		return BACKEND_HEADLESS
	if RenderingServer.has_method("get_current_rendering_method"):
		var current := String(RenderingServer.call("get_current_rendering_method"))
		if not current.is_empty():
			return current
	if RenderingServer.get_rendering_device() != null:
		return "mobile"
	return BACKEND_GLES3


static func get_active_backend() -> String:
	if _test_override.has("backend"):
		return String(_test_override["backend"])
	if DisplayServer.get_name() == "headless":
		return BACKEND_HEADLESS
	if has_rendering_device():
		return BACKEND_VULKAN_MOBILE
	return BACKEND_GLES3


static func is_vulkan_mobile() -> bool:
	return get_active_backend() == BACKEND_VULKAN_MOBILE


static func is_gles3_fallback() -> bool:
	return get_active_backend() == BACKEND_GLES3


static func is_headless() -> bool:
	return get_active_backend() == BACKEND_HEADLESS


static func supports_compute() -> bool:
	if _test_override.has("supports_compute"):
		return bool(_test_override["supports_compute"])
	return has_rendering_device()


static func supports_mrt() -> bool:
	if _test_override.has("supports_mrt"):
		return bool(_test_override["supports_mrt"])
	return has_rendering_device()


static func get_device_name() -> String:
	if _test_override.has("device_name"):
		return String(_test_override["device_name"])
	var rd := RenderingServer.get_rendering_device()
	if rd != null:
		return rd.get_device_name()
	return RenderingServer.get_video_adapter_name()


static func get_driver_name() -> String:
	if _test_override.has("driver_name"):
		return String(_test_override["driver_name"])
	if RenderingServer.has_method("get_current_rendering_driver_name"):
		var drv := String(RenderingServer.call("get_current_rendering_driver_name"))
		if not drv.is_empty():
			return drv
	return "vulkan" if has_rendering_device() else "opengl3"


static func get_adapter_info() -> Dictionary:
	var backend := get_active_backend()
	var method := get_active_rendering_method()
	var configured := get_configured_rendering_method(false)
	var configured_mobile := get_configured_rendering_method(true)
	var has_rd := has_rendering_device()
	var can_compute := supports_compute()
	var can_mrt := supports_mrt()
	return {
		"backend": backend,
		"rendering_method": method,
		"driver_name": get_driver_name(),
		"device_name": get_device_name(),
		"has_rendering_device": has_rd,
		"supports_compute": can_compute,
		"supports_mrt": can_mrt,
		"fallback_to_opengl3": is_opengl3_fallback_enabled(),
		"fallback_to_gles": is_gles_fallback_enabled(),
		"configured_method": configured,
		"configured_method_mobile": configured_mobile,
		"is_fallback": backend == BACKEND_GLES3 and (configured == "mobile" or configured_mobile == "mobile"),
	}
