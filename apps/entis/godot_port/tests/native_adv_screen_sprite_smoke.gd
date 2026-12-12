extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const CsxVM = preload("res://scripts/csx_vm.gd")
const TestSupport = preload("res://tests/test_support.gd")

var _finish_started := false
var _renderer_node_refs: Array[WeakRef] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		_fail("Pass game directory after --")
		return
	var game_dir: String = args[0]
	var csx_path := game_dir.path_join("system/yosuga.csx")
	var noa_path := game_dir.path_join("data1.noa")
	var csx_hash := FileAccess.get_sha256(csx_path)
	var noa_hash := FileAccess.get_sha256(noa_path)
	var scene := load("res://scenes/adv_player.tscn") as PackedScene
	if scene == null:
		_fail("AdvPlayer scene must load")
		return
	var player = scene.instantiate()
	player.game_dir = game_dir
	player.start_in_title = false
	var save_dir: String = TestSupport.configure_player_saves(player, "native_adv_screen_sprite")
	root.add_child(player)
	var frames := 0
	while not player.is_initialized and frames < 300:
		await process_frame
		frames += 1
	if not player.is_initialized or not TestSupport.uses_isolated_saves(player.host, save_dir):
		await _finish(player, save_dir, 1, "Original AdvScreen must initialize with isolated test saves")
		return
	var adv = player.vm.globals_by_name.get("adv", null)
	if adv == null or not adv.has_method("get_field"):
		await _finish(player, save_dir, 1, "Original AdvScreen instance must exist")
		return
	var sprite: Host.HostSprite = adv.get_field("sprCg")
	frames = 0
	while not _has_published_image(player, sprite) and frames < 600:
		await process_frame
		frames += 1
	if not _has_published_image(player, sprite):
		await _finish(player, save_dir, 1, "Original opening scenario must publish its visible CG Sprite")
		return
	if sprite.filename != "B27A.eri" or sprite.size != Vector2i(800, 1200) or sprite.position != Vector2i(0, -300):
		await _finish(player, save_dir, 1, "The startup CG's original 800x1200 vertical-pan state must reach the renderer")
		return
	var story_window: Host.HostWindow = player.vm.data_vars[4].get("value", null) as Host.HostWindow if player.vm.data_vars.size() > 4 else null
	if story_window == null:
		await _finish(player, save_dir, 1, "Original Story HostWindow must be available for CG ownership inspection")
		return
	var sprite_id: int = sprite.get_instance_id()
	var host_window_occurrences := _count_host_sprite_occurrences(story_window.root_sprites, sprite_id)
	var host_wrapper: Control = player.host_sprite_controls.get(sprite_id, null)
	var host_texture_rect: TextureRect = host_wrapper.get_node_or_null("NativeTexture") as TextureRect if host_wrapper != null else null
	var host_owner_visible: bool = (
		host_texture_rect != null
		and host_texture_rect.texture == sprite.texture
		and host_texture_rect.is_visible_in_tree()
	)
	var adv_owner_visible: bool = (
		player.adv_cg_layer.visible
		and player.adv_cg_rect.is_visible_in_tree()
		and player.adv_cg_rect.texture == sprite.texture
	)
	var visible_owner_count := int(adv_owner_visible) + int(host_owner_visible)
	print(
		"CG_OWNER filename=%s host_window_occurrences=%d wrapper_present=%s host_owner_visible=%s compositor_active=%s host_layer_visible=%s bg_visible=%s adv_layer_visible=%s adv_rect_visible=%s visible_owners=%d"
		% [
			sprite.filename,
			host_window_occurrences,
			str(host_wrapper != null),
			str(host_owner_visible),
			str(player.story_window_compositor_active),
			str(player.host_window_layer.visible),
			str(player.bg_rect.visible),
			str(player.adv_cg_layer.visible),
			str(player.adv_cg_rect.is_visible_in_tree()),
			visible_owner_count
		]
	)
	if host_window_occurrences != 1 or host_wrapper == null:
		await _finish(player, save_dir, 1, "Natural B27A CG must appear exactly once in the active Story HostWindow tree")
		return
	if not host_owner_visible or adv_owner_visible or visible_owner_count != 1:
		await _finish(player, save_dir, 1, "Natural B27A CG must have exactly one visible renderer owner")
		return
	if player.adv_cg_rect.texture != null or player.adv_cg_rect.material != null:
		await _finish(player, save_dir, 1, "Inactive Adv CG renderer must release its texture and material references")
		return
	if host_wrapper.position != Vector2(sprite.position - sprite.rev_center) or host_wrapper.pivot_offset != Vector2(sprite.rev_center):
		await _finish(player, save_dir, 1, "HostWindow CG owner must preserve sprite position and reverse center")
		return
	if host_wrapper.size != Vector2(sprite.get_render_size()) or host_wrapper.scale != sprite.magnification or host_wrapper.rotation_degrees != sprite.rotation_degrees:
		await _finish(player, save_dir, 1, "HostWindow CG owner must preserve size, magnification, and rotation")
		return
	var expected_alpha := 1.0 - clampf(float(sprite.transparency) / 256.0, 0.0, 1.0)
	if not is_equal_approx(host_wrapper.modulate.a, expected_alpha):
		await _finish(player, save_dir, 1, "HostWindow CG owner must preserve sprite transparency")
		return
	var natural_effect_type := str(sprite.fields.get("effect_type", ""))
	var natural_alpha_mask := sprite.alpha_texture != null and sprite.alpha_range > 0 and sprite.alpha_range < 256
	var source_image: Image = sprite.texture.get_image()
	var texture_alpha_mode := int(source_image.detect_alpha()) if source_image != null else -1
	source_image = null
	var tone_use_lut := bool(player.tone_material.get_shader_parameter("use_tone_lut"))
	var tone_intensity := float(player.tone_material.get_shader_parameter("intensity"))
	var tone_filter_mode := int(player.tone_material.get_shader_parameter("filter_mode"))
	var tone_flags := int(player.tone_material.get_shader_parameter("tone_flags"))
	var original_tone_lut: Variant = player.tone_material.get_shader_parameter("tone_lut")
	var tone_active := tone_use_lut or tone_filter_mode != 0
	print("CG_REAL_EFFECT filename=%s effect=%s alpha_mask=%s alpha_range=%d alpha_blend=%d texture_alpha_mode=%d tone_active=%s tone_use_lut=%s tone_filter_mode=%d tone_flags=%d" % [sprite.filename, natural_effect_type, str(natural_alpha_mask), sprite.alpha_range, sprite.blending, texture_alpha_mode, str(tone_active), str(tone_use_lut), tone_filter_mode, tone_flags])
	if not tone_active or not natural_effect_type.is_empty() or natural_alpha_mask:
		await _finish(player, save_dir, 1, "Real B27A must exercise active tone in the no-effect/no-separate-mask handoff contract")
		return
	var original_tone_state := {
		"filter_mode": tone_filter_mode,
		"intensity": player.tone_material.get_shader_parameter("intensity"),
		"use_tone_lut": tone_use_lut,
		"tone_lut": original_tone_lut,
		"tone_flags": tone_flags,
	}
	var host_tone_material: ShaderMaterial = host_texture_rect.material as ShaderMaterial
	var expected_tone_lut: Variant = original_tone_lut if tone_use_lut else null
	if (host_tone_material == null
		or not host_texture_rect.has_meta("native_cg_tone_material")
		or host_tone_material.shader != player.tone_material.shader
		or bool(host_tone_material.get_shader_parameter("use_tone_lut")) != tone_use_lut
		or not is_equal_approx(float(host_tone_material.get_shader_parameter("intensity")), tone_intensity)
		or int(host_tone_material.get_shader_parameter("filter_mode")) != tone_filter_mode
		or int(host_tone_material.get_shader_parameter("tone_flags")) != tone_flags
		or host_tone_material.get_shader_parameter("tone_lut") != expected_tone_lut):
		await _finish(player, save_dir, 1, "HostWindow-owned B27A must carry the active Adv-CG tone shader parameters")
		return
	print("CG_TONE_REAL owner=HostWindow shader_match=true lut_match=%s texture_alpha_mode=%d" % [str(host_tone_material.get_shader_parameter("tone_lut") == expected_tone_lut), texture_alpha_mode])

	var adv_base := adv.get_field("sprAdvBase") as Host.HostSprite
	var authored_tone := adv_base.tone_filter
	if authored_tone == null:
		await _finish(player, save_dir, 1, "B27A must provide an actual authored Tone LUT")
		return
	var native_start := Time.get_ticks_usec()
	var authored_capture := story_window.readback_bitmap()
	var native_usec := Time.get_ticks_usec() - native_start
	var probe_tone := Host.HostToneFilter.new(null)
	probe_tone.set_general_tone(256, 0, -256, 0, -256, 0, 0, 0)
	# The running original scenario supplies the entire surface, including
	# the tall clipped CG. Use a known nonidentity LUT so the test cannot pass
	# by silently returning the untouched image.
	adv_base.attach_tone_filter(probe_tone)
	var start_readback := Time.get_ticks_usec()
	var toned := story_window.readback_bitmap()
	var readback_usec := Time.get_ticks_usec() - start_readback
	adv_base.attach_tone_filter(authored_tone)
	var witness := Vector2i(350, 100)
	var expected := Color(1.0, 0.0, 0.0, 1.0)
	var raw := sprite.image.get_pixelv(witness - sprite.position)
	if toned.image == null or toned.image.get_pixelv(witness) != expected or raw == expected:
		await _finish(player, save_dir, 1, "B27A Window readback must apply a nonidentity ADV LUT to the visible CG")
		return
	var expected_authored := Color8(authored_tone.red_table[raw.r8], authored_tone.green_table[raw.g8],
		authored_tone.blue_table[raw.b8], authored_tone.alpha_table[raw.a8])
	if authored_capture.image == null or (authored_tone.tone_flags & 12) != 0 or expected_authored.a != 1.0 or (
		authored_capture.image.get_pixelv(witness) != expected_authored):
		await _finish(player, save_dir, 1, "B27A readback must also apply its actual authored Tone LUT")
		return
	print("CG_TONE_READBACK_B27A plain=%s authored=%s probe=%s authored_usec=%d probe_usec=%d" % [
		raw, expected_authored, toned.image.get_pixelv(witness), native_usec, readback_usec])

	var replacement_tone_image := Image.create(256, 1, false, Image.FORMAT_RGBA8)
	for index in range(256):
		var value := float(index) / 255.0
		replacement_tone_image.set_pixel(index, 0, Color(1.0 - value, 1.0 - value, 1.0 - value, value))
	var replacement_tone_lut := ImageTexture.create_from_image(replacement_tone_image)
	player.tone_material.set_shader_parameter("filter_mode", 0)
	player.tone_material.set_shader_parameter("use_tone_lut", true)
	player.tone_material.set_shader_parameter("tone_lut", replacement_tone_lut)
	player.tone_material.set_shader_parameter("tone_flags", 0)
	player._sync_host_window_canvas()
	host_tone_material = host_texture_rect.material as ShaderMaterial
	if (host_tone_material == null
		or host_tone_material.get_shader_parameter("tone_lut") != replacement_tone_lut
		or not bool(host_tone_material.get_shader_parameter("use_tone_lut"))
		or not is_equal_approx(float(host_tone_material.get_shader_parameter("intensity")), tone_intensity)):
		await _finish(player, save_dir, 1, "Replacing the active tone LUT must update the HostWindow CG material")
		return
	var released_host_tone_material: ShaderMaterial = host_tone_material
	player.tone_material.set_shader_parameter("use_tone_lut", false)
	player.tone_material.set_shader_parameter("tone_lut", null)
	player.tone_material.set_shader_parameter("filter_mode", 0)
	player._sync_host_window_canvas()
	if (host_texture_rect.material != null
		or host_texture_rect.has_meta("native_cg_tone_material")
		or released_host_tone_material.get_shader_parameter("tone_lut") != null
		or bool(released_host_tone_material.get_shader_parameter("use_tone_lut"))):
		await _finish(player, save_dir, 1, "Disabling tone must drop the HostWindow LUT reference and cached material")
		return
	released_host_tone_material = null
	replacement_tone_lut = null
	for parameter: String in original_tone_state.keys():
		player.tone_material.set_shader_parameter(parameter, original_tone_state[parameter])
	player._sync_host_window_canvas()
	host_tone_material = host_texture_rect.material as ShaderMaterial
	if (host_tone_material == null
		or host_tone_material.get_shader_parameter("tone_lut") != expected_tone_lut
		or bool(host_tone_material.get_shader_parameter("use_tone_lut")) != tone_use_lut
		or not is_equal_approx(float(host_tone_material.get_shader_parameter("intensity")), tone_intensity)):
		await _finish(player, save_dir, 1, "Restoring original tone state must restore HostWindow CG parameters")
		return

	var tone_handoff_parent: Host.HostSprite = sprite.parent_sprite
	var tone_handoff_z_order := sprite.z_order
	if tone_handoff_parent == null or not tone_handoff_parent.children.has(sprite):
		await _finish(player, save_dir, 1, "Natural B27A CG must be nested for tone-owner handoff")
		return
	var tone_handoff_wrapper_ref: WeakRef = weakref(host_wrapper)
	var tone_handoff_texture_ref: WeakRef = weakref(host_texture_rect)
	var outgoing_host_tone_material: ShaderMaterial = host_tone_material
	if sprite.host != null:
		sprite.host.flush_sprite_commands(sprite.get_instance_id())
	tone_handoff_parent.children.erase(sprite)
	sprite.parent_sprite = null
	sprite.root_window = null
	player._sync_host_window_canvas()
	_renderer_node_refs.append(tone_handoff_wrapper_ref)
	_renderer_node_refs.append(tone_handoff_texture_ref)
	var tone_handoff_fallback_visible: bool = player.adv_cg_layer.visible and player.adv_cg_rect.is_visible_in_tree() and player.adv_cg_rect.texture == sprite.texture
	var fallback_tone_lut: Variant = player.adv_cg_material.get_shader_parameter("tone_lut") if player.adv_cg_material != null else null
	var outgoing_texture_rect: TextureRect = tone_handoff_texture_ref.get_ref() as TextureRect
	if (not tone_handoff_fallback_visible
		or player.adv_cg_material == null
		or bool(player.adv_cg_material.get_shader_parameter("use_tone_lut")) != tone_use_lut
		or not is_equal_approx(float(player.adv_cg_material.get_shader_parameter("intensity")), tone_intensity)
		or int(player.adv_cg_material.get_shader_parameter("filter_mode")) != tone_filter_mode
		or int(player.adv_cg_material.get_shader_parameter("tone_flags")) != tone_flags
		or fallback_tone_lut != expected_tone_lut
		or outgoing_texture_rect == null
		or outgoing_texture_rect.texture != null
		or outgoing_texture_rect.material != null
		or outgoing_texture_rect.has_meta("native_cg_tone_material")
		or outgoing_host_tone_material.get_shader_parameter("tone_lut") != null
		or bool(outgoing_host_tone_material.get_shader_parameter("use_tone_lut"))):
		await _finish(player, save_dir, 1, "Detached B27A must hand tone to the fallback and release the outgoing HostWindow tone material")
		return
	outgoing_host_tone_material = null
	outgoing_texture_rect = null
	tone_handoff_parent.add_sprite(tone_handoff_z_order, sprite)
	player._sync_host_window_canvas()
	host_wrapper = player.host_sprite_controls.get(sprite_id, null)
	host_texture_rect = host_wrapper.get_node_or_null("NativeTexture") as TextureRect if host_wrapper != null else null
	host_owner_visible = host_texture_rect != null and host_texture_rect.texture == sprite.texture and host_texture_rect.is_visible_in_tree()
	adv_owner_visible = player.adv_cg_layer.visible and player.adv_cg_rect.is_visible_in_tree() and player.adv_cg_rect.texture == sprite.texture
	visible_owner_count = int(host_owner_visible) + int(adv_owner_visible)
	host_tone_material = host_texture_rect.material as ShaderMaterial if host_texture_rect != null else null
	if (_count_host_sprite_occurrences(story_window.root_sprites, sprite_id) != 1
		or host_wrapper == null or host_wrapper == tone_handoff_wrapper_ref.get_ref()
		or not host_owner_visible or adv_owner_visible or visible_owner_count != 1
		or player.adv_cg_material != null or player.adv_cg_rect.texture != null or player.adv_cg_rect.material != null
		or host_tone_material == null
		or host_tone_material.get_shader_parameter("tone_lut") != expected_tone_lut
		or bool(host_tone_material.get_shader_parameter("use_tone_lut")) != tone_use_lut
		or not is_equal_approx(float(host_tone_material.get_shader_parameter("intensity")), tone_intensity)):
		await _finish(player, save_dir, 1, "Reattached B27A must restore one HostWindow tone owner and release fallback references")
		return
	print("CG_TONE_HANDOFF detached=fallback reattached=HostWindow visible_owners=%d lut_released=true" % visible_owner_count)

	player.tone_material.set_shader_parameter("use_tone_lut", false)
	player.tone_material.set_shader_parameter("tone_lut", null)
	player.tone_material.set_shader_parameter("filter_mode", 0)
	player._sync_host_window_canvas()
	if host_texture_rect.material != null or host_texture_rect.has_meta("native_cg_tone_material"):
		await _finish(player, save_dir, 1, "Synthetic effect tests must start without a stale tone shader")
		return
	var tile_effect := CsxVM.CsxInstance.new("EffectParam")
	var view_size := CsxVM.CsxInstance.new("ISize")
	view_size.set_field("w", 800)
	view_size.set_field("h", 600)
	var speed := CsxVM.CsxInstance.new("IPoint")
	speed.set_field("x", 1)
	speed.set_field("y", 0)
	tile_effect.set_field("strType", "TileImage")
	tile_effect.set_field("sizeView", view_size)
	tile_effect.set_field("ptSpeed", speed)
	tile_effect.set_field("nInterval", 100)
	tile_effect.set_field("nDegreeStep", 0)
	if sprite.set_effect_parameter(tile_effect) != 0:
		await _finish(player, save_dir, 1, "Native AdvScreen CG must accept Entis TileImage effect parameters")
		return
	player._sync_host_window_canvas()
	host_wrapper = player.host_sprite_controls.get(sprite_id, null)
	host_texture_rect = host_wrapper.get_node_or_null("NativeTexture") as TextureRect if host_wrapper != null else null
	var host_effect_material: ShaderMaterial = host_texture_rect.material as ShaderMaterial if host_texture_rect != null else null
	if host_effect_material == null or int(host_effect_material.get_shader_parameter("effect_mode")) != 1 or host_wrapper.size != Vector2(800, 600):
		await _finish(player, save_dir, 1, "HostWindow CG owner must render TileImage inside its 800x600 view rectangle")
		return
	var expected_repeat := Vector2(sprite.get_render_size()) / Vector2(sprite.texture.get_size())
	if host_effect_material.get_shader_parameter("repeat_scale") != expected_repeat:
		await _finish(player, save_dir, 1, "HostWindow TileImage must preserve the native view-to-source scale")
		return
	player.host.advance_sprite_animations(0.1)
	player._sync_host_window_canvas()
	host_effect_material = host_texture_rect.material as ShaderMaterial
	var expected_scroll := Vector2(sprite.fields.get("effect_scroll", Vector2i.ZERO)) / Vector2(sprite.texture.get_size())
	if host_effect_material == null or host_effect_material.get_shader_parameter("scroll_uv") != expected_scroll:
		await _finish(player, save_dir, 1, "HostWindow TileImage shader must follow the native per-frame scroll offset")
		return

	var clear_effect := CsxVM.CsxInstance.new("EffectParam")
	clear_effect.set_field("strType", "Nothing")
	if sprite.set_effect_parameter(clear_effect) != 0:
		await _finish(player, save_dir, 1, "Native CG effect state must be clearable after TileImage playback")
		return
	player._sync_host_window_canvas()
	var retained_effect_material: ShaderMaterial = host_texture_rect.get_meta("native_effect_material", null) as ShaderMaterial
	if (host_texture_rect.material != null or retained_effect_material == null
		or retained_effect_material.get_shader_parameter("alpha_mask_texture") != null
		or retained_effect_material.get_shader_parameter("shading_level_0") != null):
		await _finish(player, save_dir, 1, "Clearing TileImage must drop effect state and cached alpha/shading texture references")
		return

	# Test the separate alpha mask without TileImage or tone active; combined effects
	# and tone-plus-mask behavior are deliberately outside this compatibility contract.
	var original_alpha_texture: ImageTexture = sprite.alpha_texture
	var original_alpha_range := sprite.alpha_range
	var original_blending := sprite.blending
	var mask_image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	mask_image.fill(Color.WHITE)
	var synthetic_mask := ImageTexture.create_from_image(mask_image)
	mask_image = null
	sprite.alpha_texture = synthetic_mask
	sprite.alpha_range = 128
	sprite.blending = 64
	player._sync_host_window_canvas()
	host_effect_material = host_texture_rect.material as ShaderMaterial
	if (host_effect_material == null
		or int(host_effect_material.get_shader_parameter("effect_mode")) != 0
		or not bool(host_effect_material.get_shader_parameter("alpha_mask_ready"))
		or host_effect_material.get_shader_parameter("alpha_mask_texture") != synthetic_mask
		or int(host_effect_material.get_shader_parameter("alpha_mask_range")) != 128
		or int(host_effect_material.get_shader_parameter("alpha_mask_blend")) != 64):
		await _finish(player, save_dir, 1, "An independent HostWindow alpha mask must preserve the mask texture and range/blend")
		return
	sprite.alpha_texture = original_alpha_texture
	sprite.alpha_range = original_alpha_range
	sprite.blending = original_blending
	player._sync_host_window_canvas()
	retained_effect_material = host_texture_rect.get_meta("native_effect_material", null) as ShaderMaterial
	if (host_texture_rect.material != null or retained_effect_material == null
		or bool(retained_effect_material.get_shader_parameter("alpha_mask_ready"))
		or retained_effect_material.get_shader_parameter("alpha_mask_texture") != null):
		await _finish(player, save_dir, 1, "Clearing an independent alpha mask must release its host shader texture reference")
		return
	retained_effect_material = null
	synthetic_mask = null
	if not _exercise_temp_owner_handoff(player, story_window):
		await _finish(player, save_dir, 1, "Adv transition sprite must have one owner after each HostWindow attach/detach projection")
		return
	if not await _exercise_stale_temp_renderer_cleanup(player):
		await _finish(player, save_dir, 1, "A stale Adv temporary renderer must immediately release its texture/material ownership")
		return
	if FileAccess.get_sha256(csx_path) != csx_hash or FileAccess.get_sha256(noa_path) != noa_hash:
		await _finish(player, save_dir, 1, "Original CSX and NOA files must remain unchanged")
		return
	await _finish(player, save_dir, 0, "PASS real-resource B27A tone ownership/LUT handoff and independent synthetic TileImage/alpha/temp lifecycle")


