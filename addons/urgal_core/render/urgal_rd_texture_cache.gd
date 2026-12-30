class_name UrgalRdTextureCache
extends RefCounted

const _Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const _CommandBatch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")

## Actual RenderingDevice texture backing cache, not an engine draw planner.
## Exactly one logical binding owner and one RD/command batch own these IDs.
## The caller owns the device itself and all engine-specific shader policy.
var _bindings: _Bindings
var _rd: RenderingDevice
var _batch: _CommandBatch
var _thread := 0
var _device_epoch: RefCounted
var _tex_rids: Dictionary[int, RID] = {}
var _sampled_tex_rids: Dictionary[int, RID] = {}
var _base_tex_rids: Dictionary[int, RID] = {}
var _base_samplers: Dictionary[bool, RID] = {}
var _sampled_sampler := RID()
var _sampled_dummy := RID()
var _dummy_rid := RID()


func _init(bindings: _Bindings) -> void:
	_bindings = bindings


func initialize(device: RenderingDevice, batch: _CommandBatch) -> bool:
	if device == null or batch == null or _bindings == null or _rd != null or not batch.owns_device(device):
		return false
	var actual_main := RenderingServer.get_rendering_device()
	if batch.is_main_graph():
		if device != actual_main or not RenderingServer.is_on_render_thread():
			return false
	elif device == actual_main:
		return false # Never fence the borrowed main graph as a local device.
	var dummy_bytes := PackedByteArray([0, 0, 0, 0])
	var dummy := device.storage_buffer_create(4, dummy_bytes)
	if not dummy.is_valid():
		return false
	_rd = device
	_batch = batch
	_thread = OS.get_thread_caller_id()
	_device_epoch = RefCounted.new()
	_dummy_rid = dummy
	return true


func _ready_on_owner() -> bool:
	return is_instance_valid(_rd) and _batch != null and _dummy_rid.is_valid() \
		and OS.get_thread_caller_id() == _thread and _batch.owns_device(_rd)


## A borrowing raster executor cannot mix two logical caches/batches merely
## because both were constructed against the same main device.
func borrow_context(device: RenderingDevice, batch: _CommandBatch) -> RefCounted:
	return _device_epoch if _ready_on_owner() and _rd == device and _batch == batch else null


func storage_dummy() -> RID:
	return _dummy_rid if _ready_on_owner() else RID()


## Trusted inspection only; a shader/backend borrows a RID through the
## explicit lookup methods. Keep dictionary identity across device resets.
func storage_allocations() -> Dictionary[int, RID]:
	return _tex_rids


func sampled_allocations() -> Dictionary[int, RID]:
	return _sampled_tex_rids


func _owned_entry(key: String, textures: Dictionary) -> Dictionary:
	var value: Variant = textures.get(key)
	if not value is Dictionary or not _bindings.owns_entry(value):
		return {}
	var entry: Dictionary = value
	if not entry.get("width") is int or not entry.get("height") is int \
			or not entry.get("rgba8") is PackedByteArray:
		return {}
	var width: int = entry.width
	var height: int = entry.height
	var bytes: PackedByteArray = entry.rgba8
	# Validate tightly packed RGBA without an overflowing dimension product.
	@warning_ignore("integer_division")
	if width <= 0 or height <= 0 or bytes.size() % 4 != 0 or height > bytes.size() / 4 \
			or width > (bytes.size() / 4) / height or bytes.size() != width * height * 4:
		return {}
	return entry


func storage_rid(key: String, textures: Dictionary) -> RID:
	if not _ready_on_owner():
		return RID()
	if key.is_empty():
		return _dummy_rid
	var entry := _owned_entry(key, textures)
	if entry.is_empty():
		return RID() # A missing declared texture is not a legitimate dummy.
	var id: int = entry.id
	if not _tex_rids.has(id):
		var bytes: PackedByteArray = entry.rgba8
		var rid := _rd.storage_buffer_create(bytes.size(), bytes)
		if not rid.is_valid():
			return RID()
		_tex_rids[id] = rid
	return _tex_rids[id]


func _create_sampled_texture(width: int, height: int, bytes: PackedByteArray) -> RID:
	if width <= 0 or height <= 0 or bytes.size() != width * height * 4:
		return RID()
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
	if image == null or image.is_empty():
		return RID()
	if maxi(width, height) > 1 and image.generate_mipmaps() != OK:
		return RID()
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	format.width = width
	format.height = height
	format.mipmaps = image.get_mipmap_count() + 1
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _rd.texture_create(format, RDTextureView.new(), [image.get_data()])


func _ensure_sampled_sampler() -> bool:
	if _sampled_sampler.is_valid() and _sampled_dummy.is_valid():
		return true
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.max_lod = 32.0
	var sampler := _rd.sampler_create(state)
	var dummy := _create_sampled_texture(1, 1, PackedByteArray([255, 255, 255, 255]))
	if not sampler.is_valid() or not dummy.is_valid():
		for rid: RID in [sampler, dummy]:
			if rid.is_valid():
				_rd.free_rid(rid)
		return false
	_sampled_sampler = sampler
	_sampled_dummy = dummy
	return true


