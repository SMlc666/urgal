class_name UrgalNativeCpuPresenter
extends RefCounted

## Shared native CPU-frame path. The native host validates, copies and
## releases the engine's immutable lease; no engine-specific rendering
## policy is imposed here. Never submit a stale or intermediate blank frame
## after a native frame reports its actual logical size.
static func present(core_host: Object, framebuffer: UrgalFramebuffer) -> Dictionary:
	var rgba: PackedByteArray = core_host.call("acquire_framebuffer_rgba8")
	var width := int(core_host.call("get_framebuffer_width"))
	var height := int(core_host.call("get_framebuffer_height"))
	if width < 1 or height < 1 or width > 16384 or height > 16384 or rgba.size() != width * height * 4:
		return {"ok": false, "error": "Native core produced an invalid RGBA framebuffer"}
	if framebuffer != null:
		if framebuffer.logical_size != Vector2i(width, height) or framebuffer.surface == null:
			framebuffer.configure(width, height, false)
		if framebuffer.surface == null or framebuffer.surface.image == null:
			return {"ok": false, "error": "Unable to bind the native frame to its presentation surface"}
		framebuffer.surface.image.set_data(width, height, false, Image.FORMAT_RGBA8, rgba)
		framebuffer.present()
	return {"ok": true, "size": Vector2i(width, height)}
