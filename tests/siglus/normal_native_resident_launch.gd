extends SceneTree
## Real generated Siglus ordinary launcher, not a render-plan replay.
## Independent complete raster arithmetic for the existing generated
## native 96ms WIPE_ALL fixture. CPU and actual resident modes remain
## explicit distinct runs; no synthetic renderer or game assets.

const Launcher := preload("res://scenes/urgal_main.tscn")
const Retirement := preload("res://tests/fixture_audio_retirement.gd")
const _IdleRetention := preload("res://engines/siglus/render/urgal_siglus_idle_retention.gd")
var _launcher: UrgalLauncher
var _engine: UrgalSiglusEngine
var _hardware := false
var _flat_quit := false
var _motion_wait := false
var _cpu_submissions := 0
var _planes: Array[PackedByteArray] = []
var _captures := 0
var _wipe_frames := 0
var _retained_ticks := 0
var _uncaptured_physical := 0
var _idle_tick_us: Array[int] = []

func _initialize() -> void: call_deferred("_run")

func _failure(message: String) -> Dictionary:
	printerr("[FAIL] Native normal resident: "+message)
	return {"ok":false}

func _owned() -> bool:
	return _launcher.active_engine == _engine and _engine != null and is_instance_valid(_engine.framebuffer)

func _key(code: Key, pressed: bool) -> bool:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = pressed
	return _engine.host_input(event)

func _pointer(pressed: bool) -> bool:
	var event := InputEventMouseButton.new()
	event.position = _engine.framebuffer.get_global_rect().get_center()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	return _engine.host_input(event)

func _expected() -> void:
	for phase in 8:
		var bytes := PackedByteArray()
		bytes.resize(160*120*4)
		for y in 120:
			for x in 160:
				var old := [224,32,64,255] if x<64 and y<64 else [0,0,0,255]
				var next := [48,208,96,255] if x>=16 and x<64 and y>=8 and y<64 else [0,0,0,255]
				var last := [64,112,224,255] if x<64 and y<64 else [0,0,0,255]
				var at := (y*160+x)*4
				for c in 4:
					bytes[at+c] = last[c] if phase==7 else int((old[c]*(6-phase)+next[c]*phase+3)/6.0)
		_planes.append(bytes)

# The genuine normal VM receives exactly one ordinary elapsed tick.
# Poll zero-time presentation only while its immutable packet is in flight;
# fetch the explicit actual accepted generation without stepping again.
func _frame(after_submit: Callable = Callable()) -> Dictionary:
	if not _owned(): return _failure("wrong native owner")
	var before := int(_engine.core_host.call("get_frame_index"))
	var prior_clock := _engine.virtual_clock_ms
	var fb := _engine.framebuffer
	var cpu_before := fb.perf_submit_sequence
	if _hardware and (not _engine.request_native_frame_capture() or _engine.request_native_frame_capture()):
		return _failure("explicit observer not accepted exactly once")
	_launcher._process(0.016)
	if not _owned() or int(_engine.core_host.call("get_frame_index")) != before+1:
		return _failure("native VM did not step exactly once")
	if _hardware and (not _engine._resident.is_pending() or _engine._resident_pending_generation!=before+1):
		return _failure("native dirty frame did not queue in owned graph")
	if after_submit.is_valid() and not after_submit.call(): return _failure("real physical release was not admitted")
	var bytes: PackedByteArray
	if _hardware:
		var deadline := Time.get_ticks_msec()+8000
		while _owned() and Time.get_ticks_msec()<deadline:
			if _engine._resident.is_pending():
				await process_frame
				if not _owned(): break
				_launcher._process(0.0)
				continue
			var captured := _engine.take_native_frame_capture(before+1)
			if captured.is_empty():
				await process_frame
				continue
			if not captured.get("ok",false) or captured.get("size")!=Vector2i(160,120):
				return _failure("native resident capture refused: "+str(captured.get("error","")))
			bytes = captured.bytes
			_captures += 1
			break
		if not _owned() or _engine._resident_generation != before+1 or fb.surface != null or not fb.texture is Texture2DRD:
			return _failure("resident image was not the accepted native generation")
		var stats := _engine._resident_submission_stats
		if stats.get("direct_image_presentations")!=1 or stats.get("buffer_resolves")!=0 \
				or stats.get("readbacks")!=0 or stats.get("submits")!=0 \
				or stats.get("syncs")!=0 or stats.get("copies")!=stats.get("image_copies") \
				or fb.perf_submit_sequence!=cpu_before or _engine._reference_renderer!=null \
				or (_engine.last_step_flags & (UrgalSiglusEngine.FRAME_DIRTY|UrgalSiglusEngine.IR_DIRTY))!=UrgalSiglusEngine.IR_DIRTY:
			return _failure("ordinary hardware frame used CPU/local/resolve instead of resident graph")
	else:
		if fb.perf_submit_sequence!=cpu_before+1 or fb.surface==null or fb.surface.image.get_size()!=Vector2i(160,120):
			return _failure("expected explicit CPU reference surface")
		bytes=fb.surface.image.get_data()
	if not _owned() or _engine.virtual_clock_ms!=prior_clock+16 or int(_engine.core_host.call("get_frame_index"))!=before+1:
		return _failure("presentation polling advanced the real native clock/VM")
	var phase := _planes.find(bytes)
	if phase<0: return _failure("actual complete native RGBA8 does not match independent authored palette")
	var parsed := UrgalRenderIR.normalize_json_draw_plan(String(_engine.core_host.call("acquire_render_ir_json")))
	if not parsed.ok: return _failure("native frame plan lost after scene acceptance")
	for p: Dictionary in parsed.plan.passes:
		for cmd: Dictionary in p.commands:
			if cmd.kind=="wipe_composite":
				if int(cmd.uniforms.wipe_type)!=0: return _failure("authored type0 transition was not produced")
				if phase>0 and phase<6: _wipe_frames+=1
	return {"ok":true,"phase":phase,"generation":before+1}

