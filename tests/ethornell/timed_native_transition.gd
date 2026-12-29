extends SceneTree

## Real authored BGI Graph90 native fade/release, normal builtin launcher.
## No duplicate renderer or VM. CPU and resident comparisons use the same
## actual fixed-time script and independent analytic full-frame RGBA.
const Retirement := preload("res://tests/fixture_audio_retirement.gd")
const SIZE := Vector2i(800,600)
const DIRTY_TICKS := [1,3,4,5,6,7,8,9,10,12]
const FRAME_BYTES := 800*600*4

var _cpu_frames := 0
var _cpu_bytes := PackedByteArray()
var _reason := ""
var _first := 0


func _initialize() -> void:
	call_deferred("_run")


func _deadline() -> void:
	printerr("[FAIL] Timed native fixture exceeded its verification bound")
	quit(1)


func _submitted(_sequence: int,_timestamp: int,image: Image) -> void:
	_cpu_frames += 1
	_cpu_bytes = image.get_data() if image.get_size() == SIZE else PackedByteArray()


static func _expected(tick: int) -> PackedByteArray:
	var green := 25*(tick-2) if tick>=3 and tick<=10 else 0
	var image := Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(200-green,green,0))
	return image.get_data()


func _fail(tick: int,reason: String) -> bool:
	_first = tick
	_reason = reason
	return false


func _resident_bytes(launcher: UrgalLauncher,engine: UrgalEthornellEngine,generation: int) -> PackedByteArray:
	var deadline := Time.get_ticks_msec()+12000
	while Time.get_ticks_msec()<deadline:
		if launcher.active_engine!=engine:
			return PackedByteArray()
		if int(engine.get_runtime_status().resident_generation)==generation:
			# The exact accepted owner is displayed; explicit readback
			# may complete without another VM step or new submission.
			var captured := engine.take_native_frame_capture(generation)
			if not captured.is_empty():
				return captured.bytes if captured.ok and captured.generation==generation else PackedByteArray()
		else:
			launcher._process(0.0)
		await process_frame
	return PackedByteArray()


func _exercise(launcher: UrgalLauncher,engine: UrgalEthornellEngine,hardware: bool,reference_dir: String) -> bool:
	engine.framebuffer.canvas_submitted.connect(_submitted)
	var accepted := 0
	for tick in range(1,14):
		if launcher.active_engine!=engine:
			return _fail(tick,"ordinary native owner retired early")
		var dirty: bool = tick in DIRTY_TICKS
		var old_cpu := _cpu_frames
		if hardware and dirty and not engine.request_native_frame_capture():
			return _fail(tick,"exact resident capture request refused")
		launcher._process(0.016)
		if tick==13:
			if launcher.active_engine!=null or not (engine.last_step_flags & engine.QUIT_REQUESTED):
				return _fail(tick,"authored VM did not quit at the exact tick")
			continue
		if launcher.active_engine!=engine:
			return _fail(tick,"native host stopped: "+engine.last_error)
		if engine.virtual_clock_ms!=tick*16 or int(engine.core_host.call("get_frame_index"))!=tick:
			return _fail(tick,"extra or missing native VM step")
		if bool(engine.last_step_flags & (engine.IR_DIRTY if hardware else engine.FRAME_DIRTY)) != dirty:
			return _fail(tick,"dirty/quiet lifecycle differs")
		if hardware and (engine.last_step_flags & engine.FRAME_DIRTY):
			return _fail(tick,"hardware fell back to CPU frame")
		if not dirty:
			if _cpu_frames!=old_cpu or (hardware and int(engine.get_runtime_status().resident_generation)!=accepted):
				return _fail(tick,"quiet iteration produced an extra frame")
			continue
		var pixels: PackedByteArray
		if hardware:
			pixels=await _resident_bytes(launcher,engine,tick)
			if launcher.active_engine!=engine or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD:
				return _fail(tick,"real main-device texture not owned")
			if _cpu_frames!=0 or int(engine.core_host.call("get_frame_index"))!=tick or engine.virtual_clock_ms!=tick*16:
				return _fail(tick,"observer advanced VM or submitted CPU image")
			var stats: Dictionary=engine.get_runtime_status().resident_submission_stats
			if stats.get("draw_lists")!=1 or stats.get("draw_calls",0)<=0:
				return _fail(tick,"actual shared ordered raster list missing")
		else:
			if _cpu_frames!=old_cpu+1:
				return _fail(tick,"actual CPU canvas was not submitted exactly once")
			pixels=_cpu_bytes
		var expected := _expected(tick)
		if pixels.size()!=FRAME_BYTES or pixels!=expected:
			return _fail(tick,"actual full RGBA differs from the authored analytic frame")
		if not reference_dir.is_empty():
			var reference := FileAccess.get_file_as_bytes(reference_dir.path_join("frame-%d.rgba"%tick))
			if reference.size()!=FRAME_BYTES or reference!=pixels:
				return _fail(tick,"independent WGPU full RGBA differs")
		accepted=tick
	return true


