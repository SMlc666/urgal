# SPDX-License-Identifier: GPL-3.0-or-later
extends SceneTree

const Sink = preload("res://scripts/mei_pcm_generator.gd")
const CAPACITY := 16383
const RATE := 44100


func _initialize() -> void:
	_run.call_deferred()


func _deterministic_windows() -> bool:
	var policy := Sink.RefillWatermarks.new()
	policy.configure(RATE, CAPACITY, Sink.MAX_TRANSFER_FRAMES)
	var initial := Vector2i(policy.low, policy.high)
	if initial != Vector2i(3087, 5292) or not policy.refill_open(0):
		return false
	policy.observe_fill(policy.high)
	if policy.refill_open(policy.high) or policy.refill_open(policy.low + 1) or not policy.refill_open(policy.low):
		return false
	# Polling/paused ticks contribute nothing. Only mixer-dequeued
	# source frames can widen or decay the window.
	for _i in range(200):
		policy.observe_dequeued(0)
	if Vector2i(policy.low, policy.high) != initial:
		return false
	policy.observe_dequeued(3072)
	var wider := Vector2i(policy.low, policy.high)
	if wider != Vector2i(7247, 9452):
		return false
	policy.note_starvation()
	var recovered := Vector2i(policy.low, policy.high)
	if recovered.x <= wider.x or recovered.y <= wider.y or not policy.refill_open(recovered.x + 1):
		return false
	for _i in range(RATE * 3 / 441 - 1):
		policy.observe_dequeued(441)
	if Vector2i(policy.low, policy.high) != recovered:
		return false
	policy.observe_dequeued(441)
	if policy.low >= recovered.x or policy.low <= initial.x:
		return false
	# Both repeated large measured mixer bursts and real starvation
	# reports saturate, with no positive feedback above physical storage.
	for _i in range(20):
		policy.observe_dequeued(CAPACITY)
		policy.note_starvation()
	return policy.low < policy.high and policy.high == CAPACITY


func _driver_hint() -> bool:
	var policy := Sink.RefillWatermarks.new()
	policy.configure(RATE, CAPACITY, Sink.MAX_TRANSFER_FRAMES, 35)
	if Vector2i(policy.low, policy.high) != Vector2i(3087, 5292):
		return false
	policy.configure(RATE, CAPACITY, Sink.MAX_TRANSFER_FRAMES, 205)
	# The first callback can retire more than the default reserve.
	var seeded := Vector2i(policy.low, policy.high)
	if seeded != Vector2i(10143, 12348) or seeded.x <= 8192:
		return false
	policy.observe_dequeued(8192)
	if policy.low <= seeded.x or policy.high != CAPACITY:
		return false
	policy.configure(RATE, CAPACITY, Sink.MAX_TRANSFER_FRAMES, 10000)
	if policy.high != CAPACITY or policy.low >= policy.high:
		return false
	policy.configure(RATE, CAPACITY, Sink.MAX_TRANSFER_FRAMES, -1)
	return Vector2i(policy.low, policy.high) == Vector2i(3087, 5292)