func _finish(player: Variant, save_dir: String, exit_status: int, message: String) -> void:
	if _finish_started:
		return
	_finish_started = true
	var shutdown_bustup_rects: Array[TextureRect] = []
	var shutdown_temp_refs: Array[WeakRef] = []
	var shutdown_temp_node: TextureRect
	var shutdown_temp_material: ShaderMaterial
	if is_instance_valid(player):
		if player.host_window_canvas != null and is_instance_valid(player.host_window_canvas):
			for node: Node in player.host_window_canvas.get_children():
				_renderer_node_refs.append(weakref(node))
		if player.adv_temp_layer != null and is_instance_valid(player.adv_temp_layer):
			for node: Node in player.adv_temp_layer.get_children():
				_renderer_node_refs.append(weakref(node))
		for bustup: TextureRect in player.bustup_rects:
			shutdown_bustup_rects.append(bustup)
		shutdown_temp_refs = _install_temp_renderer_fixture(player)
		if shutdown_temp_refs.size() == 3:
			shutdown_temp_material = shutdown_temp_refs[2].get_ref() as ShaderMaterial
			if shutdown_temp_material == null:
				printerr("FAIL Synthetic temporary-renderer material must remain owned before shutdown")
				exit_status = 1
		else:
			printerr("FAIL Synthetic temporary-renderer shutdown fixture must be installed")
			exit_status = 1
		if player.has_method("_shutdown_runtime_session"):
			player.call("_shutdown_runtime_session")
		if not bool(player.get("runtime_shutdown")):
			printerr("FAIL AdvPlayer runtime shutdown hook did not complete")
			exit_status = 1
		if not player.host_sprite_controls.is_empty() or not player.adv_temp_controls.is_empty() or not player.adv_temp_materials.is_empty():
			printerr("FAIL Runtime shutdown must clear HostWindow and temporary renderer ownership maps")
			exit_status = 1
		if player.adv_temp_canvas != null and player.adv_temp_canvas.get_child_count() != 0:
			printerr("FAIL Runtime shutdown must detach all temporary renderer nodes while the player remains alive")
			exit_status = 1
		if shutdown_temp_refs.size() == 3:
			shutdown_temp_node = shutdown_temp_refs[0].get_ref() as TextureRect
			if shutdown_temp_node == null:
				printerr("FAIL Temporary renderer node must remain inspectable until the shutdown assertion")
				exit_status = 1
			elif (shutdown_temp_node.visible
				or not shutdown_temp_node.is_queued_for_deletion()
				or shutdown_temp_node.get_parent() != null
				or shutdown_temp_node.texture != null
				or shutdown_temp_node.material != null):
				printerr("FAIL Runtime shutdown must hide, queue, detach, and clear the temporary node's texture/material references")
				exit_status = 1
			if shutdown_temp_material == null:
				printerr("FAIL Temporary renderer material must remain inspectable until shader-reference checks")
				exit_status = 1
			elif (shutdown_temp_material.get_shader_parameter("tone_lut") != null
				or shutdown_temp_material.get_shader_parameter("alpha_mask_texture") != null
				or bool(shutdown_temp_material.get_shader_parameter("use_tone_lut"))
				or bool(shutdown_temp_material.get_shader_parameter("alpha_mask_ready"))
				or bool(shutdown_temp_material.get_shader_parameter("sprite_tile_image"))):
				printerr("FAIL Runtime shutdown must clear temporary material texture uniforms and active flags")
				exit_status = 1
		shutdown_temp_node = null
		shutdown_temp_material = null
		if player.host_window_canvas != null and player.host_window_canvas.get_child_count() != 0:
			printerr("FAIL Runtime shutdown must detach all HostWindow renderer wrappers")
			exit_status = 1
		if player.adv_cg_rect != null and (player.adv_cg_rect.texture != null or player.adv_cg_rect.material != null):
			printerr("FAIL Runtime shutdown must release the CG renderer's texture and material references")
			exit_status = 1
		if player.get("adv_cg_material") != null:
			printerr("FAIL Runtime shutdown must release the inactive Adv CG material cache")
			exit_status = 1
		if player.tone_material != null and player.tone_material.get_shader_parameter("tone_lut") != null:
			printerr("FAIL Runtime shutdown must release the tone-LUT texture reference")
			exit_status = 1
		if player.bg_rect != null and player.bg_rect.texture != null:
			printerr("FAIL Runtime shutdown must release the background renderer's texture reference")
			exit_status = 1
		for bustup: TextureRect in shutdown_bustup_rects:
			if is_instance_valid(bustup) and bustup.texture != null:
				printerr("FAIL Runtime shutdown must release each bustup renderer's texture reference")
				exit_status = 1
		if not player.bustup_rects.is_empty():
			printerr("FAIL Runtime shutdown must clear the bustup renderer slots")
			exit_status = 1
		player.free()
	await process_frame
	# Allow AudioServer to release WAV playback references after the runtime is torn down.
	await create_timer(0.25).timeout
	for node_ref: WeakRef in _renderer_node_refs:
		if node_ref.get_ref() != null:
			printerr("FAIL AdvPlayer teardown retained a renderer node after player release")
			exit_status = 1
	for temporary_ref: WeakRef in shutdown_temp_refs:
		if temporary_ref.get_ref() != null:
			printerr("FAIL AdvPlayer teardown retained a temporary renderer node, texture, or material")
			exit_status = 1
	TestSupport.remove_test_saves(save_dir)
	if exit_status == 0:
		print(message)
	else:
		printerr("FAIL ", message)
	quit(exit_status)


