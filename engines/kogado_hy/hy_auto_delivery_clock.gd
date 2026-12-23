extends RefCounted
## Detect whole physics periods lost to a bounded, consecutive host frame cap.
## This credit belongs only to the selected Auto indicator, never the VM.
const MAX_LOST_USEC := 100000.0

var _stamp := -1
var _process_frame := -1
var _physics_frame := -1
var _physics_hz := 0
var _step_cap := 0
var _vm_id := 0
var click_wait := ClickWait.new()


func invalidate() -> void:
	_stamp = -1


func observe(stamp: int, process_frame: int, physics_frame: int, physics_hz: int,
		step_cap: int, vm_id: int, delta: float) -> float:
	var gap := stamp - _stamp
	var capped := _stamp >= 0 and process_frame == _process_frame + 1 \
		and physics_frame - _physics_frame == step_cap and physics_hz == _physics_hz \
		and step_cap == _step_cap and vm_id == _vm_id
	_stamp = stamp
	_process_frame = process_frame
	_physics_frame = physics_frame
	_physics_hz = physics_hz
	_step_cap = step_cap
	_vm_id = vm_id
	if not capped or physics_hz <= 0 or step_cap <= 0 or delta <= 0.0:
		return 0.0
	var physics_usec := 1000000.0 / physics_hz
	var lost := gap - delta * 1000000.0
	if lost <= physics_usec or lost > MAX_LOST_USEC:
		return 0.0
	return floorf(lost / physics_usec) * physics_usec

# The authored click wait is separate from recovery of the Auto button's
# painted indicator. Only delivered game time reaches this counter.
class ClickWait:
	const TICKS_PER_SECOND := 30.0
	var _ticks := 0.0
	var _low := 0.0

	func seconds() -> float:
		return (_ticks + _low) / TICKS_PER_SECOND

	func set_seconds(value: float) -> void:
		_ticks = 0.0
		_low = 0.0
		if value != 0.0:
			_add(value)

	func advance(delta: float, target_ticks: int) -> bool:
		if delta != 0.0:
			_add(delta)
		return _ticks + _low >= target_ticks

	func _add(seconds_delta: float) -> void:
		# 30 = 32 - 2: retain the low part of the conversion, then
		# compensate the running sum. No arbitrary deadline slack.
		var wide := seconds_delta * 32.0
		var narrow := -seconds_delta * 2.0
		var term := wide + narrow
		var next := _ticks + term
		var sum_low := (_ticks - next) + term if absf(_ticks) >= absf(term) else (term - next) + _ticks
		_low += (narrow - (term - wide)) + sum_low
		_ticks = next
