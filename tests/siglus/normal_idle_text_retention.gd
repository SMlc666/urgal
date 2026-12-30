extends SceneTree
## Existing normal native launcher with actual main-device presentation.
## CPU reference is separate content/geometry evidence; local actual GPU
## has measured alpha rounding differences. Retention compares exact fresh
## actual GPU captures, never a CPU surface or supplied render plan.
const Launcher := preload("res://scenes/urgal_main.tscn")
const Idle := preload("res://engines/siglus/render/urgal_siglus_idle_retention.gd")
const Retire := preload("res://tests/fixture_audio_retirement.gd")
const DT := 0.128
var _launcher: UrgalLauncher
var _engine: UrgalSiglusEngine
var _cpu := 0
var _physical := 0
var _logical := 0

func _initialize() -> void: call_deferred("_run")
func _owned() -> bool: return _engine!=null and _launcher.active_engine==_engine
func _key(code: Key, down: bool) -> bool:
	var event := InputEventKey.new()
	event.keycode=code;event.pressed=down
	return _engine.host_input(event)

func _identity() -> Array:
	return Idle.frame_wait_identity(String(_engine.core_host.call("observe_input_json")),int(_engine.core_host.call("get_frame_index")),_engine.last_step_flags)

func _advance(physical: bool, observer := false, after_submit := Callable()) -> Dictionary:
	if not _owned() or _engine._resident.is_pending(): return {}
	var index := int(_engine.core_host.call("get_frame_index"))+1
	var clock := _engine.virtual_clock_ms
	var q := _engine._resident_queued_frames
	var p := _engine._resident_presented_frames
	var r := _engine._resident_retained_frames
	var old := _engine.framebuffer.texture
	var old_rid := _engine._resident.displayed_rid()
	if observer and not _engine.request_native_frame_capture(): return {}
	_launcher._process(DT)
	if not _owned() or _engine.core_host.call("get_frame_index")!=index or _engine.virtual_clock_ms!=clock+128: return {}
	if _engine._resident.is_pending()!=physical: return {}
	if after_submit.is_valid() and not after_submit.call(): return {}
	var deadline := Time.get_ticks_msec()+12000
	while _owned() and _engine._resident.is_pending() and Time.get_ticks_msec()<deadline:
		await process_frame
		if _owned(): _launcher._process(0.0)
	if not _owned() or _engine._resident.is_pending() or _engine._resident_visual_generation!=index \
			or _engine.virtual_clock_ms!=clock+128 or _engine.framebuffer.surface!=null or _cpu!=0: return {}
	if physical:
		if _engine._resident_generation!=index or _engine._resident_queued_frames!=q+1 \
				or _engine._resident_presented_frames!=p+1 or _engine._resident_retained_frames!=r: return {}
		_physical+=1
	else:
		if _engine._resident_queued_frames!=q or _engine._resident_presented_frames!=p \
				or _engine._resident_retained_frames!=r+1 or _engine.framebuffer.texture!=old \
				or _engine._resident.displayed_rid()!=old_rid: return {}
		_logical+=1
	if not observer: return {"ok":true}
	while _owned() and Time.get_ticks_msec()<deadline:
		var result := _engine.take_native_frame_capture(index)
		if not result.is_empty(): return result if result.get("ok",false) and result.get("size")==Vector2i(800,600) else {}
		await process_frame
	return {}

# The proved actual GPU path has an independent CPU color-rounding residual
# (max2 for this authored page), not exact CPU parity. Require exact alpha,
# high-ink support and nonblack bounds as independent evidence of the actual
# complete intended text scene; then compare every GPU byte after retention.
func _same_ink_reference(native: PackedByteArray, gpu: PackedByteArray) -> bool:
	if native.size()!=800*600*4 or gpu.size()!=native.size():return false
	var native_bounds:=Rect2i()
	var gpu_bounds:=Rect2i()
	var count:=0
	for i in 800*600:
		var at:=4*i
		if native[at+3]!=gpu[at+3]:return false
		var n:=maxi(native[at],maxi(native[at+1],native[at+2]))
		var g:=maxi(gpu[at],maxi(gpu[at+1],gpu[at+2]))
		if (n>=128)!=(g>=128):return false
		count+=int(n>=128)
		@warning_ignore("integer_division")
		var point:=Vector2i(i%800,i/800)
		var pixel:=Rect2i(point,Vector2i.ONE)
		if n>0:native_bounds=pixel if native_bounds.size==Vector2i.ZERO else native_bounds.merge(pixel)
		if g>0:gpu_bounds=pixel if gpu_bounds.size==Vector2i.ZERO else gpu_bounds.merge(pixel)
	return count>0 and native_bounds==gpu_bounds and native_bounds.size.x>0 and native_bounds.size.y>0


