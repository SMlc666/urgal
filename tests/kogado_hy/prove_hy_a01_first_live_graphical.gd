extends "res://tests/kogado_hy/prove_hy_a01_first_edge_pipe.gd"

## Explicit private graphic role. Earlier authored prep is inherited; the
## continuation has no modeled input. Leave normal headless/seed modes alone.
class Forwarder extends Node:
	var handle: Callable

	func _input(event: InputEvent) -> void:
		handle.call(event)
		get_viewport().set_input_as_handled()


const LIVE_INPUT_MS := 3500
const HELD_MS := 130
var _xid := 0
var _graph_vm: SR01ScriptVM
var _graph_decoded: Dictionary
var _forwarder: Forwarder
var _live_owner := RefCounted.new()
var _live_offer: RefCounted
var _active_ticket: RefCounted
var _native_count := 0
var _down_ms := 0
var _tripped := false
var _wire_ack := false
var _wire_end := false
var _accept_input := false


func _initialize() -> void:
	var folder := OS.get_environment("URGAL_TEST_FIRST_PIPE_DIR")
	_wire_nonce = OS.get_environment("URGAL_TEST_FIRST_PIPE_NONCE")
	_challenge = OS.get_environment("URGAL_TEST_FIRST_PIPE_CHALLENGE")
	if DisplayServer.get_name().to_lower() != "x11" \
			or OS.get_environment("URGAL_TEST_FIRST_PIPE_ROLE") != "live-graphical" \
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
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.unresizable = true
	root.size = Vector2i(640,480)
	root.position = Vector2i.ZERO
	call_deferred("_open_live_window")


func _open_live_window() -> void:
	await RenderingServer.frame_post_draw
	_xid = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if _xid <= 1 or root.size != Vector2i(640,480) or root.position != Vector2i.ZERO:
		quit(2)
		return
	print("A01WIRE WINDOW %d %d" % [OS.get_process_id(),_xid])
	var until := Time.get_ticks_msec()+LIVE_INPUT_MS
	while not (root.has_focus() and root.get_mouse_position() == Vector2(TARGET)):
		if Time.get_ticks_msec() >= until:
			quit(2)
			return
		await process_frame
	_run()


func _check_actor_batch(vm: SR01ScriptVM,decoded: Dictionary,test_writer := false) -> bool:
	_seed_reached = true
	_graph_vm = vm
	_graph_decoded = decoded
	p.set_process_input(false)
	p.set_process_unhandled_input(false)
	return test_writer and _busy_refused() \
		and _seed_gate.bind_legacy(RenderingServer.frame_post_draw,_legacy_fixture_callback)


func _graph_owned() -> bool:
	return not _tripped and _same_app() and root.has_focus() and root.get_window_id() == 0 \
		and root.size == Vector2i(640,480) and root.position == Vector2i.ZERO \
		and _xid == DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE) \
		and not p.is_processing_input() and _post_seed_clicks == 0 \
		and p.engine.game_dir == OS.get_environment("URGAL_SR_DIR")


func _live_seed_proof(receipt: RefCounted, client: KogadoHyMainPlayer, window: Window,
		dir: DirAccess, gen: int) -> bool:
	return receipt == _live_owner and client == p and window == root and dir == _scope \
		and gen == _source_seq and _graph_owned()


func _live_edge_proof(stage: String, receipt: RefCounted, client: KogadoHyMainPlayer,
		window: Window, dir: DirAccess, gen: int, target: int) -> bool:
	if client != p or window != root or dir != _scope or gen != _source_seq \
			or target != _target_pc or not _graph_owned():
		return false
	match stage:
		"source", "preflight":
			return receipt == _authority and _native_count == 0
		"owns":
			return receipt == _authority
		"delivered":
			return receipt == _pair_model and _native_count == 2 and _wire_ack
		"settled":
			return receipt == _target_model and _native_count == 2 and _wire_end and _local_steady
	return false


static func event_kind(event: InputEvent, ready: bool, seen: int) -> int:
	# Only a parsed value. This never sends, synthesizes or authenticates
	# an event; the XRecord receiver remains the independent proof.
	if event is InputEventMouseMotion:
		return 0 if not ready or event.position == Vector2(TARGET) else -1
	if not ready or not event is InputEventMouseButton or event.position != Vector2(TARGET) \
			or event.button_index != MOUSE_BUTTON_LEFT or event.double_click or event.is_canceled() \
			or event.alt_pressed or event.ctrl_pressed or event.meta_pressed or event.shift_pressed:
		return -1
	if event.pressed and seen == 0:
		return 1
	if not event.pressed and seen == 1:
		return 2
	return -1


func _physical(event: InputEvent) -> void:
	var kind := event_kind(event,_accept_input,_native_count)
	if kind == 0:
		return
	if kind < 0 or not _graph_owned() or (_receive()[0] and _native_count < 2):
		_tripped = true
		return
	if kind == 1:
		_active_ticket = _first_gate.begin_first(_live_offer,_authority,_live_edge_proof)
		if _active_ticket == null or not _first_gate.preflight_first(_active_ticket):
			_tripped = true
			return
		_down_ms = Time.get_ticks_msec()
	elif Time.get_ticks_msec()-_down_ms > HELD_MS:
		_tripped = true
		return
	_native_count += 1
	# Forward the exact event observed from this app's X11 viewport. It
	# is not fabricated, copied, queued, replayed, or used as host proof.
	p._input(event)

