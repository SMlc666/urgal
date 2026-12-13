extends RefCounted

## Album transition only affects thumbnail paint, not page selection, the
## background, LightPanel or hit tests. Keep asset names, never a screen grab.
var _tick := -1
var _elapsed := 0.0
var _current := {}
var _previous := {}


func begin(opening := false) -> void:
	# Copy the prior thumbnail only from an idle page.
	_previous = {} if opening or _tick >= 0 else _current
	_current = {}
	_tick = 0
	_elapsed = 0.0


func advance(delta: float) -> bool:
	if _tick < 0 or delta <= 0.0:
		return false
	# Use the player's 30 Hz clock. Advance once per positive
	# update, not by the whole number of ticks in a late frame.
	_elapsed += delta * 30.0
	var ticks := floori(_elapsed + 0.000001)
	if ticks <= 0:
		return false
	_elapsed -= ticks
	_tick += 1
	var repaint := not _current.is_empty() or not _previous.is_empty()
	if _tick >= 40:
		_tick = -1
		_previous.clear()
	return repaint


func thumbnail(slot: int, asset: String, renderer: HySurfaceRenderer) -> Dictionary:
	if asset.is_empty():
		_current.erase(slot)
	else:
		_current[slot] = asset
	var previous := String(_previous.get(slot, ""))
	@warning_ignore("integer_division")
	var weight := 128 if _tick < 0 else 4 * clampi(_tick - slot / 5 - slot % 5, 0, 32)
	if weight == 128 or previous == asset:
		return {"asset": asset, "blit": Callable()}
	if weight == 0:
		return {"asset": previous, "blit": Callable()}
	if asset.is_empty():
		return {"asset": previous, "blit": _mix.bind(renderer, "", 128 - weight)}
	return {"asset": asset, "blit": _mix.bind(renderer, previous, weight)}


func _mix(src: Image, tile: Rect2i, pos: Vector2i, renderer: HySurfaceRenderer, previous: String, weight: int) -> void:
	# Two images crossfade directly. For either missing image
	# substitute the page below this cell, not black or the previous BG.
	var dst := renderer.framebuffer.surface.image
	var old := renderer.load_surface(previous) if not previous.is_empty() else null
	var incoming := src.get_region(tile)
	if old != null and old.is_valid():
		# If the new tile has holes, its endpoint is the new page under
		# those holes, not the outgoing thumbnail.
		if incoming.detect_alpha() != Image.ALPHA_NONE:
			var endpoint := dst.get_region(Rect2i(pos, tile.size))
			endpoint.blend_rect(incoming, Rect2i(Vector2i.ZERO, tile.size), Vector2i.ZERO)
			incoming = endpoint
		dst.blend_rect(old.image, tile, pos)
	# Scale only a private copy of the incoming RGBA8 tile. The original
	# asset (including its own alpha) remains available for the next paint.
	var data := incoming.get_data()
	for i: int in range(3, data.size(), 4):
		data[i] = (data[i] * weight + 64) >> 7
	var faded := Image.create_from_data(tile.size.x, tile.size.y, false, Image.FORMAT_RGBA8, data)
	dst.blend_rect(faded, Rect2i(Vector2i.ZERO, tile.size), pos)
