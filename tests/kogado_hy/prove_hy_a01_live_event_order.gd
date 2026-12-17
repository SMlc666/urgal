extends SceneTree

## Asset-free order parser. No event is delivered to a scene or display.
const Producer := preload("res://tests/kogado_hy/prove_hy_a01_first_live_graphical.gd")
const FiveProducer := preload("res://tests/kogado_hy/prove_hy_a01_five_live_graphical.gd")


func _initialize() -> void:
	var down := InputEventMouseButton.new()
	down.position = Vector2(Producer.TARGET)
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	var up := down.duplicate() as InputEventMouseButton
	up.pressed = false
	var wrong := down.duplicate() as InputEventMouseButton
	wrong.position += Vector2.ONE
	var double := down.duplicate() as InputEventMouseButton
	double.double_click = true
	var move := InputEventMouseMotion.new()
	move.position = down.position
	var ok := FiveProducer.EDGES == 5 and Producer.event_kind(down,false,0) == -1 and Producer.event_kind(up,true,0) == -1 \
		and Producer.event_kind(wrong,true,0) == -1 and Producer.event_kind(double,true,0) == -1 \
		and Producer.event_kind(down,true,0) == 1 and Producer.event_kind(down,true,1) == -1 \
		and Producer.event_kind(up,true,1) == 2 and Producer.event_kind(down,true,2) == -1 \
		and Producer.event_kind(up,true,2) == -1 and Producer.event_kind(move,true,1) == 0
	print("PORT_A01_LIVE_EVENT_ORDER="+("PASS" if ok else "NOT_RUN"))
	quit(0 if ok else 1)
