extends "res://tests/kogado_hy/prove_hy_a01_port_seed_transfer.gd"

## Local authored-process test only. No X connection or production trigger.
var _fixture_nonce := ""
var _outgoing: Image
var _root_id := 0
var _vm_id := 0


func _seed_backend() -> String:
	return "headless"


func _initialize() -> void:
	var path := OS.get_environment("URGAL_TEST_SEED_PIPE_DIR")
	_fixture_nonce = OS.get_environment("URGAL_TEST_SEED_PIPE_NONCE")
	if DisplayServer.get_name().to_lower() != _seed_backend() or OS.get_cmdline_user_args() != PackedStringArray(["--actor-batch-writer"]) \
			or OS.get_stdin_type() != OS.STD_HANDLE_PIPE or OS.get_stdout_type() != OS.STD_HANDLE_PIPE \
			or not path.begins_with("/") or path.simplify_path() != path \
			or not path.get_file().begins_with("urgal-godot-seed-") \
			or FileAccess.get_unix_permissions(path) != PRIVATE_DIR or not _hex32(_fixture_nonce):
		quit(2)
		return
	_scope = DirAccess.open(path)
	if _scope == null or _scope.is_link("letter-state") or _scope.file_exists("letter-state") \
			or _scope.dir_exists("letter-state"):
		quit(2)
		return
	_path = path.path_join("letter-state")
	output = _path
	test_legacy_write_file = true
	# Reuse the exact existing software route up to the stop. Do not call
	# the five-edge implementation, and never supply a new click after it.
	call_deferred("_run")


func _hex32(value: String) -> bool:
	if value.length() != 32:
		return false
	for digit in value:
		if not "0123456789abcdef".contains(digit):
			return false
	return true


func _write(value: String) -> void:
	if sequence == 0:
		clear_pair_nonce = _fixture_nonce
	super._write(value)


func _check_actor_batch(vm: SR01ScriptVM,decoded: Dictionary,test_writer := false) -> bool:
	if not test_writer or not _busy_refused() \
			or not _seed_gate.bind_legacy(fixture_post_draw,_legacy_fixture_callback):
		return _batch_fail("seed_pipe_fixture",0)
	fixture_post_draw.emit()
	_outgoing = p.framebuffer.surface.image.duplicate()
	_seed_gate.legacy_delivery.call_deferred()
	if _admitted_callbacks != 1 or not _seed_gate.fence() or not _drain(vm,decoded):
		return _batch_fail("seed_pipe_fence",0)
	_root_id = root.get_instance_id()
	_vm_id = vm.get_instance_id()
	return true


func _same_receiver() -> bool:
	return p != null and p.engine.vm == _receiver_vm and p.get_window() == root \
		and root.get_instance_id() == _root_id and _receiver_vm.get_instance_id() == _vm_id \
		and _receiver_vm.pc == int(_waits[0]) and _batch_wait(_receiver_vm,int(_waits[0]),_receiver_vm.calendar_remainder_ms)


func _request() -> String:
	var header := OS.read_buffer_from_stdin(4)
	if header.size() != 4:
		return ""
	var n := header.decode_u32(0)
	if n < 78 or n > 160:
		return ""
	var data := OS.read_buffer_from_stdin(n)
	if data.size() != n:
		return ""
	var fields := data.get_string_from_ascii().split(" ",true,6)
	if fields.size() != 7 or not _hex32(fields[1]):
		return ""
	# Compare exact original bytes, including the only allowed LF.
	var expected := "SEED2 %s %s %d %d %d %d\n" % [
		fields[1],_nonce,OS.get_process_id(),_prior,_root_id,_vm_id]
	return fields[1] if data == expected.to_ascii_buffer() else ""


func _refuse(stage: String,code := 1) -> void:
	_seed_gate.revoke()
	print("GODOT_SEED2_REFUSED ",stage)
	await _close_case(code)


func _close_case(code: int) -> void:
	# Same test lifetime as the ordinary authored fixture, without its
	# extra handoff routine or any gameplay processing.
	if is_instance_valid(p):
		p.audio_mgr.stop_all()
		await create_timer(0.5).timeout
		p.free()
	quit(code)


func _finish(code: int) -> void:
	if code != 0 or not _same_receiver():
		await _refuse("setup")
		return
	print("GODOT_SEED2_READY %s %d %d %d %d" % [_nonce,OS.get_process_id(),_prior,_root_id,_vm_id])
	# The authored software harness has already disabled the player
	# process callback. Only the private parent owns this bounded pipe;
	# its watchdog tears down this test if a sender stalls.
	var challenge := _request()
	if challenge.is_empty() or not _same_receiver() or \
			not _seed_gate.adopt(p,root,_scope,_nonce,_prior,_owned_seed):
		await _refuse("request")
		return
	_confirmed_generation = _seed_gate.observe_seed()
	if _confirmed_generation != _prior+1 or sequence != _prior:
		await _refuse("generation")
		return
	p._process(1.0/60.0) # New composed software frame; no click/dispatch.
	var frame := p.framebuffer.surface.image
	if not _same_receiver() or not _batch_optics(frame,_outgoing) or _batch_body(frame) != _batch_body(_outgoing):
		await _refuse("software_frame")
		return
	_confirmed_packet = FileAccess.get_file_as_string(_path)
	_verify_queued.call_deferred()
	await deferred_check_done
	if not _deferred_ok or not _same_receiver():
		await _refuse("queued")
		return
	print("GODOT_SEED2_ACK %s %s %d %d %d %d %d" % [
		challenge,_nonce,OS.get_process_id(),_prior,_confirmed_generation,_root_id,_vm_id])
	# Provisional only: a trailing byte, second frame, replacement, owner
	# loss or missing final transcript cannot become a host acceptance.
	if not OS.read_buffer_from_stdin(1).is_empty():
		await _refuse("trailing")
		return
	if FileAccess.get_file_as_string(_path) != _confirmed_packet or not _same_receiver():
		await _refuse("final")
		return
	_seed_gate.revoke()
	if not FileAccess.get_file_as_string(_path).ends_with(" other") or _seed_gate.observe_seed() != 0:
		await _refuse("revoke")
		return
	print("GODOT_SEED2_DONE source_1162 no_post_seed_input")
	await _close_case(0)
