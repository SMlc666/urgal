# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Sink = preload("res://scripts/mei_pcm_generator.gd")
const Clock = preload("res://scripts/mei_presented_sample_clock.gd")
const PRIME := 8192
const END := 28672 + 37
const BLOCK := 2048
var _failure := ""

func _initialize() -> void:
	_run.call_deferred()

func _fail(sink: Sink, player: AudioStreamPlayer, reason: String) -> void:
	printerr("FAIL mixer-derived clock: ", reason, " ", _failure)
	sink.close()
	player.queue_free()
	quit(1)

func _pcm(offset: int, count: int) -> PackedByteArray:
	var raw := PackedByteArray()
	raw.resize(count * 4)
	for i in range(count):
		var left := ((offset + i) * 197) % 65521 - 32760
		raw.encode_s16(4 * i, left)
		raw.encode_s16(4 * i + 2, -1-left)
	return raw

func _feed(sink: Sink, through: int) -> bool:
	while sink.submitted_until < through:
		var count := mini(BLOCK, through - sink.submitted_until)
		var first := sink.submitted_until
		var result := sink.submit_s16le(sink.generation, first, _pcm(first, count))
		if result == Sink.Submit.BACK_PRESSURE:
			return true
		if result != Sink.Submit.ACCEPTED:
			return false
	return true

func _clock_tick(sink: Sink, clock: Clock) -> bool:
	var state := Clock.Flow.RUNNING
	match sink.state:
		Sink.State.STARVED: state = Clock.Flow.STARVED
		Sink.State.PAUSED, Sink.State.PRIMING: state = Clock.Flow.PAUSED
		Sink.State.ENDED: state = Clock.Flow.SOURCE_EOF
		Sink.State.FAILED, Sink.State.CLOSED:
			_failure = "terminal media state at unexpected point"
			return false
	var token := sink._playback.get_instance_id()
	var old := clock.presented_transport_samples
	if not clock.observe(token, sink.transport_consumed, state, sink.loop_first_sample) or clock.mixed_transport_samples != sink.transport_consumed or clock.presented_transport_samples > sink.transport_consumed or clock.presented_transport_samples < old:
		_failure = "clock diverged from monotonic actual mixer source events"
		return false
	return true

