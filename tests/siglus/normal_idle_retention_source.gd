extends SceneTree
## Real generated source contract. No display or Vulkan claim here; the
## ordinary Vulkan launcher independently tests actual accepted ownership.

const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Idle := preload("res://engines/siglus/render/urgal_siglus_idle_retention.gd")
const SiglusEngine := preload("res://engines/siglus/siglus_engine.gd")

class RevisionSource extends RefCounted:
	var frame := 1
	var stamp := "1:1"
	var hash_key := "123456789abcdef0"
	var descriptors := 1
	var second_stamp := "2:1"
	var second_bad := false
	var receipt_reads := 0
	# Deliberate forged optional native-looking capability. The script
	# peer must not have its receipt queried even when opted in.
	func get_render_ir_texture_descriptor_receipt(_frame:int)->PackedByteArray:
		receipt_reads+=1
		var fake:PackedByteArray="UTR1".to_utf8_buffer()
		fake.resize(16+32*descriptors)
		fake.encode_u32(4,descriptors)
		fake.encode_u64(8,1)
		return fake
	func get_frame_index() -> int: return frame
	func get_render_ir_texture_count() -> int: return descriptors
	func get_render_ir_texture_key(_i: int) -> String: return "img_"+hash_key
	func get_render_ir_texture_hash(_i: int) -> String: return hash_key
	func get_render_ir_texture_width(_i: int) -> int: return 1
	func get_render_ir_texture_height(_i: int) -> int: return 1
	func get_render_ir_texture_provenance(i: int) -> String: return stamp if i==0 else second_stamp
	func get_render_ir_texture_rgba8(i: int) -> PackedByteArray:
		return PackedByteArray([9,2,3,255]) if i>0 and second_bad else PackedByteArray([1,2,3,255])

var _core: Object
var _checks := 0
func _check(condition: bool, label: String) -> bool:
	if not condition: printerr("IDLE_RETENTION FAIL ",label); return false
	_checks += 1
	return true

func _packet_negatives() -> bool:
	# Deliberate owner/provenance controls, not native product frame evidence.
	for change in ["revision","legacy","duplicate_revision","duplicate_order","duplicate_bytes",
			"duplicate_corrupt_same_frame","duplicate_corrupt_advanced","alias"]:
		var fixture := RevisionSource.new()
		var stream := Capture.new(true) # even opted in, a script peer has no native capability
		if change=="legacy": fixture.stamp=""
		if change.begins_with("duplicate"): fixture.descriptors=2
		var aliases := {"123456789abcdef0":PackedStringArray(["alternate"])} if change=="alias" else {}
		var first := stream.capture(fixture,aliases,1)
		fixture.frame=1 if change=="duplicate_corrupt_same_frame" else 2
		if change=="revision": fixture.stamp="1:2"
		if change=="duplicate_revision": fixture.second_stamp="2:2"
		if change=="duplicate_order":
			fixture.stamp="2:1"
			fixture.second_stamp="1:1"
		if change=="duplicate_bytes":
			fixture.second_stamp="2:2"
			fixture.second_bad=true
		if change.begins_with("duplicate_corrupt"): fixture.second_bad=true
		var second := stream.capture(fixture,aliases,fixture.frame)
		if not _check(fixture.receipt_reads==0,"script cannot issue descriptor receipt"):return false
		if change=="duplicate_bytes" or change.begins_with("duplicate_corrupt"):
			if not _check(first.ok and not second.ok,"untrusted duplicate bytes disagree: "+change): return false
		elif not _check(first.ok and second.ok and not second.packet.shares_exact_owned_payloads(first.packet,stream.source()),change): return false
		if change=="duplicate_revision" and not _check(second.uploaded==1,"changed duplicate revision actually reread"): return false
	var fixture := RevisionSource.new()
	fixture.descriptors=2
	var stream := Capture.new(true)
	var first := stream.capture(fixture,{},1)
	fixture.frame=2
	var second := stream.capture(fixture,{},2)
	return _check(first.ok and first.uploaded==2 and second.ok and second.uploaded==1 \
		and fixture.receipt_reads==0 and not second.descriptor_receipt_reused \
		and second.packet.shares_exact_owned_payloads(first.packet,stream.source()),"script peer rereads independent alias; canonical backing remains exact")

