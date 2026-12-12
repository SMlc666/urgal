extends "res://tests/smoke_test_base.gd"

const Player = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const Bitmap = preload("res://scripts/native_bitmap_compositor.gd")
const Geometry = preload("res://scripts/native_render_geometry.gd")
const Layout = preload("res://scripts/native_canvas_layout.gd")
const Affine = preload("res://scripts/native_affine_control.gd")
const EXTENT := Vector2i(256, 160)

class ProbePlayer extends Player:
	func _ready() -> void:
		set_process(false)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var render := "--require-render" in OS.get_cmdline_user_args()
	if render and DisplayServer.get_name() == "headless":
		expect(false, "CrossingAngle framebuffer comparison requires actual rendering")
		return
	_test_native_matrix_witnesses()
	var vp := SubViewport.new()
	vp.size = EXTENT
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var player := ProbePlayer.new()
	player.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vp.add_child(player)
	var host := Host.new()
	player.host = host
	var window := Host.HostWindow.new(host)
	window.viewport_size = EXTENT
	var background := _button(host, 1, "BELOW", EXTENT, Color.BLUE)
	window.add_sprite(1, background)
	var group := Host.HostSprite.new(2, host)
	group.is_visible = true
	group.position = Vector2i(75, 35)
	group.rev_center = Vector2i(7, 4)
	group.size = Vector2i(130, 100)
	group.magnification = Vector2(1.5, 2)
	group.sprite_parameters["rCrossingAngle"] = 60.0
	var top := _button(host, 3, "ABOVE", Vector2i(52, 28), Color.RED, true)
	top.position = Vector2i(32, 13)
	top.rev_center = Vector2i(3, 4)
	top.rotation_degrees = -30.0
	top.magnification = Vector2(-1, 0.75)
	top.sprite_parameters["rCrossingAngle"] = 125.0
	_test_detached_bustup_base(player, group)
	var original_rect := top.get_sprite_rect()
	group.add_sprite(0, top)
	window.add_sprite(0, group)
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	var top_view: Control = player.host_sprite_controls[top.get_instance_id()]
	var group_view: Control = player.host_sprite_controls[group.get_instance_id()]
	var top_carrier := Affine.carrier(top_view)
	var group_carrier := Affine.carrier(group_view)
	expect(top_carrier is Node2D and group_carrier is Node2D, "Nested skew sprites must each carry an exact affine basis")
	expect(group_carrier.get_parent() == player and top_carrier.get_parent() == group_view, "Affine branch keeps the native topology")
	var expected_group_basis := Transform2D(Vector2(1.5, 0), Vector2(1, sqrt(3.0)), Vector2.ZERO)
	var group_xform := group.get_sprite_local_transform()
	expect(group_xform.x.is_equal_approx(expected_group_basis.x) and group_xform.y.is_equal_approx(expected_group_basis.y)
		and (group_xform * Vector2(group.rev_center)).is_equal_approx(Vector2(group.position)), "Native 60-degree axes and pivot witness")
	var top_xform := top.get_sprite_to_host_transform()
	expect(top_xform.is_equal_approx(top_view.get_global_transform_with_canvas()), "CPU/Host and actual Godot canvas inherit the same skew chain")
	expect((top_xform * Vector2(top.rev_center)).is_equal_approx(group_xform * Vector2(top.position)), "Nested pivot stays anchored")
	expect(original_rect == top.get_sprite_rect(), "A separate GetRectangle ABI is not silently remapped")
	var solid := top_xform * Vector2(8, 10)
	var clear := top_xform * Vector2(40, 10)
	var outside := top_xform * Vector2(8, 35)
	expect(top.is_hit_at(roundi(solid.x), roundi(solid.y)) and top.is_hit_at(roundi(clear.x), roundi(clear.y))
		and not top.is_hit_at(roundi(outside.x), roundi(outside.y)), "Logical hits invert the skew matrix; alpha is a separate pointer policy")
	await _check_click(vp, host, window, solid, "ABOVE")
	await _check_click(vp, host, window, clear, "BELOW")
	await _check_click(vp, host, window, outside, "BELOW")
	var readback := window.readback_bitmap()
	expect(readback.status == Bitmap.Status.OK and readback.image != null, "Affine Window readback must produce an image")
	if readback.image != null:
		var solid_px := Vector2i(solid)
		var clear_px := Vector2i(clear)
		expect(readback.image.get_pixelv(solid_px) == Color.RED and readback.image.get_pixelv(clear_px) == Color.BLUE,
			"CPU affine readback places the sprite and its transparent region")
		if render:
			var gpu := await _pixels(vp)
			var mismatches := 0
			var compared := 0
			var inv := top_xform.affine_inverse()
			for y in EXTENT.y:
				for x in EXTENT.x:
					var local := inv * (Vector2(x, y) + Vector2(0.5, 0.5))
					# Exclude subpixel raster edge ties, compare all other pixels
					# including inside art, transparent area, and backdrop.
					if absf(local.x) < 0.1 or absf(local.x - 26.0) < 0.1 or absf(local.x - 52.0) < 0.1 						or absf(local.y) < 0.1 or absf(local.y - 28.0) < 0.1:
						continue
					compared += 1
					if gpu.get_pixel(x, y) != readback.image.get_pixel(x, y):
						mismatches += 1
			expect(compared > 39000 and mismatches == 0, "Actual GPU/CPU affine parity: %d pixels, %d mismatches" % [compared, mismatches])
			print("CrossingAngle framebuffer vs CPU: %d pixels; %d differences (excludes <=0.1 local pixel edges)" % [compared, mismatches])

	# Group mask scope remains local to the affine carrier's inner Control.
	var mask := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	mask.set_pixel(0, 0, Color.WHITE)
	mask.set_pixel(1, 0, Color.BLACK)
	group.alpha_image = mask
	group.alpha_texture = ImageTexture.create_from_image(mask)
	group.alpha_range = 8
	group.blending = 128
	var covered := _button(host, 4, "MASKED", Vector2i(28, 18), Color.GREEN)
	covered.is_button = false
	covered.position = Vector2i(82, 16)
	group.add_sprite(0, covered)
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	expect(Affine.carrier(group_view) == group_carrier, "A group mask does not replace its geometry")
	var masked_point := Vector2i(covered.get_sprite_to_host_transform() * Vector2(12, 8))
	var masked_cpu := window.readback_bitmap()
	expect(masked_cpu.status == Bitmap.Status.OK and masked_cpu.image.get_pixelv(Vector2i(solid)) == Color.RED
		and masked_cpu.image.get_pixelv(masked_point) == Color.BLUE, "CPU group mask stays in skewed parent-local coordinates")
	if render:
		var masks := await _pixels(vp)
		expect(masks.get_pixelv(Vector2i(solid)) == Color.RED and masks.get_pixelv(masked_point) == Color.BLUE,
			"Skewed GPU group mask composites both opaque and transparent halves in parent-local coordinates")
	group.detach_sprite(covered)
	group.alpha_image = null
	group.alpha_texture = null

	# Direct mutation also occurs during load/restore; don't rely on a setter.
	var top_identity := top_view.get_instance_id()
	group.sprite_parameters["rCrossingAngle"] = 180.0
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	var collapsed := window.readback_bitmap()
	expect(not group_view.visible and not top.is_hit_at(roundi(solid.x), roundi(solid.y))
		and collapsed.status == Bitmap.Status.OK and collapsed.image.get_pixelv(Vector2i(solid)) == Color.BLUE, "Collapsing an ancestor hides its complete branch without poisoning ordinary siblings")
	group.sprite_parameters["rCrossingAngle"] = NAN
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	expect(not group_view.visible and top_view.get_global_transform().is_finite()
		and window.readback_bitmap().status == Bitmap.Status.INVALID_TRANSFORM, "Nonfinite crossing must not reach Godot or produce invalid CPU pixels")
	top.sprite_parameters["rCrossingAngle"] = 90.0
	group.sprite_parameters["rCrossingAngle"] = 450.0
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	expect(Affine.carrier(top_view) == top_view and Affine.carrier(group_view) == group_view
		and top_view.get_instance_id() == top_identity and group_view.visible
		and top.get_sprite_to_host_transform().is_equal_approx(top_view.get_global_transform_with_canvas()), "Return to ordinary geometry retains controls and removes affine bridges")
	top.sprite_parameters["rCrossingAngle"] = 270.0
	player._sync_host_sprite_children(window.root_sprites, player, {}, false)
	var reflected := top.get_sprite_to_host_transform()
	expect(reflected.is_equal_approx(top_view.get_global_transform_with_canvas())
		and reflected.determinant() > 0.0, "270 degrees is the opposite handed basis, not default 90")
	var final_carrier := Affine.carrier(top_view)
	window.detach_sprite(group)
	player._remove_stale_host_sprite_wrappers({background.get_instance_id(): true})
	expect(final_carrier.get_parent() == null and player.get_child_count() == 1, "Retiring a branch removes affine nodes as well as controls")
	group.detach_sprite(top)
	window.detach_sprite(background)
	vp.free()
	host.shutdown_runtime()
	finish_success("PASS CrossingAngle geometry, CPU readback and viewport pointer" + (" plus framebuffer" if render else ""))


