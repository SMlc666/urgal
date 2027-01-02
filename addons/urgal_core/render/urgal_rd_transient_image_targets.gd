class_name UrgalRdTransientImageTargets
extends RefCounted

## Frame-owned mutable RGBA8 attachments and explicitly sealed read-only
## image versions. Neither is an immutable CPU texture upload or cache entry.
## Shader writes, clear, snapshot and sampling share one physical RID/batch.
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const Resident := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")
const USAGE := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
var _rd: RenderingDevice
var _batch: Batch
var _cache: Cache
var _context: RefCounted
var _targets: Dictionary[RID, Dictionary] = {}
var _epoch := 0
var _allocated_bytes := 0
var _retained_bytes := 0
var _versions: Dictionary[RefCounted, RID] = {}


func _init(device: RenderingDevice, batch: Batch, cache: Cache) -> void:
	_rd = device
	_batch = batch
	_cache = cache
	_context = _cache.borrow_context(_rd, _batch) if _cache != null else null


func _on_owner() -> bool:
	return _context != null and _cache != null and _cache.borrow_context(_rd, _batch) == _context


func supported(copy_source := false) -> bool:
	return _on_owner() and _rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, USAGE | (RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT if copy_source else 0)) \
		and _rd.sampler_is_format_supported_for_filter(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, RenderingDevice.SAMPLER_FILTER_LINEAR)


func owns(rid: RID) -> bool:
	if not _on_owner() or not _targets.has(rid) or _batch.is_retired(rid): return false
	var entry: Dictionary = _targets[rid]
	if entry.get("resident") != null:
		return entry.resident.storage_loan_valid(entry.loan,rid,entry.size,entry.generation,_batch)
	return true


func matches(rid: RID, size: Vector2i) -> bool:
	return owns(rid) and _targets[rid].size == size and _targets[rid].lease == null \
		and _targets[rid].epoch == _batch.active_frame_epoch(_rd)


func _enter_frame() -> bool:
	var epoch := _batch.active_frame_epoch(_rd)
	if epoch <= 0: return false
	if _epoch != epoch:
		for entry: Dictionary in _targets.values():
			if not entry.retained: return false
		_epoch = epoch
		_allocated_bytes = 0
	return true


## The final presentation backing belongs to the existing ping-pong
## resident owner, not to this frame's transient allocation table. Borrow
## through its exact active main-graph token and return only the record.
func borrow_resident(owner: Resident, token: RefCounted, target: RID, size: Vector2i, generation: int) -> bool:
	if not _on_owner() or owner == null or not owner.storage_loan_valid(token,target,size,generation,_batch) \
			or _targets.has(target) or not _enter_frame():
		return false
	var bytes := size.x * size.y * 4
	if _retained_bytes + _allocated_bytes + bytes > Batch.MAX_RETIRED_BYTES: return false
	_targets[target] = {"size":size,"epoch":_epoch,"copy_source":true,"retained":false,"lease":null,
		"resident":owner,"loan":token,"generation":generation}
	_allocated_bytes += bytes
	return true


func return_resident(target: RID, token: RefCounted) -> bool:
	if not owns(target) or _targets[target].get("resident") == null or _targets[target].loan != token:
		return false
	_targets.erase(target)
	return true


func _allocate(size: Vector2i, copy_source: bool) -> RID:
	if not supported(copy_source) or size.x <= 0 or size.y <= 0 or size.x > 8192 or size.y > 8192 or not _enter_frame():
		return RID()
	var bytes := size.x * size.y * 4
	# Include allocations already retired in this frame. A logical main
	# graph flush is not a real physical memory fence.
	if _retained_bytes + _allocated_bytes + bytes > Batch.MAX_RETIRED_BYTES or not _batch.reserve_upload(0):
		return RID()
	var info := RDTextureFormat.new()
	info.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	info.width = size.x
	info.height = size.y
	info.mipmaps = 1
	info.usage_bits = USAGE | (RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT if copy_source else 0)
	var target := _rd.texture_create(info, RDTextureView.new(), [])
	if not target.is_valid(): return RID()
	_targets[target] = {"size": size, "epoch": _epoch, "copy_source": copy_source, "lease": null, "retained": false}
	_allocated_bytes += bytes
	return target


func clear_attachment(target: RID, size: Vector2i, color: Color) -> bool:
	if not matches(target,size) or not _batch.reserve_upload(0): return false
	if _rd.texture_clear(target,color,0,1,0,1) != OK: return false
	_batch.recorded_clear(target)
	return true


func create_cleared(size: Vector2i, color: Color, copy_source := false) -> RID:
	var target := _allocate(size, copy_source)
	if not target.is_valid(): return RID()
	if not clear_attachment(target,size,color):
		retire(target)
		return RID()
	return target


## Overlay explicitly requires immutable pre-group pixels. This one required
## same-format snapshot is not a render-target format conversion. Reuse its
## allocation for subsequent groups with the same exact source extent.
func snapshot(source: RID, size: Vector2i, reuse := RID()) -> RID:
	if not matches(source, size) or not _targets[source].copy_source or source == reuse:
		return RID()
	if reuse.is_valid() and not matches(reuse, size): return RID()
	var dest := reuse if reuse.is_valid() else _allocate(size, false)
	if not dest.is_valid(): return RID()
	if not _batch.reserve_upload(0) or _rd.texture_copy(source, dest, Vector3.ZERO, Vector3.ZERO, Vector3(size.x,size.y,1),0,0,0,0) != OK:
		if not reuse.is_valid(): retire(dest)
		return RID()
	_batch.recorded_image_copy()
	return dest