# Unlike the fixed-step pixel comparison, each actual scene callback here
# supplies a nonzero delta, even while the main-device render owner is
# in flight and when its receipt is accepted. Quarter-ms increments avoid
# a wall-clock/FPS assumption while exercising fractional accumulation.
func _exercise_paced(launcher: UrgalLauncher,engine: UrgalEthornellEngine,hardware: bool) -> bool:
	engine.framebuffer.canvas_submitted.connect(_submitted)
	var elapsed_quarters := 0
	var steps := 0
	var pending_callbacks := 0
	var receipt_callbacks := 0
	var pending_owner := 0
	var submitted: Array[int] = []
	var accepted: Array[int] = []
	var last_generation := 0
	var deadline := Time.get_ticks_msec()+12000
	for callback in range(1,401):
		await process_frame
		if Time.get_ticks_msec()>=deadline or launcher.active_engine!=engine:
			return _fail(callback,"paced native owner retired early or exceeded bound")
		var before_clock := engine.virtual_clock_ms
		var before_index := int(engine.core_host.call("get_frame_index"))
		var was_pending := hardware and engine._resident.is_pending()
		var old_cpu := _cpu_frames
		var quarters := 63 if callback%2==1 else 65
		elapsed_quarters += quarters
		launcher._process(float(quarters)/4000.0)
		if launcher.active_engine==null:
			# This authored program quits on a quiet native step, not on a
			# pending receipt. Its shutdown leaves the last clock/flags.
			if was_pending or not (engine.last_step_flags & engine.QUIT_REQUESTED) or engine.virtual_clock_ms != (elapsed_quarters >> 2) or pending_owner!=0 or submitted!=accepted:
				return _fail(callback,"paced quit lost elapsed time or an accepted owner: "+engine.last_error)
			steps+=1
			if steps<6 or submitted.size()<4 or (hardware and (pending_callbacks==0 or receipt_callbacks!=submitted.size() or _cpu_frames!=0)):
				return _fail(callback,"paced fixture did not exercise real transition and receipts")
			print("ETHORNELL_PACING_NORMAL=PASS BACKEND=%s NONZERO_CALLBACKS=%d VM_STEPS=%d ELAPSED_QUARTERS=%d CLOCK_MS=%d PENDING_CALLBACKS=%d RECEIPTS=%d DIRTY_FRAMES=%d EXACT_OWNER_CLOCK CPU_SUBMISSIONS=%d" % ["vulkan" if hardware else "cpu",callback,steps,elapsed_quarters,engine.virtual_clock_ms,pending_callbacks,receipt_callbacks,submitted.size(),_cpu_frames])
			return true
		if launcher.active_engine!=engine:
			return _fail(callback,"paced native owner was replaced")
		var index := int(engine.core_host.call("get_frame_index"))
		var generation := int(engine.get_runtime_status().resident_generation)
		if before_index!=steps or generation<last_generation:
			return _fail(callback,"paced native index or receipt regressed")
		if index==before_index:
			if not was_pending or pending_owner==0 or engine.virtual_clock_ms!=before_clock or _cpu_frames!=old_cpu:
				return _fail(callback,"unexpected paused native step or CPU submission")
			pending_callbacks+=1
			if generation!=last_generation:
				if generation!=pending_owner or engine._resident.is_pending() or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD:
					return _fail(callback,"accepted receipt is not its exact displayed owner")
				accepted.append(generation)
				last_generation=generation
				pending_owner=0
				receipt_callbacks+=1
			elif not engine._resident.is_pending():
				return _fail(callback,"in-flight native generation was silently dropped")
			continue
		if was_pending or index!=before_index+1 or pending_owner!=0 or generation!=last_generation or engine.virtual_clock_ms!=(elapsed_quarters >> 2):
			return _fail(callback,"native step advanced behind pending owner or lost callback elapsed time")
		steps+=1
		if hardware:
			if _cpu_frames!=0 or engine.last_step_flags & engine.FRAME_DIRTY:
				return _fail(callback,"paced hardware fell back to a CPU frame")
			if engine.last_step_flags & engine.IR_DIRTY:
				if not engine._resident.is_pending():
					return _fail(callback,"dirty native generation was not submitted")
				pending_owner=index
				submitted.append(index)
			elif engine._resident.is_pending():
				return _fail(callback,"quiet generation has an unexpected pending owner")
		else:
			var dirty := bool(engine.last_step_flags & engine.FRAME_DIRTY)
			if _cpu_frames!=old_cpu+(1 if dirty else 0):
				return _fail(callback,"paced CPU frame lifecycle differs")
			if dirty:
				submitted.append(index)
				accepted.append(index)
	return _fail(400,"paced native program did not quit")


