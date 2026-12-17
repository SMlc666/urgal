extends SceneTree
## Input driver only. The hosted Entis player attests both scene boundaries.
const CHOOSER := preload("res://scenes/urgal_main.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _finish(host: UrgalLauncher, status: int) -> void:
	host.stop_game()
	quit(status)

func _find_controls(player: Variant, sprites: Array, out: Array[TextureButton]) -> void:
	for sprite: Variant in sprites:
		if sprite.is_button and sprite.btn_id == "ID_CONFIG" and player._can_deliver_native_sprite_input(sprite):
			var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control
			var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null
			if button != null and button.is_visible_in_tree() and not button.disabled:
				out.append(button)
		_find_controls(player, sprite.children, out)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0].is_empty():
		quit(2)
		return
	root.size = Vector2i(1280, 800)
	var host := CHOOSER.instantiate() as UrgalLauncher
	root.add_child(host)
	if not host.boot_game_dir(args[0]).ok:
		_finish(host, 2)
		return
	var player: Variant = host.active_player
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
		_find_controls(player, window.root_sprites, buttons)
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
			if player._runtime_trace_config:
				_finish(host, 0)
				return
		break
	_finish(host, 2)
