extends RefCounted

## Godot 4.7's JavaClassWrapper returns JNI jboolean (uint8_t) directly
## through Variant construction, which selects its integer overload.
## Accept exactly the two representations; malformed results must never
## become false (a qualified absence) or true (authority).
static func boolean(value: Variant) -> Variant:
	if value is bool:
		return value
	if value is int and value in [0, 1]:
		return value == 1
	return null