func _park() -> bool:
	await RenderingServer.frame_post_draw
	_seed_gate.legacy_delivery.call_deferred()
	if _admitted_callbacks != 1 or not _seed_gate.fence() or not _drain(_graph_vm,_graph_decoded) \
			or not _seed_gate.adopt(p,root,_scope,_nonce,_prior,_owned_seed):
		return false
	_source_seq = _seed_gate.observe_seed()
	_target_pc = _waits[1]
	_confirmed_packet = FileAccess.get_file_as_string(_path)
	_verify_queued.call_deferred()
	await deferred_check_done
	if not _deferred_ok or _source_seq != _prior+1 or not _graph_owned() \
			or not _first_gate.queue_parked_batch(_source_seq,_live_owner,_live_seed_proof):
		return false
	_live_offer = await _first_gate.parked_ready
	return _live_offer != null and not _first_gate.take_parked(_live_offer).is_empty()


func _observe_live() -> bool:
	_stage = "park"
	if not await _park() or _wire_reader.start(_wire.run) != OK:
		return false
	_stage = "input"
	_forwarder = Forwarder.new()
	_forwarder.handle = _physical
	root.add_child(_forwarder)
	p.set_process(true)
	# READY belongs to the visible frozen-VM wait, not an offscreen copy.
	await RenderingServer.frame_post_draw
	if not _graph_owned() or _native_count != 0 or _receive()[0]:
		return false
	var outgoing := p.framebuffer.surface.image.duplicate()
	if not _batch_wait(_receiver_vm,int(_waits[0]),_receiver_vm.calendar_remainder_ms) \
			or not _batch_optics(outgoing,outgoing):
		return false
	_wire_mark("LIVE_READY",_source_seq)
	_accept_input = true
	var until := Time.get_ticks_msec()+LIVE_INPUT_MS
	while _native_count != 2 and _graph_owned() and Time.get_ticks_msec() < until:
		if _receive()[0]:
			return false
		await process_frame
	if _native_count != 2 or not _graph_owned():
		return false
	_stage = "ack"
	until = Time.get_ticks_msec()+WAIT_MS
	var got := _receive()
	while not got[0] and _graph_owned() and Time.get_ticks_msec() < until:
		await process_frame
		got = _receive()
	_wire_ack = got[0] and not got[2] and got[1] == Wire.packet("ACK",_challenge,_nonce,OS.get_process_id(),
		root.get_instance_id(),_receiver_vm.get_instance_id(),_source_seq,_source_seq)
	if not _wire_ack or not _first_gate.confirm_first_pair(_active_ticket,_pair_model):
		return false
	_stage = "target"
	until = Time.get_ticks_msec()+FirstGate.SETTLE_MS
	var pending := false
	var prior_body := PackedByteArray()
	var drawn := 0
	while _graph_owned() and Time.get_ticks_msec() < until:
		await RenderingServer.frame_post_draw
		if _receive()[2]:
			return false
		var row := _first_gate.observe_first(_active_ticket)
		if row.is_empty():
			return false
		pending = pending or row == "other"
		if row != "actor batch wait %d" % _target_pc:
			continue
		var image := p.framebuffer.surface.image
		if not pending or not _batch_wait(_receiver_vm,_target_pc,_receiver_vm.calendar_remainder_ms) \
				or not _batch_optics(image,outgoing) or not _batch_turnover(outgoing,image):
			return false
		var body := _batch_body(image)
		drawn = drawn+1 if body == prior_body else 1
		prior_body = body
		if drawn >= 2:
			_local_steady = true
			break
	if not _local_steady or not _graph_owned():
		return false
	_wire_end = await _end_transport()
	return _wire_end and _first_gate.finish_first(_active_ticket,_target_model)


func _finish(code: int) -> void:
	var ok := false
	if code == 0:
		ok = await _observe_live()
	_first_gate.revoke()
	if is_instance_valid(_forwarder):
		_forwarder.set_process_input(false)
		_forwarder.handle = Callable()
		_forwarder.free()
	if is_instance_valid(p):
		p.set_process(false)
	if not ok:
		print("A01WIRE REFUSED ",_stage)
	var until := Time.get_ticks_msec()+1000
	while _wire_reader.is_alive() and Time.get_ticks_msec() < until:
		await process_frame
	if _wire_reader.is_started() and not _wire_reader.is_alive():
		_wire_reader.wait_to_finish()
	elif _wire_reader.is_alive():
		ok = false
	ok = ok and _native_count == 2 and _post_seed_clicks == 0 and _receiver_vm.pc == _target_pc \
		and _receiver_vm.waiting_click and FileAccess.get_file_as_string(_path).ends_with(" other")
	if ok:
		print("A01WIRE DONE")
	if is_instance_valid(p):
		p.audio_mgr.stop_all()
		await create_timer(0.5).timeout
		p.free()
	quit(0 if ok else 1)
