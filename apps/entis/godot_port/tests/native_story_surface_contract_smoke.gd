extends "res://tests/native_modal_focus_smoke.gd"

const OLD_LINE := "幸好我身边还有一个旅伴"
const NEW_LINE := "你不吃点东西吗"
var old_pixels: Dictionary = {}
var old_matches := 0
var compared := 0
var fade_transparency_samples: Array[int] = []
var first_fade_transparency := -1
var held_incoming_frames := 0
var image_wait_frames := 0


func _run() -> void:
	Engine.max_fps = 120
	var args := OS.get_cmdline_user_args()
	var game := TestSupport.resolve_game_dir(args)
	var step_budget := 3000
	for arg: String in args:
		if arg.begins_with("--steps="):
			step_budget = clampi(int(arg.trim_prefix("--steps=")), 500, 10000)
	if game.is_empty():
		printerr("FAIL Pass the original read-only game directory after --")
		quit(1)
		return
	if not await _boot(game, false):
		printerr("FAIL Original Story did not boot")
		await _teardown()
		quit(1)
		return
	player.steps_per_frame = step_budget
	var last_advance := 0
	var reached := false
	for frame in range(3000):
		await process_frame
		var window := _active_window()
		if window == null:
			continue
		if not old_pixels.is_empty():
			if player.vm.has_pending_sprite_image():
				image_wait_frames += 1
				_expect(player._presentation_held, "A pending image decode must retain the previous presentation")
			_probe_snapshot(window)
		var message := _find_message(window.root_sprites)
		if message == null or message.message_pending or not player.host.is_waiting_input or frame - last_advance < 6:
			continue
		var content := message.display_text()
		if content.contains(OLD_LINE) and old_pixels.is_empty():
			_capture_outgoing()
			_verify_dialogue_surface(message)
		elif content.contains(NEW_LINE):
			_verify_dialogue_surface(message)
			reached = true
			break
		if content.is_empty() or _stack("AdvScreen::startSelect"):
			continue
		player._advance_line()
		last_advance = frame
	_expect(reached, "Both real opening lines must be reached")
	_expect(compared >= 400 and old_matches * 10 >= compared * 9,
		"Projected fade must retain the outgoing sky, not transparent texture or incoming CG (%d/%d)" % [old_matches, compared])
	for i in range(1, fade_transparency_samples.size()):
		_expect(fade_transparency_samples[i] > fade_transparency_samples[i - 1],
			"The outgoing sky must fade monotonically over the incoming scene")
	_expect(fade_transparency_samples.size() >= 2, "Real scene must expose more than one blended frame")
	if step_budget <= 3000:
		_expect(held_incoming_frames + image_wait_frames > 0, "Exercise a partially executed update while the presenter keeps the old scene")
	_expect(first_fade_transparency == 0, "The incoming CG must first publish under a fully opaque outgoing snapshot")
	await _teardown()
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL ",error)
		quit(1)
		return
	print("PASS real Story cross-fade retained ",old_matches,"/",compared," sampled old RGB pixels; budget=", step_budget, "; held frames=", held_incoming_frames, "; image wait frames=", image_wait_frames, "; blended states=", fade_transparency_samples.size())
	quit()


func _find_message(sprites: Array) -> Host.HostSprite:
	for sprite: Host.HostSprite in sprites:
		if sprite.message_style.get("id", "") == "ID_FONT_MESSAGE":
			return sprite
		var nested := _find_message(sprite.children)
		if nested != null:
			return nested
	return null


func _capture_outgoing() -> void:
	var adv: Variant = player.vm.globals_by_name.get("adv")
	var previous: Host.HostSprite = adv.get_field("sprCg") if adv != null else null
	if not _expect(previous != null and previous.filename.to_lower() == "b27a.eri" and previous.image != null and previous.magnification.is_equal_approx(Vector2.ONE) and is_zero_approx(previous.rotation_degrees),
		"The matching authored scene must have its original sky before advancing"):
		return
	for y in range(24, 370, 24):
		for x in range(24, 775, 24):
			var at := Vector2i(x, y)
			var source := at - previous.position + previous.rev_center
			if Rect2i(Vector2i.ZERO, previous.image.get_size()).has_point(source):
				old_pixels[at] = previous.image.get_pixelv(source)


