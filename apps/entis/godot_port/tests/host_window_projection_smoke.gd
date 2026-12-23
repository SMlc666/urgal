extends SceneTree

const Player = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const TextReadback = preload("res://scripts/native_window_text_readback.gd")
const Bitmap = preload("res://scripts/native_bitmap_compositor.gd")

class ProbePlayer extends Player:
	var canvas_sync_count := 0
	var applied_sprite_count := 0
	var membership_walks := 0
	var coverage_visits := 0

	func _host_window_contains_sprite(target: Host.HostSprite) -> bool:
		membership_walks += 1
		return super._host_window_contains_sprite(target)

	func _host_sprite_covers_viewport(sprite: Host.HostSprite, viewport_rect: Rect2, canvas_inverse: Transform2D,
			parent_visible: bool = true, parent_opacity: float = 1.0) -> bool:
		coverage_visits += 1
		return super._host_sprite_covers_viewport(sprite, viewport_rect, canvas_inverse, parent_visible, parent_opacity)

	func _sync_host_sprite_surface(wrapper: Control, sprite: Host.HostSprite) -> void:
		applied_sprite_count += 1
		super._sync_host_sprite_surface(wrapper, sprite)

	func _sync_host_window_canvas() -> bool:
		canvas_sync_count += 1
		return super._sync_host_window_canvas()

	func _start_engine() -> void:
		pass


