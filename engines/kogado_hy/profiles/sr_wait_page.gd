extends "res://engines/kogado_hy/hy_wait_page.gd"

## Title Start and Free Play transition between two complete pages. Type zero advances four
## of 128 blend levels per tick. The Wait heartbeat starts on the destination
## page, independently of real decoder progress. 30 Hz inferred from capture.
const FADE_TICKS := 32
const HZ := 30
var background: Image
var atlas: UrgalSurface
var ticks := 0.0
var _codec: Object
var _target: Image
var _departing := false


func capture(renderer: HySurfaceRenderer, codec: Object) -> void:
	bind_atlas(renderer)
	capture_source(renderer, codec)


func bind_atlas(renderer: HySurfaceRenderer) -> bool:
	atlas = renderer.load_surface("SR/Wait")
	return has_wait()


func capture_source(renderer: HySurfaceRenderer, codec: Object) -> void:
	background = renderer.framebuffer.surface.image.duplicate()
	_codec = codec
	_target = null
	_departing = false
	ticks = 0.0


func _step() -> int:
	return floori(ticks + 0.000001)


func has_wait() -> bool:
	return atlas != null and atlas.get_width() == 240 and atlas.get_height() == 352


func fading() -> bool:
	return has_wait() and _step() < FADE_TICKS


# Title goes from the last visible heartbeat to the initial black AVG
# panel. This is a whole-screen transition, not a script stage selector.
func depart(dst: UrgalSurface) -> void:
	background = dst.image.duplicate()
	_target = Image.create(background.get_width(), background.get_height(), false, Image.FORMAT_RGBA8)
	_target.fill(Color.BLACK)
	_departing = true
	ticks = 0.0


func row() -> int:
	if _departing:
		return 0
	return maxi(0, maxi(0, _step() - FADE_TICKS) % 40 - 29)


func advance(delta: float) -> bool:
	if not has_wait():
		return false
	var previous := row()
	var old_step := _step()
	ticks += maxf(0.0, delta) * HZ
	return (old_step < FADE_TICKS and _step() != old_step) or previous != row()


func _blend(weight: int) -> PackedByteArray:
	return HySurfaceRenderer.crossfade(background.get_data(), _target.get_data(), weight, _codec)


func paint(dst: UrgalSurface) -> bool:
	var size := background.get_size()
	var area := Rect2i(Vector2i.ZERO, size)
	if not has_wait():
		dst.image.blit_rect(background, area, Vector2i.ZERO)
		return false
	if _target == null:
		_target = Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
		_target.fill(Color.BLACK)
		_target.blit_rect(atlas.image, Rect2i(0, 0, 240, 72), Vector2i(384, 392))
	if _step() == 0:
		dst.image.blit_rect(background, area, Vector2i.ZERO)
	elif fading():
		dst.image.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, _blend(_step() * 4))
	else:
		dst.image.blit_rect(_target, area, Vector2i.ZERO)
		if row() != 0:
			dst.image.blit_rect(atlas.image, Rect2i(0, 44 + 28 * row(), 240, 28), Vector2i(384, 436))
	return true