func _exercise_temp_owner_handoff(player: Variant, window: Host.HostWindow) -> bool:
	var adv: CsxVM.CsxInstance = player.vm.globals_by_name.get("adv", null)
	if adv == null:
		return false
	var old_temps: Variant = adv.get_field("sprTemp")
	var temp := Host.HostSprite.new(0, player.host)
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	temp.texture = ImageTexture.create_from_image(image)
	temp.size = image.get_size()
	temp.is_visible = true
	var id := temp.get_instance_id()
	adv.set_field("sprTemp", {"same_projection_handoff": temp})
	player._sync_host_window_canvas()
	var fallback: TextureRect = player.adv_temp_controls.get(id, null)
	var before: bool = fallback != null and fallback.is_visible_in_tree() and fallback.texture == temp.texture

	window.add_sprite(123, temp)
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls.get(id, null)
	var host_texture: TextureRect = wrapper.get_node_or_null("NativeTexture") if wrapper != null else null
	var attached: bool = (
		host_texture != null and host_texture.is_visible_in_tree() and host_texture.texture == temp.texture
		and not player.adv_temp_controls.has(id) and not player.adv_temp_materials.has(id)
		and fallback != null and fallback.get_parent() == null and fallback.texture == null and fallback.material == null
	)

	window.detach_sprite(temp)
	player._sync_host_window_canvas()
	var new_fallback: TextureRect = player.adv_temp_controls.get(id, null)
	var detached: bool = (
		new_fallback != null and new_fallback.is_visible_in_tree() and new_fallback.texture == temp.texture
		and not player.host_sprite_controls.has(id) and host_texture != null and host_texture.texture == null
	)
	adv.set_field("sprTemp", old_temps)
	player._sync_host_window_canvas()
	var removed: bool = not player.adv_temp_controls.has(id) and not player.adv_temp_materials.has(id)
	if before and attached and detached and removed:
		print("TEMP_OWNERSHIP fallback=1 HostWindow=1 restore_fallback=1 outgoing_refs_cleared=true same_projection=true")
		return true
	printerr("FAIL Adv temp ownership before=%s attached=%s detached=%s removed=%s" % [str(before), str(attached), str(detached), str(removed)])
	return false


