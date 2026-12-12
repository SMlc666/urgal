# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree
const Sink = preload("res://scripts/mei_pcm_generator.gd")
const Reader = preload("res://scripts/mei_pcm_playback_preview.gd")
const BLOCK := 2048
const CHECK_CYCLIC_FRAMES := 6 * 4096 + 17

func _initialize() -> void:
	_run.call_deferred()

func _left(source: int) -> int:
	return ((source * 173 + (source >> 5) * 89) % 32748) - 16374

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
	capture.buffer_length = 2.0
	AudioServer.add_bus()
	var bus := AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus, "ShortNativePcmWitness")
	AudioServer.add_bus_effect(bus, capture)
	var player := AudioStreamPlayer.new()
	player.bus = "ShortNativePcmWitness"
	root.add_child(player)
	var sink := Sink.new()
	var reader: Object
	var pack := Callable()
	if "--native-pack" in OS.get_cmdline_user_args():
		if not ClassDB.class_exists("YzkMeiPcmReader"):
			_stop("native transport test requires the native reader extension", player, sink, bus)
			return
		reader = ClassDB.instantiate("YzkMeiPcmReader")
		pack = Callable(reader, "pack_pcm16_stereo")
		if not pack.is_valid():
			_stop("native transport test requires PCM16 packet packing", player, sink, bus)
			return
	var rate := int(AudioServer.get_mix_rate())
	var first := 1024
	if not sink.configure(player, 1, rate, 2, first, first + rate):
		_stop("could not inspect the actual mixer ring", player, sink, bus)
		return
	var capacity := sink._capacity
	var first_run := sink._watermarks.high
	var end := first + first_run
	var period := 1 if "--single" in OS.get_cmdline_user_args() else 19
	var loop_first := end - period
	if capacity <= 8192 or not sink.configure(player, 2, rate, 2, first, end):
		_stop("mixer ring is incapable of the ordinary full-capacity probe", player, sink, bus)
		return
	var window := Reader.ShortPeriod.new()
	if not window.configure(loop_first, end, 2, capacity) \
			or not window.accept_source_block(loop_first - 6, _packet(loop_first - 6, 7)) \
			or not window.accept_source_block(loop_first + 1, _packet(loop_first + 1, period + 4)) \
			or not window.is_complete() or window.pcm != _packet(loop_first, period):
		_stop("reader callback did not preserve the exact clipped source period", player, sink, bus)
		return
	var max_cursor := Sink.MAX_TRANSPORT_FRAMES
	if not Sink.can_append_transport(max_cursor - 37, 37) or Sink.can_append_transport(max_cursor - 36, 37):
		_stop("bounded transport arithmetic could overrun its positive cursor", player, sink, bus)
		return
	while sink.submitted_until < end:
		var count := mini(BLOCK, end - sink.submitted_until)
		if sink.submit_s16le(2, sink.submitted_until, _packet(sink.submitted_until, count), pack) != Sink.Submit.ACCEPTED:
			_stop("could not fill the initial exact source interval", player, sink, bus)
			return
	if sink.begin_cached_loop_s16le(3, loop_first, window.pcm, BLOCK, pack) != Sink.Submit.BACK_PRESSURE \
			or sink.generation != 2 or sink.transport_submitted != first_run or sink._short_loop_period != 0 \
			or sink.loop_first_sample != -1:
		_stop("full engine ring partially promoted the future cache writer", player, sink, bus)
		return
	var archived := sink._stream
	if not sink.start_or_resume():
		_stop("could not start the original playback instance", player, sink, bus)
		return
	var playback := player.get_stream_playback()
	var captured := PackedVector2Array()
	var activated := false
	var last_transport := 0
	var last_iteration := 0
	var storage_size := 0
	var deadline := Time.get_ticks_usec() + 5_000_000
	while Time.get_ticks_usec() < deadline and sink.transport_consumed < first_run + CHECK_CYCLIC_FRAMES + BLOCK:
		if not activated:
			var result := sink.begin_cached_loop_s16le(3, loop_first, window.pcm, BLOCK, pack)
			if result == Sink.Submit.ACCEPTED:
				activated = true
				storage_size = sink._short_loop_tiled.size()
				if storage_size != period + BLOCK - 1 or sink.fill_cached_loop(2) != Sink.Submit.STALE \
						or sink.submit_s16le(3, loop_first, window.pcm, pack) != Sink.Submit.STALE:
					_stop("old/native writer can still overwrite the active cached epoch", player, sink, bus)
					return
			elif result != Sink.Submit.BACK_PRESSURE:
				_stop("complete exact period failed first admitted upload", player, sink, bus)
				return
		if activated:
			# Fill up to the ring bound even if one upload crossed dozens
			# of tiny periods. Never loop on individual epochs.
			@warning_ignore("integer_division")
			var packets := 1 + capacity / BLOCK
			for _packet in range(packets):
				var result := sink.fill_cached_loop(3)
				if result == Sink.Submit.BACK_PRESSURE:
					break
				if result != Sink.Submit.ACCEPTED:
					_stop("exact cached period refused a bounded refill", player, sink, bus)
					return
			var relative := sink.transport_submitted - first_run
			@warning_ignore("integer_division")
			var expected_queued := 1 + (relative - 1) / period
			if sink.queued_loop_index != expected_queued or sink._short_loop_tiled.size() != storage_size:
				_stop("period iteration wrapped or its metadata grew", player, sink, bus)
				return
		sink.update()
		if sink.transport_consumed < last_transport or sink.audible_loop_index < last_iteration \
				or sink.underruns != 0 or player.stream != archived or player.get_stream_playback() != playback:
			_stop("same mixer playback glitched or clock went backwards", player, sink, bus)
			return
		last_transport = sink.transport_consumed
		last_iteration = sink.audible_loop_index
		var have := capture.get_frames_available()
		if have > 0:
			captured.append_array(capture.get_buffer(have))
		await process_frame
	if not activated or capture.get_discarded_frames() != 0 or sink.transport_consumed < first_run + CHECK_CYCLIC_FRAMES:
		_stop("actual mixer capture did not cover the requested output window", player, sink, bus)
		return
	@warning_ignore("integer_division")
	var align := first_run / 4
	var at := -1
	for i in range(captured.size() - 16):
		if captured[i].distance_squared_to(_pair(first + align)) > 1.0e-10:
			continue
		var found := true
		for n in range(1, 16):
			if captured[i + n].distance_squared_to(_pair(first + align + n)) > 1.0e-10:
				found = false
				break
		if found:
			at = i
			break
	var compared := first_run + CHECK_CYCLIC_FRAMES - align
	if at < 0 or captured.size() - at < compared:
		_stop("could not align the independent capture window", player, sink, bus)
		return
	for n in range(compared):
		var position := align + n
		var sample := first + position if position < first_run else loop_first + (position - first_run) % period
		if captured[at + n].distance_squared_to(_pair(sample)) > 1.0e-10:
			_stop("engine output lost/duplicated PCM at transport sample %d" % position, player, sink, bus)
			return
	@warning_ignore("integer_division")
	var seams := CHECK_CYCLIC_FRAMES / period
	print(JSON.stringify({"period_frames": period, "actual_mixed_frames_compared": compared, "cyclic_frames_compared": CHECK_CYCLIC_FRAMES, "exact_complete_periods": seams, "same_mixer_playback": true, "underruns": sink.underruns, "retained_vectors": storage_size, "native_pack": pack.is_valid()}))
	_stop("", player, sink, bus)
	archived = null
	playback = null
	capture = null
	await create_timer(0.1).timeout
	print("PASS PCM short-loop mixer and epoch changes")
	quit(0)
