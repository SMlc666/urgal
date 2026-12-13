extends RefCounted

## SR.exe 415625: Wait.bmp. 419A05 / 41C026 paint a fixed top and a
## separately addressed heartbeat strip; 41A2B4 wraps the counter at 40.
## Tick rate and dimming are presentation estimates, not a progress meter.
var background: Image
var atlas: UrgalSurface
var ticks := 0.0


func capture(renderer: HySurfaceRenderer) -> void:
	background = renderer.framebuffer.surface.image.duplicate()
	var size := background.get_size()
	var shade := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	shade.fill(Color(0, 0, 0, 0.8))
	background.blend_rect(shade, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
	atlas = renderer.load_surface("SR/Wait")
	ticks = 0.0


func row() -> int:
	return maxi(0, int(ticks) % 40 - 29)


func advance(delta: float) -> bool:
	var previous := row()
	ticks += delta * 30.0
	return previous != row()


func paint(dst: UrgalSurface) -> bool:
	dst.image.blit_rect(background, Rect2i(Vector2i.ZERO, background.get_size()), Vector2i.ZERO)
	if atlas == null or atlas.get_width() != 240 or atlas.get_height() != 352:
		return false
	dst.blit_colorkey(atlas, Rect2i(0, 0, 240, 44), Vector2i(384, 392), Color.BLACK, 0.0)
	dst.blit_colorkey(atlas, Rect2i(0, 44 + 28 * row(), 240, 28), Vector2i(384, 436), Color.BLACK, 0.0)
	return true
