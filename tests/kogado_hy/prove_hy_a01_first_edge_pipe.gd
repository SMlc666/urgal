extends "res://tests/kogado_hy/prove_hy_a01_first_batch_edge.gd"

## Authored headless only. The ordinary local pair is modeled by the
## fixture, not an XRecord delivery. Neither received frame issues input.
const Wire := preload("res://tools/sr_runtime_observer/sr01_port_first_edge_pipe.gd")
const WAIT_MS := 1000
var _wire := Wire.new()
var _wire_reader := Thread.new()
var _wire_nonce := ""
var _challenge := ""
var _stage := "setup"


func _initialize() -> void:
	var folder := OS.get_environment("URGAL_TEST_FIRST_PIPE_DIR")
	_wire_nonce = OS.get_environment("URGAL_TEST_FIRST_PIPE_NONCE")
	_challenge = OS.get_environment("URGAL_TEST_FIRST_PIPE_CHALLENGE")
	if DisplayServer.get_name() != "headless" \
			or OS.get_cmdline_user_args() != PackedStringArray(["--actor-batch-writer"]) \
			or OS.get_stdin_type() != OS.STD_HANDLE_PIPE or OS.get_stdout_type() != OS.STD_HANDLE_PIPE \
			or not folder.begins_with("/") or folder != folder.simplify_path() \
			or not folder.get_file().begins_with("urgal-first-edge-") \
			or FileAccess.get_unix_permissions(folder) != PRIVATE_DIR \
			or not _hex(_wire_nonce) or not _hex(_challenge) or _wire_nonce == _challenge:
		quit(2)
		return
	_scope = DirAccess.open(folder)
	if _scope == null or _scope.is_link("letter-state") or _scope.file_exists("letter-state") \
			or _scope.dir_exists("letter-state"):
		quit(2)
		return
	_path = folder.path_join("letter-state")
	output = _path
	test_legacy_write_file = true
	_parked_gate = _first_gate
	_seed_gate = _first_gate
	_control_case = "positive"
	call_deferred("_run")


func _write(value: String) -> void:
	if sequence == 0:
		clear_pair_nonce = _wire_nonce
	super._write(value)


func _hex(value: String) -> bool:
	if value.length() != 32:
		return false
	for digit in value:
		if not "0123456789abcdef".contains(digit):
			return false
	return true


func _same_app() -> bool:
	return is_instance_valid(p) and p.get_window() == root and p.engine.vm == _receiver_vm \
		and _first_gate._writer != null and _nonce == _wire_nonce and sequence == _prior


func _wire_mark(phase: String, generation: int) -> void:
	print("A01WIRE %s %s %s %d %d %d %d %d" % [phase,_challenge,_wire_nonce,OS.get_process_id(),
		root.get_instance_id(),_receiver_vm.get_instance_id(),_source_seq,generation])


func _receive() -> Array:
	return _wire.view()


func _ack_transport() -> bool:
	_stage = "ack"
	if not _same_app() or _fixture_buttons != 2 or _wire_reader.start(_wire.run) != OK:
		return false
	_wire_mark("READY",_source_seq)
	var until := Time.get_ticks_msec()+WAIT_MS
	var got := _receive()
	while not got[0] and Time.get_ticks_msec() < until:
		await process_frame
		got = _receive()
	return (got[0] and not got[2] and _same_app() and got[1] == Wire.packet(
		"ACK",_challenge,_nonce,OS.get_process_id(),root.get_instance_id(),_receiver_vm.get_instance_id(),
		_source_seq,_source_seq))


func _end_transport() -> bool:
	_stage = "end"
	if not _same_app() or _receive()[2]:
		return false
	var target: int = _first_gate._writer._sequence
	if target <= _source_seq+1:
		return false
	_wire_mark("TARGET",target)
	var until := Time.get_ticks_msec()+WAIT_MS
	var got := _receive()
	while not got[4] and Time.get_ticks_msec() < until:
		await process_frame
		got = _receive()
	if not got[4] or not got[5] or not _same_app() or not _local_steady:
		return false
	return got[3] == Wire.packet("END",_challenge,_nonce,OS.get_process_id(),root.get_instance_id(),
		_receiver_vm.get_instance_id(),_source_seq,target)


func _finish(code: int) -> void:
	var ok := false
	if code == 0:
		ok = await _prove_first()
	_first_gate.revoke()
	# The parent owns EOF and bounded cancellation. Do not join a blocked
	# read on the main loop, including the refusal and timeout paths.
	if not ok:
		print("A01WIRE REFUSED ",_stage)
	var until := Time.get_ticks_msec()+1000
	while _wire_reader.is_alive() and Time.get_ticks_msec() < until:
		await process_frame
	if _wire_reader.is_started() and not _wire_reader.is_alive():
		_wire_reader.wait_to_finish()
	elif _wire_reader.is_alive():
		ok = false
	ok = ok and _fixture_buttons == 2 and _post_seed_clicks == 0 and _receiver_vm.pc == _target_pc \
		and _receiver_vm.waiting_click and FileAccess.get_file_as_string(_path).ends_with(" other")
	if ok:
		print("A01WIRE DONE")
	if is_instance_valid(p):
		p.audio_mgr.stop_all()
		await create_timer(0.5).timeout
		p.free()
	quit(0 if ok else 1)
