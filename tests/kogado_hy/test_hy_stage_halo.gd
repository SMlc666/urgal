extends SceneTree
## Asset-free Halo ownership and compositing fixture. No native parity claim.
const Halo := preload("res://engines/kogado_hy/sr_halo_transition.gd")
const RECIPES := [
	Color8(30, 0, 0), Color8(0, 40, 0), Color8(0, 0, 50),
	Color8(60, 7, 0), Color8(70, 0, 8),
]
const OLD := Color8(201, 101, 51)
const NEXT := Color8(12, 100, 200)
var failures := 0


class PresentProbe extends UrgalFramebuffer:
	var owner_pc := Callable()
	var count := 0
	var presented_pc := -1
	var presented_room_pixel := Color.TRANSPARENT

	func present() -> void:
		if surface != null and surface.is_valid() and owner_pc.is_valid():
			count += 1
			presented_pc = int(owner_pc.call())
			presented_room_pixel = surface.image.get_pixel(300, 240)
		super.present()


func _initialize() -> void:
	call_deferred("_run")


func check(value: bool, label: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: ", label)


func _blend(old: PackedByteArray, incoming: PackedByteArray, weight: int) -> PackedByteArray:
	return HySurfaceRenderer.crossfade(old, incoming, weight, null)


func crop_pixels(bytes: PackedByteArray, x: int, y: int) -> Color:
	var i := 4 * (640 * y + x)
	if bytes.size() < i + 4:
		return Color.TRANSPARENT
	return Color8(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])


func _sprites() -> Dictionary:
	var sprites := {}
	for i in Halo.RESOURCE_NAMES.size():
		var dim: Vector2i = Halo.RESOURCE_SIZES[i]
		var art := UrgalSurface.new(dim.x, dim.y, Color.BLACK)
		if i == 0:
			art.image.set_pixel(100, 100, Color8(180, 40, 15))
		else:
			art.image.set_pixel(dim.x >> 1, dim.y >> 1, RECIPES[i - 1])
		sprites[Halo.RESOURCE_NAMES[i]] = art
	return sprites


func _pure(sprites: Dictionary) -> void:
	var halo := Halo.new()
	var names := PackedStringArray(Halo.RESOURCE_NAMES)
	var loader := func(id: String): return sprites.get(id)
	check(halo.bind(loader, names), "all six exact-size Halo resources must bind")
	var outgoing := UrgalSurface.new(640, 480, OLD).image.get_data()
	var incoming := UrgalSurface.new(640, 480, NEXT).image.get_data()
	check(halo.frame(outgoing, incoming, 0, _blend) == outgoing, "p0 is ungraded outgoing")
	var expected := [Color8(175, 88, 44), Color8(149, 75, 37),
		Color8(124, 62, 31), Color8(100, 50, 25)]
	for phase in range(1, 5):
		var pixels := halo.frame(outgoing, incoming, phase, _blend)
		check(crop_pixels(pixels, 300, 240) == expected[phase - 1],
			"p%d approaches tone cumulatively without consuming incoming" % phase)
		check(halo.frame(outgoing, incoming, phase, _blend) == pixels, "repeat p%d cannot add twice" % phase)
		if phase == 1:
			check(crop_pixels(pixels, 100, 100) == Color8(214, 98, 48),
				"p1 halves old RGB, saturates HaloBack, only then mixes")
	var start := halo.frame(outgoing, incoming, 5, _blend)
	check(crop_pixels(start, 0, 0) == Color8(255, 97, 83), "five clipped additives saturate together at p5")
	check(crop_pixels(start, 300, 240) == Color8(100, 50, 25), "p5 has zero incoming weight")
	var travel := halo.frame(outgoing, incoming, 13, _blend)
	check(halo.frame(outgoing, incoming, 13, _blend) == travel, "repeated p13 cannot accumulate sprites")
	var centers := [Vector2i(80, 60), Vector2i(28, 21), Vector2i(121, 91),
		Vector2i(53, 40), Vector2i(97, 73)]
	for i in centers.size():
		var point: Vector2i = centers[i]
		var color: Color = RECIPES[i]
		check(crop_pixels(travel, point.x, point.y) == Color8(78 + color.r8, 62 + color.g8, 68 + color.b8),
			"p13 sprite %d follows its own speed and half-size origin" % i)
	check(crop_pixels(halo.frame(outgoing, incoming, 36, _blend), 500, 100) == Color8(14, 98, 194),
		"p36 retains residual graded outgoing before the terminal")
	check(halo.frame(outgoing, incoming, 37, _blend) == incoming
		and crop_pixels(outgoing, 100, 100) == OLD, "p37 clean incoming and captured old unchanged")
	var mask := PackedByteArray([80, 5, 250, 77, 50, 70, 5, 31, 2, 2, 2, 2, 5, 50, 25, 1])
	var target := PackedByteArray([230, 4, 249, 13, 0, 0, 0, 255, 1, 2, 3, 4, 5, 6, 7, 8])
	var clipped := Halo.add_clipped(target, Vector2i(2, 2), mask, Vector2i(2, 2), Vector2i(-1, -1))
	check(clipped == PackedByteArray([235, 54, 255, 13, 0, 0, 0, 255, 1, 2, 3, 4, 5, 6, 7, 8]),
		"clipping samples only the matching source quadrant and preserves RGBA canvas alpha")
	var incomplete := sprites.duplicate()
	incomplete.erase(names[3])
	check(not halo.bind(func(id: String): return incomplete.get(id), names)
		and halo.frame(outgoing, incoming, 1, _blend).is_empty(), "missing resource does not retain a previous binding")


