class_name UrgalSiglusAudioHost
extends RefCounted

## Godot 4.7 AudioStreamGenerator host bridge for UrgalCoreHost (BGM / SE / Voice PCM pull).
##
## Pulls interleaved stereo IEEE-754 f32 PCM frames from a Layer-2 core host
## (e.g. `UrgalCoreHost.pull_audio_pcm(frame_count)` backed by `liburgal_siglus_core.so`),
## pushes them into `AudioStreamGeneratorPlayback` as `PackedVector2Array`, and
## advances `UrgalSampleAudioClock` deterministically.

const UrgalSampleAudioClockScript = preload("res://addons/urgal_core/audio/sample_audio_clock.gd")

var sample_rate: int = 48000
var buffer_length_sec: float = 0.25
var stream: AudioStreamGenerator = null
var clock: RefCounted = null

var _total_frames_pushed: int = 0
var _last_peak: float = 0.0
var _last_rms: float = 0.0
var _underrun_count: int = 0


func configure(p_sample_rate: int = 48000, p_buffer_length_sec: float = 0.25) -> void:
	sample_rate = maxi(8000, p_sample_rate)
	buffer_length_sec = maxf(0.05, p_buffer_length_sec)
	stream = AudioStreamGenerator.new()
	stream.mix_rate = float(sample_rate)
	stream.buffer_length = buffer_length_sec
	clock = UrgalSampleAudioClockScript.new()
	clock.configure(sample_rate, sample_rate * 2, 0.0)
	clock.enable_manual_mode(0.0)
	_total_frames_pushed = 0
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
	return int(clock.get_sample_position()) if clock != null else 0


static func interleaved_f32_to_stereo_frames(pcm: PackedFloat32Array) -> PackedVector2Array:
	var frame_count: int = pcm.size() / 2
	var out: PackedVector2Array = PackedVector2Array()
	out.resize(frame_count)
	for i in range(frame_count):
		var l: float = clampf(pcm[i * 2], -1.0, 1.0)
		var r: float = clampf(pcm[i * 2 + 1], -1.0, 1.0)
		if is_nan(l) or is_inf(l):
			l = 0.0
		if is_nan(r) or is_inf(r):
			r = 0.0
		out[i] = Vector2(l, r)
	return out


func pump_from_pcm(pcm: PackedFloat32Array, playback: AudioStreamGeneratorPlayback = null) -> Dictionary:
	if stream == null or clock == null:
		configure(sample_rate, buffer_length_sec)
	var frames: PackedVector2Array = interleaved_f32_to_stereo_frames(pcm)
	var count: int = frames.size()
	if count == 0:
		_underrun_count += 1
		return {
			"ok": true,
			"frames_pushed": 0,
			"peak": 0.0,
			"rms": 0.0,
			"sample_pos": clock.get_sample_position(),
		}

	var peak: float = 0.0
	var energy: float = 0.0
	for i in range(count):
		var v: Vector2 = frames[i]
		peak = maxf(peak, maxf(absf(v.x), absf(v.y)))
		energy += v.x * v.x + v.y * v.y
	_last_peak = peak
	_last_rms = sqrt(energy / float(count * 2))

	var pushed: int = count
	if playback != null:
		var avail: int = playback.get_frames_available()
		pushed = mini(avail, count)
		if pushed > 0 and not playback.push_buffer(frames.slice(0, pushed) if pushed < count else frames):
			pushed = 0

	_total_frames_pushed += pushed
	clock.advance_manual(float(pushed) / float(sample_rate))
	return {
		"ok": true,
		"frames_pushed": pushed,
		"peak": _last_peak,
		"rms": _last_rms,
		"sample_pos": clock.get_sample_position(),
	}


func pump_from_core_host(core_host: Object, frame_count: int = 512, playback: AudioStreamGeneratorPlayback = null) -> Dictionary:
	if core_host == null or not core_host.has_method("pull_audio_f32_bytes"):
		return {"ok": false, "error": "Core is missing pull_audio_f32_bytes"}
	var requested := maxi(0, frame_count)
	if playback != null:
		requested = mini(requested, playback.get_frames_available())
	if requested == 0:
		return {"ok": true, "frames_pushed": 0}
	var raw: Variant = core_host.call("pull_audio_f32_bytes", requested)
	if not (raw is PackedByteArray) or raw.size() % 8 != 0 or raw.size() > requested * 8:
		return {"ok": false, "error": "Core did not return interleaved stereo float32 audio"}
	return pump_from_pcm((raw as PackedByteArray).to_float32_array(), playback)
