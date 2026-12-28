extends RefCounted

const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const Resident := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")


# This records only resource/fence order, never pixels or a GPU success.
class FenceRecorder extends RefCounted:
	var calls: Array = []
	func submit() -> void: calls.append("submit")
	func sync() -> void: calls.append("sync")
	func free_rid(rid: RID) -> void: calls.append(rid)


static func _new_rid() -> RID:
	return rid_from_int64(rid_allocate_id())


static func _batch_lifetime(check: Callable) -> void:
	var device := FenceRecorder.new()
	var batch := Batch.new(device)
	var uniform := _new_rid()
	var upload := _new_rid()
	var target := _new_rid()
	var uploads: Array[RID] = [upload]
	check.call(batch.begin(true) and not batch.begin(true), "A frame owns one non-nested RD batch")
	batch.recorded_dispatch(uniform, uploads, 8)
	batch.recorded_copy()
	batch.retire(target, 4)
	batch.retire(target, 4)
	check.call(device.calls.is_empty() and batch.is_retired(target) and batch.snapshot().deferred == 3,
		"Recorded commands and an already retired target retain all RIDs until a real boundary")
	batch.readback_boundary()
	check.call(device.calls == ["submit", "sync", uniform, upload, target]
		and batch.snapshot().submits == 1 and batch.snapshot().readbacks == 1 and batch.is_retired(target),
		"A CPU observation fences both commands and frees dependent uniforms before buffers exactly once")
	batch.finish()
	check.call(device.calls.size() == 5 and batch.snapshot().pending == 0 and batch.snapshot().deferred == 0
		and not batch.snapshot().active, "Closing an already drained frame does not submit or sync again")
	device.calls.clear()
	check.call(batch.begin(false), "Historical synchronous oracle path can open a fresh batch")
	batch.recorded_dispatch(uniform, uploads, 8)
	batch.recorded_copy()
	batch.finish()
	check.call(device.calls == ["submit", "sync", uniform, upload, "submit", "sync"]
		and batch.snapshot().syncs == 2, "Synchronous reference fences each individual dispatch and copy")
	device.calls.clear()
	check.call(batch.begin(true), "A new frame resets the counters after previous completion")
	batch.recorded_copy()
	batch.reserve_upload(Batch.MAX_UPLOAD_BYTES + 1)
	# A previously recorded copy uses no upload bytes. A single large payload
	# cannot hold an earlier batch pending and itself fences immediately.
	batch.recorded_dispatch(uniform, uploads, Batch.MAX_UPLOAD_BYTES + 1)
	batch.recorded_copy()
	batch.retire(target, Batch.MAX_RETIRED_BYTES + 1)
	batch.finish()
	check.call(batch.snapshot().submits == 3 and batch.snapshot().pending == 0
		and batch.snapshot().peak_retired_bytes == 0 and device.calls.back() == target,
		"Large uploads and retired backing allocations force a bounded real fence")
	device.calls.clear()
	check.call(batch.begin(true), "A bounded new frame can start after large-resource cleanup")
	for i in Batch.MAX_COMMANDS:
		batch.recorded_copy()
	check.call(batch.snapshot().submits == 1 and batch.snapshot().copies == Batch.MAX_COMMANDS
		and batch.snapshot().pending == 0, "Command-count limit closes a real batch without retaining unbounded work")
	batch.recorded_copy()
	batch.retire(target, -1)
	batch.finish()
	check.call(batch.snapshot().submits == 2 and device.calls.back() == target,
		"An unknown-size external resource is never retained behind unfinished commands")


static func _capture_budget_lifetime(check: Callable) -> void:
	var budget := Resident.CaptureBudget.new()
	var first := budget.reserve(16)
	var retained := budget.reserve(16)
	var next := budget.reserve(16)
	check.call(first > 0 and retained > first and next > retained and budget.reserve(1) == 0
		and budget.snapshot() == {"count": 3, "bytes": 48},
		"Only three explicit resident capture requests can remain outstanding")
	check.call(not budget.complete(0) and not budget.complete(next + 1) and budget.complete(retained)
		and not budget.complete(retained) and budget.snapshot() == {"count": 2, "bytes": 32},
		"Only the exact admission ticket may release its capture memory, once")
	var after_error := budget.reserve(Resident.CaptureBudget.MAX_BYTES - 32)
	check.call(after_error > next and budget.reserve(1) == 0
		and budget.snapshot() == {"count": 3, "bytes": Resident.CaptureBudget.MAX_BYTES},
		"Resident capture count and raw payload bytes are independently bounded")
	check.call(budget.complete(after_error) and budget.complete(first) and budget.complete(next)
		and budget.snapshot() == {"count": 0, "bytes": 0},
		"Failed request and out-of-order actual completions release only their respective tickets")
	var maximum := budget.reserve(Resident.CaptureBudget.MAX_BYTES)
	check.call(maximum > after_error and budget.reserve(1) == 0 and budget.complete(maximum)
		and budget.reserve(0) == 0 and budget.reserve(-1) == 0
		and budget.reserve(Resident.CaptureBudget.MAX_BYTES + 1) == 0,
		"A single full-size allowed capture consumes the entire byte budget; malformed sizes are refused")


