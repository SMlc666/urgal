class_name UrgalRdCommandBatch
extends RefCounted

## RenderingDevice command lifetime, independent of engine/shader ABI.
## Each caller already closed an individual compute list or recorded a copy.
## Local devices fence explicitly; the main graph records resource hazards
## now and owns frame-deferred physical deletion. Never submit/sync the main
## device. This is not a draw planner.
const MAX_COMMANDS := 256
const MAX_UPLOAD_BYTES := 16 * 1024 * 1024
const MAX_RETIRED_BYTES := 64 * 1024 * 1024

var _device: Object
var _owner_thread := OS.get_thread_caller_id()
var _global_graph: bool
var _global_upload_bytes := 0
var _active := false
var _frame_epoch := 0
var _aggregate := false
var _pending := 0
var _upload_bytes := 0
var _retired_bytes := 0
var _uniform_sets: Array[RID] = []
var _uploads: Array[RID] = []
var _resources: Array[RID] = []
var _retired: Dictionary = {}
var _drawn_framebuffers: Dictionary = {}
var _written_images: Dictionary = {}
var _direct_presented_images: Dictionary = {}
var _stats: Dictionary = {}


func _init(device: Object, global_graph := false) -> void:
	_device = device
	_global_graph = global_graph
	_reset_stats()


func _reset_stats() -> void:
	_stats = {"dispatches": 0, "copies": 0, "image_copies": 0, "clears": 0, "draw_lists": 0, "draw_calls": 0, "raster_commands": 0, "submits": 0, "syncs": 0,
		"readbacks": 0, "peak_upload_bytes": 0, "peak_retired_bytes": 0}
	# Direct publication and resident resolve are main-graph-only operations.
	# The existing local compute/fence receipt has no presentation endpoint;
	# keep its exact complete schema and separately account the owned graph.
	if _global_graph:
		_stats["direct_image_presentations"] = 0
		_stats["buffer_resolves"] = 0


func begin(aggregate: bool) -> bool:
	if _device == null or _active or _pending != 0 or _frame_epoch == 9223372036854775807:
		return false
	_active = true
	_frame_epoch += 1
	_aggregate = aggregate
	_retired.clear()
	_drawn_framebuffers.clear()
	_written_images.clear()
	_direct_presented_images.clear()
	_global_upload_bytes = 0
	_reset_stats()
	return true


func owns_device(device: Object) -> bool:
	return device != null and _device == device and _owner_thread == OS.get_thread_caller_id()


func owns_active_frame(device: Object) -> bool:
	return _active and owns_device(device)


## A mutable attachment may be borrowed only inside the exact frame that
## allocated it. Closing a batch revokes this epoch immediately, even though
## GPU retirement can be deferred by the actual frame graph.
func active_frame_epoch(device: Object) -> int:
	return _frame_epoch if owns_active_frame(device) else 0


func is_main_graph() -> bool:
	return _global_graph


func owns_global_graph(device: Object) -> bool:
	return _active and _global_graph and owns_device(device)


func reserve_upload(bytes: int) -> bool:
	if bytes < 0: return false
	# Main-device retirement is frame-deferred, not a physical memory fence.
	# Its budget counts the entire owned logical frame, not each flush.
	if _global_graph and (not _active \
			or _stats.dispatches + _stats.copies + _stats.clears + _stats.raster_commands >= MAX_COMMANDS \
			or _global_upload_bytes + bytes > MAX_UPLOAD_BYTES):
		return false
	# A single large legal local dispatch keeps the historical synchronous
	# path; it does not increase the residency of an already pending batch.
	if _pending != 0 and _upload_bytes + bytes > MAX_UPLOAD_BYTES:
		flush()
	return true


func recorded_dispatch(uniform_set: RID, uploads: Array[RID], bytes: int, written_image := RID()) -> void:
	_uniform_sets.append(uniform_set)
	_uploads.append_array(uploads)
	_upload_bytes += bytes
	if _global_graph: _global_upload_bytes += bytes
	_stats.dispatches += 1
	if _global_graph and _active and written_image.is_valid(): _written_images[written_image] = true
	_stats.peak_upload_bytes = maxi(_stats.peak_upload_bytes, _upload_bytes)
	_note_recorded()



