# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree
const Sink = preload("res://scripts/mei_pcm_generator.gd")
const BLOCK := 1024
const CYCLE := 3072

func _initialize() -> void:
	_run.call_deferred()

func _left(source: int) -> int:
	return ((source * 197 + (source >> 7) * 137) % 32748) - 16374

func _pair(source: int) -> Vector2:
	var left := _left(source)
	return Vector2(float(left), float(-1 - left)) / 32768.0

func _packet(first: int, count: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(count * 4)
	for i in range(count):
		var left := _left(first + i)
		pcm.encode_s16(i * 4, left)
		pcm.encode_s16(i * 4 + 2, -1 - left)
	return pcm

func _stop(reason: String, player: AudioStreamPlayer, sink: Sink, bus: int) -> void:
	sink.close()
	player.queue_free()
	AudioServer.remove_bus(bus)
	if not reason.is_empty():
		printerr(reason)
		quit(1)

func _run() -> void:
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 1.0
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, "NativePcmLoopWitness")
	AudioServer.add_bus_effect(bus, capture)
	var player := AudioStreamPlayer.new()
	player.bus = "NativePcmLoopWitness"
	root.add_child(player)
	var sink := Sink.new()
	var rate := int(AudioServer.get_mix_rate())
	var first := 1024
	if not sink.configure(player, 1, rate, 2, first, first + rate):
		_stop("could not inspect engine ring", player, sink, bus)
		return
	var cap := sink._capacity
	var first_run := sink._watermarks.high
	var end := first + first_run
	var loop_first := end - CYCLE
	if first_run <= CYCLE + BLOCK or not sink.configure(player, 2, rate, 2, first, end) or not sink.arm_loop(loop_first):
		_stop("could not arm a valid cyclic test interval", player, sink, bus)
		return
	while sink.submitted_until < end:
		var count := mini(BLOCK, end - sink.submitted_until)
		if sink.submit_s16le(2, sink.submitted_until, _packet(sink.submitted_until, count)) != Sink.Submit.ACCEPTED:
			_stop("first complete engine interval was not queued", player, sink, bus)
			return
	var next := _packet(loop_first, BLOCK)
	if sink.submit_loop_start_s16le(3, loop_first, next) != Sink.Submit.BACK_PRESSURE or sink.generation != 2 or sink.queued_loop_index != 0 or sink.transport_submitted != first_run:
		_stop("back pressure promoted a writer or lost retained first interval", player, sink, bus)
		return
	var archived := sink._stream
	if not sink.start_or_resume():
		_stop("could not start the ordinary Godot mixer", player, sink, bus)
		return
	var playback := player.get_stream_playback()
	var captured := PackedVector2Array()
	var prior_position := 0
	var deadline := Time.get_ticks_usec() + 3_000_000
	while Time.get_ticks_usec() < deadline and sink.audible_loop_index < 4:
		var remaining := sink._playback.get_frames_available()
		while remaining >= BLOCK:
			var source := sink.submitted_until
			var epoch := sink.generation
			var advanced := sink.submitted_until == end
			var result := Sink.Submit.FAILED
			if advanced:
				result = sink.submit_loop_start_s16le(epoch + 1, loop_first, next)
			else:
				var size := mini(BLOCK, end - source)
				result = sink.submit_s16le(epoch, source, _packet(source, size))
			if result == Sink.Submit.BACK_PRESSURE:
				break
			if result != Sink.Submit.ACCEPTED:
				_stop("valid next intervals were not appended to the active ring", player, sink, bus)
				return
			if advanced and sink.submit_s16le(epoch, end - BLOCK, _packet(end - BLOCK, BLOCK)) != Sink.Submit.STALE:
				_stop("old epoch can still append after writer switch", player, sink, bus)
				return
			remaining = sink._playback.get_frames_available()
		sink.update()
		if sink.transport_consumed < prior_position or sink.underruns != 0 or player.stream != archived or player.get_stream_playback() != playback:
			_stop("mixer clock went backwards, went silent, or replaced the generator", player, sink, bus)
			return
		prior_position = sink.transport_consumed
		var have := capture.get_frames_available()
		if have > 0:
			captured.append_array(capture.get_buffer(have))
		await process_frame
	if sink.audible_loop_index < 4 or capture.get_discarded_frames() != 0:
		_stop("failed to capture four actual audible wraps", player, sink, bus)
		return
	var align := first_run / 4
	var marker := _pair(first + align)
	var at := -1
	for i in range(captured.size() - 8):
		if captured[i].distance_squared_to(marker) > 1.0e-10:
			continue
		var found := true
		for n in range(1, 8):
			if captured[i + n].distance_squared_to(_pair(first + align + n)) > 1.0e-10:
				found = false
				break
		if found:
			at = i
			break
	var strict_count := first_run + 3 * CYCLE - align
	if at < 0 or captured.size() - at < strict_count:
		_stop("actual mixer capture did not cover each exact boundary", player, sink, bus)
		return
	for offset in range(strict_count):
		var transport := align + offset
		var source := first + transport if transport < first_run else loop_first + ((transport - first_run) % CYCLE)
		if captured[at + offset].distance_squared_to(_pair(source)) > 1.0e-10:
			_stop("actual audio differs at exact transport sample %d" % transport, player, sink, bus)
			return
	print(JSON.stringify({"loop_seams_exact": 3, "samples_compared": strict_count, "generator_stable": true, "ring_capacity": cap, "underflows": sink.underruns, "monotonic_transport_frames": sink.transport_consumed}))
	_stop("", player, sink, bus)
	archived = null
	playback = null
	capture = null
	await create_timer(0.12).timeout
	print("PASS PCM loop seams and transport samples")
	quit(0)