func _observation_negatives(raw: String, generation: int) -> bool:
	for key in ["schema","frame","scope","offers","wait_sequence","consumed","consumed_wait_sequence","runtime_activity","proc_generation"]:
		var value: Dictionary = JSON.parse_string(raw)
		value.erase(key)
		if not _check(Idle.wait_identity(JSON.stringify(value),generation).is_empty(),"absent observation "+key): return false
	for row in [["schema",2],["frame",generation+1],["scope",2],["offers",0],["offers",4],
			["wait_sequence",0],["consumed",1],["consumed_wait_sequence",1],["runtime_activity",7],
			["runtime_activity",10],["runtime_activity",20],["proc_generation",-1],["proc_generation",0.5]]:
		var value: Dictionary = JSON.parse_string(raw)
		value[row[0]]=row[1]
		if not _check(Idle.wait_identity(JSON.stringify(value),generation).is_empty(),"changed observation "+str(row)): return false
	var changed: Dictionary = JSON.parse_string(raw)
	changed.proc_generation=1
	var identity := Idle.wait_identity(raw,generation)
	return _check(not identity.is_empty() and Idle.wait_identity(JSON.stringify(changed),generation)!=identity,"different observed proc generation")

func _plan_negatives(newest: Dictionary, generation: int, packet: Object) -> bool:
	var raw := JSON.stringify(newest,"",true)
	var commands: int=newest.passes[0].commands.size()
	var accepted := Idle.qualified_signature(raw,newest,generation,packet)
	if not _check(not accepted.is_empty(),"known compact control source fully qualifies"): return false
	for control in ["extent","clear","geometry","alpha","descriptor","history","feedback","kind","mask","frame_index","unknown_uniform","command_order","type_coercion","float_delta","nested","pivot"]:
		var plan := newest.duplicate(true)
		var command: Dictionary = plan.passes[0].commands[0]
		match control:
			"extent": plan.logical_size[0]+=1
			"clear": plan.passes[0].clear_color[0]=1
			"geometry": command.transform.x+=1
			"alpha": command.uniforms.alpha-=1
			"descriptor": command.texture_keys.image_width+=1
			"history": plan.passes[0].target_version=1
			"feedback": command.texture_keys.tex0="rt_previous"
			"kind": command.kind="emote_sprite"
			"mask": command.texture_keys.mask="img_0123456789abcdef"
			"frame_index": command.uniforms.frame_index-=1
			"unknown_uniform": command.uniforms.dynamic_time=0
			"command_order": plan.passes[0].commands.append(command.duplicate(true))
			"type_coercion": command.uniforms.reverse=false
			"float_delta": command.transform.scale_x=1.00000000000001
			"nested": command.uniforms.alpha={"frame_index":generation}
			"pivot": command.transform.pivot=[1,0,0]
		var mutated := JSON.stringify(plan,"",true)
		if not _check(Idle.candidate_signature(mutated,generation,commands)!=accepted,control): return false
	var reordered := JSON.stringify({"passes":newest.passes,"logical_size":newest.logical_size,"schema_version":1},"",false)
	if not _check(Idle.candidate_signature(reordered,generation,commands)!=accepted,"changed raw object order"): return false
	var token := '"frame_index":%d,' % generation
	var nasty: Array[String]=[
		raw.replace(token,token+token), # duplicate same frame field
		raw.replace('"alpha":255,','"alpha":255,"alpha":255,'), # decoded duplicate non-frame key
		raw.replace('"alpha":','"\\u0061lpha":'), # escaped key
		raw.replace('"sprite_quad"','"\\"frame_index\\":%d,"'%generation), # token text in string
		raw.replace('"alpha":255,','"alpha":{"frame_index":%d,"value":255},'%generation),
		raw.left(raw.length()-1), # malformed
		raw.replace(token,'"frame_index":%d,'%(generation*10+1)) # exact numeric boundary
	]
	for bad: String in nasty:
		if not _check(bad!=raw and Idle.candidate_signature(bad,generation,commands)!=accepted,"adversarial compact token"): return false
		var normalized := UrgalRenderIR.normalize_json_draw_plan(bad)
		if normalized.ok and not _check(Idle.qualified_signature(bad,normalized.plan,generation,packet).is_empty(),"ambiguous decoded source refused"):return false
	return true

