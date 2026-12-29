extends SceneTree

## Capture the production launcher, not the renderer-only oracle player.
## The candidate never receives the oracle's JSON, images or frame manifest.
## Use the same ordinary --game-dir entry point, then deliver fixed dt and
## viewport input for a deterministic comparison (CPU surface, not scanout).

const LAUNCHER := preload("res://scenes/urgal_main.tscn")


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


func _run() -> void:
	var output := _option("--capture-dir=")
	var family := _option("--expect-family=")
	var frame_arg := _option("--frames=", "6")
	var dt_arg := _option("--dt-ms=", "16")
	var game_dir := _option("--game-dir=")
	var search_dir := _option("--core-search-dir=")
	var search_game := _option("--fixture-game-dir=")
	var path_test := not search_dir.is_empty() and not search_game.is_empty() and game_dir.is_empty()
	if (not path_test and (game_dir.is_empty() or not search_dir.is_empty() or not search_game.is_empty())) \
			or output.is_empty() or family not in ["siglus", "reallive"] \
			or not frame_arg.is_valid_int() or not dt_arg.is_valid_int():
		_fail("Expected --game-dir=... or --fixture-game-dir=... --core-search-dir=... plus --capture-dir=... --expect-family=siglus|reallive")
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
	fb.perf_sample = true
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
		launcher._process(float(dt_ms) / 1000.0)
		if launcher.active_engine != engine or fb.perf_submit_sequence <= previous_submission \
				or (engine.last_step_flags & UrgalSiglusEngine.FRAME_DIRTY) == 0:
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
		if frame == 0:
			width = image.get_width()
			height = image.get_height()
		if image.get_width() != width or image.get_height() != height:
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
				or not _write(output.path_join("frame_%d_fb.rgba" % frame), image.get_data()):
			_fail("Could not write candidate capture")
			return

	var manifest := {
		"engine": family, "width": width, "height": height,
		"frame_count": frame_count, "frame_indices": frame_indices,
		"capture_origin": "urgal_launcher_cpu",
	}
	launcher.stop_game()
	if not _write(output.path_join("manifest.json"), JSON.stringify(manifest).to_utf8_buffer()):
		_fail("Could not publish completed local capture")
		return
	print("[OK] Production launcher CPU capture: %s %d frame(s) %dx%d" % [family, frame_count, width, height])
	quit(0)
