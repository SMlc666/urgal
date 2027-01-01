extends SceneTree
const NativePerspectiveProfile := preload("res://tests/ethornell/native_perspective_profile.gd")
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


class GeneratedMaskHost extends GeneratedHost:
	func get_render_ir_texture_count() -> int: return 3
	func get_render_ir_texture_key(index: int) -> String:
		return ["img_0123456789abcdef","img_aaaaaaaaaaaaaaaa","img_bbbbbbbbbbbbbbbb"][index]
	func get_render_ir_texture_hash(index: int) -> String: return get_render_ir_texture_key(index).substr(4)
	func get_render_ir_texture_width(index: int) -> int: return 256 if index==2 else 2
	func get_render_ir_texture_height(index: int) -> int: return 1 if index==2 else 2
	func get_render_ir_texture_rgba8(index: int) -> PackedByteArray:
		if index==0: return super.get_render_ir_texture_rgba8(index)
		if index==1: return PackedByteArray([0,0,0,255,86,0,0,255,128,0,0,255,255,0,0,255])
		var coeff := PackedByteArray()
		coeff.resize(1024)
		for i in range(3,1024,4): coeff[i]=255
		return coeff



class GeneratedSpriteMaskFilterHost extends GeneratedMaskHost:
	var malformed: String=""
	func get_render_ir_texture_count()->int:return 4
	func get_render_ir_texture_key(index:int)->String:
		return "img_ffffffffffffffff" if index==3 else super.get_render_ir_texture_key(index)
	func get_render_ir_texture_width(index:int)->int:
		return 2 if index==3 else super.get_render_ir_texture_width(index)
	func get_render_ir_texture_height(index:int)->int:
		return 3 if index==3 else super.get_render_ir_texture_height(index)
	func get_render_ir_texture_rgba8(index:int)->PackedByteArray:
		if index!=3:return super.get_render_ir_texture_rgba8(index)
		var table:=Marshalls.base64_to_raw("AAEAAQE47wABA38AAAAAAAIFgQAZBPCA")
		if malformed=="order":table.encode_u32(8,256)
		if malformed=="kind":table.encode_u32(0,6<<8)
		return table


class GeneratedPerspectiveHost extends GeneratedMaskHost:
	var malformed: String=""
	var deformed:=false
	var dual:=false
	var filtered:=false
	func get_render_ir_texture_count()->int:return 6 if filtered else (5 if dual else (4 if deformed else 3))
	func get_render_ir_texture_key(index:int)->String:
		return "img_ffffffffffffffff" if index==5 else ("img_eeeeeeeeeeeeeeee" if index==4 else ("img_dddddddddddddddd" if index==3 else super.get_render_ir_texture_key(index)))
	func get_render_ir_texture_width(index:int)->int:return [2,8,4096,1,2,2][index]
	func get_render_ir_texture_height(index:int)->int:return [2,3,1,2,2,16][index]
	func get_render_ir_texture_rgba8(index:int)->PackedByteArray:
		if index==5:
			var table:=PackedByteArray();table.resize(128)
			for slot in 16:
				table.encode_u32(slot*8,slot|((slot%5+1)<<8)|((slot*4369)<<16))
				table.encode_u32(slot*8+4,0xa5ef17+slot)
			if malformed=="filter_order":table.encode_u32(8,256)
			if malformed=="filter_kind":table.encode_u32(0,6<<8)
			if malformed=="filter_slot":table.encode_u32(0,(1<<8)|16)
			if malformed in ["plain_black_initial","plain_black_zero"]:
				table.encode_u32(0,(3<<8)|((127 if malformed=="plain_black_initial" else 0)<<16))
				table.encode_u32(4,0)
			return table
		if index==4:return PackedByteArray([7,80,11,255,9,200,50,255,40,10,220,255,8,60,2,255])
		if index==3:
			var table:=PackedByteArray();table.resize(8)
			table.encode_s32(0,-32768)
			table.encode_s32(4,9000*65536 if malformed=="deform_offset" else -65536)
			return table
		if index==0:return super.get_render_ir_texture_rgba8(index)
		if index==2:
			var table:=NativePerspectiveProfile.load_texture()
			assert(table.size()==16384)
			if malformed=="profile":table[0]=1
			return table
		var bytes:=PackedByteArray();bytes.resize(96)
		if malformed=="degenerate":
			for row in 2:
				bytes.encode_s32((row+1)*32,2147483647)
				bytes.encode_s32((row+1)*32+4,-2147483648)
			return bytes
		bytes.encode_float(4,1.0)
		for row in 2:
			var at:=(row+1)*32
			bytes.encode_s32(at,-1)
			bytes.encode_s32(at+4,2)
			bytes.encode_float(at+8,1.0)
			bytes.encode_float(at+16,float(row))
			bytes.encode_float(at+24,0.5 if row==1 else 1.0)
		if malformed=="w":bytes.encode_float(40,0.0)
		if malformed=="step":bytes.encode_u32(4,0x7f800000)
		if malformed=="empty":bytes.encode_s32(32,2147483647);bytes.encode_s32(36,-2147483648)
		if malformed=="bounds":bytes.encode_s32(32,-9000)
		return bytes


class GeneratedDisplacementHost extends GeneratedMaskHost:
	func get_render_ir_texture_width(_index:int)->int: return 2
	func get_render_ir_texture_height(_index:int)->int: return 2
	func get_render_ir_texture_rgba8(index:int)->PackedByteArray:
		if index==2:return PackedByteArray([255,255,1,0,16,0,240,255,0,128,255,127,0,0,0,0])
		return super.get_render_ir_texture_rgba8(index)


class GeneratedPrefixMapHost extends GeneratedMaskHost:
	var mismatched:=false
	func get_render_ir_texture_width(index:int)->int:return 2 if index==0 else (4 if index==2 and mismatched else 3)
	func get_render_ir_texture_height(index:int)->int:return 2 if index==0 else 3
	func get_render_ir_texture_rgba8(index:int)->PackedByteArray:
		if index==0:return super.get_render_ir_texture_rgba8(index)
		var bytes:=PackedByteArray()
		bytes.resize(4*get_render_ir_texture_width(index)*get_render_ir_texture_height(index))
		for i in range(0,bytes.size(),4):
			bytes.encode_s16(i,(-32 if index==1 else 32767)+i)
			bytes.encode_s16(i+2,32-i)
		return bytes


class GeneratedVectorHost extends GeneratedHost:
	func get_render_ir_texture_count() -> int: return 3
	func get_render_ir_texture_key(index:int)->String:
		return ["img_0123456789abcdef","img_aaaaaaaaaaaaaaaa","img_bbbbbbbbbbbbbbbb"][index]
	func get_render_ir_texture_hash(index:int)->String: return get_render_ir_texture_key(index).substr(4)
	func get_render_ir_texture_width(index:int)->int: return [2,8,4][index]
	func get_render_ir_texture_height(index:int)->int: return 2 if index==0 else 1
	func get_render_ir_texture_rgba8(index:int)->PackedByteArray:
		if index==0:return super.get_render_ir_texture_rgba8(index)
		var data:=PackedByteArray()
		data.resize(32 if index==1 else 16)
		return data


class GeneratedDeformHost extends GeneratedHost:
	var invalid_offset:=false
	func get_render_ir_texture_count() -> int: return 2
	func get_render_ir_texture_key(index: int) -> String:
		return ["img_0123456789abcdef","img_cccccccccccccccc"][index]
	func get_render_ir_texture_hash(index: int) -> String: return get_render_ir_texture_key(index).substr(4)
	func get_render_ir_texture_width(index: int) -> int: return 1 if index==1 else 2
	func get_render_ir_texture_rgba8(index: int) -> PackedByteArray:
		if index==0:return super.get_render_ir_texture_rgba8(index)
		var coefficients:=PackedByteArray()
		coefficients.resize(8)
		coefficients.encode_s32(0,2147483647 if invalid_offset else -65536)
		coefficients.encode_s32(4,16384)
		return coefficients


class GeneratedDualHost extends GeneratedDeformHost:
	func get_render_ir_texture_count() -> int: return 3
	func get_render_ir_texture_key(index: int) -> String:
		return ["img_0123456789abcdef","img_cccccccccccccccc","img_dddddddddddddddd"][index]
	func get_render_ir_texture_width(index: int) -> int: return 1 if index==1 else 2
	func get_render_ir_texture_rgba8(index: int) -> PackedByteArray:
		if index==2:return PackedByteArray([12,34,56,78,90,87,65,43,21,34,45,56,67,78,89,99])
		return super.get_render_ir_texture_rgba8(index)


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


func _profile_source_contract() -> void:
	var profile_source:=FileAccess.get_file_as_string(NativePerspectiveProfile.PATH)
	assert(NativePerspectiveProfile.parse_source(profile_source).size()==8192)
	assert(NativePerspectiveProfile.parse_source(profile_source.replace("\r\n","\n").replace("\n","\r\n"))==NativePerspectiveProfile.parse_source(profile_source))
	assert(NativePerspectiveProfile.parse_source(profile_source.replace("0xffe,", "")).is_empty())
	assert(NativePerspectiveProfile.parse_source(profile_source.replace("0xffe,", "0xggg,")).is_empty())
	assert(NativePerspectiveProfile.parse_source(profile_source.replace("0xffe,", "0x1ffe,")).is_empty())
	assert(NativePerspectiveProfile.parse_source(profile_source.replace("0xffe,", "0xfff,")).is_empty())
	assert(NativePerspectiveProfile.parse_source(profile_source+"0xabc,").is_empty())


