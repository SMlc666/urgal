extends RefCounted

## Offline checkpoint opportunities only: never calls VM.step(), host or input.
const MAX_IMAGE := 4 * 1024 * 1024
const MAX_STEPS := 4096
const MAX_STACK := 256
const MAX_SCENES := 4
const STOP_CODES := {0x06: "relative_call", 0x07: "named_call"}
# Each observation declares the exact operand pop count from SR01ScriptVM.step.
# The result of a later host gate is modeled as unknown, never chosen.
const OBS := {
	0x40: [1, "visual", "text_reveal"], 0x41: [0, "visual", "text_newline"],
	0x42: [0, "visual", "text_clear"], 0x43: [0, "visual", "message_show"],
	0x44: [0, "visual", "message_hide"], 0x45: [1, "visual", "text_speed"],
	0x46: [1, "visual", "novel_mode"], 0x47: [2, "visual", "text_position"],
	0x48: [1, "timer", "authored_wait"], 0x49: [0, "input", "click_wait"],
	0x4B: [1, "audio", "voice_play"], 0x4C: [1, "audio", "voice_volume"],
	0x4D: [2, "audio", "voice_pair"], 0x4E: [2, "audio", "bgm_loop"],
	0x4F: [1, "audio", "bgm_stop"], 0x50: [1, "audio", "bgm_volume"],
	0x51: [2, "audio", "bgm_once"], 0x52: [1, "audio", "bgm_stop"],
	0x53: [1, "audio", "bgm_volume"], 0x54: [1, "audio", "se_play"],
	0x55: [0, "audio", "se_stop"], 0x56: [1, "audio", "se_volume"],
	0x57: [2, "audio", "se_pair"], 0x58: [2, "audio", "env_play"],
	0x59: [1, "audio", "env_stop"], 0x5A: [1, "audio", "env_volume"],
	0x5B: [2, "audio", "env_pair"], 0x5C: [1, "stage", "background_set"],
	0x5D: [0, "stage", "background_black"], 0x5E: [0, "stage", "background_white"],
	0x5F: [2, "stage", "actor_set"], 0x60: [1, "stage", "actor_clear"],
	0x61: [1, "stage", "stage_commit"], 0x62: [2, "stage", "background_commit"],
	0x63: [1, "stage", "black_commit"], 0x64: [1, "stage", "white_commit"],
	0x65: [3, "stage", "actor_set_commit"], 0x66: [2, "stage", "actor_clear_commit"],
	0x67: [0, "stage", "actor_bank_commit"], 0x68: [0, "stage", "actor_bank_clear"],
	0x69: [1, "visual", "rain_level"], 0x6A: [0, "visual", "rain_on"],
	0x6B: [0, "visual", "rain_off"], 0x6C: [1, "visual", "place_label"],
	0x6D: [1, "visual", "date_set"], 0x72: [1, "visual", "time_set"],
	0x76: [1, "visual", "place_set"], 0x78: [4, "choice", "dialogue_choice"],
	0x79: [0, "media", "opening_movie"], 0x7A: [1, "media", "ending"],
	0x7B: [0, "scene", "return_title"], 0x7C: [1, "rhythm", "music_request"],
	0x7D: [0, "choice", "map_disable_all"], 0x7E: [0, "choice", "map_enable_all"],
	0x7F: [2, "choice", "map_set_slot"], 0x80: [0, "choice", "map_choice"],
	0x81: [1, "visual", "date_add"], 0x82: [1, "visual", "time_add"],
	0x83: [1, "audio", "rain_volume"], 0x84: [0, "stage", "actors_shift_right"],
	0x85: [0, "stage", "actors_shift_left"], 0x86: [1, "visual", "screen_fx1_on"],
	0x87: [1, "visual", "screen_fx1_off"], 0x88: [1, "visual", "screen_fx2_on"],
	0x89: [1, "visual", "screen_fx2_off"], 0x8A: [1, "audio", "bgm_loop"],
	0x8B: [0, "audio", "bgm_stop"], 0x8C: [1, "audio", "bgm_once"],
	0x8D: [0, "audio", "bgm_stop"], 0x8E: [1, "audio", "env_play"],
	0x8F: [0, "audio", "env_stop"], 0x90: [1, "audio", "bgm_unlock"],
	0x91: [1, "visual", "weather_set"], 0x93: [1, "visual", "weather_tier"],
	0x95: [1, "visual", "weather_add"], 0x96: [1, "visual", "weather_subtract"],
	0x97: [1, "visual", "weather_raise"], 0x98: [1, "visual", "weather_lower"],
}
const DROP := {0x02: 1, 0x20: 2, 0x22: 2, 0x24: 2, 0x25: 1, 0x26: 1, 0x28: 2, 0x4A: 1}
const OPAQUE_GET := {0x21: 1, 0x23: 1, 0x27: 1, 0x6E: 0, 0x6F: 0, 0x70: 0,
	0x71: 0, 0x73: 0, 0x74: 0, 0x75: 0, 0x77: 0, 0x92: 0, 0x94: 0}


