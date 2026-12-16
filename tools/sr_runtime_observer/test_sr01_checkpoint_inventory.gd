extends SceneTree

const Inventory = preload("res://tools/sr_runtime_observer/sr01_checkpoint_inventory.gd")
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


func _initialize() -> void:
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
