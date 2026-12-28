extends SceneTree
const Plan := preload("res://addons/urgal_core/render/urgal_affine_draw_plan.gd")
const Renderer := preload("res://addons/urgal_core/render/urgal_affine_rd_renderer.gd")
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Session := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const Retire := preload("res://addons/urgal_core/render/urgal_resident_retirement.gd")
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")

class GeneratedHost extends RefCounted:
	func is_instance_active() -> bool: return true
	func get_frame_index() -> int: return 11
	func get_render_ir_texture_count() -> int: return 1
	func get_render_ir_texture_key(_index: int) -> String: return "img_0123456789abcdef"
	func get_render_ir_texture_hash(_index: int) -> String: return "0123456789abcdef"
	func get_render_ir_texture_width(_index: int) -> int: return 2
	func get_render_ir_texture_height(_index: int) -> int: return 2
	func get_render_ir_texture_rgba8(_index: int) -> PackedByteArray:
		return PackedByteArray([255,0,0,255,0,255,0,128,0,0,255,255,255,255,0,255])


# Command lifetime recorder only, never evidence of actual GPU pixels.
class LifetimeRecorder extends RefCounted:
	var frees: Array[RID] = []
	var fences := 0
	func submit() -> void: fences += 1
	func sync() -> void: fences += 1
	func free_rid(rid: RID) -> void: frees.append(rid)


func _batch_contract() -> void:
	var recorder := LifetimeRecorder.new()
	var batch := Batch.new(recorder,true)
	var framebuffer := rid_from_int64(rid_allocate_id())
	var other := rid_from_int64(rid_allocate_id())
	var uniform := rid_from_int64(rid_allocate_id())
	var texture := rid_from_int64(rid_allocate_id())
	assert(not batch.reserve_draw_count(1))
	assert(batch.begin(true))
	assert(not batch.reserve_draw_count(Batch.MAX_COMMANDS+1))
	assert(batch.reserve_draw_count(Batch.MAX_COMMANDS))
	assert(batch.recorded_draw_list(framebuffer,[uniform],Batch.MAX_COMMANDS))
	assert(batch.has_recorded_draw_list(framebuffer) and not batch.has_recorded_draw_list(other))
	assert(not batch.reserve_draw_count(1) and not batch.reserve_upload(0))
	batch.retire(texture,16)
	batch.finish()
	assert(recorder.frees==[uniform,texture] and recorder.fences==0)
	assert(not batch.has_recorded_draw_list(framebuffer))
	assert(batch.snapshot().draw_lists==1 and batch.snapshot().draw_calls==Batch.MAX_COMMANDS)
	assert(batch.begin(true) and batch.recorded_draw_list(other,[],0))
	assert(batch.snapshot().raster_commands==1 and batch.has_recorded_draw_list(other))
	batch.finish()


# Real scene removal not simulated shutdown order: Godot exits children
# before their parent. The live render session must retain its original
# SceneTree weakly and hand off even when the display is no longer attached.
class ParentRetiring extends Node:
	var display: Framebuffer
	var session: Session
	var handed_off := false
	func _exit_tree() -> void:
		assert(not display.is_inside_tree())
		handed_off=Retire.retire(session)
		if handed_off: session=null