func _scene_commit(p: KogadoHyMainPlayer) -> SR01ScriptVM:
	var vm := p.engine.vm
	vm.reset_execution()
	vm.pending_bg = 20
	vm.active_bg = 10
	vm.code = PackedByteArray([1,0,15,0,0,0, 0x61,0, 1,0,232,3,0,0, 0x48,0, 0x49,0])
	p._last_committed_stage_state = {"bg_id": 10, "chars": [-1, -1, -1]}
	p.surface_renderer.set_transition_progress(1.0)
	p._step_vm_until_pause()
	return vm


func _host(sprites: Dictionary) -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.engine.profile = SrTitleProfile.new()
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var sr := p.surface_renderer
	var fb := PresentProbe.new()
	fb.owner_pc = func() -> int: return p.engine.vm.pc
	p.add_child(fb)
	p.framebuffer = fb
	sr.configure(p.vfs, fb)
	for path in sprites:
		sr._surface_cache[path] = sprites[path]
	sr._surface_cache["EvBG/srbg010"] = UrgalSurface.new(640, 480, OLD)
	sr._surface_cache["EvBG/srbg020"] = UrgalSurface.new(640, 480, NEXT)
	var vm := _scene_commit(p)
	check(vm.waiting_stage and vm.pc == 8 and sr.is_stage_draw_stepped(), "staged k12 owns VM before next operand")
	p._process(2.0) # A late timer update must yield one presented phase, not jump to 37.
	check(vm.waiting_stage and vm.pc == 8 and sr._stage_draw_phase == 1
		and p.framebuffer.surface.image.get_pixel(300, 240) == Color8(175, 88, 44), "large delta presents only p1")
	fb.perf_sample = true
	for i in 35:
		var before := fb.perf_submit_sequence
		p._process(1.0 / 30.0)
		check(fb.perf_submit_sequence == before + 1, "each advanced Halo phase submits once")
		if sr._stage_draw_phase == 13:
			var held := fb.surface.image.get_data()
			var held_sequence := fb.perf_submit_sequence
			for dt in [0.0, 1.0 / 120.0, 1.0 / 120.0, 0.0]:
				p._process(dt)
			check(sr._stage_draw_phase == 13 and fb.surface.image.get_data() == held
				and fb.perf_submit_sequence == held_sequence,
				"same Halo clock counter preserves the full canvas without texture uploads")
	check(vm.waiting_stage and vm.pc == 8 and sr._stage_draw_phase == 36,
		"last additive frame retains the barrier")
	var count_before_terminal := fb.count
	p._process(1.0 / 30.0)
	check(fb.count == count_before_terminal + 1 and fb.presented_room_pixel == NEXT
		and fb.presented_pc == 8 and vm.waiting_stage,
		"clean p37 is submitted through framebuffer.present before next script batch")
	p._process(0.0)
	check(not vm.waiting_stage and vm.pc == 16 and vm.wait_timer_ms == 1000,
		"next script batch sees the full timer only after p37")
	vm = _scene_commit(p)
	p.avg_skip_mode = true
	p._process(1.0 / 30.0)
	check(p.framebuffer.surface.image.get_pixel(300, 240) == NEXT and vm.pc == 8,
		"unprotected host skip publishes the clean destination, no fake Halo frame")
	p._process(0.0)
	p.avg_skip_mode = false
	sr._surface_cache.erase(Halo.RESOURCE_NAMES[4])
	vm = _scene_commit(p)
	check(not vm.waiting_stage and vm.wait_timer_ms == 1000
		and sr._stage_effect != null and sr._stage_effect.paint == HyStageTransition.Paint.MISSING_HALO,
		"missing asset is explicit tolerant nonnative fallback, no 37-phase barrier")
	p.free()


