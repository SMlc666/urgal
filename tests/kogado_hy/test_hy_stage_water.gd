extends SceneTree
## Stage selector 14: no reuse of supervisor mask slot 14.
var failures := 0


class Pack:
	var entries: Dictionary = {}

	func has_entry(path: String) -> bool:
		return entries.has(path)

	func read_entry(path: String) -> PackedByteArray:
		return entries.get(path, PackedByteArray())


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	call_deferred("_run")


func _mount(p: KogadoHyMainPlayer) -> Pack:
	var pack := Pack.new()
	var dist := PackedByteArray()
	dist.resize(153600)
	var sine := PackedByteArray()
	sine.resize(256)
	var multi := PackedByteArray()
	multi.resize(8160)
	multi.fill(127)
	pack.entries = {
		"WaterDistTbl": dist,
		"WaterSinTbl": sine,
		"WaterMultiTbl": multi,
	}
	p.vfs.mount_provider("SR", pack, 200)
	return pack


func _run() -> void:
	_geometry()
	_schedule()
	_wet_schedule()
	_skip()
	_missing()
	var path := OS.get_environment("URGAL_SR_DIR")
	if not path.is_empty():
		_original_tables(path)
	print("stage_water failures=", failures)
	quit(failures)


func _make_player() -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.engine.vm = SR01ScriptVM.new()
	p.engine.profile = SrTitleProfile.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	return p


func _start(p: KogadoHyMainPlayer) -> void:
	var vm := p.engine.vm
	vm.pending_bg = -3
	vm.active_bg = -2
	vm.code = PackedByteArray([1, 0, 14, 0, 0, 0, 0x61, 0, 1, 0, 0xe8, 3, 0, 0, 0x48, 0, 0x49, 0])
	p._last_committed_stage_state = {"bg_id": -2, "chars": [-1, -1, -1]}
	p._step_vm_until_pause()


func _schedule() -> void:
	var p := _make_player()
	_mount(p)
	var sr := p.surface_renderer
	var frame := p.framebuffer.surface.image
	p.framebuffer.perf_sample = true
	var expected := p.engine.profile.stage_transition(14)
	check(expected.kernel == 11 and expected.ticks == 70 and expected.draw_stepped and expected.mask_path.is_empty(),
		"stage Water has its own scheduled kernel and no supervisor mask")
	_start(p)
	var vm := p.engine.vm
	check(vm.waiting_stage and vm.pc == 8 and vm.wait_timer_ms == 0,
		"Water holds the already-dispatched stage before its next timer")
	sr.render_avg_frame(p.build_avg_render_state(), false)
	check(frame.get_pixel(320, 240) == Color.BLACK, "Water p0 keeps the clean outgoing")
	p._process(0.5)
	check(sr._stage_draw_phase == 1 and frame.get_pixel(320, 240) == Color.BLACK,
		"one changed draw after a delayed update yields one Water phase, not catch-up")
	var held_pixels := frame.get_data()
	var held_sequence := p.framebuffer.perf_submit_sequence
	for dt in [0.0, 1.0 / 120.0, 1.0 / 120.0, 0.0]:
		p._process(dt)
	check(sr._stage_draw_phase == 1 and frame.get_data() == held_pixels
		and p.framebuffer.perf_submit_sequence == held_sequence,
		"same Water clock counter preserves the full canvas without texture uploads")
	p.app_state = p.AppState.CONFIG_MENU
	p._process(2.0)
	p.app_state = p.AppState.AVG
	check(sr._stage_draw_phase == 1, "existing modal owner does not advance the Water phase")
	var red := 0
	for phase in range(2, 70):
		var before := p.framebuffer.perf_submit_sequence
		p._process(1.0 / 30.0)
		check(vm.pc == 8 and vm.wait_timer_ms == 0 and vm.waiting_stage
			and sr._stage_draw_phase == phase and p.framebuffer.perf_submit_sequence == before + 1,
			"Water p%d owns the stage/VM and submits one new phase" % phase)
		if phase >= 32 and phase <= 38:
			red += ((255 - red) * HyStageWater.MIX_WEIGHTS[phase - 32]) >> 7
			check(frame.get_pixel(320, 240) == Color8(red, red, red),
				"Water p%d blends into the previously retained old scratch" % phase)
			if phase == 32:
				# Multiple presentation requests for one native phase must
				# never compound its mutation.
				sr.render_avg_frame(p.build_avg_render_state(), false)
				check(frame.get_pixel(320, 240) == Color8(red, red, red),
					"same-phase redraw does not remutate the outgoing source")
		elif phase in [31, 39, 69]:
			check(frame.get_pixel(320, 240) == (Color.BLACK if phase == 31 else Color.WHITE),
				"Water phase %d selects the correct single source" % phase)
	p._process(1.0 / 30.0)
	check(sr._stage_draw_phase == 70 and frame.get_pixel(320, 240) == Color.WHITE
		and not sr.is_transition_active() and vm.pc == 8 and vm.waiting_stage,
		"Water p70 publishes the clean incoming before VM release")
	p._process(0.0)
	check(not vm.waiting_stage and vm.pc == 16 and vm.wait_timer_ms == 1000,
		"terminal Water leaves the subsequent millisecond wait whole")
	p.free()


