extends SceneTree

const Inventory = preload("res://tools/sr_runtime_observer/sr01_checkpoint_inventory.gd")
const Batch = preload("res://tools/sr_runtime_observer/sr01_ordinary_wait_batch.gd")
const ENTRY := 16
var _failures := 0


func _op(op: int, imm: int = 0) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(6 if op in SR01ScriptVM.IMM32_OPCODES else 2)
	data.encode_u16(0, op)
	if data.size() == 6:
		data.encode_s32(2, imm)
	return data


func _image(code: PackedByteArray, sid: int, strings: PackedStringArray = PackedStringArray()) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(52 + ENTRY)
	for i in range(4):
		data[i] = "SR01".unicode_at(i)
	data.encode_u32(8, sid)
	data.encode_u32(28, 52)
	data.encode_u32(32, ENTRY + code.size())
	data.encode_u32(36, 1)
	data.encode_u32(40, 52 + ENTRY + code.size())
	data.encode_u32(48, strings.size())
	data.encode_u32(52, ENTRY + code.size())
	data.encode_u16(56, 4)
	data.encode_u32(60, code.size())
	data[64] = 102
	data.append_array(code)
	var sz := data.size()
	for s in strings:
		var c := s.to_ascii_buffer()
		var pos := data.size()
		data.resize(pos + 2)
		data.encode_u16(pos, c.size() + 3)
		data.append_array(c)
		data.append(0)
	data.encode_u32(44, data.size() - sz)
	return data


func _check(ok: bool, label: String) -> void:
	if not ok:
		printerr("SR01_INVENTORY_TEST_FAIL ", label)
		_failures += 1


func _count(values: Dictionary) -> int:
	var total := 0
	for value in values.values():
		total += int(value)
	return total


func _aggregate_control() -> void:
	var rows: Array = [
		{"kind": "visual", "detail": "text_reveal"},
		{"kind": "visual", "detail": "text_clear"},
		{"kind": "visual", "detail": "unknown-visual-DONT_EXPORT"},
		{"kind": "audio", "detail": "env_play"},
		{"kind": "audio", "detail": "unknown-audio-DONT_EXPORT"},
		{"kind": "stage", "detail": "stage_commit", "conditional_rain_context": "stage_commit"},
		{"kind": "visual", "detail": "rain_on", "conditional_rain_context": "weather_update"},
		{"kind": "unknown-kind-DONT_EXPORT", "conditional_rain_context": "ignored-context-DONT_EXPORT"},
		null,
	]
	var counts := Inventory.summarize(rows)
	var kinds: Dictionary = counts.opportunities_by_kind
	var by_visual: Dictionary = counts.visual_by_bucket
	var by_audio: Dictionary = counts.explicit_audio_by_layer
	var context: Dictionary = counts.conditional_rain_context_by_cause
	_check(counts.coverage == "UNKNOWN" and counts.coverage_credit == "NONE"
		and counts.total_opportunities == 9 and _count(kinds) == 9 and kinds.get("unclassified") == 2,
		"aggregate rows conserved, no pass on unknown")
	_check(_count(by_visual) == kinds.get("visual") and by_visual.get("unclassified") == 1
		and by_visual.get("glyph_reveal_request") == 1 and by_visual.get("text_layout_mutation") == 1
		and by_visual.get("weather_visual_request") == 1, "visual bucket conservation")
	_check(_count(by_audio) == kinds.get("audio") and by_audio.get("env") == 1
		and by_audio.get("unclassified") == 1 and context == {"stage_commit": 1}
		and not JSON.stringify(counts).contains("DONT_EXPORT"), "only fixed aggregate keys")

	var curtain := _op(0x01, 8) + _op(0x01, 1)
	var code := curtain + _op(0x01, 2) + _op(0x65) + curtain + _op(0x01, 1) + _op(0x65) \
		+ _op(0x01, 2) + _op(0x76) + _op(0x6A) + _op(0x01, -1) + _op(0x93) \
		+ _op(0x01, 0) + _op(0x93) + _op(0x01, 12) + _op(0x8E) + _op(0x0F)
	var vm := Inventory.decode(_image(code, 3), 3)
	var plan := Inventory.walk(vm, ENTRY)
	counts = Inventory.summarize(plan.opportunities)
	_check(counts.conditional_rain_context_by_cause == {"stage_commit": 1, "weather_update": 1}
		and counts.explicit_audio_by_layer == {"env": 1}
		and counts.opportunities_by_kind.get("audio") == 1 and counts.total_opportunities == 7
		and counts.coverage_credit == "NONE", "actor-bank, place, rain layer, invalid tier not RAIN_PAIR")


