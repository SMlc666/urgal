extends RefCounted

## TMusicUnit Free Play phase 1 / phase 5. The engine dispatches three
## logical steps per 100 ms, sometimes batched. Index from elapsed steps,
## never from render count. Only the transport may start/finish a track.
const COUNT := 19
const HOLD := 60
const RAISE_END := HOLD + 22
const LOWER_END := 22
var closing := false
var aborted := false
var steps := 0
var _fraction := 0.0


func lower(cancelled: bool) -> void:
	closing = true
	aborted = cancelled
	steps = 0
	_fraction = 0.0


func advance(delta: float) -> bool:
	_fraction += maxf(delta, 0.0) * 30.0
	var whole := floori(_fraction + 0.0000001)
	_fraction -= whole
	steps = mini(steps + whole, LOWER_END if closing else RAISE_END)
	return steps == (LOWER_END if closing else RAISE_END)


func apply(tree: RefCounted) -> void:
	# The hold->raise transition resets the subcounter *before* its common
	# increment, so the first animated frame processes index 1, not 0.
	var raised := steps - HOLD - 1
	for i in COUNT:
		var frame := 0
		if closing:
			frame = maxi(0, i + 3 - steps)
		elif raised > 0:
			frame = maxi(0, raised + i - (COUNT - 2))
		tree.set_state("Curtain%02d" % i, {"visible": frame <= 2, "frame": mini(frame, 2)})
	var offset_y := -16 * (raised + 1) if raised > 0 else 0
	tree.set_state("TitleP", {"visible": not closing and raised < 16, "offset": Vector2i(0, offset_y)})


func clear(tree: RefCounted) -> void:
	for i in COUNT:
		tree.set_state("Curtain%02d" % i, {"visible": false, "frame": 0})
	tree.set_state("TitleP", {"visible": false, "offset": Vector2i.ZERO})
