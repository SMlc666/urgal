extends SceneTree

const VM = preload("res://scripts/csx_vm.gd")
const AdvPlayerScript = preload("res://scripts/adv_player.gd")
const TONE_SHADER: Shader = preload("res://shaders/native_tone.gdshader")
const CsxHostClass = preload("res://scripts/csx_host.gd")
const RGB_TOLERANCE := 0.01
const ALPHA_TOLERANCE := 0.006

class ToneProjectionFixture extends "res://scripts/adv_player.gd":
	func _ready() -> void:
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)


var viewport: SubViewport
var parent_item: Node2D
var polygon: Polygon2D
var material: ShaderMaterial
var source_texture: ImageTexture
var mask_texture: ImageTexture
var tile_texture: ImageTexture
var fixture_player: Node
var effect_texture_rect: TextureRect
var shade_source: ImageTexture
var tone_filter: RefCounted
var tone_lut_material: ShaderMaterial
var shutdown_started := false

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("tone pixel renderer method: ", RenderingServer.get_current_rendering_method())
	var shader_source: String = TONE_SHADER.code
	var shader := Shader.new()
	# Disable framebuffer blending so readback exposes fragment output RGBA directly.
	shader.code = shader_source.replace("shader_type canvas_item;", "shader_type canvas_item;\nrender_mode blend_disabled;")
	material = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("filter_mode", 3)
	material.set_shader_parameter("intensity", 1.0)

	var source_image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	source_image.set_pixel(0, 0, Color(204.0 / 255.0, 102.0 / 255.0, 51.0 / 255.0, 128.0 / 255.0))
	source_texture = ImageTexture.create_from_image(source_image)
	var mask_image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	mask_image.set_pixel(0, 0, Color(128.0 / 255.0, 0.0, 0.0, 1.0))
	mask_texture = ImageTexture.create_from_image(mask_image)
	material.set_shader_parameter("alpha_mask_texture", mask_texture)

	viewport = SubViewport.new()
	viewport.size = Vector2i(1, 1)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	parent_item = Node2D.new()
	viewport.add_child(parent_item)
	polygon = Polygon2D.new()
	# Canvas origin is the viewport's top-left. At the only pixel center (0.5, 0.5),
	# this geometry gives barycentric UV exactly (0.5, 0.5), strictly inside the quad.
	polygon.polygon = PackedVector2Array([Vector2(-0.5, -0.5), Vector2(1.5, -0.5), Vector2(1.5, 1.5), Vector2(-0.5, 1.5)])
	polygon.uv = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN])
	polygon.vertex_colors = PackedColorArray([Color(0.5, 1.0, 0.25, 0.8), Color(0.5, 1.0, 0.25, 0.8), Color(0.5, 1.0, 0.25, 0.8), Color(0.5, 1.0, 0.25, 0.8)])
	polygon.texture = source_texture
	polygon.material = material
	parent_item.add_child(polygon)

	parent_item.modulate = Color(0.5, 0.75, 1.0, 0.5)
	polygon.modulate = Color(1.0, 0.5, 0.8, 0.5)
	polygon.self_modulate = Color(0.5, 1.0, 0.5, 0.5)

	await process_frame
	await process_frame
	var first: Variant = _read_pixel()
	if first == null:
		_fail("pixel readback unavailable; a supported rendered backend is required")
		return
	# Negative tone=(51,153,204,128)/255 then V*P*M*S.
	if not _assert_color(first, Color(0.025, 0.225, 0.08, 0.05), "tone + vertex/parent/child/self modulation"):
		return

	material.set_shader_parameter("alpha_mask_ready", true)
	material.set_shader_parameter("alpha_mask_range", 1.0)
	material.set_shader_parameter("alpha_mask_blend", 128.0)
	await process_frame
	await process_frame
	var masked: Variant = _read_pixel()
	if masked == null:
		_fail("pixel readback unavailable during alpha-mask case")
		return
	if not _assert_color(masked, Color(0.025, 0.225, 0.08, 0.05 * 128.0 / 255.0), "tone + alpha mask"):
		return

	# Give every vertex the same UV (0,.5), so the single viewport sample cannot
	# interpolate toward a texel boundary. With repeat (2,1), scroll .25/.75
	# produces source UV (.25,.5)/(.75,.5), exactly at each texel center.
	var tile_image := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	tile_image.set_pixel(0, 0, Color(204.0 / 255.0, 102.0 / 255.0, 51.0 / 255.0, 128.0 / 255.0))
	tile_image.set_pixel(1, 0, Color(64.0 / 255.0, 128.0 / 255.0, 192.0 / 255.0, 1.0))
	tile_texture = ImageTexture.create_from_image(tile_image)
	polygon.texture = tile_texture
	polygon.uv = PackedVector2Array([Vector2(0.0, 0.5), Vector2(0.0, 0.5), Vector2(0.0, 0.5), Vector2(0.0, 0.5)])
	polygon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	material.set_shader_parameter("alpha_mask_ready", false)
	material.set_shader_parameter("sprite_tile_image", true)
	material.set_shader_parameter("sprite_repeat_scale", Vector2(2.0, 1.0))
	material.set_shader_parameter("sprite_scroll_uv", Vector2(0.25, 0.0))
	await process_frame
	await process_frame
	var tile_first: Variant = _read_pixel()
	if tile_first == null:
		_fail("pixel readback unavailable during TileImage first-texel case")
		return
	if not _assert_color(tile_first, Color(0.025, 0.225, 0.08, 0.05), "TileImage first texel"):
		return
	material.set_shader_parameter("sprite_scroll_uv", Vector2(0.75, 0.0))
	await process_frame
	await process_frame
	var tile_second: Variant = _read_pixel()
	if tile_second == null:
		_fail("pixel readback unavailable during TileImage scroll case")
		return
	var second_expected := Color(0.125 * 191.0 / 255.0, 0.375 * 127.0 / 255.0, 0.1 * 63.0 / 255.0, 0.1)
	if not _assert_color(tile_second, second_expected, "TileImage scrolled second texel"):
		return
	material.set_shader_parameter("sprite_tile_image", false)
	polygon.texture = source_texture
	polygon.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE

	parent_item.modulate.a = 0.25
	await process_frame
	await process_frame
	var faded: Variant = _read_pixel()
	if faded == null:
		_fail("pixel readback unavailable during fade case")
		return
	if not _assert_color(faded, Color(0.025, 0.225, 0.08, 0.025), "tone + parent alpha fade"):
		return

	if not await _test_host_tone_filter():
		return
	if not await _test_production_cg_and_effects():
		return
	if not await _test_host_shading():
		return

	print("PASS tone shader pixel output")
	await _finish(0)


