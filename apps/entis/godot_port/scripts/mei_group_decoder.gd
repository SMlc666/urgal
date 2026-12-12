extends RefCounted
## Resumable I/P + B display group. Nothing is published to the caller before
## the entire group is valid. The preceding and following reference buffers
## remain unchanged across ticks; B frames never become decoder references.

const ERROR := -1
const END_OF_STREAM := 0
const READY := 1
const PENDING := 2


class TickBudget extends RefCounted:
	var _decodes_left: int
	var _scans_left: int
	var _deadline_usec: int
	var _did_work := false

	func _init(max_decodes: int, max_scans: int, max_usec: int) -> void:
		_decodes_left = max_decodes
		_scans_left = max_scans
		_deadline_usec = Time.get_ticks_usec() + max_usec

	func take_scan() -> bool:
		if _scans_left <= 0 or _expired():
			return false
		_scans_left -= 1
		_did_work = true
		return true

	func take_decode() -> bool:
		if _decodes_left <= 0 or _expired():
			return false
		_decodes_left -= 1
		_did_work = true
		return true

	func _expired() -> bool:
		# A native decode call is not preemptible. Refuse to start the next
		# unit after the deadline, but always permit at least one unit per tick.
		return _did_work and Time.get_ticks_usec() >= _deadline_usec


var previous_index: int
var next_anchor_index := -1
var next_reference_rgba := PackedByteArray()
var frames: Array[Dictionary] = []
var error := ""

var _previous_reference_rgba: PackedByteArray
var _max_queue_bytes: int
var _scan_index: int
var _next_b_index: int
var _status := PENDING
var _reference_ready := false
var _next_rgba := PackedByteArray()
var next_reference_reservation: RefCounted
var _previous_reservation: RefCounted
var _width := 0
var _height := 0


func _init(anchor_index: int, anchor_rgba: PackedByteArray, max_queue_bytes: int, previous_reservation: RefCounted = null) -> void:
	previous_index = anchor_index
	_previous_reference_rgba = anchor_rgba
	_previous_reservation = previous_reservation
	_max_queue_bytes = max_queue_bytes
	_scan_index = anchor_index + 1
	_next_b_index = anchor_index + 1


func step(codec: Object, movie_bytes: PackedByteArray, frame_index: Array, decode_flags: int, budget: TickBudget = null) -> int:
	if _status != PENDING:
		return _status
	if codec == null or frame_index.is_empty():
		return _fail("decoder or frame index is unavailable")

	if next_anchor_index < 0:
		while _scan_index < frame_index.size():
			if budget != null and not budget.take_scan():
				return PENDING
			if str(frame_index[_scan_index].get("picture_type", "")) != "B":
				next_anchor_index = _scan_index
				break
			_scan_index += 1
		if next_anchor_index < 0:
			if _scan_index > previous_index + 1:
				return _fail("orphan B-frames without a following reference frame")
			_status = END_OF_STREAM
			return _status

	if not _reference_ready:
		if budget != null and not budget.take_decode():
			return PENDING
		var kind := str(frame_index[next_anchor_index].get("picture_type", ""))
		var result: Variant
		if kind == "I":
			result = codec.call("decode_mei_i_frame", movie_bytes, next_anchor_index, decode_flags)
		elif kind == "P":
			result = codec.call("decode_mei_p_frame", movie_bytes, next_anchor_index, _previous_reference_rgba, decode_flags)
		else:
			return _fail("unsupported reference frame type '%s' at %d" % [kind, next_anchor_index])
		if not result is Dictionary or not result.get("ok", false):
			return _fail("reference frame %d failed: %s" % [next_anchor_index, result.get("error", "invalid result") if result is Dictionary else "invalid result"])
		_width = int(result.get("width", 0))
		_height = int(result.get("height", 0))
		if not is_valid_frame_result(result, _width, _height, true):
			return _fail("reference frame %d failed: %s" % [next_anchor_index, result.get("error", "invalid pixel data")])
		var frame_buffer_bytes := _width * _height * 4 * (next_anchor_index - previous_index)
		if frame_buffer_bytes > _max_queue_bytes:
			return _fail("reference group would exceed the %d MiB frame queue budget" % (_max_queue_bytes / (1024 * 1024)))
		_next_rgba = result["rgba"]
		next_reference_reservation = result.get("media_reservation")
		next_reference_rgba = result.get("reference_rgba", _next_rgba)
		if next_reference_rgba.is_empty():
			next_reference_rgba = _next_rgba
		_reference_ready = true

	while _next_b_index < next_anchor_index:
		if budget != null and not budget.take_decode():
			return PENDING
		var result: Variant = codec.call("decode_mei_b_frame", movie_bytes, _next_b_index, _previous_reference_rgba, next_reference_rgba, decode_flags)
		if not is_valid_frame_result(result, _width, _height):
			return _fail("B-frame %d failed: %s" % [_next_b_index, result.get("error", "invalid pixel data") if result is Dictionary else "invalid result"])
		frames.append(_frame(result["rgba"], _next_b_index, result.get("media_reservation")))
		_next_b_index += 1
	frames.append(_frame(_next_rgba, next_anchor_index, next_reference_reservation))
	_status = READY
	return _status


static func is_valid_frame_result(result: Variant, width: int, height: int, require_reference: bool = false) -> bool:
	if not result is Dictionary or not result.get("ok", false) or width <= 0 or height <= 0:
		return false
	var rgba: Variant = result.get("rgba", PackedByteArray())
	if not rgba is PackedByteArray or rgba.size() != width * height * 4:
		return false
	if require_reference:
		var reference_rgba: Variant = result.get("reference_rgba", rgba)
		if not reference_rgba is PackedByteArray or (not reference_rgba.is_empty() and reference_rgba.size() != width * height * 4):
			return false
	return true


func _frame(rgba: PackedByteArray, index: int, reservation: RefCounted) -> Dictionary:
	return {"rgba": rgba, "width": _width, "height": _height, "index": index, "media_reservation": reservation}


func _fail(message: String) -> int:
	error = message
	frames.clear()
	next_reference_rgba = PackedByteArray()
	_next_rgba = PackedByteArray()
	next_reference_reservation = null
	_status = ERROR
	return _status
