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


## Independent authored RGBX startup fixture: red RGBX background, green
## clipped RGB Sprite; two ordinary ARGB bitmap blits at a native clock's
## exact 27..43/256 coverage, then a direct mode-1 128..200 two-source mix.
## Compare full resident RGBA, never the CPU compatibility renderer.
func _rgbx_plain(pixels: PackedByteArray, rect: Rect2i, coverage: int) -> void:
	var clip := rect.intersection(Rect2i(Vector2i.ZERO,SIZE))
	var weight := (100*coverage)>>8 # authored source alpha=200 -> alpha>>1
	for y in range(clip.position.y,clip.end.y):
		for x in range(clip.position.x,clip.end.x):
			var i := (y*SIZE.x+x)*4
			var blue := 200
			pixels[i] = int(pixels[i])+floori(-float(int(pixels[i])*weight)/128.0)
			pixels[i+1] = int(pixels[i+1])+floori(-float(int(pixels[i+1])*weight)/128.0)
			pixels[i+2] = int(pixels[i+2])+floori(float((blue-int(pixels[i+2]))*weight)/128.0)


func _rgbx_expected(tick: int) -> PackedByteArray:
	var image := Image.create(SIZE.x,SIZE.y,false,Image.FORMAT_RGBA8)
	image.fill(Color8(200,0,0))
	if tick>=2 and tick<=13: image.fill_rect(Rect2i(0,10,60,70),Color8(0,200,0))
	var pixels := image.get_data()
	if tick==2:
		# The initial ordinary mode128 prefix has effective coverage 100/255.
		# Existing hardware raster pipeline, independent of legacy compute.
		for y in range(40,100):
			for x in range(30,110):
				var i := (y*SIZE.x+x)*4
				for c in 3:
					pixels[i+c]=roundi(float(int(pixels[i+c])*155+(20000 if c==2 else 0))/255.0)
	elif tick>=3 and tick<=7:
		_rgbx_plain(pixels,Rect2i(760,550,80,60),27+4*(tick-3))
		_rgbx_plain(pixels,Rect2i(745,540,40,22),27)
	elif tick>=9 and tick<=13:
		# Authored A=[0,0,200,200], B=[200,200,0,128]; direct native
		# premultiply first, then signed floor mix, then RGBX background.
		var mix := 128+18*(tick-9)
		var alpha := 200+floori(float(-72*mix)/256.0)
		var red := floori(float(100*mix)/256.0)
		var blue := 156+floori(float(-156*mix)/256.0)
		for y in range(550,600):
			for x in range(760,800):
				var i := (y*SIZE.x+x)*4
				pixels[i]=floori(float(200*(256-alpha))/256.0)+red
				pixels[i+1]=red
				pixels[i+2]=blue
		_rgbx_plain(pixels,Rect2i(745,540,40,22),27)
	return pixels


func _exercise_rgbx(launcher: UrgalLauncher,engine: UrgalEthornellEngine) -> bool:
	engine.framebuffer.canvas_submitted.connect(_submitted)
	var dirty_ticks := [1,2,3,4,5,6,7,9,10,11,12,13,15]
	var accepted := 0
	for tick in range(1,17):
		if launcher.active_engine!=engine: return _fail(tick,"native RGBX owner retired early")
		var dirty: bool = tick in dirty_ticks
		if dirty and not engine.request_native_frame_capture(): return _fail(tick,"RGBX capture refused")
		launcher._process(0.016)
		if tick==16:
			if launcher.active_engine!=null or not (engine.last_step_flags&engine.QUIT_REQUESTED):
				return _fail(tick,"authored RGBX owner did not quit")
			continue
		if launcher.active_engine!=engine or engine.virtual_clock_ms!=tick*16 \
				or int(engine.core_host.call("get_frame_index"))!=tick:
			return _fail(tick,"native RGBX VM clock or owner diverged")
		if bool(engine.last_step_flags&engine.IR_DIRTY)!=dirty or (engine.last_step_flags&engine.FRAME_DIRTY)!=0:
			return _fail(tick,"native RGBX dirty-frame lifecycle diverged")
		if not dirty:
			if int(engine.get_runtime_status().resident_generation)!=accepted: return _fail(tick,"quiet RGBX tick submitted")
			continue
		var actual:=await _resident_bytes(launcher,engine,tick)
		if actual.size()!=FRAME_BYTES or engine.framebuffer.surface!=null or not engine.framebuffer.texture is Texture2DRD or _cpu_frames!=0:
			return _fail(tick,"RGBX hardware frame absent or CPU fallback")
		var stats: Dictionary=engine.get_runtime_status().resident_submission_stats
		var dispatches := 2 if (tick>=3 and tick<=7) or (tick>=9 and tick<=13) else 0
		if stats.get("dispatches")!=dispatches or stats.get("draw_lists")!=1:
			return _fail(tick,"RGBX ordered resident dispatch count differs")
		for metric: String in ["copies","submits","syncs","readbacks"]:
			if stats.get(metric,-1)!=0: return _fail(tick,"RGBX ordinary render copied or fenced")
		var expected := _rgbx_expected(tick)
		if actual!=expected:
			# Generated-only oracle failure: retain the first exact pixel so
			# a source texture error cannot be mistaken for GPU rounding.
			for at in actual.size():
				if actual[at]!=expected[at]:
					var pixel := at>>2
					var begin := pixel*4
					return _fail(tick,"full resident RGBA differs from independent native pixel oracle at (%d,%d): actual=%s expected=%s" % [pixel%SIZE.x,floori(float(pixel)/SIZE.x),str(Array(actual.slice(begin,begin+4))),str(Array(expected.slice(begin,begin+4)))])
		accepted=tick
	return true


func _run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()<4 or args.size()>5 or args[3] not in ["cpu","vulkan","rgbx-vulkan"]:
		printerr("usage: -- <generated BGI root> <fresh save root> <core search directory> cpu|vulkan|rgbx-vulkan [WGPU reference directory]")
		quit(2)
		return
	create_timer(100.0).timeout.connect(_deadline)
	var rgbx:=args[3]=="rgbx-vulkan"
	var hardware:=args[3] in ["vulkan","rgbx-vulkan"]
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
	var ok: bool = bool(result.ok) and engine!=null
	if ok:
		ok=(engine.get_runtime_status().presentation_mode=="render_ir")==hardware
		for node in engine.get_player().get_children():
			if node is AudioStreamPlayer: retirement.watch(node)
		if engine._resident!=null: resident_ref=weakref(engine._resident)
		await process_frame
		ok=ok and (await _exercise_rgbx(launcher,engine) if rgbx else await _exercise(launcher,engine,hardware,reference_dir))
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
	if rgbx:
		print("ETHORNELL_RGBX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 PLAIN_AND_DIRECT")
	else:
		print("ETHORNELL_TIMED_NORMAL=PASS BACKEND=%s VM_STEPS=13 DIRTY_FRAMES=10 EXACT_RGBA CPU_SUBMISSIONS=%d WGPU_REFERENCE=%s" % [args[3],_cpu_frames,"NOT_RUN" if reference_dir.is_empty() else "PASS"])
	quit(0)
