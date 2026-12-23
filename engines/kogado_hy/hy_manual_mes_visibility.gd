extends RefCounted
## Native manual MesWin overlay ownership is not a script NovelWin transition.
enum Phase { IDLE, HIDING, HIDDEN, SHOWING }
const STEPS := 5
const TICKS_PER_SECOND := 30.0

var phase := Phase.IDLE
var owner := 0
var concealed := 0
var _fraction := 0.0


func clear() -> void:
	phase = Phase.IDLE
	owner = 0
	concealed = 0
	_fraction = 0.0


func owns(vm_id: int) -> bool:
	return vm_id != 0 and owner == vm_id and phase != Phase.IDLE


# A terminal crop delivery and its later HIDDEN handoff are separate.
# Only the latter may reuse an already-submitted hidden canvas.
func has_hidden_canvas(presented: Dictionary) -> bool:
	return phase == Phase.HIDDEN and concealed == STEPS \
		and presented.get("manual_mes_cut", -1) == STEPS and presented.get("mes_visible", true) == false


func begin_hide(vm_id: int) -> void:
	clear()
	owner = vm_id
	phase = Phase.HIDING


func begin_show(vm_id: int) -> bool:
	if not owns(vm_id) or phase != Phase.HIDDEN:
		return false
	phase = Phase.SHOWING
	_fraction = 0.0
	return true


func step(delta: float) -> bool:
	if phase not in [Phase.HIDING, Phase.SHOWING]:
		return false
	_fraction += delta * TICKS_PER_SECOND
	var elapsed := floori(_fraction + 0.000001)
	if elapsed <= 0:
		return false
	_fraction = maxf(0.0, _fraction - elapsed)
	# 4316B8/431735 decrement once per call. A delayed render must not
	# jump over all remaining visible crop steps. The native zero-count
	# draw and following steady panel/ready handoff are different calls.
	if phase == Phase.HIDING:
		if concealed == STEPS:
			phase = Phase.HIDDEN
		else:
			concealed += 1
	elif concealed == 0:
		clear()
	else:
		concealed -= 1
	return true
