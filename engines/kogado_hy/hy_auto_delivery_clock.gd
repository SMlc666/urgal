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
