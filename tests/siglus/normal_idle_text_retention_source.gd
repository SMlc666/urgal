extends SceneTree
## Actual native generated MWND source, independent complete CPU raster.
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Idle := preload("res://engines/siglus/render/urgal_siglus_idle_retention.gd")
const SiglusEngine := preload("res://engines/siglus/siglus_engine.gd")
const DT := 128

func _exercise(library: String, game: String, saves: String, reference: String, scope: int) -> bool:
	if DirAccess.make_dir_recursive_absolute(saves)!=OK: return false
	var core: Object=ClassDB.instantiate("UrgalCoreHost")
	if not core.load_core(library) or not core.create_instance(game,saves,2,800,600):
		printerr(core.get_last_error()); return false
	var ok := _source(core,reference,scope)
	core.destroy_instance()
	return ok

func _source(core: Object, reference: String, scope: int) -> bool:
	var stream := Capture.new()
	var first_packet: Object
	var first_pixels := PackedByteArray()
	var first_wait: Array
	var signature := ""
	var first_generation := 0
	var held := 0
	var capture_us := 0
	var compare_us := 0
	var parse_us := 0
	var qualify_us := 0
	var initial_qualify_us := 0
	var fast_us := 0
	for generation in range(1,81):
		var flags: int = core.step(DT,generation*DT)
		if flags!=3 or core.get_frame_index()!=generation: return false
		var raw: String = core.observe_input_json()
		var obs: Variant = JSON.parse_string(raw)
		if not obs is Dictionary: return false
		if int(obs.scope)!=scope:
			if first_generation>0: return false
			continue
		if int(obs.runtime_activity)!=(Idle.KEY_WAIT if scope==1 else 8): return false
		var start := Time.get_ticks_usec()
		var encoded: String = core.acquire_render_ir_json()
		var identity := Idle.wait_identity(raw,generation)
		if (scope==1)==identity.is_empty(): return false
		var packet: Dictionary
		var norm: Dictionary
		if first_generation==0:
			norm=UrgalRenderIR.normalize_json_draw_plan(encoded)
			if not norm.ok or norm.plan.logical_size!=[800,600] or norm.plan.passes[0].commands.size()!=219: return false
			var aliases := SiglusEngine._render_ir_aliases(norm.plan)
			if not aliases.ok or not aliases.aliases.is_empty(): return false
			packet=stream.capture(core,aliases.aliases,generation)
			if not packet.ok or packet.uploaded!=219:return false
			signature=Idle.qualified_signature(encoded,norm.plan,generation,packet.packet)
			if signature.is_empty(): return false
			initial_qualify_us=Time.get_ticks_usec()-start
		else:
			# Actual fast candidate source before any parsed plan exists.
			var before := Time.get_ticks_usec()
			var candidate:=Idle.candidate_signature(encoded,generation,219)
			compare_us+=Time.get_ticks_usec()-before
			before=Time.get_ticks_usec()
			packet=stream.capture(core,{},generation)
			capture_us+=Time.get_ticks_usec()-before
			before=Time.get_ticks_usec()
			if not packet.ok or packet.uploaded!=0 or candidate!=signature \
					or not packet.packet.shares_exact_owned_payloads(first_packet,stream.source()): return false
			compare_us+=Time.get_ticks_usec()-before
			fast_us+=Time.get_ticks_usec()-start
			# Independent ordinary parse+aliases+full qualification is
			# measured separately, never part of the fast candidate path.
			before=Time.get_ticks_usec()
			norm=UrgalRenderIR.normalize_json_draw_plan(encoded)
			if not norm.ok or norm.plan.passes[0].commands.size()!=219:return false
			var aliases:=SiglusEngine._render_ir_aliases(norm.plan)
			if not aliases.ok or not aliases.aliases.is_empty():return false
			parse_us+=Time.get_ticks_usec()-before
			before=Time.get_ticks_usec()
			if Idle.qualified_signature(encoded,norm.plan,generation,packet.packet)!=signature:return false
			qualify_us+=Time.get_ticks_usec()-before
		if packet.packet._descriptor_rows.size()!=219 or packet.packet.names().size()!=52:return false
		var pixels: PackedByteArray=core.acquire_framebuffer_rgba8()
		if pixels.size()!=800*600*4:return false
		if first_generation==0:
			first_generation=generation
			first_packet=packet.packet
			first_pixels=pixels
			first_wait=identity
			if scope==1:
				var out:=FileAccess.open(reference,FileAccess.WRITE)
				if out==null:return false
				out.store_buffer(pixels);out.close()
		else:
			if pixels!=first_pixels or identity!=first_wait:return false
			held+=1
		if held==12: break
	if held!=12: return false
	var changing_us:=0
	if scope==1:
		# Actual unrelated A down/up must not alter source bytes/wait;
		# the separate hosted actual scene still must physically present
		# both frames due to admitted input, not inferred pixel change.
		for down in [1,0]:
			var gen:int=core.get_frame_index()+1
			if not core.push_input_event(3,65,0.0,0.0,down) or core.step(DT,gen*DT)!=3:return false
			var raw_input:String=core.acquire_render_ir_json()
			var packet:=stream.capture(core,{},gen)
			if not packet.ok or packet.uploaded!=0 or not packet.packet.shares_exact_owned_payloads(first_packet,stream.source()) \
					or Idle.candidate_signature(raw_input,gen,219)!=signature \
					or Idle.wait_identity(core.observe_input_json(),gen)!=first_wait or core.acquire_framebuffer_rgba8()!=first_pixels:return false
		if not core.push_input_event(3,13,0.0,0.0,1) or not core.push_input_event(3,13,0.0,0.0,0):return false
		var generation:int=core.get_frame_index()+1
		if core.step(DT,generation*DT)<0:return false
		var start:=Time.get_ticks_usec()
		var raw:String=core.acquire_render_ir_json()
		if Idle.candidate_signature(raw,generation,219)==signature or Idle.wait_identity(core.observe_input_json(),generation)==first_wait:return false
		var changed:=UrgalRenderIR.normalize_json_draw_plan(raw)
		if not changed.ok:return false
		var aliases:=SiglusEngine._render_ir_aliases(changed.plan)
		if not aliases.ok:return false
		var packet:=stream.capture(core,aliases.aliases,generation)
		changing_us=Time.get_ticks_usec()-start
		if not packet.ok or core.acquire_framebuffer_rgba8()==first_pixels:return false
	print("SIGLUS_TEXT_IDLE_SOURCE=PASS SCOPE=",scope," FIRST_NATIVE_FRAME=",first_generation,
		" DESCRIPTORS=219 CANONICAL=52 EXACT_COMPLETE_RASTERS=13 NEW_RGBA_READS_AFTER_FIRST=0 ",
		"CAPTURE_US_12=",capture_us," COMPARE_US_12=",compare_us," FULL_FAST_US_12=",fast_us,
		" ORDINARY_PARSE_ALIASES_US_12=",parse_us," ADDITIONAL_COLD_QUALIFY_US_12=",qualify_us," COLD_FULL_US=",initial_qualify_us," EXACT_UNRELATED_INPUT_CONTROLS=",2 if scope==1 else 0," ACTUAL_ENTER_CHANGED_FULL_US=",changing_us," RETENTION_ADMISSION=",scope==1,
		" GPU_PRESENTATION=NOT_RUN")
	return true

