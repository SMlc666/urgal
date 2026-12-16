extends "res://tests/kogado_hy/prove_hy_a01_seed_process_loop.gd"

## Private local graphical fixture; never linked to a game or hosted runner.
var _xid := 0
var _seed_vm: SR01ScriptVM
var _route_ready := false
var _draw_number := 0
var _graph_plan: Dictionary


func _seed_backend() -> String:
	return "x11"


func _initialize() -> void:
	if DisplayServer.get_name().to_lower() != "x11":
		quit(2)
		return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.unresizable = true
	root.size = Vector2i(640,480)
	root.position = Vector2i.ZERO
	call_deferred("_open_graphical_fixture")


func _open_graphical_fixture() -> void:
	await RenderingServer.frame_post_draw
	_xid = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if _xid <= 1 or root.size != Vector2i(640,480) or root.position != Vector2i.ZERO:
		quit(2)
		return
	print("GODOT_SEED2_WINDOW %d %d" % [OS.get_process_id(),_xid])
	super._initialize()


func _check_actor_batch(vm: SR01ScriptVM, decoded: Dictionary, test_writer := false) -> bool:
	# The authored route prepared PC1162; the next real draw owns the
	# *only* legacy callback entry in this aperture, not our local signal.
	if not test_writer or _route_ready or not _busy_refused() \
			or not _seed_gate.bind_legacy(RenderingServer.frame_post_draw,_legacy_fixture_callback):
		return _batch_fail("seed_graphical_legacy",0)
	_seed_vm = vm
	_outgoing = p.framebuffer.surface.image.duplicate()
	_graph_plan = decoded
	_route_ready = true
	return true


func _finish(code: int) -> void:
	if code != 0 or not _route_ready:
		await _loop_refuse("graphical_setup")
		return
	# No fixture input, gameplay processing or physical delivery after the
	# already settled seed. The owned host never moves the pointer or keys.
	p.set_process_input(false)
	p.set_process_unhandled_input(false)
	await RenderingServer.frame_post_draw
	_seed_gate.legacy_delivery.call_deferred() # Actual queued obsolete wrapper, not a fake draw.
	if _admitted_callbacks != 1 or not _seed_gate.fence() or not _drain(_seed_vm,_graph_plan):
		await _loop_refuse("graphical_drain")
		return
	_root_id = root.get_instance_id()
	_vm_id = _seed_vm.get_instance_id()
	_graph_plan = {}
	await super._finish(code)


func _same_receiver() -> bool:
	return super._same_receiver() and root.size == Vector2i(640,480) and root.position == Vector2i.ZERO \
		and _xid == DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)


func _seed_postdraw(phase: String) -> bool:
	# The test fixture continues real draw processing with the parent
	# withholding input/EOF. Unchanged gameplay pixels intentionally carry
	# no challenge: this is not image attribution to the newer generation.
	await RenderingServer.frame_post_draw
	if not _same_receiver() or RenderingServer.frame_post_draw.is_connected(_seed_gate.legacy_delivery) \
			or _admitted_callbacks != 1 or _seed_gate.legacy_skips() != 1:
		return false
	_draw_number += 1
	var generation := _prior if phase == "REQUEST" else _confirmed_generation
	print("GODOT_SEED2_DRAW %s %d %d %d" % [phase,_xid,generation,_draw_number])
	return true
