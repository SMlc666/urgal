extends SceneTree

# This script runs in an empty project, with no Urgal resources, shaders,
# views or renderer. Borrow the real global device on its owning thread;
# neither this witness nor Urgal owns or disposes that device.
var _mutex := Mutex.new()
var _result := {}


func _initialize() -> void:
	call_deferred("_run")


func _observe_worker(expected_id: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	var valid := RenderingServer.is_on_render_thread() and rd != null and rd.get_instance_id() == expected_id
	_mutex.lock()
	_result = {"valid": valid}
	_mutex.unlock()


func _run() -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or RenderingServer.is_on_render_thread():
		push_error("Engine-only control requires an actual separate-thread global RD")
		quit(2)
		return
	RenderingServer.call_on_render_thread(_observe_worker.bind(rd.get_instance_id()))
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		_mutex.lock()
		var result := _result.duplicate()
		_mutex.unlock()
		if not result.is_empty():
			if not result.valid:
				push_error("Engine-only global device owner did not match the render thread")
				quit(2)
				return
			print("GODOT_ENGINE_ONLY_EXIT_OWNER=PASS")
			quit(0)
			return
		await process_frame
	push_error("Engine-only render-thread callback did not complete")
	quit(2)