var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var player := ProbePlayer.new()
	root.add_child(player)
	player.set_process(false)
	var host := Host.new("")
	var vm := VM.new(host)
	var window := Host.HostWindow.new(host)
	player.host = host
	player.vm = vm
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"value": window}
	player.is_title_mode = false
	_exercise_modal_parent_and_skin(player, host, window)
	_exercise_form_checked_choices(player, host, window)
	_exercise_original_modal_focus_stack(player, host, window)
	_exercise_cached_sibling_order_and_effect_retirement(player, host, vm, window)
	_exercise_atomic_cg_projection(player, host, vm, window)

	var sprite := _sprite(host)
	var child := _sprite(host)
	sprite.add_sprite(2, child)
	window.add_sprite(100, sprite)
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	sprite.texture = ImageTexture.create_from_image(image)
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls[sprite.get_instance_id()]
	var child_wrapper: Control = player.host_sprite_controls[child.get_instance_id()]
	var retired_texture := wrapper.get_node_or_null("NativeTexture") as TextureRect
	_expect(retired_texture != null and retired_texture.texture == sprite.texture, "Initial image needs exactly one texture control")

	_exercise_idle_projection_mutations(player, host, window, sprite, child, wrapper, child_wrapper)
	var original_position: Vector2 = wrapper.position
	var background_window := Host.HostWindow.new(host)
	wrapper.position += Vector2(5, 5)
	vm._dispatch_window_method(background_window, "Refresh", [])
	player._sync_host_window_canvas()
	_expect(wrapper.position != original_position, "Background window refresh must not invalidate active projection")
	vm._dispatch_window_method(window, "UpdateRect", [])
	player._sync_host_window_canvas()
	_expect(wrapper.position == original_position, "Active UpdateRect must invalidate the cached view")
	wrapper.position += Vector2(5, 5)
	host.call_host_function("UpdateWindow", [], vm)
	player._sync_host_window_canvas()
	_expect(wrapper.position == original_position, "Global UpdateWindow must invalidate the attached projection")

	# Exercise the actual in-place commit used by staged save restoration.
	var staged_button := _sprite(host)
	staged_button.is_button = true
	staged_button.btn_id = "RETYPE_BUTTON"
	staged_button.texture = sprite.texture
	staged_button.z_order = sprite.z_order
	staged_button.children.append(child)
	_expect(host._commit_staged_root(sprite, staged_button), "Staged restore must update the existing sprite in place")
	window.focus_sprite(sprite)
	player._sync_host_window_canvas()
	var button := wrapper.get_node_or_null("NativeButton") as TextureButton
	_expect(button != null and button.has_focus(), "Persistent sprite must become a focusable button")
	_expect(retired_texture == null or (retired_texture.get_parent() == null and retired_texture.texture == null), "Retyped texture must detach and release its texture immediately")
	_expect(player.host_sprite_controls[child.get_instance_id()] == child_wrapper and child_wrapper.get_parent() == wrapper, "Retyping must preserve child projection identity")
	if button != null:
		button.pressed.emit()
		var event := host.pop_command_for_window(window.get_instance_id())
		_expect(event.get("id") == sprite.btn_id, "Replacement button must deliver exactly one native command")
		_expect(not host.has_pending_commands(), "Replacement button must not connect duplicate callbacks")

	var alternate := _sprite(host)
	alternate.is_button = true
	alternate.is_enabled = false
	alternate.btn_id = "ALTERNATE_FOCUS"
	window.add_sprite(124, alternate)
	window.focus_sprite(alternate)
	player._sync_host_window_canvas()
	_expect(button != null and not button.has_focus(), "A disabled logical target must not leave the previous button keyboard-active")
	window.focus_sprite(sprite)
	player._sync_host_window_canvas()

	sprite.is_button = false
	sprite.btn_id = ""
	sprite.fields["control_type"] = "scroll_bar"
	sprite.fields["form_item_id"] = "RETYPE_SCROLL"
	sprite.fields["scroll_axis"] = "horz"
	sprite.fields["scroll_horz_range"] = 64
	sprite.fields["scroll_horz_pos"] = 20
	player._sync_host_window_canvas()
	var horizontal := wrapper.get_node_or_null("NativeScroll") as HSlider
	_expect(horizontal != null and horizontal.value == 20 and horizontal.has_focus(), "Button to horizontal slider must project slider value and keep HostWindow focus")

	alternate.is_enabled = true
	window.focus_sprite(alternate)
	player._sync_host_window_canvas()
	if horizontal != null:
		horizontal.grab_focus()
		player._sync_host_window_canvas()
		_expect(horizontal.has_focus() and window.focused_sprite == sprite and window.get_focus() == "RETYPE_SCROLL", "User focus on a slider must update HostWindow instead of snapping to the previous button")
	window.detach_sprite(alternate)
	if button != null:
		sprite.btn_id = "STALE_BUTTON_SENTINEL"
		button.pressed.emit()
		sprite.btn_id = ""
		_expect(button.get_parent() == null and not host.has_pending_commands(), "Retired button must not dispatch by deferred signal")
	sprite.fields["scroll_axis"] = "vert"
	sprite.fields["scroll_vert_range"] = 40
	sprite.fields["scroll_vert_pos"] = 13
	player._sync_host_window_canvas()
	var vertical := wrapper.get_node_or_null("NativeScroll") as VSlider
	_expect(vertical != null and vertical.value == 27 and vertical.max_value == 40 and vertical.has_focus(), "Same slider sprite changing axis must project top-origin 13 as Godot value 27 and retain focus")
	if horizontal != null:
		horizontal.value_changed.emit(5)
		_expect(horizontal.get_parent() == null and sprite.fields["scroll_vert_pos"] == 13 and not host.has_pending_commands(), "Retired slider must not dispatch or mutate a new axis")
	sprite.fields.erase("control_type")
	player._sync_host_window_canvas()
	var new_texture := wrapper.get_node_or_null("NativeTexture") as TextureRect
	_expect(new_texture != null and new_texture.texture == sprite.texture and wrapper.get_node_or_null("NativeScroll") == null, "Slider-to-image must leave only the current visual")
	_expect(player.host_sprite_controls[sprite.get_instance_id()] == wrapper, "HostSprite projection identity must remain stable across all transitions")

	# Model the mutations made between pre- and post-VM-batch projection.
	var adv := VM.CsxInstance.new("AdvScreen")
	vm.globals_by_name["adv"] = adv
	var temp := _sprite(host)
	temp.texture = sprite.texture
	var temp_id := temp.get_instance_id()
	adv.set_field("sprTemp", {"transition": temp})
	player._sync_host_window_canvas()
	var first_fallback: TextureRect = player.adv_temp_controls.get(temp_id, null)
	_expect(first_fallback != null and first_fallback.is_visible_in_tree(), "A new detached temp sprite must get a fallback in the same projection")
	# On the old player, installing the fallback explicitly also reproduces
	# simultaneous ownership once a later batch attaches the same sprite.
	if first_fallback == null:
		player._sync_adv_temp_sprites(adv)
		first_fallback = player.adv_temp_controls.get(temp_id, null)
	window.add_sprite(123, temp)
	player._sync_host_window_canvas()
	var temp_wrapper: Control = player.host_sprite_controls.get(temp_id, null)
	var temp_surface: TextureRect = temp_wrapper.get_node_or_null("NativeTexture") if temp_wrapper != null else null
	_expect(temp_surface != null and temp_surface.is_visible_in_tree() and not player.adv_temp_controls.has(temp_id), "HostWindow attach must advance ownership in the same projection")
	if first_fallback != null:
		_expect(first_fallback.texture == null and first_fallback.material == null and first_fallback.get_parent() == null, "Outgoing temp fallback releases references immediately")
	window.detach_sprite(temp)
	player._sync_host_window_canvas()
	var detached_fallback: TextureRect = player.adv_temp_controls.get(temp_id, null)
	_expect(detached_fallback != null and detached_fallback.is_visible_in_tree() and not player.host_sprite_controls.has(temp_id), "Temp detach must restore the fallback in the same projection")
	adv.set_field("sprTemp", {})
	player._sync_host_window_canvas()
	_expect(not player.adv_temp_controls.has(temp_id) and not player.adv_temp_materials.has(temp_id), "Removing temp from Adv must retire its fallback in the same projection")

	var bustup_manager := VM.CsxInstance.new("BustupManager")
	adv.set_field("bustupMan", bustup_manager)
	var bustup := _sprite(host)
	bustup.texture = sprite.texture
	bustup_manager.set_field("spr", [bustup])
	player._sync_host_window_canvas()
	var bustup_fallback := player.bustup_rects[0]
	_expect(bustup_fallback.is_visible_in_tree() and bustup_fallback.texture == bustup.texture, "Detached bustup must get a visible fallback in the same projection")
	# Give the old player a fallback so attaching also proves the stale duplicate.
	if bustup_fallback.texture == null:
		player._update_bustups()
	window.add_sprite(124, bustup)
	player._sync_host_window_canvas()
	_expect(not bustup_fallback.visible and bustup_fallback.texture == null and player.host_sprite_controls.has(bustup.get_instance_id()), "Attaching a bustup must immediately retire the fallback's visibility and texture")
	window.detach_sprite(bustup)
	player._sync_host_window_canvas()
	_expect(bustup_fallback.is_visible_in_tree() and bustup_fallback.texture == bustup.texture and not player.host_sprite_controls.has(bustup.get_instance_id()), "Detaching a bustup must restore only its fallback in the same projection")
	bustup_manager.set_field("spr", [])
	player._sync_host_window_canvas()
	_expect(not bustup_fallback.visible and bustup_fallback.texture == null, "Shrinking the bustup model must release ghost fallback slots")

	player.is_title_mode = true
	player._sync_host_window_canvas()
	_expect(wrapper.visible, "An authored visible root is not hidden by a title depth threshold")
	player.applied_sprite_count = 0
	player._sync_host_window_canvas()
	_expect(player.applied_sprite_count == 0, "Unchanged plain Title sprites must skip local view writes")
	sprite.is_visible = false
	player._sync_host_window_canvas()
	_expect(not wrapper.visible, "An authored hidden root remains hidden regardless of name and depth")
	sprite.is_visible = true
	sprite.z_order = 52000
	player.native_appreciation_mode = true
	player._sync_host_window_canvas()
	_expect(wrapper.visible, "The renderer must not substitute a gallery-specific visibility rule")
	player.applied_sprite_count = 0
	player._sync_host_window_canvas()
	_expect(player.applied_sprite_count == 0, "Unchanged plain Gallery sprites must skip local view writes")
	player.native_appreciation_mode = false
	vm.image = _sleeping_title()
	vm.ip = 0
	vm.is_halted = false
	player.canvas_sync_count = 0
	player._process_native_application_menu(Time.get_ticks_usec())
	_expect(vm.cooperative_yield_requested and vm.executed_instructions == 2 and player.canvas_sync_count == 2, "Title must still project after a VM batch that executed work")
	player.canvas_sync_count = 0
	player._process_native_application_menu(Time.get_ticks_usec())
	_expect(vm.cooperative_yield_requested and vm.executed_instructions == 2 and player.canvas_sync_count == 1 and wrapper.visible, "Sleeping Title must project once without a redundant zero-work pass")

	player.is_title_mode = false
	player.native_appreciation_mode = false
	_exercise_conservative_coverage(player, host, vm, window)
	window.detach_all_sprites()
	player._sync_host_window_canvas()
	_expect(player.host_sprite_controls.is_empty() and wrapper.get_parent() == null, "Detaching a surface clears the old projection in the same frame")
	root.remove_child(player)
	player.free()
	await process_frame
	await _exercise_saturated_message_fade()
	if failures > 0:
		quit(1)
		return
	print("PASS stable HostWindow wrappers retype, preserve focus/ownership, and avoid Story-only title scanning")
	quit(0)


