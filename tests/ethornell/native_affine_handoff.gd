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
