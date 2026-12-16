extends RefCounted

## A static plan, never a VM tick, input authorization or observation.
const Inventory = preload("res://tools/sr_runtime_observer/sr01_checkpoint_inventory.gd")
const A01_SEED_WAIT := 1162
const MAX_EDGES := 32
const MAX_OPS := 512
const MAX_ROW_CELLS := 26
const GRAMMAR := [0x01, 0x40, 0x41, 0x42, 0x49]


static func _frontier_scope(op: int) -> String:
	if op in [0x5F, 0x60, 0x65, 0x66, 0x67, 0x68, 0x84, 0x85]:
		return "actor_bank"
	if op in [0x43, 0x44, 0x46]:
		return "message_panel_owner"
	if op == 0x47:
		return "message_layout"
	if op == 0x45:
		return "text_cadence"
	if Inventory.OBS.has(op):
		var kind: String = Inventory.OBS[op][1]
		if kind in ["audio", "timer", "stage", "media", "choice", "scene", "rhythm", "input"]:
			return kind
		if kind == "visual":
			return "screen_state"
	if op in [0x03, 0x04, 0x05, 0x06, 0x07, 0x0F, 0x2A, 0x2B]:
		return "control_flow"
	return "unmodeled"


static func _result(seed: int, edges: Array, last: int, blocked_pc: int, reason: String,
		scope: String = "none") -> Dictionary:
	return {"evidence": "AUTHORED_ORDINARY_WINDOW_PLAN_ONLY", "coverage": "UNKNOWN",
		"coverage_credit": "NONE", "seed_wait_pc": seed, "edges": edges, "last_wait_pc": last,
		"frontier": {"status": "unresolved", "pc": blocked_pc, "reason": reason, "scope": scope},
		"last_wait_click": "NOT_AUTHORIZED"}


## Strict held-room ordinary-window batch shape. No room/panel premise follows
## just from the bytecode. In a future live verifier, original and port must
## each establish this independently from their owned typed and optical state.
static func plan(vm: SR01ScriptVM, seed: int, edge_budget: int = MAX_EDGES, op_budget: int = MAX_OPS) -> Dictionary:
	var edges: Array = []
	if vm == null or vm.script_id != 1:
		return _result(seed, edges, seed, seed, "invalid_script")
	var anchor := seed - 2
	var bounds := Inventory._bounds(vm, anchor)
	if not bounds.has(anchor) or bounds[anchor] != seed or vm.code.decode_u16(anchor) != 0x49:
		return _result(seed, edges, seed, seed, "invalid_wait_anchor")
	var text_units: PackedInt32Array = vm._image()["text_units"]
	if text_units.size() != vm.strings.size():
		return _result(seed, edges, seed, seed, "invalid_text_metadata")
	var pc := seed
	var last := seed
	var phase := 0
	var operand := 0
	var fragments: Array = []
	var typewriter_cells := 0
	var calendar_units := 0
	for i in range(clampi(op_budget, 0, MAX_OPS)):
		if edges.size() >= clampi(edge_budget, 0, MAX_EDGES):
			return _result(seed, edges, last, pc, "edge_budget")
		if not bounds.has(pc):
			return _result(seed, edges, last, pc, "instruction_boundary")
		var op := vm.code.decode_u16(pc)
		var next: int = bounds[pc]
		if op not in GRAMMAR:
			var scope := _frontier_scope(op)
			var reason := "unmodeled_instruction" if scope in ["control_flow", "unmodeled"] else "separate_owned_operation"
			return _result(seed, edges, last, pc, reason, scope)

		if phase == 0 and op == 0x42:
			phase = 1
		elif (phase == 1 or phase == 4) and op == 0x01:
			operand = vm.code.decode_s32(pc + 2)
			phase += 1
		elif (phase == 2 or phase == 5) and op == 0x40:
			if operand <= 0 or operand >= vm.strings.size():
				return _result(seed, edges, last, pc, "unbound_text_operand")
			var line := vm.strings[operand]
			if line.is_empty() or line.length() > MAX_ROW_CELLS:
				return _result(seed, edges, last, pc, "unsupported_text_cells")
			for j in range(line.length()):
				var cp := line.unicode_at(j)
				# Audible/reveal markup, variable formatting, half-width
				# shaping, and replacement characters require other logic.
				if cp < 0x81 or cp == 0xfffd or (cp >= 0xff61 and cp <= 0xff9f) \
						or (cp >= 0xf8f0 and cp <= 0xf8f3) or not UrgalCp932Decoder.has_double_byte_glyph(cp):
					return _result(seed, edges, last, pc, "unsupported_text_cells")
			var instant := line.unicode_at(0) == 0x3010 # CP932 8179 / 427549.
			var n: int = text_units[operand]
			if n != (0 if instant else line.length()):
				return _result(seed, edges, last, pc, "invalid_text_metadata")
			fragments.append({"mode": "instant_prefix" if instant else "typewriter",
				"full_width_cells": line.length()})
			typewriter_cells += 0 if instant else line.length()
			calendar_units += n
			operand = 0
			phase += 1
		elif phase == 3 and op == 0x41:
			phase = 4
		elif (phase == 3 or phase == 6) and op == 0x49:
			edges.append({"from_wait_pc": last, "wait_opcode_pc": pc, "next_wait_pc": next,
				"grammar": "clear_one_row_wait" if phase == 3 else "clear_two_rows_wait",
				"fragments": fragments.duplicate(), "typewriter_cells": typewriter_cells,
				"authored_calendar_units": calendar_units, "reached": "UNKNOWN"})
			last = next
			phase = 0
			fragments.clear()
			typewriter_cells = 0
			calendar_units = 0
		else:
			return _result(seed, edges, last, pc, "unsupported_command_order", "text_layout")
		pc = next
	return _result(seed, edges, last, pc, "instruction_budget")


