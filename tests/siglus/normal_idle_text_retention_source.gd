extends SceneTree
## Actual native generated MWND source, independent complete CPU raster.
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Idle := preload("res://engines/siglus/render/urgal_siglus_idle_retention.gd")
const SiglusEngine := preload("res://engines/siglus/siglus_engine.gd")
const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const Backend := preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")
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
	var stream := Capture.new(true)
	var default_stream := Capture.new()
	var default_packet: Object
	var default_alias_reads := -1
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
		var identity := Idle.frame_wait_identity(raw,generation,flags)
		if identity.is_empty(): return false
		var packet: Dictionary
		var norm: Dictionary
		if first_generation==0:
			norm=UrgalRenderIR.normalize_json_draw_plan(encoded)
			if not norm.ok or norm.plan.logical_size!=[800,600] or norm.plan.passes[0].commands.size()!=219: return false
			var aliases := SiglusEngine._render_ir_aliases(norm.plan)
			if not aliases.ok or not aliases.aliases.is_empty(): return false
			packet=stream.capture(core,aliases.aliases,generation)
			if not packet.ok or packet.uploaded!=219 or packet.descriptor_receipt_reused \
					or packet.packet._native_descriptor_receipt.size()!=16+219*32:return false
			signature=Idle.qualified_signature(encoded,norm.plan,generation,packet.packet)
			if signature.is_empty(): return false
			initial_qualify_us=Time.get_ticks_usec()-start
			# Actual authored full native page: quantify the production
			# window without adding the calculation to fast-path timing.
			var sources:Dictionary={}
			for name:String in packet.packet.names():sources[name]=packet.packet.entry(name)
			var groups:=0
			for cmd:Dictionary in norm.plan.passes[0].commands:
				var packed:=Renderer._pack_sprite_2d_rd_params(800,600,cmd,int(cmd.blend_state.blend_code),cmd.get("scissor_rect"),sources)
				if not packed.ok or packed.get("skip",false):return false
				var window:=Backend._sprite_dispatch_window(800,600,packed.params)
				groups+=ceili(float(window.size.x)/8.0)*ceili(float(window.size.y)/8.0)
			if groups!=3766:return false
			print("NATIVE_TEXT_SPRITE_WINDOWS=PASS SCOPE=",scope," ACTUAL_DRAWS=219 FULL_GROUPS=1642500 WINDOW_GROUPS=",groups,
				" GPU_TIMING=NOT_RUN")
			# Exact native repeat of the same acquired generation still
			# validates every separate allocation that shares a content key.
			# A separate capture owner cannot use the advancing-frame loan.
			var same_frame := Capture.new(true)
			var acquired := same_frame.capture(core,{},generation)
			var repeated := same_frame.capture(core,{},generation)
			var first_stamps := {}
			var expected_reads := 0
			for descriptor: Array in packet.packet._descriptor_rows:
				if not first_stamps.has(descriptor[0]): first_stamps[descriptor[0]]=descriptor[3]
				elif first_stamps[descriptor[0]]!=descriptor[3]: expected_reads+=1
			if not acquired.ok or not repeated.ok or acquired.descriptor_receipt_reused or repeated.descriptor_receipt_reused \
					or expected_reads<=0 or repeated.uploaded!=expected_reads \
					or repeated.packet.names()!=acquired.packet.names() \
					or repeated.packet.shares_exact_owned_payloads(acquired.packet,same_frame.source()): return false
			for name:String in repeated.packet.names():
				if repeated.packet.copy_rgba8(name)!=acquired.packet.copy_rgba8(name): return false
			var default_first := default_stream.capture(core,{},generation)
			if not default_first.ok or default_first.uploaded!=219: return false
			default_packet=default_first.packet
			default_alias_reads=expected_reads
		else:
			# Actual fast candidate source before any parsed plan exists.
			var before := Time.get_ticks_usec()
			var candidate:=Idle.candidate_signature(encoded,generation,219)
			compare_us+=Time.get_ticks_usec()-before
			before=Time.get_ticks_usec()
			packet=stream.capture(core,{},generation)
			capture_us+=Time.get_ticks_usec()-before
			before=Time.get_ticks_usec()
			if not packet.ok or packet.uploaded!=0 or not packet.descriptor_receipt_reused or candidate!=signature \
					or not is_same(packet.packet._descriptor_rows,first_packet._descriptor_rows) \
					or not is_same(packet.packet._bindings,first_packet._bindings) \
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
			if default_packet!=null:
				var default_next:=default_stream.capture(core,{},generation)
				if not default_next.ok or default_next.uploaded!=default_alias_reads or default_next.descriptor_receipt_reused \
						or not default_next.packet.shares_exact_owned_payloads(default_packet,default_stream.source()): return false
				for name:String in default_next.packet.names():
					if default_next.packet.copy_rgba8(name)!=packet.packet.copy_rgba8(name): return false
				print("NATIVE_DUPLICATE_OWNER=PASS SCOPE=",scope," DEFAULT_ADVANCING_REREADS=",default_alias_reads,
					" SAME_FRAME_REREADS=",default_alias_reads," OPTED_IN_ADVANCING_REREADS=",packet.uploaded,
					" EXACT_DESCRIPTOR_RECEIPT_REUSED=",packet.descriptor_receipt_reused)
				default_packet=null
				default_stream=null
		if packet.packet._descriptor_rows.size()!=219 or packet.packet.names().size()!=52:return false
		var pixels: PackedByteArray=core.acquire_framebuffer_rgba8()
		if pixels.size()!=800*600*4:return false
		if first_generation==0:
			first_generation=generation
			first_packet=packet.packet
			first_pixels=pixels
			first_wait=identity
			var out:=FileAccess.open(reference if scope==1 else reference+".message-key",FileAccess.WRITE)
			if out==null:return false
			out.store_buffer(pixels);out.close()
		else:
			if pixels!=first_pixels or identity!=first_wait:return false
			held+=1
		if held==12: break
	if held!=12: return false
	var changing_us:=0
	# Actual unrelated A down/up must remain the same offered visual;
	# the hosted device must nevertheless physically render both inputs.
	for down in [1,0]:
		var gen:int=core.get_frame_index()+1
		if not core.push_input_event(3,65,0.0,0.0,down) or core.step(DT,gen*DT)!=3:return false
		var raw_input:String=core.acquire_render_ir_json()
		var packet:=stream.capture(core,{},gen)
		if not packet.ok or packet.uploaded!=0 or not packet.packet.shares_exact_owned_payloads(first_packet,stream.source()) \
				or Idle.candidate_signature(raw_input,gen,219)!=signature \
				or Idle.wait_identity(core.observe_input_json(),gen)!=first_wait or core.acquire_framebuffer_rgba8()!=first_pixels:return false
	if scope==Idle.MESSAGE_KEY:
		# No invented free-click offer. A real motion is delivered, and
		# actual receipt still has only Enter, while forged pointer offers
		# on this actual observation must be refused.
		var gen:int=core.get_frame_index()+1
		if not core.push_input_event(0,0,400.0,100.0,0) or core.step(DT,gen*DT)!=3:return false
		var raw:String=core.observe_input_json()
		if Idle.wait_identity(raw,gen)!=first_wait or core.acquire_framebuffer_rgba8()!=first_pixels:return false
		var observation:Dictionary=JSON.parse_string(raw)
		for offers in [0,2,3]:
			var altered:=observation.duplicate()
			altered.offers=offers
			if not Idle.wait_identity(JSON.stringify(altered),gen).is_empty():return false
		if not Idle.frame_wait_identity(raw,gen,7).is_empty() or not Idle.frame_wait_identity(raw,gen,11).is_empty():return false
	if not core.push_input_event(3,13,0.0,0.0,1) or not core.push_input_event(3,13,0.0,0.0,0):return false
	var generation:int=core.get_frame_index()+1
	if core.step(DT,generation*DT)<0:return false
	var start:=Time.get_ticks_usec()
	var raw:String=core.acquire_render_ir_json()
	var consumed:Dictionary=JSON.parse_string(core.observe_input_json())
	if Idle.candidate_signature(raw,generation,219)==signature or Idle.wait_identity(core.observe_input_json(),generation)==first_wait:return false
	if int(consumed.consumed)!=1 or int(consumed.consumed_wait_sequence)!=int(first_wait[2]):return false
	var changed:=UrgalRenderIR.normalize_json_draw_plan(raw)
	if not changed.ok:return false
	var aliases:=SiglusEngine._render_ir_aliases(changed.plan)
	if not aliases.ok:return false
	var packet:=stream.capture(core,aliases.aliases,generation)
	changing_us=Time.get_ticks_usec()-start
	if not packet.ok or packet.descriptor_receipt_reused or core.acquire_framebuffer_rgba8()==first_pixels \
			or packet.packet.shares_exact_owned_payloads(first_packet,stream.source()):return false
	if scope==Idle.MESSAGE_KEY:
		# New genuine PAGE occurrence must develop its own wait sequence,
		# different exact complete source and new actual glyph allocations.
		var uploaded:int=packet.uploaded
		var new_wait:Array=[]
		for i in 30:
			generation+=1
			var flags:int=core.step(DT,generation*DT)
			if flags!=3:return false
			raw=core.acquire_render_ir_json()
			changed=UrgalRenderIR.normalize_json_draw_plan(raw)
			if not changed.ok:return false
			aliases=SiglusEngine._render_ir_aliases(changed.plan)
			if not aliases.ok:return false
			packet=stream.capture(core,aliases.aliases,generation)
			if not packet.ok:return false
			uploaded+=int(packet.uploaded)
			new_wait=Idle.frame_wait_identity(core.observe_input_json(),generation,flags)
			if not new_wait.is_empty():break
		if new_wait.is_empty() or new_wait[0]!=Idle.MESSAGE_KEY or int(new_wait[2])<=int(first_wait[2]) \
				or uploaded<=0 or core.acquire_framebuffer_rgba8()==first_pixels:return false
		var out:=FileAccess.open(reference+".message-key.next",FileAccess.WRITE)
		if out==null:return false
		out.store_buffer(core.acquire_framebuffer_rgba8());out.close()
		print("MESSAGE_KEY_NEXT_SOURCE=PASS OLD_WAIT=",first_wait[2]," NEW_WAIT=",new_wait[2]," ACTUAL_CONSUMED=",consumed.consumed," NEW_RGBA_READS=",uploaded)
	print("SIGLUS_TEXT_IDLE_SOURCE=PASS SCOPE=",scope," FIRST_NATIVE_FRAME=",first_generation,
		" DESCRIPTORS=219 CANONICAL=52 EXACT_COMPLETE_RASTERS=13 NEW_RGBA_READS_AFTER_FIRST=0 ",
		"CAPTURE_US_12=",capture_us," COMPARE_US_12=",compare_us," FULL_FAST_US_12=",fast_us,
		" ORDINARY_PARSE_ALIASES_US_12=",parse_us," ADDITIONAL_COLD_QUALIFY_US_12=",qualify_us," COLD_FULL_US=",initial_qualify_us," EXACT_UNRELATED_INPUT_CONTROLS=",2," ACTUAL_ENTER_CHANGED_FULL_US=",changing_us," RETENTION_ADMISSION=true",
		" GPU_PRESENTATION=NOT_RUN")
	return true

