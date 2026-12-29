extends SceneTree

## Independent generated actual WGPU pixels -> same native typed-plan packet
## -> real Godot hardware raster -> resident readback and presented canvas.
## No installed game, mocked GPU, captured source media or guessed equality.
const Session := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const Capture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const Framebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")
const Renderer := preload("res://addons/urgal_core/render/urgal_affine_rd_renderer.gd")
const Executor := preload("res://addons/urgal_core/render/urgal_rd_affine_executor.gd")
const Bindings := preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")
const Cache := preload("res://addons/urgal_core/render/urgal_rd_texture_cache.gd")
const Batch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const Targets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")

class OwnerNegative extends RefCounted:
	var _mutex := Mutex.new()
	var _status: Variant

	func _record() -> bool:
		var device := RenderingServer.get_rendering_device()
		var batch := Batch.new(device,true)
		var foreign := Batch.new(device,true)
		var bindings := Bindings.new()
		var cache := Cache.new(bindings)
		var targets := Targets.new()
		var executor := Executor.new()
		var other := Executor.new()
		var size := Vector2i(8,8)
		var draws: Array[Dictionary] = []
		var ok: bool = cache.initialize(device,batch) and targets.initialize(device,false).ok
		var target := targets.allocate(size,true) if ok else RID()
		var framebuffer := targets.framebuffer(target,size,1)
		ok = ok and framebuffer.is_valid() and not other.initialize(device,cache,foreign).ok \
			and executor.initialize(device,cache,batch).ok
		# Valid attachment but no active owned batch must leave its generation unchanged.
		ok = ok and not executor.record(framebuffer,Color.BLACK,draws,bindings.render_entries()).ok \
			and not targets.mark_drawn(target,size,1,batch)
		# Reopening the same wrapper/cache/batch on the same device still expires the exact borrow.
		cache.dispose()
		ok = ok and cache.initialize(device,batch) and batch.begin(true) \
			and not executor.record(framebuffer,Color.BLACK,draws,bindings.render_entries()).ok \
			and batch.snapshot().draw_lists == 0 and not targets.mark_drawn(target,size,1,batch)
		batch.finish()
		executor.dispose()
		other.dispose()
		cache.dispose()
		targets.dispose()
		return ok

	func run() -> void:
		var ok := _record()
		_mutex.lock()
		_status = ok
		_mutex.unlock()

	func result() -> Variant:
		_mutex.lock()
		var status: Variant = _status
		_mutex.unlock()
		return status

class FixtureHost extends RefCounted:
	var rows: Array[Dictionary] = []
	var generation := 0
	func is_instance_active() -> bool: return true
	func get_frame_index() -> int: return generation
	func get_render_ir_texture_count() -> int: return rows.size()
	func get_render_ir_texture_key(index: int) -> String: return rows[index].key
	func get_render_ir_texture_hash(index: int) -> String: return rows[index].key.substr(4)
	func get_render_ir_texture_width(index: int) -> int: return rows[index].width
	func get_render_ir_texture_height(index: int) -> int: return rows[index].height
	func get_render_ir_texture_rgba8(index: int) -> PackedByteArray: return rows[index].rgba


func _initialize() -> void:
	call_deferred("_run")


func _surface(size: Vector2i) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var display := Framebuffer.new()
	viewport.add_child(display)
	display.size = Vector2(size)
	return {"viewport":viewport,"display":display}


func _wait(session: Session, mode: String, generation := 0) -> Dictionary:
	var deadline := Time.get_ticks_msec()+12000
	while Time.get_ticks_msec() < deadline:
		var result: Dictionary
		match mode:
			"render": result = session.poll()
			"capture": result = session.take_capture(generation)
			"close": result = session.poll_close()
		if not result.is_empty(): return result
		await process_frame
	return {"ok":false,"error":"Affine resident "+mode+" timeout"}


func _compare(actual: PackedByteArray, expected: PackedByteArray) -> Dictionary:
	if actual.size() != expected.size(): return {"ok":false,"unequal":-1,"max_delta":-1}
	var unequal := 0
	var maximum := 0
	for i in actual.size():
		var difference := absi(int(actual[i])-int(expected[i]))
		if difference > 0: unequal += 1
		maximum = maxi(maximum,difference)
	return {"ok":unequal == 0,"unequal":unequal,"max_delta":maximum}


func _safe_file(directory: String, value: Variant) -> PackedByteArray:
	if not value is String or value.is_empty() or value.get_file() != value or value.contains(".."):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(directory.path_join(value))


