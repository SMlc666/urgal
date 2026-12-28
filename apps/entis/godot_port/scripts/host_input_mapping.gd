extends RefCounted
## Native XML input/output conversion. No platform events or Host state.

const DIRECTION_INDICES := {"up": 0, "down": 1, "left": 2, "right": 3}
const FIRST_BUTTON_INDEX := 4
const MAX_BUTTON_INDEX := 31


# InputFilter uses one joystick namespace: four directions first, then
# the numbered XML button assignments. XML button:0 is query 4, not Up.
static func output_query_index(output_key: String) -> int:
	if DIRECTION_INDICES.has(output_key):
		return DIRECTION_INDICES[output_key]
	if not output_key.begins_with("button:"):
		return -1
	var suffix := output_key.trim_prefix("button:")
	if not suffix.is_valid_int():
		return -1
	var index := suffix.to_int()
	return index + FIRST_BUTTON_INDEX if index >= 0 and index <= MAX_BUTTON_INDEX else -1

# Native numeric XML keys accept decimal and H/h-suffixed hexadecimal.
# Parse the actual unsigned one-byte VK domain explicitly; malformed or
# overflowing values cannot alias another ordinary key after conversion.
static func _numeric_keyboard_code(text: String) -> int:
	var base := 10
	if text.ends_with("H") or text.ends_with("h"):
		base = 16
		text = text.left(-1)
	if text.is_empty():
		return -1
	var value := 0
	for byte: int in text.to_ascii_buffer():
		var digit := -1
		if byte >= 0x30 and byte <= 0x39:
			digit = byte - 0x30
		elif base == 16 and byte >= 0x41 and byte <= 0x46:
			digit = byte - 0x41 + 10
		elif base == 16 and byte >= 0x61 and byte <= 0x66:
			digit = byte - 0x61 + 10
		if digit < 0 or digit >= base:
			return -1
		value = value * base + digit
		if value > 0xff:
			return -1
	return value

static func _keyboard_virtual_key(virtual_key: int) -> int:
	# Native Win32 VKs are not Godot's special-key enum. Digits and
	# letters share ASCII values; the ordinary named keys must map.
	match virtual_key:
		0x08: return KEY_BACKSPACE
		0x09: return KEY_TAB
		0x0D: return KEY_ENTER
		0x10: return KEY_SHIFT
		0x11: return KEY_CTRL
		0x1B: return KEY_ESCAPE
		0x20: return KEY_SPACE
		0x21: return KEY_PAGEUP
		0x22: return KEY_PAGEDOWN
		0x23: return KEY_END
		0x24: return KEY_HOME
		0x25: return KEY_LEFT
		0x26: return KEY_UP
		0x27: return KEY_RIGHT
		0x28: return KEY_DOWN
		0x2D: return KEY_INSERT
		0x2E: return KEY_DELETE
	if virtual_key >= 0x30 and virtual_key <= 0x39 or virtual_key >= 0x41 and virtual_key <= 0x5A:
		return virtual_key
	if virtual_key >= 0x70 and virtual_key <= 0x7B:
		return KEY_F1 + (virtual_key - 0x70)
	return 0

static func decode_assignment(device: String, key_name: String) -> Dictionary:
	if device == "keyboard":
		var key_code := 0
		match key_name:
			"up": key_code = KEY_UP
			"down": key_code = KEY_DOWN
			"left": key_code = KEY_LEFT
			"right": key_code = KEY_RIGHT
			_:
				if key_name.begins_with("ascii:"):
					var chars := key_name.trim_prefix("ascii:").to_upper()
					if not chars.is_empty():
						key_code = chars.unicode_at(0)
				elif key_name.begins_with("code:"):
					key_code = _keyboard_virtual_key(_numeric_keyboard_code(key_name.trim_prefix("code:")))
		if key_code > 0:
			return {"device": "keyboard", "key": key_code}
	elif device == "mouse":
		if key_name == "up" or key_name == "down":
			# The original XML names the wheel-axis direction (negative
			# delta is "down"). Its own outputs decide the action.
			return {"device": "mouse", "key": MOUSE_BUTTON_WHEEL_DOWN if key_name == "up" else MOUSE_BUTTON_WHEEL_UP}
		if key_name.begins_with("code:"):
			var numeric := key_name.trim_prefix("code:")
			var button_code := 0
			if numeric.to_upper().ends_with("H"):
				var digits := numeric.left(-1)
				if digits.is_valid_hex_number():
					button_code = digits.hex_to_int()
			elif numeric.is_valid_int():
				button_code = numeric.to_int()
			# The original mouse mapping records native codes, not the
			# Godot MouseButton enumeration. A native middle button is 4;
			# wheel pulses are 0x26/0x28 (negative/positive delta).
			var button := 0
			match button_code:
				1: button = MOUSE_BUTTON_LEFT
				2: button = MOUSE_BUTTON_RIGHT
				4: button = MOUSE_BUTTON_MIDDLE
				0x26: button = MOUSE_BUTTON_WHEEL_DOWN
				0x28: button = MOUSE_BUTTON_WHEEL_UP
			if button > 0:
				return {"device": "mouse", "key": button}
	return {}
