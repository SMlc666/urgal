extends SceneTree
## Ordinary file-backed CSX and actual native GUI input. A different fixture
## case changes authored availability, focus or command continuation; there
## is no injected command, alternative input runtime or capture observer.
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const CSX_VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const CSX_HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const ENTIS_COMPARE := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const GENERATED_MODAL_FUNCTIONS := PROGRAM.GENERATED_MODAL_FUNCTIONS
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _wait_discovery_offer(player: Variant) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var offer := ENTIS_COMPARE.observe_title_actions(player)
		if not offer.is_empty():
			return offer
	return {}


static func _native_focus_fixture_button(player: Variant, form: CSX_HOST.HostSprite, id: String) -> TextureButton:
	var source := form.find_sprite_item(id) if form != null else null
	var wrapper := player.host_sprite_controls.get(source.get_instance_id()) as Control if source != null else null
	return wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null


func _exercise_native_button_focus_loss(device: String, notification: int, mode := "release") -> void:
	var temp := DirAccess.create_temp("urgal-entis-button-focus")
	var label := "%s/%d/%s" % [device, notification, mode]
	if temp == null or not PROGRAM._write_staged_input_bundle(temp.get_current_dir(), "both", false, false):
		_check(false, "Generated Title controls need a file-backed fixture: " + label)
		return
	var folder := temp.get_current_dir()
	if mode in ["disable", "detach"]:
		PROGRAM._write_discovery_fixture(folder.path_join("game/system/yosuga.csx"), false, "title", false, true, -1, -1, true, "", false, mode)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.path_join("saves")
	root.size = Vector2i(1280, 800)
	root.add_child(launcher)
	if not launcher.boot_game_dir(folder.path_join("game")).ok:
		_check(false, "Ordinary generated Title must launch: " + label)
		launcher.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as CSX_VM
	var host := player.host as CSX_HOST
	var form := vm.data_by_name.get("form") as CSX_HOST.HostSprite
	if mode not in ["disable", "detach"]:
		await _wait_discovery_offer(player)
	var button: TextureButton
	var limit := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < limit:
		await process_frame
		button = _native_focus_fixture_button(player, form, "ID_CONFIG")
		if button != null and button.is_visible_in_tree() and not button.disabled and vm.cooperative_sleep_deadline_usec > 0:
			break
	if button == null or not button.is_visible_in_tree() or button.disabled:
		_check(false, "Actual authored Config button must be projected: " + label)
	else:
		player.set_process(false)
		var initial_modal := vm.front_native_modal_frame(false)
		var window := vm.native_ui_host_window()
		var clock := [maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1]
		var tick := func():
			for i in range(5):
				clock[0] += 16667
				player.run_runtime_frame(0.016667, clock[0])
		var input := func(point: Vector2, pressed: bool):
			if device == "keyboard":
				var event := InputEventKey.new()
				event.keycode = KEY_ENTER
				event.physical_keycode = KEY_ENTER
				event.pressed = pressed
				root.push_input(event, true)
			elif device == "touch":
				var event := InputEventScreenTouch.new()
				event.index = 0
				event.position = point
				event.pressed = pressed
				root.push_input(event, true)
			else:
				if pressed:
					var move := InputEventMouseMotion.new()
					move.position = point
					root.push_input(move, true)
				var event := InputEventMouseButton.new()
				event.position = point
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = pressed
				event.device = InputEvent.DEVICE_ID_EMULATION if device == "emulated" else 0
				root.push_input(event, true)
		var point := button.get_global_rect().get_center()
		if device == "keyboard":
			button.grab_focus()
		var counts := [0, 0]
		button.pressed.connect(func(): counts[0] += 1)
		button.button_up.connect(func(): counts[1] += 1)
		input.call(point, true)
		_check(button.is_pressed() and host.pending_command_count() == 0,
			"Real physical press must arm the button without dispatch: %s hovered=%s wanted=%s point=%s" % [label, root.gui_get_hovered_control(), button.get_path(), point])
		if mode == "committed":
			input.call(point, false)
			_check(host.pending_command_count() == 1 and counts[0] == 1, "Completed input is already queued before focus revocation")
		if mode == "blocked":
			button.set_block_signals(true)
		if mode in ["disable", "detach"]:
			tick.call()
			await process_frame
			_check(host.pending_command_count() == 0 and (not is_instance_valid(button) if mode == "detach" else button.disabled),
				"Ordinary authored continuation must retire its pressed control before focus loss: " + label)
		root.propagate_notification(notification)
		root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN if notification == Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT else Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		if mode == "blocked":
			_check(button.is_blocking_signals(), "Focus grab cancellation preserves an existing caller signal block")
			button.set_block_signals(false)
		if mode == "committed":
			_check(host.pending_command_count() == 1 and counts[0] == 1,
				"Focus revocation must not erase an already-completed actual click")
			tick.call()
			_check(vm.front_native_modal_frame(false) != initial_modal, "Completed pre-focus click must reach the ordinary continuation")
		else:
			if mode not in ["disable", "detach"]:
				_check(not button.is_pressed(), "Focus loss must retire the old native button grab: " + label)
				if device == "keyboard" and notification == Node.NOTIFICATION_APPLICATION_FOCUS_OUT:
					_check(button.has_focus() and window.focused_sprite == form.find_sprite_item("ID_CONFIG"),
						"Canceling a physical key must preserve the authored keyboard focus")
				if notification == Node.NOTIFICATION_APPLICATION_FOCUS_OUT:
					_check(counts == [0, 0], "Application grab reset must not emit a synthetic press or button-up: " + label)
			if mode != "missing_release":
				input.call(point, false)
			var stale := host.pending_command_count()
			tick.call()
			await process_frame
			var still_title: bool = player._native_stack_contains("Title") and not player._native_stack_contains(GENERATED_MODAL_FUNCTIONS["config"]) and not player._native_stack_contains(GENERATED_MODAL_FUNCTIONS["continue"])
			_check(stale == 0 and still_title and (mode == "detach" or vm.front_native_modal_frame(false) == initial_modal)
				and host.pending_command_count() == 0 and counts[0] == 0,
				"Focus loss must not complete an old physical Config press: %s (queued %d)" % [label, stale])
			if still_title:
				var fresh_form := vm.data_by_name.get("popup") as CSX_HOST.HostSprite if mode == "detach" else form
				var fresh_id := "ID_CONTINUE" if mode in ["disable", "missing_release"] else "ID_CONFIG"
				var fresh := _native_focus_fixture_button(player, fresh_form, fresh_id)
				_check(fresh != null and fresh.is_visible_in_tree() and not fresh.disabled,
					"An authored surviving/replacement control remains available: " + label)
				if fresh != null and fresh.is_inside_tree() and not fresh.disabled:
					var fresh_point := fresh.get_global_rect().get_center()
					if device == "keyboard":
						fresh.grab_focus()
					input.call(fresh_point, true)
					input.call(fresh_point, false)
					_check(host.pending_command_count() == 1, "A fresh ordinary press must submit its command: " + label)
					tick.call()
					await process_frame
					var modal := vm.front_native_modal_frame(false)
					var expected: String = GENERATED_MODAL_FUNCTIONS["continue" if fresh_id == "ID_CONTINUE" else "config"]
					_check(modal != null and modal.name == expected, "Fresh press must reach its actual authored continuation: " + label)
	launcher.stop_game()
	launcher.free()


