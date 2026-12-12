extends SceneTree

const Adv = preload("res://scripts/adv_player.gd")
const CsxHostClass = preload("res://scripts/csx_host.gd")
const CsxVMClass = preload("res://scripts/csx_vm.gd")
const MESH_WARP_SDK_GOLDENS := "res://tests/fixtures/native_mesh_warp_sdk_pose_sha256.json"


func _initialize() -> void:
	var host := CsxHostClass.new()
	var sprite := CsxHostClass.HostSprite.new(0, host)
	var effect := CsxVMClass.CsxInstance.new("EffectParam")
	effect.set_field("strType", "WaveCircle")
	effect.set_field("nShakingWidth", 7)
	effect.set_field("nMeshSize", 12)
	effect.set_field("nFrequency", 24)
	effect.set_field("nInterval", 100)
	effect.set_field("nDegreeStep", 32)
	effect.set_field("nFlags", 4)
	if sprite.set_effect_parameter(effect) != 0:
		_fail("WaveCircle effect parameters must be accepted")
		return
	if sprite.fields.get("effect_mesh_size") != 12 or sprite.fields.get("effect_shaking_width") != 7 or sprite.fields.get("effect_frequency") != 24:
		_fail("WaveCircle must preserve the original mesh and radial wave parameters")
		return
	if not host.active_effect_sprites.has(sprite.get_instance_id()):
		_fail("Animated WaveCircle must register for host advancement")
		return
	host.advance_sprite_animations(0.1)
	if sprite.blending != 32:
		_fail("WaveCircle degree must advance by nDegreeStep each nInterval")
		return
	host.sprite_animation_flags &= ~4
	host.advance_sprite_animations(0.1)
	if sprite.blending != 0:
		_fail("WaveCircle degree must return to zero when animeEffect is disabled")
		return
	var tile_effect := CsxVMClass.CsxInstance.new("EffectParam")
	var view_size := CsxVMClass.CsxInstance.new("ISize")
	view_size.set_field("w", 800)
	view_size.set_field("h", 600)
	var tile_speed := CsxVMClass.CsxInstance.new("IPoint")
	tile_speed.set_field("x", 1)
	tile_speed.set_field("y", 0)
	tile_effect.set_field("strType", "TileImage")
	tile_effect.set_field("sizeView", view_size)
	tile_effect.set_field("ptSpeed", tile_speed)
	tile_effect.set_field("nInterval", 100)
	tile_effect.set_field("nDegreeStep", 0)
	# The CSX sprite remains at source-image dimensions; TileImage's sizeView
	# defines the tiled viewport and therefore the scroll wrap boundary.
	sprite.size = Vector2i(96, 36)
	if sprite.set_effect_parameter(tile_effect) != 0:
		_fail("Original TileImage parameters must be accepted")
		return
	if sprite.get_render_size() != Vector2i(800, 600) or sprite.fields.get("effect_scroll_speed") != Vector2i(1, 0):
		_fail("TileImage must preserve the original view size and pixel speed")
		return
	host.sprite_animation_flags |= 4
	host.advance_sprite_animations(0.099)
	if sprite.fields.get("effect_scroll") != Vector2i.ZERO:
		_fail("TileImage must wait for nInterval before scrolling")
		return
	host.advance_sprite_animations(0.001)
	if sprite.fields.get("effect_scroll") != Vector2i(-799, 0):
		_fail("TileImage must advance one pixel and wrap at the 800-pixel view boundary")
		return
	var vm := CsxVMClass.new(host)
	var mesh_values: Array = [
		0.0, 0.0, 64.0, 0.0, 0.0, 64.0, 64.0, 64.0,
		0.0, 0.0, 64.0, 10.0, 10.0, 64.0, 64.0, 64.0,
	]
	var mesh_result: Variant = vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [mesh_values, 2, 1, 1])
	if mesh_result != 0 or sprite.fields.get("effect_type") != "MeshWarp":
		_fail("SetMeshWarpEffect must accept native flattened mesh arrays")
		return
	if sprite.fields["effect_mesh_frames"].size() != 2 or sprite.fields["effect_mesh_base"].size() != 4:
		_fail("SetMeshWarpEffect must retain all morph frames and its generated base mesh")
		return
	if vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [[], 0, 0, 0]) != 1:
		_fail("SetMeshWarpEffect must report invalid dimensions as Entis Error 1")
		return
	if not _mesh_warp_interpolation(vm, sprite) or not _mesh_warp_sdk_source_differential(vm, sprite):
		return
	print("PASS WaveCircle, TileImage and MeshWarp port interpolation contract")
	quit(0)


