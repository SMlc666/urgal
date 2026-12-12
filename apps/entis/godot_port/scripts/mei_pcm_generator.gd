# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Main-thread sink for the bounded native PCM reader. Phase is driven
## by source samples actually dequeued, not Godot's generator time
## (which includes underrun zero fill).

enum State { CLOSED, PRIMING, PLAYING, PAUSED, STARVED, ENDED, FAILED }
enum Submit { ACCEPTED, BACK_PRESSURE, STALE, FAILED }

class PrimedStream extends AudioStream:
	var factory: AudioStreamGenerator
	var playback: AudioStreamGeneratorPlayback
	var seconds: float

	func _instantiate_playback() -> AudioStreamPlayback:
		return playback

	func _get_length() -> float:
		return seconds

# Mixer-only pacing: the sampled amount dequeued between engine ticks can
# widen the next refill/resume window. The physical ring and memory charge
# never change during an epoch. A one-time driver buffer hint can seed
# priming; only dequeue/underrun observations tune it while running.
class RefillWatermarks:
	const BASE_LOW_MS := 70
	const HIGH_GAP_MS := 50
	const JITTER_MARGIN_MS := 25
	const STARVATION_STEP_MS := 35
	const STABLE_DECAY_MS := 15
	const STABLE_SOURCE_SECONDS := 3
	const MAX_STARTUP_HINT_MS := 500

	var low := 0
	var high := 0
	var _rate := 0
	var _cap := 0
	var _floor := 0
	var _gap := 0
	var _margin := 0
	var _starvation_step := 0
	var _decay_step := 0
	var _extra := 0
	var _stable_samples := 0
	var _filling := true

	@warning_ignore("integer_division")
	func _frames_for_ms(ms: int) -> int:
		return (_rate * ms + 999) / 1000

	func configure(rate: int, capacity: int, packet_frames: int, driver_latency_ms := 0) -> void:
		_rate = rate
		_cap = capacity
		# A detached loop primer can hold one full ordinary packet beyond
		# its low target, even when 50 ms is much shorter at a low rate.
		_gap = clampi(maxi(packet_frames, _frames_for_ms(HIGH_GAP_MS)), 1, capacity - 1)
		_floor = clampi(_frames_for_ms(BASE_LOW_MS), 1, capacity - _gap)
		_margin = _frames_for_ms(JITTER_MARGIN_MS)
		_starvation_step = _frames_for_ms(STARVATION_STEP_MS)
		_decay_step = _frames_for_ms(STABLE_DECAY_MS)
		# A coarse backend can take more than the default start reserve
		# in its very first callback. Do not require a lost packet just
		# to learn its scale. The latency hint is not a clock reading.
		var hinted := _frames_for_ms(clampi(driver_latency_ms, 0, MAX_STARTUP_HINT_MS) + JITTER_MARGIN_MS)
		_extra = clampi(hinted - _floor, 0, _cap - _gap - _floor)
		_stable_samples = 0
		_filling = true
		_publish()

	func _publish() -> void:
		# Saturate refinement before a ring can become too small to ever
		# reach readiness. Maintain hysteresis even at physical capacity.
		low = mini(_cap - _gap, _floor + _extra)
		high = low + _gap

	func observe_dequeued(frames: int) -> void:
		if frames <= 0:
			return
		var desired := clampi(2 * mini(frames, _cap) + _margin - _floor, 0, _cap - _gap - _floor)
		if desired > _extra:
			_extra = desired
			_stable_samples = 0
			_publish()
			return
		_stable_samples += frames
		if _stable_samples >= _rate * STABLE_SOURCE_SECONDS:
			_extra = maxi(desired, _extra - _decay_step)
			_stable_samples = 0
			_publish()

	func note_starvation() -> void:
		_extra = mini(_extra + _starvation_step, _cap - _gap - _floor)
		_stable_samples = 0
		_filling = true
		_publish()

	func refill_open(buffered: int) -> bool:
		return buffered < high if _filling else buffered <= low

	func observe_fill(buffered: int) -> void:
		_filling = buffered < high