# Use the real no-input Story scheduler and CanvasItem draw notifications.
# Reconstruct the last submitted glyphs in software and compare the entire
# independent HostWindow bitmap; headless tests do not claim GPU pixels.
func _exercise_saturated_message_fade() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(800, 600)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var p := ProbePlayer.new()
	viewport.add_child(p)
	p.set_process(false)
	p.host = Host.new("")
	p.vm = VM.new(p.host)
	p.vm.is_halted = false
	p.host.is_waiting_input = true
	p.is_initialized = true
	p.is_running = true
	var window := Host.HostWindow.new(p.host)
	window.viewport_size = Vector2i(220, 120)
	p.vm.data_vars.resize(5)
	p.vm.data_vars[4] = {"value": window}
	var receipts := [0]
	p.native_window_projection_committed.connect(func(): receipts[0] += 1)
	var sprite := _sprite(p.host)
	sprite.size = Vector2i(200, 104)
	sprite.position = Vector2i(4, 3)
	sprite.is_message_sprite = true
	sprite.message_style = {"font": {"size": "24"}, "text": {"color": "00FFFFFFH"}}
	sprite.set_default_message_speed(64, 16, 256)
	window.add_sprite(20, sprite)
	sprite.output_message("GAMOME")
	p.run_runtime_frame(0.0, 100_000)
	await process_frame
	await process_frame
	var wrapper: Control = p.host_sprite_controls.get(sprite.get_instance_id())
	var glyph = wrapper.get_node("NativeText/AuthoredGlyphs")
	var submitted := {"draws": 0, "rgba": window.readback_bitmap().image.get_data()}
	glyph.draw.connect(func() -> void:
		var text := Image.create(int(glyph.size.x), int(glyph.size.y), false, Image.FORMAT_RGBA8)
		var painted := TextReadback._paint_layout(text, glyph._layout, Vector2i.ZERO, glyph._key[1],
			glyph._border, glyph._count, glyph._reveal, TextReadback.Budget.new())
		_expect(painted, "independent software readback covers the actually submitted glyph layout")
		var layer := Bitmap.Layer.new()
		layer.extent = text.get_size()
		layer.transform.origin = wrapper.position
		layer.text_bitmap = text
		var full := Bitmap.Layer.new()
		full.extent = window.viewport_size
		full.children = [layer]
		submitted.rgba = Bitmap.compose(full).image.get_data()
		submitted.draws += 1)
	var prior_ms := 0
	var prior_pixels: PackedByteArray = submitted.rgba
	var ticks := [4, 8, 16, 24, 32, 48, 64, 68, 72, 80, 96, 112, 128, 132, 136, 144, 160, 176, 192,
		196, 200, 208, 224, 240, 256, 260, 264, 272, 288, 304, 320, 324, 328, 336, 352, 368, 400, 416, 432]
	var expected_draws := 0
	for ms: int in ticks:
		match ms:
			96: sprite.message_style["text"]["color"] = "0022E0ADH"
			112: sprite.message_style["font"]["size"] = "19"
			160: sprite.size.x = 31 # Rewrap the live prefix even while its alphas are unchanged.
			176: viewport.size = Vector2i(1000, 750)
			352:
				sprite.size.x = 140
				sprite.output_message("NEW LINE")
			400:
				sprite.set_default_message_speed(0, 0, 256)
				sprite.output_message("Instant")
		var before: int = submitted.draws
		p.run_runtime_frame(float(ms - prior_ms) / 1000.0, 100_000 + ms * 1000)
		await process_frame
		await process_frame
		var reference := window.readback_bitmap()
		var pixels: PackedByteArray = reference.image.get_data()
		var changed := pixels != prior_pixels
		_expect(reference.omitted_features == 0 and pixels == submitted.rgba,
			"All RGBA pixels from last glyph draw must match the stepped HostWindow at %d ms" % ms)
		# A resized viewport can redraw its CanvasItems independently of text.
		_expect(submitted.draws - before == int(changed) or (ms == 176 and submitted.draws == before + 1),
			"Only changed text ink or the viewport resize should submit a glyph draw at %d ms" % ms)
		_expect(p.vm.executed_instructions == 0 and p.host.is_waiting_input and not p.host.has_pending_commands()
			and p.host_sprite_controls[sprite.get_instance_id()] == wrapper, "Stable no-input HostWindow ownership")
		if ms == 176:
			_expect(p.host_window_canvas.scale == Vector2(1.25, 1.25), "Viewport change still reprojects input and canvas geometry")
		if ms == 336:
			_expect(not sprite.message_pending and sprite.message_elapsed_ms == 336.0 and p.host.message_reveal_revision == 1,
				"An elapsed authored reveal still reaches its original deadline")
		expected_draws += int(changed)
		prior_ms = ms
		prior_pixels = pixels
	_expect(expected_draws > 18 and expected_draws < ticks.size() and receipts[0] == ticks.size() + 1,
		"Real fractional fades and alternate layout/ink changes are present without dropping projection receipts")
	print("Entis fade gap: ticks=%d glyph_draws=%d window_receipts=%d" % [ticks.size(), submitted.draws, receipts[0]])
	var before_hidden: int = submitted.draws
	sprite.set_default_message_speed(64, 16, 256)
	sprite.output_message("MASK")
	sprite.is_visible = false
	p.run_runtime_frame(0.040, 100_000 + (prior_ms + 40) * 1000)
	await process_frame
	await process_frame
	_expect(not wrapper.is_visible_in_tree() and submitted.draws == before_hidden and sprite.message_elapsed_ms == 40.0,
		"A hidden message advances its Host clock without submitting visible glyphs")
	sprite.is_visible = true
	p.run_runtime_frame(0.0, 100_000 + (prior_ms + 40) * 1000)
	await process_frame
	await process_frame
	_expect(wrapper.is_visible_in_tree() and submitted.draws == before_hidden + 1
		and window.readback_bitmap().image.get_data() == submitted.rgba, "Showing a saturated hidden prefix presents its latest ink")
	p.run_runtime_frame(0.028, 100_000 + (prior_ms + 68) * 1000)
	await process_frame
	await process_frame
	_expect(sprite.message_visible_count == 2 and submitted.draws == before_hidden + 2
		and window.readback_bitmap().image.get_data() == submitted.rgba, "Newly admitted partial glyph cannot reuse hidden saturated ink")
	window.detach_sprite(sprite)
	p.run_runtime_frame(0.0, 100_000 + (prior_ms + 68) * 1000)
	_expect(not p.host_sprite_controls.has(sprite.get_instance_id()), "Retired message must lose its view")
	viewport.free()


