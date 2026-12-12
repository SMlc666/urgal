extends SceneTree

const Adv = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const TestSupport = preload("res://tests/test_support.gd")

const VOICE_PAGE := "ID_PAGE_VOICE_DETAILS"
const VOICE_FUNCTION := "ConfigWindow::voiceDetails"
const CONFIG_FUNCTION := "ConfigWindow::run"


class MotionProbe extends Adv:
	var phase := ""
	var readings: Dictionary = {"open": [], "close": []}
	var _recording := false
	var _projections := 0
	var _projection_usec := 0

	func _process(delta: float) -> void:
		if phase.is_empty():
			super._process(delta)
			return
		_projections = 0
		_projection_usec = 0
		_recording = true
		var start := Time.get_ticks_usec()
		super._process(delta)
		var elapsed := Time.get_ticks_usec() - start
		_recording = false
		if _projections > 0:
			readings[phase].append(Vector3i(_projections, _projection_usec, elapsed))

	func _sync_host_window_canvas() -> bool:
		if not _recording:
			return super._sync_host_window_canvas()
		_projections += 1
		var start := Time.get_ticks_usec()
		var synced := super._sync_host_window_canvas()
		_projection_usec += Time.get_ticks_usec() - start
		return synced


var _player: MotionProbe
var _save_dir := ""
var _hashes: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var game_dir := TestSupport.resolve_game_dir(args)
	if game_dir.is_empty():
		await _finish("Pass the original read-only game directory after --")
		return
	for rel_path in ["system/yosuga.csx", "system/frame.noa", "system/option.noa", "data1.noa"]:
		var path := game_dir.path_join(rel_path)
		var digest := FileAccess.get_sha256(path)
		if digest.is_empty():
			await _finish("Could not hash original asset %s" % rel_path)
			return
		_hashes[path] = digest

	# Match the ordinary production player entry point with a probe script
	# that counts projection calls but delegates every runtime method.
	var node := load("res://scenes/adv_player.tscn").instantiate() as Control
	node.set_script(MotionProbe)
	_player = node as MotionProbe
	_player.game_dir = game_dir
	_player.start_in_title = false
	_player.start_scenario = "00_Z000"
	_save_dir = TestSupport.configure_player_saves(_player, "story_window_frame_batch")
	Engine.max_fps = 60
	root.add_child(_player)
	for frame in range(720):
		await process_frame
		if _is_in("AdvScreen::hitret") and _player.host.is_waiting_input and _button("ID_CONFIG") != null:
			break
	if not _is_in("AdvScreen::hitret") or not TestSupport.uses_isolated_saves(_player.host, _save_dir) or not _click("ID_CONFIG"):
		await _finish("Original Story ID_CONFIG was not interactive at its first wait")
		return
	for frame in range(360):
		await process_frame
		if _is_in(CONFIG_FUNCTION) and _button("ID_VOICE_DETAILS") != null:
			break
	if not _is_in(CONFIG_FUNCTION):
		await _finish("Original CSX ConfigWindow::run did not open")
		return

	var include_close := args.has("--measure-close")
	for cycle in range(3 if include_close else 1):
		_player.phase = "open"
		if not _click("ID_VOICE_DETAILS"):
			await _finish("Original ID_VOICE_DETAILS was not clickable (cycle %d)" % cycle)
			return
		var voice_open := false
		var animated_open := false
		for frame in range(360):
			await process_frame
			var page := _voice_page()
			if page != null and _is_in(VOICE_FUNCTION):
				animated_open = animated_open or page.is_activating
				var wrapper: Control = _player.host_sprite_controls.get(page.get_instance_id(), null)
				if not page.is_activating and page.transparency == 0 and wrapper != null and wrapper.is_visible_in_tree():
					voice_open = true
					break
		if not voice_open or not animated_open or _player.vm.native_modal_surface(_player.vm.front_native_modal_frame()) != _voice_page():
			await _finish("Native voice details did not animate to a visible page (cycle %d, open=%s, animated=%s, VM=%s)" % [cycle, voice_open, animated_open, _player.vm.last_error])
			return
		if not include_close:
			_player.phase = ""
			break
		var opened_page := _voice_page()
		var outgoing_id := opened_page.get_instance_id() if opened_page != null else -1
		_player.phase = "close"
		_send_cancel()
		var voice_closed := false
		var fade_steps: Dictionary = {}
		var previous_alpha := 256
		var first_alpha := -1
		for frame in range(360):
			await process_frame
			var page := _voice_page()
			if page != null and page.is_activating:
				var wrapper: Control = _player.host_sprite_controls.get(page.get_instance_id(), null)
				var outgoing_button := _button("ID_SORA")
				var parent_button := _button("ID_VOICE_DETAILS")
				if (
					page.get_instance_id() != outgoing_id or wrapper == null or not wrapper.is_visible_in_tree()
					or outgoing_button == null or not outgoing_button.disabled
					or outgoing_button.mouse_filter != Control.MOUSE_FILTER_IGNORE
					or outgoing_button.focus_mode != Control.FOCUS_NONE
					or parent_button == null or not parent_button.disabled
				):
					await _finish("closing must project the same outgoing page while both native form input paths remain protected")
					return
				var alpha := roundi(wrapper.modulate.a * 256.0)
				if first_alpha < 0:
					first_alpha = alpha
				if first_alpha <= 0 or alpha > previous_alpha:
					await _finish("closing opacity flashed or reversed during the original fade (%d -> %d)" % [previous_alpha, alpha])
					return
				previous_alpha = alpha
				fade_steps[alpha] = true
			if not _is_in(VOICE_FUNCTION) and page == null and _is_in(CONFIG_FUNCTION):
				voice_closed = true
				break
		if not voice_closed or fade_steps.size() < 2:
			await _finish("Native voice details did not present intermediate closing opacity (cycle %d, closed=%s, projected_values=%d, VM=%s)" % [cycle, voice_closed, fade_steps.size(), _player.vm.last_error])
			return
		var returned_button := _button("ID_VOICE_DETAILS")
		if _player.host_sprite_controls.has(outgoing_id) or returned_button == null or returned_button.disabled:
			await _finish("closing must retire the outgoing projection and re-enable the parent configurator")
			return
		print("FADE cycle=%d initial_alpha_256=%d last_active_alpha_256=%d distinct_steps=%d" % [cycle, first_alpha, previous_alpha, fade_steps.size()])
		_player.phase = ""
		await process_frame

	var has_duplicate := false
	var phases: Array = ["open", "close"] if include_close else ["open"]
	for phase: String in phases:
		var group: Array = _player.readings[phase]
		if group.is_empty():
			await _finish("No %s frames were measured" % phase)
			return
		var projections: Array[int] = []
		var projection_time: Array[int] = []
		var tick_time: Array[int] = []
		var duplicate_frames := 0
		for data: Vector3i in group:
			projections.append(data.x)
			projection_time.append(data.y)
			tick_time.append(data.z)
			duplicate_frames += 1 if data.x > 1 else 0
		projection_time.sort()
		tick_time.sort()
		has_duplicate = has_duplicate or duplicate_frames > 0
		print("MEASURE %s frames=%d max_projections=%d duplicate_frames=%d median_projection_us=%d p95_projection_us=%d median_process_us=%d p95_process_us=%d" % [
			phase, group.size(), projections.max(), duplicate_frames, _percentile(projection_time, 0.5), _percentile(projection_time, 0.95),
			_percentile(tick_time, 0.5), _percentile(tick_time, 0.95),
		])
	if has_duplicate and not args.has("--allow-duplicate-projections"):
		await _finish("a Story process tick projected the HostWindow more than once")
		return
	await _finish("")


