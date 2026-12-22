extends "res://tools/runtime_compare/drivers/owned_explorer_wire.gd"
## Argument selection lives in generated fixtures, not the trusted launcher.


static func layout(args: PackedStringArray, allowed := ["0", "1"]) -> int:
	if args.size() != 2 or not is_nonce(args[0]) or args[1] not in allowed:
		return -1
	return int(args[1])
