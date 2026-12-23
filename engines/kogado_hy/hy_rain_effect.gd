class_name HyRainEffect
extends RefCounted

## Exact SR.exe Sreffect / TStageUnit Rain Particle Engine.
## Ported line-by-line from Ghidra decompilation (script_engine.c FUN_0042c57c, FUN_0042d9d8, FUN_0042e0a0):
##   - 128 raindrop particles: x[128] in [0..639], y[128] in [-120..359]
##   - Every 2 ticks (@ 60 Hz => ~30 Hz), re-randomizes all 128 drop coordinates
##   - Per-layer active drop count: (rain_tier * 64 + 64) / 5 (tier 0..4 => 12, 25, 38, 51, 64)
##   - Background layer (indices 0..count-1) drawn BEHIND characters
##   - Foreground layer (indices 64..64+count-1) drawn IN FRONT OF characters
##   - Each drop: vertical 240px (0xF0) streak with saturated RGB add 0x202020 (+32, +32, +32)

const MAX_DROPS := 128
const HALF_DROPS := 64
const SCREEN_W := 640
const SCREEN_H := 480
const STREAK_LEN := 240 # 0xF0
const ADD_DELTA := 32.0 / 255.0 # 0x20 per channel (saturated RGB add 0x202020)
const TICK_SEC := 1.0 / 60.0

# 4E0284/4E0300/4E0344: 32-word additive generator, 16-bit wrap,
# masked rejection sampling. Native consumers share one generator. This
# instance is local to the visual effect; global call-order parity is not assumed.
class WindowRandom:
	const INITIAL := [51170, 15621, 35549, 45608, 55477, 55667, 65346, 55857,
		9489, 46368, 28657, 17711, 10946, 6765, 4181, 2584,
		1597, 987, 610, 377, 233, 144, 89, 55, 34, 21, 13, 8, 5, 3, 2, 1]
	var _ring := PackedInt32Array(INITIAL)
	var _left := 0
	var _right := 7

	func below(bound: int, mask: int) -> int:
		while true:
			var word := (_ring[_left] + _ring[_right]) & 0xffff
			_ring[_left] = word
			_left = (_left - 1) & 31
			_right = (_right - 1) & 31
			var value := word & mask
			if value < bound:
				return value
		return 0


var x: PackedInt32Array = PackedInt32Array()
var y: PackedInt32Array = PackedInt32Array()
var tick_counter: int = 0
var _time_accum: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _window_rng: WindowRandom


func _init(seed_val: int = 0x53523031, window_weather: bool = false,
		retain: HyRainEffect = null) -> void:
	if retain != null:
		# Stage bank 1 retains particles and countdown, but uses the same
		# weather RNG stream as bank 0, without sharing mutable coordinates.
		x = retain.x.duplicate()
		y = retain.y.duplicate()
		tick_counter = retain.tick_counter
		_window_rng = retain._window_rng
		return
	x.resize(MAX_DROPS)
	y.resize(MAX_DROPS)
	_rng.seed = seed_val
	if window_weather:
		_window_rng = WindowRandom.new()
	reset()


func reset() -> void:
	tick_counter = 0
	_time_accum = 0.0
	_randomize_drops()


func _randomize_drops() -> void:
	for i in range(MAX_DROPS):
		if _window_rng != null:
			x[i] = _window_rng.below(SCREEN_W, 1023)
			y[i] = _window_rng.below(SCREEN_H, 511) - 120
		else:
			x[i] = _rng.randi() % SCREEN_W
			y[i] = (_rng.randi() % SCREEN_H) - 120 # TRandom(0x1e0) - 0x78


func advance_ticks(ticks: int = 1) -> bool:
	## Exact FUN_0042c57c case 1: counter += delta_ticks; if (counter > 1) { counter = 0; randomize(); }
	tick_counter += maxi(0, ticks)
	if tick_counter > 1:
		tick_counter = 0
		_randomize_drops()
		return true
	return false


func step(delta_sec: float) -> bool:
	_time_accum += maxf(0.0, delta_sec)
	var ticks := int(_time_accum / TICK_SEC)
	if ticks <= 0:
		return false
	_time_accum -= float(ticks) * TICK_SEC
	return advance_ticks(ticks)


static func get_drop_count(rain_tier: int) -> int:
	## Exact script_engine.c: (tier * 0x40 + 0x40) / 5
	var t := clampi(rain_tier, 0, 4)
	return int((t * 64 + 64) / 5)


func render_layer(target: UrgalSurface, rain_tier: int, foreground: bool) -> void:
	if target == null or not target.is_valid():
		return
	var img := target.image
	var count := get_drop_count(rain_tier)
	var start_idx := HALF_DROPS if foreground else 0
	var end_idx := mini(MAX_DROPS, start_idx + count)
	if count >= 51 and _render_dense_layer(target, start_idx, end_idx):
		return

	for i in range(start_idx, end_idx):
		var px := x[i]
		if px < 0 or px >= SCREEN_W:
			continue
		var y0 := maxi(0, y[i])
		var y1 := mini(SCREEN_H, y[i] + STREAK_LEN)
		for py in range(y0, y1):
			var c := img.get_pixel(px, py)
			img.set_pixel(px, py, Color(
				minf(1.0, c.r + ADD_DELTA),
				minf(1.0, c.g + ADD_DELTA),
				minf(1.0, c.b + ADD_DELTA),
				1.0
			))