static func _focus_fixture_mouse(view: Viewport, point: Vector2, pressed: bool, device := 0) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.device = device
	view.push_input(event, true)


static func _focus_fixture_touch(view: Viewport, point: Vector2, pressed: bool, index := 0) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = point
	event.pressed = pressed
	view.push_input(event, true)


func _exercise_internal_button_release(mode: String) -> void:
	var temp := DirAccess.create_temp("urgal-entis-internal-release")
	if temp == null or not PROGRAM._write_staged_input_bundle(temp.get_current_dir(), "both", false, false):
		_check(false, "Internal release needs generated Title fixture: " + mode)
		return
	var view: Viewport = root
	var child := mode != "wm_root"
	if child:
		view = SubViewport.new()
		view.size = Vector2i(800, 600)
		root.add_child(view)
	else:
		root.size = Vector2i(1280, 800)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Normal generated Title must launch: " + mode)
		launcher.free()
		if child:
			view.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as CSX_VM
	var host := player.host as CSX_HOST
	var form := vm.data_by_name.get("form") as CSX_HOST.HostSprite
	await _wait_discovery_offer(player)
	var button := _native_focus_fixture_button(player, form, "ID_CONFIG")
	if button == null or button.disabled or not button.is_visible_in_tree():
		_check(false, "Internal release needs actual projected Config: " + mode)
	else:
		player.set_process(false)
		var point := button.get_global_rect().get_center()
		var hover := InputEventMouseMotion.new()
		hover.position = point
		hover.global_position = point
		if not child:
			Input.parse_input_event(hover)
			Input.flush_buffered_events()
		view.push_input(hover, true)
		var signal_count := [0]
		button.pressed.connect(func(): signal_count[0] += 1)
		var initial_modal := vm.front_native_modal_frame(false)
		var clock := [maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1]
		var tick := func():
			for i in range(5):
				clock[0] += 16667
				player.run_runtime_frame(0.016667, clock[0])
		if mode.begins_with("wm"):
			var mixed := mode == "wm_child_mixed"
			_focus_fixture_mouse(view, point, true, InputEvent.DEVICE_ID_EMULATION if mixed else 0)
			if mixed:
				_focus_fixture_touch(view, point, true)
			_check(button.is_pressed() and view.gui_get_hovered_control() == button
				and (not child or Rect2(Vector2.ZERO, button.size).has_point(button.get_local_mouse_position()))
				and host.pending_command_count() == 0, "WM release needs a real held native mouse grab: " + mode)
			for pressed in [true, false]:
				var unrelated := InputEventKey.new()
				unrelated.keycode = KEY_Z
				unrelated.physical_keycode = KEY_Z
				unrelated.pressed = pressed
				view.push_input(unrelated, true)
			_check(not view.is_input_handled() and host.pending_command_count() == 0, "Unrelated key must remain unhandled: " + mode)
			var focused := button.has_focus()
			var authored_focus := vm.native_ui_host_window().focused_sprite
			view.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			view.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			if mixed:
				_check(not focused or (button.has_focus() and vm.native_ui_host_window().focused_sprite == authored_focus),
					"Retiring a lingering raw touch keeps existing authored and native focus")
			var queued := host.pending_command_count()
			print("Generated WM native signals %d, authored commands %d (%s)" % [signal_count[0], queued, mode])
			_check(queued == 0 and not button.is_pressed(), "Engine-internal mouse release must not commit an authored command: " + mode)
			tick.call()
			_check(vm.front_native_modal_frame(false) == initial_modal, "No Config may reopen through a synthetic release: " + mode)
			if vm.front_native_modal_frame(false) == initial_modal:
				view.push_input(hover, true)
				if mixed:
					_focus_fixture_touch(view, point, true, 1)
					_focus_fixture_touch(view, point, false, 0)
					_check(button.is_pressed() and host.pending_command_count() == 0,
						"Late old raw release cannot complete the new contact")
					_focus_fixture_touch(view, point, false, 1)
				else:
					_focus_fixture_mouse(view, point, true)
					_focus_fixture_mouse(view, point, false)
		elif mode == "programmatic":
			button.pressed.emit()
		else:
			_focus_fixture_mouse(view, point, true, InputEvent.DEVICE_ID_EMULATION)
			_focus_fixture_touch(view, point, true)
			_check(button.is_pressed() and host.pending_command_count() == 0, "Touch stream must hold the actual button")
			if mode == "mixed_raw_first":
				_focus_fixture_touch(view, point, false)
				_focus_fixture_mouse(view, point, false, InputEvent.DEVICE_ID_EMULATION)
			else:
				_focus_fixture_mouse(view, point, false, InputEvent.DEVICE_ID_EMULATION)
				_focus_fixture_touch(view, point, false)
		if vm.front_native_modal_frame(false) == initial_modal:
			var receipt := host.peek_command_for_window(vm.native_ui_host_window().get_instance_id())
			_check(host.pending_command_count() == 1 and receipt.get("id") == "ID_CONFIG",
				"Real fresh or independent activation must queue one actual command: " + mode)
			tick.call()
			await process_frame
			var modal := vm.front_native_modal_frame(false)
			_check(modal != null and modal.name == GENERATED_MODAL_FUNCTIONS["config"],
				"Real activation must reach the authored Config continuation: " + mode)
	launcher.stop_game()
	launcher.free()
	if child:
		view.free()