func _test_host_tone_filter() -> bool:
	tone_filter = CsxHostClass.HostToneFilter.new(null)
	if tone_filter.set_general_tone(-128, 0, 64, 0, 32, 2, 0, 0, 0) != 0:
		_fail("HostToneFilter rejected deterministic GeneralTone parameters")
		return false
	var lut: ImageTexture = tone_filter.get_tone_texture()
	if lut == null or lut.get_image() == null:
		_fail("HostToneFilter failed to generate its production LUT")
		return false
	var tone_shader := Shader.new()
	tone_shader.code = TONE_SHADER.code.replace("shader_type canvas_item;", "shader_type canvas_item;\nrender_mode blend_disabled;")
	tone_lut_material = ShaderMaterial.new()
	tone_lut_material.shader = tone_shader
	tone_lut_material.set_shader_parameter("use_tone_lut", true)
	tone_lut_material.set_shader_parameter("tone_lut", lut)
	tone_lut_material.set_shader_parameter("tone_flags", 0)
	parent_item.modulate = Color.WHITE
	polygon.modulate = Color.WHITE
	polygon.self_modulate = Color.WHITE
	polygon.vertex_colors = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE])
	polygon.texture = _solid_texture(Color(128.0 / 255.0, 128.0 / 255.0, 128.0 / 255.0, 1.0))
	polygon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	polygon.material = tone_lut_material
	await process_frame
	await process_frame
	var actual: Variant = _read_pixel()
	if actual == null:
		tone_lut_material.set_shader_parameter("tone_lut", null)
		tone_lut_material = null
		lut = null
		tone_filter.tone_texture = null
		tone_filter = null
		_fail("pixel readback unavailable during HostToneFilter LUT case")
		return false
	var passed := _assert_color(actual, Color(64.0 / 255.0, 159.0 / 255.0, 160.0 / 255.0, 1.0), "production HostToneFilter LUT")
	if not passed:
		return false
	var sprite := CsxHostClass.HostSprite.new(0, null)
	sprite.create_sprite(0x04000001, 1, 1)
	sprite.image.fill(Color8(128, 128, 128))
	sprite.attach_tone_filter(tone_filter)
	var capture := sprite.readback_bitmap_subtree()
	if capture.image == null or capture.omitted_features != 0:
		_fail("Tone-only CPU subtree must provide complete RGBA")
		return false
	passed = _assert_color(actual, capture.image.get_pixel(0, 0), "Mesa framebuffer versus CPU Tone readback")
	if not passed:
		return false
	# Exercise channel coupling and alpha lookup against the same real
	# fragment shader before the compositor's separate blend/coverage step.
	for flags: int in [2, 4, 8, 12]:
		var input := Color8(61, 144, 201, 173)
		tone_filter.set_general_tone(-40, 0, 23, 2, 21, 0, -32, 0, flags)
		tone_lut_material.set_shader_parameter("tone_lut", tone_filter.get_tone_texture())
		tone_lut_material.set_shader_parameter("tone_flags", flags)
		polygon.texture = _solid_texture(input)
		await process_frame
		await process_frame
		actual = _read_pixel()
		if actual == null or not _assert_color(actual, tone_filter.snapshot_bitmap_tone().apply(input), "Tone CPU vs GPU flags=%d" % flags):
			return false
	tone_lut_material.set_shader_parameter("tone_lut", null)
	polygon.material = material
	tone_lut_material = null
	tone_shader = null
	lut = null
	tone_filter.tone_texture = null
	tone_filter = null
	return passed