const VISUAL_BUCKET := {
	"text_reveal": "glyph_reveal_request",
	"text_newline": "text_layout_mutation", "text_clear": "text_layout_mutation",
	"text_position": "text_layout_mutation",
	"message_show": "message_panel_request", "message_hide": "message_panel_request",
	"novel_mode": "message_panel_request", "text_speed": "text_cadence_request",
	"date_set": "calendar_clock_request", "date_add": "calendar_clock_request",
	"time_set": "calendar_clock_request", "time_add": "calendar_clock_request",
	"place_set": "place_hud_request", "place_label": "place_hud_request",
	"rain_level": "weather_visual_request", "rain_on": "weather_visual_request",
	"rain_off": "weather_visual_request", "weather_set": "weather_visual_request",
	"weather_tier": "weather_visual_request", "weather_add": "weather_visual_request",
	"weather_subtract": "weather_visual_request", "weather_raise": "weather_visual_request",
	"weather_lower": "weather_visual_request",
	"screen_fx1_on": "screen_effect_request", "screen_fx1_off": "screen_effect_request",
	"screen_fx2_on": "screen_effect_request", "screen_fx2_off": "screen_effect_request",
}
const AUDIO_LAYER := {
	"voice_play": "voice", "voice_volume": "voice", "voice_pair": "voice",
	"bgm_loop": "bgm", "bgm_once": "bgm", "bgm_stop": "bgm",
	"bgm_volume": "bgm", "bgm_unlock": "bgm",
	"se_play": "se", "se_stop": "se", "se_volume": "se", "se_pair": "se",
	"env_play": "env", "env_stop": "env", "env_volume": "env", "env_pair": "env",
	"rain_volume": "rain",
}
const KINDS := ["visual", "stage", "timer", "input", "audio", "choice", "media", "rhythm", "scene"]
const RAIN_STAGE_DETAILS := ["stage_commit", "background_commit", "black_commit", "white_commit",
	"actor_set_commit", "actor_clear_commit"]
const RAIN_WEATHER_DETAILS := ["weather_set", "weather_tier", "weather_add", "weather_subtract",
	"weather_raise", "weather_lower"]


static func _increment(counts: Dictionary, key: String) -> void:
	counts[key] = int(counts.get(key, 0)) + 1


## A derived context is only a known path (or unresolved selector) toward
## _update_rain_audio; it is never an explicit audio row or observed signal.
static func _rain_context(op: int, operand: Variant) -> String:
	if op >= 0x61 and op <= 0x64:
		return "stage_commit"
	if op in [0x65, 0x66] and (operand == null or operand != 2):
		return "stage_commit"
	if op in [0x91, 0x95, 0x96] or (op == 0x93 and (operand == null or (operand >= 0 and operand < 4))) \
			or (op in [0x97, 0x98] and (operand == null or operand >= 0)):
		return "weather_update"
	return ""