# Authored Enable/SetVisible/SetFocus can retire a physical gesture without
# any OS focus notification and while retaining the same projected Control.
func _exercise_native_button_reavailability(mode: String, source: String, late: bool) -> void:
	var folder := DirAccess.create_temp("urgal-entis-button-reavailability")
	var label := "%s/%s/%s" % [mode, source, "late" if late else "missing"]
	if folder == null or not PROGRAM._write_staged_input_bundle(folder.get_current_dir(), "both", false, false):
		_check(false, "Reavailability needs generated Title fixture: " + label)
		return
	var game := folder.get_current_dir().path_join("game")
	PROGRAM._write_discovery_fixture(game.path_join("system/yosuga.csx"), false, "title", false, true, -1, -1, true, "", false, mode)
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = folder.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(game).ok:
		_check(false, "Normal generated Title must launch: " + label)
		view.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as CSX_VM
	var host := player.host as CSX_HOST
	var form := vm.data_by_name.get("form") as CSX_HOST.HostSprite
	var button: TextureButton
	var limit := Time.get_ticks_msec() + 1000
	while Time.get_ticks_msec() < limit:
		await process_frame
		button = _native_focus_fixture_button(player, form, "ID_CONFIG")
		if button != null and button.is_visible_in_tree() and not button.disabled and vm.cooperative_sleep_deadline_usec > 0:
			break
	if button == null or not button.is_visible_in_tree() or button.disabled:
		_check(false, "Actual authored Config button must be projected: " + label)
	else:
		player.set_process(false)
		var point := button.get_global_rect().get_center()
		var hover := InputEventMouseMotion.new()
		hover.position = point
		hover.global_position = point
		view.push_input(hover, true)
		var accept_key := func(pressed: bool):
			var event := InputEventKey.new()
			event.keycode = KEY_ENTER
			event.physical_keycode = KEY_ENTER
			event.pressed = pressed
			view.push_input(event, true)
		if source == "keyboard":
			button.grab_focus()
			accept_key.call(true)
		elif source == "mouse":
			_focus_fixture_mouse(view, point, true)
		else:
			if source == "mixed":
				_focus_fixture_mouse(view, point, true, InputEvent.DEVICE_ID_EMULATION)
			_focus_fixture_touch(view, point, true, 0)
		_check(button.is_pressed() and host.pending_command_count() == 0 and (mode != "focus_return" or button.has_focus()), "Real first press must arm the actual button: " + label)
		var original_id := button.get_instance_id()
		var advance_sleep := func():
			var next := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1
			for i in range(5):
				next += 16667
				player.run_runtime_frame(0.016667, next)
		advance_sleep.call()
		await process_frame
		var retired := false
		if is_instance_valid(button):
			if mode == "disable_reenable":
				retired = button.disabled
			elif mode == "focus_return":
				var other := _native_focus_fixture_button(player, form, "ID_CONTINUE")
				retired = not button.has_focus() and button.is_visible_in_tree() and not button.disabled and other != null and other.has_focus() and vm.native_ui_host_window().focused_sprite == form.find_sprite_item("ID_CONTINUE")
			else:
				retired = not button.is_visible_in_tree()
		_check(retired and host.pending_command_count() == 0 and not button.is_pressed(),
			"Actual authored disable/hide/focus transfer must retire the physical grab: " + label)
		advance_sleep.call()
		await process_frame
		button = _native_focus_fixture_button(player, form, "ID_CONFIG")
		_check(button != null and button.get_instance_id() == original_id and button.is_visible_in_tree() and not button.disabled and host.pending_command_count() == 0 and (mode != "focus_return" or (button.has_focus() and vm.native_ui_host_window().focused_sprite == form.find_sprite_item("ID_CONFIG"))),
			"Actual authored same button must become eligible again: " + label)
		if button != null and not button.disabled and button.is_visible_in_tree():
			_focus_fixture_touch(view, point, true, 1)
			var fresh_pressed := button.is_pressed()
			if late:
				if source == "keyboard":
					button.grab_focus()
					accept_key.call(false)
				elif source == "mouse":
					_focus_fixture_mouse(view, point, false)
				else:
					_focus_fixture_touch(view, point, false, 0)
					if source == "mixed":
						_focus_fixture_mouse(view, point, false, InputEvent.DEVICE_ID_EMULATION)
			var after_late_release := button.is_pressed()
			var stale := host.pending_command_count()
			_focus_fixture_touch(view, point, false, 1)
			print("Generated button reavailability %s: fresh_pressed=%s after_late=%s stale=%d fresh=%d" % [label, fresh_pressed, after_late_release, stale, host.pending_command_count()])
			_check(fresh_pressed and after_late_release and stale == 0 and host.pending_command_count() == 1,
				"Only the fresh raw contact may commit the same ordinary button: " + label)
			advance_sleep.call()
			await process_frame
			var modal := vm.front_native_modal_frame(false)
			_check(modal != null and modal.name == GENERATED_MODAL_FUNCTIONS["config"],
				"Fresh native touch reaches the authored Config continuation: " + label)
	launcher.stop_game()
	view.free()


