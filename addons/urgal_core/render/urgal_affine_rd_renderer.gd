class_name UrgalAffineRdRenderer
extends RefCounted

## Actual hardware-raster affine compositor. One ordered draw list writes
## directly into a resident RGBA8 color attachment on the main graph.
## The VM/native packet remains independent of this renderer. No parallel
## software frame, intermediate framebuffer upload or ordinary readback.
const _Plan := preload("res://addons/urgal_core/render/urgal_affine_draw_plan.gd")
const _Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const _Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const _Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const _Targets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")
const _Packet := preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const _Executor := preload("res://addons/urgal_core/render/urgal_rd_affine_executor.gd")

var _rd: RenderingDevice
var _executor: _Executor
var _bindings := _Bindings.new()
var _cache: _Cache
var _batch: _Batch
var _targets := _Targets.new()


static func _fail(message: String) -> Dictionary:
	return {"ok":false,"error":message}


func _owns() -> bool:
	return _rd != null and RenderingServer.is_on_render_thread() \
		and _rd == RenderingServer.get_rendering_device()


func initialize_resident_on_render_thread() -> Dictionary:
	if _rd != null or not RenderingServer.is_on_render_thread():
		return _fail("Affine renderer requires its main render owner")
	_rd = RenderingServer.get_rendering_device()
	if _rd == null: return _fail("No RenderingDevice main graph")
	_batch = _Batch.new(_rd,true)
	_cache = _Cache.new(_bindings)
	var target_result := _targets.initialize(_rd,false)
	if not target_result.ok or not _cache.initialize(_rd,_batch):
		dispose_rd()
		return _fail("Could not initialize shared affine device resources")
	_executor = _Executor.new()
	var result := _executor.initialize(_rd,_cache,_batch)
	if not result.ok: dispose_rd()
	return result


func bind_native_texture_stream(source: RefCounted) -> bool:
	return _owns() and _bindings.bind_native_texture_stream(source)


func apply_native_texture_packet(packet: _Packet) -> Dictionary:
	if not _owns(): return _fail("Foreign affine device owner")
	return _bindings.apply_native_texture_packet(packet,_cache.retirement_callback())


func allocate_resident_target(size: Vector2i) -> RID:
	return _targets.allocate(size,true) if _owns() else RID()


func release_resident_target(target: RID) -> bool:
	return _owns() and _targets.release(target)


func capture_resident_async(target: RID,generation: int,callback: Callable) -> bool:
	return _owns() and _targets.capture_async(target,generation,callback)


func execute_resident_draw_plan(raw: Dictionary, target: RID, generation: int) -> Dictionary:
	if not _owns(): return _fail("Foreign affine device owner")
	var compiled := _Plan.compile(raw,_bindings.current_packet(),generation)
	if not compiled.ok: return compiled
	var size: Vector2i = compiled.size
	var framebuffer := _targets.framebuffer(target,size,generation)
	if not framebuffer.is_valid(): return _fail("Affine target owner or size mismatch")
	if not _batch.begin(true): return _fail("Affine batch already active")
	var recorded := _executor.record(framebuffer,compiled.clear,compiled.draws,_bindings.render_entries(),target,_targets)
	if not recorded.ok:
		_batch.finish()
		return recorded
	var marked := _targets.mark_drawn(target,size,generation,_batch)
	_batch.finish()
	if not marked: return _fail("Affine native frame did not acquire a target generation")
	return {"ok":true,"texture_rid":target,"generation":generation,
		"width":size.x,"height":size.y,"batch_stats":_batch.snapshot()}


func dispose_rd() -> void:
	if not _owns(): return
	if _batch != null: _batch.finish()
	if _executor != null:
		_executor.dispose()
		_executor = null
	if _cache != null:
		_cache.dispose()
		_cache = null
	_bindings.reset_device_bindings()
	_targets.dispose()
	_batch = null
	_rd = null