# No observer or physical input during this deliberately ordinary hold.
# Every native VM frame/clock must advance, while the already accepted actual
# Texture2DRD and physical receipt are unchanged. Later explicit observation
# must ask for a genuine new physical submission after the skipped generations.
func _idle_wait(count: int) -> bool:
	var fb := _engine.framebuffer
	var wrapper: Texture2DRD = fb.texture as Texture2DRD
	var resident_rid := wrapper.texture_rd_rid if wrapper != null else RID()
	var physical := _engine._resident_generation
	var stats := _engine._resident_submission_stats.duplicate()
	var clock := _engine.virtual_clock_ms
	var index := int(_engine.core_host.call("get_frame_index"))
	var queued := _engine._resident_queued_frames
	var presented := _engine._resident_presented_frames
	var retained := _engine._resident_retained_frames
	var inputs := _engine._input_bridge.get_dispatched_count()
	if not resident_rid.is_valid() or _engine._resident.is_pending(): return false
	for i in count:
		var before := Time.get_ticks_usec()
		_launcher._process(0.016)
		if not _owned() or _engine._resident.is_pending() \
				or int(_engine.core_host.call("get_frame_index"))!=index+i+1 \
				or _engine.virtual_clock_ms!=clock+16*(i+1) \
				or _engine._resident_visual_generation!=index+i+1 or _engine._resident_generation!=physical \
				or _engine._resident_retained_frames!=retained+i+1 or _engine._resident_queued_frames!=queued \
				or _engine._resident_presented_frames!=presented or _engine._resident_submission_stats!=stats \
				or _engine._input_bridge.get_dispatched_count()!=inputs or fb.texture!=wrapper \
				or wrapper.texture_rd_rid!=resident_rid or fb.surface!=null or _cpu_submissions!=0:
			_failure("actual unchanged hard WAIT did not preserve its exact accepted physical image")
			return false
		_retained_ticks+=1
		if _engine.take_native_frame_capture(index+i+1).get("ok",false):
			_failure("unrequested observer obtained a retained generation")
			return false
		_idle_tick_us.append(Time.get_ticks_usec()-before)
		await process_frame
	return true


# A real admitted input is not an idle candidate even if it does not change
# the pixels. No explicit capture here: the distinct physical receipt is
# required by the admitted input, not because the observer forces a draw.
func _input_physical_frame(after_submit: Callable = Callable()) -> bool:
	var before := int(_engine.core_host.call("get_frame_index"))
	var queued := _engine._resident_queued_frames
	var retained := _engine._resident_retained_frames
	var count := _engine._resident_presented_frames
	_launcher._process(0.016)
	if not _owned() or not _engine._resident.is_pending() or _engine._resident_pending_generation!=before+1 \
			or _engine._resident_queued_frames!=queued+1 or _engine._resident_retained_frames!=retained:
		_failure("ordinary input failed to require a fresh physical scene")
		return false
	if after_submit.is_valid() and not after_submit.call(): return false
	var deadline := Time.get_ticks_msec()+8000
	while _owned() and _engine._resident.is_pending() and Time.get_ticks_msec()<deadline:
		await process_frame
		if _owned(): _launcher._process(0.0)
	if not _owned() or _engine._resident.is_pending() or _engine._resident_generation!=before+1 \
			or _engine._resident_visual_generation!=before+1 or _engine._resident_presented_frames!=count+1 \
			or _engine._resident_retained_frames!=retained: return false
	_uncaptured_physical+=1
	return true