# The ordinary generated Title consumes Config but retains its projected
# form. Completion, not a hidden/replaced widget, must retire a gesture.
func _exercise_completed_same_button(first_raw: bool, late: bool, next_frame: bool, canceled := false) -> void:
	var temp := DirAccess.create_temp("urgal-entis-repeat-button")
	var label := "%s/%s/%s" % ["canceled" if canceled else ("raw_first" if first_raw else "emulated_first"), "late" if late else "missing", "frame" if next_frame else "same_frame"]
	if temp == null or not PROGRAM._write_staged_input_bundle(temp.get_current_dir(), "both", false, false):
		_check(false, "Repeat button needs generated Title fixture: " + label)
		return
	var game := temp.get_current_dir().path_join("game")
	PROGRAM._write_discovery_fixture(game.path_join("system/yosuga.csx"), true, "title", false, true, -1, -1, true)
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(game).ok:
		_check(false, "Ordinary repeat Title must launch: " + label)
		view.free()
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as CSX_VM
	var host := player.host as CSX_HOST
	var form := vm.data_by_name.get("form") as CSX_HOST.HostSprite
	await _wait_discovery_offer(player)
	var button := _native_focus_fixture_button(player, form, "ID_CONFIG")
	if button == null or button.disabled or not button.is_visible_in_tree():
		_check(false, "Repeat requires actual available Config: " + label)
	else:
		player.set_process(false)
		var point := button.get_global_rect().get_center()
		var hover := InputEventMouseMotion.new()
		hover.position = point
		hover.global_position = point
		view.push_input(hover, true)
		var counts := [0, 0, 0]
		var native_events: Array[String] = []
		button.pressed.connect(func():
			counts[0] += 1
			native_events.append("pressed"))
		button.button_up.connect(func():
			counts[1] += 1
			native_events.append("up"))
		button.button_down.connect(func():
			counts[2] += 1
			native_events.append("down"))
		var clock := [maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1]
		var tick := func():
			for i in range(5):
				clock[0] += 16667
				player.run_runtime_frame(0.016667, clock[0])
		var initial_modal := vm.front_native_modal_frame(false)
		_focus_fixture_mouse(view, point, true, InputEvent.DEVICE_ID_EMULATION)
		_focus_fixture_touch(view, point, true, 0)
		_check(button.is_pressed() and host.pending_command_count() == 0, "Actual mixed first gesture arms the retained button: " + label)
		if canceled:
			var release := InputEventMouseButton.new()
			release.position = point
			release.global_position = point
			release.button_index = MOUSE_BUTTON_LEFT
			release.device = InputEvent.DEVICE_ID_EMULATION
			release.pressed = false
			release.canceled = true
			view.push_input(release, true)
		elif first_raw:
			_focus_fixture_touch(view, point, false, 0)
		else:
			_focus_fixture_mouse(view, point, false, InputEvent.DEVICE_ID_EMULATION)
		if canceled:
			_check(host.pending_command_count() == 0 and counts[1] == 1 and counts[2] == 1 and (native_events == ["down", "up"] or native_events == ["down", "pressed", "up"]), "Canceled ordinary release must author no command: %s %s" % [label, native_events])
		else:
			_check(host.pending_command_count() == 1 and counts == [1, 1, 1] and native_events == ["down", "pressed", "up"], "Real first click must emit one ordered native down/pressed/up and author command: %s %s" % [label, native_events])
		var first_counts := counts.duplicate()
		var first_events := native_events.duplicate()
		tick.call()
		if next_frame:
			await process_frame
		_check(vm.front_native_modal_frame(false) == initial_modal and host.pending_command_count() == 0 and _native_focus_fixture_button(player, form, "ID_CONFIG") == button and button.is_visible_in_tree() and not button.disabled,
			"First authored command consumed without replacing or disabling the same button: " + label)
		_focus_fixture_touch(view, point, true, 1)
		var fresh_pressed := button.is_pressed()
		if late:
			if first_raw:
				_focus_fixture_mouse(view, point, false, InputEvent.DEVICE_ID_EMULATION)
			else:
				_focus_fixture_touch(view, point, false, 0)
		var after_late := button.is_pressed()
		var stale := host.pending_command_count()
		_focus_fixture_touch(view, point, false, 1)
		var fresh := host.pending_command_count()
		print("Generated repeated same button %s: fresh_pressed=%s after_late=%s stale=%d fresh=%d native=%s order=%s" % [label, fresh_pressed, after_late, stale, fresh, counts, native_events])
		_check(fresh_pressed and after_late and stale == 0 and fresh == 1 and counts == [first_counts[0] + 1, 2, 2] and native_events == first_events + ["down", "pressed", "up"],
			"Completed prior gesture cannot steal fresh same-control action or native signals: " + label)
		tick.call()
		_check(host.pending_command_count() == 0 and vm.front_native_modal_frame(false) == initial_modal, "Second authored command also consumed by same Title loop: " + label)
	launcher.stop_game()
	view.free()