## Exact same-format snapshot of the resident color prefix. Source stays
## with its resident owner; only the scratch allocation is transient.
## A recorded clear/raster prefix is mandatory, even for a first effect.
func snapshot_resident_prefix(owner: Resident, source: RID, framebuffer: RID, size: Vector2i, generation: int, dest: RID) -> bool:
	if not _on_owner() or owner == null or source==dest or not matches(dest,size) \
			or _targets[dest].get("resident") != null or not _batch.has_recorded_draw_list(framebuffer) \
			or not owner.prefix_attachment_valid(source,framebuffer,size,generation,_batch) \
			or not _batch.reserve_upload(0):
		return false
	if _rd.texture_copy(source,dest,Vector3.ZERO,Vector3.ZERO,Vector3(size.x,size.y,1),0,0,0,0)!=OK:
		return false
	_batch.recorded_image_copy()
	return true


func storage_uniform(binding: int, target: RID, size: Vector2i) -> RDUniform:
	if binding < 0 or not _batch.owns_active_frame(_rd) or not matches(target, size): return null
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	uniform.binding = binding
	uniform.add_id(target)
	return uniform


func sampled_uniform(binding: int, target: RID, size: Vector2i, linear: bool) -> RDUniform:
	if binding < 0 or not _batch.owns_active_frame(_rd) or not matches(target, size): return null
	var sampler := _cache.borrow_base_sampler(_rd, _batch, linear)
	if not sampler.is_valid(): return null
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding = binding
	uniform.add_id(sampler)
	uniform.add_id(target)
	return uniform


## A completed transient target stops being writable before any source
## borrow. The exact object identity is returned, never a caller-asserted RID.
func seal(target: RID) -> RefCounted:
	if not owns(target) or _targets[target].get("resident") != null or not matches(target, _targets[target].size): return null
	var token := RefCounted.new()
	_targets[target].lease = token
	_versions[token] = target
	return token


func version_binding_valid(rid: RID) -> bool:
	if not owns(rid) or not _batch.owns_active_frame(_rd): return false
	var entry: Dictionary = _targets[rid]
	return entry.lease != null and (entry.retained or entry.epoch == _batch.active_frame_epoch(_rd))


func version_uniform(binding: int, token: RefCounted, size: Vector2i) -> RDUniform:
	if token == null: return null
	var rid: RID = _versions.get(token, RID())
	if binding < 0 or not version_binding_valid(rid) or _targets[rid].lease != token or _targets[rid].size != size: return null
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	uniform.binding = binding
	uniform.add_id(rid)
	return uniform


## Borrow an already sealed immutable version, never its mutable attachment.
func sampled_version_uniform(binding:int,token:RefCounted,size:Vector2i,linear:bool)->RDUniform:
	if token==null:return null
	var rid:RID=_versions.get(token,RID())
	if binding<0 or not version_binding_valid(rid) or _targets[rid].lease!=token or _targets[rid].size!=size:return null
	var sampler:=_cache.borrow_base_sampler(_rd,_batch,linear)
	if not sampler.is_valid():return null
	var uniform:=RDUniform.new()
	uniform.uniform_type=RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding=binding
	uniform.add_id(sampler)
	uniform.add_id(rid)
	return uniform


## Validate the exact still-provisional seal before the current frame closes,
## so a direct destination cannot be declared successfully produced while
## its required history candidate is already invalid.
func can_stage(token: RefCounted) -> bool:
	if token == null or not _batch.owns_active_frame(_rd): return false
	var rid: RID = _versions.get(token,RID())
	if not owns(rid): return false
	var entry: Dictionary = _targets[rid]
	return entry.lease == token and not entry.retained and entry.epoch == _batch.active_frame_epoch(_rd)


## Publication is deliberately after the actual closed frame; a provisional
## lease can be used within the frame but must not become retained on failure.
func can_publish(token: RefCounted) -> bool:
	if token == null: return false
	var rid: RID = _versions.get(token, RID())
	if not owns(rid) or _batch.owns_active_frame(_rd): return false
	var entry: Dictionary = _targets[rid]
	return entry.lease == token and not entry.retained and entry.epoch == _epoch


func publish(token: RefCounted) -> bool:
	if not can_publish(token): return false
	var rid: RID = _versions[token]
	var size: Vector2i = _targets[rid].size
	_retained_bytes += size.x * size.y * 4
	_targets[rid].retained = true
	return true


func owns_version(token: RefCounted) -> bool:
	if token == null: return false
	var rid: RID = _versions.get(token, RID())
	return owns(rid) and _targets[rid].lease == token


func retire_version(token: RefCounted) -> bool:
	if token == null: return false
	var rid: RID = _versions.get(token, RID())
	return retire(rid) if owns(rid) and _targets[rid].lease == token else false


func version_count() -> int:
	var count := 0
	for entry: Dictionary in _targets.values():
		if entry.retained: count += 1
	return count


func transient_count() -> int:
	return _targets.size() - version_count()


func retire(target: RID) -> bool:
	if not owns(target) or _targets[target].get("resident") != null: return false
	var entry: Dictionary = _targets[target]
	var size: Vector2i = entry.size
	var bytes := size.x * size.y * 4
	if entry.retained: _retained_bytes -= bytes
	if entry.lease != null: _versions.erase(entry.lease)
	_targets.erase(target)
	_batch.retire(target, bytes)
	return true


func dispose() -> void:
	if not _on_owner(): return
	for rid: RID in _targets.keys(): retire(rid)