## All public aggregate keys come from fixed enums, including on unknown rows.
static func summarize(rows: Array) -> Dictionary:
	var by_kind := {}
	var visual := {}
	var audio := {}
	var contexts := {}
	for row in rows:
		var kind := ""
		if row is Dictionary and row.get("kind") is String:
			kind = row["kind"]
		var classified := kind if kind in KINDS else "unclassified"
		_increment(by_kind, classified)
		if kind == "visual":
			_increment(visual, VISUAL_BUCKET.get(row.get("detail"), "unclassified"))
		elif kind == "audio":
			_increment(audio, AUDIO_LAYER.get(row.get("detail"), "unclassified"))
		if not row is Dictionary:
			continue
		var cause: Variant = row.get("conditional_rain_context")
		if (cause == "stage_commit" and kind == "stage" and row.get("detail") in RAIN_STAGE_DETAILS) \
				or (cause == "weather_update" and kind == "visual" and row.get("detail") in RAIN_WEATHER_DETAILS):
			_increment(contexts, cause)
	return {"coverage": "UNKNOWN", "coverage_credit": "NONE", "total_opportunities": rows.size(),
		"opportunities_by_kind": by_kind, "visual_by_bucket": visual, "explicit_audio_by_layer": audio,
		"conditional_rain_context_by_cause": contexts}


# Validate intervals before delegating text/function decoding to production.
# Does not assert all authored control-flow targets are good.
static func decode(raw: PackedByteArray, expected_id: int) -> SR01ScriptVM:
	if raw.size() < 52 or raw.size() > MAX_IMAGE or raw.slice(0, 4).get_string_from_ascii() != "SR01":
		return null
	var off := raw.decode_u32(28)
	var size := raw.decode_u32(32)
	var count := raw.decode_u32(36)
	var stroff := raw.decode_u32(40)
	var strsize := raw.decode_u32(44)
	var strings := raw.decode_u32(48)
	if raw.decode_u32(8) != expected_id or off < 52 or off + size > raw.size() \
			or count < 1 or count > 512 or stroff + strsize > raw.size() or strings > 65536 \
			or (strsize > 0 and stroff < off + size):
		return null
	var p := off
	for i in range(count):
		if p + 12 > off + size:
			return null
		var total := raw.decode_u32(p)
		var n := raw.decode_u16(p + 4)
		var length := raw.decode_u32(p + 8)
		if n < 1 or total < 12 + n + length or length < 2 or p + total > off + size:
			return null
		for j in range(p + 12 + n + length, p + total):
			if raw[j] != 0:
				return null
		p += total
	if p != off + size:
		return null
	p = stroff
	for i in range(strings):
		if p + 2 > stroff + strsize:
			return null
		var n := raw.decode_u16(p)
		if n < 2 or p + n > stroff + strsize:
			return null
		p += n
	if p != stroff + strsize:
		return null
	var vm := SR01ScriptVM.new()
	return vm if vm.load_script(raw) and vm.functions.size() == count and vm.strings.size() == strings + 1 else null


static func _bounds(vm: SR01ScriptVM, pc: int) -> Dictionary:
	for f in vm.functions:
		var limit := mini(int(f.end_pc), int(f.entry_pc) + int(f.code_len))
		if pc < int(f.entry_pc) or pc >= limit:
			continue
		var boundaries := {}
		var p: int = f.entry_pc
		while p + 2 <= limit:
			var op := vm.code.decode_u16(p)
			var next := p + (6 if op in SR01ScriptVM.IMM32_OPCODES else 2)
			if next > limit:
				return {}
			boundaries[p] = next
			p = next
		return boundaries if p == limit and boundaries.has(pc) else {}
	return {}


static func _safe_op(op: int, a: Variant, b: Variant) -> Variant:
	if a == null or b == null:
		return null
	match op:
		0x18: return int(a < b)
		0x19: return int(a <= b)
		0x1A: return int(a > b)
		0x1B: return int(a >= b)
		0x1C: return int(a == b)
		0x1D: return int(a != b)
		0x1E: return int(a != 0 and b != 0)
		0x1F: return int(a != 0 or b != 0)
	# Leave arithmetic unknown rather than assume native overflow/division semantics.
	return null


