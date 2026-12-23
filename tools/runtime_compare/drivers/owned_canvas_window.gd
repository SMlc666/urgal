extends RefCounted
## Opt-in recorder for one owned UrgalFramebuffer CPU texture-submit window.
## This is not GPU presentation and does not read back a texture.
##
## The test driver owns the framebuffer and supplies a cheap read-only identity
## function on the borrowed canvas (a uint32 scalar for its declared sample
## scope, or an invalid value for unreadable). Nothing retains the Image.
## Keep boundaries/identity definitions separate per engine/profile.
##
## Attach before the outgoing submit. Anchor a driven window in its verified
## accepted-input callback, or a passive window at its verified first ready
## submission after that action. Finish only with a sequence independently
## bound to the same episode's endpoint. This recorder proves neither
## input acceptance nor scene readiness.

const MAX_FRAMES := 256
const MAX_WINDOW_US := 5_000_000
const MAX_ID := 0xffffffff
const MAX_PHASE_SAMPLES := 48
const MAX_EXTENDED_PHASE_SAMPLES := 96
const MAX_PHASE_CHANNELS := 4
const MAX_ALLOWED_SAMPLE_GAP_US := 1_000_000
const DEFAULT_SAMPLE_GAP_US := 50_000

var _canvas: UrgalFramebuffer
var _identify: Callable
var _read_delivery: Callable
var _frames: Array[Dictionary] = []
var _shape := Vector2i.ZERO
var _format := -1
var _accepted_us := -1
var _max_frames := MAX_FRAMES
var _max_gap_us := DEFAULT_SAMPLE_GAP_US
var _reason := ""
var _closed := false


func attach(canvas: UrgalFramebuffer, identify: Callable, max_frames := MAX_FRAMES,
		max_gap_us := DEFAULT_SAMPLE_GAP_US, read_delivery := Callable()) -> bool:
	if _closed or _canvas != null or not is_instance_valid(canvas) or not canvas.is_inside_tree() \
			or not identify.is_valid() or max_frames < 2 or max_frames > MAX_FRAMES \
			or max_gap_us < 1 or max_gap_us > MAX_ALLOWED_SAMPLE_GAP_US:
		return false
	if canvas.canvas_submitted.connect(_on_submit) != OK:
		return false
	_canvas = canvas
	_identify = identify
	_read_delivery = read_delivery
	_max_frames = max_frames
	_max_gap_us = max_gap_us
	return true


func mark_accepted() -> bool:
	return _mark_anchor(0)


# Optional passive episode on a freshly committed owned WAIT. The caller
# independently verifies its accepted action and stable input owner first.
func mark_settled_anchor(sequence: int) -> bool:
	return sequence > 0 and _mark_anchor(sequence)


func _mark_anchor(sequence: int) -> bool:
	if _closed or not _reason.is_empty():
		return false
	if _accepted_us >= 0:
		_reason = "duplicate_anchor"
		return false
	if not _source_connected():
		_reason = "source_unavailable"
		return false
	var now := Time.get_ticks_usec()
	if _frames.is_empty() or _frames.back().seq != _canvas.perf_submit_sequence \
			or _frames.back().stamp > now:
		_reason = "baseline_missing"
		return false
	if sequence > 0 and sequence != _frames.back().seq:
		_reason = "settled_frame_unverified"
		return false
	if now - _frames.back().stamp > _max_gap_us:
		_reason = "sample_coverage_gap"
		return false
	_accepted_us = now
	return true


func _source_connected() -> bool:
	return is_instance_valid(_canvas) and _canvas.is_inside_tree() and _canvas.canvas_submitted.is_connected(_on_submit)


func _on_submit(seq: int, stamp: int, image: Image) -> void:
	if _closed or not _reason.is_empty():
		return
	var outgoing := _accepted_us < 0
	if outgoing:
		_frames.clear() # Only the latest observed pre-input submission qualifies.
	else:
		var last: Dictionary = _frames.back()
		if seq != last.seq + 1:
			_reason = "producer_sequence_gap"
		elif stamp < _accepted_us or stamp < last.stamp:
			_reason = "clock_unverified"
		elif stamp - last.stamp > _max_gap_us:
			_reason = "sample_coverage_gap"
		elif _frames.size() >= _max_frames or stamp - _accepted_us > MAX_WINDOW_US:
			_reason = "capture_budget"
		if not _reason.is_empty():
			return
	if seq <= 0 or stamp < 0 or image == null or image.is_empty() \
			or image.get_size() != _canvas.logical_size or not _identify.is_valid():
		if not outgoing:
			_reason = "sample_unreadable"
		return
	if not outgoing and (image.get_size() != _shape or image.get_format() != _format):
		_reason = "canvas_changed"
		return
	var value: Variant = _identify.call(image)
	if typeof(value) != TYPE_INT or value < 0 or value > MAX_ID:
		if not outgoing:
			_reason = "sample_unreadable"
		return
	if outgoing:
		_shape = image.get_size()
		_format = image.get_format()
	var frame := {"seq": seq, "stamp": stamp, "identity": value}
	# Optional driver-owned logical coordinate from this actual callback.
	# It is separate from both producer sequence and monotonic wall time.
	if _read_delivery.is_valid():
		frame["delivery"] = _read_delivery.call()
	_frames.append(frame)