func _initialize() -> void:
	_batch_contract()
	var host := GeneratedHost.new()
	var source := Capture.new()
	var captured := source.capture(host,{},11)
	assert(captured.ok)
	var packet = captured.packet
	var draw := {"op":"texture","texture":"img_0123456789abcdef","texture_id":1,
		"revision":"9","rect":[1,2,8,12],"src":[-0.2,0.25,1.3,0.5],"quad":null,
		"rotation_degrees":0.0,"clip":[1.1,2.2,6.5,7.6],"opacity":0.5,
		"ignore_source_alpha":false,"sampling":"nearest","blend":"source_over"}
	var plan := {"schema":"urgal.render.affine.v1","frame_index":11,"logical_width":32,
		"logical_height":24,"sequence":"5","stream":"6","commands":[{"op":"clear","color":[0,0,0,1]},draw]}
	var parsed = JSON.parse_string(JSON.stringify(plan))
	var result := Plan.compile(parsed,packet,11)
	assert(result.ok and result.size == Vector2i(32,24) and result.draws.size() == 1)
	var compiled: Dictionary = result.draws[0]
	assert(compiled.scissor == Rect2i(1,2,7,8))
	var constants: PackedFloat32Array = compiled.constants.to_float32_array()
	assert(constants.size() == 20 and constants[0] == 32.0 and constants[1] == 24.0)
	assert(constants[4] == 1.0 and constants[5] == 2.0 and constants[8] == 9.0 and constants[9] == 14.0)
	assert(constants[12] == 0.0 and constants[13] == 0.25 and constants[14] == 1.0 and constants[15] == 0.75)
	assert(constants[16] == 0.5 and constants[17] == 0.0)
	for mode: String in Plan.BLENDS:
		draw.blend = mode
		var candidate := Plan.compile(plan,packet,11)
		assert(candidate.ok)
		var p: PackedFloat32Array = candidate.draws[0].constants.to_float32_array()
		assert(p[16] == (1.0 if mode == "constant_interpolation" else 0.5))
	draw.blend = "bad_native_selector"
	assert(not Plan.compile(plan,packet,11).ok)
	draw.blend = "replace"
	draw.texture = "img_9999999999999999"
	assert(not Plan.compile(plan,packet,11).ok)
	draw.texture = "img_0123456789abcdef"
	assert(not Plan.compile(plan,packet,12).ok)
	draw.clip = [40,1,2,3]
	assert(Plan.compile(plan,packet,11).draws.is_empty())
	# Rust's native clip components and endpoint addition are f32. The
	# two valid values below have an exact f32 sum of 2, while adding their
	# parsed JSON values in GDScript's f64 would add a whole scissor column.
	draw.clip = [0.30000004172325134,0.30000004172325134,1.7000000476837158,1.7000000476837158]
	var boundary := Plan.compile(JSON.parse_string(JSON.stringify(plan)),packet,11)
	assert(boundary.ok and boundary.draws.size()==1)
	assert(boundary.draws[0].scissor == Rect2i(0,0,2,2),str(boundary.draws[0].scissor))
	draw.clip = null
	draw.quad = [[2.0,2.0],[3.0,20.0],[18.0,18.0],[20.0,1.0]]
	var affine := Plan.compile(plan,packet,11)
	assert(affine.ok)
	var q: PackedFloat32Array = affine.draws[0].constants.to_float32_array()
	assert(q[4] == 2.0 and q[7] == 20.0 and q[8] == 18.0 and q[10] == 20.0)
	draw.rotation_degrees = NAN
	assert(not Plan.compile(plan,packet,11).ok)
	draw.rotation_degrees = 0.0
	plan.commands.push_front({"op":"clear","color":[1,0,0,1]})
	assert(not Plan.compile(plan,packet,11).ok)
	assert(Renderer.new() != null)
	await process_frame
	# Actual shared owner close with no device/texture admission. This
	# doesn't claim GPU output; it verifies synchronous-engine destruction
	# hands an asynchronous, exact session to a live scene owner.
	var display := Framebuffer.new()
	root.add_child(display)
	var resident = Session.new(display,func(): return Renderer.new(),source.source())
	var witness: WeakRef = weakref(resident)
	assert(Retire.retire(resident,self))
	resident = null
	display.queue_free()
	var limit := Time.get_ticks_msec()+4000
	while witness.get_ref() != null and Time.get_ticks_msec() < limit:
		await process_frame
	assert(witness.get_ref() == null)
	assert(not root.has_node("UrgalResidentRetirement"))
	var parent := ParentRetiring.new()
	root.add_child(parent)
	parent.display=Framebuffer.new()
	parent.add_child(parent.display)
	parent.session=Session.new(parent.display,func(): return Renderer.new(),source.source())
	var removed_owner: WeakRef=weakref(parent.session)
	root.remove_child(parent)
	assert(parent.handed_off)
	parent.free()
	limit=Time.get_ticks_msec()+4000
	while (removed_owner.get_ref()!=null or root.has_node("UrgalResidentRetirement")) and Time.get_ticks_msec()<limit:
		await process_frame
	assert(removed_owner.get_ref()==null and not root.has_node("UrgalResidentRetirement"))
	print("AFFINE_PLAN_CONTRACT=PASS RETIREMENT_ACK=PASS PARENT_EXIT_ACK=PASS")
	quit()