# The actual source can expose activity8 without granting a manual wait.
# Enter during reveal, automatic progress, and active audio must never be
# conflated with an already accepted fully revealed manual occurrence.
func _message_control(library:String,game:String,saves:String,mode:String) -> bool:
	if DirAccess.make_dir_recursive_absolute(saves)!=OK:return false
	var core:Object=ClassDB.instantiate("UrgalCoreHost")
	if not core.load_core(library) or not core.create_instance(game,saves,2,800,600):return false
	var ok:=_message_phases(core,mode)
	core.destroy_instance()
	return ok


func _message_phases(core:Object,mode:String) -> bool:
	var reveal_frames:=0
	var auto_key_frames:=0
	var old_wait:=0
	var first:=PackedByteArray()
	var active_ticks:=0
	var drained_peak:=0.0
	var early_enter:=false
	var actual_advance:=false
	var scope_after_audio:=0
	for gen in range(1,101):
		var flags:int=core.step(DT,gen*DT)
		if flags<0:return false
		var raw:String=core.observe_input_json()
		var o:Dictionary=JSON.parse_string(raw)
		var qualified:=Idle.frame_wait_identity(raw,gen,flags)
		if int(o.runtime_activity)==7:
			reveal_frames+=1
			if not qualified.is_empty():return false
			if mode=="reveal" and reveal_frames==4 and not early_enter:
				if int(o.scope)!=0 or int(o.consumed)!=0:return false
				if not core.push_input_event(3,13,0.0,0.0,1) or not core.push_input_event(3,13,0.0,0.0,0):return false
				early_enter=true
		if mode=="reveal" and int(o.scope)==Idle.MESSAGE_KEY:
			if not early_enter or qualified.is_empty():return false
			if old_wait==0:
				if gen!=5 or int(o.consumed)!=0 or int(o.consumed_wait_sequence)!=0:return false
				old_wait=int(o.wait_sequence)
				first=core.acquire_framebuffer_rgba8()
				if not core.push_input_event(3,13,0.0,0.0,1) or not core.push_input_event(3,13,0.0,0.0,0):return false
			elif int(o.wait_sequence)>old_wait:
				if not actual_advance or core.acquire_framebuffer_rgba8()==first:return false
				print("MESSAGE_KEY_REVEAL_CONTROL=PASS REVEAL_ENTER_WITHOUT_RECEIPT=1 FULL_WAIT_ENTER_CONSUMED=1 FRESH_WAIT=",o.wait_sequence," REVEAL_FRAMES=",reveal_frames)
				return true
		if mode=="reveal" and old_wait>0 and int(o.consumed)==1:
			if int(o.consumed_wait_sequence)!=old_wait or not qualified.is_empty():return false
			actual_advance=true
		if mode=="auto":
			if int(o.consumed)!=0 or int(o.consumed_wait_sequence)!=0:return false
			if int(o.runtime_activity)==Idle.MESSAGE_KEY_ACTIVITY:
				if int(o.scope)!=0 or int(o.offers)!=0 or int(o.wait_sequence)!=0 or not qualified.is_empty():return false
				auto_key_frames+=1
				if first.is_empty():first=core.acquire_framebuffer_rgba8()
				elif core.acquire_framebuffer_rgba8()!=first:actual_advance=true
			if int(o.scope)==Idle.HARD_DECIDE:
				if auto_key_frames<2 or not actual_advance or qualified.is_empty() or reveal_frames<2:return false
				print("MESSAGE_KEY_AUTO_CONTROL=PASS NO_OFFER_FRAMES=",auto_key_frames," NATURAL_CHANGED_SOURCE=1 UNRELATED_HARD_WAIT=",o.wait_sequence," INPUT_RECEIPTS=0")
				return true
		if mode=="audio" and int(o.scope)==Idle.MESSAGE_KEY:
			var semantic:=Idle.wait_identity(raw,gen)
			if semantic.is_empty():return false
			if old_wait==0:
				old_wait=int(o.wait_sequence)
				first=core.acquire_framebuffer_rgba8()
			if int(o.wait_sequence)!=old_wait or core.acquire_framebuffer_rgba8()!=first:return false
			if (flags&4)!=0:
				if not qualified.is_empty():return false
				active_ticks+=1
				if active_ticks==4:
					for j in 40:
						var pcm:PackedByteArray=core.pull_audio_f32_bytes(4800)
						for k in range(0,pcm.size(),4):drained_peak=maxf(drained_peak,absf(pcm.decode_float(k)))
					if drained_peak<=0.1:return false
			else:
				if active_ticks<4 or drained_peak<=0.1 or qualified!=semantic:return false
				scope_after_audio=int(o.wait_sequence)
				print("MESSAGE_KEY_AUDIO_CONTROL=PASS ACTUAL_AUDIO_ACTIVE_REFUSALS=",active_ticks," NONZERO_SYNTHETIC_PCM_PEAK=",drained_peak," SAME_WAIT_AFTER_DRAIN=",scope_after_audio)
				return true
	return false


# A genuine authored X_EVE animates a rectangle while the scenario is
# continuously blocked at exactly the same native hard DECIDE wait.
func _motion(library: String, game: String, saves: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(saves)!=OK:return false
	var core:Object=ClassDB.instantiate("UrgalCoreHost")
	if not core.load_core(library) or not core.create_instance(game,saves,2,160,120):return false
	var stream:=Capture.new(true)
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
	var ok := args.size()==8 and _exercise(args[0],args[1],args[4].path_join("hard"),args[5],1)
	ok = ok and _exercise(args[0],args[2],args[4].path_join("message-key"),args[5],2)
	ok = ok and _motion(args[0],args[3],args[4].path_join("motion"))
	ok = ok and _message_control(args[0],args[2],args[4].path_join("reveal-enter"),"reveal")
	ok = ok and _message_control(args[0],args[6],args[4].path_join("auto"),"auto")
	ok = ok and _message_control(args[0],args[7],args[4].path_join("audio"),"audio")
	if not ok: printerr("Native text retention source failed")
	quit(0 if ok else 1)