func _exercise_idle_projection_mutations(
	player: ProbePlayer,
	host: Host,
	window: Host.HostWindow,
	sprite: Host.HostSprite,
	child: Host.HostSprite,
	wrapper: Control,
	child_wrapper: Control
) -> void:
	player.applied_sprite_count = 0
	player._sync_host_window_canvas()
	_expect(player.applied_sprite_count == 0, "Unchanged plain Story sprites must skip their local view writes")

	sprite.position = Vector2i(26, 33)
	sprite.transparency = 32
	player.applied_sprite_count = 0
	player._sync_host_window_canvas()
	_expect(player.applied_sprite_count == 1 and wrapper.position == Vector2(26, 33) and is_equal_approx(wrapper.modulate.a, 0.875), "Direct geometry/opacity mutation must project only the affected sprite")

	var label := wrapper.get_node("NativeText") as RichTextLabel
	sprite.is_message_sprite = true
	sprite.message_style = {"font": {"size": 17}, "text": {"color": "00FFFFFFH"}}
	sprite.set_default_message_speed(50, 0, 256)
	sprite.output_message("abcdef")
	player._sync_host_window_canvas()
	_expect(label.visible and label.visible_characters == 0 and label.get_theme_font_size("normal_font_size") == 17, "New message/style must project on the next pass")
	host.advance_sprite_animations(0.056)
	sprite.message_style["font"]["size"] = 24
	player._sync_host_window_canvas()
	_expect(label.visible_characters == 2 and label.get_theme_font_size("normal_font_size") == 24, "Animated reveal and in-place nested style edits must invalidate the idle snapshot")
	sprite.flush_message()
	player._sync_host_window_canvas()
	_expect(label.visible_characters == 6, "Flushing a message must update the projected reveal state")
	sprite.message_origin = Vector2i(11, 12)
	player._sync_host_window_canvas()
	_expect(label.position == Vector2(11, 12), "Direct message origin changes cannot reuse the old projection")
	sprite.is_message_sprite = false
	sprite.text_content = ""
	sprite.message_style = {}

	sprite.fields["effect_type"] = "FilterWhite"
	sprite.blending = 45
	player._sync_host_window_canvas()
	var image_control := wrapper.get_node("NativeTexture") as TextureRect
	var material := image_control.material as ShaderMaterial
	_expect(material != null and material.get_shader_parameter("blend_degree") == 45, "Entering an effect must bypass the simple sprite cache")
	sprite.blending = 101
	player._sync_host_window_canvas()
	_expect(material != null and material.get_shader_parameter("blend_degree") == 101, "An active shader effect must see new blend values every pass")
	sprite.fields.erase("effect_type")
	sprite.blending = 0
	player._sync_host_window_canvas()
	_expect(image_control.material == null, "Leaving an effect must restore the simple control state")

	var alternate_parent := _sprite(host)
	alternate_parent.position = Vector2i(141, 190)
	window.add_sprite(3, alternate_parent)
	child.position = Vector2i(8, 12)
	player._sync_host_window_canvas()
	alternate_parent.add_sprite(2, child)
	player._sync_host_window_canvas()
	_expect(child_wrapper.get_parent() == player.host_sprite_controls[alternate_parent.get_instance_id()] and child_wrapper.position == Vector2(8, 12), "Reparented wrapper must apply local coordinates even when sprite state is unchanged")
	sprite.add_sprite(2, child)
	window.detach_sprite(alternate_parent)
	player._sync_host_window_canvas()