static func _result(rows: Array, vm: SR01ScriptVM, pc: int, reason: String, terminal := false) -> Dictionary:
	return {"coverage": "UNKNOWN", "coverage_credit": "NONE", "evidence": "OFFLINE_OPPORTUNITIES_ONLY",
		"opportunities": rows,
		"frontier": {"script": vm.script_id, "pc": pc, "reason": reason,
			"status": "terminal" if terminal else "unresolved"}}


## load_next(alias) is an offline resolver returning {vm, pc} from the exact
## archive Scene index or {}. It will never run as result of a dynamic string.
static func walk(vm: SR01ScriptVM, start_pc: int, load_next: Callable = Callable(), budget: int = MAX_STEPS) -> Dictionary:
	var stack: Array = []
	var rows: Array = []
	var seen := {}
	var pc := start_pc
	var ret: Variant = null
	var bounds := _bounds(vm, pc)
	var scenes := 1
	var gate_ordinal := 0
	for i in range(clampi(budget, 0, MAX_STEPS)):
		if not bounds.has(pc):
			return _result(rows, vm, pc, "not_an_instruction_boundary")
		var key := Vector2i(vm.script_id, pc)
		if seen.has(key):
			return _result(rows, vm, pc, "revisited_pc")
		seen[key] = true
		var op := vm.code.decode_u16(pc)
		var next: int = bounds[pc]
		var row := {"script": vm.script_id, "pc": pc, "after_pc": next, "opcode": op,
			"prior_static_gates": gate_ordinal}
		if op in STOP_CODES:
			return _result(rows, vm, pc, STOP_CODES[op])
		if op in [0x0E, 0x0F]:
			return _result(rows, vm, pc, "return_or_halt", true)
		if op in [0x03, 0x04, 0x05]:
			var target := pc + vm.code.decode_s32(pc + 2)
			if not bounds.has(target):
				return _result(rows, vm, pc, "invalid_branch_target")
			if op == 0x03:
				next = target
			else:
				if stack.is_empty() or stack.back() == null:
					return _result(rows, vm, pc, "unknown_branch_value")
				var tested: int = stack.pop_back()
				if (op == 0x04 and tested == 0) or (op == 0x05 and tested != 0):
					next = target
		elif op == 0x01:
			stack.append(vm.code.decode_s32(pc + 2))
		elif op in OBS:
			var spec: Array = OBS[op]
			var n: int = spec[0]
			if stack.size() < n:
				return _result(rows, vm, pc, "operand_underflow")
			row["kind"] = spec[1]
			row["detail"] = spec[2]
			# No dialogue, choice labels, string indices or generic immediates.
			# Publish operands only for these reviewed semantic fields.
			if op == 0x48 and stack.back() is int:
				row["millis_operand"] = stack.back()
			elif op in [0x61, 0x62, 0x63, 0x64, 0x65, 0x66] and stack.back() is int:
				row["transition_operand"] = stack.back()
			if op in [0x4B, 0x4E, 0x51, 0x54, 0x58, 0x7C, 0x8A, 0x8C, 0x8E] and stack[stack.size() - n] is int:
				row["resource_operand"] = stack[stack.size() - n]
			var operand: Variant = stack.back() if n > 0 else null
			var rain := _rain_context(op, operand)
			if not rain.is_empty():
				row["conditional_rain_context"] = rain
			rows.append(row)
			stack.resize(stack.size() - n)
			if op in [0x78, 0x7C, 0x80]:
				stack.append(null) # Opaque possible later host result, no choice/action.
			if op in [0x40, 0x43, 0x44, 0x46, 0x48, 0x49, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x78, 0x7C, 0x80]:
				gate_ordinal += 1
			if op in [0x79, 0x7A]:
				return _result(rows, vm, pc, "media_continuation")
			if op == 0x7B:
				return _result(rows, vm, pc, "return_title", true)
		elif op == 0x30:
			row["kind"] = "scene"
			row["detail"] = "scene_request"
			rows.append(row)
			if stack.is_empty() or not stack.back() is int:
				return _result(rows, vm, pc, "unknown_scene")
			var index: int = stack.back()
			if index <= 0 or index >= vm.strings.size() or not load_next.is_valid() or scenes >= MAX_SCENES:
				return _result(rows, vm, pc, "scene_resolution_boundary")
			var alias: String = vm.strings[index]
			if alias.is_empty() or alias.contains("$"):
				return _result(rows, vm, pc, "dynamic_scene")
			var dest: Dictionary = load_next.call(alias)
			if not (dest.get("vm") is SR01ScriptVM and dest.get("pc") is int):
				return _result(rows, vm, pc, "scene_not_in_index")
			var next_vm: SR01ScriptVM = dest.vm
			var next_bounds := _bounds(next_vm, dest.pc)
			if next_bounds.is_empty():
				return _result(rows, vm, pc, "scene_target_not_instruction")
			vm = next_vm
			bounds = next_bounds
			pc = dest.pc
			stack.clear()
			ret = null
			gate_ordinal += 1
			scenes += 1
			continue
		elif op in DROP or op in OPAQUE_GET:
			var n: int = DROP.get(op, OPAQUE_GET.get(op, 0))
			if stack.size() < n:
				return _result(rows, vm, pc, "operand_underflow")
			stack.resize(stack.size() - n)
			if op in OPAQUE_GET:
				stack.append(null)
		elif op == 0x2A or op == 0x10 or op == 0x29:
			if stack.is_empty():
				return _result(rows, vm, pc, "operand_underflow")
			if op == 0x2A:
				ret = stack.pop_back()
			elif op == 0x10 and stack.back() != null:
				stack[stack.size() - 1] = int(stack.back() == 0)
		elif op == 0x2B:
			stack.append(ret)
		elif op >= 0x13 and op <= 0x1F:
			if stack.size() < 2:
				return _result(rows, vm, pc, "operand_underflow")
			var b: Variant = stack.pop_back()
			var a: Variant = stack.pop_back()
			stack.append(_safe_op(op, a, b))
		elif op in [0x08, 0x09, 0x0A, 0x0B]:
			var n: int = stack.size()
			var need: int = {0x08: 1, 0x09: 2, 0x0A: 2, 0x0B: 3}[op]
			if n < need:
				return _result(rows, vm, pc, "operand_underflow")
			match op:
				0x08: stack.append(stack[n - 1])
				0x0A: stack.append(stack[n - 2])
				0x09, 0x0B:
					var a: Variant = stack.pop_back()
					var b: Variant = stack.pop_back()
					if op == 0x0B:
						var c: Variant = stack.pop_back()
						stack.append(b)
						stack.append(c)
					else:
						stack.append(a)
					stack.append(a if op == 0x0B else b)
		elif op != 0:
			return _result(rows, vm, pc, "unknown_opcode")
		if stack.size() > MAX_STACK:
			return _result(rows, vm, pc, "stack_budget")
		pc = next
	return _result(rows, vm, pc, "instruction_budget")


