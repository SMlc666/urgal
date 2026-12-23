extends "res://tools/runtime_compare/drivers/entis_config.gd"
## Authored Godot-only UI test. Never mutates a settings model or a control directly.
const CONFIG_POLL := 0x37622
const TITLE_POLL := 0x2702f
const VOLUME_STEPS := 256
const MUSIC := 0


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or args[0].is_empty():
		quit(2)
		return
	root.size = Vector2i(1280, 800)
	var host := CHOOSER.instantiate() as UrgalLauncher
	root.add_child(host)
	if not host.boot_game_dir(args[0]).ok:
		_result(host, "port_boot")
		return
	var player: Variant = host.active_player
	if not await _open_config(host, player, false):
		_result(host, "first_config_input")
		return
	var first := await _wait_bgm(host, player)
	if first.is_empty():
		_result(host, "first_bgm_projection")
		return
	var slider := first.slider as Slider
	var before_pos := int(round(slider.value))
	var before_model := _model_bgm(player)
	if not _matches_projection(first, before_pos) or not _matches_gain(before_model, before_pos):
		_result(host, "first_bgm_unverified")
		return
	# Choose the opposite quarter of the authored horizontal rail. No desktop
	# coordinate, forced control value, direct command or native method call.
	var ratio := 0.76 if before_pos < VOLUME_STEPS / 2 else 0.24
	var grabber := slider.get_theme_icon("grabber")
	if grabber == null:
		_result(host, "bgm_rail")
		return
	var half := grabber.get_width() * 0.5
	var travel := slider.size.x - half * 2.0
	if travel <= 0.0:
		_result(host, "bgm_rail")
		return
	_mouse_pair(slider.get_global_transform() * Vector2(half + travel * ratio, slider.size.y * 0.5))
	var event: Dictionary = player.host.peek_last_command_for_window(first.window.get_instance_id())
	var position := int(round(slider.value))
	if player.host.pending_command_count() != 1 or event.get("id") != "ID_VOL_BGM" \
			or event.get("notification") != 4 or event.get("parameter") != position \
			or absi(position - roundi(ratio * VOLUME_STEPS)) > 2 or absi(position - before_pos) < 32:
		_result(host, "bgm_input_not_delivered")
		return
	var deadline := Time.get_ticks_msec() + 12_000
	var committed := false
	while Time.get_ticks_msec() < deadline and _live(host, player):
		if player.host.pending_command_count() == 0 and _matches_gain(_model_bgm(player), position) \
				and _matches_audio(player, position) \
				and _matches_projection(first, position):
			committed = true
			break
		await process_frame
	if not committed:
		_result(host, "bgm_not_applied")
		return

	var modal_id: int = first.modal.get_instance_id()
	first.clear()
	slider = null
	if not await _cancel_config(host, player, modal_id):
		_result(host, "bgm_cancel_input")
		return
	if not await _open_config(host, player, true):
		_result(host, "bgm_reopen_input")
		return
	var reopened := await _wait_bgm(host, player)
	if reopened.is_empty() or reopened.modal.get_instance_id() == modal_id \
			or not _matches_projection(reopened, position) or not _matches_gain(_model_bgm(player), position) \
			or not _matches_audio(player, position):
		_result(host, "bgm_reopen_unverified")
		return
	print("ENTIS_PORT_BGM_ROUNDTRIP=" + JSON.stringify({"before": before_pos, "committed": position,
		"reopened": int(round(reopened.slider.value)), "model": true, "playback_gain": true, "thumb": true}))
	_finish(host, 0)


func _live(host: UrgalLauncher, player: Variant) -> bool:
	return is_instance_valid(player) and host.active_player == player and player.is_running


func _result(host: UrgalLauncher, stage: String) -> void:
	print("ENTIS_PORT_BGM_ROUNDTRIP=" + stage)
	_finish(host, 2)


func _mouse_pair(global_canvas_pos: Vector2) -> void:
	for pressed in [true, false]:
		var edge := InputEventMouseButton.new()
		edge.position = global_canvas_pos
		edge.button_index = MOUSE_BUTTON_LEFT
		edge.pressed = pressed
		root.push_input(edge, true)


func _typed_poll(player: Variant, owner: String, continuation: int) -> bool:
	var stack: Array = player.vm.call_stack
	return stack.size() >= 2 and stack[-1].name == "GetCommand" \
		and stack[-1].return_ip == continuation and stack[-2].name == owner


func _open_config(host: UrgalLauncher, player: Variant, returning: bool) -> bool:
	var deadline := Time.get_ticks_msec() + (20_000 if returning else 45_000)
	while Time.get_ticks_msec() < deadline and _live(host, player):
		var title_attested: bool = player._runtime_trace_title_return if returning else player._runtime_trace_title
		var window: Variant = player.vm.native_ui_host_window()
		if title_attested and window != null and player.is_title_mode \
				and _typed_poll(player, "Title", TITLE_POLL) and not player._native_stack_contains("ConfigWindow::run") \
				and player._native_window_ready_for_input(window) and player.host.pending_command_count() == 0:
			var buttons: Array[TextureButton] = []
			_find_controls(player, window.root_sprites, "ID_CONFIG", buttons)
			if buttons.size() > 1:
				return false
			if buttons.size() == 1:
				_mouse_pair(buttons[0].get_global_rect().get_center())
				var event: Dictionary = player.host.peek_last_command_for_window(window.get_instance_id())
				return player.host.pending_command_count() == 1 and event.get("id") == "ID_CONFIG"
		await process_frame
	return false


