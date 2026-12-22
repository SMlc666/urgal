extends RefCounted

## Freeze two complete pages, not just the stage. The destination is rendered
## once offscreen. Each tick reads immutable snapshots (no cumulative blending).
# SR.exe: 411E64 case 0E -> 412488 increments by 8 per tick and
# draws its final frame at 32. 4116AC -> 410034 -> 4D1018 -> 4D0B5C -> 4C63C4
# saturates rule + progress, then expands its top 16 levels to 0..255.
# 41533C selects a 5 ms timer when supported. 4195A0 increments the
# counter at callbacks 6, 13 and 20, then repeats the 100 ms cycle.
const CYCLE_US := 100000
const FEATHER := 15

var _source := PackedByteArray()
var _target := PackedByteArray()
var _rule := PackedByteArray()
var _size := Vector2i.ZERO
var _elapsed := 0.0
var _last_step := 0
var _terminal_tick := -1
var _publish_terminal := false
var _terminal_input_projection := 0
var _terminal_projection_framebuffer := 0
var _prepared_usec := -1
var _last_dispatch_usec := -1
var _continuous_unscaled_dispatch := false


func now_usec() -> int:
	return Time.get_ticks_usec()


func active() -> bool:
	return not _target.is_empty()


func invalidate_delivery_clock() -> void:
	_last_dispatch_usec = -1
	_continuous_unscaled_dispatch = false


func cancel() -> void:
	_prepared_usec = -1
	invalidate_delivery_clock()
	_source = PackedByteArray()
	_target = PackedByteArray()
	_rule = PackedByteArray()
	_terminal_input_projection = 0
	_terminal_projection_framebuffer = 0


func begin(fb: UrgalFramebuffer, mask: UrgalSurface, draw_offscreen: Callable,
		publish_terminal := false) -> bool:
	cancel()
	if mask == null or not mask.is_valid() or mask.image.get_size() != fb.logical_size or mask.image.has_mipmaps():
		return false
	var original := fb.surface
	fb.surface = UrgalSurface.new(fb.logical_size.x, fb.logical_size.y)
	var drawn: bool = draw_offscreen.call()
	var page := fb.surface
	fb.surface = original
	if not drawn:
		return false
	_publish_terminal = publish_terminal
	_size = fb.logical_size
	_source = original.image.get_data()
	_target = page.image.get_data()
	var gray := mask.image.duplicate() as Image
	gray.convert(Image.FORMAT_R8)
	_rule = gray.get_data()
	# 41F908 draws the destination, 41F39C resolves the mask, then
	# 41C10C resets GameTimer (419644) and draws the source at step zero.
	_prepared_usec = now_usec()
	_elapsed = 0.0
	_terminal_tick = -1
	_last_step = 0
	return true


# Bind the just-painted target, not the source/interior frames. The input
# owner still waits for the ordinary dispatch after terminal submission.
func bind_terminal_input_projection(fb: UrgalFramebuffer, projection: int) -> void:
	if active() and _publish_terminal and _last_step == 0 and _terminal_tick < 0 and projection > 0:
		_terminal_input_projection = projection
		_terminal_projection_framebuffer = fb.get_instance_id()


func tick(fb: UrgalFramebuffer, codec: Object, delta: float, sync_30 := false,
		allow_clock_recovery := false) -> void:
	# Completion is consumed by the dispatch AFTER the terminal composite.
	# Catching up multiple ticks in one call is not a second dispatch.
	# This witnesses the software framebuffer, not OS display scan-out.
	if not active():
		return
	# A long draw can also be charged by the next engine delta. Bound total
	# progress to time since preparation, without adding wall time to delta.
	var stamp := now_usec()
	if stamp > _last_dispatch_usec:
		var available := maxi(0, stamp - _prepared_usec) / 1000000.0
		var effective := maxf(delta, 0.0)
		var unscaled := allow_clock_recovery and is_equal_approx(Engine.time_scale, 1.0)
		if unscaled and _continuous_unscaled_dispatch and _last_dispatch_usec >= _prepared_usec:
			var physics_tick := 1000000.0 / Engine.physics_ticks_per_second
			var reported_usec := effective * 1000000.0
			var gap := stamp - _last_dispatch_usec
			var lost := gap - reported_usec
			var engine_cap := Engine.max_physics_steps_per_frame * physics_tick
			# Recover bounded time lost to the active engine's frame cap.
			# A larger gap might be a suspended epoch, not a render stall.
			if absf(reported_usec - engine_cap) <= physics_tick and lost > physics_tick and lost <= CYCLE_US:
				effective = gap / 1000000.0
		_elapsed = minf(_elapsed + effective, available)
		_last_dispatch_usec = stamp
		_continuous_unscaled_dispatch = unscaled
	var elapsed_us := roundi(_elapsed * 1000000.0)
	var phase := elapsed_us % CYCLE_US
	var ticks := int(elapsed_us / CYCLE_US) * 3 + int(phase >= 30000) + int(phase >= 65000)
	# 4167E4 / 41B5F8: Full and NoSync poll completion even on a zero-tick
	# update. The 30 fps mode only dispatches when GameTimer advances.
	if _terminal_tick >= 0:
		if not sync_30 or ticks > _terminal_tick:
			cancel()
		return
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
	if (step == 255 and _publish_terminal) or pixels != fb.surface.image.get_data():
		fb.surface.image.set_data(fb.logical_size.x, fb.logical_size.y, false, Image.FORMAT_RGBA8, pixels)
		if step == 255 and _terminal_input_projection != 0 and _terminal_projection_framebuffer == fb.get_instance_id():
			fb.present_input_projection(_terminal_input_projection)
		else:
			fb.present()
	_last_step = step
	if step == 255:
		_terminal_tick = ticks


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
