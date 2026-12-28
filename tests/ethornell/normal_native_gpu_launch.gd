extends SceneTree

## Same normal builtin launcher, VFS and actual authored VM as the CPU
## contract. Only the normal hardware capability is chosen automatically.
const Retirement := preload("res://tests/fixture_audio_retirement.gd")

var _failed := false
var _cpu_frames := 0
var _phase := "boot"


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool,message: String) -> bool:
	if not condition:
		_failed = true
		printerr("[FAIL]["+_phase+"] "+message)
	return condition


func _deadline() -> void:
	# If a GDScript runtime error terminates a test coroutine, still finish
	# with an explicit nonzero outcome instead of leaving an orphan window.
	printerr("[FAIL] Ordinary native GPU fixture did not finish in phase "+_phase)
	quit(1)


func _owner_error(launcher: UrgalLauncher, engine: UrgalEthornellEngine) -> String:
	var detail := engine.last_error if engine != null else ""
	if is_instance_valid(launcher.status_label):
		detail += " launcher="+launcher.status_label.text
	return detail


func _key(launcher: UrgalLauncher,code: Key,down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = down
	launcher._unhandled_input(event)


func _frame(launcher: UrgalLauncher, engine: UrgalEthornellEngine, generation_before: int) -> Dictionary:
	var deadline := Time.get_ticks_msec()+12000
	while Time.get_ticks_msec()<deadline:
		await process_frame
		if launcher.active_engine != engine:
			return {"ok":false,"error":"Actual native GPU session stopped: "+_owner_error(launcher,engine)}
		# Poll the ordinary host tick only until the expected displayed
		# owner is accepted. Explicit GPU readback can then complete
		# without another VM step or changing the observed generation.
		var generation := int(engine.get_runtime_status().resident_generation)
		if generation <= generation_before:
			launcher._process(0.0)
			if launcher.active_engine != engine:
				return {"ok":false,"error":"Actual native GPU session stopped: "+_owner_error(launcher,engine)}
			generation = int(engine.get_runtime_status().resident_generation)
		if generation <= generation_before: continue
		var captured := engine.take_native_frame_capture(generation)
		if captured.is_empty(): continue
		return captured
	return {"ok":false,"error":"Actual native GPU capture not accepted"}


# A native step index may advance while returning no IR_DIRTY at all.
# Observe only the actual resident submission owner: drain an in-flight
# accepted plan before requesting the next input/capture generation.
func _settle_resident(launcher: UrgalLauncher,engine: UrgalEthornellEngine) -> bool:
	var deadline := Time.get_ticks_msec()+12000
	while Time.get_ticks_msec()<deadline:
		if launcher.active_engine!=engine or engine._resident==null:
			return false
		if not engine._resident.is_pending():
			return true
		await process_frame
		launcher._process(0.0)
	return false


func _color(receipt: Dictionary, expected: Color) -> bool:
	if not receipt.get("ok",false): return false
	var pixels: PackedByteArray = receipt.get("bytes",PackedByteArray())
	if pixels.size() != 800*600*4: return false
	var wanted := [expected.r8,expected.g8,expected.b8,expected.a8]
	# The authored BGI fixture is a uniform real native bitmap. Compare
	# the complete GPU source plane, not a hand-picked screenshot pixel.
	for i in range(0,pixels.size(),4):
		for j in 4:
			if pixels[i+j] != wanted[j]: return false
	return true


# Required live-state milestones stop immediately on refusal. The caller
# retires the real ordinary session even when an intermediate gate fails.
func _exercise(launcher: UrgalLauncher,engine: UrgalEthornellEngine,args: PackedStringArray,
		patches: Dictionary) -> bool:
	var mode := args[2]
	var save_file := launcher.save_sandbox.get_game_dir().path_join("BGI.gdb")
	engine.framebuffer.canvas_submitted.connect(func(_i,_t,_image): _cpu_frames += 1)
	_phase = "first resident"
	if not _check(engine.request_native_frame_capture(),"first explicit native frame capture request"):
		return false
	if not _check(not engine.request_native_frame_capture(),"duplicate observer request denied"):
		return false
	launcher._process(0.016)
	var first := await _frame(launcher,engine,0)
	var expected := Color8(0,0,200) if mode=="selected" else Color8(200,0,0)
	if not _check(_color(first,expected),"real first GPU bitmap exact: "+str(first.get("error",""))):
		return false
	if not _check(launcher.active_engine==engine and is_instance_valid(engine.framebuffer),
		"first resident remains owned: "+_owner_error(launcher,engine)):
		return false
	_check(engine.framebuffer.surface==null and engine.framebuffer.texture is Texture2DRD and _cpu_frames==0,
		"resident main graph texture, no CPU image submission")
	_check(not FileAccess.file_exists(save_file),"idle VM not saved")
	var status := engine.get_runtime_status()
	_check(status.software_audio_frames>0 and status.software_audio_peak>0.001,"actual native synthetic PCM nonzero")
	var stats: Dictionary = status.get("resident_submission_stats",{})
	_check(stats.get("draw_lists",-1)==1 and int(stats.get("draw_calls",0))>0,
		"actual ordinary native hardware raster list")
	for key: String in ["copies","submits","syncs","readbacks","dispatches"]:
		_check(stats.get(key,-1)==0,"ordinary hardware list did no extra "+key)
	if _failed: return false
	var first_generation: int = status.resident_generation
	_phase = "same-root writer"
	var duplicate := launcher.boot_game_dir(args[0],"",patches)
	if not _check(not duplicate.get("ok",false) and launcher.active_engine==engine and "save root is already in use" in String(duplicate.get("message","")),
		"same-root writer refuses without retiring visible resident"):
		return false
	_phase = "wrong key"
	_key(launcher,KEY_ESCAPE,true)
	launcher._process(0.016)
	_key(launcher,KEY_ESCAPE,false)
	for i in 3:
		await process_frame
		launcher._process(0.0)
	if not _check(launcher.active_engine==engine and not FileAccess.file_exists(save_file),
		"wrong key retained native wait: "+_owner_error(launcher,engine)):
		return false
	if not _check(await _settle_resident(launcher,engine),
		"previous resident retired: "+_owner_error(launcher,engine)):
		return false
	var before_enter := int(engine.get_runtime_status().resident_generation)
	if not _check(before_enter>=first_generation,"current accepted resident generation"):
		return false
	_phase = "second resident"
	if not _check(engine.request_native_frame_capture(),"second explicit native frame capture request"):
		return false
	_key(launcher,KEY_ENTER,true)
	launcher._process(0.016)
	var green := await _frame(launcher,engine,before_enter)
	if not _check(_color(green,Color8(0,200,0)),"actual native Enter produced exact green resident: "+str(green.get("error",""))):
		return false
	_check(FileAccess.file_exists(save_file) and not FileAccess.file_exists(args[0].path_join("BGI.gdb")),
		"actual isolated normal native save")
	_check(_cpu_frames==0,"ordinary hardware mode never submitted a CPU frame")
	if _failed: return false
	_phase = "native quit"
	_key(launcher,KEY_ENTER,false)
	launcher._process(0.016)
	var deadline := Time.get_ticks_msec()+12000
	while launcher.active_engine!=null and Time.get_ticks_msec()<deadline:
		await process_frame
		launcher._process(0.0)
	return _check(launcher.active_engine==null,"native quit retired ordinary launcher owner")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=3 or RenderingServer.get_rendering_device()==null:
		printerr("Actual Godot Vulkan and generated BGI fixture required")
		quit(2); return
	create_timer(75.0).timeout.connect(_deadline)
	var launcher := load(ProjectSettings.get_setting("application/run/main_scene")).instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.set_process(false)
	launcher.save_root = args[1]
	var mode := args[2]
	var patches := {"disabled_ids":["blue_patch"]} if mode=="disabled" else {}
	var boot := launcher.boot_game_dir(args[0],"",patches)
	_check(boot.get("ok",false) and int(boot.get("patch_count",-1)) == (1 if mode=="selected" else 0),
		"normal GPU launcher boot: "+str(boot.get("message","")))
	var engine := launcher.active_engine as UrgalEthornellEngine
	if engine==null or _failed:
		launcher.stop_game(); launcher.queue_free(); quit(1); return
	await process_frame
	_check(engine.get_runtime_status().presentation_mode == "render_ir","ordinary native hardware auto-selection")
	var retirement := Retirement.new()
	var watched := 0
	for node in engine.get_player().get_children():
		if node is AudioStreamPlayer and retirement.watch(node): watched+=1
	_check(watched==1,"actual native PCM player owner")
	if not _failed:
		if not await _exercise(launcher,engine,args,patches): _failed=true
	_phase = "owner retirement"
	if launcher.active_engine!=null: launcher.stop_game()
	engine=null
	launcher.queue_free()
	_check(await retirement.wait_for_all(self),"native PCM transport released")
	var deadline := Time.get_ticks_msec()+12000
	while root.has_node("UrgalResidentRetirement") and Time.get_ticks_msec()<deadline:
		await process_frame
	_check(not root.has_node("UrgalResidentRetirement"),"actual resident close acknowledged")
	if not _failed:
		print("ETHORNELL_NORMAL_GPU_LAUNCH=PASS ENGINE=BUILTIN NATIVE_VM=REAL_AUTHORED GPU_EXACT CPU_SUBMISSIONS=0 AUDIO=NONZERO INPUT=ESC_NEGATIVE_ENTER_GREEN SAVE=ISOLATED SAME_ROOT_RETAINED=PASS QUIT=OWNED")
	quit(1 if _failed else 0)