func _exercise(invalid_candidate: String) -> bool:
	var first := await _frame()
	if not first.ok or first.phase!=0: return false
	if _hardware:
		if not await _idle_wait(36): return false
		# Explicit observer forces a fresh physical generation despite the
		# same wait and textures, and reads the independent exact palette.
		var observed_idle := await _frame()
		if not observed_idle.ok or observed_idle.phase!=0: return false
		if not _key(KEY_A,true) or not await _input_physical_frame(func(): return _key(KEY_A,false)) \
				or not await _input_physical_frame(): return false
		# Release arrived during the first physical input frame. It cannot
		# be lost by retention, nor may later ticks manufacture input.
		if not await _idle_wait(2): return false
		observed_idle = await _frame()
		if not observed_idle.ok or observed_idle.phase!=0: return false
	var texture := _engine.framebuffer.texture
	var duplicate := _launcher.boot_game_dir(invalid_candidate)
	if duplicate.get("ok",false) or not _owned() or _engine.framebuffer.texture!=texture:
		_failure("failed independent boot displaced accepted scene")
		return false
	if not _key(KEY_A,true): return false
	var negative := await _frame(func(): return _key(KEY_A,false))
	if not negative.ok or negative.phase!=0: return false
	negative = await _frame()
	if not negative.ok or negative.phase!=0: return false
	if not _key(KEY_ENTER,true): return false
	# Real key release arrives while its pressed frame is still in flight.
	# It is queued for the next native step, never lost or retroactively applied.
	var pressed := await _frame(func(): return _key(KEY_ENTER,false))
	if not pressed.ok or pressed.phase!=0: return false
	var observed := [0]
	for i in 12:
		var next := await _frame()
		if not next.ok or next.phase<observed.back() or next.phase>6: return false
		if next.phase!=observed.back(): observed.append(next.phase)
		if next.phase==6: break
	if observed!=[0,1,2,3,4,5,6] or _wipe_frames!=5:
		_failure("native release did not produce its five exact chronological WIPE interiors: "+str(observed))
		return false
	if not _pointer(true): return false
	pressed = await _frame(func(): return _pointer(false))
	if not pressed.ok or pressed.phase!=6: return false
	var closed := await _frame()
	if not closed.ok or closed.phase!=7: return false
	if _hardware and (_cpu_submissions!=0 or _engine._cpu_presented_frames!=0 or _engine._resident_queued_frames!=_captures+_uncaptured_physical
			or _engine._resident_presented_frames!=_captures+_uncaptured_physical
			or _engine._resident_retained_frames!=_retained_ticks or _retained_ticks!=38 or _uncaptured_physical!=2): return false
	return true

# The actual generated event keeps the same hard WAIT while x moves
# through six independently authored states. First physical qualifies;
# five changed candidates do not; first repeated source physically
# requalifies. Only later exact unchanged native generations may retain.
func _exercise_motion_wait() -> bool:
	if not _hardware:return false
	var identity: Array=[]
	for i in 7:
		if not await _input_physical_frame():return false
		var generation:=i+1
		var raw:String=_engine.core_host.call("acquire_render_ir_json")
		var plan:=UrgalRenderIR.normalize_json_draw_plan(raw)
		var wait:=_IdleRetention.wait_identity(String(_engine.core_host.call("observe_input_json")),generation)
		if i==0:identity=wait
		if not plan.ok or wait.is_empty() or wait!=identity \
				or plan.plan.passes[0].commands[0].transform.x!=mini(48,generation*8) \
				or _engine._resident_accepted_commands!=(1 if i==0 or i==6 else 0):return false
	if not await _idle_wait(6):return false
	var captured:=await _frame()
	return captured.get("ok",false) and captured.phase==0 and _uncaptured_physical==7 \
		and _retained_ticks==6 and _captures==1 and _engine._resident_queued_frames==8 \
		and _engine._resident_presented_frames==8