func _test_production_cg_and_effects() -> bool:
	polygon.hide()
	fixture_player = ToneProjectionFixture.new()
	viewport.add_child(fixture_player)
	fixture_player.vm = VM.new()
	fixture_player.host_window_canvas = Control.new()
	fixture_player.host_window_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(fixture_player.host_window_canvas)
	fixture_player.bg_rect = TextureRect.new()
	fixture_player.host_window_canvas.add_child(fixture_player.bg_rect)
	fixture_player._setup_tone_shader()
	fixture_player._on_tone_filter_updated("NEGATIVE")
	var cg := CsxHostClass.HostSprite.new(139, null)
	var art := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	art.set_pixel(0, 0, Color8(204, 102, 51))
	art.set_pixel(1, 0, Color8(64, 128, 192))
	cg.image = art
	cg.texture = ImageTexture.create_from_image(art)
	cg.is_visible = true
	cg.size = Vector2i(2, 1)
	cg.alpha_texture = mask_texture
	cg.alpha_range = 1
	cg.blending = 128
	var adv := VM.CsxInstance.new("ADV")
	adv.set_field("sprCg", cg)
	fixture_player.vm.globals_by_name["adv"] = adv
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	var item: Control = fixture_player.host_sprite_controls[cg.get_instance_id()]
	var cg_view := item.get_node("NativeTexture") as TextureRect
	var tone_view_material := cg_view.material as ShaderMaterial
	var half := 128.0 / 255.0
	if tone_view_material == null or tone_view_material.shader != TONE_SHADER or tone_view_material == fixture_player.tone_material:
		_fail("CG uses a separate material with the shared production Tone shader")
		return false
	if not await _check_live_pixel(Color(51.0 / 255.0 * half, 153.0 / 255.0 * half,
		204.0 / 255.0 * half, half), "host CG: Tone + leaf mask"):
		return false

	cg.fields["effect_type"] = "TileImage"
	cg.fields["effect_size"] = Vector2i(4, 1)
	cg.fields["effect_scroll"] = Vector2i(1, 0)
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	if cg_view.material != tone_view_material or not await _check_live_pixel(Color(191.0 / 255.0 * half,
		127.0 / 255.0 * half, 63.0 / 255.0 * half, half), "host CG: TileImage + Tone + leaf mask"):
		_fail("CG tile composition did not preserve the shared Tone material")
		return false
	cg.alpha_texture = null
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	if not await _check_live_pixel(Color8(191, 127, 63), "host CG: removed mask, retained TileImage + Tone"):
		return false

	# Two simultaneous effect sprites use one shader program, but changing
	# the second sprite's parameters must not change the first one's pixels.
	cg.fields["effect_type"] = "FilterLight"
	cg.blending = 32
	var second := CsxHostClass.HostSprite.new(141, null)
	second.texture = cg.texture
	second.size = cg.size
	second.position = Vector2i(10, 0)
	second.is_visible = true
	second.fields["effect_type"] = "FilterDark"
	second.blending = 192
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	fixture_player._sync_host_sprite(second, fixture_player.host_window_canvas, {}, false)
	var second_item: Control = fixture_player.host_sprite_controls[second.get_instance_id()]
	var first_fx := cg_view.material as ShaderMaterial
	var second_fx := (second_item.get_node("NativeTexture") as TextureRect).material as ShaderMaterial
	if first_fx == null or second_fx == null or first_fx == second_fx or first_fx.shader != second_fx.shader:
		_fail("effect instances must share their Shader but retain independent Material state")
		return false
	if first_fx.get_shader_parameter("blend_degree") != 32 or second_fx.get_shader_parameter("blend_degree") != 192:
		_fail("effect degrees leaked into another material")
		return false
	if not await _check_live_pixel(Color8(19, 121, 172), "host CG: FilterLight then Tone"):
		return false
	# Normal mode must still match the existing no-Tone effect output.
	fixture_player._on_tone_filter_updated("NORMAL")
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	if not await _check_live_pixel(Color8(236, 134, 83), "host CG: FilterLight baseline with Tone disabled"):
		return false
	fixture_player._on_tone_filter_updated("NEGATIVE")
	var passed := await _check_remaining_tone_combinations(cg, item, cg_view, art)
	fixture_player._release_host_sprite_renderer_refs(item)
	fixture_player._release_host_sprite_renderer_refs(second_item)
	fixture_player.vm = null
	_clear_shading_fixture()
	await process_frame
	return passed