func _probe_snapshot(window: Host.HostWindow) -> void:
	var adv: Variant = player.vm.globals_by_name.get("adv")
	var incoming: Host.HostSprite = adv.get_field("sprCg") if adv != null else null
	if incoming == null or incoming.filename.to_lower() != "ea01e.eri":
		return
	var incoming_wrapper := player.host_sprite_controls.get(incoming.get_instance_id()) as Control
	var incoming_view := incoming_wrapper.get_node_or_null("NativeTexture") as TextureRect if incoming_wrapper != null else null
	if incoming_view == null or incoming_view.texture != incoming.texture:
		held_incoming_frames += 1
		return
	for group: Host.HostSprite in window.root_sprites:
		if group.z_order != 50950:
			continue
		if first_fade_transparency < 0:
			first_fade_transparency = group.transparency
			var initial_view := player.host_sprite_controls.get(group.get_instance_id()) as Control
			_expect(initial_view != null and initial_view.is_visible_in_tree() and is_equal_approx(initial_view.modulate.a, 1.0),
				"The first incoming CG frame must render beneath the visible outgoing overlay")
		if group.transparency <= 25 or group.transparency >= 150:
			return
		for snapshot: Host.HostSprite in group.children:
			var image := snapshot.image
			var projected := player.host_sprite_controls.get(snapshot.get_instance_id()) as Control
			if image == null or image.get_width() != 800 or image.get_height() != 600 or projected == null or not projected.is_visible_in_tree():
				continue
			var group_view := player.host_sprite_controls.get(group.get_instance_id()) as Control
			var expected_opacity := float(256 - group.transparency) / 256.0
			_expect(group_view != null and is_equal_approx(group_view.modulate.a, expected_opacity),
				"The drawn overlay must use the same opacity as the authored fade")
			if fade_transparency_samples.is_empty() or fade_transparency_samples.back() != group.transparency:
				fade_transparency_samples.append(group.transparency)
			if compared > 0:
				return
			for point: Vector2i in old_pixels:
				var captured := image.get_pixelv(point)
				var original: Color = old_pixels[point]
				var rgb_error := absf(captured.r - original.r) + absf(captured.g - original.g) + absf(captured.b - original.b)
				old_matches += int(captured.a >= 0.9 and rgb_error < 0.018)
				compared += 1
			return
	_expect(first_fade_transparency >= 0, "The incoming CG was drawn before the original fade overlay existed")


func _verify_dialogue_surface(message: Host.HostSprite) -> void:
	var parent := message.parent_sprite
	if not _expect(parent != null and player.find_child("DialogueBox", true, false) == null, "Native HostWindow must own the visible dialogue"):
		return
	var caret := message.get_message_cursor_pos()
	var found := false
	for sibling: Host.HostSprite in parent.children:
		if sibling.filename.to_lower() == "frm_0103.eri":
			found = true
			_expect(caret.x > 0 and sibling.position == message.position + caret + Vector2i(0, 2),
				"Authored return marker must follow rendered line end: marker=%s text=%s caret=%s ip=%X" % [sibling.position, message.position, caret, player.vm.ip])
	_expect(found, "Real message page must contain its authored continue marker")
	var menu := parent.find_form_item("ID_PAGE_ADV_MENU")
	if menu == null:
		menu = _find_in(parent.children, "ID_PAGE_ADV_MENU", true)
	var root_view := player.host_sprite_controls.get(parent.get_instance_id()) as Control
	var menu_view := player.host_sprite_controls.get(menu.get_instance_id()) as Control if menu != null else null
	for view in [root_view, menu_view]:
		var base_fill := view.get_node_or_null("NativeBackColor") as ColorRect if view != null else null
		_expect(base_fill != null and not base_fill.visible, "Neither the dialogue corners nor button strip may have an implicit black fill")
