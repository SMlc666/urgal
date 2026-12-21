class_name UrgalSiglusAudioHost
extends RefCounted

## Feeds native stereo float32 PCM to one Godot generator. The sample
## position is the number of accepted frames consumed by the software mixer,
## not the number queued by the producer or a physical speaker timestamp.

const MAX_PULL_FRAMES := 8192

var sample_rate: int = 48000
var buffer_length_sec: float = 0.25
var stream: AudioStreamGenerator

var _playback: WeakRef
var _capacity: int = 0
var _total_frames_pushed: int = 0
var _played_frames: int = 0
var _last_peak: float = 0.0
var _last_rms: float = 0.0
var _underrun_count: int = 0


func configure(p_sample_rate: int = 48000, p_buffer_length_sec: float = 0.25) -> void:
	sample_rate = maxi(8000, p_sample_rate)
	buffer_length_sec = maxf(0.05, p_buffer_length_sec)
	stream = AudioStreamGenerator.new()
	stream.mix_rate_mode = AudioStreamGenerator.MIX_RATE_CUSTOM
	stream.mix_rate = float(sample_rate)
	stream.buffer_length = buffer_length_sec
	_playback = null
	_capacity = 0
	_total_frames_pushed = 0
	_played_frames = 0
	_last_peak = 0.0
	_last_rms = 0.0
	_underrun_count = 0


func get_total_frames_pushed() -> int:
	return _total_frames_pushed


func get_last_peak() -> float:
	return _last_peak


func get_last_rms() -> float:
	return _last_rms


func get_underrun_count() -> int:
	return _underrun_count


func get_sample_position() -> int:
	if _playback != null:
		var playing := _playback.get_ref() as AudioStreamGeneratorPlayback
		if playing != null and playing.is_playing():
			var queued := clampi(_capacity - playing.get_frames_available(), 0, _total_frames_pushed)
			_played_frames = maxi(_played_frames, _total_frames_pushed - queued)
	return _played_frames


static func interleaved_f32_to_stereo_frames(pcm: PackedFloat32Array) -> PackedVector2Array:
	var frame_count: int = pcm.size() / 2
	var out: PackedVector2Array = []
	out.resize(frame_count)
	for i in range(frame_count):
		var left := pcm[2 * i]
		var right := pcm[2 * i + 1]
		out[i] = Vector2(
			clampf(left, -1.0, 1.0) if is_finite(left) else 0.0,
			clampf(right, -1.0, 1.0) if is_finite(right) else 0.0
		)
	return out


func pump_from_core_host(core_host: Object, frame_count: int, playback: AudioStreamGeneratorPlayback) -> Dictionary:
	var has_native_stereo := core_host != null and core_host.has_method("pull_audio_stereo_frames")
	var has_raw_bytes := core_host != null and core_host.has_method("pull_audio_f32_bytes")
	if not has_native_stereo and not has_raw_bytes:
		return {"ok": false, "error": "Core is missing pull_audio_f32_bytes"}
	if playback == null or stream == null:
		return {"ok": false, "error": "No configured Siglus audio playback"}
	if _playback == null or _playback.get_ref() != playback:
		# Only this bridge writes to the new, empty playback ring.
		_playback = weakref(playback)
		_capacity = playback.get_frames_available()
		_total_frames_pushed = 0
		_played_frames = 0
	var requested := mini(clampi(frame_count, 0, MAX_PULL_FRAMES), playback.get_frames_available())
	if requested == 0:
		return {"ok": true, "frames_pushed": 0, "sample_pos": get_sample_position()}

	var frames: PackedVector2Array
	if has_native_stereo:
		var stereo_var: Variant = core_host.call("pull_audio_stereo_frames", requested)
		if not (stereo_var is PackedVector2Array) or (stereo_var as PackedVector2Array).size() > requested:
			return {"ok": false, "error": "Core did not return stereo Vector2 audio frames"}
		frames = stereo_var as PackedVector2Array
		if frames.is_empty():
			_underrun_count += 1
			return {"ok": true, "frames_pushed": 0, "sample_pos": get_sample_position()}
		if not playback.push_buffer(frames):
			return {"ok": false, "error": "Godot audio generator refused PCM frames"}
		_last_peak = float(core_host.call("get_last_audio_peak")) if core_host.has_method("get_last_audio_peak") else 0.0
		_last_rms = float(core_host.call("get_last_audio_rms")) if core_host.has_method("get_last_audio_rms") else 0.0
	else:
		var raw: Variant = core_host.call("pull_audio_f32_bytes", requested)
		if not (raw is PackedByteArray) or raw.size() % 8 != 0 or raw.size() > requested * 8:
			return {"ok": false, "error": "Core did not return interleaved stereo float32 audio"}
		frames = interleaved_f32_to_stereo_frames((raw as PackedByteArray).to_float32_array())
		if frames.is_empty():
			_underrun_count += 1
			return {"ok": true, "frames_pushed": 0, "sample_pos": get_sample_position()}
		if not playback.push_buffer(frames):
			return {"ok": false, "error": "Godot audio generator refused PCM frames"}
		var peak := 0.0
		var energy := 0.0
		for sample: Vector2 in frames:
			peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
			energy += sample.length_squared()
		_last_peak = peak
		_last_rms = sqrt(energy / float(frames.size() * 2))

	_total_frames_pushed += frames.size()
	return {
		"ok": true,
		"frames_pushed": frames.size(),
		"peak": _last_peak,
		"rms": _last_rms,
		"sample_pos": get_sample_position(),
	}
