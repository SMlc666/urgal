extends "res://tests/smoke_test_base.gd"

const Player = preload("res://scripts/adv_player.gd")
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const EXTENT := Vector2i(800, 600)

class ProbePlayer extends Player:
	func _ready() -> void:
		set_process(false)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var render := "--require-render" in OS.get_cmdline_user_args()
	if render and DisplayServer.get_name() == "headless":
		expect(false, "Projection pixels require an actual rendering display")
		return
	var vp := SubViewport.new()
	vp.size = EXTENT
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var player := ProbePlayer.new()
	vp.add_child(player)
	player.is_title_mode = false
	player.host = Host.new("")
	player.vm = VM.new(player.host)
	var window := Host.HostWindow.new(player.host)
	player.vm.data_vars.resize(5)
	player.vm.data_vars[4] = {"value": window}
	player.bg_rect = TextureRect.new()
	player.bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	player.bg_rect.texture = _solid_texture(EXTENT, Color.BLUE)
	player.bg_rect.size = Vector2(EXTENT)
	player.add_child(player.bg_rect)
	player.host_window_canvas = Control.new()
	player.host_window_canvas.size = Vector2(EXTENT)
	player.add_child(player.host_window_canvas)
	player.story_window_compositor_active = true

	var parent := Host.HostSprite.new(1)
	parent.size = EXTENT
	parent.is_visible = true
	var middle := Host.HostSprite.new(2)
	middle.size = EXTENT
	middle.is_visible = true
	var cover := _sprite(3, EXTENT, Color.RED)
	middle.add_sprite(0, cover)
	parent.add_sprite(0, middle)
	window.add_sprite(0, parent)
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	player._sync_story_background_visibility()
	expect(not player.bg_rect.visible, "A plain opaque descendant can hide the backdrop")
	var mask := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	mask.set_pixel(0, 0, Color.BLACK)
	mask.set_pixel(1, 0, Color.WHITE)
	parent.alpha_texture = ImageTexture.create_from_image(mask)
	parent.alpha_range = 8
	parent.blending = 128
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	player._sync_story_background_visibility()
	expect(player.bg_rect.visible, "An opaque grandchild does not hide the backdrop through the ancestor group mask")
	if render:
		var masked := await _pixels(vp)
		expect(masked.get_pixel(200, 300) == Color.BLUE and masked.get_pixel(600, 300) == Color.RED,
			"Actual masked projection exposes background only in the group mask hole")
	parent.alpha_texture = null
	expect(not player._host_window_has_viewport_surface(), "Coverage may not treat a still-projected group mask as retired")
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	player._sync_story_background_visibility()
	expect(not player.bg_rect.visible, "Removing the actual mask restores ordinary opaque coverage")
	player.host_window_canvas.size = Vector2.ZERO
	expect(not player._host_window_has_viewport_surface(), "Zero-sized logical viewport does not claim coverage")
	player.host_window_canvas.size = Vector2(EXTENT)
	var cover_view: Control = player.host_sprite_controls[cover.get_instance_id()]
	cover.magnification.x = 0.0
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	player._sync_story_background_visibility()
	expect(not cover_view.visible and player.bg_rect.visible and not cover.is_hit_at(1, 1),
		"A singular sprite cannot render, claim full coverage, or handle script hit tests")
	cover.magnification.x = 1.0
	cover.rotation_degrees = NAN
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	expect(not cover_view.visible and cover_view.get_transform().is_finite() and not cover.is_hit_at(1, 1),
		"Non-finite script rotation never reaches Godot or claims a hit")
	cover.rotation_degrees = 0.0
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	expect(cover_view.visible and cover.is_hit_at(1, 1), "A restored finite sprite becomes visible and hittable again")

	window.detach_sprite(parent)
	player._remove_stale_host_sprite_wrappers({})
	player._sync_story_background_visibility()
	var warped := _sprite(4, Vector2i(96, 96), Color.RED)
	warped.text_content = "Paint after bitmap"
	var foreground := _sprite(5, Vector2i(24, 24), Color.LIME)
	foreground.position = Vector2i(60, 60)
	warped.add_sprite(0, foreground)
	window.add_sprite(0, warped)
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	if render:
		var plain := await _pixels(vp)
		expect(plain.get_pixel(70, 70) == Color.LIME and plain.get_pixel(10, 75) == Color.RED,
			"Child art starts in front of normal texture")
	expect(warped.set_mesh_warp_effect([0, 0, 96, 0, 0, 96, 96, 96], 1, 1, 1) == 0, "Late identity MeshWarp fixture")
	for _pass in range(3):
		player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
		var wrapper: Control = player.host_sprite_controls[warped.get_instance_id()]
		var child_view: Control = player.host_sprite_controls[foreground.get_instance_id()]
		var mesh := wrapper.get_node_or_null("NativeMeshWarp") as MeshInstance2D
		var texture := wrapper.get_node("NativeTexture") as TextureRect
		var label := wrapper.get_node("NativeText") as RichTextLabel
		expect(mesh != null and mesh.visible and not texture.visible and texture.get_index() < mesh.get_index()
			and mesh.get_index() < label.get_index() and mesh.get_index() < child_view.get_index(),
			"Late MeshWarp must replace bitmap at a stable slot below label and child sprite")
	if render:
		var mesh_pixels := await _pixels(vp)
		expect(mesh_pixels.get_pixel(70, 70) == Color.LIME and mesh_pixels.get_pixel(10, 75) == Color.RED,
			"Actual mesh pixels preserve the same foreground layering")
	window.detach_sprite(warped)
	parent.detach_sprite(middle)
	middle.detach_sprite(cover)
	warped.detach_sprite(foreground)
	if render:
		player._remove_stale_host_sprite_wrappers({})
		await _mesh_warp_sdk_sampling(player, window, vp)
	player.vm.data_vars.clear()
	vp.free()
	finish_success("PASS native render projection guards" + (" and pixels" if render else ""))


