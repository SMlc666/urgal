class_name UrgalRdResidentTargets
extends RefCounted

## Main RenderingDevice packed-RGBA8 -> resident sampling texture resolve.
## All operations are called on the render thread by the owning renderer.
## A target is a fixed-size, reusable physical allocation. Its generation
## advances only after the actual resolve was recorded. Callers detach a
## Texture2DRD from presentation before releasing the corresponding target.

const _Batch = preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const MAX_LIVE_TARGETS := 2 # old/new explicit presentation handoff
const _RESOLVE = """
#version 450
layout(local_size_x=8, local_size_y=8, local_size_z=1) in;
layout(set=0, binding=0, std430) readonly buffer SourcePixels { uint pixels[]; } source;
layout(set=0, binding=1, rgba8) uniform writeonly image2D output_texture;
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 size = imageSize(output_texture);
    if (any(greaterThanEqual(p, size))) return;
    imageStore(output_texture, p, unpackUnorm4x8(source.pixels[p.y * size.x + p.x]));
}
"""

## Outstanding explicit observer work, not GPU allocations or ordinary render
## work. Three requests cover the two successive exact generations and the
## independently retained failed-frame control. Raw RGBA payload bytes must
## also fit one bounded full-size target. Staging alignment and frame-deferred
## driver allocation are not represented by these logical counters.
class CaptureBudget:
	extends RefCounted
	const MAX_COUNT := 3
	const MAX_BYTES := 64 * 1024 * 1024
	var _requests: Dictionary = {}
	var _bytes := 0
	var _serial := 0

	func reserve(bytes: int) -> int:
		if bytes <= 0 or _requests.size() >= MAX_COUNT or bytes > MAX_BYTES - _bytes:
			return 0
		_serial += 1
		_requests[_serial] = bytes
		_bytes += bytes
		return _serial

	func complete(ticket: int) -> bool:
		if not _requests.has(ticket): return false
		_bytes -= int(_requests[ticket])
		_requests.erase(ticket)
		return true

	func snapshot() -> Dictionary: return {"count": _requests.size(), "bytes": _bytes}


# The actual main graph is shared even across different resident owners.
# Release/dispose cannot erase an in-flight request, reset this budget or
# cause a different owner to exceed it. Only its own completion or a failed
# request admission retires its ticket, on the rendering thread.
static var _capture_budget := CaptureBudget.new()


var _rd: RenderingDevice
var _shader := RID()
var _pipeline := RID()
var _storage_batch: _Batch
var _targets: Dictionary = {} # owned RID -> {size: Vector2i, generation: int}


func _owns_main_graph() -> bool:
	return RenderingServer.is_on_render_thread() and _rd != null \
		and _rd == RenderingServer.get_rendering_device()


func initialize(device: RenderingDevice, require_resolve := true, storage_batch: _Batch = null) -> Dictionary:
	if _rd != null or device == null or not RenderingServer.is_on_render_thread() \
			or device != RenderingServer.get_rendering_device() \
			or (storage_batch != null and (not storage_batch.owns_device(device) or not storage_batch.is_main_graph())):
		return {"ok": false, "error": "Resident targets require the owning main render thread"}
	_rd = device
	_storage_batch = storage_batch
	if not require_resolve: return {"ok": true}
	var source := RDShaderSource.new()
	source.source_compute = _RESOLVE
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if spirv == null or not spirv.compile_error_compute.is_empty():
		var reason := "null SPIR-V" if spirv == null else spirv.compile_error_compute
		dispose()
		return {"ok": false, "error": "Resident RGBA8 resolve shader failed: " + reason}
	_shader = _rd.shader_create_from_spirv(spirv)
	if _shader.is_valid(): _pipeline = _rd.compute_pipeline_create(_shader)
	if not _pipeline.is_valid():
		dispose()
		return {"ok": false, "error": "Resident RGBA8 resolve pipeline failed"}
	return {"ok": true}


