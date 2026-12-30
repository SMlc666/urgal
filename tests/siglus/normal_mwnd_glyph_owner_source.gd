extends SceneTree
## Actual native authored R/PAGE source: stable per-slot raster owners
## throughout reveal, real new page and independently selected font.
## The existing renderer packet bindings are executed, not physical GPU.
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Renderer := preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const EngineScript := preload("res://engines/siglus/siglus_engine.gd")
const DT := 128


func _run_fixture(library:String,game:String,saves:String,font_change:bool) -> bool:
	if DirAccess.make_dir_recursive_absolute(saves)!=OK:return false
	var core:Object=ClassDB.instantiate("UrgalCoreHost")
	if not core.load_core(library) or not core.create_instance(game,saves,2,800,600):
		printerr(core.get_last_error());return false
	var ok:=_exercise(core,font_change)
	core.destroy_instance()
	return ok


func _exercise(core:Object,font_change:bool) -> bool:
	var stream:=Capture.new(true) # same explicit genuine native stream as ordinary Siglus player
	var renderer:=Renderer.new()
	if not renderer.bind_native_texture_stream(stream.source()):return false
	var prior_stamps:Dictionary={}
	var first_stamps:Dictionary={}
	var page_stamps:Dictionary={}
	var all_stamps:Dictionary={}
	var first_pixels:=PackedByteArray()
	var first_wait:=0
	var after_clear:=false
	var reads:=0
	var new_bindings:=0
	var prior_ids:Dictionary={}
	var expected_first:=41 if font_change else 219
	var expected_next:=41 if font_change else 77
	var expected_frames:=14 if font_change else 42
	var expected_reads:=81 if font_change else 295
	var expected_unique:=81 if font_change else 289
	for gen in range(1,81):
		if core.step(DT,gen*DT)!=3 or core.get_frame_index()!=gen:return false
		var o:Variant=JSON.parse_string(core.observe_input_json())
		if not o is Dictionary:return false
		var raw:String=core.acquire_render_ir_json()
		var norm:=UrgalRenderIR.normalize_json_draw_plan(raw)
		if not norm.ok or norm.plan.logical_size!=[800,600]:return false
		var aliases:=EngineScript._render_ir_aliases(norm.plan)
		if not aliases.ok or not aliases.aliases.is_empty():return false
		var result:=stream.capture(core,aliases.aliases,gen)
		if not result.ok:return false
		reads+=int(result.uploaded)
		var rows:Array=result.packet._descriptor_rows
		var current:Dictionary={}
		for row:Array in rows:
			if row.size()!=4 or not row[3] is String or row[3].is_empty():return false
			var stamp:String=row[3]
			var descriptor:Array=row.slice(0,3)
			if current.get(stamp,descriptor)!=descriptor or all_stamps.get(stamp,descriptor)!=descriptor:return false
			current[stamp]=descriptor
			page_stamps[stamp]=descriptor
			all_stamps[stamp]=descriptor
		# R/PAGE consumes only the exact old manual wait and starts by
		# clearing the old page. A normal reveal itself must never evict
		# a previously visible immutable glyph backing.
		if int(o.consumed)!=0:
			if after_clear or first_wait<=0 or int(o.consumed)!=1 or int(o.consumed_wait_sequence)!=first_wait \
					or rows.size()!=1 or int(o.scope)!=0:return false
			after_clear=true
			prior_stamps={}
			page_stamps=current.duplicate()
		else:
			if int(o.consumed_wait_sequence)!=0:return false
			for stamp:String in prior_stamps:
				if not current.has(stamp) or current[stamp]!=prior_stamps[stamp]:
					printerr("GLYPH_OWNER_CHURN native frame ",gen,": previously visible allocation disappeared during reveal")
					return false
		prior_stamps=current
		# Actual common renderer binding ownership preserves canonical
		# allocated payloads and exact bytes; this is not driver uploads.
		var applied:=renderer.apply_native_texture_packet(result.packet)
		if not applied.ok:return false
		var next_ids:Dictionary={}
		for key:String in result.packet.names():
			var entry:Dictionary=renderer._textures[key]
			var d:Dictionary=result.packet.entry(key)
			if entry.width!=d.width or entry.height!=d.height or entry.rgba8!=result.packet.copy_rgba8(key):return false
			next_ids[key]=entry.id
			if prior_ids.get(key,-1)!=entry.id:new_bindings+=1
		prior_ids=next_ids
		if int(o.scope)!=2:continue
		if int(o.runtime_activity)!=8 or int(o.offers)!=1 or int(o.wait_sequence)<=0:return false
		if not after_clear:
			if first_wait!=0 or current.size()!=expected_first or page_stamps!=current:return false
			first_wait=int(o.wait_sequence)
			first_stamps=current.duplicate()
			first_pixels=core.acquire_framebuffer_rgba8()
			if first_pixels.size()!=800*600*4:return false
			if not core.push_input_event(3,13,0.0,0.0,1) or not core.push_input_event(3,13,0.0,0.0,0):return false
		else:
			if int(o.wait_sequence)<=first_wait or current.size()!=expected_next or page_stamps!=current:return false
			var next_pixels:PackedByteArray=core.acquire_framebuffer_rgba8()
			# Both actual independent page frames must exist, and the
			# same mixed text with a different selected font must change.
			if next_pixels.size()!=first_pixels.size() or next_pixels==first_pixels:return false
			if gen!=expected_frames or reads!=expected_reads or all_stamps.size()!=expected_unique:return false
			var overlap:=0
			for stamp:String in first_stamps:
				if current.has(stamp):overlap+=1
			# Background alone survives the actual changed face. Normal
			# page may reuse the same proven raster inputs at a few slots.
			if overlap!=(1 if font_change else 7):return false
			if new_bindings!=(9 if font_change else 87):return false
			renderer.dispose_rd()
			print("NATIVE_MWND_GLYPH_OWNER_SOURCE=PASS FONT_CHANGE=",font_change," ACTUAL_FRAMES=",gen,
				" ACTUAL_NATIVE_RGBA_READS=",reads," IMMUTABLE_ALLOCATIONS=",all_stamps.size(),
				" RENDERER_BINDING_IDS=",new_bindings," PAGE_OVERLAP=",overlap," ACTUAL_GPU_UPLOADS=NOT_RUN")
			return true
	return false


func _initialize() -> void:
	var args:=OS.get_cmdline_user_args()
	var ok:=args.size()==4 and _run_fixture(args[0],args[1],args[3].path_join("ordinary"),false)
	ok=ok and _run_fixture(args[0],args[2],args[3].path_join("font-change"),true)
	if not ok:printerr("Native projected glyph owner regression")
	quit(0 if ok else 1)