func _test_native_matrix_witnesses() -> void:
	# Observations of original eglGetRevolvedAxes with its EImageSprite 16.16
	# promotion. Keep the synthetic inputs and outputs, not executable bytes.
	var a := Geometry.sprite_transform(Vector2i(75, 35), Vector2i(7, 4), Vector2(1.5, 2.0), 0.0, 60.0)
	var b := Geometry.sprite_transform(Vector2i(32, 13), Vector2i(3, 4), Vector2(-1.0, 0.75), -30.0, 125.0)
	var c := Geometry.sprite_transform(Vector2i(163840, -260096), Vector2i(458767, -524267), Vector2(1.25, 1.875),
		42.0, 110.0, Geometry.EGL_FIXED_POSITION)
	expect(Vector2i(a.origin * 65536.0) == Vector2i(3964928, 1839713)
		and Vector2i(b.origin * 65536.0) == Vector2i(2284555, 557804)
		and Vector2i(c.origin * 65536.0) == Vector2i(-1130261, -182324), "Signed 16.16 origin matches original rotated/mirrored/explicit-fixed witnesses")
	var even := Geometry.sprite_transform(Vector2i.ZERO, Vector2i(1, 0), Vector2(-1.5 / 65536.0, 1.0), 0.0, 45.0)
	expect(Vector2i(even.origin * 65536.0) == Vector2i(2, 0), "Native 16.16 conversion rounds half ties to even")
	var unrepresentable := Geometry.sprite_transform(Vector2i(32768, 0), Vector2i(32767, 0), Vector2.ONE, 0.0, 45.0)
	var rounds_above_max := Geometry.sprite_transform(Vector2i(2147483647, 0), Vector2i(1, 0), Vector2(-0.5, 1.0),
		0.0, 45.0, Geometry.EGL_FIXED_POSITION)
	expect(not unrepresentable.is_finite() and not rounds_above_max.is_finite(), "Signed 16.16 refuses source coordinates or rounded results that overflow")