func _exercise_stale_temp_renderer_cleanup(player: Variant) -> bool:
	if player == null or not is_instance_valid(player) or player.vm == null:
		printerr("FAIL Stale temporary-renderer test requires a live player VM")
		return false
	var adv_value: Variant = player.vm.globals_by_name.get("adv", null)
	if not adv_value is CsxVM.CsxInstance or not adv_value.get_field("sprTemp") is Dictionary:
		printerr("FAIL Stale temporary-renderer test requires the original Adv.sprTemp dictionary")
		return false
	var references := _install_temp_renderer_fixture(player)
	if references.size() != 3:
		printerr("FAIL Stale temporary-renderer fixture must create node, texture, and material weak refs")
		return false
	var stale_node := references[0].get_ref() as TextureRect
	var stale_material := references[2].get_ref() as ShaderMaterial
	if stale_node == null or stale_material == null:
		printerr("FAIL Stale temporary-renderer fixture must remain owned before it becomes stale")
		return false
	var stale_id := stale_node.get_instance_id()
	player._sync_adv_temp_sprites(adv_value as CsxVM.CsxInstance)
	if (player.adv_temp_controls.has(stale_id)
		or player.adv_temp_materials.has(stale_id)
		or stale_node.visible
		or not stale_node.is_queued_for_deletion()
		or stale_node.get_parent() != null
		or stale_node.texture != null
		or stale_node.material != null
		or stale_material.get_shader_parameter("tone_lut") != null
		or stale_material.get_shader_parameter("alpha_mask_texture") != null
		or bool(stale_material.get_shader_parameter("use_tone_lut"))
		or bool(stale_material.get_shader_parameter("alpha_mask_ready"))
		or bool(stale_material.get_shader_parameter("sprite_tile_image"))):
		printerr("FAIL Stale temporary-renderer cleanup must clear maps, node refs, and shader texture uniforms immediately")
		return false
	stale_node = null
	stale_material = null
	await process_frame
	for reference: WeakRef in references:
		if reference.get_ref() != null:
			printerr("FAIL Stale temporary-renderer cleanup retained a node, texture, or material after frame teardown")
			return false
	return true