func _find_bgm(sprites: Array, out: Array) -> void:
	for sprite: Variant in sprites:
		if sprite.fields.get("form_item_id", "") == "ID_VOL_BGM":
			out.append(sprite)
		_find_bgm(sprite.children, out)


func _wait_bgm(host: UrgalLauncher, player: Variant) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 20_000
	while Time.get_ticks_msec() < deadline and _live(host, player):
		var window: Variant = player.vm.native_ui_host_window()
		var modal: Variant = player.vm.front_native_modal_frame()
		if player._runtime_trace_config and window != null and modal != null \
				and _typed_poll(player, "ConfigWindow::run", CONFIG_POLL) \
				and modal.name == "ConfigWindow::run" and player._native_window_ready_for_input(window) \
				and player.host.pending_command_count() == 0:
			var page: Variant = player.vm.native_modal_surface(modal)
			if page != null and page.fields.get("form_page_id", "") == "ID_PAGE_CONFIG" and page.transparency == 0:
				var sprites: Array = []
				_find_bgm(page.children, sprites)
				if sprites.size() > 1:
					return {}
				if sprites.size() == 1 and sprites[0].fields.get("scroll_axis", "") == "horz" \
						and player._can_deliver_native_sprite_input(sprites[0]):
					var wrapper := player.host_sprite_controls.get(sprites[0].get_instance_id()) as Control
					var slider := wrapper.get_node_or_null("NativeScroll") as Slider if wrapper != null else null
					var art: Variant = wrapper.get_node_or_null("NativeScrollArt") if wrapper != null else null
					if slider != null and slider.is_visible_in_tree() and slider.editable \
							and slider.min_value == 0 and slider.max_value == VOLUME_STEPS \
							and art != null and art.is_visible_in_tree() and art.knob_texture != null \
							and _bgm_player(player) != null:
						return {"window": window, "modal": modal, "slider": slider, "art": art, "sprite": sprites[0]}
		await process_frame
	return {}


func _cancel_config(host: UrgalLauncher, player: Variant, expected_modal: int) -> bool:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.physical_keycode = KEY_ESCAPE
	key.pressed = true
	var deadline := Time.get_ticks_msec() + 12_000
	while Time.get_ticks_msec() < deadline and _live(host, player) and not player._runtime_trace_title_return:
		var window: Variant = player.vm.native_ui_host_window()
		var modal: Variant = player.vm.front_native_modal_frame()
		if window != null and modal != null and modal.get_instance_id() == expected_modal \
				and player._native_window_ready_for_input(window) and player.host.pending_command_count() == 0 \
				and modal.authored_input_filter_ref != null:
			var filter = modal.authored_input_filter_ref.get_ref()
			if filter != null and filter.authored_button_index_for_press(key) >= 0:
				root.push_input(key, true)
				var up := key.duplicate() as InputEventKey
				up.pressed = false
				root.push_input(up, true)
				return player._native_cancel_visual_frame != null and player._native_cancel_visual_frame.get_ref() == modal
		await process_frame
	return false


static func _model_bgm(player: Variant) -> float:
	var config: Variant = player.vm.globals_by_name.get("cnfObj", null)
	if not config is Object or not config.has_method("get_field"):
		return -1.0
	var volume: Variant = config.get_field("volBgm")
	return float(volume) if volume is float or volume is int else -1.0


static func _bgm_player(player: Variant) -> AudioStreamPlayer:
	var bgm := player.host._audio_player_for_channel("bgm") as AudioStreamPlayer
	if bgm == null or not bgm.playing or not bgm.stream is AudioStreamWAV \
			or bgm.get_meta("csx_play_type", -1) != MUSIC:
		return null
	return bgm


static func _matches_audio(player: Variant, position: int) -> bool:
	var bgm := _bgm_player(player)
	if bgm == null:
		return false
	# Authored SetVolume updates per-resource lanes; the mixer then multiplies
	# them by the existing (independent) effective Music category gain.
	var category: float = player.host._effective_audio_category_gain(MUSIC)
	var source := float(position) / VOLUME_STEPS
	if not is_finite(category) or category <= 0.0 or category > 1.0 \
			or not is_equal_approx(float(bgm.get_meta("csx_resource_volume_left", -1.0)), source) \
			or not is_equal_approx(float(bgm.get_meta("csx_resource_volume_right", -1.0)), source):
		return false
	var expected := source * category
	if not is_equal_approx(float(player.host.get_audio_channel_volume("bgm")), expected):
		return false
	if bool(bgm.get_meta("csx_dual_channel", false)):
		var right := player.host._right_audio_player_for_channel("bgm") as AudioStreamPlayer
		return right != null and right.playing and is_equal_approx(db_to_linear(right.volume_db), expected)
	return true


static func _matches_gain(gain: float, position: int) -> bool:
	return is_equal_approx(gain, float(position) / VOLUME_STEPS)


static func _matches_projection(state: Dictionary, position: int) -> bool:
	var slider := state.slider as Slider
	var art: Variant = state.art
	if not is_instance_valid(slider) or not is_instance_valid(art) or not slider.is_visible_in_tree() \
			or not art.is_visible_in_tree() or art.knob_texture == null \
			or slider.value != position or state.sprite.fields.get("scroll_horz_pos", -1) != position:
		return false
	var grabber := slider.get_theme_icon("grabber")
	if grabber == null:
		return false
	var diameter: float = grabber.get_width()
	var center := slider.position.x + diameter * 0.5 + (slider.size.x - diameter) * float(position) / VOLUME_STEPS
	return slider.size.x > diameter and absf(art.knob_rect.get_center().x - center) <= 1.0
