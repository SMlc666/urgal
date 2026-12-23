extends RefCounted
## One verified Entis setting. Do not infer semantics from a generic slider.
const Roundtrip := preload("res://tools/runtime_compare/drivers/entis_bgm_roundtrip.gd")
const Form := preload("res://tools/runtime_compare/drivers/entis_config.gd")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const Host := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const Player := preload("res://engines/entis_gls/generated/hosted_player.gd")
const RAIL := "ID_VOL_BGM"
const TARGETS := {"bgm_lower": 64, "bgm_raise": 192}
const MAX_NODES := 384


static func _live_audio(player: Player) -> Array:
	var bgm := Roundtrip._bgm_player(player)
	if bgm == null or int(bgm.get_meta("csx_audio_owner", 0)) == 0 or bgm.get_stream_playback() == null:
		return []
	return [bgm.get_meta("csx_audio_owner"), bgm.stream.get_instance_id(), bgm.get_stream_playback().get_instance_id()]


static func _rail(surface: Host.HostSprite) -> Host.HostSprite:
	if surface == null:
		return null
	var nodes: Array = surface.children.duplicate()
	var left := MAX_NODES
	var result: Host.HostSprite
	while not nodes.is_empty():
		left -= 1
		var sprite := nodes.pop_back() as Host.HostSprite
		if sprite == null or nodes.size() + sprite.children.size() > left or sprite.get_root_window() != surface.get_root_window():
			return null
		nodes.append_array(sprite.children)
		if sprite.fields.get("form_item_id") == RAIL:
			if result != null:
				return null
			result = sprite
	return result


static func observe(player: Player, owner: Dictionary, surface_id: int) -> Dictionary:
	var rail := _rail(instance_from_id(surface_id) as Host.HostSprite)
	if rail == null or rail.fields.get("scroll_axis") != "horz" or rail.fields.get("control_type") != "scroll_bar":
		return {}
	var wrapper := player.host_sprite_controls.get(rail.get_instance_id()) as Control
	if not is_instance_valid(wrapper) or not player.host_window_canvas.is_ancestor_of(wrapper):
		return {}
	var slider := wrapper.get_node_or_null("NativeScroll") as HSlider
	var art := wrapper.get_node_or_null("NativeScrollArt")
	if slider == null or slider.min_value != 0 or slider.max_value != Roundtrip.VOLUME_STEPS or slider.step != 1.0:
		return {}
	var step := int(slider.value)
	var audio := _live_audio(player)
	if audio.is_empty() or not Roundtrip._matches_gain(Roundtrip._model_bgm(player), step) \
			or not Roundtrip._matches_audio(player, step) or not Roundtrip._matches_projection(
				{"slider": slider, "art": art, "sprite": rail}, step):
		return {}
	var result := {"step": step, "audio": audio, "rail": rail.get_instance_id(),
		"slider": slider.get_instance_id(), "actions": {}}
	var vm: VM = player.vm
	var poll := vm._pending_modal_command
	var window := vm.native_ui_host_window()
	var modal := vm.front_native_modal_frame(false)
	if (not slider.editable or slider.mouse_filter == Control.MOUSE_FILTER_IGNORE or not rail.is_visible
			or not player._can_deliver_native_sprite_input(rail) or bool(slider.get_meta("native_drag_active", false))
			or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
			or poll == null or window == null or modal == null or window != rail.get_root_window()
			or poll.modal_ref.get_ref() != modal or poll.window_ref.get_ref() != window
			or poll.scope != owner.scope or poll.call_resume_ip != vm.ip or poll.consume != 1
			or not poll.output is Host.HostWndSpriteCmd or poll.output.host != player.host):
		return result
	result["poll"] = poll.get_instance_id()
	result["output"] = poll.output.get_instance_id()
	var knob := slider.get_theme_icon("grabber")
	var half := knob.get_width() / 2.0
	var travel := slider.size.x - half * 2.0
	for action: String in TARGETS:
		var target: int = TARGETS[action]
		if travel <= 0 or absf(travel * (target - step) / Roundtrip.VOLUME_STEPS) <= half + 1 \
				or ((target < step) != (action == "bgm_lower")):
			continue
		# Sample just inside the authored step, not on an exact projected
		# boundary that can round one pixel down under canvas transforms.
		var local := Vector2(half + travel * (target + 0.25) / Roundtrip.VOLUME_STEPS, slider.size.y * 0.5)
		if Form._projected_sample(slider, local):
			result.actions[action] = slider.get_global_transform_with_canvas() * local
	return result


static func arm(player: Player, offer: Dictionary, action: String, refresh: Callable, receipt: Dictionary) -> Dictionary:
	var rail: Dictionary = offer.bgm
	var view := player.get_viewport()
	var motion := InputEventMouseMotion.new()
	motion.position = rail.actions[action]
	view.push_input(motion, true)
	var hovered := view.gui_get_hovered_control()
	if hovered == null or hovered.get_instance_id() != rail.slider or refresh.call() != offer:
		return {}
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = motion.position
		event.pressed = pressed
		view.push_input(event, true)
	var host: Host = player.host
	var vm: VM = player.vm
	var q := host.peek_command_for_window(offer.owner.window)
	# No tolerances: an unachievable physical target is an unavailable
	# action, never a falsely equivalent setting or a coerced model value.
	if host.pending_command_count() != 1 or q.get("window_id") != offer.owner.window \
			or q.get("scope_generation") != offer.owner.scope or q.get("id") != RAIL or q.get("full_id") != RAIL \
			or q.get("source_sprite_id") != rail.rail or q.get("notification") != 4 or not q.get("parameter") is int \
			or q.parameter != TARGETS[action] or q.parameter == rail.step \
			or not q.get("sequence") is int or q.sequence <= 0:
		return {}
	receipt["bgm_step"] = q.parameter
	var listener := func(window_id: int, sequence: int, source: int, output: Object) -> void:
		receipt.seen += 1
		var record := output as Host.HostWndSpriteCmd
		var poll := vm._pending_modal_command
		receipt.matched = (receipt.seen == 1 and window_id == offer.owner.window and sequence == q.sequence
			and host.current_command_scope() == offer.owner.scope and source == rail.rail
			and poll != null and poll.get_instance_id() == rail.poll and record != null
			and record.get_instance_id() == rail.output and Form._matches_title_command_fields(record.fields, q))
	return {"signal": host.native_command_consumed, "listener": listener}


static func settled(offer: Dictionary, next: Dictionary, receipt: Dictionary) -> bool:
	var bgm: Dictionary = next.get("bgm", {})
	return (not bgm.is_empty() and next.scope == &"story_config" and next.surface == offer.surface
		and next.owner.window == offer.owner.window and next.owner.scope == offer.owner.scope
		and next.owner.modal == offer.owner.modal and bgm.rail == offer.bgm.rail
		and bgm.step == receipt.bgm_step and bgm.audio == offer.bgm.audio)