func direct_storage_supported() -> bool:
	var usage := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return _owns_main_graph() and _storage_batch != null and _storage_batch.owns_device(_rd) \
		and _rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM,usage) \
		and _rd.sampler_is_format_supported_for_filter(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM,RenderingDevice.SAMPLER_FILTER_LINEAR)


func allocate(size: Vector2i, color_attachment := false, direct_storage := false) -> RID:
	if not _owns_main_graph() or (color_attachment and direct_storage) or (not color_attachment and not direct_storage and not _pipeline.is_valid()) or size.x <= 0 or size.y <= 0 \
			or size.x > 8192 or size.y > 8192 \
			or size.x * size.y * 4 > _Batch.MAX_RETIRED_BYTES \
			or _targets.size() >= MAX_LIVE_TARGETS:
		return RID()
	var format := RDTextureFormat.new()
	format.width = size.x
	format.height = size.y
	format.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	format.usage_bits |= RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT if color_attachment \
		else RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	# The same resident color attachment can receive ordered exact bitmap
	# kernels as storage access on capable devices. Keep ordinary hardware
	# raster targets available on a device without this optional usage pair.
	var storage_usage := format.usage_bits | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	var mixed_storage := color_attachment and _rd.texture_is_format_supported_for_usage(format.format,storage_usage)
	if mixed_storage: format.usage_bits = storage_usage
	var retained_copy:=color_attachment and mixed_storage and _rd.texture_is_format_supported_for_usage(format.format,format.usage_bits|RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT)
	if retained_copy:format.usage_bits|=RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	if direct_storage:
		if not direct_storage_supported(): return RID()
		format.usage_bits |= RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		if not _rd.texture_is_format_supported_for_usage(format.format,format.usage_bits) \
				or not _rd.sampler_is_format_supported_for_filter(format.format,RenderingDevice.SAMPLER_FILTER_LINEAR):
			return RID()
	var rid := _rd.texture_create(format, RDTextureView.new())
	if not rid.is_valid(): return RID()
	var framebuffer := RID()
	if color_attachment:
		framebuffer = _rd.framebuffer_create([rid])
		if not framebuffer.is_valid():
			_rd.free_rid(rid)
			return RID()
	_targets[rid] = {"size": size, "generation": 0, "framebuffer": framebuffer, "mixed_storage": mixed_storage, "retained_copy":retained_copy, "observable": false, "direct_storage": direct_storage, "loan": null}
	return rid


func accepts(target: RID, size: Vector2i, generation: int) -> bool:
	if not _owns_main_graph() or not _targets.has(target) or generation <= 0:
		return false
	var entry: Dictionary = _targets[target]
	return entry.size == size and generation > int(entry.generation) and entry.loan == null


func resolve(source: RID, source_bytes: int, target: RID, size: Vector2i,
		generation: int, batch: _Batch) -> bool:
	if not _pipeline.is_valid() or not accepts(target, size, generation) or _targets[target].framebuffer.is_valid() or not source.is_valid() \
			or source_bytes != size.x * size.y * 4 or batch == null \
			or not batch.owns_global_graph(_rd) or not batch.reserve_upload(0):
		return false
	var input := RDUniform.new()
	input.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	input.binding = 0
	input.add_id(source)
	var output := RDUniform.new()
	output.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	output.binding = 1
	output.add_id(target)
	var uniforms: Array[RDUniform] = [input, output]
	var uset := _rd.uniform_set_create(uniforms, _shader, 0)
	if not uset.is_valid(): return false
	var commands := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(commands, _pipeline)
	_rd.compute_list_bind_uniform_set(commands, uset, 0)
	_rd.compute_list_dispatch(commands, ceili(float(size.x) / 8.0),
		ceili(float(size.y) / 8.0), 1)
	_rd.compute_list_end()
	var uploads: Array[RID] = []
	batch.recorded_dispatch(uset, uploads, 0)
	batch.recorded_buffer_resolve()
	_targets[target].generation = generation
	_targets[target].observable = true
	return true



