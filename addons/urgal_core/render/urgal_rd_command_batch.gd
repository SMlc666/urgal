class_name UrgalRdCommandBatch
extends RefCounted

## Local RenderingDevice command lifetime, independent of engine/shader ABI.
## Each caller already closed an individual compute list or recorded a copy.
## The device graph orders their resource hazards; keep every borrowed/uploaded
## RID alive until the actual submit/sync boundary. This is not a draw planner.
const MAX_COMMANDS := 256
const MAX_UPLOAD_BYTES := 16 * 1024 * 1024
const MAX_RETIRED_BYTES := 64 * 1024 * 1024

var _device: Object
var _active := false
var _aggregate := false
var _pending := 0
var _upload_bytes := 0
var _retired_bytes := 0
var _uniform_sets: Array[RID] = []
var _uploads: Array[RID] = []
var _resources: Array[RID] = []
var _retired: Dictionary = {}
var _stats: Dictionary = {}


func _init(device: Object) -> void:
	_device = device
	_reset_stats()


func _reset_stats() -> void:
	_stats = {"dispatches": 0, "copies": 0, "submits": 0, "syncs": 0,
		"readbacks": 0, "peak_upload_bytes": 0, "peak_retired_bytes": 0}


func begin(aggregate: bool) -> bool:
	if _device == null or _active or _pending != 0:
		return false
	_active = true
	_aggregate = aggregate
	_retired.clear()
	_reset_stats()
	return true


func reserve_upload(bytes: int) -> void:
	# A single large legal dispatch keeps the historical synchronous path;
	# it does not increase the residency of an already pending batch.
	if _pending != 0 and _upload_bytes + bytes > MAX_UPLOAD_BYTES:
		flush()


func recorded_dispatch(uniform_set: RID, uploads: Array[RID], bytes: int) -> void:
	_uniform_sets.append(uniform_set)
	_uploads.append_array(uploads)
	_upload_bytes += bytes
	_stats.dispatches += 1
	_stats.peak_upload_bytes = maxi(_stats.peak_upload_bytes, _upload_bytes)
	_note_recorded()


func recorded_copy() -> void:
	_stats.copies += 1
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


func readback_boundary() -> void:
	flush()
	_stats.readbacks += 1


func flush() -> void:
	if _pending == 0:
		return
	_device.submit()
	_stats.submits += 1
	_device.sync()
	_stats.syncs += 1
	# Uniform sets must be freed before their backing uploads/resources.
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


func snapshot() -> Dictionary:
	var result := _stats.duplicate()
	result["pending"] = _pending
	result["deferred"] = _uniform_sets.size() + _uploads.size() + _resources.size()
	result["active"] = _active
	return result