func _exercise(expected: PackedByteArray, scope: int, next_expected: PackedByteArray) -> bool:
	var wait: Array=[]
	for i in 60:
		if (await _advance(true)).is_empty(): return false
		wait=_identity()
		if not wait.is_empty(): break
	if wait.is_empty() or int(wait[0])!=scope or int(_engine.core_host.call("get_frame_index"))!=30:return false
	var first := await _advance(true,true)
	if not first.get("bytes") is PackedByteArray or not _same_ink_reference(expected,first.bytes):return false
	var accepted_gpu:PackedByteArray=first.bytes
	for i in 12:
		if (await _advance(false)).is_empty() or _identity()!=wait: return false
		await process_frame
	var after := await _advance(true,true)
	if after.get("bytes")!=accepted_gpu or _identity()!=wait: return false
	if not _key(KEY_A,true) or (await _advance(true,false,func():return _key(KEY_A,false))).is_empty() \
			or (await _advance(true)).is_empty() or _identity()!=wait: return false
	after=await _advance(true,true)
	if after.get("bytes")!=accepted_gpu or _logical!=12: return false
	if scope==Idle.MESSAGE_KEY:
		# Real viewport pointer motion is dispatched normally, not admitted
		# as a semantic pointer action; the unchanged picture still has to
		# physically render because the input count changed.
		var motion:=InputEventMouseMotion.new()
		motion.position=_engine.framebuffer.get_global_rect().get_center()
		if _engine.framebuffer.screen_to_logical(motion.position).x<0 or not _engine.host_input(motion):return false
		if (await _advance(true)).is_empty() or _identity()!=wait:return false
		after=await _advance(true,true)
		if after.get("bytes")!=accepted_gpu:return false
	if not _key(KEY_ENTER,true) or not _key(KEY_ENTER,false): return false
	var changed := await _advance(true,true)
	if not changed.get("bytes") is PackedByteArray or changed.bytes==accepted_gpu or _identity()==wait:return false
	var consumed:Dictionary=JSON.parse_string(String(_engine.core_host.call("observe_input_json")))
	if int(consumed.consumed)!=1 or int(consumed.consumed_wait_sequence)!=int(wait[2]):return false
	if scope==Idle.HARD_DECIDE:return _logical==12
	# Every newly revealing page must submit a real physical frame. The
	# independent fresh PAGE wait needs its own source proof before any
	# later stable generation may retain that separately accepted image.
	var second:Array=[]
	for i in 30:
		if (await _advance(true)).is_empty():return false
		second=_identity()
		if not second.is_empty():break
	if second.is_empty() or second[0]!=Idle.MESSAGE_KEY or int(second[2])<=int(wait[2]):return false
	var new_page:=await _advance(true,true)
	if not new_page.get("bytes") is PackedByteArray or not _same_ink_reference(next_expected,new_page.bytes) or new_page.bytes==accepted_gpu:return false
	if (await _advance(false)).is_empty() or _identity()!=second:return false
	var again:=await _advance(true,true)
	return again.get("bytes")==new_page.bytes and _identity()==second and _logical==13

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [3,4] or RenderingServer.get_rendering_device()==null:
		printerr("actual Vulkan and fixture/saves/reference required");quit(2);return
	var scope:=Idle.MESSAGE_KEY if args.size()==4 else Idle.HARD_DECIDE
	var expected := FileAccess.get_file_as_bytes(args[2])
	var next_expected:=FileAccess.get_file_as_bytes(args[3]) if scope==Idle.MESSAGE_KEY else PackedByteArray()
	if expected.size()!=800*600*4 or (scope==Idle.MESSAGE_KEY and next_expected.size()!=800*600*4):quit(2);return
	_launcher=Launcher.instantiate() as UrgalLauncher
	root.add_child(_launcher)
	_launcher.save_root=args[1]
	var boot := _launcher.boot_game_dir(args[0])
	_launcher.set_process(false)
	_engine=_launcher.active_engine as UrgalSiglusEngine
	var retirement := Retire.new()
	var ok: bool=boot.get("ok",false) and _engine!=null and _engine.resolved_render_mode==UrgalSiglusEngine.RENDER_MODE_RENDER_IR
	if ok:
		await process_frame
		ok=_owned() and retirement.watch(_engine._audio_player)
		_engine.framebuffer.canvas_submitted.connect(func(_n,_t,_image):_cpu+=1)
	if ok: ok=await _exercise(expected,scope,next_expected)
	if _launcher.active_engine!=null: _launcher.stop_game()
	_launcher.queue_free()
	ok=await retirement.wait_for_all(self) and ok
	var deadline := Time.get_ticks_msec()+8000
	while root.has_node("UrgalResidentRetirement") and Time.get_ticks_msec()<deadline: await process_frame
	ok=ok and not root.has_node("UrgalResidentRetirement")
	print("SIGLUS_TEXT_IDLE_ACTUAL_VULKAN=","PASS" if ok else "FAIL"," MANUAL_SCOPE=",scope," PHYSICAL_PRESENTATIONS=",_physical,
		" RETAINED_NATIVE_TICKS=",_logical," CPU_SUBMISSIONS=",_cpu," SAME_DEVICE_COMPLETE_RASTER=EXACT_REQUIRED NATIVE_INK_ALPHA_BOUNDS=EXACT_REQUIRED")
	quit(0 if ok else 1)