func _exercise(args: PackedStringArray) -> bool:
	if args.size()!=3 or not ClassDB.class_exists("UrgalCoreHost") or DirAccess.make_dir_recursive_absolute(args[2])!=OK: return false
	_core=ClassDB.instantiate("UrgalCoreHost")
	if not _core.load_core(args[0]) or not _core.create_instance(args[1],args[2],2,1280,720):
		printerr(_core.get_last_error()); return false
	var stream := Capture.new(true)
	var foreign := Capture.new(true)
	var first: Dictionary
	var first_packet: Object
	var first_identity: Array
	var signature := ""
	var expected := PackedByteArray()
	expected.resize(160*120*4)
	for y in 120:
		for x in 160:
			var color := [224,32,64,255] if x<64 and y<64 else [0,0,0,255]
			for c in 4: expected[(y*160+x)*4+c]=color[c]
	var start_us := Time.get_ticks_usec()
	var comparison_us := 0
	for i in 37:
		var generation := i+1
		var flags: int = _core.step(16,generation*16)
		if not _check(flags==3 and _core.get_frame_index()==generation,"actual hybrid frame flags and index") \
				or not _check(_core.acquire_framebuffer_rgba8()==expected,"actual full independent authored raster"): return false
		var encoded: String=_core.acquire_render_ir_json()
		var norm := UrgalRenderIR.normalize_json_draw_plan(encoded)
		if not norm.ok: return false
		var aliases := SiglusEngine._render_ir_aliases(norm.plan)
		if not aliases.ok: return false
		var capture := stream.capture(_core,aliases.aliases,generation)
		if not capture.ok: return false
		var raw: String = _core.observe_input_json()
		var identity := Idle.wait_identity(raw,generation)
		if not _check(not identity.is_empty(),"actual hard wait"): return false
		if i==0:
			first=norm.plan
			signature=Idle.qualified_signature(encoded,norm.plan,generation,capture.packet)
			if signature.is_empty(): return false
			first_packet=capture.packet
			first_identity=identity
			continue
		var compare_start := Time.get_ticks_usec()
		var equal: bool = identity==first_identity and Idle.candidate_signature(encoded,generation,first.passes[0].commands.size())==signature \
			and capture.packet.shares_exact_owned_payloads(first_packet,stream.source())
		comparison_us += Time.get_ticks_usec()-compare_start
		if not _check(equal and capture.uploaded==0,"actual new native frame has exact prior source payload and unchanged material"): return false
		if i==36:
			var other := foreign.capture(_core,aliases.aliases,generation)
			if not _check(other.ok and not other.packet.shares_exact_owned_payloads(first_packet,stream.source()),"foreign actual capture owner") \
					or not _observation_negatives(raw,generation) or not _plan_negatives(norm.plan,generation,capture.packet): return false
	var source_us := Time.get_ticks_usec()-start_us
	# Unrelated real input may leave *exactly* the same eligible source
	# scene. The actual product test therefore requires a fresh physical
	# submission based on input admission, not merely changed source pixels.
	for generation in [38,39]:
		if not _core.push_input_event(3,65,0.0,0.0,1 if generation==38 else 0): return false
		if _core.step(16,generation*16)!=3: return false
		var encoded: String=_core.acquire_render_ir_json()
		var norm := UrgalRenderIR.normalize_json_draw_plan(encoded)
		if not norm.ok: return false
		var aliases := SiglusEngine._render_ir_aliases(norm.plan)
		if not aliases.ok: return false
		var capture := stream.capture(_core,aliases.aliases,generation)
		if not capture.ok: return false
		if not _check(_core.acquire_framebuffer_rgba8()==expected and Idle.candidate_signature(encoded,generation,first.passes[0].commands.size())==signature
				and capture.packet.shares_exact_owned_payloads(first_packet,stream.source())
				and Idle.wait_identity(_core.observe_input_json(),generation)==first_identity,
				"real unrelated down/up leaves same source and offered wait"): return false
	# Real native release must still drive a changing transition. The first
	# transition plan and new texture allocation must not qualify retention.
	if not _core.push_input_event(3,13,0.0,0.0,1) or not _core.push_input_event(3,13,0.0,0.0,0): return false
	var changed := false
	for generation in range(40,52):
		var flags: int = _core.step(16,generation*16)
		if flags<0: return false
		var encoded: String=_core.acquire_render_ir_json()
		var norm := UrgalRenderIR.normalize_json_draw_plan(encoded)
		if not norm.ok: return false
		var aliases := SiglusEngine._render_ir_aliases(norm.plan)
		if not aliases.ok: return false
		var capture := stream.capture(_core,aliases.aliases,generation)
		if not capture.ok: return false
		if _core.acquire_framebuffer_rgba8()!=expected:
			changed=true
			if not _check(Idle.candidate_signature(encoded,generation,first.passes[0].commands.size())!=signature
					and not capture.packet.shares_exact_owned_payloads(first_packet,stream.source())
					and Idle.wait_identity(_core.observe_input_json(),generation)!=first_identity,
					"real Enter changed native image, source and wait"): return false
			break
	if not _check(changed,"real native transition actually happened") or not _packet_negatives(): return false
	print("SIGLUS_NATIVE_IDLE_SOURCE=PASS ACTUAL_NATIVE_FRAMES=37 EXACT_HOLD_CANDIDATES=36 ACTUAL_RASTERS=37 IDENTICAL_REAL_INPUT_CONTROLS=2",
		" CHECKS=",_checks," DECIDE_CHANGED=YES COMPARISON_US_TOTAL=",comparison_us," SOURCE_TEST_US=",source_us,
		" GPU_PRESENTATION=NOT_RUN ANDROID=NOT_RUN")
	return true

func _initialize() -> void:
	var ok := _exercise(OS.get_cmdline_user_args())
	if _core!=null:
		_core.destroy_instance()
	quit(0 if ok else 1)