const ROUTE_MAX_WAITS := 64
const ROUTE_TEXT_OPS := [0x40, 0x41, 0x42, 0x47]


static func _route_report(vm: SR01ScriptVM, start_pc: int, stops: Array, last_wait: int,
		pc: int, reason: String, pending_scopes: Dictionary = {}) -> Dictionary:
	var scopes := pending_scopes.keys()
	scopes.sort()
	return {"script": vm.script_id, "seed_wait_pc": start_pc, "coverage": "UNKNOWN",
		"coverage_credit": "NONE", "evidence": "AUTHORED_ROUTE_SKELETON_ONLY",
		"segments": stops, "frontier": {"status": "unresolved", "pc": pc, "reason": reason,
			"after_wait_pc": last_wait, "pending_operation_kinds": scopes}}


## Derive exact next ordinary click-wait boundaries from a decoded authored
## function. Only straight-line, locally bound operands are supported here;
## neither an operation kind nor a wait cursor is an actuator authorization.
static func route_skeleton(vm: SR01ScriptVM, start_parked_pc: int, budget: int = MAX_STEPS,
		max_waits: int = ROUTE_MAX_WAITS) -> Dictionary:
	var stops: Array = []
	var anchor_op := start_parked_pc - 2
	var bounds := _bounds(vm, anchor_op)
	if not bounds.has(anchor_op) or bounds[anchor_op] != start_parked_pc \
			or vm.code.decode_u16(anchor_op) != 0x49:
		return _route_report(vm, start_parked_pc, stops, start_parked_pc, start_parked_pc, "invalid_wait_anchor")
	var pc := start_parked_pc
	var last_wait := start_parked_pc
	var scopes := {}
	var stack: Array[int] = []
	var text_commands := 0
	var layout_commands := 0
	var draw_ops := 0
	for i in range(clampi(budget, 0, MAX_STEPS)):
		if stops.size() >= clampi(max_waits, 0, ROUTE_MAX_WAITS):
			return _route_report(vm, start_parked_pc, stops, last_wait, pc, "wait_budget", scopes)
		if not bounds.has(pc):
			return _route_report(vm, start_parked_pc, stops, last_wait, pc, "instruction_boundary", scopes)
		var op := vm.code.decode_u16(pc)
		var next: int = bounds[pc]
		if op == 0x00:
			pass
		elif op == 0x01:
			stack.append(vm.code.decode_s32(pc + 2))
			if stack.size() > MAX_STACK:
				return _route_report(vm, start_parked_pc, stops, last_wait, pc, "stack_budget", scopes)
		elif op == 0x49:
			if not stack.is_empty() or (text_commands == 0 and scopes.is_empty()):
				return _route_report(vm, start_parked_pc, stops, last_wait, pc, "unsafe_wait_shape", scopes)
			var ordered_scopes := scopes.keys()
			ordered_scopes.sort()
			stops.append({"from_parked_pc": last_wait, "wait_opcode_pc": pc, "next_parked_pc": next,
				"kind": "text_only" if scopes.is_empty() else "separate_owned_gate",
				"operation_kinds": ordered_scopes, "text_commands": text_commands,
				"layout_commands": layout_commands, "stage_commands": draw_ops,
				"reached": "UNKNOWN"})
			last_wait = next
			scopes.clear()
			text_commands = 0
			layout_commands = 0
			draw_ops = 0
		elif op in OBS and OBS[op][1] not in ["media", "choice", "scene", "rhythm", "input"]:
			var count: int = OBS[op][0]
			if stack.size() < count:
				return _route_report(vm, start_parked_pc, stops, last_wait, pc, "unbound_operand", scopes)
			if op == 0x40:
				if stack.back() <= 0 or stack.back() >= vm.strings.size():
					return _route_report(vm, start_parked_pc, stops, last_wait, pc, "unbound_text", scopes)
				text_commands += 1
			elif op in ROUTE_TEXT_OPS:
				layout_commands += 1
			else:
				var kind: String = OBS[op][1]
				var detail: String = OBS[op][2]
				if kind == "audio":
					scopes["audio_" + String(AUDIO_LAYER.get(detail, "unknown"))] = true
				elif kind == "visual":
					scopes[String(VISUAL_BUCKET.get(detail, "visual_unknown"))] = true
				else:
					scopes[kind] = true
					if kind == "stage":
						draw_ops += 1
				if not _rain_context(op, stack.back() if count > 0 else null).is_empty():
					scopes["conditional_rain_context"] = true
			stack.resize(stack.size() - count)
		else:
			# Do not finish a media/choice/scene segment, infer an action
			# after it or follow unrelated stack/control instructions.
			var reason := "media_not_entered" if op in [0x79, 0x7A] else "unsafe_unmodeled_instruction"
			return _route_report(vm, start_parked_pc, stops, last_wait, pc, reason, scopes)
		pc = next
	return _route_report(vm, start_parked_pc, stops, last_wait, pc, "instruction_budget", scopes)
