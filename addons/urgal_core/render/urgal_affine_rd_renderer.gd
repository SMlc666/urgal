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
# The worker owns both final-image generations and the executor's private
# feedback versions. The shared scene owner is the only commit authority.
var _accepted_scene:Dictionary={}
var _pending_feedback_scene:Dictionary={}
var _feedback_epoch_floor:Dictionary={}
var _feedback_roster:Dictionary={}
var _feedback_size:=Vector2i.ZERO
var _feedback_stream:=""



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
	var target_result := _targets.initialize(_rd,false,_batch)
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
	if not _owns() or not _pending_feedback_scene.is_empty(): return _fail("Foreign or pending affine device owner")
	var compiled := _Plan.compile(raw,_bindings.current_packet(),generation)
	if not compiled.ok: return compiled
	var size: Vector2i = compiled.size
	var framebuffer := _targets.framebuffer(target,size,generation)
	if not framebuffer.is_valid(): return _fail("Affine target owner or size mismatch")
	var stateful:bool=not compiled.feedback_owners.is_empty() or not _accepted_scene.is_empty() or not _feedback_stream.is_empty()
	var retained:bool=stateful and compiled.retained_scene
	if stateful and not _feedback_stream.is_empty() and compiled.stream!=_feedback_stream:
		return _fail("Native feedback stream owner changed")
	if retained and (_accepted_scene.is_empty() or compiled.scene_sequence!=_accepted_scene.scene_sequence \
			or compiled.feedback_owners!=_accepted_scene.roster or size!=_accepted_scene.size or raw.commands!=_accepted_scene.commands):
		return _fail("Retained native feedback scene is not the accepted image")
	if stateful and not retained:
		var prior_roster:Dictionary=_feedback_roster
		for owner:Variant in compiled.feedback_owners:
			var epoch:String=compiled.feedback_owners[owner]
			var prior:String=prior_roster.get(owner,"")
			var floor:String=_feedback_epoch_floor.get(owner,"")
			# A previously retired slot cannot regain an old lifetime.
			# Reset/reallocation epochs are monotonic, not arbitrary strings.
			if epoch!=prior and not floor.is_empty() and (epoch.length()<floor.length() or (epoch.length()==floor.length() and epoch<=floor)):
				return _fail("Stale native feedback lifetime")
			if epoch==prior and _feedback_size!=Vector2i.ZERO and size!=_feedback_size:
				return _fail("Native feedback resize lacks a fresh lifetime")
	if not _batch.begin(true): return _fail("Affine batch already active")
	var marked:=false
	if retained:
		# Native forced/update-only present observes the last rendered scene;
		# it must never re-execute a stateful command or advance its history.
		marked=_targets.copy_retained(_accepted_scene.target,_accepted_scene.generation,target,size,generation,_batch)
	else:
		if stateful and not _executor.begin_feedback_frame(compiled.feedback_owners,size):
			_batch.finish()
			return _fail("Native feedback ownership transaction unavailable")
		var recorded := _executor.record(framebuffer,compiled.clear,compiled.draws,_bindings.render_entries(),target,_targets,size,generation)
		if not recorded.ok:
			if stateful:_executor.abort_feedback_frame()
			_batch.finish()
			return recorded
		if stateful and not _executor.stage_feedback_frame():
			_executor.abort_feedback_frame()
			_batch.finish()
			return _fail("Native feedback history candidate expired")
		marked=_targets.mark_drawn(target,size,generation,_batch)
		if not marked and stateful:_executor.abort_feedback_frame()
	_batch.finish()
	if not marked: return _fail("Affine native frame did not acquire a target generation")
	if stateful:
		_pending_feedback_scene={"target":target,"generation":generation,"size":size,"stream":compiled.stream,
			"scene_sequence":compiled.scene_sequence,"roster":compiled.feedback_owners,"retained":retained,"commands":raw.commands.duplicate(true)}
	return {"ok":true,"texture_rid":target,"generation":generation,"needs_scene_commit":stateful,
		"width":size.x,"height":size.y,"batch_stats":_batch.snapshot()}


func finalize_resident_frame(target:RID,generation:int,accepted:bool)->Dictionary:
	if not _owns() or _pending_feedback_scene.is_empty() or _pending_feedback_scene.target!=target \
			or _pending_feedback_scene.generation!=generation:
		return _fail("Native feedback scene finalization lost its exact target/generation")
	var pending:=_pending_feedback_scene
	var count:=_executor.feedback_version_count()
	var result:Dictionary
	if pending.retained:
		result={"ok":true,"published_versions":0,"discarded_versions":0,
			"reused_versions":count if accepted else 0,"retired_versions":0,"retained_versions":count}
	else:result=_executor.finalize_feedback_frame(accepted)
	var ok:bool=result.get("ok",false)
	if accepted and ok:
		_accepted_scene=pending.duplicate()
		if not pending.retained:_commit_feedback_roster(pending)
	else:
		if not _targets.invalidate_generation(target,pending.size,generation):ok=false
	_pending_feedback_scene={}
	result["ok"]=ok
	result["finalized"]=true
	return result


func _commit_feedback_roster(pending:Dictionary)->void:
	_feedback_roster=pending.roster.duplicate()
	_feedback_size=pending.size
	_feedback_stream=pending.stream
	for owner:Variant in pending.roster:_feedback_epoch_floor[owner]=pending.roster[owner]


## Actual synchronous script-requested offscreen RGBX bitmap. Exactly the
## same shared renderer, image versions, batch and target owner; unlike
## ordinary presentation, the game explicitly asks for these pixels.
func execute_bitmap_work(raw:Dictionary,target:RID,generation:int,size:Vector2i)->PackedByteArray:
	if not _owns() or not _pending_feedback_scene.is_empty() or raw.get("retained_scene",false):return PackedByteArray()
	var result:=execute_resident_draw_plan(raw,target,generation)
	if not result.ok:return PackedByteArray()
	var stateful:bool=result.get("needs_scene_commit",false)
	if stateful != (not _pending_feedback_scene.is_empty()):return PackedByteArray()
	var pending:=_pending_feedback_scene
	var pixels:=_targets.readback_script_bitmap(target,size,generation)
	var accepted:=pixels.size()==size.x*size.y*4
	if accepted:
		for i in range(3,pixels.size(),4):
			if pixels[i]!=255:accepted=false;break
	if stateful:
		var committed:=_executor.finalize_feedback_frame(accepted)
		_pending_feedback_scene={}
		accepted=accepted and committed.get("ok",false)
	if not accepted:
		_targets.invalidate_generation(target,size,generation)
		return PackedByteArray()
	# Deliberately do NOT change the accepted ordinary image or scene
	# token. Pure work has no history transaction. Stateful work commits
	# only its actual private versions for the next native redraw.
	if stateful:_commit_feedback_roster(pending)
	return pixels


func read_retained_bitmap_work(target:RID,generation:int,size:Vector2i)->PackedByteArray:
	if not _owns() or not _pending_feedback_scene.is_empty():return PackedByteArray()
	return _targets.readback_script_bitmap(target,size,generation)


func dispose_rd() -> void:
	if not _owns(): return
	if _batch != null: _batch.finish()
	_accepted_scene={}
	_pending_feedback_scene={}
	_feedback_epoch_floor={}
	_feedback_roster={}
	_feedback_size=Vector2i.ZERO
	_feedback_stream=""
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