## A color attachment is resolved by the actual closed hardware draw list,
## not by a buffer-to-texture compute copy. Its RID stays owned by this target.
func framebuffer(target: RID, size: Vector2i, generation: int) -> RID:
	return _targets[target].framebuffer if accepts(target, size, generation) else RID()


## Borrow only the exact tracked framebuffer/texture pair on this owner.
func storage_attachment(target: RID, framebuffer: RID) -> RID:
	if not _owns_main_graph() or not _targets.has(target): return RID()
	var entry: Dictionary = _targets[target]
	return target if entry.framebuffer == framebuffer and entry.mixed_storage else RID()


## A destination-reading affine pass uses this exact caller-owned spare
## color/storage attachment, never another owner's target or an old generation.
func prefix_attachment_valid(target: RID, framebuffer: RID, size: Vector2i, generation: int, batch: _Batch) -> bool:
	return batch != null and batch == _storage_batch and batch.owns_global_graph(_rd) \
		and accepts(target,size,generation) and framebuffer.is_valid() \
		and _targets[target].framebuffer == framebuffer and _targets[target].mixed_storage


func begin_prefix_frame(target: RID, framebuffer: RID, size: Vector2i, generation: int, batch: _Batch) -> bool:
	if not prefix_attachment_valid(target,framebuffer,size,generation,batch): return false
	# Any failure after the first target write must not expose stale bytes as
	# the previous generation. The scene still holds its other displayed RID.
	_targets[target].observable = false
	return true


func mark_drawn(target: RID, size: Vector2i, generation: int, batch: _Batch) -> bool:
	if not accepts(target, size, generation) or not _targets[target].framebuffer.is_valid() \
			or batch == null or not batch.owns_global_graph(_rd) or not batch.has_recorded_draw_list(_targets[target].framebuffer):
		return false
	_targets[target].generation = generation
	_targets[target].observable = true
	return true

## This is the explicit game opcode's bitmap result, not an ordinary
## presentation/readback fallback. Godot 4.7 texture_get_data is legal on
## the actual render thread and performs its own graph flush/fence.
func readback_script_bitmap(target:RID,size:Vector2i,generation:int)->PackedByteArray:
	if not _owns_main_graph() or not _targets.has(target) or _storage_batch==null \
			or _storage_batch.owns_active_frame(_rd):return PackedByteArray()
	var entry:Dictionary=_targets[target]
	if not entry.observable or entry.loan!=null or entry.generation!=generation or entry.size!=size:return PackedByteArray()
	var bytes:=size.x*size.y*4
	var ticket:=_capture_budget.reserve(bytes)
	if ticket<=0:return PackedByteArray()
	var result:=_rd.texture_get_data(target,0)
	_capture_budget.complete(ticket)
	return result if result.size()==bytes else PackedByteArray()


## A forced native present of the same accepted scene reuses its actual
## retained final image. It is not a second execution of stateful draws.
func copy_retained(source:RID,source_generation:int,target:RID,size:Vector2i,generation:int,batch:_Batch)->bool:
	if source==target or not accepts(target,size,generation) or not _targets[target].retained_copy \
			or not _targets.has(source) or batch==null or batch!=_storage_batch or not batch.owns_global_graph(_rd):
		return false
	var entry:Dictionary=_targets[source]
	if entry.size!=size or entry.generation!=source_generation or not entry.observable or entry.loan!=null \
			or not entry.framebuffer.is_valid() or not batch.reserve_upload(0):return false
	_targets[target].observable=false
	if _rd.texture_copy(source,target,Vector3.ZERO,Vector3.ZERO,Vector3(size.x,size.y,1),0,0,0,0)!=OK:return false
	batch.recorded_image_copy()
	_targets[target].generation=generation
	_targets[target].observable=true
	return true