func _route_control() -> void:
	var txt := _op(0x01, 1) + _op(0x40)
	var code := _op(0x49) + txt + _op(0x49) + txt + _op(0x49) \
		+ _op(0x68) + _op(0x01, 1) + _op(0x46) + _op(0x01, 350) + _op(0x4B) + txt + _op(0x49) \
		+ _op(0x8B) + _op(0x01, 1) + _op(0x64) + _op(0x79)
	var vm := Inventory.decode(_image(code, 4, ["generated-route-line-NOT_IN_REPORT"]), 4)
	var plan := Inventory.route_skeleton(vm, ENTRY + 2)
	var segments: Array = plan.segments
	_check(plan.coverage_credit == "NONE" and segments.size() == 3 and vm.executed_insns == 0,
		"ordered route is not an actuator or evidence")
	_check(segments.size() == 3 and segments[0].kind == "text_only" and segments[0].from_parked_pc == 18
		and segments[0].wait_opcode_pc == 26 and segments[0].next_parked_pc == 28
		and segments[1].from_parked_pc == 28 and segments[1].next_parked_pc == 38,
		"derive and retain individual settled wait boundaries")
	_check(segments.size() == 3 and segments[2].kind == "separate_owned_gate" and segments[2].reached == "UNKNOWN"
		and segments[2].operation_kinds == ["audio_voice", "message_panel_request", "stage"],
		"actor, panel and audio may not be crossed as text")
	_check(plan.frontier.reason == "media_not_entered"
		and plan.frontier.pending_operation_kinds == ["audio_bgm", "conditional_rain_context", "stage"]
		and not JSON.stringify(plan).contains("generated-route-line-NOT_IN_REPORT"),
		"pre-movie effects remain unconfirmed; plan never enters movie")
	_check(Inventory.route_skeleton(vm, ENTRY + 4).frontier.reason == "invalid_wait_anchor",
		"never promote an operand interior to a wait")
	_check(Inventory.route_skeleton(vm, ENTRY + 2, 100, 1).frontier.reason == "wait_budget",
		"bounded prefixes do not authorize another action")
	var invalid := Inventory.decode(_image(_op(0x49) + _op(0x06, 6) + txt + _op(0x49),
		4, ["generated"]), 4)
	plan = Inventory.route_skeleton(invalid, ENTRY + 2)
	_check(plan.frontier.reason == "unsafe_unmodeled_instruction" and plan.segments.is_empty(),
		"calls must not be treated as an invisible text segment")
	invalid = Inventory.decode(_image(_op(0x49) + _op(0x40) + _op(0x49), 4), 4)
	_check(Inventory.route_skeleton(invalid, ENTRY + 2).frontier.reason == "unbound_operand",
		"text requires its local operand")



func _batch_image(code: PackedByteArray, rows: Array) -> PackedByteArray:
	var data := _image(code, 1)
	var start := data.size()
	for line in rows:
		var pos := data.size()
		data.resize(pos + 2)
		data.encode_u16(pos, line.size() + 3)
		data.append_array(line)
		data.append(0)
	data.encode_u32(44, data.size() - start)
	data.encode_u32(48, rows.size())
	return data