func finish_settled(settled_sequence: int) -> Dictionary:
	if _closed:
		return _incomplete("capture_closed")
	if not _reason.is_empty():
		return _close(_incomplete(_reason))
	if not _source_connected():
		return _close(_incomplete("source_unavailable"))
	if _accepted_us < 0:
		return _close(_incomplete("acceptance_unverified"))
	if _frames.size() < 2:
		return _close(_incomplete("no_post_action_sample"))
	var last: Dictionary = _frames.back()
	if settled_sequence != last.seq or settled_sequence != _canvas.perf_submit_sequence:
		return _close(_incomplete("settled_frame_unverified"))
	var now := Time.get_ticks_usec()
	if now < last.stamp:
		return _close(_incomplete("clock_unverified"))
	if now - last.stamp > _max_gap_us:
		return _close(_incomplete("sample_coverage_gap"))
	if now - _accepted_us > MAX_WINDOW_US:
		return _close(_incomplete("capture_budget"))
	var first_seq: int = _frames[0].seq
	var samples: Array[Dictionary] = []
	for i in range(_frames.size()):
		var frame := _frames[i]
		var to_next: Variant = _frames[i + 1].stamp - frame.stamp if i + 1 < _frames.size() else null
		var sample := {"sequence": frame.seq - first_seq, "elapsed_us": frame.stamp - _accepted_us,
			"identity": frame.identity, "to_next_submit_us": to_next}
		if frame.has("delivery"):
			sample["delivery"] = frame.delivery
		samples.append(sample)
	# Time between CPU submits is observable. It is not a display dwell, and
	# a long uncovered interval or unchanged identity alone is not stutter.
	return _close({"status": "observed", "boundary": "cpu_canvas_submit",
		"width": _shape.x, "height": _shape.y, "format": _format, "settled_us": now - _accepted_us,
		"samples": samples})


## Optional, local phase-only projection. The trusted consumer binds the
## profile and phase table to this owned observation before comparing it.
## Keep every actual submit (including repeats); stripping a sample here
## would make downstream completeness indistinguishable from missing motion.
func finish_phases(settled_sequence: int, scope: String, channels: PackedStringArray,
		phase_table: Dictionary, max_phase_samples := MAX_PHASE_SAMPLES, logical := {}) -> Dictionary:
	var window := finish_settled(settled_sequence)
	if window.status != "observed":
		return window
	if not _phase_token(scope) or max_phase_samples < 2 or max_phase_samples > MAX_EXTENDED_PHASE_SAMPLES \
			or window.samples.size() > max_phase_samples \
			or channels.is_empty() or channels.size() > MAX_PHASE_CHANNELS:
		return _incomplete("unverified_phase_scope")
	var seen := {}
	for channel in channels:
		if not _phase_token(channel) or seen.has(channel):
			return _incomplete("unverified_phase_scope")
		seen[channel] = true
	var rows := []
	var deliveries: Array[int] = []
	for sample: Dictionary in window.samples:
		var phases: Variant = phase_table.get(sample.identity)
		if typeof(phases) != TYPE_ARRAY or phases.size() != channels.size():
			return _incomplete("unverified_phase_scope")
		for name: Variant in phases:
			if not _phase_token(name):
				return _incomplete("unverified_phase_scope")
		rows.append([sample.sequence, sample.elapsed_us, sample.to_next_submit_us, phases.duplicate()])
		if not logical.is_empty() and typeof(sample.get("delivery")) == TYPE_INT and sample.delivery >= 0:
			deliveries.append(sample.delivery)
	var result := {"status": "observed", "boundary": "cpu_canvas_submit", "scope": scope,
		"settled_us": window.settled_us, "channels": Array(channels), "samples": rows}
	if not logical.is_empty():
		# Only a trusted fixture supplies its axis, closed delivery count and
		# freshly proven track origins. No ordinal is inferred for a hold.
		result["logical_delivery"] = logical.merged({"ordinals": deliveries}) if deliveries.size() == rows.size() \
			else {"status": "unverified"}
	return result


static func _phase_token(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING or value.length() < 1 or value.length() > 32:
		return false
	var bytes: PackedByteArray = value.to_ascii_buffer()
	for i in bytes.size():
		var c: int = bytes[i]
		if not (c >= 97 and c <= 122 or (i > 0 and (c == 95 or c >= 48 and c <= 57))):
			return false
	return true


func cancel() -> void:
	_close(_incomplete("capture_cancelled"))


func _incomplete(reason: String) -> Dictionary:
	# Never publish a matching prefix of an unverified window as parity.
	return {"status": "incomplete", "boundary": "cpu_canvas_submit", "reason": reason}


func _close(report: Dictionary) -> Dictionary:
	if is_instance_valid(_canvas) and _canvas.canvas_submitted.is_connected(_on_submit):
		_canvas.canvas_submitted.disconnect(_on_submit)
	_frames.clear()
	_identify = Callable()
	_read_delivery = Callable()
	_canvas = null
	_closed = true
	return report
