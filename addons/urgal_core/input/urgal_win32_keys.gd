extends RefCounted
## Shared standard Win32 VK / Godot key conversion. No layout-dependent
## OEM, side-specific, or keypad separator inference. See Microsoft Win32
## Virtual-Key Codes and Godot's global Key enumeration.
const FIXED_KEYS := {
	0x08: KEY_BACKSPACE, 0x09: KEY_TAB, 0x0C: KEY_CLEAR, 0x0D: KEY_ENTER,
	0x10: KEY_SHIFT, 0x11: KEY_CTRL, 0x12: KEY_ALT, 0x13: KEY_PAUSE,
	0x14: KEY_CAPSLOCK, 0x1B: KEY_ESCAPE, 0x20: KEY_SPACE,
	0x21: KEY_PAGEUP, 0x22: KEY_PAGEDOWN, 0x23: KEY_END, 0x24: KEY_HOME,
	0x25: KEY_LEFT, 0x26: KEY_UP, 0x27: KEY_RIGHT, 0x28: KEY_DOWN,
	0x2C: KEY_PRINT, 0x2D: KEY_INSERT, 0x2E: KEY_DELETE, 0x2F: KEY_HELP,
	0x5D: KEY_MENU, 0x6A: KEY_KP_MULTIPLY, 0x6B: KEY_KP_ADD,
	0x6D: KEY_KP_SUBTRACT, 0x6E: KEY_KP_PERIOD, 0x6F: KEY_KP_DIVIDE,
	0x90: KEY_NUMLOCK, 0x91: KEY_SCROLLLOCK,
}


static func godot_keys(vk: int) -> PackedInt32Array:
	if vk == 0x0D:
		# Windows uses a single VK_RETURN. Godot exposes two actual
		# physical sources; the caller keeps their individual held state.
		return PackedInt32Array([KEY_ENTER, KEY_KP_ENTER])
	var key := int(FIXED_KEYS.get(vk, KEY_NONE))
	if (vk >= 0x30 and vk <= 0x39) or (vk >= 0x41 and vk <= 0x5A):
		key = vk
	elif vk >= 0x60 and vk <= 0x69:
		key = KEY_KP_0 + vk - 0x60
	elif vk >= 0x70 and vk <= 0x87:
		key = KEY_F1 + vk - 0x70
	return PackedInt32Array([key]) if key != KEY_NONE else PackedInt32Array()


static func native_key(key: int) -> int:
	if (key >= KEY_0 and key <= KEY_9) or (key >= KEY_A and key <= KEY_Z):
		return key
	if key >= KEY_KP_0 and key <= KEY_KP_9:
		return 0x60 + key - KEY_KP_0
	if key >= KEY_F1 and key <= KEY_F24:
		return 0x70 + key - KEY_F1
	if key == KEY_KP_ENTER:
		return 0x0D
	# Preserve existing hosted native-bridge Meta output for compatibility.
	# It does not authorize inferring either specific Win key on input.
	if key == KEY_META:
		return 0x5B
	for vk: int in FIXED_KEYS:
		if FIXED_KEYS[vk] == key:
			return vk
	return 0