func _test_detached_bustup_base(player: ProbePlayer, sprite: Host.HostSprite) -> void:
	var view := Control.new()
	player.add_child(view)
	player.bustup_container = view
	player._sync_bustup_container_transform(sprite)
	var expected := Layout.fit(player.get_viewport_rect().size) * sprite.get_sprite_local_transform()
	expect(Affine.carrier(view) is Node2D and view.get_global_transform().is_equal_approx(expected),
		"Detached-bustup base preserves its original affine pose on the fitted canvas")
	player._sync_bustup_container_transform(null)
	expect(Affine.carrier(view) == view and view.visible, "Removing a skewed detached-bustup base retires its carrier")
	player.bustup_container = null
	view.free()


func _button(host: Host, id: int, name: String, extent: Vector2i, color: Color, cutout: bool = false) -> Host.HostSprite:
	var sprite := Host.HostSprite.new(id, host)
	sprite.is_visible = true
	sprite.is_button = true
	sprite.btn_id = name
	sprite.size = extent
	var image := Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)
	image.fill(color)
	if cutout:
		image.fill_rect(Rect2i(extent.x / 2, 0, extent.x / 2, extent.y), Color.TRANSPARENT)
	sprite.image = image
	sprite.texture = ImageTexture.create_from_image(image)
	sprite.btn_normal_img = image
	sprite.btn_normal_tex = sprite.texture
	sprite.fields["hit_transparency"] = not cutout
	return sprite


func _check_click(vp: SubViewport, host: Host, window: Host.HostWindow, point: Vector2, id: String) -> void:
	host.begin_command_scope(id)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	vp.push_input(motion, true)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		vp.push_input(event, true)
	await process_frame
	var cmd := host.peek_last_command_for_window(window.get_instance_id())
	expect(cmd.get("id") == id and host.pending_command_count() == 1, "Skew pointer at %s queues %s, got %s (%d)" % [point, id, cmd.get("id"), host.pending_command_count()])


func _pixels(viewport: SubViewport) -> Image:
	for _frame in range(3):
		await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()