func _interruptions(sprites: Dictionary) -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.engine.profile = SrTitleProfile.new()
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var sr := p.surface_renderer
	for path in sprites:
		sr._surface_cache[path] = sprites[path]
	sr._surface_cache["EvBG/srbg010"] = UrgalSurface.new(640, 480, OLD)
	sr._surface_cache["EvBG/srbg020"] = UrgalSurface.new(640, 480, NEXT)

	var vm := _scene_commit(p)
	var first := sr._stage_halo
	vm.dispatch_override = true
	p.avg_skip_mode = true
	p._process(1.0 / 30.0)
	check(vm.waiting_stage and vm.pc == 8 and sr._stage_draw_phase == 1
		and p.framebuffer.surface.image.get_pixel(300, 240) == Color8(175, 88, 44),
		"protected dispatch suppresses skip during Halo")
	p.avg_menu_open = true
	vm.dispatch_override = false
	p._process(0.5)
	check(vm.waiting_stage and vm.pc == 8 and sr._stage_draw_phase == 1 and sr._stage_halo == first,
		"MenuWin pauses the active Halo and does not consume the queued skip")
	p.avg_menu_open = false
	p._process(0.0)
	check(vm.waiting_stage and vm.pc == 8 and sr._stage_halo == null
		and p.framebuffer.surface.image.get_pixel(300, 240) == NEXT,
		"unblocked skip disposes the old Halo and publishes clean destination before VM")
	p.avg_skip_mode = false
	p._process(0.0)
	check(not vm.waiting_stage and vm.wait_timer_ms == 1000,
		"interrupted Halo leaves the next timer whole")

	vm = _scene_commit(p)
	p._process(1.0 / 30.0)
	check(vm.waiting_stage and sr._stage_halo != null and sr._stage_halo != first 		and sr._stage_draw_phase == 1
		and p.framebuffer.surface.image.get_pixel(300, 240) == Color8(175, 88, 44),
		"next launch starts a fresh cumulative p1 rather than reusing old pixels")
	sr._surface_cache[Halo.RESOURCE_NAMES[1]] = UrgalSurface.new(179, 180, Color.WHITE)
	vm = _scene_commit(p)
	check(not vm.waiting_stage and vm.wait_timer_ms == 1000 		and sr._stage_effect.paint == HyStageTransition.Paint.MISSING_HALO and sr._stage_halo == null,
		"malformed bitmap dimensions fall back without reusing the previous binding")
	sr.set_transition_progress(1.0)
	p.avg_skip_mode = true
	vm = _scene_commit(p)
	check(not vm.waiting_stage and vm.wait_timer_ms == 1000 and sr._stage_halo == null,
		"pre-existing eligible skip does not bind Halo or hold the VM")
	p.free()