func _render_dense_layer(target: UrgalSurface, first: int, end: int) -> bool:
	var img := target.image
	var codec := target.partial_alpha_codec
	if codec == null or not codec.has_method("rain_streaks_rgba") \
			or img.get_size() != Vector2i(SCREEN_W, SCREEN_H) \
			or img.get_format() != Image.FORMAT_RGBA8 or img.has_mipmaps():
		return false
	var lines := PackedByteArray()
	lines.resize((end - first) * 6)
	var used := 0
	var pixels := 0
	for i in range(first, end):
		var start := maxi(0, y[i])
		var stop := mini(SCREEN_H, y[i] + STREAK_LEN)
		if x[i] < 0 or x[i] >= SCREEN_W or start >= stop:
			continue
		lines.encode_u16(used, x[i])
		lines.encode_u16(used + 2, start)
		lines.encode_u16(used + 4, stop)
		used += 6
		pixels += stop - start
	# For lightly populated or mostly clipped streaks, moving the entire
	# packed canvas costs more than keeping the local Image writes.
	if pixels < 6000:
		return false
	lines.resize(used)
	var data := img.get_data()
	var rendered: PackedByteArray = codec.call("rain_streaks_rgba", data, lines)
	if rendered.size() != data.size():
		return false
	if rendered != data:
		img.set_data(SCREEN_W, SCREEN_H, false, Image.FORMAT_RGBA8, rendered)
	return true


# 42DCF4..42DDD2 -> 40CB3C. Type 5 belongs to WeatherBack, not
# script-driven foreground rain. Both endpoints of the vertical line count.
func render_masked_window(target: UrgalSurface, mask: Image, rain_tier: int, clip := Rect2i()) -> void:
	if target == null or not target.is_valid() or mask == null:
		return
	var img := target.image
	var area := Rect2i(0, 0, mini(SCREEN_W, mini(mask.get_width(), img.get_width())),
		mini(SCREEN_H, mini(mask.get_height(), img.get_height())))
	if clip.has_area():
		area = area.intersection(clip)
	var count := int((clampi(rain_tier, 0, 4) + 1) * MAX_DROPS / 5)
	for i in count:
		var px := x[i]
		if px < area.position.x or px >= area.end.x:
			continue
		for py in range(maxi(area.position.y, y[i]), mini(area.end.y, y[i] + STREAK_LEN + 1)):
			# PNG A goes to the 8-bit mask unchanged (4C701D/4C706C).
			# Saturating byte add of (0x20 * mask) >> 8, not alpha blend.
			var lift := mask.get_pixel(px, py).a8 >> 3
			if lift == 0:
				continue
			var rgb := img.get_pixel(px, py)
			img.set_pixel(px, py, Color8(mini(255, rgb.r8 + lift),
				mini(255, rgb.g8 + lift), mini(255, rgb.b8 + lift), rgb.a8))


# 42DD94..42DDC6 -> 40C118. The bank0 Type5 without a cover has
# the same 128-slot density and endpoints as the masked painter, but
# adds +32 directly; it never draws a foreground layer.
func render_unmasked_window(target: UrgalSurface, rain_tier: int) -> void:
	if target == null or not target.is_valid():
		return
	var img := target.image
	# The packed scanline calculation uses exactly four bytes per pixel.
	if img.get_format() != Image.FORMAT_RGBA8 or img.has_mipmaps():
		return
	var size := img.get_size()
	var width := mini(SCREEN_W, size.x)
	var height := mini(SCREEN_H, size.y)
	var data := img.get_data()
	var stride := size.x * 4
	var count := int((clampi(rain_tier, 0, 4) + 1) * MAX_DROPS / 5)
	for i in count:
		var px := x[i]
		if px < 0 or px >= width:
			continue
		var start := maxi(0, y[i]) * stride + px * 4
		var end := mini(height, y[i] + STREAK_LEN + 1) * stride + px * 4
		for offset in range(start, end, stride):
			data[offset] = mini(255, data[offset] + 32)
			data[offset + 1] = mini(255, data[offset + 1] + 32)
			data[offset + 2] = mini(255, data[offset + 2] + 32)
	img.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, data)


# 42DDD7..42DEEC (effect 6): all 128 slots belong to one layer. Project
# each endpoint from the vanishing point (320, -480) before clipping.
func render_perspective(target: UrgalSurface, rain_tier: int) -> void:
	if target == null or not target.is_valid():
		return
	var img := target.image
	var count := int((clampi(rain_tier, 0, 4) + 1) * MAX_DROPS / 5)
	var width := mini(SCREEN_W, img.get_width())
	var height := mini(SCREEN_H, img.get_height())
	for i in count:
		var depth := y[i] + SCREEN_H
		var dx := int((x[i] - 320) * (depth + STREAK_LEN) / depth) + 320 - x[i]
		for py in range(maxi(0, y[i]), mini(height, y[i] + STREAK_LEN)):
			var px := x[i] + roundi(float(dx * (py - y[i])) / STREAK_LEN)
			if px < 0 or px >= width:
				continue
			var c := img.get_pixel(px, py)
			img.set_pixel(px, py, Color(minf(1.0, c.r + ADD_DELTA),
				minf(1.0, c.g + ADD_DELTA), minf(1.0, c.b + ADD_DELTA), 1.0))