# Source-contract math vs the actual Godot projection, not Windows pixels.
func _mesh_warp_sdk_sampling(player: Player, window: Host.HostWindow, vp: SubViewport) -> void:
	var sprite := Host.HostSprite.new(6)
	var art := Host.HostResource.new()
	art.image = Image.create(8, 8, false, Image.FORMAT_RGBA8)
	art.image.fill(Color.RED)
	art.image.fill_rect(Rect2i(4, 0, 4, 8), Color.GREEN)
	art.texture = ImageTexture.create_from_image(art.image)
	sprite.attach_image(art)
	sprite.is_visible = true
	var poses := [
		0.0, 0.0, 16.0, 0.0, 0.0, 16.0, 16.0, 16.0,
		16.0, 0.0, 32.0, 0.0, 16.0, 16.0, 32.0, 16.0,
	]
	var source := [2.0, 1.0, 6.0, 1.0, 2.0, 7.0, 6.0, 7.0]
	expect(sprite.set_mesh_warp_effect(poses, 2, 1, 1, source) == 0, "Set up two-pose source-contract warp")
	window.add_sprite(0, sprite)
	player.bg_rect.visible = true
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	var start := await _pixels(vp)
	expect(start.get_pixel(2, 4) == Color.RED and start.get_pixel(14, 4) == Color.GREEN
		and start.get_pixel(22, 4) == Color.BLUE, "MeshWarp framebuffer starts at the first pose with stable source UV")
	sprite.set_blend_degree(128)
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	var middle := await _pixels(vp)
	var red := middle.get_pixel(10, 4)
	var green := middle.get_pixel(22, 4)
	expect(middle.get_pixel(2, 4) == Color.BLUE
		and absf(red.r - 0.75) <= 0.006 and absf(red.b - 0.25) <= 0.006
		and absf(green.g - 0.75) <= 0.006 and absf(green.b - 0.25) <= 0.006,
		"MeshWarp midpoint shifts geometry and applies exactly one quadratic fade: %s %s" % [red, green])
	sprite.set_blend_degree(256)
	player._sync_host_sprite_children(window.root_sprites, player.host_window_canvas, {}, false)
	var end := await _pixels(vp)
	expect(end.get_pixel(22, 4) == Color.BLUE, "MeshWarp completes with a fully transparent last pose")
	window.detach_sprite(sprite)
	player._remove_stale_host_sprite_wrappers({})


func _solid_texture(extent: Vector2i, color: Color) -> ImageTexture:
	var image := Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _sprite(id: int, extent: Vector2i, color: Color) -> Host.HostSprite:
	var sprite := Host.HostSprite.new(id)
	var art := Host.HostResource.new()
	art.texture = _solid_texture(extent, color)
	art.image = Image.create(extent.x, extent.y, false, Image.FORMAT_RGBA8)
	art.image.fill(color)
	sprite.attach_image(art)
	sprite.is_visible = true
	return sprite


func _pixels(viewport: SubViewport) -> Image:
	for _frame in range(3):
		await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()