## Borrow a direct storage target for precisely one main-graph frame.
## Unlike a final resolve, direct drawing may partially overwrite the spare
## before the plan completes. Its earlier generation must cease to be
## observable immediately, even on failure; a prior queued capture already
## owns its independent copy. Never loan the actual displayed target here:
## the scene session already owns that ping-pong handoff.
func begin_storage(target: RID, size: Vector2i, generation: int, batch: _Batch) -> RefCounted:
	if not accepts(target,size,generation) or not _targets[target].direct_storage \
			or batch == null or batch != _storage_batch or not batch.owns_global_graph(_rd):
		return null
	var token := RefCounted.new()
	_targets[target].loan = {"token":token,"generation":generation,"batch":batch,"epoch":batch.active_frame_epoch(_rd)}
	_targets[target].observable = false
	return token


func storage_loan_valid(token: RefCounted, target: RID, size: Vector2i, generation: int, batch: _Batch) -> bool:
	if token == null or not _owns_main_graph() or not _targets.has(target) or not _targets[target].loan is Dictionary:
		return false
	var loan: Dictionary = _targets[target].loan
	return _targets[target].size == size and loan.token == token and loan.generation == generation \
		and loan.batch == batch and batch == _storage_batch and batch.owns_global_graph(_rd) and loan.epoch == batch.active_frame_epoch(_rd)


func end_storage(token: RefCounted, target: RID, size: Vector2i, generation: int, batch: _Batch, accepted: bool) -> bool:
	if not storage_loan_valid(token,target,size,generation,batch): return false
	_targets[target].loan = null
	if not accepted: return true
	if not batch.recorded_direct_image_presentation(target): return false
	_targets[target].generation = generation
	_targets[target].observable = true
	return true


## A completed staged image may be rejected by the scene. Previously queued
## observer snapshots remain independent, but no subsequent request may
## observe that rejected generation. Only the exact owner/generation.
func invalidate_generation(target: RID, size: Vector2i, generation: int) -> bool:
	if not _owns_main_graph() or not _targets.has(target): return false
	var entry: Dictionary = _targets[target]
	if entry.size != size or entry.generation != generation or entry.loan != null or not entry.observable:
		return false
	entry.observable = false
	return true


## An explicit observer, not part of ordinary rendering. Godot records the
## request-time source copy and then completes from frame-owned staging in
## _stall_for_frame, before frame-deferred physical resource destruction.
## The callback runs on the rendering thread (deliver a receipt, not scene
## mutations). A false return means no admitted request; an empty callback
## payload means incomplete bytes, never a synthesized observation.
func capture_async(target: RID, generation: int, callback: Callable) -> bool:
	if not _owns_main_graph() or not callback.is_valid() or generation <= 0 \
			or not _targets.has(target) or not _targets[target].observable or _targets[target].loan != null \
			or int(_targets[target].generation) != generation:
		return false
	var size: Vector2i = _targets[target].size
	var expected_bytes := size.x * size.y * 4
	var budget := _capture_budget
	var ticket := budget.reserve(expected_bytes)
	if ticket == 0: return false
	var result := _rd.texture_get_data_async(target, 0, func(bytes: PackedByteArray) -> void:
		if budget.complete(ticket) and callback.is_valid():
			callback.call(generation, bytes if bytes.size() == expected_bytes else PackedByteArray())
	)
	if result != OK:
		budget.complete(ticket)
		return false
	return true


func release(target: RID) -> bool:
	if not _owns_main_graph() or not _targets.has(target) or _targets[target].loan != null: return false
	var framebuffer: RID = _targets[target].framebuffer
	_targets.erase(target)
	if framebuffer.is_valid(): _rd.free_rid(framebuffer)
	_rd.free_rid(target)
	return true


func dispose() -> void:
	if not _owns_main_graph(): return
	for rid: RID in _targets:
		var framebuffer: RID = _targets[rid].framebuffer
		if framebuffer.is_valid(): _rd.free_rid(framebuffer)
		_rd.free_rid(rid)
	_targets.clear()
	for rid in [_pipeline, _shader]:
		if rid.is_valid(): _rd.free_rid(rid)
	_pipeline = RID()
	_shader = RID()
	_storage_batch = null
	_rd = null
