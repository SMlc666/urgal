extends "res://tests/kogado_hy/prove_hy_a01_first_live_graphical.gd"

## Distinct graphical five-edge test. Before PC1162 uses the same MODELED
## prep; from READY onward only the owned viewport supplies physical input.
const BatchGate := preload("res://tools/sr_runtime_observer/sr01_port_five_graphical_writer.gd")
const BatchReader := preload("res://tools/sr_runtime_observer/sr01_port_batch_pipe.gd")
const EDGES := 5
const ARM_WAIT_MS := 3500
var _batch_gate := BatchGate.new()
var _batch_wire := BatchReader.new()
var _batch_worker := Thread.new()
var _batch_armed := false
var _pair_count := 0
var _batch_stage := "park"


func _initialize() -> void:
	if OS.get_environment("URGAL_TEST_FIRST_PIPE_BATCH") != "five":
		quit(2)
		return
	_first_gate = _batch_gate
	super._initialize()


func _frame(phase: String, ordinal: int, src: int, target: int, generation: int) -> PackedByteArray:
	return ("BA01 %s %s %s %d %d %d %d %d %d %d %d\n" % [
		phase,_challenge,_nonce,OS.get_process_id(),root.get_instance_id(),_receiver_vm.get_instance_id(),
		_source_seq,ordinal,src,target,generation]).to_ascii_buffer()


func _mark(phase: String, ordinal: int, src: int, target: int, generation: int) -> void:
	print(_frame(phase,ordinal,src,target,generation).get_string_from_ascii().strip_edges())


func _packet(wait_ms: int) -> PackedByteArray:
	var deadline := Time.get_ticks_msec()+wait_ms
	var view := _batch_wire.view()
	while not view[0] and not view[2] and _graph_owned() and Time.get_ticks_msec() < deadline:
		await process_frame
		view = _batch_wire.view()
	return _batch_wire.take()


func _physical(event: InputEvent) -> void:
	var kind := event_kind(event,_batch_armed,_native_count)
	if kind == 0:
		return
	if kind < 0 or not _graph_owned() or _batch_wire.view()[0]:
		_tripped = true
		return
	if kind == 1:
		_down_ms = Time.get_ticks_msec()
	elif Time.get_ticks_msec()-_down_ms > HELD_MS:
		_tripped = true
		return
	_native_count += 1
	if _native_count == 2:
		_batch_armed = false
		_pair_count += 1
	p._input(event)


func _observe_batch() -> bool:
	if not await _park() or _waits.size() != EDGES+1 \
			or not _batch_gate.bind_batch(_live_offer,_graph_owned) \
			or _batch_worker.start(_batch_wire.run) != OK:
		return false
	_forwarder = Forwarder.new()
	_forwarder.handle = _physical
	root.add_child(_forwarder)
	p.set_process(true)
	await RenderingServer.frame_post_draw
	if not _graph_owned() or _batch_wire.view()[0] or not _batch_gate.at_source(0,_source_seq):
		return false
	var seed := p.framebuffer.surface.image.duplicate()
	if not _batch_optics(seed,seed):
		return false
	_mark("READY",0,0,0,_source_seq)
	var gen := _source_seq
	for index in range(EDGES):
		var ordinal := index+1
		var src := int(_waits[index])
		var target := int(_waits[ordinal])
		_batch_stage = "arm"
		if (await _packet(ARM_WAIT_MS)) != _frame("ARM",ordinal,src,target,gen) \
				or not _graph_owned() or not _batch_gate.at_source(index,gen):
			return false
		var old := p.framebuffer.surface.image.duplicate()
		if not _batch_optics(old,seed):
			return false
		_native_count = 0
		_mark("ARMED",ordinal,src,target,gen)
		_batch_armed = true
		_batch_stage = "input"
		var deadline := Time.get_ticks_msec()+ARM_WAIT_MS
		while _native_count != 2 and _graph_owned() and Time.get_ticks_msec() < deadline:
			if _batch_wire.view()[0]:
				return false
			await process_frame
		if _native_count != 2 or _pair_count != ordinal or not _graph_owned():
			return false
		_batch_stage = "ack"
		if (await _packet(WAIT_MS)) != _frame("ACK",ordinal,src,target,gen) or not _graph_owned():
			return false
		_batch_stage = "target"
		deadline = Time.get_ticks_msec()+FirstGate.SETTLE_MS
		var pending := false
		var printed := false
		var steady := PackedByteArray()
		var draws := 0
		while _graph_owned() and Time.get_ticks_msec() < deadline:
			await RenderingServer.frame_post_draw
			if _batch_wire.view()[0] or not _graph_owned():
				return false
			# Don't publish a target before the pending phase has been seen.
			if _receiver_vm.pc == target and _batch_gate._writer._settled() and not pending:
				return false
			var state := _batch_gate.publish(index)
			if state.is_empty():
				return false
			pending = pending or state == "other"
			if state != "actor batch wait %d" % target:
				continue
			var img := p.framebuffer.surface.image
			if not pending or not _batch_wait(_receiver_vm,target,_receiver_vm.calendar_remainder_ms) \
					or not _batch_optics(img,seed) or not _batch_turnover(old,img):
				return false
			var body := _batch_body(img)
			draws = draws+1 if body == steady else 1
			steady = body
			if draws >= 2:
				gen = _batch_gate._writer._sequence
				if not _batch_gate.commit(index,gen):
					return false
				_mark("SETTLED",ordinal,src,target,gen)
				printed = true
				break
		if not printed:
			return false
	_batch_stage = "end"
	var last_src := int(_waits[EDGES-1])
	var last_target := int(_waits[EDGES])
	if (await _packet(WAIT_MS)) != _frame("END",EDGES,last_src,last_target,gen):
		return false
	var until := Time.get_ticks_msec()+WAIT_MS
	var terminal := _batch_wire.view()
	while not terminal[2] and _graph_owned() and Time.get_ticks_msec() < until:
		await process_frame
		terminal = _batch_wire.view()
	if not terminal[2] or not terminal[3] or not _graph_owned() or _pair_count != EDGES:
		return false
	if not _batch_gate.retire_terminal(EDGES-1,gen):
		return false
	_mark("RETIRED",EDGES,last_src,last_target,gen+1)
	return true


func _finish(code: int) -> void:
	var ok := false
	if code == 0:
		ok = await _observe_batch()
	_batch_gate.revoke()
	_batch_wire.stop_wait()
	if is_instance_valid(_forwarder):
		_forwarder.set_process_input(false)
		_forwarder.handle = Callable()
		_forwarder.free()
	if is_instance_valid(p):
		p.set_process(false)
	if not ok:
		print("BA01 REFUSED ",_batch_stage)
	var until := Time.get_ticks_msec()+WAIT_MS
	while _batch_worker.is_alive() and Time.get_ticks_msec() < until:
		await process_frame
	if _batch_worker.is_started() and not _batch_worker.is_alive():
		_batch_worker.wait_to_finish()
	elif _batch_worker.is_alive():
		ok = false
	ok = ok and _pair_count == EDGES and _post_seed_clicks == 0 \
		and _receiver_vm.pc == int(_waits[EDGES]) and _receiver_vm.waiting_click \
		and FileAccess.get_file_as_string(_path).ends_with(" other")
	if is_instance_valid(p):
		p.audio_mgr.stop_all()
		await create_timer(0.5).timeout
		p.free()
	quit(0 if ok else 1)
