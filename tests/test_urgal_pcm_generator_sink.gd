extends SceneTree

const Sink = preload("res://addons/urgal_core/audio/urgal_pcm_generator_sink.gd")
var failures: Array[String] = []

class GeneratedPcm extends RefCounted:
	var malformed := false

	func pull_audio_f32_bytes(count: int) -> PackedByteArray:
		if malformed:
			return PackedByteArray([1, 2, 3])
		var frames := PackedFloat32Array()
		frames.resize(count * 2)
		return frames.to_byte_array()


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, text: String) -> void:
	if not condition:
		failures.append(text)
		printerr(text)


func _pcm(count: int, channels := 2) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(count * channels * 2)
	for i in range(count):
		bytes.encode_s16(i * channels * 2, -16384)
		if channels == 2:
			bytes.encode_s16(i * channels * 2 + 2, 8192)
	return bytes


func _run() -> void:
	# Real Godot generator playbacks, independently owned and not yet
	# playing, make atomic ring admissions deterministic without a mock.
	var ring := Sink.new()
	var stream := Sink.create_stream(22050, 0.25)
	_check(stream != null and stream.mix_rate_mode == AudioStreamGenerator.MIX_RATE_CUSTOM and stream.mix_rate == 22050.0,
		"Shared generator must use its authored sample rate")
	_check(Sink.create_stream(0, 0.25) == null and Sink.create_stream(22050, NAN) == null,
		"Invalid generator configuration must be refused")
	var first := stream.instantiate_playback() as AudioStreamGeneratorPlayback
	var second := stream.instantiate_playback() as AudioStreamGeneratorPlayback
	var lease := ring.bind_fresh(first)
	var capacity := ring.capacity(lease)
	var stereo := Sink.s16le_to_stereo_frames(_pcm(3), 2)
	var mono := Sink.s16le_to_stereo_frames(_pcm(3, 1), 1)
	_check(stereo == PackedVector2Array([Vector2(-0.5, 0.25), Vector2(-0.5, 0.25), Vector2(-0.5, 0.25)]),
		"Stereo signed PCM conversion must be exact")
	_check(mono == PackedVector2Array([Vector2(-0.5, -0.5), Vector2(-0.5, -0.5), Vector2(-0.5, -0.5)]),
		"Mono PCM must duplicate the actual source channel")
	_check(Sink.s16le_to_stereo_frames(PackedByteArray([1]), 1).is_empty()
		and Sink.s16le_to_stereo_frames(_pcm(1), 2, 2).is_empty()
		and Sink.s16le_to_stereo_frames(_pcm(1), 3).is_empty(), "Malformed PCM and incomplete frame range must refuse")
	_check(Sink.s16le_to_stereo_frames(_pcm(3), 2, 1) == stereo.slice(0, 1),
		"A caller-selected bounded prefix preserves its exact samples")
	_check(Sink.interleaved_f32_to_stereo_frames(PackedFloat32Array([NAN, INF, -INF, 0.25, 2.0, -2.0]))
		== PackedVector2Array([Vector2.ZERO, Vector2(0.0, 0.25), Vector2(1.0, -1.0)]),
		"Nonfinite float PCM is silent and finite values clamp")
	_check(lease > 0 and capacity > 3 and ring.push_frames(lease, stereo) == 3
		and ring.accepted_frames() == 3 and ring.available_frames(lease) == capacity - 3
		and ring.buffered_frames(lease) == 3 and ring.consumed_frames() == 0,
		"Accepted frames and detached priming must agree with the real mixer ring")
	_check(ring.bind_fresh(first) == lease and ring.accepted_frames() == 3,
		"Reobserving a live playback must not reset its accepted frames")
	var oversized := PackedVector2Array()
	oversized.resize(capacity)
	_check(ring.push_frames(lease, oversized) == 0 and ring.available_frames(lease) == capacity - 3
		and ring.accepted_frames() == 3, "Backpressure must not admit a partial packet")
	var next_lease := ring.bind_fresh(second)
	_check(next_lease > lease and ring.push_frames(lease, stereo) == -1 and ring.accepted_frames() == 0
		and ring.push_frames(next_lease, mono) == 3 and first.get_frames_available() == capacity - 3,
		"An old lease must never write into a fresh playback or change its prior ring")
	ring.detach()
	_check(ring.push_frames(next_lease, stereo) == -1 and ring.accepted_frames() == 3
		and ring.capacity(next_lease) == 0, "Detached ring rejects late input and keeps the final accepted count")
	ring.reset()
	_check(ring.accepted_frames() == 0 and ring.consumed_frames() == 0, "Reset clears history without rebinding a retired lease")

	# Hy ordinary video consumer, not a shared-only helper invocation.
	var audio := HyAudioManager.new()
	root.add_child(audio)
	audio.start_video_audio_stream(22050, 0.25)
	var video := audio.video_player.stream as AudioStreamGenerator
	_check(video != null and video.mix_rate_mode == AudioStreamGenerator.MIX_RATE_CUSTOM and video.mix_rate == 22050.0,
		"Hy video retains its authored PCM sample rate")
	var old := audio.video_player.get_stream_playback() as AudioStreamGeneratorPlayback if audio.video_player.has_stream_playback() else null
	if old == null:
		_check(false, "Hy video did not start a real generator playback")
		quit(1)
		return
	var old_lease := audio._video_lease
	var first_packet := _pcm(16)
	var oversized_packet := _pcm(old.get_frames_available() + 1)
	var retry_packet := _pcm(1)
	audio.video_player.stream_paused = true
	var requested_pause := not audio.video_player.playing
	# Pausing schedules a mixer fade, not an immediate pause of its ring.
	# Exclude the driver only for this synchronous admission check; no
	# timer or production lock should be needed to fill and retry a ring.
	AudioServer.lock()
	var old_free := old.get_frames_available()
	var first_push := audio.push_video_pcm_bytes(first_packet)
	var accepted_first := audio._video_sink.accepted_frames()
	var remaining := old.get_frames_available()
	var prefix := audio.push_video_pcm_bytes(oversized_packet)
	var blocked := audio.push_video_pcm_bytes(retry_packet)
	var accepted_final := audio._video_sink.accepted_frames()
	var free_final := old.get_frames_available()
	AudioServer.unlock()
	_check(requested_pause and first_push == 16 and accepted_first == 16 and remaining == old_free - 16,
		"Hy paused video ring must receive the exact accepted stereo prefix: %s" % [[requested_pause, first_push, accepted_first, old_free, remaining, old_lease]])
	_check(remaining > 0 and oversized_packet.size() > remaining * 4 and prefix == remaining and blocked == 0
		and accepted_final == first_push + prefix and free_final == 0,
		"Hy prefix backpressure reports only accepted frames: %s" % [[remaining, prefix, blocked, accepted_final, free_final]])
	audio.stop_video_audio_stream()
	_check(audio.video_player.stream == null and audio._video_sink.push_frames(old_lease, stereo) == -1
		and audio.push_video_pcm_bytes(_pcm(1)) == 0,
		"Stopping Hy video retires the previous ring lease and refuses absent playback")
	await create_timer(0.05).timeout
	audio.start_video_audio_stream(44100, 0.25)
	await create_timer(0.05).timeout
	_check(audio._video_lease > old_lease and audio._video_sink.accepted_frames() == 0
		and audio._video_sink.push_frames(old_lease, stereo) == -1, "A new video must not accept old transport packets")
	audio.stop_video_audio_stream()
	await create_timer(0.05).timeout
	audio.queue_free()

	# Actual #826 host on two independent real players. The old host
	# detach unconditionally stopped whichever player it was given.
	var host := UrgalNativeAudioHost.new()
	host.configure(48000, 0.25)
	var own := AudioStreamPlayer.new()
	var foreign := AudioStreamPlayer.new()
	root.add_child(own)
	root.add_child(foreign)
	own.stream = host.stream
	var foreign_stream := Sink.create_stream(48000, 0.25)
	foreign.stream = foreign_stream
	own.play()
	foreign.play()
	await create_timer(0.05).timeout
	var core := GeneratedPcm.new()
	var playback := own.get_stream_playback() as AudioStreamGeneratorPlayback
	var stats := host.pump_from_core_host(core, 16, playback)
	_check(stats.get("ok", false) and stats.get("frames_pushed") == 16 and host.get_total_frames_pushed() == 16,
		"Shared native adapter accepts a complete generated float32 PCM packet")
	core.malformed = true
	_check(not host.pump_from_core_host(core, 16, playback).get("ok", true) and host.get_total_frames_pushed() == 16,
		"Malformed native PCM must not advance the accepted count")
	host.detach_player(foreign)
	_check(foreign.stream == foreign_stream and host.stream == own.stream and host.get_total_frames_pushed() == 16,
		"Detaching an unrelated player must not stop its transport or retire the active native stream")
	# Even a second player of the same generator resource owns a distinct
	# live ring. A bound native host must compare playback, not stream only.
	foreign.stop()
	foreign.stream = host.stream
	foreign.play()
	await create_timer(0.05).timeout
	_check(foreign.get_stream_playback() != playback, "Generated same-resource players must have independent real rings")
	host.detach_player(foreign)
	_check(foreign.stream == host.stream and host.get_total_frames_pushed() == 16,
		"A second playback of the same stream must not retire the bound owner")
	host.detach_player(own)
	_check(own.stream == null and host.stream == null and foreign.stream != null and host.get_total_frames_pushed() == 16,
		"An owned native detach retires precisely its own transport while preserving the final accepted count")
	playback = null
	foreign.stop()
	foreign.stream = null
	await create_timer(0.05).timeout
	own.queue_free()
	foreign.queue_free()
	old = null
	first = null
	second = null
	stream = null
	foreign_stream = null
	video = null
	await process_frame
	await create_timer(0.1).timeout
	if failures.is_empty():
		print("PASS shared PCM format, real generator leases/backpressure, Hy video and native host ownership")
		quit(0)
	else:
		quit(1)
