extends RefCounted
## One opt-in contiguous window from an owned Godot stereo software bus.
## At this layer Godot has mixed the sources, but has not applied this bus's
## final gain/mute/send. This is not physical output or input-to-sound timing.
const BOUNDARY := "godot_software_stereo_bus_mix"
const MAX_FRAMES := 48000
const TIMEOUT_MS := 1500

var _capture: AudioEffectCapture
var _bus: StringName
var _slot := -1
var _rate := 0
var _pushed := -1
var _discarded := -1
var _submission_pushed := -1
var _spent := false


func attach(bus: StringName, buffer_seconds := 3.0) -> bool:
	if _capture != null or _spent or not is_finite(buffer_seconds) or buffer_seconds < 0.01 or buffer_seconds > 4.0 \
			or AudioServer.get_speaker_mode() != AudioServer.SPEAKER_MODE_STEREO:
		return false
	var index := AudioServer.get_bus_index(bus)
	if index < 0:
		return false
	_bus = bus
	_slot = AudioServer.get_bus_effect_count(index)
	_rate = roundi(AudioServer.get_mix_rate())
	_capture = AudioEffectCapture.new()
	_capture.buffer_length = buffer_seconds
	AudioServer.add_bus_effect(index, _capture)
	return _available()


func _available() -> bool:
	var index := AudioServer.get_bus_index(_bus)
	return _capture != null and index >= 0 and _slot >= 0 and _slot < AudioServer.get_bus_effect_count(index) \
		and AudioServer.get_bus_effect(index, _slot) == _capture and AudioServer.is_bus_effect_enabled(index, _slot) \
		and not AudioServer.is_bus_bypassing_effects(index) and roundi(AudioServer.get_mix_rate()) == _rate \
		and AudioServer.get_speaker_mode() == AudioServer.SPEAKER_MODE_STEREO


# Use the receiver's actual pre-dispatch acceptance boundary. The caller must
# independently confirm its command and same owner before using these samples.
func mark_receiver() -> bool:
	return _mark_boundary()


# A separate observer may start after the caller independently proves a
# settled owner and transport. This is not a continuation of an earlier PCM prefix.
func mark_settled_owner() -> bool:
	return _mark_boundary()


func _mark_boundary() -> bool:
	if _spent or _pushed >= 0 or not _available():
		return false
	AudioServer.lock()
	_capture.clear_buffer()
	_pushed = _capture.get_pushed_frames()
	_discarded = _capture.get_discarded_frames()
	AudioServer.unlock()
	return true


# The caller has independently verified the actual newly started
# playback since mark_receiver(). A receiver can precede play by several
# mixer blocks; a fixed receiver-prefix alone cannot certify a quiet cue.
# Keep those earlier samples as well as enough contiguous later blocks.
func mark_playback_submission() -> bool:
	if _spent or _pushed < 0 or _submission_pushed >= 0 or not _available():
		return false
	AudioServer.lock()
	var pushed := _capture.get_pushed_frames()
	var valid := _capture.get_discarded_frames() == _discarded and pushed >= _pushed \
		and pushed - _pushed == _capture.get_frames_available()
	if valid:
		_submission_pushed = pushed
	AudioServer.unlock()
	return valid


func read_after_submission(tree: SceneTree, frames: int) -> Dictionary:
	if _spent:
		return _unknown("window_closed")
	if _submission_pushed < 0 or _submission_pushed < _pushed:
		_spent = true
		return _unknown("submission_unverified")
	if frames <= 0 or frames > MAX_FRAMES:
		_spent = true
		return _unknown("window_budget")
	var result := await read(tree, _submission_pushed - _pushed + frames)
	if result.get("status") == "observed":
		result["post_submission_frames"] = frames
	return result


func read(tree: SceneTree, frames: int) -> Dictionary:
	if _spent:
		return _unknown("window_closed")
	_spent = true
	if not _available():
		return _unknown("source_unavailable")
	if _pushed < 0:
		return _unknown("receiver_unverified")
	if frames <= 0 or frames > MAX_FRAMES or frames >= _capture.get_buffer_length_frames():
		return _unknown("window_budget")
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while _available() and _capture.get_discarded_frames() == _discarded \
			and not _capture.can_get_buffer(frames) and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	if not _available():
		return _unknown("source_unavailable")
	# A contiguous prefix, not a batch beside an unreported loss or another
	# reader's clear. Lock only the bounded buffer/counter snapshot.
	AudioServer.lock()
	var dropped := _capture.get_discarded_frames() != _discarded
	var buffered := _capture.get_frames_available()
	var sequential := _capture.get_pushed_frames() - _pushed == buffered
	var samples := _capture.get_buffer(frames) if not dropped and sequential and buffered >= frames else PackedVector2Array()
	AudioServer.unlock()
	if dropped or not sequential:
		return _unknown("capture_gap")
	if samples.size() != frames:
		return _unknown("frames_unavailable")
	var peak := Vector2.ZERO
	for sample in samples:
		if not sample.is_finite():
			return _unknown("nonfinite_samples")
		peak = peak.max(sample.abs())
	return {"status": "observed", "boundary": BOUNDARY, "sample_rate": _rate, "frames": frames, "peak": peak}


func close() -> void:
	_spent = true
	if _capture != null:
		var index := AudioServer.get_bus_index(_bus)
		if index >= 0:
			for slot in range(AudioServer.get_bus_effect_count(index)):
				if AudioServer.get_bus_effect(index, slot) == _capture:
					AudioServer.remove_bus_effect(index, slot)
					break
	_capture = null


func _unknown(reason: String) -> Dictionary:
	return {"status": "incomplete", "boundary": BOUNDARY, "reason": reason}
