class_name UrgalPcmGeneratorSink
extends RefCounted

## Main-thread Godot generator ring ownership. Engine-specific producers
## retain codec, media timeline, loop/seek, priming, and refill policy.
## Counters describe accepted frames and their software-mixer removal,
## not producer positions, physical-device time, or silence underruns.

const MAX_ACCEPTED_FRAMES := 0x3fffffffffffffff

var _playback: WeakRef
var _capacity := 0
var _generation := 0
var _lease := 0
var _accepted := 0
var _consumed := 0


static func create_stream(rate: int, buffer_seconds: float) -> AudioStreamGenerator:
	if rate <= 0 or not is_finite(buffer_seconds) or buffer_seconds <= 0.0:
		return null
	var stream := AudioStreamGenerator.new()
	stream.mix_rate_mode = AudioStreamGenerator.MIX_RATE_CUSTOM
	stream.mix_rate = float(rate)
	stream.buffer_length = buffer_seconds
	return stream


## The producer supplies its actual fresh, exclusively owned empty playback.
## Reobserving the same object retains its lease and all accepted counters.
func bind_fresh(playback: AudioStreamGeneratorPlayback) -> int:
	if not is_instance_valid(playback):
		return 0
	if _lease > 0 and _playback != null and _playback.get_ref() == playback:
		return _lease
	var capacity := playback.get_frames_available()
	if capacity <= 0:
		return 0
	detach()
	_generation += 1
	_lease = _generation
	_playback = weakref(playback)
	_capacity = capacity
	_accepted = 0
	_consumed = 0
	return _lease


func get_playback(lease: int) -> AudioStreamGeneratorPlayback:
	if lease <= 0 or lease != _lease or _playback == null:
		return null
	return _playback.get_ref() as AudioStreamGeneratorPlayback


func capacity(lease: int) -> int:
	return _capacity if get_playback(lease) != null else 0


func available_frames(lease: int) -> int:
	var playback := get_playback(lease)
	return clampi(playback.get_frames_available(), 0, _capacity) if playback != null else 0


func buffered_frames(lease: int) -> int:
	return _capacity - available_frames(lease) if get_playback(lease) != null else 0


## A single packet is atomic: zero is backpressure, -1 a retired lease,
## and a positive result the exact number of frames accepted by Godot.
func push_frames(lease: int, frames: PackedVector2Array) -> int:
	var playback := get_playback(lease)
	if playback == null:
		return -1
	var count := frames.size()
	if count > MAX_ACCEPTED_FRAMES - _accepted:
		return -1
	if count == 0 or count > available_frames(lease) or not playback.push_buffer(frames):
		return 0
	_accepted += count
	return count


func accepted_frames() -> int:
	return _accepted


func consumed_frames() -> int:
	var playback := get_playback(_lease)
	if playback != null and playback.is_playing():
		var queued := clampi(buffered_frames(_lease), 0, _accepted)
		_consumed = maxi(_consumed, _accepted - queued)
	return _consumed


func detach() -> void:
	consumed_frames()
	_playback = null
	_capacity = 0
	_lease = 0


func reset() -> void:
	detach()
	_accepted = 0
	_consumed = 0


## An explicit prefix permits a caller's bounded partial upload. Without
## an explicit count, an incomplete interleaved packet is rejected.
static func s16le_to_stereo_frames(pcm: PackedByteArray, channels: int, frame_count: int = -1) -> PackedVector2Array:
	if channels not in [1, 2] or frame_count < -1:
		return PackedVector2Array()
	var stride := channels * 2
	if frame_count < 0:
		if pcm.size() % stride != 0:
			return PackedVector2Array()
		@warning_ignore("integer_division")
		frame_count = pcm.size() / stride
	@warning_ignore("integer_division")
	var available_count := pcm.size() / stride
	if frame_count < 0 or frame_count > available_count:
		return PackedVector2Array()
	var out := PackedVector2Array()
	if out.resize(frame_count) != OK:
		return PackedVector2Array()
	for i in range(frame_count):
		var left := float(pcm.decode_s16(i * stride)) / 32768.0
		var right := float(pcm.decode_s16(i * stride + 2)) / 32768.0 if channels == 2 else left
		out[i] = Vector2(left, right)
	return out


static func interleaved_f32_to_stereo_frames(pcm: PackedFloat32Array) -> PackedVector2Array:
	@warning_ignore("integer_division")
	var frame_count: int = pcm.size() / 2
	var out := PackedVector2Array()
	if out.resize(frame_count) != OK:
		return PackedVector2Array()
	for i in range(frame_count):
		var left := pcm[2 * i]
		var right := pcm[2 * i + 1]
		out[i] = Vector2(clampf(left, -1.0, 1.0) if is_finite(left) else 0.0,
			clampf(right, -1.0, 1.0) if is_finite(right) else 0.0)
	return out