func _oracle_channel(old: int, dest: int, weight: int) -> int:
	return old + floori(float(dest - old) * float(weight) / 128.0)


func _authored_bitmaps(path: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p) or p.boot_game(path) != OK:
		check(false, "boot isolated source for authored Halo BMP assets")
		p.free()
		return
	var sr := p.surface_renderer
	var sprites: Array[Image] = []
	var names := ["HaloBack.bmp", "HaloBlueB.bmp", "HaloYellowB.bmp",
		"HaloYellowS.bmp", "HaloBlueS.bmp", "HaloGreen.bmp"]
	var sizes := [Vector2i(200, 200), Vector2i(180, 180), Vector2i(101, 101),
		Vector2i(72, 72), Vector2i(41, 41), Vector2i(24, 24)]
	for i in names.size():
		var sprite := sr.load_surface("SR/" + names[i])
		if sprite == null or sprite.image.get_size() != sizes[i]:
			check(false, "authored Halo bitmap decode and shape: " + names[i])
			p.free()
			return
		sprites.append(sprite.image)
	var effect := sr.stage_effect_for_presentation(p.engine.profile.stage_transition(15))
	check(effect.paint == HyStageTransition.Paint.HALO and effect.draw_stepped and effect.ticks == 37,
		"all six original BMPs bind through the real profile")
	if effect.paint != HyStageTransition.Paint.HALO:
		p.free()
		return
	var outgoing := UrgalSurface.new(640, 480, OLD).image.get_data()
	var incoming := UrgalSurface.new(640, 480, NEXT).image.get_data()
	var slots := [240, 84, 366, 160, 292]
	var examined := 0
	var changed := 0
	# Sparse oracle over original decoded pixels, independent of renderer helpers.
	# Uniform old/new isolate component math; this is not an authored scene replay.
	for phase in [5, 8, 13, 20, 28, 34, 36]:
		var rgba := sr._stage_halo.frame(outgoing, incoming, phase, sr._blend_halo_stage)
		for y in range(0, 480, 17):
			for x in range(0, 640, 23):
				var base := Vector3i(100, 50, 25)
				if x < 200 and y < 200:
					var back := sprites[0].get_pixel(x, y)
					base = Vector3i(mini(255, base.x + back.r8), mini(255, base.y + back.g8),
						mini(255, base.z + back.b8))
				var weight: int = 4 * (phase - 5)
				var before := Vector3i(_oracle_channel(base.x, 12, weight), _oracle_channel(base.y, 100, weight),
					_oracle_channel(base.z, 200, weight))
				var expected := before
				for i in slots.size():
					var d := floori(float((phase - 5) * slots[i]) / 32.0)
					var size: Vector2i = sizes[i + 1]
					var sx := x - floori(4.0 * d / 3.0) + (size.x >> 1)
					var sy := y - d + (size.y >> 1)
					if sx >= 0 and sx < size.x and sy >= 0 and sy < size.y:
						var tex := sprites[i + 1].get_pixel(sx, sy)
						expected += Vector3i(tex.r8, tex.g8, tex.b8)
				var c := Color8(mini(255, expected.x), mini(255, expected.y), mini(255, expected.z))
				examined += 1
				changed += int(c != Color8(before.x, before.y, before.z))
				check(crop_pixels(rgba, x, y) == c, "authored Halo independent RGB sample p%d (%d,%d)" % [phase, x, y])
	check(examined == 5684 and changed > 0, "authored overlays contribute real samples")
	check(sr._stage_halo.frame(outgoing, incoming, 37, sr._blend_halo_stage) == incoming,
		"authored bindings do not contaminate the clean terminal bytes")
	print("Halo authored six bitmaps verified; independent RGB samples=", examined, " sprite contributions=", changed)
	p.free()


func _run() -> void:
	var sprites := _sprites()
	_pure(sprites)
	_host(sprites)
	_interruptions(sprites)
	var path := OS.get_environment("URGAL_SR_DIR")
	if not path.is_empty():
		_authored_bitmaps(path)
	print("Stage Halo failures=", failures)
	quit(1 if failures else 0)