func _install_temp_renderer_fixture(player: Variant) -> Array[WeakRef]:
	var references: Array[WeakRef] = []
	if (player == null or not is_instance_valid(player)
		or player.adv_temp_canvas == null
		or player.tone_material == null
		or player.tone_material.shader == null):
		return references
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	image = null
	var material := ShaderMaterial.new()
	material.shader = player.tone_material.shader
	material.set_shader_parameter("tone_lut", texture)
	material.set_shader_parameter("use_tone_lut", true)
	material.set_shader_parameter("alpha_mask_texture", texture)
	material.set_shader_parameter("alpha_mask_ready", true)
	material.set_shader_parameter("sprite_tile_image", true)
	var node := TextureRect.new()
	node.name = "ShutdownTempRendererFixture"
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_SCALE
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.texture = texture
	node.material = material
	player.adv_temp_canvas.add_child(node)
	var instance_id := node.get_instance_id()
	player.adv_temp_controls[instance_id] = node
	player.adv_temp_materials[instance_id] = material
	references.append(weakref(node))
	references.append(weakref(texture))
	references.append(weakref(material))
	return references


func _has_published_image(player: Variant, sprite: Host.HostSprite) -> bool:
	if sprite == null or not sprite.is_visible or sprite.texture == null:
		return false
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var view := wrapper.get_node_or_null("NativeTexture") as TextureRect if wrapper != null else null
	return view != null and view.is_visible_in_tree() and view.texture == sprite.texture


func _count_host_sprite_occurrences(sprites: Array, target_instance_id: int, parent_path: String = "root") -> int:
	var count := 0
	for index in range(sprites.size()):
		var sprite: Host.HostSprite = sprites[index] as Host.HostSprite
		if sprite == null:
			continue
		var sprite_path := "%s/%d:%s#%d" % [parent_path, index, sprite.filename, sprite.get_instance_id()]
		if sprite.get_instance_id() == target_instance_id:
			print("CG_HOST_TREE_PATH path=%s position=%s size=%s visible=%s" % [sprite_path, sprite.position, sprite.get_render_size(), sprite.is_visible])
			count += 1
		count += _count_host_sprite_occurrences(sprite.children, target_instance_id, sprite_path)
	return count


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	quit(1)