func _batch_control() -> void:
	# Synthetic full-width CP932 fragments. Text bytes and indices stay in the fixture.
	var wide := PackedByteArray([0x82, 0xa0, 0x82, 0xa2, 0x82, 0xa0])
	var instant := PackedByteArray([0x81, 0x79, 0x82, 0xa0])
	var halfwidth := PackedByteArray([0xb1, 0x82, 0xa0])
	var interpolation := "%v".to_ascii_buffer()
	var glyphs := [wide, instant, halfwidth, interpolation]
	var clear := _op(0x42)
	var line1 := _op(0x01, 1) + _op(0x40)
	var line2 := _op(0x01, 2) + _op(0x40)
	var newline := _op(0x41)
	var wait := _op(0x49)
	var first := clear + line1 + wait
	var second := clear + line2 + newline + line1 + wait
	var later := clear + line1 + wait
	var block := _op(0x68) + _op(0x01, 1) + _op(0x46) + later
	var seed := ENTRY + wait.size()
	var source := wait + first + second + block
	var vm := Inventory.decode(_batch_image(source, glyphs), 1)
	var batch := Batch.plan(vm, seed)
	var stop := seed + first.size() + second.size()
	_check(batch.edges.size() == 2 and batch.last_wait_pc == stop and batch.seed_wait_pc == seed
		and batch.frontier == {"status": "unresolved", "pc": stop,
			"reason": "separate_owned_operation", "scope": "actor_bank"},
		"maximal prefix derived by widths, first actor bank opcode remains untouched")
	if batch.edges.size() == 2:
		var first_row: Dictionary = batch.edges[0]
		var second_row: Dictionary = batch.edges[1]
		_check(first_row.from_wait_pc == seed and first_row.next_wait_pc == seed + first.size()
			and first_row.wait_opcode_pc == first_row.next_wait_pc - 2
			and first_row.grammar == "clear_one_row_wait" and first_row.typewriter_cells == 3,
			"exact source wait, wait opcode, destination wait and reveal work")
		_check(second_row.from_wait_pc == first_row.next_wait_pc and second_row.next_wait_pc == stop
			and second_row.grammar == "clear_two_rows_wait"
			and second_row.fragments == [{"mode": "instant_prefix", "full_width_cells": 2},
				{"mode": "typewriter", "full_width_cells": 3}]
			and second_row.authored_calendar_units == 3 and second_row.typewriter_cells == 3
			and first_row.reached == "UNKNOWN" and second_row.reached == "UNKNOWN",
			"per-fragment rendering and noncharged instant prefix")
	_check(vm.pc == ENTRY and vm.executed_insns == 0 and vm.dialogue_log.is_empty()
		and batch.last_wait_click == "NOT_AUTHORIZED" and batch.coverage_credit == "NONE",
		"no authored input or runtime proof")
	_check(Batch.plan(vm, seed, 1).frontier.reason == "edge_budget"
		and Batch.plan(vm, seed, 10, 2).frontier.reason == "instruction_budget"
		and Batch.plan(vm, seed + 4).frontier.reason == "invalid_wait_anchor",
		"no cap or interior PC can authorize another wait")
	_check(Batch.pinned_a01_plan(vm, false).frontier.reason == "authored_archive_unverified",
		"generated image cannot borrow canonical provenance")

	for pair in [
		[_op(0x01, 3) + _op(0x40), "unsupported_text_cells", "none"],
		[_op(0x01, 4) + _op(0x40), "unsupported_text_cells", "none"],
		[_op(0x01, 0) + _op(0x40), "unbound_text_operand", "none"],
		[_op(0x01, 99) + _op(0x40), "unbound_text_operand", "none"],
		[_op(0x01, 1) + _op(0x01, 1) + _op(0x40), "unsupported_command_order", "text_layout"],
		[newline + line1, "unsupported_command_order", "text_layout"],
		[line1 + newline + line1 + newline + line1, "unsupported_command_order", "text_layout"],
		[line1 + newline, "unsupported_command_order", "text_layout"],
		[_op(0x4B), "separate_owned_operation", "audio"],
		[_op(0x48), "separate_owned_operation", "timer"],
		[_op(0x47), "separate_owned_operation", "message_layout"],
		[_op(0x46), "separate_owned_operation", "message_panel_owner"],
		[_op(0x86), "separate_owned_operation", "screen_state"],
		[_op(0x69), "separate_owned_operation", "screen_state"],
		[_op(0x79), "separate_owned_operation", "media"],
		[_op(0x04, 6), "unmodeled_instruction", "control_flow"],
		[_op(0x06, 6), "unmodeled_instruction", "control_flow"],
		[_op(0xA4), "unmodeled_instruction", "unmodeled"],
	]:
		var mixed := wait + first + clear
		mixed.append_array(pair[0])
		mixed.append_array(wait + second)
		var red := Batch.plan(Inventory.decode(_batch_image(mixed, glyphs), 1), seed)
		_check(red.edges.size() == 1 and red.last_wait_pc == seed + first.size()
			and red.frontier.reason == pair[1] and red.frontier.scope == pair[2],
			"must not commit partial, unknown or nonhomogeneous edge")

	var speed := _op(0x01, 250) + _op(0x45)
	var mode := _op(0x01, 0) + _op(0x46)
	var profile_code := mode + speed + wait + first + block
	var profile_vm := Inventory.decode(_batch_image(profile_code, glyphs), 1)
	var profiled_seed := ENTRY + mode.size() + speed.size() + wait.size()
	_check(Batch._ordinary_seed_speed(profile_vm, profiled_seed) == 250
		and Batch._ordinary_seed_speed(profile_vm, ENTRY - 2) < 0,
		"bounded literal speed trace is separate from click eligibility")
	profile_code = mode + _op(0x04, 6) + speed + wait + first + block
	profile_vm = Inventory.decode(_batch_image(profile_code, glyphs), 1)
	_check(Batch._ordinary_seed_speed(profile_vm, profiled_seed + 6) < 0,
		"branch cannot inherit an inferred speed")

	var public := Batch.public_summary(batch)
	_check(public.planned_edges == 0 and public.frontier == "UNRESOLVED" and public.size() == 5,
		"public output cannot promote a generated plan into a canonical plan")
	batch["provenance"] = "PINNED_SR01_A01"
	batch["sensitive"] = "DO_NOT_EXPORT"
	public = Batch.public_summary(batch)
	_check(public == {"stage": "a01_ordinary_actor_batch", "planned_edges": 2,
		"frontier": "SEPARATE_ACTOR_BANK", "coverage": "UNKNOWN", "coverage_credit": "NONE"},
		"fixed public projection excludes private fields")


