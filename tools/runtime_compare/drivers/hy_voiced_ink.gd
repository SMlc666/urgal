extends RefCounted
## Optional port-only witness. The CPU framebuffer is never exported.
## Regions follow the independently exercised tools/measure_hy_letter_next.gd.
const INK := Rect2i(60, 120, 20, 24)
const CONTROL := Rect2i(602, 265, 20, 24)
const BUDGET_US := 2_000_000


static func _settled(player: KogadoHyMainPlayer, vm: SR01ScriptVM) -> bool:
	return (vm != null and player.engine.vm == vm and player.app_state == player.AppState.AVG
		and vm.current_scene_alias == "a01" and vm.script_id == 1 and vm.pc == 230
		and vm.novel_mode and vm.waiting_click and not vm.revealing_text
		and vm.pause_phase == vm.Pause.NONE and not vm.waiting_choice
		and not player.avg_auto_mode and not player.avg_skip_mode
		and int(player.avg_visible_chars) == vm.message_buffer.length()
		and not player.surface_renderer.is_transition_active())


static func _pixels(player: KogadoHyMainPlayer, region: Rect2i) -> PackedByteArray:
	return player.framebuffer.surface.image.get_region(region).get_data()


static func _untimed_advance(player: KogadoHyMainPlayer, vm: SR01ScriptVM, tap: Callable) -> Dictionary:
	if not _settled(player, vm):
		return {"clicked": false}
	tap.call(Callable())
	return {"clicked": true}


static func observe(tree: SceneTree, player: KogadoHyMainPlayer, tap: Callable) -> Dictionary:
	var vm := player.engine.vm
	if not _settled(player, vm):
		return {"clicked": false}
	var book := player.surface_renderer._avg_panels().tree
	if (not book.visible("NovelWait") or book.rect("NovelWait").position != Vector2i(520, 72)
			or vm.text_speed != 60 or player.config_state.text_speed != 100):
		return _untimed_advance(player, vm, tap)
	var blank := _pixels(player, INK)
	var control := _pixels(player, CONTROL)
	# Two consecutive checks at an already settled wait; none of this wait
	# time is included in the input-to-ink bracket.
	for i in range(2):
		await tree.process_frame
		if not _settled(player, vm):
			return {"clicked": false}
		if blank != _pixels(player, INK) or control != _pixels(player, CONTROL):
			return _untimed_advance(player, vm, tap)
	var old_text := vm.message_buffer
	var old_chars := int(player.avg_visible_chars)
	var sampled := {"start": -1, "voices": 0, "submissions": 0}
	var voice := func(cmd: String, args: Array) -> void:
		if cmd == "VOICE_PLAY" and not args.is_empty() and int(args[0]) == 1004:
			sampled.voices += 1
	var submitted := func() -> void: sampled.submissions += 1
	vm.audio_command.connect(voice)
	player.framebuffer.texture.changed.connect(submitted)
	tap.call(func() -> void: sampled.start = Time.get_ticks_usec())
	vm.audio_command.disconnect(voice)

	var result := {"clicked": true}
	var start: int = sampled.start
	var prefix := int(player.avg_visible_chars)
	if (start >= 0 and player.engine.vm == vm and vm.pc == 250 and vm.revealing_text
			and not vm.waiting_click and vm.message_buffer.begins_with(old_text)
			and prefix >= old_chars and vm.message_buffer.length() - prefix == 25
			and sampled.voices == 1 and player.audio_mgr.last_voice_id == 1004):
		result = await _bracket(tree, player, vm, prefix, start, sampled, blank, control)
	player.framebuffer.texture.changed.disconnect(submitted)
	return result


static func _bracket(tree: SceneTree, player: KogadoHyMainPlayer, vm: SR01ScriptVM,
		prefix: int, start: int, sampled: Dictionary, blank: PackedByteArray, control: PackedByteArray) -> Dictionary:
	var result := {"clicked": true}
	var lower := Time.get_ticks_usec() - start
	if _pixels(player, INK) != blank or _pixels(player, CONTROL) != control:
		return result
	var upper := -1
	var candidate := PackedByteArray()
	while Time.get_ticks_usec() - start < BUDGET_US:
		await tree.process_frame
		var before := Time.get_ticks_usec() - start
		if player.engine.vm != vm or vm.pc != 250 or _pixels(player, CONTROL) != control:
			return result
		var current := _pixels(player, INK)
		var after := Time.get_ticks_usec() - start
		if after > BUDGET_US:
			return result
		if current == blank:
			if upper >= 0:
				return result
			lower = before
			continue
		if int(player.avg_visible_chars) - prefix != 1 or sampled.submissions == 0:
			return result
		if upper < 0:
			upper = after
			candidate = current
			continue
		# Confirm the first changed ROI survives a second observation without
		# charging that validation frame to the originally observed upper bound.
		if current == candidate:
			result["lower_us"] = lower
			result["upper_us"] = upper
		return result
	return result