# A genuine authored X_EVE animates a rectangle while the scenario is
# continuously blocked at exactly the same native hard DECIDE wait.
func _motion(library: String, game: String, saves: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(saves)!=OK:return false
	var core:Object=ClassDB.instantiate("UrgalCoreHost")
	if not core.load_core(library) or not core.create_instance(game,saves,2,160,120):return false
	var stream:=Capture.new()
	var prior_packet:Object
	var prior_signature:=""
	var prior_wait:Array=[]
	var same_after_motion:=0
	var changed:=0
	var ordinary_us:=0
	for i in 13:
		var generation:=i+1
		if core.step(16,generation*16)!=3:core.destroy_instance();return false
		var start:=Time.get_ticks_usec()
		var raw:String=core.acquire_render_ir_json()
		var probe:=Idle.candidate_signature(raw,generation,1)
		var norm:=UrgalRenderIR.normalize_json_draw_plan(raw)
		if not norm.ok: core.destroy_instance();return false
		var aliases:=SiglusEngine._render_ir_aliases(norm.plan)
		var packet:=stream.capture(core,aliases.aliases,generation)
		var wait:=Idle.wait_identity(core.observe_input_json(),generation)
		ordinary_us+=Time.get_ticks_usec()-start
		if not packet.ok or probe.is_empty() or wait.is_empty() or norm.plan.passes[0].commands.size()!=1:
			core.destroy_instance();return false
		var x:=mini(48,generation*8)
		if norm.plan.passes[0].commands[0].transform.x!=x:core.destroy_instance();return false
		var expected:=PackedByteArray()
		expected.resize(160*120*4)
		for y in 120:
			for px in 160:
				var color: Array=[224,32,64,255] if px>=x and px<x+64 and y<64 else [0,0,0,255]
				for c in 4:expected[(y*160+px)*4+c]=color[c]
		if core.acquire_framebuffer_rgba8()!=expected:core.destroy_instance();return false
		if i>0:
			if wait!=prior_wait or not packet.packet.shares_exact_owned_payloads(prior_packet,stream.source()):
				core.destroy_instance();return false
			if i<6:
				if probe==prior_signature:core.destroy_instance();return false
				changed+=1
			else:
				if probe!=prior_signature:core.destroy_instance();return false
				same_after_motion+=1
		if i==0 or i==6:
			if Idle.qualified_signature(raw,norm.plan,generation,packet.packet)!=probe:core.destroy_instance();return false
		prior_signature=probe
		prior_packet=packet.packet
		prior_wait=wait
	core.destroy_instance()
	print("SIGLUS_MOTION_SAME_WAIT_SOURCE=PASS NATIVE_RASTERS=13 CHANGING_SUCCESSORS=",changed,
		" REPEATED_AFTER_MOTION=",same_after_motion," FULL_SOURCE_SCAN_US_13=",ordinary_us,
		" EXPECTED_ACTUAL_GPU_PHYSICAL=7_THEN_RETAIN GPU_PRESENTATION=NOT_RUN")
	return changed==5 and same_after_motion==7


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var ok := args.size()==6 and _exercise(args[0],args[1],args[4].path_join("hard"),args[5],1)
	ok = ok and _exercise(args[0],args[2],args[4].path_join("message-key"),args[5],2)
	ok = ok and _motion(args[0],args[3],args[4].path_join("motion"))
	if not ok: printerr("Native text retention source failed")
	quit(0 if ok else 1)
