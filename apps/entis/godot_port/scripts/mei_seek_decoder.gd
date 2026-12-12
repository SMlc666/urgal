extends RefCounted
## A detached seek. Explicit SeekFrame drives it synchronously; automatic
## rewind drives it with the playback budget. The caller commits only READY.

const GroupDecoder = preload("res://scripts/mei_group_decoder.gd")

var target_index: int
var anchor_index := -1
var anchor_rgba := PackedByteArray()
var anchor_reservation: RefCounted
var queue: Array[Dictionary] = []
var selected: Dictionary = {}
var error := ""

var _i_scan: int
var _width: int
var _height: int
var _max_queue_bytes: int
var _status := GroupDecoder.PENDING
var _group: GroupDecoder


func _init(target: int, width: int, height: int, max_queue_bytes: int) -> void:
	target_index = target
	_i_scan = target
	_width = width
	_height = height
	_max_queue_bytes = max_queue_bytes


func step(codec: Object, bytes: PackedByteArray, frame_index: Array, decode_flags: int, budget: GroupDecoder.TickBudget = null) -> int:
	if _status != GroupDecoder.PENDING:
		return _status
	if codec == null or target_index < 0 or target_index >= frame_index.size():
		return _fail("invalid seek target or missing decoder")
	if anchor_index < 0:
		while _i_scan >= 0:
			if budget != null and not budget.take_scan():
				return _status
			if str(frame_index[_i_scan].get("picture_type", "")) == "I":
				break
			_i_scan -= 1
		if _i_scan < 0:
			return _fail("no I-frame before seek target")
		if budget != null and not budget.take_decode():
			return _status
		var result: Variant = codec.call("decode_mei_i_frame", bytes, _i_scan, decode_flags)
		if not GroupDecoder.is_valid_frame_result(result, _width, _height, true):
			return _fail("I-frame %d failed: %s" % [_i_scan, result.get("error", "invalid result") if result is Dictionary else "invalid result"])
		anchor_index = _i_scan
		anchor_rgba = result.get("reference_rgba", result["rgba"])
		anchor_reservation = result.get("media_reservation")
		if target_index == anchor_index:
			selected = {"rgba": result["rgba"], "width": _width, "height": _height, "index": target_index, "media_reservation": anchor_reservation}
			_status = GroupDecoder.READY
			return _status

	while anchor_index < target_index:
		if _group == null:
			_group = GroupDecoder.new(anchor_index, anchor_rgba, _max_queue_bytes, anchor_reservation)
		var group_status := _group.step(codec, bytes, frame_index, decode_flags, budget)
		if group_status == GroupDecoder.PENDING:
			return _status
		if group_status != GroupDecoder.READY:
			return _fail("frame %d could not be decoded: %s" % [target_index, _group.error if group_status == GroupDecoder.ERROR else "unexpected end of stream"])
		anchor_index = _group.next_anchor_index
		anchor_rgba = _group.next_reference_rgba
		anchor_reservation = _group.next_reference_reservation
		if anchor_index >= target_index:
			# Groups contain every display index from the previous reference
			# to the new reference, without gaps or a duplicate previous frame.
			var target_offset := target_index - _group.previous_index - 1
			if target_offset < 0 or target_offset >= _group.frames.size():
				return _fail("frame missing from its decoded group")
			selected = _group.frames[target_offset]
			for remaining in range(target_offset + 1, _group.frames.size()):
				queue.append(_group.frames[remaining])
			_group = null
			_status = GroupDecoder.READY
			return _status
		_group = null
	return _fail("seek target was not available")


func _fail(message: String) -> int:
	error = message
	_group = null
	_status = GroupDecoder.ERROR
	return _status
