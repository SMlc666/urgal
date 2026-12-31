extends SceneTree

## The actual native IR adapter must construct a legal owned resident handoff
## from its real C ABI/GDExtension snapshot, not from a dictionary authored
## by a Godot fixture. This admission test never asserts headless GPU pixels.
const NativeEngine := preload("res://engines/ethornell/ethornell_engine.gd")
const Plan := preload("res://addons/urgal_core/render/urgal_affine_draw_plan.gd")
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Session := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const Renderer := preload("res://addons/urgal_core/render/urgal_affine_rd_renderer.gd")
const Work := preload("res://addons/urgal_core/render/urgal_native_bitmap_work.gd")
const Timed := preload("res://tests/ethornell/timed_native_transition.gd")

# Actual GDExtension marshaling/negotiation, independent source-only
# provider. Hardware execution is independently gated by the ordinary
# launcher and main-device resident tests, never synthesized here.
class GeneratedWorkProvider extends RefCounted:
	var calls:=0
	var valid:=true
	var stateless:=false
	var capture:=Capture.new()
	func execute_native_bitmap_work(kind:int,id:int,frame:int,width:int,height:int,plan_json:String,rows_json:String,payload:PackedByteArray)->PackedByteArray:
		calls+=1
		if id!=calls or frame!=2 or width!=800 or height!=600:
			valid=false;return PackedByteArray()
		var out:=Image.create(width,height,false,Image.FORMAT_RGBA8)
		if calls==1:
			var plan:Variant=JSON.parse_string(plan_json)
			var descriptors:Variant=JSON.parse_string(rows_json)
			if kind!=2 or not descriptors is Array or descriptors.size()!=1 or payload.size()!=width*height*4:
				valid=false;return PackedByteArray()
			var source:=Work.Source.new()
			source.generation=frame;source.descriptors=descriptors;source.payload=payload
			var packet:=capture.capture_bitmap_work(source,frame)
			var expected_op:="native_rgbx_prefix_gradient" if stateless else "native_rgbx_prefix_feedback"
			var expected_first:=PackedByteArray([90,44,200,255] if stateless else [40,68,100,255])
			if not packet.ok or not Plan.compile(plan,packet.packet,frame).ok or plan.commands.size()!=3 \
					or plan.commands[2].get("op")!=expected_op or payload.slice(0,4)!=expected_first \
					or (stateless and (not plan.feedback_owners.is_empty() or plan.commands[2].get("radius")!=3)) \
					or (not stateless and plan.commands[2].get("alpha")!=128):
				valid=false;return PackedByteArray()
			if stateless:return Timed._bitmap_priority_expected(2,1,true)
			out.fill(Color8(30,51,75))
		elif calls==2 and kind==1 and plan_json=="" and rows_json=="[]" and payload.is_empty():
			if stateless:return Timed._bitmap_priority_expected(3,1,true)
			out.fill(Color8(20,34,50))
		else:
			valid=false;return PackedByteArray()
		return out.get_data()

