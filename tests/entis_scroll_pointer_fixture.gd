extends RefCounted
## File-backed generated Story using the ordinary launcher. The two authored
## controls are generated, then the viewport and Host Window process all
## input normally. Emulation events are not physical Android-device results.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const DIALOGUE := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
var _failures: Array[String] = []


func _check(ok: bool, note: String) -> void:
	if not ok:
		_failures.append(note)


static func _texture(dimensions: Vector2i, color: Color) -> ImageTexture:
	var image := Image.create_empty(dimensions.x, dimensions.y, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


# A container, not its attached child viewport, owns mouse hover. Enter
# from the parent so real BaseButton picking and delivery participate.
static func _press(view: Viewport, point: Vector2, device: int, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.device = device
	view.get_parent().get_viewport().push_input(event, true)


static func _motion(view: Viewport, point: Vector2, delta: Vector2, device: int, dragging := true) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.relative = delta
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if dragging else 0
	event.device = device
	view.get_parent().get_viewport().push_input(event, true)


static func _read(vm: VM, window: HOST.HostWindow) -> Array:
	var pending := vm.host.peek_last_command_for_window(window.get_instance_id())
	var command: Variant = vm.create_object("Command")
	if vm._dispatch_window_method(window, "GetCommand", [command, 0]) != 1:
		return []
	return [pending.get("source_sprite_id"), command.get_field("strID"),
		command.get_field("nNotification"), command.get_field("nParameter")]


func _exercise(view: Viewport, player: Variant, vertical: bool, touch: bool) -> void:
	var vm: VM = player.vm
	var window := vm.native_ui_host_window()
	if window == null:
		_check(false, "Generated Story did not enter its authored window")
		return
	var rail := vm.create_object("Sprite") as HOST.HostSprite
	var axis := "vert" if vertical else "horz"
	var source := "emulated" if touch else "mouse"
	var device := InputEvent.DEVICE_ID_EMULATION if touch else 0
	var label := "%s/%s" % [axis, source]
	var id := "AUTHORED_SCROLL_%s_%s" % [axis, source]
	var key := "scroll_%s_pos" % axis
	var direction := Vector2.DOWN if vertical else Vector2.RIGHT
	var cross := Vector2.RIGHT if vertical else Vector2.DOWN
	rail.create_sprite(0x04000001, 36 if vertical else 180, 180 if vertical else 36)
	rail.position = Vector2i(180, 120)
	rail.is_visible = true
	if vertical and touch:
		rail.rotation_degrees = 13.0
		rail.magnification = Vector2(0.9, 1.1)
	rail.fields.merge({"control_type": "scroll_bar", "form_item_id": id, "scroll_axis": axis,
		"scroll_%s_range" % axis: 100, key: 40, "scroll_normal_column":
			_texture(Vector2i(6, 160) if vertical else Vector2i(160, 6), Color.DARK_BLUE),
		"scroll_normal_bar": _texture(Vector2i(24, 18) if vertical else Vector2i(18, 24), Color.GOLD),
		"scroll_focus_column": _texture(Vector2i(12, 160) if vertical else Vector2i(160, 12), Color.BLUE)}, true)
	var other := vm.create_object("Sprite") as HOST.HostSprite
	other.create_sprite(0x04000001, rail.size.x, rail.size.y)
	other.position = rail.position
	other.rotation_degrees = rail.rotation_degrees
	other.magnification = rail.magnification
	other.is_visible = true
	var neighbor_id := "AUTHORED_NEIGHBOR"
	if vertical:
		other.fields = rail.fields.duplicate()
		other.fields.merge({"form_item_id": neighbor_id, key: 0,
			"scroll_normal_column": _texture(rail.size, Color.DARK_RED)}, true)
	else:
		other.is_button = true
		other.btn_id = neighbor_id
		other.btn_normal_tex = _texture(rail.size, Color.DARK_RED)
		other.btn_normal_img = other.btn_normal_tex.get_image()
	window.add_sprite(2, rail)
	# Same native depth. Earlier attachment gives the rail visual/input priority
	# only where it has a rail or thumb, not over the neighbor's whole body.
	window.add_sprite(2, other)
	player._sync_host_window_canvas()
	await view.get_tree().process_frame
	var wrapper: Control = player.host_sprite_controls.get(rail.get_instance_id())
	var slider := wrapper.get_node_or_null("NativeScroll") as Slider if wrapper != null else null
	var art := wrapper.get_node_or_null("NativeScrollArt") as Control if wrapper != null else null
	if slider == null or art == null or not slider.editable:
		_check(false, "Projected input control missing: " + label)
		window.detach_sprite(other)
		window.detach_sprite(rail)
		player._sync_host_window_canvas()
		return

	var knob: Rect2 = art.knob_rect
	var column: Rect2 = art.track_rect
	_check(Rect2(slider.position, slider.size) == column, "Godot theme moved the authored rail: " + label)
	var pose := art.get_global_transform_with_canvas()
	var visible := knob.get_center() - cross * 8.0
	_check(knob.has_point(visible) and not column.has_point(visible), "Thumb extends beyond the narrow authored rail")
	var offset := pose.basis_xform(direction * 44.0)
	_press(view, pose * visible, device, true)
	_check(slider.get_meta("native_drag_active", false), "Visible thumb outside rail must capture over neighbor: " + label)
	if touch:
		_check(int(rail.fields[key]) == 40 and not vm.host.has_pending_commands(), "Touch keeps its grasp point: " + label)
	_motion(view, pose * visible + offset, offset, device)
	_press(view, pose * visible + offset, device, false)
	var position := int(rail.fields[key])
	var received := _read(vm, window)
	_check(position > 40 and not slider.get_meta("native_drag_active", false)
		and received == [rail.get_instance_id(), id, 4, position] and not vm.host.has_pending_commands(),
		"Thumb drag must queue only its own latest tracking command and release: " + label)

	player._sync_host_window_canvas()
	await view.get_tree().process_frame
	var outside := (art.knob_rect as Rect2).get_center() + cross * 15.0
	_check(not art.knob_rect.has_point(outside) and not art.track_rect.has_point(outside), "Outside projected art")
	if not touch:
		_motion(view, pose * outside, pose * outside - (pose * visible + offset), device, false)
	_press(view, pose * outside, device, true)
	_press(view, pose * outside, device, false)
	received = _read(vm, window)
	var amount: int = int(other.fields.get(key, 0))
	var notification := 4 if vertical else 0
	_check(int(rail.fields[key]) == position and (not vertical or amount > 0)
		and received == [other.get_instance_id(), neighbor_id, notification, amount] and not vm.host.has_pending_commands(),
		"Empty part of overlapping form must reach its same-layer neighbor: %s got %s" % [label, str(received)])
	window.detach_sprite(other)
	player._sync_host_window_canvas()
	_press(view, pose * outside, device, true)
	_motion(view, pose * outside - offset, -offset, device)
	_press(view, pose * outside - offset, device, false)
	_check(int(rail.fields[key]) == position and not slider.get_meta("native_drag_active", false)
		and not vm.host.has_pending_commands(), "Blank form space must not capture a drag: " + label)

	slider.grab_focus()
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_DOWN if vertical else KEY_RIGHT
		event.physical_keycode = event.keycode
		event.pressed = pressed
		view.push_input(event, true)
	received = _read(vm, window)
	_check(int(rail.fields[key]) == position + 1 and received == [rail.get_instance_id(), id, 4, position + 1]
		and not vm.host.has_pending_commands(), "Native keyboard Range and authored direction remain intact: " + label)

	player._sync_host_window_canvas()
	var focused_track: Rect2 = art.track_rect
	var new_art := focused_track.get_center() - direction * 56.0 + cross * 5.0
	_check(art.visual_state == "focus" and focused_track.has_point(new_art) and not column.has_point(new_art)
		and not art.knob_rect.has_point(new_art), "A different focus skin paints beyond the normal rail")
	_press(view, pose * new_art, device, true)
	_press(view, pose * new_art, device, false)
	received = _read(vm, window)
	var after_click := int(rail.fields[key])
	_check(after_click < position and received == [rail.get_instance_id(), id, 4, after_click]
		and not vm.host.has_pending_commands(), "Pick the visible rail variant, not the normal fallback bounds: " + label)
	window.detach_sprite(rail)
	player._sync_host_window_canvas()


func run(tree: SceneTree) -> Array[String]:
	var temp := DirAccess.create_temp("urgal-entis-scroll-pointer")
	if temp == null or not DIALOGUE.write(temp.get_current_dir().path_join("game")):
		return ["Write a generated Entis Story"]
	var container := SubViewportContainer.new()
	container.size = Vector2(800, 600)
	tree.root.add_child(container)
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	container.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		var player: Variant = launcher.active_player
		for i in 12:
			await tree.process_frame
			if player.vm != null and player.vm.cooperative_yield_requested:
				break
		if player.vm != null and player.vm.cooperative_yield_requested:
			player.set_process(false)
			var now: int = player.vm.cooperative_sleep_deadline_usec + 1
			player.run_runtime_frame(0.0, now)
			player.run_runtime_frame(0.0, now)
			for vertical: bool in [false, true]:
				for touch: bool in [false, true]:
					await _exercise(view, player, vertical, touch)
		else:
			_check(false, "Generated Story did not reach a cooperative wait")
		launcher.stop_game()
	else:
		_check(false, "Open the generated Story in the ordinary launcher")
	container.free()
	return _failures