func _wet_frame_equal(p: KogadoHyMainPlayer, ref: KogadoHyMainPlayer) -> bool:
	var a := p.surface_renderer.rain_effect
	var b := ref.surface_renderer.rain_effect
	return p.framebuffer.surface.image.get_data() == ref.framebuffer.surface.image.get_data() \
		and p.avg_rain_time == ref.avg_rain_time \
		and p.surface_renderer._last_rain_time == ref.surface_renderer._last_rain_time \
		and a.tick_counter == b.tick_counter and a._time_accum == b._time_accum \
		and a._rng.state == b._rng.state and a.x == b.x and a.y == b.y


func _wet_schedule() -> void:
	var p := _make_player()
	var ref := _make_player()
	var ink := UrgalSurface.new(540, 120, Color8(170, 39, 125, 136)).image.save_png_to_buffer()
	for player: KogadoHyMainPlayer in [p, ref]:
		var pack := _mount(player)
		pack.entries["MesBack"] = ink
		var vm := player.engine.vm
		vm.rain_active = true
		vm.rain_level = 1
		vm.message_visible = true
		vm.waiting_click = true
		player._render_current_state()
		# First idle half-step makes real rain changes possible during an
		# unchanged stage phase, rather than locking the clocks together.
		player._process(1.0 / 60.0)
		vm.waiting_click = false
		_start(player)
		player.framebuffer.perf_sample = true
		player._render_current_state()
	var sr := p.surface_renderer
	check(p._presented_avg.mes_visible and sr._avg_panels().tree.visible("MesBack") \
		and int(p._presented_avg.mes_alpha) in range(1, 255) and sr.load_surface("SR/MesBack") != null,
		"wet Water contains a real translucent message layer")
	var avoided := 0
	var local_rain_paints := 0
	for dt: float in [0.0, 1.0 / 60.0, 0.0, 1.0 / 60.0, 1.0 / 120.0, 0.0, 1.0 / 120.0]:
		var prior := p.framebuffer.surface.image.get_data()
		var seq := p.framebuffer.perf_submit_sequence
		var phase := sr._stage_draw_phase
		ref.avg_dirty = true # Keep the old always-paint counterfactual.
		ref._process(dt)
		p._process(dt)
		check(_wet_frame_equal(p, ref), "wet Water exact RGBA, coupled clock and particle state")
		var changed := prior != p.framebuffer.surface.image.get_data()
		if not changed and sr._stage_draw_phase == phase:
			avoided += int(p.framebuffer.perf_submit_sequence == seq)
		elif changed:
			check(p.framebuffer.perf_submit_sequence == seq + 1, "an independent wet change still publishes")
			local_rain_paints += int(sr._stage_draw_phase == phase)
	check(avoided >= 3 and local_rain_paints >= 1, "wet held frames skip only redundant painting")
	for key: String in ["stage_draw_owner", "stage_draw_phase"]:
		var before := p.framebuffer.perf_submit_sequence
		p._presented_avg[key] = -1
		ref.avg_dirty = true
		ref._process(0.0)
		p._process(0.0)
		check(p.framebuffer.perf_submit_sequence == before + 1 and _wet_frame_equal(p, ref),
			"unproven wet stage %s is freshly painted" % key)
	var rain_time := p.avg_rain_time
	var paused_phase := sr._stage_draw_phase
	p.app_state = p.AppState.CONFIG_MENU
	p._process(0.5)
	check(p.avg_rain_time == rain_time and sr._stage_draw_phase == paused_phase,
		"a covering screen spends neither the wet stage nor the rain clock")
	p.app_state = p.AppState.AVG
	var before := p.framebuffer.perf_submit_sequence
	ref.avg_dirty = true
	ref._process(0.0)
	p._process(0.0)
	check(p.framebuffer.perf_submit_sequence == before + 1 and _wet_frame_equal(p, ref),
		"return from a covering screen restores the wet stage before suppressing repeats")
	before = p.framebuffer.perf_submit_sequence
	p.avg_skip_mode = true
	ref.avg_skip_mode = true
	ref._process(0.0)
	p._process(0.0)
	check(p.framebuffer.perf_submit_sequence == before + 1 and p.engine.vm.waiting_stage \
		and not sr.is_transition_active() and _wet_frame_equal(p, ref),
		"wet skip still submits the real terminal before releasing the VM")
	p.free()
	ref.free()