static func _ordinary_seed_speed(vm: SR01ScriptVM, seed: int) -> int:
	# For the pinned first function only: this earlier authored prefix has
	# no branch/call/scene handoff. Recover the last literal normal-mode and
	# speed settings rather than making any live timing assumption.
	var bounds := Inventory._bounds(vm, seed - 2)
	var pc: int = vm.functions[0].entry_pc
	var previous := -1
	var speed := -1
	var mode := -1
	for i in range(Inventory.MAX_STEPS):
		if pc == seed:
			return speed if mode == 0 else -1
		if pc > seed or not bounds.has(pc):
			break
		var op := vm.code.decode_u16(pc)
		if op == 0x45 or op == 0x46:
			if previous < 0 or vm.code.decode_u16(previous) != 0x01 or bounds[previous] != pc:
				break
			var literal := vm.code.decode_s32(previous + 2)
			if op == 0x45:
				if literal <= 0 or literal > 3000:
					break
				speed = literal
			else:
				if literal not in [0, 1]:
					break
				mode = literal
		elif op not in [0x01, 0x10, 0x23, 0x4A, 0x49]:
			if not Inventory.OBS.has(op) or Inventory.OBS[op][1] not in ["visual", "stage", "timer", "audio"]:
				break
		previous = pc
		pc = bounds[pc]
	return -1


static func pinned_a01_plan(vm: SR01ScriptVM, archive_verified: bool) -> Dictionary:
	const SEED := A01_SEED_WAIT
	# The offline caller marks this only after both pins on the same input
	# and resolving its A01 scene to a decoded script 1. No secret-derived
	# script digest is needed or forwarded by the plan.
	if not archive_verified or vm == null or vm.script_id != 1 \
			or vm.authored_image_sha.size() != 32 or vm.functions.is_empty():
		return _result(SEED, [], SEED, SEED, "authored_archive_unverified")
	var speed := _ordinary_seed_speed(vm, SEED)
	if speed < 1:
		return _result(SEED, [], SEED, SEED, "source_profile_unresolved")
	var result := plan(vm, SEED)
	result["provenance"] = "PINNED_SR01_A01"
	@warning_ignore("integer_division")
	var interval := 30000 / speed
	for edge in result.edges:
		edge["authored_logical_reveal_units_max"] = interval * int(edge.typewriter_cells)
		edge["authored_calendar_ms"] = interval * int(edge.authored_calendar_units)
	return result


static func public_summary(batch: Dictionary) -> Dictionary:
	# Don't forward arrays, process state, paths, fingerprints, operand values
	# or detailed per-row timing. The only canonical boundary here is actor
	# bank clear; everything else stays unresolved in this export shape.
	var edges: Variant = batch.get("edges")
	var frontier: Variant = batch.get("frontier")
	var admitted: bool = batch.get("provenance") == "PINNED_SR01_A01" and edges is Array and edges.size() <= MAX_EDGES
	var actor_boundary: bool = admitted and frontier is Dictionary and \
		frontier.get("scope") == "actor_bank" and frontier.get("reason") == "separate_owned_operation"
	return {"stage": "a01_ordinary_actor_batch", "planned_edges": edges.size() if admitted else 0,
		"frontier": "SEPARATE_ACTOR_BANK" if actor_boundary else "UNRESOLVED",
		"coverage": "UNKNOWN", "coverage_credit": "NONE"}