# A readable four-pose regression around the truncated SDK intervals. The
# local completion endpoint is intentional, not an original-title witness.
func _mesh_warp_interpolation(vm: CsxVMClass, sprite: CsxHostClass.HostSprite) -> bool:
	var player := Adv.new()
	var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	sprite.texture = ImageTexture.create_from_image(image)
	sprite.size = Vector2i(8, 8)
	var frames: Array = []
	for offset in [0, 16, 32, 48]:
		frames.append_array([offset, 0, offset + 8, 0, offset, 8, offset + 8, 8])
	var samples := {
		0: 0.0, 42: 16.0 * 42.0 / 85.0,
		85: 16.0, 86: 16.0 + 16.0 / 85.0,
		170: 32.0, 171: 32.0 + 16.0 / 85.0,
		255: 48.0, 256: 48.0,
	}
	var passed: bool = vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [frames, 4, 1, 1]) == 0
	if passed:
		for degree: int in samples:
			sprite.blending = degree
			var mesh: ArrayMesh = player._build_native_mesh_warp(sprite)
			if mesh == null or mesh.get_surface_count() != 1:
				passed = false
				break
			var mesh_data: Array = mesh.surface_get_arrays(0)
			var vertices: PackedVector3Array = mesh_data[Mesh.ARRAY_VERTEX]
			var uv: PackedVector2Array = mesh_data[Mesh.ARRAY_TEX_UV]
			if vertices.size() != 4 or uv.size() != 4 or not is_equal_approx(vertices[0].x, float(samples[degree])) or not uv[3].is_equal_approx(Vector2.ONE):
				printerr("MeshWarp interpolation differs at degree ", degree, ": ", vertices, " / ", uv)
				passed = false
				break
	player.free()
	if not passed:
		_fail("MeshWarp must preserve the witnessed port endpoints and integer interval behavior")
	return passed


# The hashes come from executing the exact, fingerprinted official SDK
# interpolation and vector operators on our synthetic input (never assets).
# The SDK reference covers 0..255, not the undefined successor at 256.
func _mesh_warp_sdk_source_differential(vm: CsxVMClass, sprite: CsxHostClass.HostSprite) -> bool:
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(MESH_WARP_SDK_GOLDENS))
	if not expected is Dictionary:
		_fail("Missing MeshWarp SDK source goldens")
		return false
	var player := Adv.new()
	var error := _compare_mesh_warp_sdk_goldens(player, vm, sprite, expected)
	player.free()
	if not error.is_empty():
		_fail(error)
		return false
	print("PASS MeshWarp GLS3 SDK source differential: 2048 poses and 24576 vertices")
	return true


func _compare_mesh_warp_sdk_goldens(player: Adv, vm: CsxVMClass, sprite: CsxHostClass.HostSprite, expected: Dictionary) -> String:
	sprite.size = Vector2i(11, 19)
	sprite.texture = ImageTexture.create_from_image(Image.create(11, 19, false, Image.FORMAT_RGBA8))
	for count: int in [1, 2, 3, 4, 7, 17, 31, 32]:
		var input: Array = []
		for frame: int in count:
			for point: int in 12:
				for axis: int in 2:
					var raw := (frame * 32771 + point * 823 + axis * 79 + 314159) % 65521 - 32760
					input.append(float(raw) * 1.001 / 131.0)
		sprite.set_transparency(37)
		if vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [input, count, 3, 2]) != 0:
			return "SDK golden MeshWarp fixture setup failed for %d poses" % count
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		for degree: int in 257:
			vm._dispatch_sprite_method(sprite, "SetBlendDegree", [degree])
			var mesh: ArrayMesh = player._build_native_mesh_warp(sprite)
			if mesh == null or mesh.get_surface_count() != 1 or sprite.transparency != 37 or sprite.get_blend_degree() != degree:
				return "MeshWarp must own its degree without changing sprite transparency"
			var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			if degree == 256:
				for point: int in vertices.size():
					var last_index := (count - 1) * 24 + point * 2
					if vertices[point] != Vector3(float(input[last_index]), float(input[last_index + 1]), 0.0):
						return "MeshWarp completion must hold the last pose, not evaluate a successor"
				break
			var packed := PackedFloat32Array()
			for vertex: Vector3 in vertices:
				packed.append(vertex.x)
				packed.append(vertex.y)
			digest.update(packed.to_byte_array())
		var actual := digest.finish().hex_encode()
		if actual != str(expected.get(str(count), "")):
			return "MeshWarp SDK arithmetic mismatch for %d poses: %s" % [count, actual]
	if vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [[], 1, 5, 1]) != 1:
		return "MeshWarp should reject a missing mesh list"
	var regular: Array = []
	for point: int in 12:
		regular.append_array([float(point % 6), float(point / 6.0)])
	if vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [regular, 1, 5, 1]) != 0:
		return "MeshWarp regular source grid setup failed"
	var base: PackedVector2Array = sprite.fields.get("effect_mesh_base")
	if base[3].x != 6.600000381469727:
		return "MeshWarp default source grid must use the SDK's stored binary32 step"
	var corners := [0.25, 0.5, 7.75, 0.5, 0.25, 12.75, 7.75, 12.75]
	if vm._dispatch_sprite_method(sprite, "SetMeshWarpEffect", [regular, 1, 1, 1, corners]) != 0:
		return "MeshWarp explicit source grid setup failed"
	var mesh: ArrayMesh = player._build_native_mesh_warp(sprite)
	var data: Array = mesh.surface_get_arrays(0)
	var uv: PackedVector2Array = data[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	if uv[3] != Vector2(7.75 / 11.0, 12.75 / 19.0) or indices != PackedInt32Array([0, 1, 2, 3, 1, 2]):
		return "MeshWarp explicit sampling and triangle split differ from SDK"
	for sample: Array in [[0, 1.0], [1, 1.0], [127, 193.0 / 256.0], [128, 0.75], [255, 2.0 / 256.0], [256, 0.0]]:
		vm._dispatch_sprite_method(sprite, "SetBlendDegree", [sample[0]])
		if player._native_mesh_warp_opacity(sprite) != sample[1]:
			return "MeshWarp transition must quantize opacity before Godot modulation"
	return ""


func _fail(message: String) -> void:
	printerr("FAIL ", message)
	quit(1)
