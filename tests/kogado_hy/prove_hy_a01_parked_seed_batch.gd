extends "res://tests/kogado_hy/prove_hy_a01_port_seed_transfer.gd"

## Optional authored headless rehearsal. It never performs even the first
## post-seed click and never impersonates the independent hosted witnesses.
const ParkedGate := preload("res://tools/sr_runtime_observer/sr01_port_parked_batch_handoff.gd")
const CASES := ["positive","reconstructed_receipt","stale_generation","queued_owner_lost","wrong_offer","revoked"]
var _parked_gate := ParkedGate.new()
var _case := ""
var _host_receipt := RefCounted.new()
var _host_alive := true
var _seed_reached := false
var _post_seed_clicks := 0
var _commit_notifications := 0
var _host_generation := 0


func _initialize() -> void:
	if DisplayServer.get_name() != "headless":
		quit(2)
		return
	_case = OS.get_environment("URGAL_TEST_PARKED_BATCH_CASE")
	if _case.is_empty():
		_case = "positive"
	if _case not in CASES:
		quit(2)
		return
	_seed_gate = _parked_gate
	super._initialize()


func click(position: Vector2i, down: bool) -> void:
	if _seed_reached:
		_post_seed_clicks += 1
		return
	super.click(position,down)


func _check_actor_batch(vm: SR01ScriptVM, decoded: Dictionary, test_writer := false) -> bool:
	_seed_reached = true
	return super._check_actor_batch(vm,decoded,test_writer)


func _verify_mock_host(receipt: RefCounted, client: KogadoHyMainPlayer, window: Window,
		dir: DirAccess, generation: int) -> bool:
	# Local one-use identity control only. No fabricated X11/app proof or
	# authority from a matching projection row. The host adapter is unwired.
	return _host_alive and receipt == _host_receipt and client == p and window == root \
		and dir == _scope and client.engine.vm == _receiver_vm and generation == _host_generation


func _on_parked_ready(_offer: RefCounted) -> void:
	_commit_notifications += 1


func _prove_parked() -> bool:
	_verify_queued.call_deferred()
	await deferred_check_done
	if not _deferred_ok or _seed_gate._writer == null or _seed_gate._writer._waits != _waits:
		return false
	_host_generation = _seed_gate._writer._sequence
	var identical_packet := FileAccess.get_file_as_string(_path)
	if identical_packet != _confirmed_packet or _host_generation <= _prior \
			or _parked_gate.parked_ready.connect(_on_parked_ready) != OK:
		return false
	var imitation := RefCounted.new()
	var request := imitation if _case == "reconstructed_receipt" else _host_receipt
	var proposed := _host_generation-1 if _case == "stale_generation" else _host_generation
	var queued := _parked_gate.queue_parked_batch(proposed,request,_verify_mock_host)
	if _case in ["reconstructed_receipt","stale_generation"]:
		# The packet body and original seed were correct just before the
		# refusal; neither was sufficient to identify this request.
		await process_frame
		return not queued and _commit_notifications == 0 and _parked_gate.observe_seed() == 0
	if not queued or _parked_gate.queue_parked_batch(_host_generation,_host_receipt,_verify_mock_host):
		return false
	if _case == "revoked":
		_parked_gate.revoke()
		await process_frame
		return _commit_notifications == 0 and _parked_gate.observe_seed() == 0
	if _case == "queued_owner_lost":
		_host_alive = false
	var offer: RefCounted = await _parked_gate.parked_ready
	if _case == "queued_owner_lost":
		return offer == null and _commit_notifications == 1 and _parked_gate.observe_seed() == 0
	if offer == null or _commit_notifications != 1:
		return false
	if _case == "wrong_offer":
		return _parked_gate.take_parked(imitation).is_empty() \
			and _parked_gate.take_parked(offer).is_empty() and _parked_gate.observe_seed() == 0
	var handoff := _parked_gate.take_parked(offer)
	if handoff.get("offer") != offer or handoff.get("generation") != _host_generation \
			or handoff.get("waits") != _waits or not _parked_gate.take_parked(offer).is_empty():
		return false
	var copy: PackedInt32Array = handoff["waits"]
	copy[0] = 2
	# Only request the unchanged real software-path repaint, not _process.
	var prior := p.framebuffer.surface.image.duplicate()
	p._render_current_state()
	var current := p.framebuffer.surface.image
	return _parked_gate.renew_parked(offer) >= _host_generation \
		and _batch_wait(_receiver_vm,int(_waits[0]),_receiver_vm.calendar_remainder_ms) \
		and _batch_optics(current,prior) and _batch_body(current) == _batch_body(prior)


func _finish(code: int) -> void:
	var ok := false
	if code == 0:
		ok = await _prove_parked()
	_parked_gate.revoke()
	ok = ok and _seed_reached and _post_seed_clicks == 0 and p.engine.vm == _receiver_vm \
		and _receiver_vm.pc == int(_waits[0]) and _receiver_vm.waiting_click \
		and FileAccess.get_file_as_string(_path).ends_with(" other")
	if ok:
		var result := "PASS" if _case == "positive" else "EXPECTED_REFUSAL"
		print("PORT_A01_PARKED_BATCH=%s case=%s stop=1162 clicks=0 delivered=NOT_RUN x11=NOT_RUN original=NOT_RUN"
			% [result,_case])
	else:
		print("PORT_A01_PARKED_BATCH=NOT_RUN")
	if is_instance_valid(p):
		p.audio_mgr.stop_all()
		await create_timer(0.5).timeout
		p.free()
	quit(0 if ok else 1)