func _is_in(name: String) -> bool:
	return _player.vm != null and _player._native_stack_contains(name)


func _window() -> Host.HostWindow:
	if _player.vm == null or _player.vm.data_vars.size() <= 4:
		return null
	return _player.vm.data_vars[4].get("value") as Host.HostWindow


func _voice_page() -> Host.HostSprite:
	var window := _window()
	return _find_sprite(window.root_sprites, VOICE_PAGE, true) if window != null else null


func _button(id: String) -> TextureButton:
	var window := _window()
	var sprite := _find_sprite(window.root_sprites, id, false) if window != null else null
	var wrapper: Control = _player.host_sprite_controls.get(sprite.get_instance_id(), null) if sprite != null else null
	return wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null


func _find_sprite(sprites: Array, id: String, is_page: bool) -> Host.HostSprite:
	for sprite: Host.HostSprite in sprites:
		if (is_page and sprite.fields.get("form_page_id") == id) or (not is_page and sprite.btn_id == id):
			return sprite
		var child := _find_sprite(sprite.children, id, is_page)
		if child != null:
			return child
	return null


func _click(id: String) -> bool:
	var button := _button(id)
	if button == null or not button.is_visible_in_tree() or button.disabled:
		return false
	var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)
	return true


func _send_cancel() -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.pressed = pressed
		root.push_input(event, true)


func _percentile(values: Array[int], percentile: float) -> int:
	return values[clampi(ceili(values.size() * percentile) - 1, 0, values.size() - 1)]


func _finish(error: String) -> void:
	if is_instance_valid(_player):
		_player._shutdown_runtime_session()
		_player.free()
		await process_frame
		await create_timer(0.25).timeout
		TestSupport.remove_test_saves(_save_dir)
	for path: String in _hashes:
		if FileAccess.get_sha256(path) != _hashes[path]:
			error += " original input changed: %s" % path.get_file()
	if not error.is_empty():
		printerr("FAIL ", error)
		quit(1)
		return
	print("PASS original Story Voice Details projection fixture; source hashes unchanged")
	quit(0)
