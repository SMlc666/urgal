extends SceneTree

## Capture the production launcher, not the renderer-only oracle player.
## The candidate never receives the oracle's JSON, images or frame manifest.
## Use the same ordinary --game-dir entry point, then deliver fixed dt and
## viewport input for a deterministic comparison (explicit accepted CPU or
## resident hardware capture, not a fabricated scanout).

const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")


func _initialize() -> void:
	call_deferred("_run")


func _option(prefix: String, fallback: String = "") -> String:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	return fallback


func _fail(message: String) -> void:
	printerr("[FAIL] Urgal launcher capture: " + message)
	quit(2)


func _write(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var ok := file.store_buffer(bytes)
	file.close()
	return ok


## Explicit capture from the actual normal hardware presentation packet.
## Zero-time polling only while a native frame is pending must not lead
## the VM or native clock. Never consult the reference capture directory.
func _resident_frame(launcher: UrgalLauncher, engine: UrgalSiglusEngine, generation: int) -> Dictionary:
	var deadline := Time.get_ticks_msec()+8000
	while launcher.active_engine==engine and Time.get_ticks_msec()<deadline:
		if engine._resident.is_pending():
			await process_frame
			if launcher.active_engine!=engine: break
			launcher._process(0.0)
			continue
		if engine._resident_generation!=generation: break
		var cap := engine.take_native_frame_capture(generation)
		if cap.is_empty():
			await process_frame
			continue
		return cap
	return {"ok":false,"error":"Actual normal resident image not accepted or observer unavailable"}


func _run() -> void:
	var output := _option("--capture-dir=")
	var require_resident := "--require-resident" in OS.get_cmdline_user_args()
	var family := _option("--expect-family=")
	var frame_arg := _option("--frames=", "6")
	var dt_arg := _option("--dt-ms=", "16")
	var game_dir := _option("--game-dir=")
	var search_dir := _option("--core-search-dir=")
	var search_game := _option("--fixture-game-dir=")
	var path_test := not search_dir.is_empty() and not search_game.is_empty() and game_dir.is_empty()
	if (not path_test and (game_dir.is_empty() or not search_dir.is_empty() or not search_game.is_empty())) \
			or output.is_empty() or family not in ["siglus", "reallive","avg32"] \
			or not frame_arg.is_valid_int() or not dt_arg.is_valid_int():
		_fail("Expected --game-dir=... or --fixture-game-dir=... --core-search-dir=... plus --capture-dir=... --expect-family=siglus|reallive|avg32")
		return
	var frame_count := int(frame_arg)
	var dt_ms := int(dt_arg)
	if frame_count < 1 or frame_count > 120 or dt_ms < 1 or dt_ms > 1000 \
			or FileAccess.file_exists(output.path_join("manifest.json")) \
			or DirAccess.make_dir_recursive_absolute(output) != OK:
		_fail("Invalid or already completed capture directory / frame limits")
		return

	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	if path_test:
		# Only supply the fixture's native core location. The real launcher
		# still owns normal detection, boot, stepping and capture.
		launcher.registry.register_engine("siglus", func() -> UrgalEngine:
			var candidate := UrgalSiglusEngine.new()
			candidate.core_search_dirs = PackedStringArray([search_dir])
			return candidate)
		var opened := launcher.boot_game_dir(search_game)
		if not bool(opened.get("ok", false)):
			_fail(String(opened.get("message", "Native launcher failed")))
			return
	# The actual .tscn _ready() has already handled --game-dir. Turn off only
	# automatic scheduling so exactly these selected ticks reach _process.
	launcher.set_process(false)
	var engine := launcher.active_engine as UrgalSiglusEngine
	if engine == null or engine.detected_family != family or engine.framebuffer == null \
			or String(engine.get_runtime_status().get("core_name", "")) != "urgal_siglus_core":
		_fail("Production launcher did not activate the expected native engine")
		return
	await process_frame
	var fb := engine.framebuffer
	if require_resident and (RenderingServer.get_rendering_device()==null or engine.resolved_render_mode!=engine.RENDER_MODE_RENDER_IR or engine._resident==null):
		_fail("Expected actual production resident hardware presentation")
		return
	fb.perf_sample = true
	var cpu_submissions := [0]
	fb.canvas_submitted.connect(func(_n,_t,_image): cpu_submissions[0]+=1)
	var resident_rows := []
	var width := 0
	var height := 0
	var frame_indices: Array[int] = []

	for frame in range(frame_count):
		# Match the reference sequence's logical pointer and key presses, using
		# ordinary viewport events on this side. A half-pixel avoids float roundoff.
		var rect := fb.get_global_rect()
		var logical := Vector2(fb.logical_size)
		var scale_factor := minf(rect.size.x / logical.x, rect.size.y / logical.y)
		if scale_factor <= 0.0:
			_fail("The launcher's framebuffer has no viewport geometry")
			return
		var pointer := InputEventMouseMotion.new()
		var origin := rect.position + (rect.size - logical * scale_factor) * 0.5
		pointer.position = origin + Vector2(120.5 + 4 * frame, 80.5 + 2 * frame) * scale_factor
		launcher._unhandled_input(pointer)
		var key := InputEventKey.new()
		key.keycode = (KEY_A + frame % 26) as Key
		key.pressed = true
		launcher._unhandled_input(key)

		var previous_submission := fb.perf_submit_sequence
		var prior_clock := engine.virtual_clock_ms
		if require_resident and not engine.request_native_frame_capture():
			_fail("Explicit actual resident frame observer refused")
			return
		launcher._process(float(dt_ms) / 1000.0)
		var bytes := PackedByteArray()
		var size := Vector2i.ZERO
		if require_resident:
			if launcher.active_engine!=engine or not engine._resident.is_pending() or engine._resident_pending_generation!=frame+1:
				_fail("Actual ordinary native VM did not queue the expected resident generation")
				return
			var cap := await _resident_frame(launcher,engine,frame+1)
			if not cap.get("ok",false) or launcher.active_engine!=engine or engine.virtual_clock_ms!=prior_clock+dt_ms:
				_fail("Native resident observer failed: "+str(cap.get("error","clock/owner")))
				return
			var stats: Dictionary = engine._resident_submission_stats
			if fb.perf_submit_sequence!=previous_submission or fb.surface!=null or not fb.texture is Texture2DRD 					or engine._reference_renderer!=null or engine._resident_generation!=frame+1 or stats.get("direct_image_presentations")!=1 					or stats.get("buffer_resolves")!=0 or stats.get("readbacks")!=0 or stats.get("submits")!=0 or stats.get("syncs")!=0 					or stats.get("copies")!=stats.get("image_copies") 					or (engine.last_step_flags & (UrgalSiglusEngine.IR_DIRTY|UrgalSiglusEngine.FRAME_DIRTY))!=UrgalSiglusEngine.IR_DIRTY:
				_fail("Actual resident frame substituted CPU/local/resolve output")
				return
			bytes=cap.bytes
			size=cap.size
			resident_rows.append({"generation":frame+1,"native_flags":engine.last_step_flags,"virtual_clock_ms":engine.virtual_clock_ms,
				"direct_image_presentations":stats.direct_image_presentations,"buffer_resolves":stats.buffer_resolves,
				"readbacks":stats.readbacks,"submits":stats.submits,"syncs":stats.syncs,"copies":stats.copies,
				"image_copies":stats.image_copies,"clears":stats.clears,"dispatches":stats.dispatches})
		else:
			if launcher.active_engine != engine or fb.perf_submit_sequence <= previous_submission 					or (engine.last_step_flags & UrgalSiglusEngine.FRAME_DIRTY) == 0:
				var active := launcher.active_engine == engine
				var submitted := fb.perf_submit_sequence if is_instance_valid(fb) else -1
				_fail("Frame %d: active=%s flags=%d submissions=%d/%d detail=%s" % [
					frame + 1, active, engine.last_step_flags, submitted, previous_submission, engine.last_error
				])
				return
			if (engine.last_step_flags & UrgalSiglusEngine.CPU_FRAME_OMITS_EMOTE) != 0:
				launcher.stop_game()
				_fail("Frame %d: E-mote composition is not supported by the native CPU framebuffer" % (frame + 1))
				return
			var image := fb.surface.image
			bytes=image.get_data()
			size=image.get_size()
		if frame == 0:
			width = size.x
			height = size.y
		if size!=Vector2i(width,height) or bytes.size()!=width*height*4:
			_fail("Framebuffer dimensions changed inside the selected capture")
			return

		# Independent capture from the core just stepped via the launcher's
		# production node; neither plan nor pixels are loaded from the reference.
		var plan_text := String(engine.core_host.call("acquire_render_ir_json"))
		var plan: Variant = JSON.parse_string(plan_text)
		var actual_frame := int(engine.core_host.call("get_frame_index"))
		if not plan is Dictionary or actual_frame != frame + 1:
			_fail("Native draw plan absent or step index unexpected at frame %d (got %d)" % [frame + 1, actual_frame])
			return
		frame_indices.append(actual_frame)
		if not _write(output.path_join("frame_%d_ir.json" % frame), plan_text.to_utf8_buffer()) \
				or not _write(output.path_join("frame_%d_fb.rgba" % frame), bytes):
			_fail("Could not write candidate capture")
			return

	var manifest := {
		"engine": family, "width": width, "height": height,
		"frame_count": frame_count, "frame_indices": frame_indices,
		"capture_origin": "urgal_launcher_gpu_resident" if require_resident else "urgal_launcher_cpu",
	}
	if require_resident:
		if cpu_submissions[0]!=0 or engine._cpu_presented_frames!=0 or engine._resident_queued_frames!=frame_count or engine._resident_presented_frames!=frame_count:
			_fail("Actual ordinary native hardware frame receipts incomplete")
			return
		manifest["device"] = RenderingServer.get_rendering_device().get_device_name()
		manifest["cpu_submissions"] = cpu_submissions[0]
		manifest["resident_rows"] = resident_rows
		manifest["native_step_ms"] = dt_ms
	var retirement := RETIREMENT.new()
	if not retirement.watch(engine._audio_player):
		_fail("Native ordinary audio owner unavailable at retirement")
		return
	launcher.stop_game()
	launcher.queue_free()
	if not await retirement.wait_for_all(self):
		_fail("Native ordinary audio owner did not retire")
		return
	if require_resident:
		await process_frame
		var deadline := Time.get_ticks_msec()+8000
		while root.has_node("UrgalResidentRetirement") and Time.get_ticks_msec()<deadline: await process_frame
		if root.has_node("UrgalResidentRetirement"):
			_fail("Actual resident graph close not acknowledged")
			return
		manifest["resident_retired"] = true
	if not _write(output.path_join("manifest.json"), JSON.stringify(manifest).to_utf8_buffer()):
		_fail("Could not publish completed local capture")
		return
	print("[OK] Production launcher %s capture: %s %d frame(s) %dx%d" % ["resident" if require_resident else "CPU",family,frame_count,width,height])
	quit(0)
