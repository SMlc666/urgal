extends RefCounted

## Freeze two complete pages, not just the stage. The destination is rendered
## once offscreen. Each tick reads immutable snapshots (no cumulative blending).
# SR.exe: 411E64 case 0E -> 412488 increments by 8 per tick and
# draws its final frame at 32. 4116AC -> 410034 -> 4D1018 -> 4D0B5C -> 4C63C4
# saturates rule + progress, then expands its top 16 levels to 0..255.
# The 30 Hz cadence is inferred from a Wine capture, not wall-clock parity.
const TICK_HZ := 30
const FEATHER := 15

var _source := PackedByteArray()
var _target := PackedByteArray()
var _rule := PackedByteArray()
var _size := Vector2i.ZERO
var _elapsed := 0.0
var _last_step := 0
var _action_usec := -1
var _last_dispatch_usec := -1


func now_usec() -> int:
	return Time.get_ticks_usec()


func active() -> bool:
	return not _target.is_empty()


func cancel() -> void:
	_action_usec = -1
	_last_dispatch_usec = -1
	_source = PackedByteArray()
	_target = PackedByteArray()
	_rule = PackedByteArray()


func begin(fb: UrgalFramebuffer, mask: UrgalSurface, draw_offscreen: Callable,
		action_usec: int = -1) -> bool:
	cancel()
	var origin := now_usec() if action_usec < 0 else action_usec
	if mask == null or not mask.is_valid() or mask.image.get_size() != fb.logical_size or mask.image.has_mipmaps():
		return false
	var original := fb.surface
	fb.surface = UrgalSurface.new(fb.logical_size.x, fb.logical_size.y)
	var drawn: bool = draw_offscreen.call()
	var page := fb.surface
	fb.surface = original
	if not drawn:
		return false
	_action_usec = origin
	_size = fb.logical_size
	_source = original.image.get_data()
	_target = page.image.get_data()
	var gray := mask.image.duplicate() as Image
	gray.convert(Image.FORMAT_R8)
	_rule = gray.get_data()
	_elapsed = 0.0
	_last_step = 0
	return true


func tick(fb: UrgalFramebuffer, codec: Object, delta: float) -> void:
	# Completion is consumed by the dispatch AFTER the terminal composite.
	# Catching up multiple ticks in one call is not a second dispatch.
	# This witnesses the software framebuffer, not OS display scan-out.
	if not active():
		return
	if _last_step == 255:
		cancel()
		return
	# The first process delta can include time before the input that started
	# this wipe. Keep synchronous page preparation, but never add wall time
	# to the engine's delta. Later dispatches retain the engine's clock.
	var stamp := now_usec()
	var advance := maxf(delta, 0.0)
	if _last_dispatch_usec < 0:
		advance = minf(advance, maxi(0, stamp - _action_usec) / 1000000.0)
	elif stamp <= _last_dispatch_usec:
		advance = 0.0 # no duplicate time; still retry a previously missing surface
	_last_dispatch_usec = maxi(_last_dispatch_usec, stamp)
	_elapsed += advance
	var ticks := floori(_elapsed * TICK_HZ + 0.000001)
	var step := mini(255, ticks * 8)
	if step == _last_step:
		return
	# A temporarily missing surface cannot complete the transition. Retry
	# against the retained target when the original framebuffer is restored.
	if fb == null or fb.logical_size != _size or fb.surface == null \
			or not fb.surface.is_valid() or fb.surface.image.get_size() != _size:
		return
	var pixels := _target
	if step < 255:
		if codec != null and codec.has_method("rule_blend_rgba"):
			pixels = codec.call("rule_blend_rgba", _source, _target, _rule, step)
		else:
			pixels = _software_blend(step)
	# Some masks (including Star) saturate before the input gate expires.
	if pixels != fb.surface.image.get_data():
		fb.surface.image.set_data(fb.logical_size.x, fb.logical_size.y, false, Image.FORMAT_RGBA8, pixels)
		fb.present()
	_last_step = step


# Extension-free fixtures and older builds use the same integer rounding.
func _software_blend(step: int) -> PackedByteArray:
	var pixels := _source.duplicate()
	for i in _rule.size():
		var level := _rule[i] + step - (255 - FEATHER)
		if level <= 0:
			continue
		if level >= FEATHER:
			pixels.encode_u32(i * 4, _target.decode_u32(i * 4))
			continue
		var weight := (level * 17 + 1) >> 1
		for c in range(i * 4, i * 4 + 4):
			pixels[c] = (_source[c] * (128 - weight) + _target[c] * weight) >> 7
	return pixels