func _check_remaining_tone_combinations(cg: CsxHostClass.HostSprite, item: Control, cg_view: TextureRect, source: Image) -> bool:
	var expected_filters := {
		"FilterWhite": Color8(39, 116, 154), "FilterLight": Color8(0, 89, 140),
		"FilterBlack": Color8(102, 179, 217), "FilterDark": Color8(115, 217, 255),
	}
	cg.blending = 64
	for effect: String in expected_filters:
		cg.fields["effect_type"] = effect
		fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
		if not await _check_live_pixel(expected_filters[effect], effect + " RGB before noncommuting Tone"):
			return false

	# Two source texels have distinct RGB; nonzero displacement must pick
	# the second before it is inverted. The Raster reveal uses an alpha LUT
	# mapping every input to opaque, which must not defeat the reveal fade.
	cg.fields["effect_type"] = "RasterScroll"
	cg.fields["effect_shaking_width"] = 1
	cg.fields["effect_mesh_size"] = 1
	cg.fields["effect_frequency"] = 4
	cg.fields["effect_transition"] = true
	cg.blending = 192
	var table := Image.create(256, 1, false, Image.FORMAT_RGBA8)
	for i in range(256):
		table.set_pixel(i, 0, Color8(255 - i, 255 - i, 255 - i, 255))
	fixture_player.tone_material.set_shader_parameter("tone_lut", ImageTexture.create_from_image(table))
	fixture_player.tone_material.set_shader_parameter("use_tone_lut", true)
	fixture_player.tone_material.set_shader_parameter("tone_flags", 0)
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	var shifted := Color8(191, 127, 63)
	var raster_alpha := 0.4375
	var raster_expected := Color(shifted.r * raster_alpha, shifted.g * raster_alpha, shifted.b * raster_alpha, raster_alpha)
	if not await _check_live_pixel(raster_expected, "RasterScroll samples shifted texel; alpha LUT does not undo reveal"):
		return false

	# Hand the same affected CG to the already supported detached texture
	# owner. It must bind equivalent effect, tone and coverage parameters.
	fixture_player.adv_cg_layer = Control.new()
	fixture_player.adv_cg_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	fixture_player.adv_cg_canvas = Control.new()
	fixture_player.adv_cg_rect = TextureRect.new()
	fixture_player.adv_cg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fixture_player.adv_cg_rect.stretch_mode = TextureRect.STRETCH_SCALE
	fixture_player.adv_cg_layer.add_child(fixture_player.adv_cg_canvas)
	fixture_player.adv_cg_canvas.add_child(fixture_player.adv_cg_rect)
	viewport.add_child(fixture_player.adv_cg_layer)
	item.hide()
	fixture_player._sync_adv_cg_sprite(cg)
	# The CG fallback's canvas fit targets an 800x600 display, while this
	# fixture samples a 1x1 SubViewport. Undo layout only, not material/geometry.
	fixture_player.adv_cg_canvas.scale = Vector2.ONE
	fixture_player.adv_cg_canvas.position = Vector2.ZERO
	var fallback_pass := await _check_live_pixel(raster_expected, "RasterScroll Tone survives CG owner handoff")
	fixture_player._release_adv_cg_renderer_refs()
	fixture_player.adv_cg_layer.queue_free()
	item.show()
	if not fallback_pass:
		return false

	fixture_player._on_tone_filter_updated("NEGATIVE")
	cg.fields["effect_type"] = "WaveCircle"
	cg.fields["effect_frequency"] = 6
	cg.fields["effect_transition"] = false
	cg.blending = 128
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	if not await _check_live_pixel(shifted, "WaveCircle displacement precedes Tone"):
		return false

	var shade_image := Image.create(3, 3, false, Image.FORMAT_RGBA8)
	shade_image.fill(Color8(32, 96, 160))
	cg.texture = ImageTexture.create_from_image(shade_image)
	cg.image = shade_image
	cg.size = Vector2i(3, 3)
	var shade_expected := {"ShadingOff": Color8(223, 159, 95), "ShadingLight": Color8(167, 119, 71)}
	for effect: String in shade_expected:
		cg.fields["effect_type"] = effect
		fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
		var shade_material := cg_view.material as ShaderMaterial
		if shade_material == null or shade_material.get_shader_parameter("shading_levels_ready") != true:
			_fail(effect + " must use the native levels, not the source-texture fallback")
			return false
		if not await _check_live_pixel(shade_expected[effect], effect + " color/level precedes Tone"):
			return false

	cg.texture = ImageTexture.create_from_image(source)
	cg.image = source
	cg.size = Vector2i(2, 1)
	cg.alpha_texture = mask_texture
	cg.alpha_range = 1
	var verts := [-1.0, 0.0, 1.0, 0.0, -1.0, 1.0, 1.0, 1.0]
	if cg.set_mesh_warp_effect(verts, 1, 1, 1) != 0:
		_fail("MeshWarp fixture rejected")
		return false
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	var mesh := item.get_node_or_null("NativeMeshWarp") as MeshInstance2D
	if mesh == null or not mesh.visible or mesh.material == null or cg_view.visible:
		_fail("Tone must bind to the visible MeshWarp rather than its inactive texture slot")
		return false
	var mesh_alpha := 0.75 * 128.0 / 255.0
	var mesh_pass := await _check_live_pixel(Color(shifted.r * mesh_alpha, shifted.g * mesh_alpha,
		shifted.b * mesh_alpha, mesh_alpha), "MeshWarp samples morphed texel then Tone/leaf mask/reveal")
	var material := mesh.material as ShaderMaterial
	cg.fields["effect_type"] = ""
	cg.alpha_texture = null
	fixture_player._sync_host_sprite(cg, fixture_player.host_window_canvas, {}, false)
	if mesh.material != null or material.get_shader_parameter("alpha_mask_texture") != null:
		_fail("MeshWarp retirement must unbind a retained material's texture references")
		return false
	return mesh_pass


