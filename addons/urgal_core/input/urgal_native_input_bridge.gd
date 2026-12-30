class_name UrgalNativeInputBridge
extends RefCounted

## Raw viewport input for UrgalCoreHost; engine keyboard codes follow the
## Windows VK values consumed by the Windows-native engine cores.
const POINTER_MOVE := 0
const POINTER_BUTTON := 1
const POINTER_WHEEL := 2
const KEY := 3

var logical_width := 640.0
var logical_height := 480.0
var viewport_width := 640.0
var viewport_height := 480.0
var _dispatched_count := 0
var _buttons: Dictionary = {}


func configure_viewport(p_logical_w: float, p_logical_h: float, p_viewport_w: float, p_viewport_h: float) -> void:
	logical_width = maxf(1.0, p_logical_w)
	logical_height = maxf(1.0, p_logical_h)
	viewport_width = maxf(1.0, p_viewport_w)
	viewport_height = maxf(1.0, p_viewport_h)


## Only after the native owner has actually cleared its input records.
func clear_pointer_latches() -> void:
	_buttons.clear()


func get_dispatched_count() -> int:
	return _dispatched_count


func map_to_logical(pos: Vector2) -> Vector2:
	if not Rect2(Vector2.ZERO, Vector2(viewport_width, viewport_height)).has_point(pos):
		return Vector2(-1, -1)
	return Vector2(pos.x * logical_width / viewport_width, pos.y * logical_height / viewport_height)


func _logical(pos: Vector2, screen_to_logical: Callable) -> Vector2:
	return Vector2(screen_to_logical.call(pos)) if screen_to_logical.is_valid() else map_to_logical(pos)


static func _virtual_key(keycode: int) -> int:
	if (keycode >= KEY_0 and keycode <= KEY_9) or (keycode >= KEY_A and keycode <= KEY_Z):
		return keycode
	if keycode >= KEY_F1 and keycode <= KEY_F12:
		return 0x70 + keycode - KEY_F1
	match keycode:
		KEY_ESCAPE: return 0x1B
		KEY_ENTER, KEY_KP_ENTER: return 0x0D
		KEY_SPACE: return 0x20
		KEY_BACKSPACE: return 0x08
		KEY_DELETE: return 0x2E
		KEY_TAB: return 0x09
		KEY_SHIFT: return 0x10
		KEY_CTRL: return 0x11
		KEY_META: return 0x5B
		KEY_ALT: return 0x12
		KEY_HOME: return 0x24
		KEY_END: return 0x23
		KEY_LEFT: return 0x25
		KEY_UP: return 0x26
		KEY_RIGHT: return 0x27
		KEY_DOWN: return 0x28
		KEY_PAGEUP: return 0x21
		KEY_PAGEDOWN: return 0x22
	return 0


# Keep this bridge usable before the editor builds its script-class cache.
# The hosted player supplies its exact letterbox mapping when it has a display.
func forward_event(event: InputEvent, core_host: Object, screen_to_logical: Callable = Callable()) -> Dictionary:
	if core_host == null or not core_host.has_method("push_input_event"):
		return {"ok": false, "forwarded": false, "error": "Core is missing push_input_event"}

	var kind := -1
	var code := 0
	var pressed := 0
	var pos := Vector2.ZERO
	if event is InputEventKey:
		var ke := event as InputEventKey
		code = _virtual_key(ke.keycode)
		if code != 0:
			kind = KEY
			pressed = (2 if ke.echo else 1) if ke.pressed else 0
	elif event is InputEventMouseMotion:
		kind = POINTER_MOVE
		pos = _logical((event as InputEventMouseMotion).position, screen_to_logical)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		pos = _logical(mb.position, screen_to_logical)
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
				if mb.pressed and pos.x >= 0.0:
					kind = POINTER_WHEEL
					var dx := float(int(mb.button_index == MOUSE_BUTTON_WHEEL_RIGHT) - int(mb.button_index == MOUSE_BUTTON_WHEEL_LEFT))
					var dy := float(int(mb.button_index == MOUSE_BUTTON_WHEEL_UP) - int(mb.button_index == MOUSE_BUTTON_WHEEL_DOWN))
					pos = Vector2(dx, dy) * maxf(1.0, mb.factor)
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				code = int(mb.button_index)
				if (mb.pressed and pos.x >= 0.0) or (not mb.pressed and _buttons.has(code)):
					kind = POINTER_BUTTON
					pressed = int(mb.pressed)
	if kind < 0:
		return {"ok": true, "forwarded": false}
	if not bool(core_host.call("push_input_event", kind, code, pos.x, pos.y, pressed)):
		return {"ok": false, "forwarded": false, "error": "Native core rejected input"}
	if kind == POINTER_BUTTON:
		if pressed != 0:
			_buttons[code] = true
		else:
			_buttons.erase(code)
	_dispatched_count += 1
	return {"ok": true, "forwarded": true}