func _actual_bitmap_work(core:String,game:String,stateless:=false)->bool:
	var host:Object=ClassDB.instantiate("UrgalCoreHost")
	if host==null or not host.load_core(core) or not host.create_instance(game,"",1,800,600):
		printerr("Native work host creation refused ",host.get_last_error() if host!=null else "no host")
		return false
	var provider:=GeneratedWorkProvider.new()
	provider.stateless=stateless
	var enabled:bool=host.enable_host_bitmap_work(provider)
	var duplicate:bool=host.enable_host_bitmap_work(provider)
	var first:int=host.step(16,16)
	var second:int=host.step(16,32) if first>=0 else -1
	var ok:=enabled and not duplicate and first>=0 and bool(first&NativeEngine.IR_DIRTY) \
		and second>=0 and bool(second&NativeEngine.IR_DIRTY) and provider.valid and provider.calls==2
	if not ok: printerr("Native work callback failed admission ",[enabled,duplicate,first,second,provider.valid,provider.calls],host.get_last_error())
	if ok:
		var redrawn_json:String=host.acquire_render_ir_json()
		var redrawn:PackedByteArray=host.get_render_ir_texture_rgba8(0)
		var expected:=Image.create(800,600,false,Image.FORMAT_RGBA8)
		expected.fill(Color8(30,51,75))
		var redraw_ok:=redrawn==(Timed._bitmap_priority_expected(2,1,true) if stateless else expected.get_data())
		var third:int=host.step(16,48)
		expected.fill(Color8(20,34,50))
		var retained_json:String=host.acquire_render_ir_json()
		var retained:PackedByteArray=host.get_render_ir_texture_rgba8(0)
		ok=redraw_ok and not redrawn_json.is_empty() and not retained_json.is_empty() and third>=0 and bool(third&NativeEngine.IR_DIRTY) and retained==(Timed._bitmap_priority_expected(3,1,true) if stateless else expected.get_data())
		if not ok: printerr("Native work next bitmap differs ",[redrawn.size(),redrawn.slice(0,4),third,retained.size(),retained.slice(0,4)],host.get_last_error())
	host.destroy_instance()
	if ok: print("ETHORNELL_NATIVE_STATELESS_BITMAP_GDEXT=PASS ACTUAL_CALLBACK_PACKETS RELEASED_PRIOR GPU_NOT_RUN" if stateless else "ETHORNELL_NATIVE_BITMAP_WORK_GDEXT=PASS ACTUAL_CALLBACK_PACKETS EXACT_NEXT_TEXTURE GPU_NOT_RUN")
	return ok

class PlainRetainedProvider extends RefCounted:
	var calls:=0
	func execute_native_bitmap_work(kind:int,id:int,frame:int,width:int,height:int,plan_json:String,rows_json:String,payload:PackedByteArray)->PackedByteArray:
		calls+=1
		if calls!=1 or kind!=1 or id!=1 or frame!=2 or width!=800 or height!=600 \
				or not plan_json.is_empty() or rows_json!="[]" or not payload.is_empty():return PackedByteArray()
		var out:=Image.create(width,height,false,Image.FORMAT_RGBA8)
		out.fill(Color8(40,68,100))
		return out.get_data()

func _actual_plain_retained(core:String,game:String)->bool:
	var host:Object=ClassDB.instantiate("UrgalCoreHost")
	if host==null or not host.load_core(core) or not host.create_instance(game,"",1,800,600):return false
	var provider:=PlainRetainedProvider.new()
	var ok:bool=host.enable_host_bitmap_work(provider)
	var first:int=host.step(16,16) if ok else -1
	var next:int=host.step(16,32) if first>=0 else -1
	ok=ok and first>=0 and bool(first&NativeEngine.IR_DIRTY) and next>=0 and bool(next&NativeEngine.IR_DIRTY) and provider.calls==1
	if ok:
		var encoded:String=host.acquire_render_ir_json()
		var pixels:PackedByteArray=host.get_render_ir_texture_rgba8(0)
		var expected:=Image.create(800,600,false,Image.FORMAT_RGBA8)
		expected.fill(Color8(40,68,100))
		ok=not encoded.is_empty() and pixels==expected.get_data()
	host.destroy_instance()
	if ok:print("ETHORNELL_NATIVE_PLAIN_RETAINED_GDEXT=PASS EXACT_PRIOR_NOT_CURRENT_SOURCE GPU_NOT_RUN")
	return ok

