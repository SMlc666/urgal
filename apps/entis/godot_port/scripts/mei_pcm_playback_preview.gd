# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## Explicitly opted-in engine playback of the standalone PCM decoder. This
## controller never changes the default WAV MovieSprite path.

const Sink = preload("res://scripts/mei_pcm_generator.gd")

# Utility for an admitted immutable reader's already decoded PCM16 mixer
# packets. Outer runtime binds this object to source/owner and verifies the
# owner at publication. It does not own another reader or change playback.
class ShortPeriod extends RefCounted:
	var first := 0
	var end := 0
	var next_sample := 0
	var channels := 0
	var pcm := PackedByteArray()

	func configure(begin: int, ending: int, channels_count: int, ring_capacity: int) -> bool:
		@warning_ignore("integer_division")
		var cap := mini(Sink.MAX_SHORT_LOOP_FRAMES, ring_capacity / 4)
		if begin < 0 or ending <= begin or ending - begin > cap or channels_count not in [1, 2]:
			return false
		if (ending - begin) * channels_count * 2 > Sink.MAX_SHORT_LOOP_RAW_BYTES:
			return false
		first = begin
		end = ending
		next_sample = begin
		channels = channels_count
		pcm = PackedByteArray()
		return true

	func accept_source_block(source_first: int, samples: PackedByteArray) -> bool:
		if channels not in [1, 2] or source_first < 0:
			return false
		var stride := channels * 2
		if samples.is_empty() or samples.size() % stride != 0:
			return false
		@warning_ignore("integer_division")
		var frames := samples.size() / stride
		if frames > Sink.MAX_TRANSFER_FRAMES or not Sink.can_append_transport(source_first, frames):
			return false
		var begin := maxi(first, source_first)
		var ending := mini(end, source_first + frames)
		if begin >= ending:
			return true # Normal block wholly before/after the allowed window.
		if begin != next_sample:
			return false # Hole, repeated delivery, or retired source packet.
		var allowance := (ending - begin) * stride
		var bytes := samples.slice((begin - source_first) * stride, (ending - source_first) * stride)
		var before := pcm.size()
		if bytes.size() != allowance or before + allowance > Sink.MAX_SHORT_LOOP_RAW_BYTES:
			return false
		pcm.append_array(bytes)
		if pcm.size() != before + allowance:
			pcm.resize(before)
			return false
		next_sample = ending
		return true

	func is_complete() -> bool:
		return channels in [1, 2] and next_sample == end and pcm.size() == (end - first) * channels * 2

enum Phase { CLOSED, OPENING, BUFFERING, PLAYING, SUSPENDED, STARVED, ENDED, FAILED }
var phase := Phase.CLOSED
var fault := ""
var rate := 0
var channels := 0
var frames := 0
var epoch := 0
var committed_epoch := 0
var delivered_pcm_bytes := 0
var decoder_reserved_bytes := 0
var autoplay_when_ready := true
var sink := Sink.new()
var _reader: Object
var _retired_reader: Object
var _player: AudioStreamPlayer
var _request := 0
var _read_target := -1
var _open_first_sample := 0
var _open_end_sample := -1
var _packet: Dictionary = {}
var _suspended := false
var _authorized_initializers := false
var _on_pcm: Callable


func open_loose_file(player: AudioStreamPlayer, filename: String, qualified_initializers := false) -> bool:
	if phase != Phase.CLOSED or _retired_reader != null or player == null:
		return false
	if filename.begins_with("res://"):
		fault = "Project virtual media requires the engine FileAccess/WAV path."
		return false
	var ordinary := ProjectSettings.globalize_path(filename)
	if not ordinary.is_absolute_path() or ordinary.contains("://"):
		fault = "Use the legacy FileAccess/WAV path for virtual media."
		return false
	var directory := DirAccess.open(ordinary.get_base_dir())
	if directory == null or not directory.file_exists(ordinary.get_file()):
		fault = "Use the legacy FileAccess/WAV path for packed media."
		return false
	if not ClassDB.class_exists("YzkMeiPcmReader"):
		fault = "The experimental native PCM reader is unavailable."
		return false
	_reader = ClassDB.instantiate("YzkMeiPcmReader")
	if _reader == null:
		fault = "The experimental native PCM reader could not be allocated."
		return false
	_request = int(_reader.call("queue_open", ordinary))
	if _request <= 0:
		_set_failure("Could not queue the native audio file.")
		return false
	_begin_opening(player, qualified_initializers)
	return true