func _exercise_cached_sibling_order_and_effect_retirement(player: ProbePlayer, host: Host, vm: VM, restore_window: Host.HostWindow) -> void:
	var window := Host.HostWindow.new(host)
	vm.data_vars[4]["value"] = window
	var parent := _sprite(host)
	var first := _sprite(host)
	var second := _sprite(host)
	window.add_sprite(10, parent)
	parent.add_sprite(3, first)
	parent.add_sprite(3, second)
	# A common depth and different attachment indices disambiguate stable ties.
	first.z_order = 3
	second.z_order = 3
	var im := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	im.fill(Color.WHITE)
	second.image = im
	second.texture = ImageTexture.create_from_image(im)
	player._sync_host_window_canvas()
	var first_view := player.host_sprite_controls[first.get_instance_id()] as Control
	var second_view := player.host_sprite_controls[second.get_instance_id()] as Control
	_expect(second_view.get_index() < first_view.get_index(), "Equal-depth paint order reverses attachment order")
	player._sync_host_window_canvas()
	_expect(second_view.get_index() < first_view.get_index(), "Cached paint order must preserve ties")
	first.z_order = 4
	player._sync_host_window_canvas()
	_expect(first_view.get_index() < second_view.get_index(), "A direct depth write invalidates existing sibling order")
	first.z_order = 3
	player._sync_host_window_canvas()
	_expect(second_view.get_index() < first_view.get_index(), "Restoring the tie uses source attachment order again")
	parent.children.assign([second, first])
	player._sync_host_window_canvas()
	_expect(first_view.get_index() < second_view.get_index(), "Reorder in place at identical size/depth must invalidate indices")

	var frames: Array = [0, 0, 2, 0, 0, 2, 2, 2, 0, 0, 2, 0, 0, 2, 2, 2]
	var result: Variant = vm._dispatch_sprite_method(second, "SetMeshWarpEffect", [frames, 2, 1, 1])
	_expect(result == 0, "Authored MeshWarp method accepts two valid frames")
	player._sync_host_window_canvas()
	var mesh := second_view.get_node_or_null("NativeMeshWarp") as MeshInstance2D
	_expect(mesh != null and mesh.mesh != null and mesh.texture == second.texture and mesh.visible,
		"Active MeshWarp binds mesh and source texture")
	second.fields.erase("effect_type")
	player._sync_host_window_canvas()
	_expect(mesh != null and not mesh.visible and mesh.mesh == null and mesh.texture == null,
		"Inactive MeshWarp retains neither mesh nor source texture")
	vm._dispatch_sprite_method(second, "SetMeshWarpEffect", [frames, 2, 1, 1])
	player._sync_host_window_canvas()
	_expect(mesh != null and mesh.mesh != null and mesh.visible, "Re-enabled MeshWarp rebuilds released refs")
	vm.data_vars[4]["value"] = restore_window
	player._sync_host_window_canvas()