func _run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()<4 or args.size()>5 or args[3] not in ["cpu","vulkan","cpu-paced","vulkan-paced"] or (args[3].ends_with("-paced") and args.size()!=4):
		printerr("usage: -- <generated BGI root> <fresh save root> <core search directory> cpu|vulkan|cpu-paced|vulkan-paced [WGPU reference directory]")
		quit(2)
		return
	create_timer(100.0).timeout.connect(_deadline)
	var hardware:=args[3].begins_with("vulkan")
	var paced:=args[3].ends_with("-paced")
	if hardware and (DisplayServer.get_name()=="headless" or RenderingServer.get_rendering_device()==null):
		printerr("[FAIL] Actual Vulkan display device is unavailable")
		quit(2)
		return
	var reference_dir:=args[4] if args.size()==5 else ""
	var launcher:=load("res://scenes/urgal_main.tscn").instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.set_process(false)
	launcher.save_root=args[1]
	launcher.registry.register_engine("ethornell",func()->UrgalEngine:
		var candidate:=UrgalEthornellEngine.new()
		candidate.core_search_dirs=PackedStringArray([args[2]])
		return candidate)
	var result:=launcher.boot_game_dir(args[0])
	var engine:=launcher.active_engine as UrgalEthornellEngine
	var retirement:=Retirement.new()
	var resident_ref: WeakRef
	if paced: Engine.max_fps=60
	var ok: bool = bool(result.ok) and engine!=null
	if ok:
		ok=(engine.get_runtime_status().presentation_mode=="render_ir")==hardware
		for node in engine.get_player().get_children():
			if node is AudioStreamPlayer: retirement.watch(node)
		if engine._resident!=null: resident_ref=weakref(engine._resident)
		await process_frame
		if paced:
			ok=ok and await _exercise_paced(launcher,engine,hardware)
		else:
			ok=ok and await _exercise(launcher,engine,hardware,reference_dir)
	else:
		_reason=String(result.get("message","ordinary native boot failed"))
	launcher.stop_game()
	launcher.queue_free()
	engine=null
	ok=(await retirement.wait_for_all(self)) and ok
	var until:=Time.get_ticks_msec()+12000
	while resident_ref!=null and resident_ref.get_ref()!=null and Time.get_ticks_msec()<until:
		await process_frame
	ok=ok and (resident_ref==null or resident_ref.get_ref()==null)
	await process_frame
	await process_frame
	if not ok:
		printerr("ETHORNELL_TIMED_FIRST_DIVERGENCE=%d "%_first + _reason)
		quit(1)
		return
	if not paced: print("ETHORNELL_TIMED_NORMAL=PASS BACKEND=%s VM_STEPS=13 DIRTY_FRAMES=10 EXACT_RGBA CPU_SUBMISSIONS=%d WGPU_REFERENCE=%s" % [args[3],_cpu_frames,"NOT_RUN" if reference_dir.is_empty() else "PASS"])
	quit(0)