func open_prepared(player: AudioStreamPlayer, native: Dictionary, qualified_initializers := false,
		first_sample := 0, end_sample := -1) -> bool:
	if phase != Phase.CLOSED or _retired_reader != null or player == null or not native.get("ok", false):
		return false
	if first_sample < 0 or (end_sample != -1 and end_sample < first_sample):
		return false
	_reader = native["reader"]
	_request = int(native["request"])
	if _reader == null or _request <= 0:
		return false
	_begin_opening(player, qualified_initializers)
	_open_first_sample = first_sample
	_open_end_sample = end_sample
	return true


func _begin_opening(player: AudioStreamPlayer, qualified_initializers: bool) -> void:
	_player = player
	_authorized_initializers = qualified_initializers
	_open_first_sample = 0
	_open_end_sample = -1
	_suspended = false
	delivered_pcm_bytes = 0
	decoder_reserved_bytes = 0
	phase = Phase.OPENING


func can_commit_prepared() -> bool:
	return phase in [Phase.BUFFERING, Phase.STARVED] and sink._ready_to_run()


func commit_prepared() -> bool:
	if phase not in [Phase.BUFFERING, Phase.STARVED] or not sink.start_or_resume():
		return false
	committed_epoch = epoch
	phase = Phase.PLAYING
	return true


func request_seek(target: int, end_sample := -1) -> bool:
	var end := frames if end_sample < 0 else end_sample
	if _reader == null or not phase in [Phase.BUFFERING, Phase.PLAYING, Phase.STARVED, Phase.ENDED] or target < 0 or target > end or end > frames:
		return false
	_reader.call("cancel")
	_request = 0
	_packet = {}
	return _prepare_epoch(target, end)


func _prepare_epoch(target: int, end: int) -> bool:
	epoch += 1
	# Read once per PCM epoch, not on the engine tick. Start safely when
	# the driver advertises a large buffer, without bending source time.
	var latency := AudioServer.get_output_latency()
	var latency_ms := ceili(clampf(latency, 0.0, 0.5) * 1000.0) if is_finite(latency) else 0
	if not sink.configure(_player, epoch, rate, channels, target, end, Sink.DEFAULT_RING_SECONDS, latency_ms):
		_set_failure(sink.failure)
		return false
	if target == end:
		committed_epoch = epoch
		phase = Phase.ENDED
		_read_target = -1
		return true
	_read_target = target
	phase = Phase.BUFFERING
	return true


# The caller binds 'window' to the live prepared source and command
# generation before this point. No new source reader after first commit.
func begin_exact_cached_loop(window: ShortPeriod, next_epoch: int) -> int:
	if window == null or not window.is_complete() or window.channels != channels or window.end != sink.end_exclusive:
		return Sink.Submit.STALE
	if _suspended or _reader == null or _retired_reader != null or _request != 0 or not _packet.is_empty():
		return Sink.Submit.STALE
	if phase not in [Phase.BUFFERING, Phase.PLAYING, Phase.STARVED]:
		return Sink.Submit.STALE
	var result := sink.begin_cached_loop_s16le(next_epoch, window.first, window.pcm,
		Sink.MAX_TRANSFER_FRAMES, Callable(_reader, "pack_pcm16_stereo"))
	if result == Sink.Submit.ACCEPTED:
		epoch = next_epoch
		if phase == Phase.PLAYING:
			committed_epoch = epoch
		# Release native leases on ordinary retirement; leave AudioStream
		# playback and already queued device/mixer samples alone.
		_reader.call("cancel")
		_retired_reader = _reader
		_reader = null
		_read_target = -1
	return result


func _tick_exact_cached_loop(allow_refill: bool) -> void:
	sink.update()
	if sink.state == Sink.State.FAILED:
		_set_failure(sink.failure)
		return
	if sink.state == Sink.State.STARVED:
		phase = Phase.STARVED
	if not allow_refill:
		return
	# Cache replay creates no new source packets or callback/producer work
	# per period. Limit main-thread upload even when mixer wakes late.
	for _upload in range(4):
		var result := sink.fill_cached_loop(epoch)
		if result == Sink.Submit.BACK_PRESSURE:
			break
		if result != Sink.Submit.ACCEPTED:
			_set_failure("Cached PCM writer lost its live epoch or sink")
			return
	if autoplay_when_ready:
		commit_prepared()


