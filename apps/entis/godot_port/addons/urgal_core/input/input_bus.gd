class_name UrgalInputBus
extends RefCounted

signal action_triggered(action_name: String, pressed: bool, timestamp_usec: int)
signal rhythm_lane_triggered(lane_index: int, pressed: bool, timestamp_usec: int)

const DEFAULT_RHYTHM_KEYS: Array[int] = [KEY_S, KEY_D, KEY_F, KEY_SPACE, KEY_J, KEY_K, KEY_L]

var rhythm_key_map: Array[int] = DEFAULT_RHYTHM_KEYS.duplicate()
var _pressed_actions: Dictionary = {}

func dispatch_event(event: InputEvent) -> Dictionary:
	var now_usec := Time.get_ticks_usec()
	var result := {"type": "none", "action": "", "lane": -1, "pressed": false, "timestamp_usec": now_usec}
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.echo:
			return result
		var lane := rhythm_key_map.find(ke.keycode)
		if lane != -1:
			result["type"] = "rhythm"
			result["lane"] = lane
			result["pressed"] = ke.pressed
			rhythm_lane_triggered.emit(lane, ke.pressed, now_usec)
			return result
		var act := _map_adv_key(ke.keycode)
		if act != "":
			_pressed_actions[act] = ke.pressed
			result["type"] = "action"
			result["action"] = act
			result["pressed"] = ke.pressed
			action_triggered.emit(act, ke.pressed, now_usec)
			return result
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			result["type"] = "action"
			result["action"] = "advance"
			result["pressed"] = mb.pressed
			action_triggered.emit("advance", mb.pressed, now_usec)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			result["type"] = "action"
			result["action"] = "cancel"
			result["pressed"] = mb.pressed
			action_triggered.emit("cancel", mb.pressed, now_usec)
	return result

func is_action_held(action_name: String) -> bool:
	return bool(_pressed_actions.get(action_name, false))

static func _map_adv_key(keycode: int) -> String:
	match keycode:
		KEY_ENTER, KEY_KP_ENTER, KEY_Z: return "advance"
		KEY_ESCAPE, KEY_X, KEY_BACKSPACE: return "cancel"
		KEY_CTRL: return "skip"
		KEY_A: return "auto_mode"
		KEY_H, KEY_PAGEUP: return "backlog"
		KEY_UP: return "up"
		KEY_DOWN: return "down"
		KEY_LEFT: return "left"
		KEY_RIGHT: return "right"
		_: return ""