var state := State.CLOSED
var failure := ""
var generation := -1
var sample_rate := 0
var channels := 0
var end_exclusive := 0
var first_sample := 0
var submitted_until := 0
var consumed_until := 0
var underruns := 0
# Engine ring offsets never wrap. Authored positions wrap only when
# the mixer has actually dequeued samples belonging to a later iteration.
var transport_submitted := 0
var transport_consumed := 0
var audible_loop_index := 0
var queued_loop_index := 0
var loop_first_sample := -1
# Period and its bounded upload lookahead are immutable after first push.
var _short_loop_tiled := PackedVector2Array()
var _short_loop_period := 0
var _player: AudioStreamPlayer
var _stream: PrimedStream
var _playback: AudioStreamGeneratorPlayback
var _capacity := 0
var _seen_skips := 0
var _begun := false
var _watermarks := RefillWatermarks.new()

# Caps only the transient main-thread float packet. The Godot ring has its
# own independently bounded capacity, and retains no old-generation data.
const DEFAULT_RING_SECONDS := 0.25
const MAX_TRANSFER_FRAMES := 2048
const MAX_SHORT_LOOP_FRAMES := 8192
const MAX_SHORT_LOOP_RAW_BYTES := 32 * 1024
const MAX_TRANSPORT_FRAMES := 0x3fffffffffffffff


static func can_append_transport(submitted: int, count: int) -> bool:
	return submitted >= 0 and count > 0 and count <= MAX_TRANSFER_FRAMES and submitted <= MAX_TRANSPORT_FRAMES - count


func configure(player: AudioStreamPlayer, epoch: int, rate: int, channels_count: int,
		start_frame: int, final_frame: int, ring_seconds: float = DEFAULT_RING_SECONDS, driver_latency_ms := 0) -> bool:
	if player == null or epoch <= generation or rate < 8000 or rate > 192000 or channels_count not in [1, 2] or start_frame < 0 or final_frame < start_frame:
		return false
	if not is_finite(ring_seconds) or ring_seconds < 0.125 or ring_seconds > 0.5:
		return false
	close()
	generation = epoch
	_player = player
	sample_rate = rate
	channels = channels_count
	end_exclusive = final_frame
	first_sample = start_frame
	submitted_until = start_frame
	consumed_until = start_frame
	underruns = 0
	transport_submitted = 0
	transport_consumed = 0
	audible_loop_index = 0
	queued_loop_index = 0
	loop_first_sample = -1
	failure = ""
	_seen_skips = 0
	_begun = false
	_stream = PrimedStream.new()
	_stream.factory = AudioStreamGenerator.new()
	_stream.factory.mix_rate_mode = AudioStreamGenerator.MIX_RATE_CUSTOM
	_stream.factory.mix_rate = float(rate)
	# Godot reserves one slot in a power-of-two ring. A low-rate
	# stream must still admit a whole normal 2048-frame reader packet.
	_stream.factory.buffer_length = maxf(ring_seconds, float(MAX_TRANSFER_FRAMES + 1) / float(rate))
	_playback = _stream.factory.instantiate_playback() as AudioStreamGeneratorPlayback
	if _playback == null:
		_set_failure("Generator did not create its expected playback")
		return false
	_stream.playback = _playback
	_stream.seconds = float(final_frame - start_frame) / float(rate)
	_capacity = _playback.get_frames_available()
	if _capacity < MAX_TRANSFER_FRAMES or _capacity > 131_072:
		_set_failure("Generator ring capacity is outside the supported bounds")
		return false
	_watermarks.configure(rate, _capacity, MAX_TRANSFER_FRAMES, driver_latency_ms)
	state = State.PRIMING if final_frame > start_frame else State.ENDED
	return true


# Called transactionally for a validated movie loop. The initial
# interval can start before or inside the repeated interval (resume).
func arm_loop(loop_first: int) -> bool:
	if state in [State.CLOSED, State.ENDED, State.FAILED] or loop_first < 0 or loop_first >= end_exclusive:
		return false
	if loop_first_sample >= 0 and loop_first_sample != loop_first:
		return false # A new period requires an independently staged seek/transport.
	loop_first_sample = loop_first
	return true