func _exercise_native_button_focus_loss_cases() -> void:
	for device: String in ["mouse", "keyboard", "emulated", "touch"]:
		await _exercise_native_button_focus_loss(device, Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _exercise_native_button_focus_loss("mouse", Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	for mode: String in ["missing_release", "committed", "disable", "detach", "blocked"]:
		await _exercise_native_button_focus_loss("mouse", Node.NOTIFICATION_APPLICATION_FOCUS_OUT, mode)


func _exercise_internal_button_release_cases() -> void:
	for mode: String in ["wm_child", "wm_root", "wm_child_mixed", "programmatic", "mixed_emulated_first", "mixed_raw_first"]:
		await _exercise_internal_button_release(mode)
	for mode: String in ["disable_reenable", "hide_reshow", "focus_return"]:
		for source: String in ["raw", "mixed", "keyboard", "mouse"]:
			for late: bool in [false, true]:
				await _exercise_native_button_reavailability(mode, source, late)
	for first_raw: bool in [false, true]:
		for late: bool in [false, true]:
			for next_frame: bool in [false, true]:
				await _exercise_completed_same_button(first_raw, late, next_frame)
	for late: bool in [false, true]:
		for next_frame: bool in [false, true]:
			await _exercise_completed_same_button(false, late, next_frame, true)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args == PackedStringArray(["--native-button-focus-loss"]):
		await _exercise_native_button_focus_loss_cases()
	if args.is_empty() or args == PackedStringArray(["--native-internal-button-release"]):
		await _exercise_internal_button_release_cases()
	if not args.is_empty() and args not in [PackedStringArray(["--native-button-focus-loss"]), PackedStringArray(["--native-internal-button-release"])]:
		quit(2)
		return
	if failures == 0:
		print("PASS entis_native_button_lifecycle: ordinary application/window/authored focus, availability, genuine mixed input and completed/canceled releases")
	quit(1 if failures else 0)
