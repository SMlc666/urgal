extends "res://tests/kogado_hy/prove_hy_a01_seed_process_pipe.gd"

## Local headless authored fixture. Only a dedicated worker owns blocking
## stdin. It never touches nodes, receiver state, renderer or files.
class PipeReader:
	var _mutex := Mutex.new()
	var _entered := false
	var _arrived := false
	var _packet := PackedByteArray()
	var _done := false
	var _eof := false

	func run() -> void:
		_mutex.lock()
		_entered = true
		_mutex.unlock()
		var header := OS.read_buffer_from_stdin(4)
		var data := PackedByteArray()
		if header.size() == 4:
			var n := header.decode_u32(0)
			if n >= 78 and n <= 160:
				var body := OS.read_buffer_from_stdin(n)
				if body.size() == n:
					data = body
		_mutex.lock()
		_packet = data
		_arrived = true
		_mutex.unlock()
		var clean := not data.is_empty() and OS.read_buffer_from_stdin(1).is_empty()
		_mutex.lock()
		_eof = clean
		_done = true
		_mutex.unlock()

	func view() -> Array:
		_mutex.lock()
		var data := [_entered,_arrived,_packet.duplicate(),_done,_eof]
		_mutex.unlock()
		return data


const WAIT_SUBMISSIONS := 4
const FIXTURE_WATCHDOG_MS := 5000
var _thread := Thread.new()
var _mail := PipeReader.new()
var _requested_frame := -1
var _last_frame := -1
var _submissions := 0
var _draw_outstanding := false
var _frame_texture: ImageTexture


func _on_submitted() -> void:
	if not _draw_outstanding or p.framebuffer.texture != _frame_texture:
		return
	_draw_outstanding = false
	if _requested_frame > _last_frame:
		_last_frame = _requested_frame
		_submissions += 1


func _submit_seed() -> bool:
	# A requested render of the unchanged seed on a distinct actual main
	# frame. ImageTexture.changed fires only after the real CPU-side
	# texture_2d_update. It doesn't prove idle cadence, GPU or scanout.
	await process_frame
	if not _same_receiver() or p.framebuffer.texture != _frame_texture:
		return false
	var prior := _submissions
	_requested_frame = Engine.get_process_frames()
	_draw_outstanding = true
	p._render_current_state()
	_draw_outstanding = false
	var image := p.framebuffer.surface.image
	return _submissions == prior+1 and _same_receiver() and p.framebuffer.texture == _frame_texture \
		and _batch_optics(image,_outgoing) and _batch_body(image) == _batch_body(_outgoing)


func _decode(data: PackedByteArray) -> String:
	var fields := data.get_string_from_ascii().split(" ",true,6)
	if fields.size() != 7 or not _hex32(fields[1]):
		return ""
	var expect := "SEED2 %s %s %d %d %d %d\n" % [
		fields[1],_nonce,OS.get_process_id(),_prior,_root_id,_vm_id]
	return fields[1] if data == expect.to_ascii_buffer() else ""


func _join_exited() -> bool:
	if not _thread.is_started():
		return true
	var end := Time.get_ticks_msec()+1000
	while _thread.is_alive() and Time.get_ticks_msec() < end:
		await process_frame
	if _thread.is_alive():
		return false
	_thread.wait_to_finish()
	return true


func _disconnect_draw() -> void:
	if is_instance_valid(_frame_texture) and _frame_texture.changed.is_connected(_on_submitted):
		_frame_texture.changed.disconnect(_on_submitted)
	_frame_texture = null


func _loop_refuse(stage: String) -> void:
	_disconnect_draw()
	_seed_gate.revoke()
	# The parent closes its write fd on a refusal/watchdog and owns the
	# child. Never call wait_to_finish while a reader is still blocked.
	print("GODOT_SEED2_REFUSED ",stage)
	var joined := await _join_exited()
	await _close_case(1 if joined else 2)


## Headless keeps the stock no-draw behavior; only the separate explicit
## graphical fixture overrides this test-only hook.
func _seed_postdraw(_phase: String) -> bool:
	return true


