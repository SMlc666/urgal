extends "res://tests/kogado_hy/prove_hy_a01_writer_handoff.gd"

## Same authored route as #325 through the unclicked source; never invoke
## its five-pair continuation. A real Godot deferred call is queued across
## the fence, on a generated signal rather than a desktop renderer.
const SeedTransfer := preload("res://tools/sr_runtime_observer/sr01_port_seed_receiver_transfer.gd")
signal fixture_post_draw
signal deferred_check_done
var _seed_gate := SeedTransfer.new()
var _admitted_callbacks := 0
var _confirmed_generation := 0
var _confirmed_packet := ""
var _deferred_ok := false

class DrawSignal:
	signal draw


func _legacy_fixture_callback() -> void:
	_admitted_callbacks += 1
	_observe()


func _busy_refused() -> bool:
	var emitter := DrawSignal.new()
	var gate := SeedTransfer.new()
	var result := [true]
	var reenter := func() -> void:
		result[0] = gate.fence()
	if not gate.bind_legacy(emitter.draw,reenter):
		return false
	emitter.draw.emit()
	return not result[0] and not gate.fence() and not emitter.draw.is_connected(gate.legacy_delivery)


func _owned_seed(client: KogadoHyMainPlayer,view: Window,dir: DirAccess,waits: PackedInt32Array) -> bool:
	return client == p and view == root and dir == _scope and waits == _waits and client.engine.vm == _receiver_vm


func _check_actor_batch(vm: SR01ScriptVM,decoded: Dictionary,test_writer := false) -> bool:
	if not test_writer or not _negative.is_empty() or not _busy_refused() \
			or not _seed_gate.bind_legacy(fixture_post_draw,_legacy_fixture_callback):
		return _batch_fail("seed_fence_fixture",0)
	fixture_post_draw.emit()
	var outgoing := p.framebuffer.surface.image.duplicate()
	# The exact wrapper admitted once is independently queued now; it
	# may run after disconnection. Do not count a manually changed token.
	_seed_gate.legacy_delivery.call_deferred()
	if _admitted_callbacks != 1 or not _seed_gate.fence() or not _drain(vm,decoded) \
			or not _seed_gate.adopt(p,root,_scope,_nonce,_prior,_owned_seed):
		return _batch_fail("seed_fence_or_adopt",0)
	_confirmed_generation = _seed_gate.observe_seed()
	if _confirmed_generation != _prior+1 or sequence != _prior:
		return _batch_fail("seed_new_generation",0)
	# Sample a new composed frame without input (not an X scanout). The
	# candidate may heartbeat the *same* wait, but cannot authorize more.
	p._process(1.0/60.0)
	var fresh := p.framebuffer.surface.image
	if _seed_gate.observe_seed() < _confirmed_generation or sequence != _prior \
			or not _batch_wait(vm,int(_waits[0]),vm.calendar_remainder_ms) \
			or not _batch_optics(fresh,outgoing) or _batch_body(fresh) != _batch_body(outgoing):
		return _batch_fail("seed_fresh_optics",0)
	_confirmed_packet = FileAccess.get_file_as_string(_path)
	return true


func _verify_queued() -> void:
	fixture_post_draw.emit() # No longer wired; cannot invoke even the wrapper.
	_deferred_ok = _admitted_callbacks == 1 and _seed_gate.legacy_skips() == 1 \
		and sequence == _prior and FileAccess.get_file_as_string(_path) == _confirmed_packet \
		and p.engine.vm == _receiver_vm and p.engine.vm.pc == int(_waits[0])
	deferred_check_done.emit()


func _finish(code: int) -> void:
	if code == 0:
		_verify_queued.call_deferred()
		await deferred_check_done
		if _deferred_ok:
			_seed_gate.revoke()
			_deferred_ok = _seed_gate.observe_seed() == 0 \
				and FileAccess.get_file_as_string(_path).ends_with(" other")
		if not _deferred_ok:
			print("PORT_A01_SEED_TRANSFER=NOT_RUN stage=queued_or_revoke")
			code = 1
		else:
			print("PORT_A01_SEED_TRANSFER=PASS old_callback_fenced=true new_generation=true stop=1162 new_input=false host=NOT_RUN original=NOT_RUN")
	else:
		_seed_gate.revoke()
	await super._finish(code)
