extends SceneTree
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const RETIREMENT := preload("res://tests/fixture_audio_retirement.gd")
# Failure budget only. Both actual hard-wait identities drive progression.
const MAX_STEPS := 360

func _initialize() -> void:
	call_deferred("_run")

func _fail(reason: String) -> void:
	printerr("MWND_NEXT_FAIL: " + reason)
	quit(1)

func _digest(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK or ctx.update(bytes) != OK:
		return ""
	return ctx.finish().hex_encode()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[0] != "--generated-siglus-mwnd-next" or not args[1].begins_with("--game-dir="):
		_fail("explicit authored fixture required")
		return
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	launcher.set_process(false)
	var engine := launcher.active_engine as UrgalSiglusEngine
	if engine == null or engine.detected_family != "siglus" or engine.framebuffer == null:
		_fail("ordinary generated launch failed")
		return
	if engine.resolved_render_mode != UrgalSiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER:
		_fail("ordinary launcher did not select the CPU framebuffer")
		return
	await process_frame
	var retirement := RETIREMENT.new()
	var playback_bound := retirement.watch(engine._audio_player)
	var fb := engine.framebuffer
	fb.perf_sample = true
	var submitted_sizes: Array[Vector2i] = []
	var resize_frames: Array[int] = []
	fb.canvas_submitted.connect(func(_sequence: int, _stamp: int, image: Image) -> void:
		submitted_sizes.append(image.get_size()))
	var host := engine.core_host
	var rows := []
	var times := []
	var first_wait := 0
	var first_candidate_wait := 0
	var first_candidate_hash := ""
	var first_stable := 0
	var down_frame := 0
	var release_frame := 0
	var receipt_frame := 0
	var new_ink_frame := 0
	var next_wait_frame := 0
	var next_wait_seq := 0
	var next_wait_hash := ""
	var next_stable := 0
	var release_route_us := 0
	var release_to_ink_cpu_us := 0
	var blank_hash := ""
	var a_hash := ""
	var z_hash := ""
	var saw_clear := false
	for frame in MAX_STEPS:
		var frame_no := frame + 1
		var send_down := down_frame == 0 and first_stable >= 2
		var send_release := down_frame > 0 and release_frame == 0
		if send_down or send_release:
			# Revalidate the latest actual completed-page offer before both
			# route events. Never derive the action from the fixture clock.
			var previous: Array = rows.back()
			var previous_obs: Dictionary = JSON.parse_string(previous[9])
			if int(previous_obs.scope) != 1 or (int(previous_obs.offers) & 1) == 0 or int(previous_obs.wait_sequence) <= 0 or int(previous_obs.consumed) != 0 or int(previous[4]) != 219 or String(previous[5]) != first_candidate_hash:
				_fail("no real complete first-page hard Enter offer")
				return
			if send_down:
				if int(previous_obs.wait_sequence) != first_candidate_wait:
					_fail("stable wait identity changed before key down")
					return
				first_wait = first_candidate_wait
				down_frame = frame_no
			else:
				if frame_no != down_frame + 1 or int(previous_obs.wait_sequence) != first_wait:
					_fail("held key changed wait identity")
					return
				release_frame = frame_no
			var key := InputEventKey.new()
			key.physical_keycode = KEY_ENTER
			key.keycode = KEY_ENTER
			key.pressed = send_down
			var route_begin := Time.get_ticks_usec()
			if not engine.forward_viewport_input(key):
				_fail("normal input route refused")
				return
			if send_release:
				release_route_us = Time.get_ticks_usec() - route_begin
		var before := fb.perf_submit_sequence
		submitted_sizes.clear()
		var old_size := fb.logical_size
		var t0 := Time.get_ticks_usec()
		launcher._process(0.016)
		var duration := Time.get_ticks_usec() - t0
		if launcher.active_engine != engine or engine.last_step_flags < 0 or engine.virtual_clock_ms != (frame + 1) * 16:
			_fail("step or logical clock failed")
			return
		if (engine.last_step_flags & UrgalSiglusEngine.FRAME_DIRTY) == 0 or (engine.last_step_flags & UrgalSiglusEngine.IR_DIRTY) != 0:
			_fail("non-CPU or stale frame submission")
			return
		var sequence := fb.perf_submit_sequence - before
		if old_size != fb.logical_size:
			resize_frames.append(frame_no)
		# A resize must publish only the complete native frame. The old
		# configure()+present() sequence inserted a provisional blank image.
		if sequence != 1 or submitted_sizes != [fb.logical_size]:
			_fail("native CPU delivery missing, surplus or provisional")
			return
		var image := fb.surface.image
		var rgba := image.get_data()
		if host.call("get_frame_index") != frame + 1 or image.get_width() != 800 or image.get_height() != 600 or rgba.size() != 800*600*4:
			_fail("native frame identity or dimensions changed")
			return
		var ir := String(host.call("acquire_render_ir_json"))
		var parsed: Variant = JSON.parse_string(ir)
		if not parsed is Dictionary or parsed.get("passes", []).is_empty():
			_fail("missing native render IR")
			return
		var commands := 0
		for pass_item: Dictionary in parsed["passes"]:
			commands += pass_item.get("commands", []).size()
		var textures := []
		for i in int(host.call("get_render_ir_texture_count")):
			var bytes: PackedByteArray = host.call("get_render_ir_texture_rgba8", i)
			var w := int(host.call("get_render_ir_texture_width", i))
			var h := int(host.call("get_render_ir_texture_height", i))
			if w <= 0 or h <= 0 or bytes.size() != w*h*4:
				_fail("invalid texture bytes")
				return
			var texture_digest := _digest(bytes)
			if texture_digest.length() != 64:
				_fail("texture digest failed")
				return
			textures.append([host.call("get_render_ir_texture_id", i), host.call("get_render_ir_texture_key", i), host.call("get_render_ir_texture_hash", i), w, h, texture_digest])
		if commands <= 0 or textures.is_empty():
			_fail("native IR commands or textures absent")
			return
		var pcm: PackedByteArray = host.call("pull_audio_f32_bytes", 768)
		if pcm.size() != 768*8 or pcm.count(0) != pcm.size():
			_fail("silent authored fixture has unexpected PCM")
			return
		var obs := String(host.call("observe_input_json"))
		var parsed_event: Variant = JSON.parse_string(obs)
		if not parsed_event is Dictionary or int(parsed_event.get("schema", 0)) != 1 or int(parsed_event.get("frame", -1)) != frame_no:
			_fail("native observation absent or stale")
			return
		var event: Dictionary = parsed_event
		var pixel_hash := _digest(rgba)
		var ir_hash := _digest(ir.to_utf8_buffer())
		var texture_hash := _digest(JSON.stringify(textures).to_utf8_buffer())
		var pcm_hash := _digest(pcm)
		if pixel_hash.length() != 64 or ir_hash.length() != 64 or texture_hash.length() != 64 or pcm_hash.length() != 64:
			_fail("frame evidence digest failed")
			return
		if frame == 0:
			blank_hash = pixel_hash
			if commands != 1:
				_fail("initial blank witness absent")
				return
		if a_hash.is_empty() and down_frame == 0 and commands == 3:
			if pixel_hash == blank_hash:
				_fail("first glyph has no actual ink")
				return
			a_hash = pixel_hash
		if int(event.consumed) != 0:
			if frame_no != release_frame or int(event.consumed) != 1 or int(event.consumed_wait_sequence) != first_wait or receipt_frame != 0:
				_fail("unexpected/stale native hard-wait receipt")
				return
			receipt_frame = frame_no
		if frame_no == release_frame and receipt_frame == 0:
			_fail("actual native release receipt missing")
			return

		# An actual offered native hard wait is necessary but not sufficient:
		# the authored first page must be fully visible and unchanged in
		# two consecutive observations with the same nonzero identity.
		if down_frame == 0:
			if int(event.scope) == 1 and (int(event.offers) & 1) != 0 and int(event.wait_sequence) > 0 and int(event.consumed) == 0 and commands == 219 and not a_hash.is_empty():
				var generation := int(event.wait_sequence)
				if generation == first_candidate_wait and pixel_hash == first_candidate_hash:
					first_stable += 1
				else:
					first_candidate_wait = generation
					first_candidate_hash = pixel_hash
					first_stable = 1
			else:
				first_stable = 0
				first_candidate_wait = 0
				first_candidate_hash = ""

		if release_frame > 0 and new_ink_frame == 0:
			release_to_ink_cpu_us += duration
			if commands == 1 and pixel_hash == blank_hash:
				saw_clear = true
			elif saw_clear:
				if commands != 3 or pixel_hash == blank_hash or pixel_hash == a_hash or a_hash.is_empty():
					_fail("first distinct second-page glyph not established")
					return
				new_ink_frame = frame_no
				z_hash = pixel_hash
		if release_frame > 0 and int(event.scope) == 1:
			if new_ink_frame == 0 or int(event.wait_sequence) <= first_wait or commands != 77 or (int(event.offers) & 1) == 0:
				_fail("new complete hard-wait state invalid")
				return
			if next_wait_frame == 0:
				next_wait_frame = frame_no
				next_wait_seq = int(event.wait_sequence)
				next_wait_hash = pixel_hash
				next_stable = 1
			elif int(event.wait_sequence) == next_wait_seq and pixel_hash == next_wait_hash:
				next_stable += 1
			else:
				_fail("second complete hard-wait changed identity or pixels")
				return
		elif next_wait_frame != 0:
			_fail("second complete hard-wait disappeared without input")
			return
		rows.append([frame_no, engine.virtual_clock_ms, engine.last_step_flags, sequence, commands, pixel_hash, ir_hash, texture_hash, pcm_hash, obs])
		times.append(duration)
		if next_stable >= 2:
			break
	if down_frame <= 0 or release_frame != down_frame + 1 or receipt_frame != release_frame or new_ink_frame <= receipt_frame or next_wait_frame <= new_ink_frame or next_stable < 2 or not saw_clear or z_hash.is_empty():
		_fail("actual down/release/second-page completion witness absent")
		return
	if resize_frames != [1]:
		_fail("authored native initial resize witness missing or repeated")
		return
	launcher.stop_game()
	if not playback_bound or not await retirement.wait_for_all(self):
		_fail("ordinary software playback did not retire")
		return
	print("MWND_NEXT_PHASES ", JSON.stringify({"down": down_frame, "release": release_frame, "receipt": receipt_frame, "first_wait_seq": first_wait, "first_new_ink": new_ink_frame, "next_wait": next_wait_frame, "next_wait_seq": next_wait_seq, "rows": rows.size(), "resize_frames": resize_frames, "virtual_ms": (new_ink_frame - receipt_frame) * 16, "release_route_us": release_route_us, "receipt_cpu_us": release_route_us + int(times[release_frame - 1]), "release_to_ink_cpu_service_us": release_route_us + release_to_ink_cpu_us, "blank": blank_hash, "first_a": a_hash, "first_z": z_hash}))
	print("MWND_NEXT_ROWS ", JSON.stringify(rows))
	print("MWND_NEXT_TIMES ", JSON.stringify(times))
	quit(0)