## Hardware raster lists share the same lifetime and logical frame budget as
## compute lists. Reserve the complete draw count before starting a list;
## never flush, free or submit while a render pass is open.
func reserve_draw_count(count: int) -> bool:
	if count < 0 or count > MAX_COMMANDS or not _active or not owns_device(_device):
		return false
	var cost := maxi(1, count) # a clear-only render list is still real work
	return _stats.dispatches + _stats.copies + _stats.clears + _stats.raster_commands + cost <= MAX_COMMANDS


func recorded_draw_list(framebuffer: RID, uniform_sets: Array[RID], draw_count: int) -> bool:
	if not framebuffer.is_valid() or not reserve_draw_count(draw_count):
		return false
	_uniform_sets.append_array(uniform_sets)
	_stats.draw_lists += 1
	_stats.draw_calls += draw_count
	_stats.raster_commands += maxi(1, draw_count)
	_drawn_framebuffers[framebuffer] = true
	_note_recorded()
	return true


func has_recorded_draw_list(framebuffer: RID) -> bool:
	return _active and _drawn_framebuffers.has(framebuffer)

func has_recorded_image_write(target: RID) -> bool:
	return _active and _written_images.has(target)


func recorded_direct_image_presentation(target: RID) -> bool:
	if not owns_global_graph(_device) or not has_recorded_image_write(target) or _direct_presented_images.has(target):
		return false
	_direct_presented_images[target] = true
	_stats.direct_image_presentations += 1
	return true


func recorded_buffer_resolve() -> void:
	if owns_global_graph(_device): _stats.buffer_resolves += 1


func recorded_copy() -> void:
	_stats.copies += 1
	_note_recorded()


func recorded_image_copy() -> void:
	_stats.image_copies += 1
	recorded_copy()


func recorded_clear(written_image := RID()) -> void:
	_stats.clears += 1
	if _global_graph and _active and written_image.is_valid(): _written_images[written_image] = true
	_note_recorded()


func _note_recorded() -> void:
	_pending += 1
	if not _active or not _aggregate or _pending >= MAX_COMMANDS or _upload_bytes >= MAX_UPLOAD_BYTES:
		flush()


func is_retired(rid: RID) -> bool:
	return _active and _retired.has(rid)


func retire(rid: RID, bytes: int) -> void:
	if not rid.is_valid() or is_retired(rid):
		return
	if _active:
		_retired[rid] = true
	# Unknown size (eg. external cached textures) must never accumulate
	# behind commands. Large render targets can force a real boundary too.
	if _pending != 0 and (bytes < 0 or _retired_bytes + bytes > MAX_RETIRED_BYTES):
		flush()
	if _pending == 0:
		_device.free_rid(rid)
		return
	_resources.append(rid)
	_retired_bytes += bytes
	_stats.peak_retired_bytes = maxi(_stats.peak_retired_bytes, _retired_bytes)


func readback_boundary() -> bool:
	# Main-graph captures must explicitly schedule an asynchronous texture
	# snapshot. Ordinary rendering may not turn one into a blocking readback.
	if _global_graph: return false
	flush()
	_stats.readbacks += 1
	return true


func flush() -> void:
	if _pending == 0:
		return
	if not _global_graph:
		_device.submit()
		_stats.submits += 1
		_device.sync()
		_stats.syncs += 1
	# Godot 4.7's main RenderingDevice::free_rid records actual physical
	# disposal against the current frame. _begin_frame waits that frame's
	# fence before _free_pending_resources. Compute lists already closed and
	# established their graph dependencies. The local path instead fenced
	# above. In either case release uniform sets before their backings.
	for list: Array in [_uniform_sets, _uploads, _resources]:
		for rid: RID in list:
			_device.free_rid(rid)
		list.clear()
	_pending = 0
	_upload_bytes = 0
	_retired_bytes = 0


func finish() -> void:
	flush()
	_active = false
	_aggregate = false
	_retired.clear()
	_drawn_framebuffers.clear()
	_written_images.clear()
	_direct_presented_images.clear()


func snapshot() -> Dictionary:
	var result := _stats.duplicate()
	result["pending"] = _pending
	result["deferred"] = _uniform_sets.size() + _uploads.size() + _resources.size()
	result["active"] = _active
	return result