func _check_live_pixel(expected: Color, label: String) -> bool:
	await process_frame
	await process_frame
	var actual: Variant = _read_pixel()
	if actual == null:
		_fail("real pixel readback unavailable: " + label)
		return false
	return _assert_color(actual, expected, label)


func _test_host_shading() -> bool:
	# This fixture renders over the transparent SubViewport. Remove the opaque LUT
	# polygon from the previous case so default source-over blending is isolated.
	if is_instance_valid(polygon):
		polygon.visible = false

	var codec: Object = ClassDB.instantiate("YzkCodec")
	if codec == null or not codec.has_method("build_shading_levels"):
		_fail("native codec build_shading_levels is unavailable")
		return false
	var bytes := PackedByteArray()
	bytes.resize(3 * 3 * 4)
	for index in range(0, bytes.size(), 4):
		bytes[index] = 32
		bytes[index + 1] = 96
		bytes[index + 2] = 160
		bytes[index + 3] = 128
	var levels: Array = codec.call("build_shading_levels", bytes, 3, 3)
	if levels.size() != 5:
		_fail("native codec failed to generate five synthetic shading levels")
		return false
	for level: PackedByteArray in levels:
		if level != bytes:
			_fail("native shading levels did not preserve uniform synthetic RGBA")
			return false
	codec = null

	fixture_player = AdvPlayerScript.new()
	fixture_player.host_window_canvas = Control.new()
	viewport.add_child(fixture_player.host_window_canvas)
	shade_source = _solid_texture(Color(32.0 / 255.0, 96.0 / 255.0, 160.0 / 255.0, 128.0 / 255.0))
	var sprite := CsxHostClass.HostSprite.new(140, null)
	sprite.is_visible = true
	sprite.size = Vector2i(1, 1)
	sprite.texture = shade_source
	sprite.image = shade_source.get_image()
	sprite.fields["effect_type"] = "ShadingOff"
	sprite.blending = 128
	# Exercise accumulated ancestor modulation, including alpha, on the production path.
	fixture_player.host_window_canvas.modulate = Color(0.5, 0.75, 1.0, 0.5)
	fixture_player._sync_host_sprite(sprite, fixture_player.host_window_canvas, {}, false)
	var wrapper: Control = fixture_player.host_sprite_controls.get(sprite.get_instance_id(), null)
	effect_texture_rect = wrapper.get_node_or_null("NativeTexture") if wrapper != null else null
	var effect_material := effect_texture_rect.material as ShaderMaterial if effect_texture_rect != null else null
	if effect_material == null or effect_material.get_shader_parameter("shading_levels_ready") != true:
		_fail("production HostSprite ShadingOff did not bind generated native levels")
		_clear_shading_fixture(sprite)
		return false
	await process_frame
	await process_frame
	var off: Variant = _read_pixel()
	if off == null:
		_fail("pixel readback unavailable during production ShadingOff case")
		_clear_shading_fixture(sprite)
		return false
	# The default CanvasItem alpha blend over transparent stores premultiplied RGB.
	# (4,18,40,64)/255 is the expected Mesa readback, pending CI confirmation.
	var off_expected := Color(4.0 / 255.0, 18.0 / 255.0, 40.0 / 255.0, 64.0 / 255.0)
	if not _assert_color(off, off_expected, "production ShadingOff with ancestor modulation"):
		_clear_shading_fixture(sprite)
		return false
	if not _assert_channel(off.a, 64.0 / 255.0, "production ShadingOff alpha"):
		_clear_shading_fixture(sprite)
		return false
	sprite.fields["effect_type"] = "ShadingLight"
	fixture_player._sync_host_sprite(sprite, fixture_player.host_window_canvas, {}, false)
	await process_frame
	await process_frame
	var light: Variant = _read_pixel()
	if light == null:
		_fail("pixel readback unavailable during production ShadingLight case")
		_clear_shading_fixture(sprite)
		return false
	var light_alpha := (128.0 / 255.0) * 0.5
	var light_expected := Color(
		(0.25 + 0.75 * 32.0 / 255.0) * 0.5 * light_alpha,
		(0.25 + 0.75 * 96.0 / 255.0) * 0.75 * light_alpha,
		(0.25 + 0.75 * 160.0 / 255.0) * light_alpha,
		light_alpha
	)
	var passed := _assert_color(light, light_expected, "production ShadingLight")
	if passed:
		passed = _assert_channel(light.a, light_alpha, "production ShadingLight alpha")
	if passed:
		# Upload into the same ImageTexture while intentionally leaving
		# sprite.image untouched. The renderer must use the newly uploaded
		# pixels and retire the old cache reservation immediately.
		var previous_levels: Array = effect_texture_rect.get_meta("native_shading_levels")
		var previous_owner: WeakRef = weakref(effect_texture_rect.get_meta("native_shading_reservation"))
		var same_id := shade_source.get_instance_id()
		var replacement := Image.create(3, 3, false, Image.FORMAT_RGBA8)
		replacement.fill(Color8(192, 64, 32, 128))
		shade_source.update(replacement)
		if shade_source.get_instance_id() != same_id or not previous_levels.is_empty() or previous_owner.get_ref() != null or effect_material.get_shader_parameter("shading_levels_ready") == true:
			_fail("same-ID texture update left stale Shading levels or charged ownership")
			_clear_shading_fixture(sprite)
			return false
		sprite.fields["effect_type"] = "ShadingOff"
		fixture_player._sync_host_sprite(sprite, fixture_player.host_window_canvas, {}, false)
		passed = await _check_live_pixel(Color8(24, 12, 8, 64), "production Shading after in-place texture upload")
	_clear_shading_fixture(sprite)
	return passed