func _run() -> void:
	var player := AudioStreamPlayer.new()
	root.add_child(player)
	var sink := Sink.new()
	var rate := int(AudioServer.get_mix_rate())
	var driver_delay_usec := roundi(AudioServer.get_output_latency() * 1000000.0)
	if not sink.configure(player, 1, rate, 2, 0, END) or sink._capacity < PRIME or not _feed(sink, PRIME):
		_fail(sink, player, "could not prepare valid short real PCM output")
		return
	var initial_prime := sink.submitted_until
	var token := sink._playback.get_instance_id()
	var clock := Clock.new()
	if not clock.bind(token, rate, sink.first_sample, sink.end_exclusive) or not _clock_tick(sink, clock) or clock.source_cursor != 0 or not sink.start_or_resume():
		_fail(sink, player, "queued startup PCM must not move the audio clock")
		return
	var deadline := Time.get_ticks_usec() + 3_000_000
	while sink.state != Sink.State.STARVED and Time.get_ticks_usec() < deadline:
		sink.update()
		if not _clock_tick(sink, clock):
			_fail(sink, player, "actual mixer starvation did not retain source bound")
			return
		await process_frame
	if sink.state != Sink.State.STARVED or sink.transport_consumed != initial_prime or sink.underruns <= 0:
		_fail(sink, player, "withheld refill did not produce the expected real source-EOF-independent starvation")
		return
	var withheld_clock := clock.source_cursor
	var intentional_underruns := sink.underruns
	await create_timer(0.10).timeout
	sink.update()
	if not _clock_tick(sink, clock) or clock.source_cursor != withheld_clock or not _feed(sink, END) or not sink.start_or_resume() or not _clock_tick(sink, clock) or clock.source_cursor != withheld_clock:
		_fail(sink, player, "no sample clock progress during starvation, refill-only or same-count resume")
		return

	deadline = Time.get_ticks_usec() + 3_000_000
	while clock.source_cursor <= withheld_clock and Time.get_ticks_usec() < deadline:
		if not _feed(sink, END):
			_fail(sink, player, "could not service adaptive refill while confirming recovery")
			return
		sink.update()
		if not _clock_tick(sink, clock):
			_fail(sink, player, "resumed consumption mistimed")
			return
		if sink.state == Sink.State.STARVED and sink._ready_to_run():
			sink.start_or_resume()
		await process_frame
	if sink.transport_consumed <= initial_prime or clock.source_cursor != sink.transport_consumed:
		_failure = str({"prime":initial_prime,"withheld":withheld_clock,"observed":clock.source_cursor,
			"mixed":sink.transport_consumed,"state":sink.state,"underflows":sink.underruns,"queued":sink.buffered_frames()})
		_fail(sink, player, "actual new source frames did not resume exact clock")
		return
	sink.pause()
	if not _clock_tick(sink, clock):
		_fail(sink, player, "pause did not latch confirmed cursor")
		return
	var paused_clock := clock.source_cursor
	if not _feed(sink, END):
		_fail(sink, player, "pause refilling should admit real source messages up to native ring")
		return
	await create_timer(0.10).timeout
	sink.update()
	if not _clock_tick(sink, clock) or clock.source_cursor != paused_clock or not sink.start_or_resume():
		_fail(sink, player, "queued source packets advanced the paused clock instead of only priming")
		return
	deadline = Time.get_ticks_usec() + 3_000_000
	while sink.state != Sink.State.ENDED and Time.get_ticks_usec() < deadline:
		if not _feed(sink, END):
			_fail(sink, player, "could not deliver exact remainder/partial source tail")
			return
		sink.update()
		if not _clock_tick(sink, clock):
			_fail(sink, player, "terminal mixer retirement differed from clock")
			return
		await process_frame
	if not clock.is_source_eof or clock.is_device_drained or clock.source_cursor != END or sink.transport_consumed != END or sink.underruns != intentional_underruns:
		_fail(sink, player, "EOF did not live strictly at the exact partial real source boundary")
		return

	# Same holder; a distinct underlying playback allocation, start inside
	# the source span. Playback identity, not holder/decoder identity, fences it.
	if not sink.configure(player, 2, rate, 2, END - 37, END) or not _feed(sink, END):
		_fail(sink, player, "could not prime hot-seek final-tail playback")
		return
	var next_token := sink._playback.get_instance_id()
	if next_token == token or not clock.bind(next_token, rate, END - 37, END) or clock.observe(token, END, Clock.Flow.RUNNING) or clock.source_cursor != END - 37 or not sink.start_or_resume():
		_fail(sink, player, "hot seek accepted retired source epoch or changed prior-to-playing origin")
		return
	deadline = Time.get_ticks_usec() + 2_000_000
	while sink.state != Sink.State.ENDED and Time.get_ticks_usec() < deadline:
		sink.update()
		if not _clock_tick(sink, clock):
			_fail(sink, player, "hot-seek actual partial output inherited stale timeline")
			return
		await process_frame
	if sink.transport_consumed != 37 or clock.source_cursor != END or not clock.is_source_eof:
		_fail(sink, player, "exact hot-seek tail failed natural EOF")
		return
	print(JSON.stringify({"actual_initial_frames": END, "actual_hot_seek_tail_frames": 37,
		"intentional_driver_underruns_only": intentional_underruns, "driver": AudioServer.get_driver_name(),
		"driver_reported_latency_usec": driver_delay_usec, "physical_latency_measured": false,
		"source_cursor_pause_stale_and_recovery_exact": true}))
	sink.close()
	player.queue_free()
	await create_timer(0.12).timeout
	print("PASS mixer source clock, pause and exact seek tail")
	quit(0)