func _initialize() -> void:
	_batch_control()
	_route_control()
	_aggregate_control()
	var code := _op(0x01, 1) + _op(0x40) + _op(0x01, 5000) + _op(0x48) \
		+ _op(0x01, 12) + _op(0x01, 0) + _op(0x62) + _op(0x01, 33) + _op(0x4B) + _op(0x49) + _op(0x0F)
	var vm := Inventory.decode(_image(code, 1, ["private-line-fixture"]), 1)
	if vm == null:
		_check(false, "minimal image")
		quit(1)
		return
	var plan := Inventory.walk(vm, ENTRY)
	_check(plan.frontier.status == "terminal" and plan.coverage == "UNKNOWN", "no evidence promotion")
	var rows: Array = plan.opportunities
	_check(rows.size() == 5 and rows[0].pc == 22 and rows[0].after_pc == 24, "numeric boundaries")
	_check(rows.size() == 5 and rows[1].millis_operand == 5000 and rows[2].transition_operand == 0
		and rows[3].resource_operand == 33 and rows[4].prior_static_gates == 3, "checkpoint types")
	_check(not JSON.stringify(plan).contains("private-line-fixture") and vm.pc == ENTRY
		and vm.executed_insns == 0 and vm.dialogue_log.is_empty() and vm.audio_command.get_connections().is_empty(),
		"offline, no text disclosure")
	_check(Inventory.walk(vm, ENTRY + 2).frontier.reason == "not_an_instruction_boundary", "interior PC")
	_check(Inventory.walk(vm, ENTRY, Callable(), 1).frontier.reason == "instruction_budget", "bounded budget")

	var conditional := _op(0x04, 8) + _op(0x0F) + _op(0x49) + _op(0x0F)
	vm = Inventory.decode(_image(_op(0x01, 0) + conditional, 1), 1)
	_check(Inventory.walk(vm, ENTRY).opportunities.size() == 1, "literal taken branch")
	vm = Inventory.decode(_image(_op(0x01, 1) + conditional, 1), 1)
	_check(Inventory.walk(vm, ENTRY).opportunities.is_empty(), "literal untaken branch")
	vm = Inventory.decode(_image(_op(0x01, 0) + _op(0x04, 2) + _op(0x0F), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "invalid_branch_target", "jump into immediate")
	vm = Inventory.decode(_image(_op(0x03, 0), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "revisited_pc", "loop")
	vm = Inventory.decode(_image(_op(0x06, 6) + _op(0x49) + _op(0x0F), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "relative_call", "relative call unresolved")
	vm = Inventory.decode(_image(_op(0x07) + _op(0x49) + _op(0x0F), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "named_call", "named call unresolved")
	vm = Inventory.decode(_image(_op(0x48) + _op(0x0F), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "operand_underflow", "no phantom timer")
	vm = Inventory.decode(_image(_op(0x99) + _op(0x0F), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "unknown_opcode", "unknown geometry not proof")
	_check(Inventory.decode(_image(_op(0x0F), 2), 1) == null, "script id pin")

	var choices := _op(0x01, 1) + _op(0x01, 0) + _op(0x01, 0) + _op(0x01, 0) + _op(0x78)
	vm = Inventory.decode(_image(choices + _op(0x2A) + _op(0x2B) + conditional, 1, ["private-choice"]), 1)
	plan = Inventory.walk(vm, ENTRY)
	_check(plan.frontier.reason == "unknown_branch_value" and plan.opportunities.size() == 1
		and plan.opportunities[0].kind == "choice" and not JSON.stringify(plan).contains("private-choice"),
		"choice left unselected")
	for kind in [0x7C, 0x80]:
		code = _op(0x01, 1) + _op(kind) + conditional if kind == 0x7C else _op(kind) + conditional
		vm = Inventory.decode(_image(code, 1), 1)
		_check(Inventory.walk(vm, ENTRY).frontier.reason == "unknown_branch_value", "opaque host result")

	var target := Inventory.decode(_image(_op(0x49) + _op(0x0F), 2), 2)
	var loader := func(alias: String) -> Dictionary:
		return {"vm": target, "pc": ENTRY} if alias == "fixed" else {}
	vm = Inventory.decode(_image(_op(0x01, 1) + _op(0x30), 1, ["fixed"]), 1)
	plan = Inventory.walk(vm, ENTRY, loader)
	_check(plan.opportunities.size() == 2 and plan.opportunities[1].script == 2
		and plan.opportunities[1].prior_static_gates == 1 and not JSON.stringify(plan).contains("fixed"),
		"literal indexed scene edge")
	vm = Inventory.decode(_image(_op(0x01, 1) + _op(0x30), 1, ["$s2"]), 1)
	_check(Inventory.walk(vm, ENTRY, loader).frontier.reason == "dynamic_scene", "interpolation refused")

	var malformed := _image(_op(0x01, 2), 1)
	malformed.encode_u32(60, 7)
	_check(Inventory.decode(malformed, 1) == null, "function size evidence")
	var padded := _image(_op(0x03, 6) + _op(0x00), 1)
	padded.encode_u32(60, 6)
	vm = Inventory.decode(padded, 1)
	_check(vm != null and Inventory.walk(vm, ENTRY).frontier.reason == "invalid_branch_target",
		"known alignment padding cannot become a branch target")
	padded[52 + ENTRY + 6] = 1
	_check(Inventory.decode(padded, 1) == null, "nonzero padding refused")
	vm = Inventory.decode(_image(_op(0x01, 2).slice(0, 5), 1), 1)
	_check(Inventory.walk(vm, ENTRY).frontier.reason == "not_an_instruction_boundary", "truncated immediate")
	print("SR01_INVENTORY_GENERATED_TEST failures=", _failures)
	quit(0 if _failures == 0 else 1)
