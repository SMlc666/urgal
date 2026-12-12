# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Position at the end-exclusive cursor of actual source PCM retired by the
## mixer. No wall clock or progress on a queued-but-unheard successor.
## Optional fixed latency is conservative shaping of presentation, not a
## claim to measure DAC consumption or a wall-time progress source.

enum Flow { RUNNING, PAUSED, STARVED, SOURCE_EOF, DEVICE_DRAINED }

const MAX_TRANSPORT_FRAMES := 0x3fffffffffffffff
const MAX_SOURCE_FRAMES := 0x7fffffff
const MAX_LATENCY_USEC := 2_000_000
const MAX_DECLARED_PICTURES := 32768
const MAX_DURATION_MSEC := 0xffffffff

var source_id := 0
var sample_rate := 0
var first_sample := 0
var end_exclusive := 0
var repeat_first_sample := -1
var delay_samples := 0
var mixed_transport_samples := 0
var presented_transport_samples := 0
var source_cursor := 0
var loop_index := 0
var is_source_eof := false
var is_device_drained := false
var flow := Flow.PAUSED


func clear() -> void:
	source_id = 0
	sample_rate = 0
	first_sample = 0
	end_exclusive = 0
	repeat_first_sample = -1
	delay_samples = 0
	mixed_transport_samples = 0
	presented_transport_samples = 0
	source_cursor = 0
	loop_index = 0
	is_source_eof = false
	is_device_drained = false
	flow = Flow.PAUSED


# Token is the committed mixer sink's identity, not a replaceable native
# reader epoch. Repeated bind on the same sink is non-mutating.
func bind(token: int, rate: int, first: int, ending: int, output_latency_usec := 0) -> bool:
	if token == 0 or rate < 8000 or rate > 192000 or first < 0 or ending < first or ending > MAX_SOURCE_FRAMES:
		return false
	if output_latency_usec < 0 or output_latency_usec > MAX_LATENCY_USEC:
		return false
	@warning_ignore("integer_division")
	var lag := (output_latency_usec * rate + 999999) / 1_000_000 # Round toward later, not earlier, presentation.
	if source_id == token:
		return sample_rate == rate and first_sample == first and end_exclusive == ending and delay_samples == lag
	clear()
	source_id = token
	sample_rate = rate
	first_sample = first
	end_exclusive = ending
	delay_samples = lag
	source_cursor = first
	return true


# Confirms complete native PCM dequeued in one monotonic source transport
# (the sink's transport_consumed). Does not accept a queue horizon.
func observe(token: int, consumed: int, state: Flow, loop_first := -1) -> bool:
	if token == 0 or token != source_id or consumed < mixed_transport_samples or consumed > MAX_TRANSPORT_FRAMES:
		return false
	if loop_first < -1 or loop_first >= end_exclusive or (repeat_first_sample >= 0 and loop_first >= 0 and loop_first != repeat_first_sample):
		return false
	var repeated := repeat_first_sample >= 0 or loop_first >= 0
	var first_length := end_exclusive - first_sample
	var ending := state in [Flow.SOURCE_EOF, Flow.DEVICE_DRAINED]
	if is_source_eof and not ending:
		return false # Terminal is latched until authoritatively rebound.
	if is_device_drained and state != Flow.DEVICE_DRAINED:
		return false
	if (not repeated and consumed > first_length) or (ending and (repeated or consumed != first_length)):
		return false
	if loop_first >= 0:
		repeat_first_sample = loop_first
	var advanced := consumed > mixed_transport_samples
	mixed_transport_samples = consumed
	flow = state
	if ending:
		is_source_eof = true
	if state == Flow.DEVICE_DRAINED:
		is_device_drained = true
		presented_transport_samples = consumed
	elif state == Flow.SOURCE_EOF or (state == Flow.RUNNING and advanced):
		presented_transport_samples = maxi(presented_transport_samples, maxi(0, consumed - delay_samples))
	# Pause/starvation retain the latest known mixed diagnostic count,
	# but do not advance presentation or build elapsed-time credit.
	_project_source_cursor()
	return true


func _project_source_cursor() -> void:
	var initial_length := end_exclusive - first_sample
	if repeat_first_sample < 0 or presented_transport_samples <= initial_length:
		source_cursor = first_sample + presented_transport_samples
		loop_index = 0
		return
	var inside := presented_transport_samples - initial_length
	var period := end_exclusive - repeat_first_sample
	@warning_ignore("integer_division")
	loop_index = 1 + (inside - 1) / period
	var remainder := inside % period
	# Exactly at a boundary only the previous tail has been consumed.
	# At least one real next-period frame must be retired before wrap.
	source_cursor = end_exclusive if remainder == 0 else repeat_first_sample + remainder


func source_seconds() -> float:
	return float(source_cursor) / float(sample_rate) if sample_rate > 0 else 0.0


# Invert the existing authored integer mapping:
# sample(i) = floor(floor(i * declared_duration_ms / declared_count) * rate / 1000).
# Latest legal picture not beyond the *consumed* source frontier.
# Caller clamps to current visible/loop bounds and handles explicit EOS.
func picture_index(declared_count: int, declared_ms: int) -> int:
	if sample_rate <= 0 or declared_count <= 0 or declared_count > MAX_DECLARED_PICTURES or declared_ms <= 0 or declared_ms > MAX_DURATION_MSEC:
		return -1
	@warning_ignore("integer_division")
	var last_ms := ((source_cursor + 1) * 1000 - 1) / sample_rate
	@warning_ignore("integer_division")
	var index := ((last_ms + 1) * declared_count - 1) / declared_ms
	return mini(index, declared_count - 1)