func _assert_channel(actual: float, expected: float, label: String) -> bool:
	print("sample ", label, ": actual=", actual, " expected=", expected, " tolerance=", ALPHA_TOLERANCE)
	if absf(actual - expected) > ALPHA_TOLERANCE:
		_fail("%s expected %.6f ± %.4f, got %.6f" % [label, expected, ALPHA_TOLERANCE, actual])
		return false
	return true


func _solid_texture(color: Color) -> ImageTexture:
	var image := Image.create(3, 3, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _clear_shading_fixture(sprite: RefCounted = null) -> void:
	if is_instance_valid(effect_texture_rect):
		var cached_material := effect_texture_rect.get_meta("native_effect_material", null) as ShaderMaterial
		if cached_material != null and fixture_player != null:
			fixture_player._clear_host_native_effect_material_cache(effect_texture_rect)
		effect_texture_rect.texture = null
		effect_texture_rect.material = null
		if effect_texture_rect.has_meta("native_effect_material"):
			effect_texture_rect.remove_meta("native_effect_material")
	if is_instance_valid(fixture_player):
		if is_instance_valid(fixture_player.host_window_canvas):
			fixture_player._release_host_sprite_renderer_refs(fixture_player.host_window_canvas)
			fixture_player.host_window_canvas.queue_free()
		fixture_player.host_sprite_controls.clear()
		# AdvPlayer is a detached test-owned Node; dropping this reference alone
		# would leave it in ObjectDB until process exit.
		fixture_player.queue_free()
	fixture_player = null
	effect_texture_rect = null
	shade_source = null
	if sprite != null:
		sprite.texture = null
		sprite.image = null
	sprite = null


func _read_pixel() -> Variant:
	if not is_instance_valid(viewport):
		return null
	var image: Image = viewport.get_texture().get_image()
	if image == null or image.is_empty():
		return null
	return image.get_pixel(0, 0)


func _assert_color(actual: Color, expected: Color, label: String) -> bool:
	print("sample ", label, ": actual=", actual, " expected=", expected, " rgb_tol=", RGB_TOLERANCE, " alpha_tol=", ALPHA_TOLERANCE)
	var actual_channels := [actual.r, actual.g, actual.b, actual.a]
	var expected_channels := [expected.r, expected.g, expected.b, expected.a]
	for index in range(4):
		var tolerance := ALPHA_TOLERANCE if index == 3 else RGB_TOLERANCE
		if absf(actual_channels[index] - expected_channels[index]) > tolerance:
			_fail("%s channel %d expected %.6f ± %.4f, got %.6f" % [label, index, expected_channels[index], tolerance, actual_channels[index]])
			return false
	return true


func _cleanup() -> void:
	if fixture_player != null:
		_clear_shading_fixture()
	if is_instance_valid(viewport):
		root.remove_child(viewport)
		viewport.queue_free()
	if is_instance_valid(polygon):
		polygon.material = null
		polygon.texture = null
	if tone_lut_material != null:
		tone_lut_material.set_shader_parameter("tone_lut", null)
		if is_instance_valid(polygon) and polygon.material == tone_lut_material:
			polygon.material = null
		tone_lut_material = null
	polygon = null
	parent_item = null
	material = null
	source_texture = null
	mask_texture = null
	tile_texture = null
	if tone_filter != null:
		tone_filter.tone_texture = null
		tone_filter = null
	viewport = null


func _finish(exit_code: int) -> void:
	if shutdown_started:
		return
	shutdown_started = true
	_cleanup()
	# Let queue_free() run and allow the viewport/canvas renderer resources to
	# retire before either successful or failed process exit.
	await process_frame
	await process_frame
	await process_frame
	quit(exit_code)


func _fail(message: String) -> void:
	printerr("FAIL tone shader pixel smoke: ", message)
	_finish.call_deferred(1)