static func _global_graph_lifetime(check: Callable) -> void:
	var device := FenceRecorder.new()
	var other := FenceRecorder.new()
	var batch := Batch.new(device, true)
	var uniform := _new_rid()
	var upload := _new_rid()
	var target := _new_rid()
	var uploads: Array[RID] = [upload]
	check.call(not batch.reserve_upload(0) and batch.begin(true)
		and batch.owns_global_graph(device) and not batch.owns_global_graph(other),
		"Main-graph command lifetime requires active matching device ownership")
	check.call(batch.reserve_upload(Batch.MAX_UPLOAD_BYTES), "A bounded global frame upload is admitted")
	batch.recorded_dispatch(uniform, uploads, Batch.MAX_UPLOAD_BYTES)
	check.call(not batch.reserve_upload(1) and not batch.readback_boundary()
		and batch.snapshot().submits == 0 and batch.snapshot().syncs == 0,
		"Main graph has no fake local fence/readback and its per-frame upload budget survives retirement")
	batch.retire(target, 4)
	batch.finish()
	check.call(device.calls == [uniform, upload, target] and batch.snapshot().readbacks == 0
		and not batch.snapshot().active and batch.snapshot().pending == 0 and batch.snapshot().deferred == 0,
		"Main graph retires dependent resources in order without submit/sync")
	check.call(batch.begin(true) and batch.reserve_upload(0), "A fresh owned global frame has a fresh budget")
	for i in Batch.MAX_COMMANDS:
		if not batch.reserve_upload(0):
			check.call(false, "Main-graph command limit rejected a legal slot")
			break
		batch.recorded_copy()
	check.call(not batch.reserve_upload(0) and batch.snapshot().copies == Batch.MAX_COMMANDS
		and batch.snapshot().submits == 0, "Main-graph command cap is per whole owned frame, not reset by logical flush")
	batch.finish()


static func _resident_surface_boundary(check: Callable) -> void:
	var fb := UrgalFramebuffer.new()
	fb.configure(4, 3)
	var original: Texture2D = fb.texture
	var alternate := ImageTexture.create_from_image(Image.create(4, 3, false, Image.FORMAT_RGBA8))
	fb.texture = alternate
	check.call(not fb.present_resident(Texture2DRD.new(), Vector2i(4, 3)) and fb.texture == alternate,
		"Unowned/invalid resident target cannot replace existing presentation")
	fb.surface.image.fill(Color(1,0,0,1))
	fb.present()
	check.call(fb.texture == original and fb.surface.image.get_pixel(0,0) == Color(1,0,0,1),
		"CPU update explicitly returns to its original texture after alternate presentation")
	fb.free()


static func run(check: Callable, real_backend: Variant) -> void:
	_batch_lifetime(check)
	_global_graph_lifetime(check)
	_capture_budget_lifetime(check)
	_resident_surface_boundary(check)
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
	_live_batch(check, real_backend, params)
	_sampled_texture_cache(check, real_backend)



static func _live_batch(check: Callable, backend: Variant, green: PackedFloat32Array) -> void:
	var initial := PackedByteArray([12, 34, 56, 255])
	var expected := PackedByteArray([0, 255, 0, 255])
	var red := green.duplicate()
	red[38] = 1.0
	red[39] = 0.0
	var expected_red := PackedByteArray([255, 0, 0, 255])
	for aggregate: bool in [false, true]:
		var target: RID = backend.create_rt_buffer(initial)
		check.call(backend.begin_frame_batch(aggregate) and not backend.begin_frame_batch(aggregate),
			"Real RD frame batch ownership is non-nested")
		check.call(backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, green).ok,
			"Genuine GPU green compute recorded")
		var snapshot: Dictionary = backend.snapshot_overlay_backdrop(target, 1, 1)
		if not snapshot.ok:
			check.call(false, "Genuine dependent copy was refused")
			backend.finish_frame_batch()
			backend.free_rt_buffer(target)
			continue
		check.call(backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, red).ok,
			"Second dependent draw was recorded after the GPU copy")
		var pending: Dictionary = backend.get_batch_stats()
		check.call(pending.dispatches == 2 and pending.copies == 1
			and pending.pending == (3 if aggregate else 0) and pending.submits == (0 if aggregate else 3),
			"Actual RenderingDevice records three GPU commands, aggregated only in production mode")
		check.call(backend.readback_rt_buffer(snapshot.rid) == expected and backend.readback_rt_buffer(target) == expected_red,
			"Actual copy observes the first GPU draw, neither stale bytes nor the second write")
		backend.free_rt_buffer(snapshot.rid)
		# Existing reject-after-partial-frame semantics require no dangling
		# successful command or resource when the renderer abandons its frame.
		check.call(backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, green).ok,
			"Later genuine write before controlled failure")
		backend.free_rt_buffer(target)
		check.call(not backend.dispatch_sprite_2d(target, 1, 1, "", "", {}, green).ok,
			"Retired target cannot be reborrowed even while its queued write is alive")
		backend.finish_frame_batch()
		var stats: Dictionary = backend.get_batch_stats()
		check.call(stats.dispatches == 3 and stats.copies == 1 and stats.readbacks == 2
			and stats.submits == (2 if aggregate else 4) and stats.syncs == stats.submits
			and stats.pending == 0 and stats.deferred == 0 and not stats.active,
			"Actual GPU frame fences at readback and failure cleanup, never for each aggregated command")
	var fresh: RID = backend.create_rt_buffer(initial)
	check.call(backend.begin_frame_batch(true) and backend.dispatch_sprite_2d(fresh, 1, 1, "", "", {}, green).ok
		and backend.readback_rt_buffer(fresh) == expected, "Fresh frame succeeds after failed previous partial frame")
	backend.finish_frame_batch()
	backend.free_rt_buffer(fresh)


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