func _skip() -> void:
	var p := _make_player()
	p.avg_skip_mode = true
	_start(p)
	check(not p.engine.vm.waiting_stage and p.engine.vm.wait_timer_ms == 1000
		and p.surface_renderer._stage_water == null and not p.surface_renderer._warned_missing_water,
		"unprotected skip commits directly without trying to load Water")
	p.free()

	p = _make_player()
	_mount(p)
	p.avg_skip_mode = true
	p.engine.vm.dispatch_override = true
	_start(p)
	p._process(0.5)
	check(p.engine.vm.waiting_stage and p.surface_renderer._stage_draw_phase == 1,
		"existing protected dispatch prevents Water skip")
	p.engine.vm.dispatch_override = false
	p._process(0.0)
	check(p.engine.vm.waiting_stage and not p.surface_renderer.is_transition_active()
		and p.framebuffer.surface.image.get_pixel(10, 10) == Color.WHITE,
		"skip during Water still publishes the clean terminal before script release")
	p.avg_skip_mode = false
	p._process(0.0)
	check(not p.engine.vm.waiting_stage and p.engine.vm.wait_timer_ms == 1000,
		"Water skip does not charge elapsed stage time to the next timer")
	p.free()


func _gradient() -> PackedByteArray:
	var src := PackedByteArray()
	src.resize(640 * 480 * 4)
	for y in 480:
		for x in 640:
			var offset := (640 * y + x) * 4
			# The fourth byte is deliberately not constant: the warp copies
			# the packed source unchanged, not an alpha-mask operation.
			src.encode_u32(offset, (x & 255) | ((y & 255) << 8)
				| (((x ^ y) & 255) << 16) | (((x + y) & 255) << 24))
	return src