func _exercise(directory: String, frames: Array, session: Session, capture: Capture,
		fixture: FixtureHost, actual: Dictionary, reference: Dictionary) -> bool:
	var all_ok := true
	var generation := 0
	var names := {}
	for case_value in frames:
		if not case_value is Dictionary: return false
		var frame: Dictionary = case_value
		if not frame.get("name") is String or names.has(frame.name) or int(frame.width) != 64 or int(frame.height) != 64:
			return false
		names[frame.name] = true
		generation += 1
		fixture.generation = generation
		fixture.rows.clear()
		for texture in frame.textures:
			var rgba := _safe_file(directory,texture.file)
			var width := int(texture.width)
			var height := int(texture.height)
			if width <= 0 or height <= 0 or rgba.size() != width*height*4: return false
			fixture.rows.append({"key":String(texture.key),"width":width,"height":height,"rgba":rgba})
		var expected := _safe_file(directory,frame.expected)
		if expected.size() != 64*64*4: return false
		var captured := capture.capture(fixture,{},generation)
		if not captured.ok: push_error(captured.error); return false
		var plan := {"schema":"urgal.render.affine.v1","frame_index":generation,
			"logical_width":64,"logical_height":64,"logical_size":[64,64],
			"sequence":frame.sequence,"stream":frame.stream,"commands":frame.commands}
		if not session.submit_owned(plan,captured.packet,generation,true):
			push_error("Actual affine plan was not queued: "+frame.name); return false
		var rendered := await _wait(session,"render",generation)
		if not rendered.ok or rendered.get("generation") != generation or rendered.get("capture_status") != "pending":
			push_error("Actual affine draw refused: "+str(rendered)); return false
		var stats: Dictionary = rendered.get("submission_stats",{})
		if stats.get("draw_lists",-1) != 1 or stats.get("draw_calls",-1) != frame.commands.size()-1:
			push_error("Actual hardware draw count unavailable or incorrect: "+str(stats)); return false
		for key: String in ["dispatches","copies","submits","syncs","readbacks"]:
			if stats.get(key,-1) != 0:
				push_error("Ordinary affine list unexpectedly copied/fenced: "+key); return false
		var read := await _wait(session,"capture",generation)
		if not read.ok: push_error(str(read)); return false
		if actual.display.surface != null or not actual.display.texture is Texture2DRD:
			push_error("Affine renderer fabricated a CPU submission"); return false
		var stage2 := _compare(read.bytes,expected)
		if not reference.display.present_rgba8(Vector2i(64,64),expected): return false
		for i in 3: await process_frame
		await RenderingServer.frame_post_draw
		var a: Image = actual.viewport.get_texture().get_image()
		var b: Image = reference.viewport.get_texture().get_image()
		var stage3 := _compare(a.get_data() if a != null else PackedByteArray(),
			b.get_data() if b != null else PackedByteArray())
		print("AFFINE_GPU_CASE ",frame.name," STAGE2_UNEQUAL=",stage2.unequal," MAX_DELTA=",stage2.max_delta,
			" STAGE3_UNEQUAL=",stage3.unequal)
		all_ok = all_ok and stage2.ok and stage3.ok
	# A changed native selector must fail, not draw the previous plan again.
	var last: Dictionary = frames.back()
	generation += 1
	fixture.generation = generation
	var negative := capture.capture(fixture,{},generation)
	var bad_commands: Array = last.commands.duplicate(true)
	bad_commands[1].blend = "unknown_native_selector"
	var refused := {"schema":"urgal.render.affine.v1","frame_index":generation,
		"logical_width":64,"logical_height":64,"logical_size":[64,64],
		"sequence":str(generation),"stream":last.stream,"commands":bad_commands}
	if not negative.ok or not session.submit_owned(refused,negative.packet,generation,true):
		return false
	var refusal := await _wait(session,"render",generation)
	if refusal.ok or session.take_capture(generation).get("ok",false): return false
	return all_ok and names.size() == 8


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or RenderingServer.get_rendering_device() == null:
		push_error("Real Godot RenderingDevice and generated WGPU oracle required")
		quit(1); return
	var directory: String = args[0]
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("matrix.json")))
	if not manifest is Dictionary or manifest.get("schema") != "ethornell.host-render-plan-oracle.v1" \
			or manifest.get("reference_backend") not in ["Vulkan","Gl","Dx12","Metal","BrowserWebGpu"] \
			or not manifest.get("cases") is Array or manifest.cases.size() != 8:
		push_error("Invalid generated WGPU matrix")
		quit(1); return
	print("AFFINE_WGPU_REFERENCE_BACKEND=",manifest.reference_backend)
	var owner_check := OwnerNegative.new()
	RenderingServer.call_on_render_thread(owner_check.run)
	var deadline := Time.get_ticks_msec()+12000
	while owner_check.result() == null and Time.get_ticks_msec() < deadline:
		await process_frame
	if owner_check.result() != true:
		push_error("Affine raster borrowed a foreign or stale device/command owner")
		quit(1); return
	print("AFFINE_EXECUTOR_OWNER=PASS FOREIGN_BATCH_REFUSED INACTIVE_BATCH_REFUSED EXPIRED_CACHE_BORROW_REFUSED")
	var actual := _surface(Vector2i(64,64))
	var reference := _surface(Vector2i(64,64))
	var capture := Capture.new()
	var fixture := FixtureHost.new()
	var session := Session.new(actual.display,func(): return Renderer.new(),capture.source())
	var ok := await _exercise(directory,manifest.cases,session,capture,fixture,actual,reference)
	var closed := session.begin_close()
	var receipt := await _wait(session,"close") if closed else {"ok":false}
	actual.viewport.queue_free()
	reference.viewport.queue_free()
	if ok and receipt.ok:
		print("ETHORNELL_AFFINE_WGPU_GODOT=PASS CASES=8 STAGE2_EXACT STAGE3_EXACT NO_CPU_FRAME UNKNOWN_REFUSED SINGLE_RASTER_LIST")
		quit(0)
	else:
		push_error("Independent actual affine GPU matrix failed")
		quit(1)