# All raw packets in an authored successor batch are committed by its
# caller in one main-thread turn. The mixer can only increase free space
# during that turn. Keep this predicate pure; refusal changes no generation.
func can_submit_loop_batch(count: int) -> bool:
	if _playback == null or count <= 0 or count > _capacity or _short_loop_period > 0 \
			or state in [State.CLOSED, State.ENDED, State.FAILED] \
			or transport_submitted > MAX_TRANSPORT_FRAMES - count:
		return false
	var available := _playback.get_frames_available()
	var buffered := _capacity - available
	# It is safe for the last packet to end exactly at the high watermark.
	return count <= available and buffered + count <= _watermarks.high and _watermarks.refill_open(buffered)


func submit_s16le(epoch: int, start_frame: int, pcm: PackedByteArray, pack := Callable()) -> int:
	return _submit_pcm(epoch, start_frame, pcm, pack, false)


# Only a successor owning the exact same prepared media can request this;
# no scene/image/audio player mutation occurs on writer transition.
func submit_loop_start_s16le(epoch: int, start_frame: int, pcm: PackedByteArray, pack := Callable()) -> int:
	return _submit_pcm(epoch, start_frame, pcm, pack, true)


func _submit_pcm(epoch: int, start_frame: int, pcm: PackedByteArray, pack: Callable, successor: bool) -> int:
	if state in [State.CLOSED, State.ENDED] or _short_loop_period > 0:
		return Submit.STALE # The cached writer excludes native/retired epochs.
	if successor:
		if loop_first_sample < 0 or epoch <= generation or submitted_until != end_exclusive or start_frame != loop_first_sample:
			return Submit.STALE
	elif epoch != generation:
		return Submit.STALE
	if state == State.FAILED or _playback == null:
		return Submit.FAILED
	var stride := channels * 2
	var expected := loop_first_sample if successor else submitted_until
	if start_frame != expected or pcm.is_empty() or pcm.size() % stride != 0:
		_set_failure("PCM delivery was not a complete contiguous sample range")
		return Submit.FAILED
	@warning_ignore("integer_division")
	var count := pcm.size() / stride
	if not can_append_transport(transport_submitted, count) or count > end_exclusive - start_frame:
		_set_failure("PCM delivery exceeds the packet or remaining sample bounds")
		return Submit.FAILED
	var available := _playback.get_frames_available()
	var buffered := _capacity - available
	# Reader packets stay atomic (including IMA/LOT/PCM8 progress and the
	# exact final tail). A single indivisible packet may overshoot the soft
	# high mark, but never by a full transfer or beyond physical capacity.
	if available < count or not _watermarks.refill_open(buffered):
		return Submit.BACK_PRESSURE
	# Pack only after admission. No extra float packet survives backpressure,
	# and the raw packet remains the independent sample-clock witness.
	var numbers := PackedVector2Array()
	if pack.is_valid():
		numbers = pack.call(pcm, channels)
		if numbers.size() != count:
			_set_failure("Native pack could not stage a complete audio upload")
			return Submit.FAILED
	else:
		if numbers.resize(count) != OK:
			_set_failure("Could not allocate a bounded audio upload")
			return Submit.FAILED
		for i in range(count):
			var left := float(pcm.decode_s16(i * stride)) / 32768.0
			var right := float(pcm.decode_s16(i * stride + 2)) / 32768.0 if channels == 2 else left
			numbers[i] = Vector2(left, right)
	if not _playback.push_buffer(numbers):
		return Submit.BACK_PRESSURE
	if successor:
		generation = epoch
		queued_loop_index += 1
	submitted_until = start_frame + count
	transport_submitted += count
	_watermarks.observe_fill(buffered_frames())
	return Submit.ACCEPTED