func _exercise_atomic_cg_projection(player: ProbePlayer, host: Host, vm: VM, window: Host.HostWindow) -> void:
	var adv := VM.CsxInstance.new("AdvScreen")
	vm.globals_by_name["adv"] = adv
	var sprite := _sprite(host)
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	sprite.texture = ImageTexture.create_from_image(image)
	adv.set_field("sprCg", sprite)
	player.membership_walks = 0
	player._update_bustups(false)
	_expect(player.adv_cg_rect.texture == null and player.membership_walks == 0,
		"Pre-VM tone preparation cannot publish or search for a detached CG")
	player._sync_host_window_canvas()
	_expect(player.adv_cg_layer.visible and player.adv_cg_rect.texture == sprite.texture and player.membership_walks == 0,
		"A completed projection shows a detached CG without searching the authored tree again")

	window.add_sprite(10, sprite, false)
	player._sync_host_window_canvas()
	var wrapper := player.host_sprite_controls[sprite.get_instance_id()] as Control
	var native := wrapper.get_node("NativeTexture") as TextureRect
	_expect(native.texture == sprite.texture and native.visible and not player.adv_cg_layer.visible
		and player.adv_cg_rect.texture == null and player.adv_cg_material == null and player.membership_walks == 0,
		"Current projection owns the attached CG and retires the fallback in the same batch")
	player.applied_sprite_count = 0
	player._sync_host_window_canvas()
	_expect(player.applied_sprite_count == 0, "A plain CG can skip local projection writes")
	player.tone_material.set_shader_parameter("filter_mode", 1)
	player._sync_host_window_canvas()
	_expect(native.material is ShaderMaterial and native.material.get_shader_parameter("filter_mode") == 1,
		"Changing only the Tone inputs must invalidate the active CG")
	player.tone_material.set_shader_parameter("filter_mode", 0)
	player._sync_host_window_canvas()
	_expect(native.material == null, "Retiring Tone must clear the CG material before caching the plain view")

	# Tone can map an opaque source to non-opaque. Derive coverage from
	# the exact active immutable table, not the raw source pixel alone.
	var base_sprite := _sprite(host)
	var filter := Host.HostToneFilter.new(host)
	base_sprite.attach_tone_filter(filter)
	adv.set_field("sprAdvBase", base_sprite)
	player._update_bustups(false)
	_expect(player._host_sprite_has_opaque_surface(sprite),
		"The published identity Tone table keeps an opaque CG eligible for coverage")
	filter.set_general_tone(0, 0, 0, 0, 0, 0, -128, 0)
	player._update_bustups(false)
	_expect(not player._host_sprite_has_opaque_surface(sprite),
		"An alpha-reducing Tone endpoint must keep the background")
	filter.set_general_tone(0, 0, 0, 0, 0, 0, 0, 0)
	player._update_bustups(false)
	_expect(player._host_sprite_has_opaque_surface(sprite),
		"A newly published identity endpoint restores the coverage proof")
	var external_image := Image.create(256, 1, false, Image.FORMAT_RGBA8)
	external_image.fill(Color.WHITE)
	player.tone_material.set_shader_parameter("tone_lut", ImageTexture.create_from_image(external_image))
	_expect(not player._host_sprite_has_opaque_surface(sprite),
		"An unproven replacement LUT cannot inherit the old table's opacity proof")
	adv.set_field("sprAdvBase", null)
	player._update_bustups(false)

	window.detach_sprite(sprite)
	player._sync_host_window_canvas()
	_expect(player.adv_cg_layer.visible and player.adv_cg_rect.texture == sprite.texture and player.membership_walks == 0,
		"Detachment restores the fallback without consulting an earlier frame")
	var replacement := _sprite(host)
	adv.set_field("sprCg", replacement)
	_expect(player._is_current_adv_cg_sprite(replacement) and not player._is_current_adv_cg_sprite(sprite),
		"Standalone inspection never uses the previous projection's CG identity")
	vm.globals_by_name.erase("adv")
	player._sync_host_window_canvas()


func _exercise_conservative_coverage(player: ProbePlayer, host: Host, vm: VM, restore_window: Host.HostWindow) -> void:
	var window := Host.HostWindow.new(host)
	var parent := Host.HostSprite.new(31, host)
	var child := Host.HostSprite.new(32, host)
	parent.size = Vector2i(32, 32)
	parent.is_visible = true
	child.is_visible = true
	child.size = Vector2i(800, 600)
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	child.texture = ImageTexture.create_from_image(image)
	parent.add_sprite(2, child)
	window.add_sprite(1, parent)
	vm.data_vars[4]["value"] = window
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls[parent.get_instance_id()]
	_expect(player._host_window_has_viewport_surface(), "Unclipped opaque child fills the viewport")
	parent.transparency = 1
	player.coverage_visits = 0
	_expect(not player._host_window_has_viewport_surface() and player.coverage_visits == 1,
		"An alpha-reducing ancestor prunes coverage only, never child projection")
	parent.transparency = 0
	parent.is_visible = false
	player.coverage_visits = 0
	_expect(not player._host_window_has_viewport_surface() and player.coverage_visits == 1,
		"An invisible ancestor cannot prove coverage through a descendant")
	parent.is_visible = true
	_expect(player._host_window_has_viewport_surface(), "Directly re-enabled parent can qualify in the very next coverage pass")
	wrapper.clip_contents = true
	_expect(not player._host_window_has_viewport_surface(), "An ancestor clip must prevent false full-viewport coverage")
	wrapper.clip_contents = false
	child.fields["effect_type"] = "MeshWarp"
	_expect(not player._host_sprite_has_opaque_surface(child), "Mesh warp cannot hide the fallback using only its source image opacity")
	vm.data_vars[4]["value"] = restore_window
	player._sync_host_window_canvas()


