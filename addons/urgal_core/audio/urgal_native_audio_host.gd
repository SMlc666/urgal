class_name UrgalNativeAudioHost
extends RefCounted

## Feeds native stereo float32 PCM to one Godot generator. The sample
## position is the number of accepted frames consumed by the software mixer,
## not the number queued by the producer or a physical speaker timestamp.

const MAX_PULL_FRAMES := 8192
const Sink = preload("res://addons/urgal_core/audio/urgal_pcm_generator_sink.gd")

var sample_rate: int = 48000
var buffer_length_sec: float = 0.25
var stream: AudioStreamGenerator

var _sink := Sink.new()
var _lease := 0
var _last_peak: float = 0.0
var _last_rms: float = 0.0
var _underrun_count: int = 0


func configure(p_sample_rate: int = 48000, p_buffer_length_sec: float = 0.25) -> void:
	sample_rate = maxi(8000, p_sample_rate)
	buffer_length_sec = maxf(0.05, p_buffer_length_sec)
	stream = Sink.create_stream(sample_rate, buffer_length_sec)
	_sink.reset()
	_lease = 0
	_last_peak = 0.0
	_last_rms = 0.0
	_underrun_count = 0


func detach_player(player: AudioStreamPlayer) -> void:
	# A stale or unrelated player must never retire an active transport.
	if is_instance_valid(player):
		if player.stream != stream:
			return
		var current := _sink.get_playback(_lease)
		if current != null and (not player.has_stream_playback() or player.get_stream_playback() != current):
			return
	_sink.detach()
	_lease = 0
	if is_instance_valid(player):
		player.stop()
		player.stream = null
	stream = null


func get_total_frames_pushed() -> int:
	return _sink.accepted_frames()


func get_last_peak() -> float:
	return _last_peak


func get_last_rms() -> float:
	return _last_rms


func get_underrun_count() -> int:
	return _underrun_count


func get_sample_position() -> int:
	return _sink.consumed_frames()


static func interleaved_f32_to_stereo_frames(pcm: PackedFloat32Array) -> PackedVector2Array:
	return Sink.interleaved_f32_to_stereo_frames(pcm)


func pump_from_core_host(core_host: Object, frame_count: int, playback: AudioStreamGeneratorPlayback) -> Dictionary:
	if core_host == null or not core_host.has_method("pull_audio_f32_bytes"):
		return {"ok": false, "error": "Core is missing pull_audio_f32_bytes"}
	if playback == null or stream == null:
		return {"ok": false, "error": "No configured native audio playback"}
	# The host has supplied its current, exclusively owned playback.
	var lease := _sink.bind_fresh(playback)
	if lease == 0:
		return {"ok": false, "error": "No fresh native audio ring"}
	_lease = lease
	var requested := mini(clampi(frame_count, 0, MAX_PULL_FRAMES), _sink.available_frames(lease))
	if requested == 0:
		return {"ok": true, "frames_pushed": 0, "sample_pos": get_sample_position()}

	var raw: Variant = core_host.call("pull_audio_f32_bytes", requested)
	if not (raw is PackedByteArray) or raw.size() % 8 != 0 or raw.size() > requested * 8:
		return {"ok": false, "error": "Core did not return interleaved stereo float32 audio"}

	var frames := interleaved_f32_to_stereo_frames((raw as PackedByteArray).to_float32_array())
	if frames.size() * 8 != raw.size():
		return {"ok": false, "error": "Could not allocate complete native PCM frame packet"}
	if frames.is_empty():
		_underrun_count += 1
		return {"ok": true, "frames_pushed": 0, "sample_pos": get_sample_position()}
	if _sink.push_frames(lease, frames) != frames.size():
		return {"ok": false, "error": "Godot audio generator refused PCM frames"}

	var peak := 0.0
	var energy := 0.0
	for sample: Vector2 in frames:
		peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
		energy += sample.length_squared()
	_last_peak = peak
	_last_rms = sqrt(energy / float(frames.size() * 2))
	return {
		"ok": true,
		"frames_pushed": frames.size(),
		"peak": _last_peak,
		"rms": _last_rms,
		"sample_pos": get_sample_position(),
	}