func _pack_short_period(pcm: PackedByteArray, period: int, pack: Callable) -> PackedVector2Array:
	var stride := channels * 2
	var vectors := PackedVector2Array()
	# Native pack ABI is 2048 frames; preserve that bound independently
	# of the max complete cached period.
	if pack.is_valid():
		var offset := 0
		while offset < period:
			var next := mini(period, offset + MAX_TRANSFER_FRAMES)
			var raw := pcm.slice(offset * stride, next * stride)
			var block: PackedVector2Array = pack.call(raw, channels)
			if block.size() != next - offset:
				return PackedVector2Array()
			vectors.append_array(block)
			offset = next
	else:
		if vectors.resize(period) != OK:
			return PackedVector2Array()
		for i in range(period):
			var left := float(pcm.decode_s16(i * stride)) / 32768.0
			var right := float(pcm.decode_s16(i * stride + 2)) / 32768.0 if channels == 2 else left
			vectors[i] = Vector2(left, right)
	if vectors.size() != period:
		return PackedVector2Array()
	# A one-sample loop is still a single producer and one bounded upload
	# per callback. Tiling once removes per-wrap and per-sample GDScript
	# work from steady-state (subsequent uploads are just bounded slices).
	if vectors.resize(period + MAX_TRANSFER_FRAMES - 1) != OK:
		return PackedVector2Array()
	for i in range(period, vectors.size()):
		vectors[i] = vectors[i % period]
	return vectors


# Caller has already authenticated one period as the exact immutable
# decoded source's [first, end_exclusive); it may not be a substitute clip.
# Initial/ordinary writer survives refusals. No state changes on a full ring.
func begin_cached_loop_s16le(epoch: int, first: int, pcm: PackedByteArray,
		max_frames := MAX_TRANSFER_FRAMES, pack := Callable()) -> int:
	if state in [State.CLOSED, State.ENDED] or _short_loop_period > 0 \
			or epoch <= generation or first < 0 or first >= end_exclusive \
			or submitted_until != end_exclusive or (loop_first_sample >= 0 and loop_first_sample != first):
		return Submit.STALE
	if state == State.FAILED or _playback == null:
		return Submit.FAILED
	var period := end_exclusive - first
	@warning_ignore("integer_division")
	var frame_cap := mini(MAX_SHORT_LOOP_FRAMES, _capacity / 4)
	if period > frame_cap or pcm.size() > MAX_SHORT_LOOP_RAW_BYTES \
			or pcm.size() != period * channels * 2 or max_frames <= 0 or max_frames > MAX_TRANSFER_FRAMES:
		return Submit.FAILED
	var count := _cached_upload_count(max_frames)
	if count <= 0:
		return Submit.BACK_PRESSURE
	if not can_append_transport(transport_submitted, count):
		_set_failure("PCM cached cycle exceeds the transport cursor limit")
		return Submit.FAILED
	var tiled := _pack_short_period(pcm, period, pack)
	if tiled.size() != period + MAX_TRANSFER_FRAMES - 1:
		return Submit.FAILED
	if not _playback.push_buffer(tiled.slice(0, count)):
		return Submit.BACK_PRESSURE
	# One commit. No native reader/callback can write this epoch once
	# the engine accepted the first cached sample.
	_short_loop_tiled = tiled
	_short_loop_period = period
	loop_first_sample = first
	generation = epoch
	_advance_cached_writer(count)
	_watermarks.observe_fill(buffered_frames())
	return Submit.ACCEPTED


func fill_cached_loop(epoch: int, max_frames := MAX_TRANSFER_FRAMES) -> int:
	if state in [State.CLOSED, State.ENDED] or epoch != generation or _short_loop_period == 0:
		return Submit.STALE
	if state == State.FAILED or _playback == null or max_frames <= 0 or max_frames > MAX_TRANSFER_FRAMES:
		return Submit.FAILED
	var count := _cached_upload_count(max_frames)
	if count <= 0:
		return Submit.BACK_PRESSURE
	if not can_append_transport(transport_submitted, count):
		_set_failure("PCM cached cycle exceeds the transport cursor limit")
		return Submit.FAILED
	var relative := transport_submitted - (end_exclusive - first_sample)
	var offset := relative % _short_loop_period
	if not _playback.push_buffer(_short_loop_tiled.slice(offset, offset + count)):
		return Submit.BACK_PRESSURE
	_advance_cached_writer(count)
	_watermarks.observe_fill(buffered_frames())
	return Submit.ACCEPTED


func _cached_upload_count(max_frames: int) -> int:
	var available := _playback.get_frames_available()
	var buffered := _capacity - available
	if not _watermarks.refill_open(buffered):
		return 0
	return mini(max_frames, mini(available, _watermarks.high - buffered))


