extends RefCounted

const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const Resident := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")
const Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const TextureCache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")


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


static func _typed_clear_budget(check: Callable) -> void:
	var device := FenceRecorder.new()
	var batch := Batch.new(device, true)
	check.call(batch.begin(true) and batch.owns_active_frame(device) and batch.active_frame_epoch(device) > 0, "Clear accounting is frame-scoped")
	var first := batch.active_frame_epoch(device)
	for i in Batch.MAX_COMMANDS:
		if not batch.reserve_upload(0):
			check.call(false, "Typed clear budget refused a legal command")
			break
		batch.recorded_clear()
	check.call(batch.snapshot().clears == Batch.MAX_COMMANDS and batch.snapshot().copies == 0
		and not batch.reserve_upload(0) and not batch.reserve_draw_count(0) and not batch.readback_boundary(),
		"Typed clears consume existing frame budget without pretending to be copies or readbacks")
	batch.finish()
	check.call(device.calls.is_empty() and not batch.owns_active_frame(device)
		and batch.active_frame_epoch(device) == 0 and batch.snapshot().pending == 0, "No main-graph local fence or residual clear command")
	check.call(batch.begin(true) and batch.active_frame_epoch(device) > first,
		"New mutable attachment frame has a distinct active epoch")
	batch.finish()



static func _direct_image_write_proof(check: Callable) -> void:
	var device := FenceRecorder.new()
	var batch := Batch.new(device, true)
	var image := _new_rid()
	var foreign := _new_rid()
	var uploads: Array[RID] = []
	check.call(batch.begin(true) and not batch.has_recorded_image_write(image)
		and not batch.recorded_direct_image_presentation(image),
		"A resident image cannot be published before a real recorded producer")
	batch.recorded_dispatch(_new_rid(), uploads, 0, image)
	check.call(batch.has_recorded_image_write(image) and not batch.has_recorded_image_write(foreign)
		and not batch.recorded_direct_image_presentation(foreign)
		and batch.recorded_direct_image_presentation(image)
		and not batch.recorded_direct_image_presentation(image),
		"Only the exact written image may be committed once in an owned main-graph frame")
	batch.finish()
	check.call(batch.snapshot().direct_image_presentations == 1 and batch.snapshot().buffer_resolves == 0
		and batch.snapshot().submits == 0 and batch.snapshot().syncs == 0
		and not batch.recorded_direct_image_presentation(image) and not batch.has_recorded_image_write(image),
		"Closing a direct frame records one presentation, no resolve, and revokes all write proof")
	check.call(batch.begin(true) and not batch.recorded_direct_image_presentation(image),
		"A new owner epoch cannot replay a prior direct write")
	batch.finish()
	check.call(batch.begin(true), "Clear-only image producer acquires its own direct frame")
	batch.recorded_clear(image)
	check.call(batch.has_recorded_image_write(image) and batch.recorded_direct_image_presentation(image)
		and batch.snapshot().dispatches == 0 and batch.snapshot().clears == 1,
		"Actual clear command is sufficient direct image-write proof, without a fabricated dispatch")
	batch.finish()
	check.call(batch.snapshot().submits == 0 and batch.snapshot().syncs == 0,
		"Clear-only main graph uses no explicit local fence")
	var local := Batch.new(device)
	check.call(local.begin(true), "Local ordinary compute uses its own complete fence receipt")
	local.recorded_dispatch(_new_rid(),uploads,0,image)
	check.call(not local.recorded_direct_image_presentation(image), "A local image producer cannot publish a main-graph resident target")
	local.recorded_buffer_resolve()
	local.finish()
	check.call(not local.snapshot().has("direct_image_presentations") and not local.snapshot().has("buffer_resolves"),
		"Isolated local fence receipts exclude nonexistent presentation operations")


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
	_typed_clear_budget(check)
	_direct_image_write_proof(check)
	_capture_budget_lifetime(check)
	_resident_surface_boundary(check)
	_unavailable_texture_cache(check)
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
	_shared_rd_texture_cache(check, real_backend, params)



