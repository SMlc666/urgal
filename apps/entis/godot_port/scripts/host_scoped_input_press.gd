extends RefCounted
## The queued input edge carries a weak frame/device lease and a receipt serial.
## The host owns admission, command-scope clearing, and scheduler wakeups.

var serial := 0
var _owner := -1
var _frame: WeakRef
var _filter: WeakRef
var _index := -1


func arm(window_id: int, frame: RefCounted, index: int, filter: RefCounted) -> void:
	_owner = window_id
	_frame = weakref(frame)
	_filter = weakref(filter) if filter != null else null
	_index = index
	serial += 1


func pending() -> bool:
	return _frame != null


func owns(window_id: int, frame: RefCounted) -> bool:
	return (frame != null and _frame != null and _owner == window_id
		and _frame.get_ref() == frame and (_filter == null or _filter.get_ref() != null))


func clear() -> void:
	_owner = -1
	_frame = null
	_filter = null
	_index = -1


# A persistent object is not a persistent authored mapping/device lease.
func clear_for_filter(filter: RefCounted) -> void:
	if filter != null and _filter != null and _filter.get_ref() == filter:
		clear()


func peek_exact(window_id: int, frame: RefCounted, index: int, filter: RefCounted) -> int:
	if filter == null or _filter == null or not owns(window_id, frame):
		return 0
	return serial if _index == index and _filter.get_ref() == filter else 0


func take(window_id: int, frame: RefCounted, index: int, filter: RefCounted) -> int:
	if _frame == null:
		return 0
	var expected: Variant = _frame.get_ref()
	if expected == null:
		clear()
		return 0
	if window_id != _owner or expected != frame or index != _index:
		return 0
	if _filter != null and _filter.get_ref() != filter:
		return 0
	clear()
	return serial