func _advance_cached_writer(count: int) -> void:
	transport_submitted += count
	var relative := transport_submitted - (end_exclusive - first_sample)
	# At a packet ending exactly on a seam, the next writer iteration
	# doesn't yet own any real buffered audio.
	@warning_ignore("integer_division")
	queued_loop_index = 1 + (relative - 1) / _short_loop_period
	var offset := relative % _short_loop_period
	submitted_until = end_exclusive if offset == 0 else loop_first_sample + offset


func buffered_frames() -> int:
	return maxi(0, _capacity - _playback.get_frames_available()) if _playback != null else 0


func accounted_ring_bytes() -> int:
	# Charge a wide Vector2 representation and two simultaneously live
	# packed upload blocks. The physical mixer/device owns other buffers.
	return _capacity * 16 + 2 * MAX_TRANSFER_FRAMES * (16 + channels * 2) + _short_loop_tiled.size() * 16


func _ready_to_run() -> bool:
	var needed := end_exclusive - consumed_until
	# A starvation precisely at the old exclusive boundary must be able
	# to resume as soon as the next exact interval is buffered.
	if loop_first_sample >= 0 and needed <= 0:
		needed = end_exclusive - loop_first_sample
	var sufficient := _watermarks.low if _short_loop_period > 0 else mini(_watermarks.low, needed)
	return sufficient > 0 and buffered_frames() >= sufficient


func start_or_resume() -> bool:
	if state not in [State.PRIMING, State.STARVED, State.PAUSED] or not _ready_to_run():
		return false
	if not _begun:
		_player.stream = _stream
		_player.play()
		if _player.get_stream_playback() != _playback:
			_set_failure("AudioStreamPlayer rejected the primed generator playback")
			return false
		_begun = true
	# Audio callbacks already pending at pause may have finalized skip
	# counters. Those belong to the previous starvation observation.
	_seen_skips = maxi(_seen_skips, _playback.get_skips())
	_player.stream_paused = false
	state = State.PLAYING
	return true


func update() -> void:
	if not _begun or state != State.PLAYING:
		return
	var previous := transport_consumed
	transport_consumed = maxi(previous, clampi(transport_submitted - buffered_frames(), 0, transport_submitted))
	_update_authored_cursor()
	var current_skips := _playback.get_skips()
	if current_skips > _seen_skips and (loop_first_sample >= 0 or consumed_until < end_exclusive):
		underruns += current_skips - _seen_skips
		_seen_skips = current_skips
		_watermarks.note_starvation()
		state = State.STARVED
		_player.stream_paused = true
		return
	_seen_skips = maxi(_seen_skips, current_skips)
	_watermarks.observe_dequeued(transport_consumed - previous)
	if loop_first_sample < 0 and consumed_until == end_exclusive:
		state = State.ENDED
		_player.stop()


func _update_authored_cursor() -> void:
	var first_length := end_exclusive - first_sample
	if loop_first_sample < 0 or transport_consumed < first_length:
		audible_loop_index = 0
		consumed_until = first_sample + transport_consumed
		return
	var span_length := end_exclusive - loop_first_sample
	var relative := transport_consumed - first_length
	@warning_ignore("integer_division")
	var next_iteration := 1 + relative / span_length
	var offset := relative % span_length
	# At a seam, distinguish "the next sample is really queued" from
	# "the clock would wrap into an empty ring". No synthetic audible epoch.
	if offset == 0 and transport_consumed == transport_submitted:
		audible_loop_index = next_iteration - 1
		consumed_until = end_exclusive
	else:
		audible_loop_index = next_iteration
		consumed_until = loop_first_sample + offset


func pause() -> void:
	if state == State.PLAYING:
		update()
		if state == State.PLAYING:
			_player.stream_paused = true
			state = State.PAUSED


func close() -> void:
	if _player != null and _player.stream == _stream:
		_player.stop()
		_player.stream = null
	_player = null
	_playback = null
	_stream = null
	_capacity = 0
	_watermarks = RefillWatermarks.new()
	_short_loop_tiled = PackedVector2Array()
	_short_loop_period = 0
	_begun = false
	state = State.CLOSED


func _set_failure(message: String) -> void:
	failure = message
	if _player != null and _player.stream == _stream:
		_player.stop()
	state = State.FAILED
