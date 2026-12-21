extends SceneTree

const CpuText = preload("res://engines/entis_gls/generated/scripts/native_window_text_readback.gd")
const CpuBitmap = preload("res://engines/entis_gls/generated/scripts/native_bitmap_compositor.gd")
## Drive one authored title action; the hosted player attests the scene boundaries.
const CHOOSER := preload("res://scenes/urgal_main.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _finish(host: UrgalLauncher, status: int) -> void:
	host.stop_game()
	quit(status)

static func _find_controls(player: Variant, sprites: Array, id: String, out: Array[TextureButton]) -> void:
	for sprite: Variant in sprites:
		if sprite.is_button and sprite.btn_id == id and player._can_deliver_native_sprite_input(sprite):
			var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control
			var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null
			if button != null and button.is_visible_in_tree() and not button.disabled:
				out.append(button)
		_find_controls(player, sprite.children, id, out)

# Opt-in port exploration only. Keep the ordinary authored driver below.
# A snapshot names only the controls supported by this exact profile.
const TITLE_DISCOVERY := {"config": "ID_CONFIG", "continue": "ID_CONTINUE"}


static func observe_title_actions(player: Variant) -> Dictionary:
	if not is_instance_valid(player) or not player.is_running or not player.is_title_mode \
			or player.runtime_shutdown or player._presentation_held or not player.is_visible_in_tree():
		return {}
	var vm: Variant = player.vm
	if vm == null or vm.is_halted or vm.call_stack.size() < 2 or vm.front_native_modal_frame() != null \
			or vm.call_stack[-2].name != "Title" or vm.call_stack[-1].name != "GetCommand":
		return {}
	var window: Variant = vm.native_ui_host_window()
	if window == null or not player._native_window_ready_for_input(window) \
			or player.host.pending_command_count() != 0 \
			or player.host.is_native_command_dispatch_pending(window.get_instance_id()):
		return {}
	var targets := {}
	for name: String in TITLE_DISCOVERY:
		var controls: Array[TextureButton] = []
		_find_controls(player, window.root_sprites, TITLE_DISCOVERY[name], controls)
		if controls.size() > 1:
			return {}
		if controls.is_empty():
			continue
		var button := controls[0]
		var sprite_ref := button.get("sprite_ref") as WeakRef
		var sprite: Variant = sprite_ref.get_ref() if sprite_ref != null else null
		if sprite == null or sprite.get_root_window() != window:
			return {}
		var point := button.get_global_rect().get_center()
		if not button.get_global_rect().has_area() or not player.get_viewport().get_visible_rect().has_point(point):
			return {}
		var local := button.get_global_transform_with_canvas().affine_inverse() * point
		if not button.has_method("_has_point") or not bool(button.call("_has_point", local)):
			return {}
		targets[name] = [button.get_instance_id(), sprite.get_instance_id(), point]
	return {
		"owner": [player.get_instance_id(), vm.get_instance_id(), window.get_instance_id(),
			player.host.current_command_scope(), vm.call_stack[-1].get_instance_id(), vm.ip, window.redraw_revision, Engine.get_process_frames()],
		"targets": targets, "spent": false,
	}


# This receipt proves queuing, NOT VM consumption. The live typed CSX output
# and a fresh independently ready destination must still be observed.
static func submit_title_action(player: Variant, offer: Dictionary, name: String) -> Dictionary:
	if offer.get("spent") != false or not offer.get("owner") is Array or not offer.get("targets") is Dictionary:
		return {}
	offer.spent = true
	var live := observe_title_actions(player)
	if live.is_empty() or live.owner != offer.owner or live.targets != offer.targets or not live.targets.has(name):
		return {}
	var target: Array = live.targets[name]
	var viewport: Viewport = player.get_viewport()
	var hover := InputEventMouseMotion.new()
	hover.position = target[2]
	viewport.push_input(hover, true)
	var hovered := viewport.gui_get_hovered_control()
	if hovered == null or hovered.get_instance_id() != target[0]:
		return {}
	var after_hover := observe_title_actions(player)
	if after_hover.is_empty() or after_hover.owner != live.owner or after_hover.targets != live.targets:
		return {}
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = target[2]
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		viewport.push_input(e, true)
	var command: Dictionary = player.host.peek_command_for_window(live.owner[2])
	if player.host.pending_command_count() != 1 or command.get("id") != TITLE_DISCOVERY[name] \
			or command.get("source_sprite_id") != target[1] or command.get("notification") != 0:
		return {}
	return {"name": name}


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args.size() > 2 or args[0].is_empty() \
			or (args.size() == 2 and args[1] not in ["--return", "--new-game", "--first-dialogue", "--continue"]):
		quit(2)
		return
	root.size = Vector2i(1280, 800)
	var host := CHOOSER.instantiate() as UrgalLauncher
	root.add_child(host)
	if not host.boot_game_dir(args[0]).ok:
		_finish(host, 2)
		return
	var player: Variant = host.active_player
	var return_to_title := args.size() == 2 and args[1] == "--return"
	var first_dialogue := args.size() == 2 and args[1] == "--first-dialogue"
	var new_game := first_dialogue or (args.size() == 2 and args[1] == "--new-game")
	var continue_load := args.size() == 2 and args[1] == "--continue"
	var control_id := "ID_START" if new_game else ("ID_CONTINUE" if continue_load else "ID_CONFIG")
	var deadline := Time.get_ticks_msec() + 45_000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(player) or host.active_player != player or not player.is_running:
			break
		if not player._runtime_trace_title:
			continue
		# No skip, repeat, direct command injection, or previously queued action.
		var window: Variant = player.vm.native_ui_host_window()
		if window == null or not player._native_window_ready_for_input(window) or player.host.pending_command_count() != 0:
			break
		var buttons: Array[TextureButton] = []
		_find_controls(player, window.root_sprites, control_id, buttons)
		if buttons.size() > 1:
			break
		if buttons.is_empty():
			continue
		var position := buttons[0].get_global_rect().get_center()
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = position
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			root.push_input(event, true)
		if player.host.pending_command_count() != 1:
			break
		var finish_before := Time.get_ticks_msec() + 20_000
		while Time.get_ticks_msec() < finish_before:
			await process_frame
			if not is_instance_valid(player) or host.active_player != player or not player.is_running:
				break
			if new_game:
				if player._runtime_trace_story and (not first_dialogue or player._runtime_trace_dialogue):
					if first_dialogue:
						print("ENTIS_PORT_FIRST_PAGE_CPU=", first_page_cpu(player))
					_finish(host, 0)
					return
				continue
			if continue_load:
				if player._runtime_trace_continue_load:
					_finish(host, 0)
					return
				continue
			if player._runtime_trace_config:
				if return_to_title:
					await _return_title(host, player)
				else:
					_finish(host, 0)
				return
		break
	_finish(host, 2)


# At the existing logical wait, inspect just the same body's CPU text layer.
# Do not alter the logical trace or sample a later page if the owner changed.
static func first_page_cpu(player: Variant) -> String:
	if not player._runtime_trace_dialogue:
		return "unverified"
	var owner: Array = player._first_dialogue_owner()
	if owner.size() != 7 or player._dialogue_owner.size() != owner.size():
		return "unverified"
	for index in owner.size():
		if player._dialogue_owner[index].get_ref() != owner[index]:
			return "unverified"
	var sprite: Variant = owner[6]
	var window: Variant = player.vm.native_ui_host_window()
	if window == null or sprite.get_root_window() != window or sprite.message_pending \
			or sprite.message_paint_revision != player._dialogue_paint or not sprite.message_retained_runs.is_empty():
		return "unverified"
	var parent: Variant = sprite.parent_sprite if sprite.parent_sprite != null else window
	var layer: CpuBitmap.Layer = window._describe_window_readback_layer(sprite, parent, CpuText.Budget.new())
	if layer == null or not layer.visible or layer.transparency >= 256 \
			or (layer.omitted_features & CpuBitmap.Omission.TEXT) != 0:
		return "unverified"
	var bitmap := layer.text_bitmap
	if bitmap == null:
		return "unverified"
	return "ink_present" if bitmap.get_used_rect().has_area() else "no_ink"


func _return_title(host: UrgalLauncher, player: Variant) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.physical_keycode = KEY_ESCAPE
	key.pressed = true
	var modal: Variant
	var ready := false
	var ready_deadline := Time.get_ticks_msec() + 12_000
	while Time.get_ticks_msec() < ready_deadline:
		if not is_instance_valid(player) or host.active_player != player or not player.is_running \
				or player._runtime_trace_title_return:
			break
		var window: Variant = player.vm.native_ui_host_window()
		modal = player.vm.front_native_modal_frame()
		if window != null and player._native_window_ready_for_input(window) and modal != null \
				and modal.name == "ConfigWindow::run" and modal.authored_input_filter_ref != null \
				and player.host.pending_command_count() == 0:
			var filter = modal.authored_input_filter_ref.get_ref()
			if filter != null and filter.authored_button_index_for_press(key) >= 0:
				ready = true
				break
		await process_frame
	if not ready:
		_finish(host, 2)
		return
	root.push_input(key, true)
	var up := key.duplicate() as InputEventKey
	up.pressed = false
	root.push_input(up, true)
	# The actual input path must submit cancellation for this modal, not
	# merely discover that some other code closed the page.
	if player._native_cancel_visual_frame == null or player._native_cancel_visual_frame.get_ref() != modal:
		_finish(host, 2)
		return
	var deadline := Time.get_ticks_msec() + 20_000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not is_instance_valid(player) or host.active_player != player or not player.is_running:
			break
		if player._runtime_trace_title_return:
			_finish(host, 0)
			return
	_finish(host, 2)