# The repository AVG32 fixture deliberately finishes its authored script
# in the first native tick. Post-quit oracle repeats are not normal player
# frames. Verify real quit only after the last accepted resident receipt
# rather than forcing a fake four-frame normal capture.
func _exercise_flat_quit() -> bool:
	_launcher._process(0.016)
	var flags := _engine.last_step_flags
	if (flags & UrgalSiglusEngine.QUIT_REQUESTED)==0: return false
	if _hardware:
		if not _owned() or _engine._resident==null or not _engine._resident.is_pending() 				or _engine._resident_pending_generation!=1 or (_engine.last_step_flags & (UrgalSiglusEngine.FRAME_DIRTY|UrgalSiglusEngine.IR_DIRTY))!=UrgalSiglusEngine.IR_DIRTY:
			return false
		var deadline := Time.get_ticks_msec()+8000
		while _owned() and Time.get_ticks_msec()<deadline:
			await process_frame
			if _owned(): _launcher._process(0.0)
		# A failure and a native normal quit both retire the engine. The
		# existing ordinary launcher reports its exact error in this label;
		# only the normal native quit restores its ready state.
		return _launcher.active_engine==null and _cpu_submissions==0 			and _launcher.status_label.text=="Urgal Multi-Engine Runtime Ready"
	return _launcher.active_engine==null and _cpu_submissions==1 and (flags & UrgalSiglusEngine.FRAME_DIRTY)!=0


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_hardware = "--require-vulkan" in args
	if _hardware: args.remove_at(args.find("--require-vulkan"))
	_flat_quit = "--expect-flat-quit" in args
	if _flat_quit: args.remove_at(args.find("--expect-flat-quit"))
	_motion_wait="--expect-motion-wait" in args
	if _motion_wait:args.remove_at(args.find("--expect-motion-wait"))
	if args.size()!=2 or (_hardware and RenderingServer.get_rendering_device()==null):
		_failure("generated fixture root, isolated saves root and actual Vulkan required")
		quit(2); return
	if _motion_wait:
		var expected:=PackedByteArray()
		expected.resize(160*120*4)
		for y in 120:
			for x in 160:
				var color: Array=[224,32,64,255] if x>=48 and x<112 and y<64 else [0,0,0,255]
				for c in 4:expected[(y*160+x)*4+c]=color[c]
		_planes.append(expected)
	elif not _flat_quit: _expected()
	_launcher=Launcher.instantiate() as UrgalLauncher
	root.add_child(_launcher)
	_launcher.save_root=args[1]
	var launched := _launcher.boot_game_dir(args[0])
	_launcher.set_process(false)
	_engine=_launcher.active_engine as UrgalSiglusEngine
	var ok := bool(launched.get("ok",false)) and _engine!=null and _engine.detected_family==("avg32" if _flat_quit else "siglus")
	var retirement := Retirement.new()
	if ok:
		await process_frame
		ok = _owned() and retirement.watch(_engine._audio_player)
		_engine.framebuffer.perf_sample = true
		_engine.framebuffer.canvas_submitted.connect(func(_n,_t,_image): _cpu_submissions+=1)
		if _hardware:
			ok = ok and _engine.resolved_render_mode==UrgalSiglusEngine.RENDER_MODE_RENDER_IR and _engine._resident!=null
		else: ok = ok and _engine.resolved_render_mode==UrgalSiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER
	var invalid_candidate := args[1].path_join("empty-candidate")
	if DirAccess.make_dir_recursive_absolute(invalid_candidate)!=OK: ok = false
	if ok:
		if _motion_wait:ok=await _exercise_motion_wait()
		else:ok=await _exercise_flat_quit() if _flat_quit else await _exercise(invalid_candidate)
	if _launcher.active_engine!=null: _launcher.stop_game()
	_launcher.queue_free()
	ok = await retirement.wait_for_all(self) and ok
	if _hardware:
		var deadline := Time.get_ticks_msec()+8000
		# The actual close including its render acknowledgment must retire.
		await process_frame
		while root.has_node("UrgalResidentRetirement") and Time.get_ticks_msec()<deadline: await process_frame
		ok = ok and not root.has_node("UrgalResidentRetirement")
	if _motion_wait:
		print("SIGLUS_MOTION_SAME_WAIT_GPU=","PASS" if ok else "FAIL"," ACTUAL_PHYSICAL=",_uncaptured_physical+_captures,
			" RETAINED_NATIVE_TICKS=",_retained_ticks," CPU_SUBMISSIONS=",_cpu_submissions)
	elif _flat_quit:
		print("AVG32_NORMAL_OWNED_QUIT=", "PASS" if ok else "FAIL"," MODE=", "RESIDENT" if _hardware else "CPU",
			" CPU_SUBMISSIONS=",_cpu_submissions," PIXEL_OBSERVER=NOT_RUN NATIVE_QUIT=FIRST_TICK")
	else:
		_idle_tick_us.sort()
		var median_us := _idle_tick_us[floori(_idle_tick_us.size()/2.0)] if not _idle_tick_us.is_empty() else -1
		print("SIGLUS_NORMAL_OWNED_WIPE=", "PASS" if ok else "FAIL",
			" MODE=", "RESIDENT" if _hardware else "CPU"," ACTUAL_WIPE_INTERIORS=",_wipe_frames,
			" OBSERVER_CAPTURES=",_captures," RETAINED_NATIVE_TICKS=",_retained_ticks,
			" NONOBSERVER_INPUT_PHYSICAL=",_uncaptured_physical," LOCAL_IDLE_TICK_MEDIAN_US=",median_us,
			" CPU_SUBMISSIONS=",_cpu_submissions,
			" FULL_RASTER=INDEPENDENT INPUT_RELEASES=ORDERED")
	quit(0 if ok else 1)