func _initialize() -> void:
	_profile_source_contract()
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
	# A current gradient is an ordered destination operation, not an
	# uploaded screen texture. Its only inputs are the named profile,
	# integer radius and strict edge mode; following draws remain ordered.
	var gradient:Dictionary={"op":"native_rgbx_prefix_gradient","profile":"bgi16562_rgbx_horizontal","radius":7,"clamp_edges":true}
	var effect_plan:=plan.duplicate(true)
	effect_plan.commands.append(gradient)
	effect_plan.commands.append(draw.duplicate(true))
	var effect_result:=Plan.compile(JSON.parse_string(JSON.stringify(effect_plan)),packet,11)
	assert(effect_result.ok and effect_result.draws.size()==3)
	assert(effect_result.draws[0].blend=="source_over" and effect_result.draws[1].blend=="native_rgbx_prefix_gradient" \
		and effect_result.draws[2].blend=="source_over")
	assert(effect_result.draws[1].constants.to_int32_array()==PackedInt32Array([32,24,7,1]))
	for malformed in [{"radius":0},{"radius":257},{"radius":1.5},{"clamp_edges":1},{"profile":"unknown"},{"texture":"img_0123456789abcdef"},{"target":1}]:
		var rejected:=effect_plan.duplicate(true)
		rejected.commands[2].merge(malformed,true)
		assert(not Plan.compile(rejected,packet,11).ok)
	var no_clear:=effect_plan.duplicate(true)
	no_clear.commands.remove_at(0)
	assert(not Plan.compile(no_clear,packet,11).ok)
	assert(not Plan.compile(effect_plan,packet,12).ok)
	print("NATIVE_CURRENT_PREFIX_GRADIENT_PLAN=PASS ORDERED_TYPED_OPERATION EXACT_PROFILE_NEGATIVES")
	var prefix_affine_op:Dictionary={"op":"native_rgbx_prefix_affine","profile":"bgi16562_rgbx_partition_invariant_fixed16",
		"start":[-65536,0],"step_x":[65536,0],"step_y":[0,65536],"filter":"bilinear_q4"}
	var affine_plan:=effect_plan.duplicate(true)
	affine_plan.commands.insert(3,prefix_affine_op)
	assert(Session._json_tree(affine_plan,false))
	var affine_result:=Plan.compile(JSON.parse_string(JSON.stringify(affine_plan)),packet,11)
	assert(affine_result.ok and affine_result.draws.size()==4)
	assert(affine_result.draws[1].blend=="native_rgbx_prefix_gradient" and affine_result.draws[2].blend=="native_rgbx_prefix_affine")
	assert(affine_result.draws[2].constants.to_int32_array()==PackedInt32Array([0,0,32,24,0,0,0,0,
		256,1,0,130,-65536,0,1,0,65536,0,0,65536,32,24,1,19]))
	for malformed in [{"profile":"unknown"},{"filter":"linear"},{"start":[0,0.5]},{"step_x":[2147483647,0]},
		{"step_y":[0,-2147483648]},{"start":[2147483647,0]},{"target":1},{"texture":"img_0123456789abcdef"}]:
		var rejected:=affine_plan.duplicate(true)
		rejected.commands[3].merge(malformed,true)
		assert(not Plan.compile(rejected,packet,11).ok)
	print("NATIVE_CURRENT_PREFIX_AFFINE_PLAN=PASS SHARED_FIXED16_BOUNDS EXACT_PROFILE_ORDER_NEGATIVES")

	var prefix_map:Dictionary={"op":"native_rgbx_prefix_displacement","profile":"bgi16562_rgbx_displacement",
		"level":128,"bilinear":true,"map":{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2","format":4},
		"second":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3","format":4}}
	var map_plan:=plan.duplicate(true)
	map_plan["logical_width"]=2;map_plan["logical_height"]=2;map_plan["commands"]=[plan.commands[0],prefix_map]
	var map_host:=GeneratedPrefixMapHost.new()
	var current_packet:=Capture.new().capture(map_host,{},11)
	assert(current_packet.ok and Session._json_tree(map_plan,false))
	var current_map:=Plan.compile(JSON.parse_string(JSON.stringify(map_plan)),current_packet.packet,11)
	assert(current_map.ok and current_map.draws.size()==1)
	assert(current_map.draws[0].constants.to_int32_array()==PackedInt32Array([0,0,2,2,0,0,0,0,0,1,0,262,128,1,1,0,0,0,0,0,0,0,0,19]))
	assert(current_map.draws[0].map_key=="img_aaaaaaaaaaaaaaaa" and current_map.draws[0].second_key=="img_bbbbbbbbbbbbbbbb")
	for invalid in [{"level":0},{"level":256},{"level":1.5},{"bilinear":1},{"profile":"unknown"},{"target":1},
		{"map":{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2","format":2}},
		{"map":{"texture":"img_ffffffffffffffff","texture_id":2,"revision":"2","format":4}},
		{"second":{"texture":"img_0123456789abcdef","texture_id":1,"revision":"1","format":4}}]:
		var rejected:=map_plan.duplicate(true)
		rejected.commands[1].merge(invalid,true)
		assert(not Plan.compile(rejected,current_packet.packet,11).ok)
	map_host.mismatched=true
	var mismatch_packet:=Capture.new().capture(map_host,{},11)
	assert(mismatch_packet.ok and not Plan.compile(map_plan,mismatch_packet.packet,11).ok)
	var endpoint:=map_plan.duplicate(true)
	endpoint.commands[1]["level"]=256;endpoint.commands[1]["second"]=null
	var endpoint_result:=Plan.compile(endpoint,current_packet.packet,11)
	assert(endpoint_result.ok and endpoint_result.draws[0].map_key==endpoint_result.draws[0].second_key)
	assert(not Plan.compile(endpoint,packet,11).ok)
	var too_large:=endpoint.duplicate(true);too_large["logical_width"]=4
	assert(not Plan.compile(too_large,current_packet.packet,11).ok)
	print("NATIVE_CURRENT_PREFIX_DISPLACEMENT_PLAN=PASS RAW_LARGER_MAPS ENDPOINTS DUAL_EXTENT_PROFILE_NEGATIVES")

	var current_prefix_ripple_op:Dictionary={"op":"native_rgbx_prefix_ripple","profile":"bgi16562_rgbx_ripple","wave_count":4,"clip_xy":true,
		"filter":"bilinear_q4","map":{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2"},
		"waves":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3"}}
	var current_prefix_ripple_plan:=map_plan.duplicate(true);current_prefix_ripple_plan.commands[1]=current_prefix_ripple_op
	var current_prefix_ripple_packet:=Capture.new().capture(GeneratedVectorHost.new(),{},11)
	assert(current_prefix_ripple_packet.ok and Session._json_tree(current_prefix_ripple_plan,false))
	var current_prefix_ripple_result:=Plan.compile(JSON.parse_string(JSON.stringify(current_prefix_ripple_plan)),current_prefix_ripple_packet.packet,11)
	assert(current_prefix_ripple_result.ok and current_prefix_ripple_result.draws.size()==1)
	assert(current_prefix_ripple_result.draws[0].constants.to_int32_array()==PackedInt32Array([0,0,2,2,0,0,0,0,0,1,0,130,1,4,1,0,0,0,2,2,2,2,0,20]))
	assert(current_prefix_ripple_result.draws[0].map_key=="img_aaaaaaaaaaaaaaaa" and current_prefix_ripple_result.draws[0].second_key=="img_bbbbbbbbbbbbbbbb")
	for bad in [{"clip_xy":1},{"filter":"linear"},{"profile":"unknown"},{"wave_count":0},{"wave_count":65537},{"wave_count":3},{"target":1},
		{"waves":current_prefix_ripple_op.map},{"map":{"texture":"img_ffffffffffffffff","texture_id":2,"revision":"2"}},
		{"waves":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3","format":4}}]:
		var rejected:=current_prefix_ripple_plan.duplicate(true);rejected.commands[1].merge(bad,true)
		assert(not Plan.compile(rejected,current_prefix_ripple_packet.packet,11).ok)
	assert(not Plan.compile(current_prefix_ripple_plan,current_packet.packet,11).ok)
	print("NATIVE_CURRENT_PREFIX_RIPPLE_PLAN=PASS OWNED_VECTOR_WAVE_ALLOCATION EXACT_PROFILE_NEGATIVES")

	var feedback_plan:=plan.duplicate(true)
	var owner:int=-1862270976
	feedback_plan["feedback_owners"]=[{"owner":owner,"epoch":"9"},{"owner":owner+1,"epoch":"11"}]
	feedback_plan["scene_sequence"]="5";feedback_plan["retained_scene"]=false
	feedback_plan.commands.append({"op":"native_rgbx_prefix_feedback","profile":"bgi16562_rgbx_feedback","owner":owner,"epoch":"9","alpha":0})
	feedback_plan.commands.append(draw.duplicate(true))
	assert(Session._json_tree(feedback_plan,false))
	var compiled_feedback:=Plan.compile(JSON.parse_string(JSON.stringify(feedback_plan)),packet,11)
	assert(compiled_feedback.ok and compiled_feedback.draws.size()==3 and compiled_feedback.feedback_owners.size()==2)
	assert(compiled_feedback.draws[1].feedback_owner==owner and compiled_feedback.draws[1].feedback_epoch=="9")
	assert(compiled_feedback.draws[1].constants.to_int32_array()==PackedInt32Array([0,0,32,24,0,0,0,0,0,1,0,0,0,0,0,0,0,0,0,0,0,0,0,21]))
	for malformed:Dictionary in [{"owner":owner+2},{"epoch":"8"},{"epoch":9},{"alpha":-1},{"alpha":257},{"alpha":0.5},{"profile":"unknown"},{"texture":"img_0123456789abcdef"}]:
		var rejected:=feedback_plan.duplicate(true)
		rejected.commands[2].merge(malformed,true)
		assert(not Plan.compile(rejected,packet,11).ok)
	for bad_roster:Variant in [null,{},[],[{"owner":owner,"epoch":"9"},{"owner":owner,"epoch":"11"}],[{"owner":owner,"epoch":"0"}],[{"owner":owner,"epoch":"9","extra":true}]]:
		var rejected:=feedback_plan.duplicate(true)
		rejected["feedback_owners"]=bad_roster
		assert(not Plan.compile(rejected,packet,11).ok)
	var repeated:=feedback_plan.duplicate(true);repeated.commands.append(repeated.commands[2].duplicate(true))
	assert(not Plan.compile(repeated,packet,11).ok)
	var retained:=feedback_plan.duplicate(true)
	retained["retained_scene"]=true;retained["forced"]=true;retained["scene_sequence"]="4"
	assert(Plan.compile(retained,packet,11).ok and Plan.compile(retained,packet,11).retained_scene)
	retained["scene_sequence"]="5";assert(not Plan.compile(retained,packet,11).ok)
	retained["scene_sequence"]="4";retained["forced"]=false;assert(not Plan.compile(retained,packet,11).ok)
	feedback_plan["scene_sequence"]="4";assert(not Plan.compile(feedback_plan,packet,11).ok)
	print("NATIVE_CURRENT_PREFIX_FEEDBACK_PLAN=PASS EXACT_ROSTER_EPOCH_RETAINED_SEQUENCE_NEGATIVES")
	# The explicit callback gets its own immutable source receipt and cannot
	# replace the previously bound ordinary host or its prior packet.
	var other_host:=GeneratedHost.new()
	assert(not source.capture(other_host,{},11).ok)
	var work_packet:=source.capture_bitmap_work(other_host,11)
	assert(work_packet.ok and work_packet.packet.belongs_to(source.source()))
	var next_ordinary:=source.capture(host,{},11)
	assert(next_ordinary.ok and next_ordinary.packet.sequence()>work_packet.packet.sequence())
	assert(work_packet.packet.sequence()>packet.sequence())
	print("NATIVE_SCRIPT_BITMAP_PACKET=PASS EXPLICIT_SOURCE_SAME_STREAM ORDINARY_HOST_NOT_REPLACED")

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
		if mode in ["legacy_rgb_alpha7","legacy_rgbx_arithmetic","legacy_rgbx_copy_interpolation","legacy_rgbx_fade","legacy_rgbx_mask_channel","legacy_rgbx_transition","legacy_rgbx_masked","legacy_rgbx_sprite_mask","legacy_rgbx_binary_argb_gate"]: continue # Proven integer path is tested separately below.
		draw.blend = mode
		var candidate := Plan.compile(plan,packet,11)
		assert(candidate.ok)
		var p: PackedFloat32Array = candidate.draws[0].constants.to_float32_array()
		assert(p[16] == (1.0 if mode == "constant_interpolation" else 0.5))
	# Integer source/destination crop, opacity, native selector and owner
	# must be explicit. A float-affine or arbitrary mode cannot impersonate it.
	var legacy := draw.duplicate(true)
	legacy.blend = "legacy_rgb_alpha7"
	legacy.native_blend = 1
	legacy.native_bitmap_format = 2
	legacy.native_bitmap_parameter = 229
	legacy.rasterized_text = false
	legacy.rect = [-1,2,2,2]
	legacy.src = [0,0,1,1]
	legacy.clip = [0,2,1,2]
	legacy.opacity = 27.0/256.0
	var legacy_plan := plan.duplicate(true)
	legacy_plan.commands[1] = legacy
	var exact := Plan.compile(legacy_plan,packet,11)
	assert(exact.ok and exact.draws.size()==1 and exact.draws[0].scissor==Rect2i(0,2,1,2))
	assert(exact.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,0,0,27,2,0,0,0,0,0,0,0,0,0,0,0,0,0,0]))
	for invalid: Array in [["native_blend",2],["rasterized_text",true],["opacity",0.1],["native_bitmap_parameter",0],
			["ignore_source_alpha",true],["rotation_degrees",1.0],["rect",[-1,2,3,2]],
			["clip",[0.5,2,1,2]],["src",[0.1,0,1,1]]]:
		var mutated := legacy.duplicate(true)
		mutated[invalid[0]] = invalid[1]
		legacy_plan.commands[1] = mutated
		assert(not Plan.compile(legacy_plan,packet,11).ok,"Unsupported legacy bitmap field: "+str(invalid[0]))
	var xrgb := legacy.duplicate(true)
	xrgb.native_bitmap_format = 1
	xrgb.ignore_source_alpha = true
	xrgb.native_blend = 0x20
	legacy_plan.commands[1] = xrgb
	var rgb_result := Plan.compile(legacy_plan,packet,11)
	assert(rgb_result.ok and rgb_result.draws[0].constants.to_int32_array()[9]==1)
	xrgb.native_blend = 0
	legacy_plan.commands[1] = xrgb
	var zero_mode := Plan.compile(legacy_plan,packet,11)
	assert(zero_mode.ok and zero_mode.draws[0].constants.to_int32_array()[8]==256)
	for raw: int in [2,3,4,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27]:
		for sf: int in [1,2]:
			for param: int in [0,1,27,128,255,256]:
				var arithmetic := legacy.duplicate(true)
				arithmetic.blend = "legacy_rgbx_arithmetic"
				arithmetic.native_blend = raw
				arithmetic.native_bitmap_parameter = param
				arithmetic.native_bitmap_format = sf
				arithmetic.ignore_source_alpha = sf==1
				arithmetic.opacity = float(256-param)/256.0
				legacy_plan.commands[1] = arithmetic
				var converted := Plan.compile(legacy_plan,packet,11)
				assert(converted.ok and converted.draws.size()==1)
				assert(converted.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,0,0,param,sf,0,raw+2,0,0,0,0,0,0,0,0,0,0,0,0]))
				arithmetic.native_blend = 0xc1 # wrong typed domain (fade is separate)
				assert(not Plan.compile(legacy_plan,packet,11).ok)
	# Copy ignores p, including 256, while F0 p256 is an exact no-op.
	# Positive F0 interpolates raw channels regardless of source alpha.
	for raw: int in [0x80,0xf0]:
		for sf: int in [1,2]:
			for param: int in [0,1,27,128,255,256]:
				var copy_interpolation := legacy.duplicate(true)
				copy_interpolation.blend = "legacy_rgbx_copy_interpolation"
				copy_interpolation.native_blend = raw
				copy_interpolation.native_bitmap_parameter = param
				copy_interpolation.native_bitmap_format = sf
				copy_interpolation.ignore_source_alpha = sf==1
				copy_interpolation.opacity = float(256-param)/256.0
				legacy_plan.commands[1]=copy_interpolation
				var converted:=Plan.compile(legacy_plan,packet,11)
				assert(converted.ok and converted.draws.size()==(0 if raw==0xf0 and param==256 else 1))
				if not converted.draws.is_empty():
					assert(converted.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,0,0,param,sf,0,raw+2,0,0,0,0,0,0,0,0,0,0,0,0]))
				copy_interpolation.native_blend=0xc0
				assert(not Plan.compile(legacy_plan,packet,11).ok)
	for raw: int in [5,0xc0,0xc1]:
		for sf: int in [1,2]:
			for param: int in [0,1,27,128,255,256]:
				var fade := legacy.duplicate(true)
				fade.blend = "legacy_rgbx_fade"
				fade.native_blend=raw
				fade.native_bitmap_parameter=param
				fade.native_bitmap_format=sf
				fade.ignore_source_alpha=sf==1
				fade.opacity=float(256-param)/256.0
				legacy_plan.commands[1]=fade
				var converted:=Plan.compile(legacy_plan,packet,11)
				assert(converted.ok and converted.draws.size()==(0 if raw==0xc1 and sf==2 else 1))
				if not converted.draws.is_empty():
					assert(converted.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,0,0,param,sf,0,raw+2,0,0,0,0,0,0,0,0,0,0,0,0]))
				fade.native_blend=0xf0
				assert(not Plan.compile(legacy_plan,packet,11).ok)
	for raw: int in [0x40,0x41,0xff]:
		for sf: int in [1,2]:
			for param: int in [0,1,2,3,4,27,128,255,256]:
				var mask_channel := legacy.duplicate(true)
				mask_channel.blend="legacy_rgbx_mask_channel"
				mask_channel.native_blend=raw
				mask_channel.native_bitmap_parameter=param
				mask_channel.native_bitmap_format=sf
				mask_channel.ignore_source_alpha=sf==1
				mask_channel.opacity=float(256-param)/256.0
				legacy_plan.commands[1]=mask_channel
				var converted:=Plan.compile(legacy_plan,packet,11)
				if raw==0xff and sf==1 and param==3:
					assert(not converted.ok)
				else:
					assert(converted.ok and converted.draws.size()==1)
					assert(converted.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,0,0,param,sf,0,raw+2,0,0,0,0,0,0,0,0,0,0,0,0]))
				mask_channel.native_blend=0xc1
				assert(not Plan.compile(legacy_plan,packet,11).ok)
	var sampled:=legacy.duplicate(true)
	sampled.blend="legacy_rgbx_arithmetic"
	sampled.native_blend=4
	sampled.native_bitmap_parameter=128
	sampled.opacity=0.5
	sampled.sampling="nearest"
	sampled.rect=[-1,2,3,2] # inclusive width=(2-1)*2+1
	sampled.clip=[0,2,2,2]
	sampled.native_rgbx_fixed16_sample={"kind":"affine_fixed16","destination":[0,2,2,2],"start":[32768,0],"step_x":[32768,0],"step_y":[0,65536],"filter":"nearest","source_format":2,"direct_alpha":false}
	legacy_plan.commands[1]=sampled
	var sample_result:=Plan.compile(legacy_plan,packet,11)
	assert(sample_result.ok and sample_result.draws.size()==1)
	assert(sample_result.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,2,2,0,0,0,0,128,2,0,6,32768,0,2,0,32768,0,0,65536,2,2,0,1]))
	for invalid: Array in [["rect",[-1,2,2,2]],["sampling","linear"],["native_bitmap_format",1],["ignore_source_alpha",true],
			["native_rgbx_fixed16_sample",{"kind":"affine_fixed16","destination":[0,2,2,2],"start":[2147483647,0],"step_x":[32768,0],"step_y":[0,65536],"filter":"nearest","source_format":2,"direct_alpha":false}],
			["native_rgbx_fixed16_sample",{"kind":"affine_fixed16","destination":[0,2,2,2],"start":[32768,0],"step_x":[0.25,0],"step_y":[0,65536],"filter":"nearest","source_format":2,"direct_alpha":false}],
			["native_rgbx_fixed16_sample",{"kind":"unproved","destination":[0,2,2,2],"start":[32768,0],"step_x":[32768,0],"step_y":[0,65536],"filter":"nearest","source_format":2,"direct_alpha":false}],
			["native_rgbx_secondary",{"texture":legacy.texture}],["rotation_degrees",1],["blend","source_over"]]:
		var bad:=sampled.duplicate(true)
		bad[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=bad
		assert(not Plan.compile(legacy_plan,packet,11).ok,"Unproved native nearest source: "+str(invalid[0]))
	var bilinear:=sampled.duplicate(true)
	bilinear.rect=[-1,2,3,5]
	bilinear.clip=[0,3,2,2]
	bilinear.native_rgbx_fixed16_sample={"kind":"affine_fixed16","destination":[0,3,2,2],"start":[32768,16384],"step_x":[32768,0],"step_y":[0,16384],"filter":"bilinear_q4","source_format":2,"direct_alpha":false}
	legacy_plan.commands[1]=bilinear
	var both_axes:=Plan.compile(legacy_plan,packet,11)
	assert(both_axes.ok and both_axes.draws.size()==1 and both_axes.draws[0].constants.to_int32_array()==PackedInt32Array([0,3,2,2,0,0,0,0,128,2,0,6,32768,16384,2,0,32768,0,0,16384,2,2,1,1]))
	var deform_host:=GeneratedDeformHost.new()
	var deform_capture:=Capture.new().capture(deform_host,{},11)
	assert(deform_capture.ok)
	var deformed:=bilinear.duplicate(true)
	deformed.native_rgbx_fixed16_sample.row_deform={"texture":"img_cccccccccccccccc","texture_id":2,"revision":"9","virtual_extent":[4,2]}
	legacy_plan.commands[1]=deformed
	var deform_result:=Plan.compile(legacy_plan,deform_capture.packet,11)
	assert(deform_result.ok and deform_result.draws.size()==1)
	assert(deform_result.draws[0].coefficient=="img_cccccccccccccccc")
	assert(deform_result.draws[0].constants.to_int32_array()==PackedInt32Array([0,3,2,2,0,0,2,2,128,2,0,6,32768,16384,2,0,32768,0,0,16384,4,2,1,2]))
	for invalid: Array in [["texture",sampled.texture],["texture","img_9999999999999999"],["virtual_extent",[1,2]],
			["virtual_extent",[4,3]],["virtual_extent",[8193,2]],["virtual_extent",[2.5,2]],["texture_id",0],["revision","0"]]:
		var bad:=deformed.duplicate(true)
		bad.native_rgbx_fixed16_sample.row_deform[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=bad
		assert(not Plan.compile(legacy_plan,deform_capture.packet,11).ok,"Unproved native row source: "+str(invalid[0]))
	deform_host.invalid_offset=true
	var invalid_capture:=Capture.new().capture(deform_host,{},11)
	assert(invalid_capture.ok)
	legacy_plan.commands[1]=deformed
	assert(not Plan.compile(legacy_plan,invalid_capture.packet,11).ok,"Unsafe signed row offset")
	print("NATIVE_ROW_DEFORM_PLAN=PASS RAW_AND_VIRTUAL_BOUNDS SIGNED_TABLE EXACT_NEGATIVES")
	var dual_capture:=Capture.new().capture(GeneratedDualHost.new(),{},11)
	assert(dual_capture.ok)
	var dual_source:=bilinear.duplicate(true)
	dual_source.native_rgbx_fixed16_sample.source_format=1
	dual_source.native_rgbx_fixed16_sample.source_mix={"texture":"img_dddddddddddddddd","texture_id":3,"revision":"9","mix":27}
	legacy_plan.commands[1]=dual_source
	var dual_result:=Plan.compile(legacy_plan,dual_capture.packet,11)
	assert(dual_result.ok and dual_result.draws.size()==1)
	assert(dual_result.draws[0].secondary=="img_dddddddddddddddd")
	assert(dual_result.draws[0].constants.to_int32_array()==PackedInt32Array([0,3,2,2,0,0,0,0,128,2,27,6,32768,16384,1,0,32768,0,0,16384,2,2,1,3]))
	var mixed_row:=dual_source.duplicate(true)
	mixed_row.native_rgbx_fixed16_sample.row_deform=deformed.native_rgbx_fixed16_sample.row_deform
	legacy_plan.commands[1]=mixed_row
	var combined_result:=Plan.compile(legacy_plan,dual_capture.packet,11)
	assert(combined_result.ok and combined_result.draws.size()==1)
	assert(combined_result.draws[0].coefficient=="img_cccccccccccccccc")
	assert(combined_result.draws[0].constants.to_int32_array()==PackedInt32Array([0,3,2,2,0,0,2,2,128,2,27,6,32768,16384,1,0,32768,0,0,16384,4,2,1,4]))
	for invalid: Array in [["texture","img_cccccccccccccccc"],["texture","img_9999999999999999"],["mix",-1],["mix",257],["mix",2.5],["revision","0"]]:
		var bad:=dual_source.duplicate(true)
		bad.native_rgbx_fixed16_sample.source_mix[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=bad
		assert(not Plan.compile(legacy_plan,dual_capture.packet,11).ok,"Unproved native projected mix: "+str(invalid[0]))
	var unknown_argb:=dual_source.duplicate(true)
	unknown_argb.native_rgbx_fixed16_sample.source_format=2
	legacy_plan.commands[1]=unknown_argb
	assert(not Plan.compile(legacy_plan,dual_capture.packet,11).ok,"Unqualified ARGB reciprocal cannot enter RGB mix")
	var aliased:=dual_source.duplicate(true)
	aliased.native_rgbx_fixed16_sample.source_mix={"texture":aliased.texture,"texture_id":1,"revision":"9","mix":256}
	legacy_plan.commands[1]=aliased
	assert(Plan.compile(legacy_plan,dual_capture.packet,11).ok,"Same immutable source is legitimate in both RGB roles")
	print("NATIVE_PROJECTED_RGB_DUAL_PLAN=PASS BOTH_SOURCE_ROLES ROW_ORDER ENDPOINTS ALIAS EXACT_NEGATIVES")
	var sampled_alpha:=sampled.duplicate(true)
	sampled_alpha.blend="legacy_rgb_alpha7"
	sampled_alpha.native_blend=0
	sampled_alpha.native_rgbx_fixed16_sample.direct_alpha=true
	sampled_alpha.native_bitmap_parameter=229
	sampled_alpha.opacity=27.0/256.0
	legacy_plan.commands[1]=sampled_alpha
	var direct_sample:=Plan.compile(legacy_plan,packet,11)
	assert(direct_sample.ok and direct_sample.draws.size()==1 and direct_sample.draws[0].constants.to_int32_array()[8]==27)
	sampled_alpha.native_bitmap_parameter=256
	sampled_alpha.opacity=0.0
	assert(Plan.compile(legacy_plan,packet,11).ok and Plan.compile(legacy_plan,packet,11).draws.is_empty())
	var promoted:=sampled_alpha.duplicate(true)
	promoted.native_rgbx_fixed16_sample.source_format=1
	promoted.native_rgbx_fixed16_sample.direct_alpha=false
	legacy_plan.commands[1]=promoted
	var rgb_copy:=Plan.compile(legacy_plan,packet,11)
	assert(rgb_copy.ok and rgb_copy.draws.size()==1 and rgb_copy.draws[0].constants.to_int32_array()[8]==256)
	assert(rgb_copy.draws[0].constants.to_int32_array()[14]==1 and rgb_copy.draws[0].constants.to_int32_array()[15]==0)
	promoted.native_rgbx_fixed16_sample.direct_alpha=true
	assert(not Plan.compile(legacy_plan,packet,11).ok,"RGB source cannot enter direct ARGB alpha LUT")
	promoted.native_rgbx_fixed16_sample.direct_alpha=false
	promoted.native_rgbx_fixed16_sample.source_format=3
	assert(not Plan.compile(legacy_plan,packet,11).ok,"unqualified transformed format3")
	print("NATIVE_FIXED16_PLAN=PASS RGB_PROMOTION Q16_CLIP EXACT_DOMAIN_NEGATIVES")
	print("NATIVE_NEAREST_AXIS_PLAN=PASS Q16_CLIP INCLUSIVE_BOUNDS EXACT_DOMAIN_NEGATIVES")
	var transition := legacy.duplicate(true)
	transition.blend = "legacy_rgbx_transition"
	transition.native_rgbx_secondary = {"texture":legacy.texture,"texture_id":1,"revision":"9","src":[0,0,1,1],"mix":128}
	legacy_plan.commands[1] = transition
	var direct := Plan.compile(legacy_plan,packet,11)
	assert(direct.ok and direct.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,1,0,27,2,128,1,0,0,0,0,0,0,0,0,0,0,0,0]))
	for invalid: Array in [["texture","img_9999999999999999"],["revision","0"],["mix",257],["src",[0,0,0.5,1]]]:
		var changed := transition.duplicate(true)
		changed.native_rgbx_secondary[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok,"Direct native second source must be exact")
	var rgb_cache:=legacy.duplicate(true)
	rgb_cache.blend="legacy_rgbx_copy_interpolation"
	rgb_cache.native_blend=0x80
	rgb_cache.native_bitmap_format=1
	rgb_cache.ignore_source_alpha=true
	rgb_cache.sampling="nearest"
	rgb_cache.native_rgbx_secondary={"kind":"rgb_cache","texture":legacy.texture,"texture_id":1,"revision":"9","src":[0,0,1,1],"mix":27}
	legacy_plan.commands[1]=rgb_cache
	var compiled_rgb:=Plan.compile(legacy_plan,packet,11)
	assert(compiled_rgb.ok and compiled_rgb.draws.size()==1)
	assert(compiled_rgb.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,1,0,229,1,27,130,0,0,0,0,0,0,0,0,0,0,0,6]))
	for invalid: Array in [["kind","direct_argb"],["mix",257],["src",[0,0,0.5,1]]]:
		var changed:=rgb_cache.duplicate(true)
		changed.native_rgbx_secondary[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok)
	print("NATIVE_RGB1_MODE1_CACHE_PLAN=PASS SAME_SOURCE_ALIAS_EXACT_VIRTUAL_CACHE_NEGATIVES")
	var mask_capture := Capture.new().capture(GeneratedMaskHost.new(),{},11)
	assert(mask_capture.ok)
	var masked := legacy.duplicate(true)
	masked.blend = "legacy_rgbx_masked"
	masked.native_bitmap_format = 1
	masked.ignore_source_alpha = true
	masked.native_bitmap_parameter = null
	masked.opacity = 1.0
	masked.native_rgbx_mask = {"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2","src":[0,0,1,1],"format":3,
		"coefficients":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3"}}
	legacy_plan.commands[1] = masked
	var admitted := Plan.compile(legacy_plan,mask_capture.packet,11)
	assert(admitted.ok and admitted.draws.size()==1)
	assert(admitted.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,1,0,0,1,0,258,0,0,0,0,0,0,0,0,0,0,0,0]))
	assert(admitted.draws[0].secondary=="img_aaaaaaaaaaaaaaaa" and admitted.draws[0].coefficient=="img_bbbbbbbbbbbbbbbb")
	for invalid: Array in [["format",2],["src",[0,0,0.5,1]],["texture","img_9999999999999999"],
		["coefficients",{"texture":"img_0123456789abcdef","texture_id":1,"revision":"1"}]]:
		var changed := masked.duplicate(true)
		changed.native_rgbx_mask[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	for invalid: Array in [["native_bitmap_parameter",128],["native_bitmap_format",2],["opacity",0.5],["rotation_degrees",10]]:
		var changed := masked.duplicate(true)
		changed[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	var sprite_mask := legacy.duplicate(true)
	sprite_mask.blend="legacy_rgbx_sprite_mask"
	sprite_mask.sampling="nearest"
	sprite_mask.native_rgbx_mask={"kind":"sprite","texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2",
		"src":[0,0,1,1],"format":3,"threshold":27,"shift":31,"source_format":2,"direct":true}
	legacy_plan.commands[1]=sprite_mask
	var sprite_direct := Plan.compile(legacy_plan,mask_capture.packet,11)
	assert(sprite_direct.ok and sprite_direct.draws.size()==1)
	assert(sprite_direct.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,1,0,229,2,27,259,31,0,2,0,0,0,0,0,0,0,0,0]))
	var sprite_intermediate:=sprite_mask.duplicate(true)
	sprite_intermediate.blend="legacy_rgbx_copy_interpolation"
	sprite_intermediate.native_blend=0x80
	sprite_intermediate.native_rgbx_mask.direct=false
	sprite_intermediate.native_rgbx_mask.source_format=1
	sprite_intermediate.native_rgbx_mask.shift=6
	legacy_plan.commands[1]=sprite_intermediate
	var compiled_sprite:=Plan.compile(legacy_plan,mask_capture.packet,11)
	assert(compiled_sprite.ok and compiled_sprite.draws.size()==1)
	assert(compiled_sprite.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,1,0,229,2,27,130,6,0,1,0,0,0,0,0,0,0,0,-1]))
	for invalid: Array in [["threshold",256],["shift",7],["source_format",3],["direct",true],["src",[0,0,0.5,1]],
		["texture",legacy.texture],["coefficients",masked.native_rgbx_mask.coefficients]]:
		var changed:=sprite_intermediate.duplicate(true)
		changed.native_rgbx_mask[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	print("NATIVE_SPRITE_MASK_PLAN=PASS DIRECT_Q12_INTERMEDIATE_VIRTUAL_FORMAT2_OWNED_CLIP_NEGATIVES")
	var sprite_filter_host:=GeneratedSpriteMaskFilterHost.new()
	var sprite_filter_packet:=Capture.new().capture(sprite_filter_host,{},11)
	assert(sprite_filter_packet.ok)
	var filtered_mask:=sprite_intermediate.duplicate(true)
	filtered_mask["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
	filtered_mask.native_rgbx_mask["color_filters"]={"texture":"img_ffffffffffffffff","texture_id":4,"revision":"4","count":3}
	for sf in [1,2]:
		for family:Array in [[0,"legacy_rgb_alpha7"],[1,"legacy_rgb_alpha7"],[0x20,"legacy_rgb_alpha7"],
			[2,"legacy_rgbx_arithmetic"],[3,"legacy_rgbx_arithmetic"],[4,"legacy_rgbx_arithmetic"],[6,"legacy_rgbx_arithmetic"],
			[7,"legacy_rgbx_arithmetic"],[8,"legacy_rgbx_arithmetic"],[9,"legacy_rgbx_arithmetic"],[0x21,"legacy_rgbx_arithmetic"],
			[0x22,"legacy_rgbx_arithmetic"],[0x23,"legacy_rgbx_arithmetic"],[0x24,"legacy_rgbx_arithmetic"],[0x25,"legacy_rgbx_arithmetic"],
			[0x26,"legacy_rgbx_arithmetic"],[0x27,"legacy_rgbx_arithmetic"],[5,"legacy_rgbx_fade"],[0xc0,"legacy_rgbx_fade"],[0xc1,"legacy_rgbx_fade"],
			[0x80,"legacy_rgbx_copy_interpolation"],[0xf0,"legacy_rgbx_copy_interpolation"],[0x40,"legacy_rgbx_mask_channel"],[0x41,"legacy_rgbx_mask_channel"],[0xff,"legacy_rgbx_mask_channel"]]:
			var tested:=filtered_mask.duplicate(true)
			tested.blend=family[1];tested.native_blend=family[0]
			tested.native_bitmap_parameter=3 if family[0]==0xff else 27
			tested.opacity=float(256-int(tested.native_bitmap_parameter))/256.0
			tested.native_rgbx_mask.source_format=sf
			legacy_plan.commands[1]=tested
			var compiled_filtered_mask:=Plan.compile(legacy_plan,sprite_filter_packet.packet,11)
			assert(compiled_filtered_mask.ok,str(compiled_filtered_mask))
			if family[0]==0xc1:assert(compiled_filtered_mask.draws.is_empty())
			else:
				var words:PackedInt32Array=compiled_filtered_mask.draws[0].constants.to_int32_array()
				assert(words[9]==2 and words[22]==3<<8 and words[23]==-4 and compiled_filtered_mask.draws[0].filters=="img_ffffffffffffffff")
			tested.erase("native_rgbx_raw_profile")
			assert(not Plan.compile(legacy_plan,sprite_filter_packet.packet,11).ok)
	for malformed:String in ["order","kind"]:
		sprite_filter_host.malformed=malformed
		var invalid_packet:=Capture.new().capture(sprite_filter_host,{},11)
		legacy_plan.commands[1]=filtered_mask
		assert(invalid_packet.ok and not Plan.compile(legacy_plan,invalid_packet.packet,11).ok)
	for invalid:Array in [["texture",legacy.texture],["texture","img_aaaaaaaaaaaaaaaa"],["count",0],["count",17]]:
		var changed:=filtered_mask.duplicate(true)
		changed.native_rgbx_mask.color_filters[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,sprite_filter_packet.packet,11).ok)
	var wrong_direct:=filtered_mask.duplicate(true)
	wrong_direct.blend="legacy_rgbx_sprite_mask";wrong_direct.native_blend=1;wrong_direct.native_rgbx_mask.direct=true
	legacy_plan.commands[1]=wrong_direct
	assert(not Plan.compile(legacy_plan,sprite_filter_packet.packet,11).ok)
	print("NATIVE_SPRITE_MASK_FILTER_PLAN=PASS BOTH_FORMATS_ALL25_CURRENT_TEMP_NOOP_PROFILE_SLOT_ALIAS_DIRECT_NEGATIVES")

	var aux:=legacy.duplicate(true)
	aux.rect=[0,2,2,2];aux.clip=null;aux.src=[0,0,1,1];aux.sampling="nearest"
	aux.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
	aux.native_rgbx_mask={"kind":"plain_aux","texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2",
		"src":[0,0,0.5,1],"format":3,"source_format":1}
	aux.native_rgbx_mask.color_filters={"texture":"img_ffffffffffffffff","texture_id":4,"revision":"4","count":3}
	for sf in [1,2]:
		for mf in [2,3]:
			aux.native_rgbx_mask.source_format=sf;aux.native_rgbx_mask.format=mf;legacy_plan.commands[1]=aux
			var compiled_aux:=Plan.compile(legacy_plan,sprite_filter_packet.packet,11)
			assert(compiled_aux.ok and compiled_aux.draws.size()==1)
			var words:PackedInt32Array=compiled_aux.draws[0].constants.to_int32_array()
			assert(words[12]==1 and words[13]==2 and words[14]==sf and words[15]==mf and words[22]==3<<8 and words[23]==-5)
	for invalid:Array in [["source_format",3],["format",1],["texture",legacy.texture],["texture","img_9999999999999999"],
		["src",[0,0,0,1]],["src",[0,0,1.5,1]],["src",[0,0,0.4,1]],["src",[0.5,0,1,1]],
		["threshold",0],["shift",0],["direct",false],["coefficients",masked.native_rgbx_mask.coefficients]]:
		var changed:=aux.duplicate(true);changed.native_rgbx_mask[invalid[0]]=invalid[1];legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,sprite_filter_packet.packet,11).ok)
	for invalid:Array in [["native_rgbx_raw_profile",null],["native_bitmap_format",1],["clip",[0,2,1,2]],["rect",[-1,2,2,2]],["sampling","linear"]]:
		var changed:=aux.duplicate(true);changed[invalid[0]]=invalid[1];legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,sprite_filter_packet.packet,11).ok)
	aux.blend="legacy_rgbx_fade";aux.native_blend=0xc1;legacy_plan.commands[1]=aux
	var aux_noop:=Plan.compile(legacy_plan,sprite_filter_packet.packet,11)
	assert(aux_noop.ok and aux_noop.draws.is_empty())
	aux.native_rgbx_mask.color_filters.texture=legacy.texture;legacy_plan.commands[1]=aux
	assert(not Plan.compile(legacy_plan,sprite_filter_packet.packet,11).ok)
	print("NATIVE_CURRENT_PLAIN_AUX_PLAN=PASS BOTH_SOURCE_MASK_FORMATS_PARTIAL_CLIPPED_TEMP_FILTER_NOOP_NEGATIVES")

	# Binary native ARGB gate has independent direct Q7 and zero-word
	# intermediate semantics, not the graded Sprite mode3 mask.
	var binary_gate:=legacy.duplicate(true)
	binary_gate.sampling="nearest"
	binary_gate.blend="legacy_rgbx_binary_argb_gate"
	binary_gate.native_blend=0
	binary_gate.native_bitmap_parameter=128
	binary_gate.opacity=0.5
	binary_gate.native_rgbx_mask={"kind":"binary_argb_gate","texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2",
		"src":[0,0,1,1],"format":3,"direct":true}
	legacy_plan.commands[1]=binary_gate
	var binary_plan:=Plan.compile(legacy_plan,mask_capture.packet,11)
	assert(binary_plan.ok and binary_plan.draws.size()==1,str(binary_plan))
	var binary_words:PackedInt32Array=binary_plan.draws[0].constants.to_int32_array()
	assert(binary_words[8]==0 and binary_words[11]==263 and binary_words[23]==0)
	binary_gate.native_blend=1
	legacy_plan.commands[1]=binary_gate
	assert(Plan.compile(legacy_plan,mask_capture.packet,11).draws[0].constants.to_int32_array()[8]==128)
	var binary_temp:=binary_gate.duplicate(true)
	binary_temp.blend="legacy_rgbx_copy_interpolation"
	binary_temp.native_blend=0x80
	binary_temp.native_rgbx_mask.direct=false
	legacy_plan.commands[1]=binary_temp
	var binary_temp_plan:=Plan.compile(legacy_plan,mask_capture.packet,11)
	assert(binary_temp_plan.ok and binary_temp_plan.draws.size()==1)
	assert(binary_temp_plan.draws[0].constants.to_int32_array()[11]==130 and binary_temp_plan.draws[0].constants.to_int32_array()[23]==-2)
	for invalid:Array in [["kind","unknown"],["format",2],["direct",false],["texture",legacy.texture],
		["src",[0,0,0.5,1]],["threshold",0],["shift",0],["coefficients",masked.native_rgbx_mask.coefficients]]:
		var changed:=binary_gate.duplicate(true)
		changed.native_rgbx_mask[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	for invalid:Array in [["ignore_source_alpha",true],["sampling","linear"],["native_blend",2],["native_rgbx_mask",null]]:
		var changed:=binary_gate.duplicate(true)
		changed[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	print("NATIVE_BINARY_ARGB_GATE_PLAN=PASS DIRECT_Q7_LITERAL_P0_VIRTUAL_ZERO_WORD_EXACT_OWNERSHIP_NEGATIVES")
	binary_temp.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
	legacy_plan.commands[1]=binary_temp
	assert(Plan.compile(legacy_plan,mask_capture.packet,11).draws[0].constants.to_int32_array()[23]==-3)
	var current_raw:=legacy.duplicate(true)
	current_raw.sampling="nearest"
	current_raw.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
	legacy_plan.commands[1]=current_raw
	assert(Plan.compile(legacy_plan,packet,11).draws[0].constants.to_int32_array()[23]==13)
	for invalid:Array in [["native_bitmap_format",1],["sampling","linear"],["native_rgbx_raw_profile","unknown"],["ignore_source_alpha",true]]:
		var changed:=current_raw.duplicate(true)
		changed[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok)
	binary_gate.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
	legacy_plan.commands[1]=binary_gate
	assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	# C1 is a native no-op only after accepting the actual binary source.
	var no_op:=binary_temp.duplicate(true)
	no_op.blend="legacy_rgbx_fade"
	no_op.native_blend=0xc1
	legacy_plan.commands[1]=no_op
	var accepted_no_op:=Plan.compile(legacy_plan,mask_capture.packet,11)
	assert(accepted_no_op.ok and accepted_no_op.draws.is_empty())
	no_op.native_rgbx_mask.src=[0,0,0.5,1]
	legacy_plan.commands[1]=no_op
	assert(not Plan.compile(legacy_plan,mask_capture.packet,11).ok)
	print("NATIVE_CURRENT_RAW_PROFILE=PASS DISTINCT_GLOBAL_LUT_AND_LOCAL_BINARY_DIRECT_TABLE_EXACT_OWNERSHIP_NEGATIVES")
	var vector_packet:=Capture.new().capture(GeneratedVectorHost.new(),{},11)
	assert(vector_packet.ok)
	var vector_command:=legacy.duplicate(true)
	vector_command.sampling="nearest"
	vector_command.native_rgbx_vector_sample={"kind":"vector_q16_q4","clip_xy":true,"wave_count":4,
		"map":{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2"},
		"waves":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3"}}
	legacy_plan.commands[1]=vector_command
	var vector_plan:=Plan.compile(legacy_plan,vector_packet.packet,11)
	assert(vector_plan.ok and vector_plan.draws.size()==1)
	assert(vector_plan.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,0,0,1,0,27,2,0,0,1,4,0,0,0,0,0,0,2,2,0,5]))
	for invalid: Array in [["clip_xy",1],["wave_count",5],["wave_count",0],["map",vector_command.native_rgbx_vector_sample.waves],
		["waves",{"texture":"img_9999999999999999","texture_id":9,"revision":"1"}]]:
		var changed:=vector_command.duplicate(true)
		changed.native_rgbx_vector_sample[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,vector_packet.packet,11).ok)
	print("NATIVE_VECTOR_SAMPLE_PLAN=PASS SAME_FORMAT EXACT_MAP_AND_WAVE_EXTENT OWNER_NEGATIVES")
	var current_sprite_vector:=vector_command.duplicate(true)
	current_sprite_vector["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
	current_sprite_vector.native_bitmap_format=2;current_sprite_vector.ignore_source_alpha=false
	for param in [0,1,27,128,255,256]:
		current_sprite_vector.native_bitmap_parameter=param
		current_sprite_vector.opacity=float(256-param)/256.0
		legacy_plan.commands[1]=current_sprite_vector
		var current_vector_plan:=Plan.compile(legacy_plan,vector_packet.packet,11)
		assert(current_vector_plan.ok,str(current_vector_plan))
		if param==256:assert(current_vector_plan.draws.is_empty())
		else:assert(current_vector_plan.draws[0].constants.to_int32_array()[23]==22)
	current_sprite_vector.native_bitmap_parameter=0;current_sprite_vector.opacity=1.0
	for invalid: Array in [["native_bitmap_format",1],["native_blend",2],
		["native_rgbx_raw_profile","unknown"]]:
		var changed:=current_sprite_vector.duplicate(true)
		changed[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,vector_packet.packet,11).ok)
	for invalid:Array in [["kind","background_vector"],["color_filters",{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2","count":1}]]:
		var changed:=current_sprite_vector.duplicate(true)
		changed.native_rgbx_vector_sample[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,vector_packet.packet,11).ok)
	print("NATIVE_CURRENT_SPRITE_VECTOR_PLAN=PASS EXACT_RAW1_ARGB_PROFILE_PARAMETER_ENDPOINTS_NO_FILTER_BACKGROUND_NEGATIVES")
	var ripple:=vector_command.duplicate(true)
	ripple.blend="legacy_rgbx_copy_interpolation"
	ripple.native_blend=0x80
	ripple.native_bitmap_format=1
	ripple.native_bitmap_parameter=0
	ripple.ignore_source_alpha=true
	ripple.opacity=1.0
	ripple.rect=[0,0,2,2]
	ripple.clip=[1,0,1,2]
	ripple.native_rgbx_vector_sample.kind="background_vector"
	ripple.native_rgbx_vector_sample.map_extent=[2,2]
	ripple.native_rgbx_vector_sample.source_translation=[1,0]
	ripple.native_rgbx_vector_sample.filter="nearest"
	var ripple_plan:=legacy_plan.duplicate(true)
	ripple_plan.logical_width=2
	ripple_plan.logical_height=2
	ripple_plan.commands[1]=ripple
	var compiled_ripple:=Plan.compile(ripple_plan,vector_packet.packet,11)
	assert(compiled_ripple.ok and compiled_ripple.draws.size()==1)
	assert(compiled_ripple.draws[0].constants.to_int32_array()==PackedInt32Array([1,0,1,2,0,0,1,0,0,1,0,130,1,4,0,0,1,0,2,2,2,2,0,7]))
	ripple.native_rgbx_vector_sample.filter="bilinear_q4"
	assert(Plan.compile(ripple_plan,vector_packet.packet,11).draws[0].constants.to_int32_array()[14]==1)
	for invalid:Array in [["source_translation",[0.5,0]],["source_translation",[8193,0]],["map_extent",[1,2]],["map_extent",[3,2]],["filter","linear"]]:
		var changed:=ripple.duplicate(true)
		changed.native_rgbx_vector_sample[invalid[0]]=invalid[1]
		ripple_plan.commands[1]=changed
		assert(not Plan.compile(ripple_plan,vector_packet.packet,11).ok)
	for invalid:Array in [["native_bitmap_format",2],["rect",[1,0,2,2]],["native_bitmap_parameter",1],["native_blend",0xf0]]:
		var changed:=ripple.duplicate(true)
		changed[invalid[0]]=invalid[1]
		ripple_plan.commands[1]=changed
		assert(not Plan.compile(ripple_plan,vector_packet.packet,11).ok)
	print("NATIVE_BACKRPL_PLAN=PASS DIRECT_RGBX_TWO_DESCRIPTOR_CLIPS_NEAREST_Q4_NEGATIVES")
	var gradation:=legacy.duplicate(true)
	gradation.blend="legacy_rgbx_copy_interpolation"
	gradation.native_blend=0x80
	gradation.native_bitmap_format=1
	gradation.native_bitmap_parameter=0
	gradation.opacity=1.0
	gradation.ignore_source_alpha=true
	gradation.sampling="nearest"
	gradation.native_rgbx_horizontal_filter={"kind":"horizontal_q16","level":255,"clamp_edges":true}
	legacy_plan.commands[1]=gradation
	var horizontal:=Plan.compile(legacy_plan,packet,11)
	assert(horizontal.ok and horizontal.draws.size()==1 and horizontal.draws[0].compute_span==64)
	assert(horizontal.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,1,0,0,0,0,1,0,260,255,1,258,0,0,0,0,0,0,0,0,0]))
	gradation.native_rgbx_horizontal_filter.level=256
	assert(Plan.compile(legacy_plan,packet,11).draws[0].constants.to_int32_array()[12]==255)
	gradation.native_rgbx_horizontal_filter.level=1
	assert(Plan.compile(legacy_plan,packet,11).draws[0].constants.to_int32_array()[14]==43692)
	for invalid:Array in [["level",0],["level",257],["level",1.5],["clamp_edges",1],["kind","linear"]]:
		var changed:=gradation.duplicate(true)
		changed.native_rgbx_horizontal_filter[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok)
	for invalid:Array in [["native_bitmap_format",2],["native_blend",0xf0],["native_bitmap_parameter",1],
		["sampling","linear"],["native_rgbx_vector_sample",vector_command.native_rgbx_vector_sample]]:
		var changed:=gradation.duplicate(true)
		changed[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok)
	print("NATIVE_HORIZONTAL_Q16_PLAN=PASS DESCRIPTOR_LOCAL_CLIP_UNSIGNED_RECIPROCAL_BOUNDED_SEGMENTS_NEGATIVES")
	var mosaic:=gradation.duplicate(true)
	mosaic.erase("native_rgbx_horizontal_filter")
	mosaic.native_rgbx_mosaic={"kind":"mosaic","level":256,"average":true,"transparency":27}
	legacy_plan.commands[1]=mosaic
	var compiled_mosaic:=Plan.compile(legacy_plan,packet,11)
	assert(compiled_mosaic.ok and compiled_mosaic.draws.size()==1 and compiled_mosaic.draws[0].compute_span==257 and compiled_mosaic.draws[0].compute_rows==257)
	assert(compiled_mosaic.draws[0].constants.to_int32_array()==PackedInt32Array([0,2,1,2,0,0,0,0,0,1,0,261,257,1,27,0,0,0,0,0,0,0,0,0]))
	for invalid:Array in [["level",0],["level",257],["level",1.5],["transparency",256],["transparency",-1],["average",1],["kind","generic"]]:
		var changed:=mosaic.duplicate(true)
		changed.native_rgbx_mosaic[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok)
	for invalid:Array in [["native_bitmap_format",2],["native_blend",0xf0],["native_bitmap_parameter",1],["sampling","linear"],
		["native_rgbx_horizontal_filter",gradation.native_rgbx_horizontal_filter]]:
		var changed:=mosaic.duplicate(true)
		changed[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,packet,11).ok)
	mosaic.rect=[0,2,2,2]
	mosaic.clip=null
	mosaic.native_rgbx_mosaic.level=0
	legacy_plan.commands[1]=mosaic
	var zero_mosaic:=Plan.compile(legacy_plan,packet,11)
	assert(zero_mosaic.ok and zero_mosaic.draws[0].compute_span==1 and zero_mosaic.draws[0].constants.to_int32_array()[14]==27)
	print("NATIVE_MOSAIC_PLAN=PASS SOURCE_ORIGIN_DISJOINT_BLOCKS_Q7_Q8_EXCLUSIVE_NEGATIVES")
	var displacement:=mosaic.duplicate(true)
	displacement.erase("native_rgbx_mosaic")
	displacement.rect=[0,0,2,2]
	displacement.clip=[1,0,1,2]
	displacement["native_rgbx_displacement"]={"kind":"displacement","level":27,"bilinear":true,
		"map":{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2","format":4},
		"second":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3","format":4}}
	var displacement_packet:=Capture.new().capture(GeneratedDisplacementHost.new(),{},11)
	assert(displacement_packet.ok)
	var displacement_plan:=legacy_plan.duplicate(true)
	displacement_plan.logical_width=2
	displacement_plan.logical_height=2
	displacement_plan.commands[1]=displacement
	var compiled_displacement:=Plan.compile(displacement_plan,displacement_packet.packet,11)
	assert(compiled_displacement.ok and compiled_displacement.draws.size()==1)
	var words:PackedInt32Array=compiled_displacement.draws[0].constants.to_int32_array()
	assert(words.slice(0,8)==PackedInt32Array([1,0,1,2,1,0,1,0]) and words.slice(11,16)==PackedInt32Array([262,27,1,1,0]))
	for invalid:Array in [["level",0],["level",256],["level",1.5],["bilinear",1],["kind","generic"],
		["map",{"texture":displacement.texture,"texture_id":1,"revision":"1","format":4}],
		["second",{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3","format":3}]]:
		var changed:=displacement.duplicate(true)
		changed.native_rgbx_displacement[invalid[0]]=invalid[1]
		displacement_plan.commands[1]=changed
		assert(not Plan.compile(displacement_plan,displacement_packet.packet,11).ok)
	displacement_plan.commands[1]=displacement
	assert(not Plan.compile(displacement_plan,vector_packet.packet,11).ok)
	displacement.native_rgbx_displacement.second=null
	displacement.native_rgbx_displacement.level=256
	assert(Plan.compile(displacement_plan,displacement_packet.packet,11).ok)
	print("NATIVE_DISPLACEMENT_PLAN=PASS CLIPPED_RAW_MAP_WORDS_SINGLE_DUAL_ENDPOINTS_ALIAS_NEGATIVES")
	var bg_affine:=gradation.duplicate(true)
	bg_affine.erase("native_rgbx_horizontal_filter")
	bg_affine.rect=[0,0,4,3]
	bg_affine.src=[0,0,1,1]
	bg_affine.clip=null
	bg_affine["native_rgbx_fixed16_sample"]={"kind":"background_fixed16","destination":[0,0,4,3],
		"start":[-8192,16384],"step_x":[32768,0],"step_y":[0,32768],"filter":"bilinear_q4","source_format":1,"direct_alpha":false}
	var bg_plan:=legacy_plan.duplicate(true)
	bg_plan.logical_width=4
	bg_plan.logical_height=3
	bg_plan.commands[1]=bg_affine
	var compiled_bg:=Plan.compile(bg_plan,packet,11)
	assert(compiled_bg.ok and compiled_bg.draws.size()==1)
	var bg_words:PackedInt32Array=compiled_bg.draws[0].constants.to_int32_array()
	assert(bg_words.slice(0,4)==PackedInt32Array([0,0,4,3]) and bg_words.slice(12,16)==PackedInt32Array([-8192,16384,1,0]))
	assert(bg_words.slice(20,24)==PackedInt32Array([2,2,1,1]))
	for bad:Array in [["kind","affine_fixed16"],["source_format",2],["direct_alpha",true],["destination",[0,0,3,3]],
		["row_deform",{}],["source_mix",{}]]:
		var changed:=bg_affine.duplicate(true)
		changed.native_rgbx_fixed16_sample[bad[0]]=bad[1]
		bg_plan.commands[1]=changed
		assert(not Plan.compile(bg_plan,packet,11).ok)
	for bad:Array in [["native_bitmap_format",2],["native_blend",0xf0],["native_bitmap_parameter",1],["rect",[0,0,3,3]],["clip",[1,0,3,3]]]:
		var changed:=bg_affine.duplicate(true)
		changed[bad[0]]=bad[1]
		bg_plan.commands[1]=changed
		assert(not Plan.compile(bg_plan,packet,11).ok)
	bg_plan.commands[1]=bg_affine
	bg_affine.native_rgbx_fixed16_sample.filter="nearest"
	assert(Plan.compile(bg_plan,packet,11).ok)
	print("NATIVE_BACKGROUND_AFFINE_PLAN=PASS DIRECT_RGB1_FULL_TARGET_DISTINCT_Q4_NEAREST_NEGATIVES")
	var ml_direct:=bg_affine.duplicate(true)
	ml_direct.rect=[0,0,5,3]
	ml_direct.native_rgbx_fixed16_sample.destination=[0,0,5,3]
	ml_direct.native_rgbx_fixed16_sample.kind="backml_direct_fixed16"
	ml_direct.blend="legacy_rgb_alpha7"
	ml_direct.native_blend=1
	ml_direct.native_bitmap_parameter=128
	ml_direct.opacity=0.5
	var ml_plan:=bg_plan.duplicate(true)
	ml_plan.logical_width=5
	ml_plan.logical_size=[5,3]
	ml_plan.commands[1]=ml_direct
	var ml:=Plan.compile(ml_plan,packet,11)
	assert(ml.ok and ml.draws.size()==1)
	var ml_words:PackedInt32Array=ml.draws[0].constants.to_int32_array()
	assert(ml_words.slice(0,4)==PackedInt32Array([0,0,5,3]) and ml_words[8]==128 and ml_words[23]==8)
	var ml_temp:=ml_direct.duplicate(true)
	ml_temp.native_rgbx_fixed16_sample.kind="backml_fixed16"
	ml_temp.native_rgbx_fixed16_sample.filter="bilinear_q4"
	ml_temp.native_blend=2
	ml_temp.blend="legacy_rgbx_arithmetic"
	ml_plan.commands[1]=ml_temp
	ml=Plan.compile(ml_plan,packet,11)
	assert(ml.ok and ml.draws.size()==1)
	ml_words=ml.draws[0].constants.to_int32_array()
	assert(ml_words[8]==128 and ml_words[11]==4 and ml_words.slice(20,24)==PackedInt32Array([2,2,1,1]))
	for bad:Array in [["source_format",2],["direct_alpha",true],["destination",[0,0,4,3]],["row_deform",{}],["source_mix",{}]]:
		var changed:=ml_direct.duplicate(true)
		changed.native_rgbx_fixed16_sample[bad[0]]=bad[1]
		ml_plan.commands[1]=changed
		assert(not Plan.compile(ml_plan,packet,11).ok)
	for bad:Array in [["native_bitmap_format",2],["native_blend",0],["rect",[0,0,4,3]],["clip",[1,0,4,3]],["opacity",0.75]]:
		var changed:=ml_direct.duplicate(true)
		changed[bad[0]]=bad[1]
		ml_plan.commands[1]=changed
		assert(not Plan.compile(ml_plan,packet,11).ok)
	ml_temp.native_blend=8
	ml_plan.commands[1]=ml_temp
	assert(not Plan.compile(ml_plan,packet,11).ok,"Unqualified version-dependent BackML overlay")
	print("NATIVE_BACKML_PLAN=PASS ODD_TARGET_DIRECT_MODE8_TEMP_Q4_FORMAT_GEOMETRY_UNQUALIFIED_REFUSED")
	var argb_backml:=ml_direct.duplicate(true)
	argb_backml.ignore_source_alpha=false
	argb_backml.native_bitmap_format=2
	argb_backml.native_rgbx_fixed16_sample.kind="backml_argb_scaled_fixed16"
	argb_backml.native_rgbx_fixed16_sample.source_format=2
	argb_backml.native_rgbx_fixed16_sample.direct_alpha=true
	argb_backml.native_rgbx_fixed16_sample.filter="bilinear_q4"
	ml_plan.commands[1]=argb_backml
	var scaled_argb:=Plan.compile(ml_plan,packet,11)
	assert(scaled_argb.ok and scaled_argb.draws[0].constants.to_int32_array().slice(14,16)==PackedInt32Array([2,1]))
	var full_argb:=argb_backml.duplicate(true)
	full_argb.rect=[0,0,2,2]
	full_argb.native_rgbx_fixed16_sample.kind="backml_argb_full_fixed16"
	full_argb.native_rgbx_fixed16_sample.destination=[0,0,2,2]
	full_argb.native_rgbx_fixed16_sample.start=[0,0]
	full_argb.native_rgbx_fixed16_sample.step_x=[65536,0]
	full_argb.native_rgbx_fixed16_sample.step_y=[0,65536]
	full_argb.native_rgbx_fixed16_sample.filter="nearest"
	full_argb.native_rgbx_fixed16_sample.direct_alpha=false
	full_argb.native_bitmap_parameter=0
	full_argb.opacity=1.0
	var full_plan:=ml_plan.duplicate(true)
	full_plan.logical_width=2
	full_plan.logical_height=2
	full_plan.logical_size=[2,2]
	full_plan.commands[1]=full_argb
	var full_argb_receipt:=Plan.compile(full_plan,packet,11)
	assert(full_argb_receipt.ok and full_argb_receipt.draws.size()==1)
	var full_argb_words:PackedInt32Array=full_argb_receipt.draws[0].constants.to_int32_array()
	assert(full_argb_words[8]==256 and full_argb_words[14]==2 and full_argb_words[15]==0 and full_argb_words[23]==9)
	for bad: Array in [["start",[65536,0]],["start",[32768,0]],["step_x",[65535,0]],["direct_alpha",true],["filter","bilinear_q4"],["source_format",1]]:
		var changed:=full_argb.duplicate(true)
		changed.native_rgbx_fixed16_sample[bad[0]]=bad[1]
		full_plan.commands[1]=changed
		assert(not Plan.compile(full_plan,packet,11).ok,"BackML full ARGB admission")
	print("NATIVE_BACKML_ARGB_PLAN=PASS FULL_INTEGER_CROP_P0_PAIR_FLAG_SCALED_LUT_EXACT_NEGATIVES")
	var version_temp:=argb_backml.duplicate(true)
	version_temp.blend="legacy_rgbx_arithmetic"
	version_temp.native_blend=8
	version_temp.native_rgbx_fixed16_sample.kind="backml_bgi16562_fixed16"
	version_temp.native_rgbx_fixed16_sample.direct_alpha=false
	ml_plan.commands[1]=version_temp
	var version_receipt:=Plan.compile(ml_plan,packet,11)
	assert(version_receipt.ok and version_receipt.draws[0].constants.to_int32_array()[23]==10)
	for bad: Array in [["direct_alpha",true],["source_format",1],["destination",[0,0,2,2]],["kind","backml_fixed16"]]:
		var changed:=version_temp.duplicate(true)
		changed.native_rgbx_fixed16_sample[bad[0]]=bad[1]
		ml_plan.commands[1]=changed
		assert(not Plan.compile(ml_plan,packet,11).ok,"Versioned BackML must preserve exact native domain and geometry")
	var hidden:=version_temp.duplicate(true)
	hidden.native_bitmap_format=1
	hidden.ignore_source_alpha=true
	hidden.native_rgbx_fixed16_sample.source_format=1
	hidden.blend="legacy_rgbx_mask_channel"
	hidden.native_blend=0xff
	hidden.native_bitmap_parameter=3
	hidden.opacity=253.0/256.0
	ml_plan.commands[1]=hidden
	assert(not Plan.compile(ml_plan,packet,11).ok,"Native RGB1 hidden fourth byte is still unqualified")
	hidden.native_bitmap_parameter=4
	hidden.opacity=252.0/256.0
	assert(Plan.compile(ml_plan,packet,11).ok,"Versioned format1 channel copy is qualified")
	print("NATIVE_BACKML_VERSION_PLAN=PASS DISTINCT_TEMPORARY_FORMAT_DOMAIN_GEOMETRY_HIDDEN_CHANNEL_NEGATIVES")
	var project:=legacy.duplicate(true)
	project.rect=[-1,0,3,2]
	project.clip=[0,0,2,2]
	project.src=[0,0,1,1]
	project.sampling="nearest"
	project.native_bitmap_parameter=27
	project.opacity=229.0/256.0
	project["native_rgbx_perspective"]={"kind":"perspective_bgi16562_amd_q12","extent":[3,2],"source_format":2,"direct":true,"span_rows":[0,2],
		"rows":{"texture":"img_aaaaaaaaaaaaaaaa","texture_id":2,"revision":"2"},
		"reciprocal":{"texture":"img_bbbbbbbbbbbbbbbb","texture_id":3,"revision":"3"}}
	var project_plan:=legacy_plan.duplicate(true)
	project_plan.logical_width=2;project_plan.logical_height=2;project_plan.logical_size=[2,2]
	project_plan.commands[1]=project
	var project_packet:=Capture.new().capture(GeneratedPerspectiveHost.new(),{},11)
	assert(project_packet.ok)
	var projected:=Plan.compile(project_plan,project_packet.packet,11)
	assert(projected.ok and projected.draws.size()==1)
	assert(projected.draws[0].constants.to_int32_array().slice(0,8)==PackedInt32Array([0,0,2,2,0,0,0,0]))
	assert(projected.draws[0].perspective.constants.to_int32_array()==PackedInt32Array([0,0,2,2,2,2,2,0,0,0,0,1,1,0,0,2]))
	for invalid:Array in [["kind","generic"],["extent",[2,2]],["source_format",3],["rows",project.native_rgbx_perspective.reciprocal],["direct",false],["direct",null],["span_rows",[1,1]],["span_rows",[0,3]]]:
		var changed:=project.duplicate(true)
		changed.native_rgbx_perspective[invalid[0]]=invalid[1]
		project_plan.commands[1]=changed
		assert(not Plan.compile(project_plan,project_packet.packet,11).ok)
	for invalid:Array in [["sampling","linear"],["native_rgbx_fixed16_sample",{}],["native_blend",2],["src",[0.1,0,1,1]]]:
		var changed:=project.duplicate(true)
		changed[invalid[0]]=invalid[1]
		project_plan.commands[1]=changed
		assert(not Plan.compile(project_plan,project_packet.packet,11).ok)
	project_plan.commands[1]=project
	for bad:String in ["profile","w","step","empty","bounds"]:
		var perspective_host:=GeneratedPerspectiveHost.new();perspective_host.malformed=bad
		var perspective_negative:=Capture.new().capture(perspective_host,{},11)
		assert(perspective_negative.ok and not Plan.compile(project_plan,perspective_negative.packet,11).ok)
	var empty_host:=GeneratedPerspectiveHost.new();empty_host.malformed="degenerate"
	var empty_packet:=Capture.new().capture(empty_host,{},11)
	var no_spans:=project.duplicate(true);no_spans.native_rgbx_perspective.span_rows=[0,0]
	project_plan.commands[1]=no_spans
	var no_draw:=Plan.compile(project_plan,empty_packet.packet,11)
	assert(no_draw.ok and no_draw.draws.is_empty())
	var deformation_host:=GeneratedPerspectiveHost.new();deformation_host.deformed=true
	var deformation_packet:=Capture.new().capture(deformation_host,{},11)
	assert(deformation_packet.ok)
	var deformation_draw:=project.duplicate(true)
	deformation_draw.native_rgbx_perspective["row_deform"]={
		"texture":"img_dddddddddddddddd","texture_id":4,"revision":"4","virtual_extent":[4,2]}
	project_plan.commands[1]=deformation_draw
	var virtual_plan:=Plan.compile(project_plan,deformation_packet.packet,11)
	assert(virtual_plan.ok and virtual_plan.draws[0].perspective.constants.to_int32_array()==PackedInt32Array([0,0,2,2,2,2,2,4,0,0,0,1,1,0,0,2]))
	for invalid:Array in [["texture","img_aaaaaaaaaaaaaaaa"],["texture","img_0123456789abcdef"],["texture","img_bbbbbbbbbbbbbbbb"],["virtual_extent",[1,2]],["virtual_extent",[4,3]]]:
		var changed:=deformation_draw.duplicate(true)
		changed.native_rgbx_perspective.row_deform[invalid[0]]=invalid[1]
		project_plan.commands[1]=changed
		assert(not Plan.compile(project_plan,deformation_packet.packet,11).ok)
	project_plan.commands[1]=deformation_draw
	assert(not Plan.compile(project_plan,project_packet.packet,11).ok)
	deformation_host.malformed="deform_offset"
	var malformed_deformation:=Capture.new().capture(deformation_host,{},11)
	assert(malformed_deformation.ok and not Plan.compile(project_plan,malformed_deformation.packet,11).ok)
	var perspective_dual_host:=GeneratedPerspectiveHost.new();perspective_dual_host.deformed=true;perspective_dual_host.dual=true
	var perspective_dual_packet:=Capture.new().capture(perspective_dual_host,{},11)
	assert(perspective_dual_packet.ok)
	var perspective_dual:=deformation_draw.duplicate(true)
	perspective_dual.native_rgbx_perspective.source_format=1
	perspective_dual.native_rgbx_perspective["source_mix"]={"texture":"img_eeeeeeeeeeeeeeee","texture_id":5,"revision":"5","mix":27}
	project_plan.commands[1]=perspective_dual
	var live_pair:=Plan.compile(project_plan,perspective_dual_packet.packet,11)
	assert(live_pair.ok and live_pair.draws[0].perspective.secondary=="img_eeeeeeeeeeeeeeee")
	assert(live_pair.draws[0].perspective.constants.to_int32_array()==PackedInt32Array([0,0,2,2,2,2,1,4,1,27,0,1,1,0,0,2]))
	for invalid:Array in [["texture","img_aaaaaaaaaaaaaaaa"],["texture","img_bbbbbbbbbbbbbbbb"],["texture","img_dddddddddddddddd"],["texture","img_9999999999999999"],["mix",-1],["mix",257],["mix",1.5]]:
		var rejected:=perspective_dual.duplicate(true)
		rejected.native_rgbx_perspective.source_mix[invalid[0]]=invalid[1]
		project_plan.commands[1]=rejected
		assert(not Plan.compile(project_plan,perspective_dual_packet.packet,11).ok)
	project_plan.commands[1]=perspective_dual
	assert(not Plan.compile(project_plan,deformation_packet.packet,11).ok)
	var arp:=perspective_dual.duplicate(true);arp.native_rgbx_perspective.source_format=2
	project_plan.commands[1]=arp
	assert(not Plan.compile(project_plan,perspective_dual_packet.packet,11).ok)
	# The named ARGB cache uses one verified immutable raw reciprocal table
	# in both fixed16 and perspective paths. No RGB Q8 fallback.
	arp.native_rgbx_perspective.source_mix.profile="argb_q7_bgi16562_amd_q12"
	arp.native_rgbx_perspective.source_mix.reciprocal=arp.native_rgbx_perspective.reciprocal.duplicate(true)
	project_plan.commands[1]=arp
	var argb_live:=Plan.compile(project_plan,perspective_dual_packet.packet,11)
	assert(argb_live.ok and argb_live.draws[0].perspective.constants.to_int32_array()==PackedInt32Array([0,0,2,2,2,2,2,4,2,27,0,1,1,0,0,2]))
	for invalid:Array in [["texture","img_eeeeeeeeeeeeeeee"],["texture_id",4],["revision","4"]]:
		var rejected:=arp.duplicate(true)
		rejected.native_rgbx_perspective.source_mix.reciprocal[invalid[0]]=invalid[1]
		project_plan.commands[1]=rejected
		assert(not Plan.compile(project_plan,perspective_dual_packet.packet,11).ok)
	var argb_fixed:=bilinear.duplicate(true)
	argb_fixed.native_rgbx_fixed16_sample.source_format=2
	argb_fixed.native_rgbx_fixed16_sample.source_mix=arp.native_rgbx_perspective.source_mix.duplicate(true)
	legacy_plan.commands[1]=argb_fixed
	var fixed_live:=Plan.compile(legacy_plan,perspective_dual_packet.packet,11)
	assert(fixed_live.ok and fixed_live.draws[0].mix_reciprocal=="img_bbbbbbbbbbbbbbbb")
	assert(fixed_live.draws[0].constants.to_int32_array()[23]==11)
	argb_fixed.native_rgbx_fixed16_sample.row_deform=deformation_draw.native_rgbx_perspective.row_deform
	legacy_plan.commands[1]=argb_fixed
	var fixed_row:=Plan.compile(legacy_plan,perspective_dual_packet.packet,11)
	assert(fixed_row.ok and fixed_row.draws[0].constants.to_int32_array()[23]==12)
	for invalid:Variant in [null,{},{"texture":"img_eeeeeeeeeeeeeeee","texture_id":5,"revision":"5"},{"texture":"img_dddddddddddddddd","texture_id":4,"revision":"4"}]:
		var rejected:=argb_fixed.duplicate(true)
		rejected.native_rgbx_fixed16_sample.source_mix.reciprocal=invalid
		legacy_plan.commands[1]=rejected
		assert(not Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok)
	var wrong_profile:=argb_fixed.duplicate(true)
	wrong_profile.native_rgbx_fixed16_sample.source_mix.profile="generic"
	legacy_plan.commands[1]=wrong_profile
	assert(not Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok)
	perspective_dual_host.malformed="profile"
	var malformed_profile:=Capture.new().capture(perspective_dual_host,{},11)
	assert(malformed_profile.ok)
	legacy_plan.commands[1]=argb_fixed
	assert(not Plan.compile(legacy_plan,malformed_profile.packet,11).ok)
	perspective_dual_host.malformed=""
	print("NATIVE_ARGB_DUAL_PLAN=PASS FIXED16 PERSPECTIVE SHARED_RAW_PROFILE EXACT_NEGATIVES")
	var mode1_argb:=legacy.duplicate(true)
	mode1_argb.rect=[0,0,2,2]
	mode1_argb.clip=null
	mode1_argb.src=[0,0,1,1]
	mode1_argb.blend="legacy_rgbx_copy_interpolation"
	mode1_argb.native_blend=0x80
	mode1_argb.native_bitmap_format=2
	mode1_argb.native_bitmap_parameter=27
	mode1_argb.opacity=229.0/256.0
	mode1_argb.ignore_source_alpha=false
	mode1_argb.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
	mode1_argb.native_rgbx_secondary=arp.native_rgbx_perspective.source_mix.duplicate(true)
	mode1_argb.native_rgbx_secondary.kind="argb_cache"
	mode1_argb.native_rgbx_secondary.src=[0,0,1,1]
	legacy_plan.commands[1]=mode1_argb
	var mode1_plan:=Plan.compile(legacy_plan,perspective_dual_packet.packet,11)
	assert(mode1_plan.ok and mode1_plan.draws.size()==1 and mode1_plan.draws[0].constants.to_int32_array()[23]==14 and mode1_plan.draws[0].mix_reciprocal=="img_bbbbbbbbbbbbbbbb")
	for field:Array in [["kind","rgb_cache"],["profile","generic"],["mix",257],["src",[0,0,0.5,1]],
			["reciprocal",null],["reciprocal",{"texture":mode1_argb.texture,"texture_id":1,"revision":"1"}]]:
		var changed:=mode1_argb.duplicate(true)
		changed.native_rgbx_secondary[field[0]]=field[1]
		legacy_plan.commands[1]=changed
		assert(not Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok)
	var no_profile:=mode1_argb.duplicate(true);no_profile.erase("native_rgbx_raw_profile")
	legacy_plan.commands[1]=no_profile
	assert(not Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok)
	var noop_argb:=mode1_argb.duplicate(true);noop_argb.blend="legacy_rgbx_fade";noop_argb.native_blend=0xc1
	legacy_plan.commands[1]=noop_argb
	assert(Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok and Plan.compile(legacy_plan,perspective_dual_packet.packet,11).draws.is_empty())
	noop_argb.native_rgbx_secondary.reciprocal=null;legacy_plan.commands[1]=noop_argb
	assert(not Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok)
	print("NATIVE_MODE1_ARGB_CACHE_PLAN=PASS CURRENT_RAW_PROFILE_EXACT_TABLE_ROLE_MALFORMED_NOOP_REFUSED")

	var same_role:=perspective_dual.duplicate(true)
	same_role.native_rgbx_perspective.source_mix={"texture":same_role.texture,"texture_id":1,"revision":"9","mix":256}
	project_plan.commands[1]=same_role
	assert(Plan.compile(project_plan,perspective_dual_packet.packet,11).ok)
	var filter_host:=GeneratedPerspectiveHost.new();filter_host.deformed=true;filter_host.dual=true;filter_host.filtered=true
	var filter_packet:=Capture.new().capture(filter_host,{},11)
	assert(filter_packet.ok)
	var filter_draw:=perspective_dual.duplicate(true)
	filter_draw.native_rgbx_perspective.direct=false
	filter_draw.native_rgbx_perspective["color_filters"]={"texture":"img_ffffffffffffffff","texture_id":6,"revision":"6","count":16}
	project_plan.commands[1]=filter_draw
	var filtered_plan:=Plan.compile(project_plan,filter_packet.packet,11)
	assert(filtered_plan.ok and filtered_plan.draws[0].perspective.filters=="img_ffffffffffffffff")
	assert(filtered_plan.draws[0].perspective.constants.to_int32_array()==PackedInt32Array([0,0,2,2,2,2,1,4,1,27,16,0,1,0,0,2]))
	for invalid:Array in [["texture","img_aaaaaaaaaaaaaaaa"],["texture","img_bbbbbbbbbbbbbbbb"],["texture","img_dddddddddddddddd"],["texture","img_eeeeeeeeeeeeeeee"],["texture","img_0123456789abcdef"],["texture","img_9999999999999999"],["count",0],["count",17],["count",15],["count",1.5]]:
		var rejected:=filter_draw.duplicate(true)
		rejected.native_rgbx_perspective.color_filters[invalid[0]]=invalid[1]
		project_plan.commands[1]=rejected
		assert(not Plan.compile(project_plan,filter_packet.packet,11).ok)
	project_plan.commands[1]=filter_draw
	assert(not Plan.compile(project_plan,perspective_dual_packet.packet,11).ok)
	for bad:String in ["filter_order","filter_kind","filter_slot"]:
		filter_host.malformed=bad
		var malformed_filter:=Capture.new().capture(filter_host,{},11)
		assert(malformed_filter.ok and not Plan.compile(project_plan,malformed_filter.packet,11).ok)
	filter_host.malformed=""
	var filtered_mode1:=mode1_argb.duplicate(true)
	filtered_mode1.blend="legacy_rgb_alpha7";filtered_mode1.native_blend=1
	filtered_mode1.native_rgbx_secondary["color_filters"]=filter_draw.native_rgbx_perspective.color_filters.duplicate(true)
	legacy_plan.commands[1]=filtered_mode1
	var mode1_filters:=Plan.compile(legacy_plan,filter_packet.packet,11)
	assert(mode1_filters.ok and mode1_filters.draws[0].constants.to_int32_array()[22]==16<<8 and mode1_filters.draws[0].constants.to_int32_array()[23]==14 and mode1_filters.draws[0].filters=="img_ffffffffffffffff")
	for invalid:Array in [["texture",filtered_mode1.texture],["texture",filtered_mode1.native_rgbx_secondary.texture],["texture","img_bbbbbbbbbbbbbbbb"],["count",0],["count",17],["count",15]]:
		var rejected:=filtered_mode1.duplicate(true)
		rejected.native_rgbx_secondary.color_filters[invalid[0]]=invalid[1];legacy_plan.commands[1]=rejected
		assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	var filter_rgb:=filtered_mode1.duplicate(true)
	filter_rgb.native_bitmap_format=1;filter_rgb.ignore_source_alpha=true;filter_rgb.erase("native_rgbx_raw_profile")
	filter_rgb.native_rgbx_secondary.kind="rgb_cache";filter_rgb.native_rgbx_secondary.erase("profile");filter_rgb.native_rgbx_secondary.erase("reciprocal")
	legacy_plan.commands[1]=filter_rgb
	var rgb_filtered:=Plan.compile(legacy_plan,filter_packet.packet,11)
	assert(rgb_filtered.ok and rgb_filtered.draws[0].constants.to_int32_array()[23]==6 and rgb_filtered.draws[0].constants.to_int32_array()[22]==16<<8)
	filter_rgb.native_rgbx_secondary.erase("color_filters");legacy_plan.commands[1]=filter_rgb
	assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	var direct_filtered:=filtered_mode1.duplicate(true);direct_filtered.native_rgbx_secondary.kind="direct_argb";direct_filtered.native_rgbx_secondary.erase("profile");direct_filtered.native_rgbx_secondary.erase("reciprocal");direct_filtered.erase("native_rgbx_raw_profile");direct_filtered.blend="legacy_rgbx_transition"
	legacy_plan.commands[1]=direct_filtered
	assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	legacy_plan.commands[1]=filtered_mode1
	for invalid:String in ["filter_order","filter_kind","filter_slot"]:
		filter_host.malformed=invalid
		var malformed_mode1:=Capture.new().capture(filter_host,{},11)
		assert(malformed_mode1.ok and not Plan.compile(legacy_plan,malformed_mode1.packet,11).ok)
	filter_host.malformed=""
	print("NATIVE_MODE1_FILTER_PLAN=PASS EXACT_ARGB_RGB1_SLOTS_MALFORMED_ALIAS_DIRECT_REFUSED")
	var fixed_filter:=sampled_alpha.duplicate(true)
	fixed_filter.native_blend=1
	fixed_filter.native_bitmap_parameter=27
	fixed_filter.opacity=229.0/256.0
	fixed_filter.native_rgbx_fixed16_sample.source_format=1
	fixed_filter.native_rgbx_fixed16_sample.direct_alpha=false
	fixed_filter.native_rgbx_fixed16_sample["color_filters"]=filter_draw.native_rgbx_perspective.color_filters
	legacy_plan.commands[1]=fixed_filter
	var filtered_fixed:=Plan.compile(legacy_plan,filter_packet.packet,11)
	assert(filtered_fixed.ok and filtered_fixed.draws[0].filters=="img_ffffffffffffffff")
	assert(filtered_fixed.draws[0].constants.to_int32_array()[22]>>8==16)
	var filtered_argb:=fixed_filter.duplicate(true)
	filtered_argb.native_rgbx_fixed16_sample.source_format=2
	legacy_plan.commands[1]=filtered_argb
	var argb_compiled:=Plan.compile(legacy_plan,filter_packet.packet,11)
	assert(argb_compiled.ok and not bool(argb_compiled.draws[0].constants.to_int32_array()[15]))
	for invalid:Array in [["source_format",3],["direct_alpha",true],["kind","background_fixed16"]]:
		var rejected:=fixed_filter.duplicate(true)
		rejected.native_rgbx_fixed16_sample[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=rejected
		assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	for invalid:Array in [["texture",fixed_filter.texture],["count",17],["count",15]]:
		var rejected:=fixed_filter.duplicate(true)
		rejected.native_rgbx_fixed16_sample.color_filters[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=rejected
		assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	legacy_plan.commands[1]=fixed_filter
	assert(not Plan.compile(legacy_plan,perspective_dual_packet.packet,11).ok)
	for sample:Dictionary in [fixed_filter,filtered_argb]:
		var current:=sample.duplicate(true);current.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
		legacy_plan.commands[1]=current
		var qualified_current:=Plan.compile(legacy_plan,filter_packet.packet,11)
		assert(qualified_current.ok and qualified_current.draws[0].constants.to_int32_array()[22]&2==2)
		assert(qualified_current.draws[0].constants.to_int32_array()[22]>>8==16 and qualified_current.draws[0].constants.to_int32_array()[23]==1)
		current.native_rgbx_fixed16_sample.direct_alpha=true
		assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	var wrong_current:=sampled_alpha.duplicate(true);wrong_current.native_rgbx_raw_profile="bgi_16562_argb_to_rgbx"
	wrong_current.native_rgbx_fixed16_sample.source_format=2;wrong_current.native_rgbx_fixed16_sample.direct_alpha=true
	legacy_plan.commands[1]=wrong_current
	assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	print("NATIVE_FIXED16_CURRENT_RAW=PASS EXACT_VERSION_TEMPORARY_FORMAT2_DIRECT_DOMAIN_REFUSED")
	var plain:=filtered_argb.duplicate(true)
	plain.rect=[-1,2,2,2]
	plain.clip=[0,2,1,2]
	plain.native_rgbx_fixed16_sample.kind="affine_color_filter_plain"
	plain.native_rgbx_fixed16_sample.destination=[0,2,1,2]
	plain.native_rgbx_fixed16_sample.start=[65536,0]
	plain.native_rgbx_fixed16_sample.step_x=[65536,0]
	plain.native_rgbx_fixed16_sample.step_y=[0,65536]
	legacy_plan.commands[1]=plain
	assert(Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	for invalid:Array in [["start",[0,0]],["step_x",[32768,0]],["filter","bilinear_q4"],
		["source_format",1],["direct_alpha",true],["color_filters",null]]:
		var rejected:=plain.duplicate(true)
		rejected.native_rgbx_fixed16_sample[invalid[0]]=invalid[1]
		legacy_plan.commands[1]=rejected
		assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	legacy_plan.commands[1]=plain
	for bad:String in ["plain_black_initial","plain_black_zero"]:
		var first_host:=GeneratedPerspectiveHost.new()
		first_host.filtered=true
		first_host.malformed=bad
		var first_packet:=Capture.new().capture(first_host,{},11)
		assert(first_packet.ok and Plan.compile(legacy_plan,first_packet.packet,11).ok==(bad=="plain_black_zero"))
	# Current 42AE6F->42FA60->40B6B0 calls the same typed raw
	# router for every qualified selector, not just raw0/1/20.
	for family:Array in [[2,"legacy_rgbx_arithmetic"],[3,"legacy_rgbx_arithmetic"],[4,"legacy_rgbx_arithmetic"],
		[6,"legacy_rgbx_arithmetic"],[7,"legacy_rgbx_arithmetic"],[8,"legacy_rgbx_arithmetic"],[9,"legacy_rgbx_arithmetic"],
		[0x21,"legacy_rgbx_arithmetic"],[0x22,"legacy_rgbx_arithmetic"],[0x23,"legacy_rgbx_arithmetic"],[0x24,"legacy_rgbx_arithmetic"],
		[0x25,"legacy_rgbx_arithmetic"],[0x26,"legacy_rgbx_arithmetic"],[0x27,"legacy_rgbx_arithmetic"],
		[5,"legacy_rgbx_fade"],[0xc0,"legacy_rgbx_fade"],[0xc1,"legacy_rgbx_fade"],
		[0x80,"legacy_rgbx_copy_interpolation"],[0xf0,"legacy_rgbx_copy_interpolation"],
		[0x40,"legacy_rgbx_mask_channel"],[0x41,"legacy_rgbx_mask_channel"],[0xff,"legacy_rgbx_mask_channel"]]:
		for native_source:Dictionary in [plain,fixed_filter,filtered_argb]:
			var candidate:=native_source.duplicate(true)
			candidate.native_blend=family[0];candidate.blend=family[1]
			legacy_plan.commands[1]=candidate
			assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
			candidate["native_rgbx_raw_profile"]="bgi_16562_argb_to_rgbx"
			legacy_plan.commands[1]=candidate
			var candidate_result:=Plan.compile(legacy_plan,filter_packet.packet,11)
			assert(candidate_result.ok,str(candidate_result))
			if not candidate_result.draws.is_empty():
				var candidate_words:PackedInt32Array=candidate_result.draws[0].constants.to_int32_array()
				assert(candidate_words[22]&2==2 and candidate_words[22]>>8==16)
			else:assert(family[0]==0xc1)
			candidate.native_rgbx_raw_profile="foreign"
			assert(not Plan.compile(legacy_plan,filter_packet.packet,11).ok)
	print("NATIVE_PLAIN_CURRENT_RAW_MATRIX=PASS ALL22_ADDITIONAL_SELECTOR_FAMILIES CURRENT_PROFILE_ONLY")
	print("NATIVE_TRANSFORMED_CURRENT_RAW_MATRIX=PASS ALL22_ADDITIONAL_SELECTOR_FAMILIES BOTH_SOURCES CURRENT_PROFILE_ONLY")

	# Current perspective raw selector chooses direct only for 0/1/20
	# without active slots. Both genuine same-format temporaries retain
	# their actual native descriptor format through the final router.
	for perspective_format:int in [1,2]:
		for has_slots:bool in [false,true]:
			for family:Array in [[0,"legacy_rgb_alpha7"],[1,"legacy_rgb_alpha7"],[0x20,"legacy_rgb_alpha7"],
				[2,"legacy_rgbx_arithmetic"],[3,"legacy_rgbx_arithmetic"],[4,"legacy_rgbx_arithmetic"],[6,"legacy_rgbx_arithmetic"],
				[7,"legacy_rgbx_arithmetic"],[8,"legacy_rgbx_arithmetic"],[9,"legacy_rgbx_arithmetic"],
				[0x21,"legacy_rgbx_arithmetic"],[0x22,"legacy_rgbx_arithmetic"],[0x23,"legacy_rgbx_arithmetic"],[0x24,"legacy_rgbx_arithmetic"],
				[0x25,"legacy_rgbx_arithmetic"],[0x26,"legacy_rgbx_arithmetic"],[0x27,"legacy_rgbx_arithmetic"],
				[5,"legacy_rgbx_fade"],[0xc0,"legacy_rgbx_fade"],[0xc1,"legacy_rgbx_fade"],
				[0x80,"legacy_rgbx_copy_interpolation"],[0xf0,"legacy_rgbx_copy_interpolation"],
				[0x40,"legacy_rgbx_mask_channel"],[0x41,"legacy_rgbx_mask_channel"],[0xff,"legacy_rgbx_mask_channel"]]:
				var projected_raw:=project.duplicate(true)
				projected_raw.blend=family[1];projected_raw.native_blend=family[0]
				projected_raw.native_bitmap_parameter=(3 if perspective_format==2 else 2) if family[0]==0xff else 27
				projected_raw.opacity=float(256-int(projected_raw.native_bitmap_parameter))/256.0
				projected_raw.native_rgbx_perspective.source_format=perspective_format
				var expected_direct:=not has_slots and int(family[0]) in [0,1,0x20]
				projected_raw.native_rgbx_perspective.direct=expected_direct
				if has_slots:projected_raw.native_rgbx_perspective["color_filters"]=filter_draw.native_rgbx_perspective.color_filters.duplicate(true)
				project_plan.commands[1]=projected_raw
				var selected_packet:Variant=filter_packet.packet if has_slots else project_packet.packet
				var compiled_project:=Plan.compile(project_plan,selected_packet,11)
				assert(compiled_project.ok,str(compiled_project))
				if perspective_format==2 and family[0]==0xc1:assert(compiled_project.draws.is_empty())
				else:
					var project_words:PackedInt32Array=compiled_project.draws[0].constants.to_int32_array()
					assert(project_words[9]==(2 if expected_direct else perspective_format))
					assert(project_words[23]==(14 if expected_direct else 16)+perspective_format)
				projected_raw.native_rgbx_perspective.direct=not expected_direct
				assert(not Plan.compile(project_plan,selected_packet,11).ok)
				if perspective_format==1 and family[0]==0xff:
					projected_raw.native_rgbx_perspective.direct=false
					projected_raw.native_bitmap_parameter=3;projected_raw.opacity=253.0/256.0
					assert(not Plan.compile(project_plan,selected_packet,11).ok)
	print("NATIVE_PERSPECTIVE_CURRENT_RAW_MATRIX=PASS ALL25_SELECTOR_FAMILIES BOTH_FORMATS_DIRECT_TEMP_FILTER_AND_HIDDEN_LANE_REFUSAL")

	print("NATIVE_PLAIN_ARGB_FILTER_PLAN=PASS EXACT_CLIP_IDENTITY_DETERMINISTIC_FIRST_SLOT_NEGATIVES")
	print("NATIVE_FIXED16_COLOR_FILTER_PLAN=PASS SHARED_FILTER_PACKET_RGB1_ARGB2_INTERMEDIATE_ONLY_COUNT_ALIAS_FOREIGN_NEGATIVES")
	print("NATIVE_PERSPECTIVE_COLOR_FILTER_PLAN=PASS SIXTEEN_ORDERED_INTEGER_RECORDS_FOREIGN_ALIAS_COUNT_KIND_ORDER_NEGATIVES")
	print("NATIVE_PERSPECTIVE_DUAL_PLAN=PASS LIVE_RGB1_SOURCE_ROLES_ALIAS_FORMAT_MIX_AND_FOREIGN_NEGATIVES")
	print("NATIVE_PERSPECTIVE_DEFORM_PLAN=PASS SHARED_SIGNED_Q16_VIRTUAL_EXTENT_FOREIGN_ALIAS_MISSING_NEGATIVES")
	print("NATIVE_PERSPECTIVE_PLAN=PASS EXACT_REFERENCE_BOUNDED_ROW_FLOATS_RAW_SOURCE_AND_INTERMEDIATE_CLIP_NEGATIVES")
	print("NATIVE_MASK_PLAN=PASS FORMAT3 OWNER COEFFICIENT_EXTENT INTEGER_CLIP NEGATIVES")
	legacy.opacity = 0.0
	legacy.native_bitmap_parameter=256
	legacy_plan.commands[1] = legacy
	assert(Plan.compile(legacy_plan,packet,11).ok and Plan.compile(legacy_plan,packet,11).draws.is_empty())
	print("LEGACY_RGB_ALPHA7_PLAN=PASS INTEGER_CLIP SOURCE_OWNER QUANTIZED_COVERAGE UNSUPPORTED_REFUSED")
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
