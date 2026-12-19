class_name UrgalSiglusInputBridge
extends RefCounted

## Bridges Godot InputEventKey / InputEventMouseButton / InputEventMouseMotion
## and UrgalInputBus into UrgalCoreHost.push_input_event(...).

const UrgalInputBusScript = preload("res://addons/urgal_core/input/input_bus.gd")

const EVENT_TYPE_POINTER_MOVE: int = 0
const EVENT_TYPE_POINTER_DOWN: int = 1
const EVENT_TYPE_POINTER_UP: int = 2
const EVENT_TYPE_POINTER_WHEEL: int = 3
const EVENT_TYPE_KEY_DOWN: int = 4
const EVENT_TYPE_KEY_UP: int = 5

var input_bus: UrgalInputBus = null
var logical_width: float = 640.0
var logical_height: float = 480.0
var viewport_width: float = 640.0
var viewport_height: float = 480.0
var _dispatched_count: int = 0


func _init() -> void:
	input_bus = UrgalInputBusScript.new()


func configure_viewport(p_logical_w: float, p_logical_h: float, p_viewport_w: float, p_viewport_h: float) -> void:
	logical_width = maxf(1.0, p_logical_w)
	logical_height = maxf(1.0, p_logical_h)
	viewport_width = maxf(1.0, p_viewport_w)
	viewport_height = maxf(1.0, p_viewport_h)


func get_dispatched_count() -> int:
	return _dispatched_count


func map_to_logical(pos: Vector2) -> Vector2:
	return Vector2(
		clampf(pos.x * (logical_width / viewport_width), 0.0, logical_width),
		clampf(pos.y * (logical_height / viewport_height), 0.0, logical_height)
	)


func forward_event(event: InputEvent, core_host: Object) -> Dictionary:
	var bus_res: Dictionary = input_bus.dispatch_event(event)
	if core_host == null or not core_host.has_method("push_input_event"):
		return {
			"ok": false,
			"forwarded": false,
			"bus": bus_res,
			"error": "core_host missing push_input_event",
		}

	var forwarded: bool = false
	var ev_type: int = -1
	var lx: float = 0.0
	var ly: float = 0.0
	var code: int = 0

	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.echo:
			return {"ok": true, "forwarded": false, "bus": bus_res}
		ev_type = EVENT_TYPE_KEY_DOWN if ke.pressed else EVENT_TYPE_KEY_UP
		code = int(ke.keycode)
		forwarded = true
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var lp: Vector2 = map_to_logical(mm.position)
		ev_type = EVENT_TYPE_POINTER_MOVE
		lx = lp.x
		ly = lp.y
		code = 0
		forwarded = true
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var lp: Vector2 = map_to_logical(mb.position)
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			ev_type = EVENT_TYPE_POINTER_WHEEL
			lx = 0.0
			ly = 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
			code = 0
		else:
			ev_type = EVENT_TYPE_POINTER_DOWN if mb.pressed else EVENT_TYPE_POINTER_UP
			lx = lp.x
			ly = lp.y
			code = int(mb.button_index)
		forwarded = true

	if forwarded:
		var ok: bool = bool(core_host.call("push_input_event", ev_type, lx, ly, code))
		if not ok:
			return {"ok": false, "forwarded": false, "bus": bus_res, "error": "push_input_event returned false"}
		_dispatched_count += 1

	return {
		"ok": true,
		"forwarded": forwarded,
		"event_type": ev_type,
		"logical_pos": Vector2(lx, ly),
		"code": code,
		"bus": bus_res,
	}