# No usable device in this control: it can only prove fail-closed boundaries.
static func _unavailable_texture_cache(check: Callable) -> void:
	var bindings := Bindings.new()
	var cache := TextureCache.new(bindings)
	var entry := bindings.create_entry(1, 1, PackedByteArray([1,2,3,255]))
	var table := {"present": entry}
	var fake := FenceRecorder.new()
	var batch := Batch.new(fake)
	check.call(not cache.initialize(null, batch) and not cache.storage_rid("", {}).is_valid()
		and not cache.storage_rid("present", table).is_valid()
		and not cache.sampled_mipmapped_rid("present", table).is_valid()
		and cache.sampled_mipmapped_uniform(0, "present", table) == null
		and not cache.invalidate(entry.id) and cache.clear() and cache.dispose()
		and cache.storage_allocations().is_empty() and cache.sampled_allocations().is_empty()
		and fake.calls.is_empty(),
		"Unavailable RD texture cache cannot fabricate backing RIDs or retire foreign resources")


static func _shared_rd_texture_cache(check: Callable, backend: Variant, params: PackedFloat32Array) -> void:
	var rd: RenderingDevice = backend._rd
	var batch: UrgalRdCommandBatch = backend._batch
	var a := Bindings.new()
	var b := Bindings.new()
	var cache_a := TextureCache.new(a)
	var cache_b := TextureCache.new(b)
	var wrong := TextureCache.new(a)
	# These are actual local RD owners. A mismatched batch, or labeling
	# this local device as the borrowed main device, cannot allocate anything.
	var main_device := RenderingServer.get_rendering_device()
	check.call(not wrong.initialize(rd, Batch.new(FenceRecorder.new()))
		and not wrong.initialize(rd, Batch.new(rd, true))
		and (main_device == null or not wrong.initialize(main_device, Batch.new(main_device)))
		and wrong.storage_allocations().is_empty() and not wrong.storage_dummy().is_valid(),
		"Cross-device batch and false main-graph declarations cannot initialize texture ownership")
	var ready: bool = cache_a.initialize(rd, batch) and cache_b.initialize(rd, batch)
	check.call(ready and not cache_a.initialize(rd, batch)
		and cache_a.storage_dummy().is_valid() and cache_b.storage_dummy().is_valid()
		and cache_a.storage_dummy() != cache_b.storage_dummy(),
		"Two renderer caches have independent genuine storage dummies on the same actual device")
	if not ready:
		cache_a.dispose(); cache_b.dispose(); return
	var first := PackedByteArray([21, 80, 160, 255])
	var second := PackedByteArray([170, 40, 30, 255])
	var old_device_retirement := cache_a.retirement_callback()
	a.register_texture("image", 1, 1, first, "alias", old_device_retirement)
	b.register_texture("image", 1, 1, second, "", cache_b.retirement_callback())
	var at := a.render_entries()
	var bt := b.render_entries()
	var old: Dictionary = at.image
	var foreign: Dictionary = bt.image
	var as_rid := cache_a.storage_rid("image", at)
	var bs_rid := cache_b.storage_rid("image", bt)
	var am_rid := cache_a.sampled_mipmapped_rid("image", at)
	var bm_rid := cache_b.sampled_mipmapped_rid("image", bt)
	check.call(old.id == foreign.id and as_rid.is_valid() and bs_rid.is_valid() and as_rid != bs_rid
		and am_rid.is_valid() and bm_rid.is_valid() and am_rid != bm_rid
		and cache_a.storage_rid("alias", at) == as_rid and cache_a.sampled_mipmapped_rid("alias", at) == am_rid
		and backend.readback_rt_buffer(as_rid) == first and backend.readback_rt_buffer(bs_rid) == second,
		"Equal numeric local IDs on different binding owners keep independent actual storage/sampled allocations and exact pixels")
	# Foreign entry even with an equal numeric id must not hit an existing
	# device backing. Legitimate empty-key dummy is not a named missing key.
	var malformed := a.create_entry(2, 1, first)
	var before_size: int = cache_a.storage_allocations().size()
	var before_sampled: int = cache_a.sampled_allocations().size()
	check.call(not cache_a.storage_rid("image", bt).is_valid() and not cache_a.sampled_mipmapped_rid("image", bt).is_valid()
		and not cache_a.storage_rid("missing", at).is_valid() and not cache_a.sampled_mipmapped_rid("missing", at).is_valid()
		and not cache_a.storage_rid("bad", {"bad": malformed}).is_valid()
		and not cache_a.sampled_mipmapped_rid("bad", {"bad": malformed}).is_valid()
		and cache_a.storage_rid("", {}) == cache_a.storage_dummy()
		and cache_a.storage_allocations().size() == before_size and cache_a.sampled_allocations().size() == before_sampled,
		"Foreign colliding IDs, missing declared textures and malformed backing refuse without a provisional device texture")
	var thread := Thread.new()
	var started := thread.start(func() -> bool:
		return (not cache_a.storage_rid("image", at).is_valid()
			and not cache_a.sampled_mipmapped_rid("image", at).is_valid()
			and not cache_a.invalidate(old.id) and not cache_a.clear() and not cache_a.dispose()))
	var denied: bool = thread.wait_to_finish() if started == OK else false
	check.call(denied and cache_a.storage_rid("image", at) == as_rid and rd.texture_is_valid(am_rid),
		"Foreign thread cannot upload, clear or retire live device texture owners")
	# Reset the real logical and GPU cache together. A held old entry and its
	# old numeric invalidation cannot address the next actual backing.
	var keep_storage := cache_a.storage_allocations()
	var keep_sampled := cache_a.sampled_allocations()
	a.reset_device_bindings()
	var cleared := cache_a.clear()
	a.register_texture("image", 1, 1, second, "", cache_a.retirement_callback())
	var fresh: Dictionary = at.image
	var fresh_storage := cache_a.storage_rid("image", at)
	var fresh_sampled := cache_a.sampled_mipmapped_rid("image", at)
	check.call(cleared and is_same(keep_storage, cache_a.storage_allocations())
		and is_same(keep_sampled, cache_a.sampled_allocations()) and not rd.texture_is_valid(am_rid)
		and fresh.id > old.id and fresh_storage.is_valid() and fresh_storage != as_rid
		and fresh_sampled.is_valid() and fresh_sampled != am_rid
		and not cache_a.storage_rid("old", {"old": old}).is_valid()
		and not cache_a.sampled_mipmapped_rid("old", {"old": old}).is_valid()
		and not cache_a.invalidate(old.id) and backend.readback_rt_buffer(fresh_storage) == second
		and backend.readback_rt_buffer(bs_rid) == second and rd.texture_is_valid(bm_rid),
		"Full reset retires only its own GPU backings; held old leases cannot recreate or destroy fresh exact allocations")
	var disposed := cache_a.dispose()
	var retained: bool = cache_b.storage_rid("image", bt) == bs_rid and rd.texture_is_valid(bm_rid)
	var reinitialized := cache_a.initialize(rd, batch)
	var reopened := cache_a.storage_rid("image", at)
	check.call(disposed and retained and reinitialized and reopened.is_valid() and reopened != fresh_storage
		and not old_device_retirement.call(fresh.id)
		and cache_a.storage_rid("image", at) == reopened
		and backend.readback_rt_buffer(reopened) == second
		and cache_a.retirement_callback().call(fresh.id)
		and cache_a.storage_allocations().is_empty() and cache_b.dispose() and cache_a.dispose()
		and backend.is_ready(),
		"Reopened cache rejects the old device-epoch retirement; teardown cannot destroy the borrowed device or another renderer")
	# Actual normal shader submission uses the same shared storage path.
	# A named refused/foreign texture cannot be silently rendered as a dummy.
	var target: RID = backend.create_rt_buffer(PackedByteArray([0,0,0,255]))
	var owned: Dictionary = backend._logical_bindings.create_entry(1, 1, first)
	var textured := params.duplicate()
	textured[35] = 1.0 # actual source-texture flag
	check.call(backend.dispatch_sprite_2d(target, 1, 1, "source", "", {"source": owned}, textured).ok
		and backend.readback_rt_buffer(target) == first
		and not backend.dispatch_sprite_2d(target, 1, 1, "missing", "", {}, textured).ok
		and not backend.dispatch_sprite_2d(target, 1, 1, "foreign", "", {"foreign": foreign}, textured).ok
		and backend.readback_rt_buffer(target) == first,
		"Actual ordinary compute reads the complete shared cache texture; invalid named/foreign entries preserve exact prior pixels")
	backend.invalidate_texture(owned.id)
	backend.free_rt_buffer(target)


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
	var bytes := PackedByteArray()
	for i in 15:
		bytes.append_array(PackedByteArray([i * 16, i * 16, i * 16, 255]))
	var entry: Dictionary = backend._logical_bindings.create_entry(3, 5, bytes)
	var id: int = entry.id
	var textures := {"mask": entry}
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