func _finish(code: int) -> void:
	if code != 0 or not _same_receiver():
		await _loop_refuse("loop_setup")
		return
	_frame_texture = p.framebuffer.texture as ImageTexture
	if _frame_texture == null or _frame_texture.changed.is_connected(_on_submitted) \
			or _frame_texture.changed.connect(_on_submitted) != OK:
		await _loop_refuse("loop_texture")
		return
	if _thread.start(_mail.run) != OK:
		await _loop_refuse("loop_reader")
		return
	print("GODOT_SEED2_READY %s %d %d %d %d" % [_nonce,OS.get_process_id(),_prior,_root_id,_vm_id])
	var start := Time.get_ticks_msec()
	var idle := 0
	while idle < WAIT_SUBMISSIONS and Time.get_ticks_msec()-start < FIXTURE_WATCHDOG_MS:
		var before := _mail.view()
		if not await _submit_seed():
			await _loop_refuse("loop_request_frame")
			return
		var after := _mail.view()
		if before[1] or after[1]:
			await _loop_refuse("loop_early_request")
			return
		if before[0] and after[0]:
			idle += 1
	if idle != WAIT_SUBMISSIONS:
		await _loop_refuse("loop_request_progress")
		return
	if not await _seed_postdraw("REQUEST") or _mail.view()[1]:
		await _loop_refuse("loop_request_draw")
		return
	print("GODOT_SEED2_IDLE_REQUEST ",_submissions)
	var after_request := _mail.view()
	while not after_request[1] and Time.get_ticks_msec()-start < FIXTURE_WATCHDOG_MS:
		if not await _submit_seed():
			await _loop_refuse("loop_request_frame")
			return
		after_request = _mail.view()
	var challenge := _decode(after_request[2])
	if not after_request[1] or challenge.is_empty() or not _same_receiver() \
			or not _seed_gate.adopt(p,root,_scope,_nonce,_prior,_owned_seed):
		await _loop_refuse("request")
		return
	_confirmed_generation = _seed_gate.observe_seed()
	if _confirmed_generation != _prior+1 or sequence != _prior or not await _submit_seed():
		await _loop_refuse("loop_bound_frame")
		return
	_confirmed_packet = FileAccess.get_file_as_string(_path)
	_verify_queued.call_deferred()
	await deferred_check_done
	if not _deferred_ok or not _same_receiver():
		await _loop_refuse("queued")
		return
	if not await _seed_postdraw("BOUND") or _mail.view()[3]:
		await _loop_refuse("loop_bound_draw")
		return
	var bound := _submissions
	print("GODOT_SEED2_BOUND %s %d %d" % [challenge,_confirmed_generation,bound])
	print("GODOT_SEED2_ACK %s %s %d %d %d %d %d" % [
		challenge,_nonce,OS.get_process_id(),_prior,_confirmed_generation,_root_id,_vm_id])
	for _i in range(WAIT_SUBMISSIONS):
		if _mail.view()[3] or not await _submit_seed() or _mail.view()[3]:
			await _loop_refuse("loop_early_eof")
			return
	if not await _seed_postdraw("EOF") or _mail.view()[3]:
		await _loop_refuse("loop_eof_draw")
		return
	print("GODOT_SEED2_IDLE_EOF ",_submissions)
	start = Time.get_ticks_msec()
	var final := _mail.view()
	while not final[3] and Time.get_ticks_msec()-start < FIXTURE_WATCHDOG_MS:
		if not await _submit_seed():
			await _loop_refuse("loop_eof_frame")
			return
		final = _mail.view()
	if not final[3] or not await _join_exited():
		await _loop_refuse("loop_missing_eof")
		return
	if not final[4]:
		await _loop_refuse("trailing")
		return
	if FileAccess.get_file_as_string(_path) != _confirmed_packet or not _same_receiver():
		await _loop_refuse("final")
		return
	_disconnect_draw()
	_seed_gate.revoke()
	if not FileAccess.get_file_as_string(_path).ends_with(" other") or _seed_gate.observe_seed() != 0:
		await _loop_refuse("revoke")
		return
	print("GODOT_SEED2_DONE source_1162 no_post_seed_input")
	await _close_case(0)