## Existing explicit linear-mip policy for masks/3D materials. Independent
## engine compilers choose their own sampling/blend semantics; this is not
## a default for all texture draws.
func sampled_mipmapped_rid(key: String, textures: Dictionary) -> RID:
	if not _ready_on_owner():
		return RID()
	if key.is_empty():
		return _sampled_dummy if _ensure_sampled_sampler() else RID()
	var entry := _owned_entry(key, textures)
	if entry.is_empty():
		return RID()
	var id: int = entry.id
	if not _sampled_tex_rids.has(id):
		var rid := _create_sampled_texture(int(entry.width), int(entry.height), entry.rgba8)
		if not rid.is_valid():
			return RID()
		_sampled_tex_rids[id] = rid
	return _sampled_tex_rids[id]


func sampled_mipmapped_uniform(binding: int, key: String, textures: Dictionary) -> RDUniform:
	if not _ready_on_owner() or binding < 0 or not _ensure_sampled_sampler():
		return null
	var texture := sampled_mipmapped_rid(key, textures)
	if not texture.is_valid():
		return null
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding = binding
	uniform.add_id(_sampled_sampler)
	uniform.add_id(texture)
	return uniform


## A callback used during one logical binding mutation is qualified by
## the exact actual device lifetime. Even an old retained callback cannot
## address the reopened device's allocation of the same live logical entry.
func retirement_callback() -> Callable:
	return Callable(self, "_invalidate_epoch").bind(_device_epoch) if _ready_on_owner() else Callable()


func _invalidate_epoch(id: int, epoch: RefCounted) -> bool:
	return epoch != null and epoch == _device_epoch and invalidate(id)



## Native one-level sampled images for hardware raster compositors. Upload
## tightly packed pixels once per logical content allocation; no CPU mipmap
## generation or copy of the framebuffer. Nearest and bilinear samplers share
## the same immutable GPU texture and exact existing device ownership.
func sampled_base_uniform(binding: int, key: String, textures: Dictionary, linear: bool) -> RDUniform:
	if not _ready_on_owner() or binding < 0: return null
	var entry := _owned_entry(key,textures)
	if entry.is_empty(): return null
	var id: int = entry.id
	if not _base_tex_rids.has(id):
		var format := RDTextureFormat.new()
		format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
		format.width = int(entry.width)
		format.height = int(entry.height)
		format.mipmaps = 1
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		var texture := _rd.texture_create(format,RDTextureView.new(),[entry.rgba8])
		if not texture.is_valid(): return null
		_base_tex_rids[id] = texture
	var sampler := borrow_base_sampler(_rd, _batch, linear)
	if not sampler.is_valid(): return null
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding = binding
	uniform.add_id(sampler)
	uniform.add_id(_base_tex_rids[id])
	return uniform

## The same base-level clamp sampler can be borrowed by a frame-owned
## image without registering mutable render contents as immutable textures.
func borrow_base_sampler(device: RenderingDevice, batch: _CommandBatch, linear: bool) -> RID:
	if borrow_context(device, batch) == null: return RID()
	if not _base_samplers.has(linear):
		var state := RDSamplerState.new()
		state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR if linear else RenderingDevice.SAMPLER_FILTER_NEAREST
		state.min_filter = state.mag_filter
		state.mip_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
		state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		state.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		state.max_lod = 0.0
		var sampler := _rd.sampler_create(state)
		if not sampler.is_valid(): return RID()
		_base_samplers[linear] = sampler
	return _base_samplers[linear]


## The logical owner uses monotonically allocated entry IDs. Only this
## device's current caches can retire a matching RID; an old ID after reset
## cannot name a new attachment. Unknown-size texture backings retain the
## same existing batch retirement boundary, not a new guessed memory budget.
func invalidate(id: int) -> bool:
	if not _ready_on_owner() or id <= 0:
		return false
	var found := false
	for cache: Dictionary in [_tex_rids, _sampled_tex_rids, _base_tex_rids]:
		if cache.has(id):
			var rid: RID = cache[id]
			cache.erase(id)
			_batch.retire(rid, -1)
			found = true
	return found


func clear() -> bool:
	if _rd == null:
		return true
	if not _ready_on_owner():
		return false
	_batch.flush()
	for cache: Dictionary in [_tex_rids, _sampled_tex_rids, _base_tex_rids]:
		for rid: RID in cache.values():
			if rid.is_valid():
				_rd.free_rid(rid)
		cache.clear()
	return true


## The rendering owner finishes/disposes its frame before releasing other
## resources. We never destroy the RenderingDevice, local or global.
func dispose() -> bool:
	if _rd == null:
		return true
	if not clear():
		return false
	for rid: RID in _base_samplers.values():
		if rid.is_valid(): _rd.free_rid(rid)
	_base_samplers.clear()
	for rid: RID in [_sampled_dummy, _sampled_sampler, _dummy_rid]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_sampled_dummy = RID()
	_sampled_sampler = RID()
	_dummy_rid = RID()
	_rd = null
	_batch = null
	_thread = 0
	_device_epoch = null
	return true