func _exercise_modal_parent_and_skin(player: ProbePlayer, host: Host, window: Host.HostWindow) -> void:
	var form := _sprite(host)
	form.fields["form_page_id"] = "FORM_DISABLED"
	var skin := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	skin.fill(Color.TRANSPARENT)
	skin.set_pixel(2, 2, Color.WHITE)
	form.texture = ImageTexture.create_from_image(skin)
	var button := _sprite(host)
	button.is_button = true
	button.btn_id = "PARENT_CHILD"
	var source_art := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	source_art.fill(Color.GREEN)
	var disabled_art := source_art.duplicate()
	disabled_art.fill(Color.RED)
	button.btn_normal_tex = ImageTexture.create_from_image(source_art)
	button.btn_disabled_tex = ImageTexture.create_from_image(disabled_art)
	var slider := _sprite(host)
	slider.fields["form_item_id"] = "PARENT_SLIDER"
	slider.fields["control_type"] = "scroll_bar"
	form.add_sprite(4, button)
	form.add_sprite(2, slider)
	window.add_sprite(2, form)
	var popup := _sprite(host)
	popup.is_button = true
	popup.btn_id = "SEPARATE_POPUP"
	window.add_sprite(1, popup)
	player._sync_host_window_canvas()
	var button_control := (player.host_sprite_controls[button.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	var popup_control := (player.host_sprite_controls[popup.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	var slider_control := (player.host_sprite_controls[slider.get_instance_id()] as Control).get_node("NativeScroll") as Slider
	var back_color := (player.host_sprite_controls[form.get_instance_id()] as Control).get_node("NativeBackColor") as ColorRect
	_expect(not back_color.visible, "Textured skin's alpha corners must not be backed by an implicit black rectangle")
	form.set_back_color(0x123456, true)
	player._sync_host_window_canvas()
	_expect(back_color.visible and back_color.color.to_html(false) == "123456", "Explicit SetBackColor must still fill a textured form")
	form.enable(false)
	player._sync_host_window_canvas()
	_expect(button_control.disabled and not slider_control.editable and not popup_control.disabled, "Ancestor enable gates buttons and sliders, not an unrelated top-level popup")
	_expect(button_control.texture_disabled == button.btn_normal_tex, "An inherited gate must not switch the button to authored disabled art")
	button.enable(false)
	player._sync_host_window_canvas()
	_expect(button_control.texture_disabled == button.btn_disabled_tex, "A locally disabled control must still show authored disabled art")
	button.enable(true)
	form.texture = null
	form.fields.erase("back_color_override")
	player._sync_host_window_canvas()
	_expect(not back_color.visible, "A layout-only group with children and no image must still stay transparent")
	button_control.pressed.emit()
	slider_control.value_changed.emit(23)
	_expect(not host.has_pending_commands() and not slider.fields.has("scroll_horz_pos"), "Disabled ancestor must guard queued click/value signals as well")
	form.enable(true)
	player._sync_host_window_canvas()
	_expect(not button_control.disabled and slider_control.editable, "Re-enabled parent restores child input through the idle projection cache")
	window.detach_all_sprites()
	player._sync_host_window_canvas()


func _exercise_form_checked_choices(player: ProbePlayer, host: Host, window: Host.HostWindow) -> void:
	var form := _sprite(host)
	var forms := Host.HostResourceManager.new(host)
	var xml := """
	<form><window id="TEST_GROUPS" width="100" height="80">
		<button id="FIRST" group="true" /><button id="SECOND" group="false" />
		<button id="SWITCH" group="true" /><button id="MOMENTARY" group="true" />
	</window></form>"""
	_expect(forms._parse_skin_xml(xml.to_utf8_buffer()) and forms.create_form_page(form, "TEST_GROUPS") == 1, "Form XML grouping fixture must parse")
	var first := form.find_form_item("FIRST")
	var second := form.find_form_item("SECOND")
	var switch := form.find_form_item("SWITCH")
	var momentary := form.find_form_item("MOMENTARY")
	if first == null or second == null or switch == null or momentary == null:
		_expect(false, "Fixture must project all group members")
		return
	window.add_sprite(1, form)
	var checked_image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	checked_image.fill(Color.GREEN)
	switch.btn_pushed_tex = ImageTexture.create_from_image(checked_image)
	var hover_image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	hover_image.fill(Color.RED)
	switch.btn_focus_tex = ImageTexture.create_from_image(hover_image)
	var checked_hover_image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	checked_hover_image.fill(Color.BLUE)
	switch.button_extra_textures["pushed_focus"] = ImageTexture.create_from_image(checked_hover_image)
	player.vm._dispatch_sprite_method(form, "CheckButton", ["FIRST", -1])
	player.vm._dispatch_sprite_method(form, "CheckButton", ["SWITCH", -1])
	player._sync_host_window_canvas()
	var sw := (player.host_sprite_controls[switch.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	var peer := (player.host_sprite_controls[second.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	var plain := (player.host_sprite_controls[momentary.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	_expect(sw.texture_normal == switch.btn_pushed_tex and sw.texture_hover == switch.button_extra_textures["pushed_focus"], "Checked hover must select independent authored art")
	sw.mouse_entered.emit()
	sw.mouse_exited.emit()
	_expect(switch.is_button_checked() and not host.has_pending_commands(), "Hover changes presentation without changing selection or posting a command")
	sw.pressed.emit()
	player._sync_host_window_canvas()
	_expect(player.vm._dispatch_sprite_method(form, "IsButtonChecked", ["SWITCH"]) == 0 and sw.texture_hover == switch.btn_focus_tex and sw.texture_pressed == switch.button_extra_textures["pushed_focus"], "A singleton check toggles independently; transient press falls back to authored selected-hover art")
	sw.pressed.emit()
	_expect(player.vm._dispatch_sprite_method(form, "IsButtonChecked", ["SWITCH"]) == -1, "A second click restores the singleton check")
	peer.pressed.emit()
	peer.pressed.emit()
	_expect(player.vm._dispatch_sprite_method(form, "IsButtonChecked", ["FIRST"]) == 0 and player.vm._dispatch_sprite_method(form, "IsButtonChecked", ["SECOND"]) == -1, "Clicking a radio member selects only it; clicking it again cannot clear the group")
	plain.pressed.emit()
	_expect(not momentary.fields.has("checked") and player.vm._dispatch_sprite_method(form, "IsButtonChecked", ["MOMENTARY"]) == 0, "A momentary form button must not become a check")
	host.flush_window_commands(window.get_instance_id())
	window.detach_all_sprites()
	player._sync_host_window_canvas()


func _exercise_original_modal_focus_stack(player: ProbePlayer, host: Host, window: Host.HostWindow) -> void:
	var story := _sprite(host)
	story.is_button = true
	story.btn_id = "STORY_ACTION"
	window.add_sprite(12, story)
	window.focus_sprite(story)
	player._sync_host_window_canvas()
	var story_control := (player.host_sprite_controls[story.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	_expect(story_control.has_focus(), "Establish native Story focus before opening a dialog")

	var config_page := _sprite(host)
	config_page.fields["form_page_id"] = "TEST_PAGE_WITH_ARBITRARY_NAME"
	var config := _sprite(host)
	config.is_button = true
	config.btn_id = "CONFIG_ACTION"
	config_page.add_sprite(3, config)
	var outer_layout := _sprite(host)
	outer_layout.enable(false)
	outer_layout.add_sprite(50, config_page)
	window.add_sprite(10, outer_layout)
	var base_frame := VM.StackFrame.new("TestApplication")
	var config_frame := VM.StackFrame.new("TestFirstModal")
	config_frame.authored_form_ref = weakref(config_page)
	config_frame.has_native_command_poll = true
	player.vm.call_stack = [base_frame, config_frame]
	player._sync_host_window_canvas()
	var config_control := (player.host_sprite_controls[config.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	_expect(story.is_enabled and story_control.disabled and not story_control.has_focus(), "The modal owns projected input without changing Story script Enable")
	window.focus_sprite(config)
	player._sync_host_window_canvas()
	_expect(config_control.has_focus() and not config_control.disabled, "A disabled outer layout is not the registered form's input owner")
	config_page.enable(false)
	player._sync_host_window_canvas()
	_expect(config_control.disabled and not config_control.has_focus(), "The actual form's Enable remains authoritative inside the modal")
	config_page.enable(true)
	player._sync_host_window_canvas()

	var voice_page := _sprite(host)
	voice_page.fields["form_page_id"] = "TEST_CHILD_WITH_ARBITRARY_NAME"
	var voice := _sprite(host)
	voice.is_button = true
	voice.btn_id = "VOICE_ACTION"
	voice_page.add_sprite(3, voice)
	window.add_sprite(9, voice_page)
	var voice_frame := VM.StackFrame.new("TestNestedModal")
	voice_frame.authored_form_ref = weakref(voice_page)
	voice_frame.has_native_command_poll = true
	player.vm.call_stack.append(voice_frame)
	player._sync_host_window_canvas()
	var voice_control := (player.host_sprite_controls[voice.get_instance_id()] as Control).get_node("NativeButton") as TextureButton
	window.focus_sprite(voice)
	player._sync_host_window_canvas()
	_expect(voice_control.has_focus() and config_control.disabled and story_control.disabled, "Nested modal owns all keyboard and pointer interaction")
	config_control.focus_entered.emit()
	config_control.pressed.emit()
	_expect(window.focused_sprite == voice and not host.has_pending_commands(), "A stale focus or pressed signal cannot escape the front scope")

	window.detach_sprite(voice_page)
	player.vm.call_stack.pop_back()
	player._sync_host_window_canvas()
	_expect(config_control.has_focus() and story_control.disabled and not config_control.disabled, "Closing the nested modal restores the preceding eligible focus")
	window.detach_sprite(outer_layout)
	player.vm.call_stack.pop_back()
	player._sync_host_window_canvas()
	_expect(story_control.has_focus() and not story_control.disabled, "Returning to Story restores the Story focus")
	window.detach_all_sprites()
	player._sync_host_window_canvas()


func _sleeping_title() -> PackedByteArray:
	var image := PackedByteArray([2, 0, 4])
	_append_s32(image, 600_000)
	image.append_array(PackedByteArray([8, 5]))
	_append_s32(image, 1)
	var sleep_name := "Sleep".to_utf16_buffer()
	_append_s32(image, sleep_name.size() / 2)
	image.append_array(sleep_name)
	image.append_array(PackedByteArray([9, 1]))
	return image


func _append_s32(image: PackedByteArray, value: int) -> void:
	var offset := image.size()
	image.resize(offset + 4)
	image.encode_s32(offset, value)


func _sprite(host: Host) -> Host.HostSprite:
	var s := Host.HostSprite.new(0, host)
	s.is_visible = true
	s.size = Vector2i(20, 20)
	return s


func _expect(condition: bool, reason: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL ", reason)
