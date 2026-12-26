extends RefCounted

const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const Fixture := preload("res://tests/siglus/native_texture_frame_contract.gd")
const COLORS := [
	[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 0, 255],
	[0, 255, 255, 255], [255, 0, 255, 255], [255, 255, 255, 255], [85, 85, 85, 255],
]

static func _plan(transform: Dictionary, size := Vector2i(8, 8), clip: Variant = null) -> Dictionary:
	var plan := Fixture._plan(["probe"], "")
	plan.logical_size = [size.x, size.y]
	plan.passes[0]["clear_color"] = [0.0, 0.0, 0.0, 1.0]
	plan.passes[0].commands[0].transform = transform
	plan.passes[0].commands[0]["scissor_rect"] = clip
	return plan


static func _expected(size: Vector2i, source_at: Callable) -> PackedByteArray:
	var result := PackedByteArray()
	for y: int in size.y:
		for x: int in size.x:
			var i: int = source_at.call(x, y)
			result.append_array(PackedByteArray(COLORS[i] if i >= 0 else [0, 0, 0, 255]))
	return result


static func run(check: Callable, vulkan: bool) -> void:
	var textures := {"probe": {"width": 4, "height": 2}}
	var rotated := _plan({"fit": "PixelRect", "x": 2, "y": 2, "pivot": [1., 1., 0.], "rotate": PI / 2.0})
	var anchor := _plan({"fit": "PixelRect", "x": 6, "y": 3, "object_anchor": true,
		"pivot": [1., 0., 0.], "texture_center": [2., 1.],
		"src_clip": {"left": -2, "top": -1, "right": 0, "bottom": 1}})
	var flip := _plan({"fit": "PixelRect", "x": 6, "y": 2, "scale_x": -1., "scale_y": 1.},
		Vector2i(8, 8), {"left": 3, "top": 0, "right": 5, "bottom": 8})
	var legacy_flip := flip.duplicate(true)
	legacy_flip.passes[0].commands[0].transform = {"fit": "PixelRect", "x": 6, "y": 2,
		"scale": [-1., 1., 1.], "rotate": [0., 0., 0.], "pivot": [0., 0., 0.]}
	var crop := _plan({"fit": "FullScreen", "src_clip": {"left": 1, "top": 0, "right": 3, "bottom": 2}}, Vector2i(2, 2))
	var normal := _plan({"fit": "PixelRect", "x": 1, "y": 1})
	var zero := _plan({"fit": "PixelRect", "scale_x": 0.0})
	var invalid := _plan({"fit": "PixelRect", "pivot": [1., 2.]})
	var invalid_number := _plan({"fit": "PixelRect", "rotate": "not a number"})

	var rotated_params: Dictionary = Renderer._pack_sprite_2d_rd_params(8, 8, rotated.passes[0].commands[0], 0, null, textures)
	var normal_params: Dictionary = Renderer._pack_sprite_2d_rd_params(8, 8, normal.passes[0].commands[0], 0, null, textures)
	check.call(rotated_params.ok and rotated_params.params.size() == 64 and rotated_params.params[43] == 1.0
		and normal_params.ok and normal_params.params[43] == 0.0, "Affine dispatch uses the quad path only when needed")
	var incomplete: Dictionary = normal.passes[0].commands[0].duplicate(true)
	incomplete.uniforms["wipe_fx_mode"] = 5
	check.call(not Renderer._pack_sprite_2d_rd_params(8, 8, incomplete, 0, null, textures).ok,
		"An old mode-only IR cannot be mistaken for a rendered effect")
	incomplete.uniforms["wipe_fx_code"] = 10
	incomplete.uniforms["wipe_fx_params"] = [0.5, 1.0, 0.0, 0.0]
	check.call(not Renderer._pack_sprite_2d_rd_params(8, 8, incomplete, 0, null, textures).ok,
		"An active dual-source effect without a leased secondary refuses")
	incomplete.uniforms["wipe_fx_code"] = 1
	incomplete.uniforms["wipe_fx_params"] = [0.5, 1.0, 0.0, 1.0]
	check.call(not Renderer._pack_sprite_2d_rd_params(8, 8, incomplete, 0, null, textures).ok,
		"A malformed single-source effective parameter refuses")
	check.call(not Renderer._pack_mesh_3d_rd_params(8, 8, incomplete, textures).ok,
		"An active mesh wipe refuses instead of substituting an ordinary mesh")
	var crop_params: Dictionary = Renderer._pack_sprite_2d_rd_params(2, 2, crop.passes[0].commands[0], 0, null, textures)
	check.call(crop_params.ok and crop_params.params.slice(12, 16) == PackedFloat32Array([0.25, 0., 0.75, 1.]),
		"Fullscreen clip selects texture UV coordinates rather than clipping the target rectangle")
	var flip_cmd: Dictionary = flip.passes[0].commands[0]
	var legacy_cmd: Dictionary = legacy_flip.passes[0].commands[0]
	var a: Dictionary = Renderer._pack_sprite_2d_rd_params(8, 8, flip_cmd, 0, flip_cmd.scissor_rect, textures)
	var b: Dictionary = Renderer._pack_sprite_2d_rd_params(8, 8, legacy_cmd, 0, legacy_cmd.scissor_rect, textures)
	check.call(a.ok and b.ok and a.params == b.params and a.params[43] == 1.0,
		"Negative native and normalized array scales produce exactly the same flipped quad")
	check.call(Renderer._pack_sprite_2d_rd_params(8, 8, zero.passes[0].commands[0], 0, null, textures).get("skip", false),
		"Zero scale no longer silently becomes unit scale")
	check.call(not Renderer._pack_sprite_2d_rd_params(8, 8, invalid.passes[0].commands[0], 0, null, textures).ok
		and not Renderer._pack_sprite_2d_rd_params(8, 8, invalid_number.passes[0].commands[0], 0, null, textures).ok,
		"Malformed affine metadata refuses instead of silently drawing a default rectangle")

	if not vulkan:
		return
	var renderer := Renderer.new()
	var ready := renderer.set_backend_mode("rd_vulkan")
	check.call(ready.ok, "Affine sprite regression initialized real Vulkan RenderingDevice")
	if not ready.ok:
		renderer.dispose_rd()
		return
	var pixels := PackedByteArray()
	for c: Array in COLORS:
		pixels.append_array(PackedByteArray(c))
	check.call(renderer.register_texture("probe", 4, 2, pixels).ok, "Affine test registered the exact quadrant material")
	# These are independent integer-pixel expectations. No pixel tolerance,
	# no comparison to another capture of the same implementation.
	var cases: Array = [
		[rotated, _expected(Vector2i(8, 8), func(x: int, y: int) -> int: return (3-x)*4+y-2 if x>=2 and x<4 and y>=2 and y<6 else -1),
			"90-degree rotation around arbitrary pivot, full pixels"],
		[anchor, _expected(Vector2i(8, 8), func(x: int, y: int) -> int: return (y-2)*4+x-3 if x>=4 and x<6 and y>=2 and y<4 else -1),
			"Object anchor, combined texture center/pivot and centered source clip, full pixels"],
		[flip, _expected(Vector2i(8, 8), func(x: int, y: int) -> int: return (y-2)*4+5-x if x>=3 and x<5 and y>=2 and y<4 else -1),
			"Negative scale respects flipped UV and screen-space scissor, full pixels"],
		[legacy_flip, _expected(Vector2i(8, 8), func(x: int, y: int) -> int: return (y-2)*4+5-x if x>=3 and x<5 and y>=2 and y<4 else -1),
			"Normalized array transform uses the same flip, full pixels"],
		[crop, _expected(Vector2i(2, 2), func(x: int,y: int) -> int: return y*4+x+1),
			"Fullscreen texture crop stretches only the specified texels, full pixels"],
		[normal, _expected(Vector2i(8, 8), func(x: int,y: int) -> int: return (y-1)*4+x-1 if x>=1 and x<5 and y>=1 and y<3 else -1),
			"Untransformed axis-aligned path retains full pixels"],
		[zero, _expected(Vector2i(8, 8), func(_x: int,_y: int) -> int: return -1), "Degenerate zero scale leaves clear pixels"],
	]
	for c: Array in cases:
		var res := renderer.execute_draw_plan(c[0])
		if not res.get("ok", false): print("AFFINE DIAG ", res)
		elif res.get("rgba8") != c[1]: print("AFFINE DIAG ", c[2], " actual=", res.rgba8.hex_encode(), " expected=", c[1].hex_encode())
		check.call(res.get("ok", false) and res.get("execution_backend") == "rd_vulkan" and res.get("rgba8") == c[1], c[2])
	var refused := renderer.execute_draw_plan(invalid)
	check.call(not refused.ok and renderer.get_last_frame_capture().is_empty(), "Invalid affine plan refuses without publishing a successful frame")
	renderer.dispose_rd()
