extends "res://tests/kogado_hy/prove_hy_a01_parked_seed_batch.gd"

const FirstGate := preload("res://tools/sr_runtime_observer/sr01_port_first_batch_edge.gd")
const CONTROL_CASES := ["positive","focus_before_preflight","missing_ack","forged_ack","focus_after_ack"]
var _first_gate := FirstGate.new()
var _control_case := ""
var _fixture_buttons := 0
var _scope_live := true
var _authority := RefCounted.new()
var _pair_model := RefCounted.new()
var _target_model := RefCounted.new()
var _local_steady := false
var _source_seq := 0
var _target_pc := 0


func _initialize() -> void:
	_control_case = OS.get_environment("URGAL_TEST_FIRST_BATCH_EDGE")
	if _control_case.is_empty():
		_control_case = "positive"
	if _control_case not in CONTROL_CASES:
		quit(2)
		return
	_parked_gate = _first_gate
	super._initialize()


func _verify_first(stage: String, receipt: RefCounted, client: KogadoHyMainPlayer, view: Window,
		dir: DirAccess, gen: int, target: int) -> bool:
	# Authored headless fixture models the external role/delivery witnesses.
	# It neither creates nor claims an XRecord receipt or real X11 focus.
	if not _scope_live or client != p or view != root or dir != _scope or client.engine.vm != _receiver_vm \
			or gen != _source_seq or target != _target_pc:
		return false
	match stage:
		"source", "preflight":
			return receipt == _authority and _fixture_buttons == 0
		"owns":
			return receipt == _authority
		"delivered":
			return receipt == _pair_model and _fixture_buttons == 2
		"settled":
			return receipt == _target_model and _local_steady and _fixture_buttons == 2
	return false


func _fixture_button(down: bool) -> bool:
	# The sole local modeled pair uses the same ordinary Godot event path
	# as the previously reviewed authored test. No VM jump or X11 injector.
	if _fixture_buttons != (0 if down else 1):
		return false
	var event := InputEventMouseButton.new()
	event.position = Vector2(TARGET)
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	_fixture_buttons += 1
	root.push_input(event,true)
	return true


func _no_target() -> bool:
	return not FileAccess.get_file_as_string(_path).contains("actor batch wait")


## Optional test-only transport hooks. The original local witness is unchanged.
func _ack_transport() -> bool:
	return true


func _end_transport() -> bool:
	return true


func _prove_first() -> bool:
	_verify_queued.call_deferred()
	await deferred_check_done
	if not _deferred_ok or _first_gate._writer == null or _first_gate._writer._waits != _waits \
			or _waits.size() != BATCH_SIZE+1:
		return false
	_host_generation = _first_gate._writer._sequence
	if not _first_gate.queue_parked_batch(_host_generation,_host_receipt,_verify_mock_host):
		return false
	var offer: RefCounted = await _first_gate.parked_ready
	if offer == null or _first_gate.take_parked(offer).is_empty():
		return false
	_source_seq = _host_generation
	_target_pc = _waits[1]
	var same_writer: RefCounted = _first_gate._writer
	var before := p.framebuffer.surface.image.duplicate()
	var ticket := _first_gate.begin_first(offer,_authority,_verify_first)
	if ticket == null or _first_gate.begin_first(offer,_authority,_verify_first) != null \
			or _first_gate._writer != same_writer:
		return false
	if _control_case == "focus_before_preflight":
		_scope_live = false
		return not _first_gate.preflight_first(ticket) and _no_target()
	if not _first_gate.preflight_first(ticket) or _first_gate.preflight_first(ticket):
		return false
	if _control_case == "missing_ack":
		return _first_gate.observe_first(ticket).is_empty() and _no_target()
	if not _fixture_button(true):
		return false
	for _hold in range(4):
		p._process(1.0/60.0)
	if not _fixture_button(false) or not _first_gate.observe_first(ticket).is_empty() \
			or not _no_target():
		return false
	if _control_case == "forged_ack":
		return not _first_gate.confirm_first_pair(ticket,RefCounted.new()) and _no_target()
	if not await _ack_transport() or not _first_gate.confirm_first_pair(ticket,_pair_model) \
			or _first_gate.confirm_first_pair(ticket,_pair_model):
		return false
	if _control_case == "focus_after_ack":
		_scope_live = false
		return _first_gate.observe_first(ticket).is_empty() and _no_target()
	var saw_pending := false
	var old_body := PackedByteArray()
	var stable := 0
	for _tick in range(600):
		p._process(1.0/60.0)
		var row := _first_gate.observe_first(ticket)
		if row.is_empty() or _first_gate._writer != same_writer or _admitted_callbacks != 1 \
				or _first_gate.legacy_skips() != 1 or sequence != _prior:
			return false
		saw_pending = saw_pending or row == "other"
		var frame := p.framebuffer.surface.image
		if row != "actor batch wait %d" % _target_pc:
			continue
		if not saw_pending or not _batch_wait(_receiver_vm,_target_pc,_receiver_vm.calendar_remainder_ms) \
				or not _batch_optics(frame,before) or not _batch_turnover(before,frame):
			return false
		var body := _batch_body(frame)
		stable = stable+1 if body == old_body else 1
		old_body = body
		if stable >= 6:
			_local_steady = true
			break
	if not _local_steady or not await _end_transport() or not _first_gate.finish_first(ticket,_target_model):
		return false
	return not _first_gate.preflight_first(ticket) and _first_gate.observe_first(ticket).is_empty() \
		and _first_gate.begin_first(offer,_authority,_verify_first) == null


func _finish(code: int) -> void:
	var ok := false
	if code == 0:
		ok = await _prove_first()
	_first_gate.revoke()
	var wanted_buttons := 2 if _control_case in ["positive","forged_ack","focus_after_ack"] else 0
	ok = ok and _fixture_buttons == wanted_buttons and _post_seed_clicks == 0 and _seed_reached \
		and p.engine.vm == _receiver_vm and _no_target()
	if _control_case == "positive":
		ok = ok and _receiver_vm.pc == _target_pc and _receiver_vm.waiting_click
	elif wanted_buttons == 0:
		ok = ok and _receiver_vm.pc == int(_waits[0]) and _receiver_vm.waiting_click
	if ok:
		print("PORT_A01_FIRST_BATCH_EDGE=%s case=%s modeled_buttons=%d second_pair=NONE original=NOT_RUN x11=NOT_RUN"
			% ["PASS" if _control_case == "positive" else "EXPECTED_REFUSAL",_control_case,_fixture_buttons])
	else:
		print("PORT_A01_FIRST_BATCH_EDGE=NOT_RUN")
	if is_instance_valid(p):
		p.audio_mgr.stop_all()
		await create_timer(0.5).timeout
		p.free()
	quit(0 if ok else 1)