func _geometry() -> void:
	var water := HyStageWater.new()
	var dist := PackedByteArray()
	dist.resize(153600)
	dist.encode_u16((9 * 320 + 10) * 2, 32)
	var sine := PackedByteArray()
	sine.resize(256)
	sine[136] = 11
	sine[8] = 17
	var multi := PackedByteArray()
	multi.resize(8160)
	multi.fill(127)
	multi[255 + 11] = 125
	multi[255 + 17] = 130
	check(water.configure(dist, sine, multi), "valid Water lookup layout")
	var src := _gradient()
	var display := water.warp_rgba(src, 1, 1)
	for point: Vector2i in [Vector2i(10, 9), Vector2i(629, 9), Vector2i(10, 470), Vector2i(629, 470)]:
		check(display.decode_u32((point.y * 640 + point.x) * 4)
			== src.decode_u32(((point.y - 2) * 640 + point.x - 2) * 4),
			"little-endian radial lookup mirrors both axes and preserves packed source bytes")
	for point: Vector2i in [Vector2i(0, 0), Vector2i(639, 0), Vector2i(0, 479), Vector2i(639, 479)]:
		var source := Vector2i(mini(point.x + 3, 639), mini(point.y + 3, 479))
		check(display.decode_u32((point.y * 640 + point.x) * 4)
			== src.decode_u32((source.y * 640 + source.x) * 4),
			"Water clamps both coordinates after adding the signed delta")
	check(water.warp_rgba(PackedByteArray([0]), 1, 1).is_empty()
		and water.warp_rgba(src, 1, 32).is_empty(), "invalid frame size or amplitude is not sampled")


func _missing() -> void:
	for problem in ["missing", "short", "index255", "geometry"]:
		var p := _make_player()
		var pack := _mount(p)
		match problem:
			"missing":
				pack.entries.erase("WaterDistTbl")
			"short":
				pack.entries["WaterMultiTbl"] = PackedByteArray([127])
			"index255":
				var sine: PackedByteArray = pack.entries["WaterSinTbl"]
				sine[1] = 255
				pack.entries["WaterSinTbl"] = sine
			"geometry":
				p.framebuffer.surface = UrgalSurface.new(320, 240, Color.BLACK)
		_start(p)
		check(p.surface_renderer._stage_effect.paint == HyStageTransition.Paint.MISSING_WATER,
			"Water %s is explicitly unavailable, not reclassified as a native effect" % problem)
		check(not p.engine.vm.waiting_stage and p.engine.vm.wait_timer_ms == 1000,
			"Water %s uses a tolerant playback fallback without a false native barrier" % problem)
		p.free()


func _original_tables(path: String) -> void:
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	var pak := HyPackVFSProvider.new()
	var mounted := codec != null and pak.open(path.path_join("SR.pak"), codec)
	check(mounted, "mount existing private SR archive in place")
	if not mounted:
		return
	var dist := pak.read_entry("WaterDistTbl")
	var sine := pak.read_entry("WaterSinTbl")
	var multi := pak.read_entry("WaterMultiTbl")
	var water := HyStageWater.new()
	var configured := water.configure(dist, sine, multi)
	check(configured, "original Water directory and loaded sizes match pinned native reads")
	if not configured:
		return
	var src := _gradient()
	for case: Vector2i in [Vector2i(1, 1), Vector2i(31, 31), Vector2i(33, 31), Vector2i(39, 31), Vector2i(69, 1)]:
		var out := water.warp_rgba(src, case.x, case.y)
		var matched := 0
		var moved := 0
		for y in range(1, 480, 13):
			for x in range(1, 640, 17):
				var d := dist.decode_u16((mini(y, 479 - y) * 320 + mini(x, 639 - x)) * 2)
				var index := (8 * case.x + 4 * d) & 255
				var displacement := int(multi[255 * case.y + sine[index]]) - 127
				var sx := clampi(x + displacement, 0, 639)
				var sy := clampi(y + displacement, 0, 479)
				moved += 1 if displacement != 0 else 0
				matched += 1 if out.decode_u32((y * 640 + x) * 4) == src.decode_u32((sy * 640 + sx) * 4) else 0
		print("Water authored p%d/a%d matched=%d moved=%d" % [case.x, case.y, matched, moved])
		check(matched == 37 * 38 and (case.y == 1 or moved > 0),
			"authored Water table p%d/a%d samples match native coordinate formula" % [case.x, case.y])