func _samples(first: int, count: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(count * 2)
	for i in range(count):
		pcm.encode_s16(i * 2, ((first + i) * 127) % 16384 - 8192)
	return pcm


func _append_ready(sink: Sink, caller_max: int) -> bool:
	while not sink._ready_to_run() and sink.submitted_until < caller_max:
		var count := mini(Sink.MAX_TRANSFER_FRAMES, caller_max - sink.submitted_until)
		var pcm := _samples(sink.submitted_until, count)
		if sink.submit_s16le(sink.generation, sink.submitted_until, pcm) != Sink.Submit.ACCEPTED:
			return false
	return sink._ready_to_run()


func _mixer(player: AudioStreamPlayer, sink: Sink) -> bool:
	# The Godot ring must physically accept a maximum reader packet even
	# at 8 kHz/the shortest allowed nominal buffer, not just promise it.
	if not sink.configure(player, 1, 8000, 1, 0, 2048, 0.125) or sink._capacity < Sink.MAX_TRANSFER_FRAMES:
		return false
	if not sink.can_submit_loop_batch(Sink.MAX_TRANSFER_FRAMES) \
			or sink.submit_s16le(1, 0, _samples(0, 2048)) != Sink.Submit.ACCEPTED \
			or sink.transport_consumed != 0 or not sink.start_or_resume():
		return false
	var deadline := Time.get_ticks_usec() + 2_000_000
	while sink.state == Sink.State.PLAYING and Time.get_ticks_usec() < deadline:
		await process_frame
		sink.update()
	if sink.state != Sink.State.ENDED or sink.transport_consumed != 2048 or sink.underruns != 0:
		return false
	if not sink.configure(player, 2, RATE, 1, 0, RATE):
		return false
	var starting_high := sink._watermarks.high
	var starting_low := sink._watermarks.low
	var ledger := sink.accounted_ring_bytes()
	# Push a complete packet immediately below soft high; physical memory
	# remains fixed, overhang is below one packet, and no samples are mixed.
	var near_high := starting_high - 1
	while sink.submitted_until < near_high:
		var count := mini(Sink.MAX_TRANSFER_FRAMES, near_high - sink.submitted_until)
		if sink.submit_s16le(2, sink.submitted_until, _samples(sink.submitted_until, count)) != Sink.Submit.ACCEPTED:
			return false
	if sink.submit_s16le(2, near_high, _samples(near_high, Sink.MAX_TRANSFER_FRAMES)) != Sink.Submit.ACCEPTED:
		return false
	var sent := sink.submitted_until
	var available_before := sink.buffered_frames()
	if available_before != sent or sent <= starting_high or sent >= starting_high + Sink.MAX_TRANSFER_FRAMES \
			or sink.transport_consumed != 0 or sink.can_submit_loop_batch(19):
		return false
	var pack_calls := [0]
	var forbidden_pack := func(_pcm: PackedByteArray, _channels: int) -> PackedVector2Array:
		pack_calls[0] += 1
		return PackedVector2Array()
	if sink.submit_s16le(2, sent, _samples(sent, 19), forbidden_pack) != Sink.Submit.BACK_PRESSURE \
			or pack_calls[0] != 0 or sink.submitted_until != sent:
		return false
	if not sink.start_or_resume():
		return false
	# Deliberately stop producing a valid, contiguous stream. A real
	# mixer skip, not a low watermark, enters STARVED and freezes its clock.
	deadline = Time.get_ticks_usec() + 2_000_000
	while sink.state == Sink.State.PLAYING and Time.get_ticks_usec() < deadline:
		await process_frame
		sink.update()
	if sink.state != Sink.State.STARVED or sink.transport_consumed != sent or sink.underruns <= 0 \
			or sink._watermarks.low <= starting_low or sink.accounted_ring_bytes() != ledger:
		return false
	var starved_events := sink.underruns
	if not _append_ready(sink, RATE) or not sink.start_or_resume():
		return false
	deadline = Time.get_ticks_usec() + 3_000_000
	while sink.state == Sink.State.PLAYING and Time.get_ticks_usec() < deadline:
		if sink.submitted_until < RATE:
			var count := mini(Sink.MAX_TRANSFER_FRAMES, RATE - sink.submitted_until)
			var pcm := _samples(sink.submitted_until, count)
			if sink.submit_s16le(2, sink.submitted_until, pcm) not in [Sink.Submit.ACCEPTED, Sink.Submit.BACK_PRESSURE]:
				return false
		await process_frame
		sink.update()
	var success := sink.state == Sink.State.ENDED and sink.transport_consumed == RATE \
		and sink.underruns == starved_events and sink.accounted_ring_bytes() == ledger
	if success:
		print(JSON.stringify({"bounded_ring_frames": sink._capacity, "initial_high_frames": starting_high, "recovery_high_frames": sink._watermarks.high, "initial_primed_frames": available_before, "real_starvation_events": starved_events, "final_exact_dequeued_frames": sink.transport_consumed, "charged_bytes": ledger}))
	return success


func _run() -> void:
	var player := AudioStreamPlayer.new()
	root.add_child(player)
	var sink := Sink.new()
	var policy_ok := _deterministic_windows() and _driver_hint()
	var mixer_ok := await _mixer(player, sink)
	sink.close()
	player.queue_free()
	await create_timer(0.1).timeout
	if policy_ok and mixer_ok:
		print("PASS bounded PCM driver priming and adaptive watermarks")
	else:
		printerr("FAIL bounded adaptive watermarks: policy=%s mixer=%s" % [policy_ok, mixer_ok])
	quit(0 if policy_ok and mixer_ok else 1)