class BackgroundWorkProvider extends RefCounted:
	var calls:=0
	var family:int
	var capture:=Capture.new()
	func execute_native_bitmap_work(kind:int,id:int,frame:int,width:int,height:int,plan_json:String,rows_json:String,payload:PackedByteArray)->PackedByteArray:
		calls+=1
		if calls!=1 or kind!=2 or id!=1 or frame!=2 or width!=800 or height!=600:return PackedByteArray()
		var plan:Variant=JSON.parse_string(plan_json)
		var rows:Variant=JSON.parse_string(rows_json)
		var descriptors:=4 if family==10 else (2 if family in [3,8,9,11] else (3 if family==4 else 1))
		var commands:=5 if family==10 else (3 if family in [8,9,11] else 2)
		if not rows is Array or rows.size()!=descriptors:return PackedByteArray()
		var source:=Work.Source.new()
		source.generation=frame;source.descriptors=rows;source.payload=payload
		var packet:=capture.capture_bitmap_work(source,frame)
		if not packet.ok:return PackedByteArray()
		var compiled:=Plan.compile(plan,packet.packet,frame)
		if not compiled.ok or plan.commands.size()!=commands or not plan.feedback_owners.is_empty():
			printerr("Generated background work plan rejected: ",compiled.get("error","unexpected command count/feedback"))
			return PackedByteArray()
		if family==2 and plan.commands[1].native_rgbx_horizontal_filter.get("level")!=3:return PackedByteArray()
		if family==3 and plan.commands[1].native_rgbx_displacement.get("level")!=128:return PackedByteArray()
		if family==4 and plan.commands[1].native_rgbx_vector_sample.get("kind")!="background_vector":return PackedByteArray()
		if family in [5,6] and plan.commands[1].native_rgbx_fixed16_sample.get("kind")!="background_fixed16":return PackedByteArray()
		if family==7 and plan.commands[1].native_rgbx_mosaic.get("level")!=26:return PackedByteArray()
		if family in [8,9] and (plan.commands[1].native_blend!=128 or plan.commands[1].native_bitmap_parameter!=0
			or plan.commands[1].native_bitmap_format!=1 or plan.commands[2].native_blend!=(240 if family==8 else 1)
			or plan.commands[2].native_bitmap_parameter!=128 or plan.commands[2].native_bitmap_format!=1):return PackedByteArray()
		if family==12 and (plan.commands[1].native_rgbx_fixed16_sample.get("kind")!="backml_fixed16"
			or int(plan.commands[1].native_rgbx_fixed16_sample.start[0])!=0
			or int(plan.commands[1].native_rgbx_fixed16_sample.start[1])!=0
			or plan.commands[1].native_bitmap_parameter!=128 or plan.commands[1].native_blend!=192):
			return PackedByteArray()
		if family==11 and (plan.commands[1].blend!="replace"
			or plan.commands[2].native_rgbx_fixed16_sample.get("kind")!="backml_direct_fixed16"
			or int(plan.commands[2].native_rgbx_fixed16_sample.start[0])!=0
			or int(plan.commands[2].native_rgbx_fixed16_sample.start[1])!=0
			or plan.commands[2].native_bitmap_parameter!=128):return PackedByteArray()
		if family==10:
			for role in plan.commands.slice(1):
				if role.blend!="replace":return PackedByteArray()

		return Timed._bitmap_background_expected(2,family)

func _actual_background_work(core:String,game:String,family:int)->bool:
	var host:Object=ClassDB.instantiate("UrgalCoreHost")
	if host==null or not host.load_core(core) or not host.create_instance(game,"",1,800,600):return false
	var provider:=BackgroundWorkProvider.new();provider.family=family
	var ok:bool=host.enable_host_bitmap_work(provider)
	var first:int=host.step(16,16) if ok else -1
	var next:int=host.step(16,32) if first>=0 else -1
	ok=ok and first>=0 and bool(first&NativeEngine.IR_DIRTY) and next>=0 and bool(next&NativeEngine.IR_DIRTY) and provider.calls==1
	if ok:
		var encoded:String=host.acquire_render_ir_json()
		var pixels:PackedByteArray=host.get_render_ir_texture_rgba8(0)
		ok=not encoded.is_empty() and pixels==Timed._bitmap_background_expected(2,family)
	host.destroy_instance()
	if ok:print("ETHORNELL_NATIVE_BACKGROUND_WORK_GDEXT=PASS FAMILY=%d EXACT_SOURCE_PLAN_AND_NEXT_TEXTURE GPU_NOT_RUN"%family)
	return ok

func _initialize() -> void:
	call_deferred("_run")


