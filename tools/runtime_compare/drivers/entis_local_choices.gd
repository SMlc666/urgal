extends RefCounted
## An Entis-local lease over exact, witnessed authored option rows.
const Witness := preload("res://tools/runtime_compare/drivers/entis_choice_ordinal_witness.gd")
const SLOTS := "0123456789abcdef"
const MAX_MENUS := 16
var witness := Witness.new()
var _namespace := Crypto.new().generate_random_bytes(12).hex_encode()
var _menus: Array[int] = []


func project(frame: int) -> Dictionary:
	var binding := witness._snapshot()
	if binding.is_empty() or binding.frame != frame or binding.count > SLOTS.length() or _namespace.length() != 24:
		return {}
	var index := _menus.find(frame)
	if index < 0:
		if _menus.size() >= MAX_MENUS:
			return {}
		index = _menus.size()
		_menus.append(frame)
	var actions := PackedStringArray()
	for slot: int in binding.targets:
		actions.append("select_%d" % slot)
	actions.sort()
	return {"site": "ec_%s_%02d" % [_namespace, index + 1], "actions": actions, "binding": binding}


func press(snapshot: Dictionary, ordinal: int, viewport: Viewport) -> bool:
	if not snapshot.targets.has(ordinal) or witness._snapshot() != snapshot:
		return false
	var target: Dictionary = snapshot.targets[ordinal]
	var move := InputEventMouseMotion.new()
	move.position = target.point
	viewport.push_input(move, true)
	var control := viewport.gui_get_hovered_control()
	if not is_instance_valid(control) or control.get_instance_id() != target.control or witness._snapshot() != snapshot:
		return false
	var fresh := witness.observe()
	if witness.arm(fresh.get("ticket"), ordinal) != target:
		return false
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = target.point
		event.pressed = down
		viewport.push_input(event, true)
	return witness.mark_queued()
