class_name HyStageWater
extends RefCounted
## Stage kernel 11, 4122F0 -> 411124 -> 40FA10/40FBD0.
## The port uses 32-bit opaque-stage pixel buffers. The warp copies the
## entire source pixel, including byte 3; it never reads image alpha as a mask.

const WIDTH := 640
const HEIGHT := 480
const HALF_WIDTH := 320
const HALF_HEIGHT := 240
const DIST_BYTES := HALF_WIDTH * HALF_HEIGHT * 2
const SIN_BYTES := 256
const AMP_ROW := 255
const MULTI_BYTES := 32 * AMP_ROW
const FRAME_BYTES := WIDTH * HEIGHT * 4
const TERMINAL := 70
const MIX_WEIGHTS := [16, 18, 21, 26, 32, 43, 64]

var _warp_codec: Object
var _radius := PackedByteArray()
var _sine := PackedByteArray()
var _amplitudes := PackedByteArray()
var _mirrored_x := PackedInt32Array()
var _mirrored_rows := PackedInt32Array()

var _old := PackedByteArray()
var _mixed_old := PackedByteArray()
var _frame := PackedByteArray()
var _drawn_phase := -1


func _init(codec: Object = null) -> void:
	if codec != null and codec.has_method("water_warp_rgba"):
		_warp_codec = codec


func configure(distance: PackedByteArray, sine: PackedByteArray, amplitudes: PackedByteArray) -> bool:
	if distance.size() != DIST_BYTES or sine.size() != SIN_BYTES or amplitudes.size() != MULTI_BYTES:
		return false
	# 255 is outside the native row, particularly at amp 31. The pinned
	# original sine table's upper bound is 254.
	if sine.has(255):
		return false
	_radius.resize(HALF_WIDTH * HALF_HEIGHT)
	for i in _radius.size():
		_radius[i] = (4 * distance.decode_u16(i * 2)) & 255
	_sine = sine
	_amplitudes = amplitudes
	_mirrored_x.resize(WIDTH)
	for x in WIDTH:
		_mirrored_x[x] = mini(x, WIDTH - 1 - x)
	_mirrored_rows.resize(HEIGHT)
	for y in HEIGHT:
		_mirrored_rows[y] = mini(y, HEIGHT - 1 - y) * HALF_WIDTH
	return true


func begin(outgoing: PackedByteArray) -> void:
	_old = outgoing
	_mixed_old = outgoing
	_frame = PackedByteArray()
	_drawn_phase = -1


func warp_rgba(source: PackedByteArray, phase: int, amplitude: int) -> PackedByteArray:
	if (_radius.size() != HALF_WIDTH * HALF_HEIGHT or source.size() != FRAME_BYTES
			or amplitude < 0 or amplitude > 31):
		return PackedByteArray()
	var offsets := PackedByteArray()
	offsets.resize(SIN_BYTES)
	var base := amplitude * AMP_ROW
	for i in SIN_BYTES:
		offsets[i] = _amplitudes[base + _sine[(phase * 8 + i) & 255]]
	if _warp_codec != null:
		var pixels: PackedByteArray = _warp_codec.call("water_warp_rgba", source, _radius, offsets)
		if pixels.size() == FRAME_BYTES:
			return pixels
	var deltas := PackedInt32Array()
	deltas.resize(SIN_BYTES)
	for i in SIN_BYTES:
		deltas[i] = int(offsets[i]) - 127
	var words := source.to_int32_array()
	var output := words.duplicate()
	for y in HEIGHT:
		var row := y * WIDTH
		var radii := _mirrored_rows[y]
		for x in WIDTH:
			var delta := deltas[_radius[radii + _mirrored_x[x]]]
			if delta != 0:
				var sy := clampi(y + delta, 0, HEIGHT - 1)
				var sx := clampi(x + delta, 0, WIDTH - 1)
				output[row + x] = words[sy * WIDTH + sx]
	return output.to_byte_array()


func draw(incoming: PackedByteArray, phase: int, blend: Callable) -> PackedByteArray:
	if incoming.size() != FRAME_BYTES or _old.size() != FRAME_BYTES:
		return PackedByteArray()
	if phase == _drawn_phase:
		return _frame
	_drawn_phase = phase
	if phase <= 0:
		_frame = _old
	elif phase <= 31:
		_frame = warp_rgba(_old, phase, phase)
	elif phase <= 38:
		# Native p32..38 mutates the retained outgoing/scratch before
		# warping. Those changes persist on pixels without a Stage dirty
		# refresh. The port's retained outgoing is a static snapshot.
		_mixed_old = blend.call(_mixed_old, incoming, MIX_WEIGHTS[phase - 32])
		_frame = warp_rgba(_mixed_old, phase, 31)
	elif phase < TERMINAL:
		_frame = warp_rgba(incoming, phase, TERMINAL - phase)
	else:
		_frame = incoming
	return _frame