func tick(allow_refill: bool = true) -> void:
	if _retired_reader != null and _retired_reader.call("is_idle"):
		_retired_reader = null
	if _reader == null and _retired_reader == null:
		decoder_reserved_bytes = 0
	if _suspended or phase in [Phase.CLOSED, Phase.FAILED, Phase.ENDED]:
		return
	if sink._short_loop_period > 0:
		_tick_exact_cached_loop(allow_refill)
		return
	if _reader == null:
		return
	if phase == Phase.OPENING:
		var opened: Dictionary = _reader.call("poll", _request)
		if opened["status"] == "pending":
			return
		if opened["status"] != "opened":
			_set_failure(str(opened.get("error", "native open failed")))
			return
		_request = 0
		rate = int(opened["sample_rate"])
		channels = int(opened["channels"])
		frames = int(opened["frames"])
		decoder_reserved_bytes = int(opened["reserved_bytes"])
		var end := frames if _open_end_sample < 0 else _open_end_sample
		if _open_first_sample > end or end > frames:
			_set_failure("PCM interval is outside the validated source timeline.")
			return
		if not _prepare_epoch(_open_first_sample, end):
			return

	sink.update()
	match sink.state:
		Sink.State.ENDED:
			phase = Phase.ENDED
			return
		Sink.State.STARVED:
			phase = Phase.STARVED
		Sink.State.FAILED:
			_set_failure(sink.failure)
			return
	if not allow_refill:
		return
	if _request > 0:
		var result: Dictionary = _reader.call("poll", _request)
		if result["status"] != "pending":
			_request = 0
			var status := str(result["status"])
			if status == "error":
				_set_failure(str(result.get("error", "native PCM failed")))
				return
			if int(result.get("epoch", -1)) != epoch:
				return # Late data never enters this epoch's engine ring.
			if status != "seek_progress":
				_read_target = -1 # A real result means the worker installed this source cursor.
			match status:
				"samples":
					_packet = result
				"end":
					if sink.submitted_until != sink.end_exclusive:
						_set_failure("PCM source ended before its declared sample count")
						return
				"progress", "seek_progress":
					pass
				_:
					_set_failure("Native PCM stopped unexpectedly: " + status)
					return
	if not _packet.is_empty():
		var raw: PackedByteArray = _packet["pcm"]
		var first := int(_packet["first_frame"])
		# A loop's exclusive authored boundary can land inside a codec
		# block. Clip only this bounded packet, after exact decode.
		var cap := maxi(0, sink.end_exclusive - first) * channels * 2
		if raw.size() > cap:
			raw = raw.slice(0, cap)
		match sink.submit_s16le(epoch, first, raw, Callable(_reader, "pack_pcm16_stereo")):
			Sink.Submit.ACCEPTED:
				delivered_pcm_bytes += raw.size()
				if _on_pcm.is_valid():
					_on_pcm.call(epoch, first, raw)
				_packet = {}
			Sink.Submit.BACK_PRESSURE:
				pass
			_:
				_set_failure(sink.failure)
				return
	if autoplay_when_ready:
		commit_prepared()
	if _request == 0 and _packet.is_empty() and sink.submitted_until < sink.end_exclusive:
		# Leave backpressure visible. A second block never waits out of sight
		# while the first one is outstanding in the bridge or engine ring.
		_request = int(_reader.call("queue_read", epoch, _read_target, _authorized_initializers, Sink.MAX_TRANSFER_FRAMES))
		if _request < 0:
			_set_failure("Native PCM does not accept this request")
			return


func pause_application() -> void:
	if _suspended:
		return
	_suspended = true
	sink.pause()


func resume_application() -> void:
	if not _suspended:
		return
	_suspended = false
	if sink.state == Sink.State.PAUSED:
		phase = Phase.BUFFERING


func media_seconds() -> float:
	return float(sink.consumed_until) / float(rate) if rate > 0 else 0.0


# Switch transport ownership after the retained successor packet sequence
# has successfully entered this exact live sink. No play()/mixer reset.
func adopt_cyclic_sink_from(previous: RefCounted) -> bool:
	if previous == null or previous.sink == sink or previous.sink.generation != epoch:
		return false
	if previous.sink.state not in [Sink.State.PLAYING, Sink.State.STARVED]:
		return false
	var detached := sink
	sink = previous.sink
	previous.sink = Sink.new()
	detached.close()
	committed_epoch = epoch
	phase = Phase.PLAYING if sink.state == Sink.State.PLAYING else Phase.STARVED
	return true


func close() -> void:
	sink.close()
	_packet = {}
	_request = 0
	if _reader != null:
		_reader.call("cancel")
		if not _reader.call("is_idle"):
			_retired_reader = _reader
	_reader = null
	_player = null
	phase = Phase.CLOSED


func retirement_pending() -> bool:
	return _retired_reader != null


func finish_retirement() -> void:
	# The native destructor joins its last cancelable chunk; only use when
	# a synchronous ABI operation must fall back, or at terminal teardown.
	_retired_reader = null


func _set_failure(reason: String) -> void:
	close()
	phase = Phase.FAILED
	fault = reason
