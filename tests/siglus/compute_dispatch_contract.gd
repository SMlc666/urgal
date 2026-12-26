extends RefCounted

const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")


static func run(check: Callable, real_backend: Variant) -> void:
	var cold := Backend.new()
	var empty_params := PackedFloat32Array()
	check.call(not cold.dispatch_sprite_2d(RID(), 1, 1, "", "", {}, empty_params).ok,
		"Uninitialized compute does not synthesize dispatch success")
	if real_backend == null:
		return
	var initial := PackedByteArray([12, 34, 56, 255])
	var target: RID = real_backend.create_rt_buffer(initial)
	check.call(target.is_valid(), "Compute dispatch contract acquired a real storage buffer")
	if not target.is_valid(): return
	# Full 1x1 scissor and rect, no texture/mask, solid green, replace blend.
	var params := PackedFloat32Array([
		1, 1, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1,
		1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 1, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0,
	])
	check.call(not real_backend.dispatch_sprite_2d(RID(), 1, 1, "", "", {}, params).ok,
		"Missing borrowed compute storage refuses before recording")
	check.call(not real_backend.dispatch_sprite_2d(target, 0, 1, "", "", {}, params).ok,
		"Zero-width compute grid refuses before recording")
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, empty_params).ok,
		"Empty compute parameters refuse before recording")
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, params.slice(0, 44)).ok,
		"Short nonempty sprite parameter buffer refuses before recording")
	var overlay_params := params.duplicate()
	overlay_params[32] = 5.0
	check.call(not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, overlay_params).ok
		and not real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, overlay_params, target).ok,
		"Overlay refuses absent or aliased live-target backdrop")
	check.call(not real_backend.snapshot_overlay_backdrop(target, 1, 1, target).ok
		and not real_backend.snapshot_overlay_backdrop(target, 0, 1).ok,
		"GPU copy refuses aliased and invalid-size input")
	var copied: Dictionary = real_backend.snapshot_overlay_backdrop(target, 1, 1)
	check.call(copied.ok and copied.rid != target and real_backend.readback_rt_buffer(copied.rid) == initial,
		"GPU-only snapshot independently contains the exact original pixel")
	check.call(real_backend.readback_rt_buffer(target) == initial,
		"Refused compute commands do not mutate the borrowed buffer")
	check.call(real_backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, params).ok
		and real_backend.readback_rt_buffer(target) == PackedByteArray([0, 255, 0, 255]),
		"A valid compute dispatch writes an exact green pixel to the same borrowed buffer after refusals")
	if copied.ok:
		check.call(real_backend.readback_rt_buffer(copied.rid) == initial,
			"Writing the source target does not mutate an earlier GPU snapshot")
		var reused: Dictionary = real_backend.snapshot_overlay_backdrop(target, 1, 1, copied.rid)
		check.call(reused.ok and reused.rid == copied.rid and real_backend.readback_rt_buffer(copied.rid) == PackedByteArray([0,255,0,255]),
			"Refreshing the next group copies new pixels into the same owned allocation")
		real_backend.free_rt_buffer(copied.rid)
	real_backend.free_rt_buffer(target)
	_sampled_texture_cache(check, real_backend)



static func _sampled_texture_cache(check: Callable, backend: Variant) -> void:
	var id := 702901
	var bytes := PackedByteArray()
	for i in 15:
		bytes.append_array(PackedByteArray([i * 16, i * 16, i * 16, 255]))
	var textures := {"mask": {"id": id, "width": 3, "height": 5, "rgba8": bytes}}
	var cached := RID()
	var initial_storage: int = backend._tex_rids.size()
	for size: Vector2i in [Vector2i(2, 2), Vector2i(3, 2)]:
		var blank := PackedByteArray()
		for i in size.x * size.y:
			blank.append_array(PackedByteArray([32, 64, 96, 255]))
		var target: RID = backend.create_rt_buffer(blank)
		var under: RID = backend.create_rt_buffer(blank)
		var curr: RID = backend.create_rt_buffer(blank)
		var next: RID = backend.create_rt_buffer(blank)
		var params := PackedFloat32Array([size.x, size.y, 901, 0.5, 1, 3, 5, 0,
			1, 16000, 1, 3, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
		check.call(not backend.dispatch_wipe_composite(
			target, under, curr, next, size.x, size.y, "missing", textures, params).ok
			and backend.readback_rt_buffer(target) == blank,
			"Missing declared wipe mask refuses instead of using the genuine-null fallback")
		var result: Dictionary = backend.dispatch_wipe_composite(
			target, under, curr, next, size.x, size.y, "mask", textures, params)
		check.call(result.ok and backend._sampled_tex_rids.has(id)
			and backend._tex_rids.size() == initial_storage,
			"Global external mask uses only its sampled texture, not a duplicate storage buffer")
		if backend._sampled_tex_rids.has(id):
			var rid: RID = backend._sampled_tex_rids[id]
			check.call(backend._rd.texture_is_valid(rid)
				and backend._rd.texture_get_format(rid).mipmaps == 3,
				"Odd 3x5 mask has all native mip levels")
			check.call(not cached.is_valid() or cached == rid,
				"Framebuffer resize reuses the sampled mask allocation")
			cached = rid
		for buffer: RID in [target, under, curr, next]:
			backend.free_rt_buffer(buffer)
	# The mesh must borrow the exact same mipmapped image when an entry is
	# already used by a wipe mask, without a new storage upload.
	var mesh_target: RID = backend.create_rt_buffer(PackedByteArray([
		32, 64, 96, 255, 32, 64, 96, 255, 32, 64, 96, 255, 32, 64, 96, 255]))
	var mesh_verts := PackedFloat32Array([
		-2, 2, 0, 0, 0, 0, 0, -1,
		-2, -2, 0, 0, 1, 0, 0, -1,
		2, 2, 0, 1, 0, 0, 0, -1,
	])
	var mesh_params := PackedFloat32Array([
		2, 2, 3, 5, 1, 0, 1, 0,
		0, 0, -2, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0,
		1, 1, 0, 0, 0, 0, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1,
	])
	var mesh_initial: PackedByteArray = backend.readback_rt_buffer(mesh_target)
	check.call(not backend.dispatch_mesh_3d(mesh_target, 2, 2, "missing", textures, mesh_verts, mesh_params).ok
		and backend.readback_rt_buffer(mesh_target) == mesh_initial,
		"A missing named mesh texture is refused, not rendered as an untextured white material")
	var mesh_result: Dictionary = backend.dispatch_mesh_3d(
		mesh_target, 2, 2, "mask", textures, mesh_verts, mesh_params)
	check.call(mesh_result.ok and backend._sampled_tex_rids.get(id) == cached
		and backend._tex_rids.size() == initial_storage,
		"Mesh and wipe mask reuse the same sampled backing RID without another storage copy")
	backend.free_rt_buffer(mesh_target)
	backend.invalidate_texture(id)
	check.call(cached.is_valid() and not backend._rd.texture_is_valid(cached)
		and not backend._sampled_tex_rids.has(id),
		"Backing-entry invalidation releases its sampled mask RID")
	var replacement: RID = backend._ensure_sampled_rid("mask", textures)
	check.call(replacement.is_valid() and replacement != cached
		and backend._rd.texture_is_valid(replacement), "Invalidated external mask can be uploaded again")
	backend.clear_textures()
	check.call(backend._sampled_tex_rids.is_empty() and not backend._rd.texture_is_valid(replacement),
		"Texture cache clear releases sampled image RIDs as well as storage RIDs")