func _close_session(session: Session) -> bool:
	if not session.begin_close(): return false
	var deadline := Time.get_ticks_msec()+3000
	while Time.get_ticks_msec()<deadline:
		var receipt := session.poll_close()
		if not receipt.is_empty(): return receipt.get("ok",false)
		await process_frame
	return false


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()==3 and args[2].begins_with("bitmap-background-") and args[2].trim_prefix("bitmap-background-") in ["0","1","2","3","4","5","6","7","8","9","10","11","12"]:
		quit(0 if _actual_background_work(args[0],args[1],int(args[2].trim_prefix("bitmap-background-"))) else 1)
		return
	if args.size()==3 and args[2]=="bitmap-retained":
		quit(0 if _actual_plain_retained(args[0],args[1]) else 1)
		return
	if args.size()==3 and args[2] in ["bitmap-work","bitmap-stateless"]:
		quit(0 if _actual_bitmap_work(args[0],args[1],args[2]=="bitmap-stateless") else 1)
		return
	if args.size()!=2:
		printerr("Expected real native core and authored BGI root")
		quit(2); return
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	if host==null or not host.load_core(args[0]) or host.get_core_name()!="urgal_ethornell_core" \
			or not host.exclude_base_resource("patches/blue") or not host.create_instance(args[1],"",1,800,600):
		printerr("Actual native IR admission fixture refused")
		quit(1); return
	var engine := NativeEngine.new()
	engine.core_host=host
	engine.framebuffer=Framebuffer.new()
	root.add_child(engine.framebuffer)
	engine._texture_capture=Capture.new()
	engine._resident=Session.new(engine.framebuffer,func(): return Renderer.new(),engine._texture_capture.source())
	var flags := int(host.step(16,16))
	var generation := int(host.get_frame_index())
	var requested := engine.request_native_frame_capture()
	var queued := engine._queue_native_affine() if requested and flags&NativeEngine.IR_DIRTY and generation>0 else {"ok":false,"error":"Actual native IR frame/request absent"}
	var ok := bool(queued.get("ok",false))
	if not ok:
		printerr("ACTUAL_NATIVE_HANDOFF_REFUSED ",queued.get("error","unknown"))
	var other: Session
	if ok:
		# Inspect only the actual immutable accepted plan and packet; do not
		# advance the VM or synthesize a render receipt.
		var pending: Dictionary=engine._resident._pending
		var packet = pending.get("packet")
		var plan: Dictionary=pending.get("plan",{})
		ok=engine._resident.is_pending() and pending.get("generation")==generation \
			and engine._capture_generation==generation and packet!=null \
			and packet.native_frame_index()==generation and packet.belongs_to(engine._texture_capture.source()) \
			and plan.get("logical_size")==[800,600] and plan.is_read_only()
		# Compile the actual immutable native packet independently of a
		# display or fake renderer; ordinary hardware proof remains separate.
		ok=ok and Plan.compile(plan,packet,generation).ok
		if ok:
			var rejected_display := Framebuffer.new()
			root.add_child(rejected_display)
			other=Session.new(rejected_display,func(): return Renderer.new(),engine._texture_capture.source())
			var malformed: Dictionary=plan.duplicate(true)
			malformed.erase("logical_size")
			malformed[&"logical_size"]=[800,600] # The actual old dynamic StringName bug.
			ok=not other.submit_owned(malformed,packet,generation) \
				and not other.submit_owned(plan,packet,generation+1) and not other.is_pending()
			rejected_display.queue_free()
	var closed := await _close_session(engine._resident)
	if other!=null:
		closed=(await _close_session(other)) and closed
	engine._resident=null
	engine._texture_capture=null
	engine.framebuffer.queue_free()
	engine.framebuffer=null
	host.destroy_instance()
	engine.core_host=null
	if ok and closed:
		print("ETHORNELL_NATIVE_AFFINE_HANDOFF=PASS ACTUAL_GDEXT_IR SAME_OWNER_GENERATION STRING_KEY_REQUIRED WRONG_GENERATION_REFUSED GPU_NOT_RUN")
	else:
		printerr("Actual native affine handoff did not pass")
	quit(0 if ok and closed else 1)
