extends SceneTree
## Native 42B448 stage selectors; do not substitute 41F39C/menu numbers.
var failures := 0


class UnavailableBlendCodec:
	var calls := 0

	func masked_crossfade_q7_rgba(_old: PackedByteArray, _incoming: PackedByteArray,
			_mask: PackedByteArray, _weights: PackedByteArray) -> PackedByteArray:
		calls += 1
		return PackedByteArray()


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.engine.vm = SR01ScriptVM.new()
	p.engine.profile = SrTitleProfile.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	var vm := p.engine.vm
	var sr := p.surface_renderer
	_dispatch(p, 0)
	check(not sr.is_transition_active() and vm.pc == 16 and vm.wait_timer_ms == 1000,
		"selector 0 commits without a retained old stage or wait")
	_dispatch(p, 206)
	check(sr.is_transition_active() and vm.waiting_stage and vm.pc == 8 and vm.wait_timer_ms == 0,
		"script 15's unrecognized selector 206 owns the normal stage barrier")
	p._process(16.0 / 30.0)
	check(vm.waiting_stage and vm.pc == 8 and p.framebuffer.surface.image.get_pixel(300, 200) == Color8(127, 127, 127),
		"selector 206 has the normal uniform midpoint on tick 16")
	p._process(16.0 / 30.0)
	check(not vm.waiting_stage and vm.pc == 16 and vm.wait_timer_ms == 1000,
		"selector 206 releases a whole subsequent wait on tick 32")

	var cases := {
		0: [-1, ""], 1: [0, ""], 2: [1, ""], 3: [0, ""],
		4: [14, "SR/FadeMask02_LucasR"], 5: [14, "SR/FadeMask03_LucasL"],
		6: [14, "SR/FadeMask00_BlindR"], 7: [14, "SR/FadeMask01_BlindL"],
		14: [11, ""], 15: [12, ""],
		16: [14, "SR/FadeMask04_Circle"], 17: [14, "SR/FadeMask05_CircleR"],
		18: [14, "SR/FadeMask06_Clock"], 19: [14, "SR/FadeMask07_Swirl"],
		20: [14, "SR/FadeMask08_Crystal"], 21: [13, "SR/FadeMask09_StripesB"],
		22: [14, "SR/FadeMask10_StripesN"], 24: [14, "SR/FadeMask12_Radiation"],
		25: [14, "SR/FadeMask13_RadiationR"], 26: [14, "SR/FadeMask14_Windmill"],
		27: [14, "SR/FadeMask15_Naruto"], 28: [14, "SR/FadeMask16_Noise"],
		206: [0, ""],
	}
	check(cases.size() == 23, "enumerates every distinct authored stage selector")
	check(p.engine.profile.has_method("stage_transition"), "profile exposes the separate stage selector namespace")
	if p.engine.profile.has_method("stage_transition"):
		for id: int in cases:
			var f: Object = p.engine.profile.call("stage_transition", id)
			check(f.get("kernel") == cases[id][0] and f.get("mask_path") == cases[id][1],
				"stage selector %d reaches its evidenced kernel/asset" % id)
		_soft_palette_vectors()
		_rule_lane_equivalence()
		_rule_choices(p, cases)
		_stripes_rule(p)
		_unimplemented(p)
		_missing_masks_and_sources(p)
	var original_dir := OS.get_environment("URGAL_SR_DIR")
	if not original_dir.is_empty():
		_original_mask_pixels(original_dir)
	check(HyOriginalLayout.get_fade_mask_path(4) == "SR/FadeMask04_Circle",
		"do not renumber the old 17-entry asset-index API")
	p.free()
	print("stage selectors failures=", failures)
	quit(failures)


func _rule_choices(p: KogadoHyMainPlayer, cases: Dictionary) -> void:
	var sr := p.surface_renderer
	var fb := p.framebuffer.surface.image
	# Give each authentic mask name its own distinctive test position. No
	# original artwork in this fixture: this checks dispatch into the existing
	# composition path, not that its mask pixels match native RGB565 output.
	for id: int in cases:
		if cases[id][0] != 14:
			continue
		var mask := UrgalSurface.new(640, 480, Color.BLACK)
		mask.image.set_pixel(id, 2, Color.WHITE)
		mask.image.set_pixel(id, 3, Color8(240, 240, 240))
		mask.image.set_pixel(id, 4, Color.BLACK)
		sr._surface_cache[cases[id][1]] = mask
	for id: int in cases:
		if cases[id][0] != 14:
			continue
		_dispatch(p, id)
		var vm := p.engine.vm
		check(vm.waiting_stage and vm.pc == 8, "stage rule %d schedules its own barrier" % id)
		sr.render_avg_frame(p.build_avg_render_state())
		check(fb.get_pixel(id, 2) == Color.BLACK, "selector %d starts at the old endpoint" % id)
		p._process(1.0 / 30.0)
		check(fb.get_pixel(id, 2) == Color.WHITE and fb.get_pixel(id, 3) == Color8(135, 135, 135)
			and fb.get_pixel(id, 4) == Color.BLACK and fb.get_pixel(30, 2) == Color.BLACK,
			"stage rule %d paints the resolved mask on the first tick" % id)
		p._process(15.0 / 30.0)
		check(vm.waiting_stage and vm.pc == 8 and fb.get_pixel(30, 2) == Color.BLACK,
			"stage rule %d is visibly incomplete at tick 16" % id)
		p._process(16.0 / 30.0)
		check(not vm.waiting_stage and vm.pc == 16 and vm.wait_timer_ms == 1000,
			"stage rule %d releases the next authored timer on tick 32" % id)


func _stripes_rule(p: KogadoHyMainPlayer) -> void:
	# Native 4123FC uses the same palette but a 0..511 progress sweep.
	var sr := p.surface_renderer
	var fb := p.framebuffer.surface.image
	var path := "SR/FadeMask09_StripesB"
	var mask := UrgalSurface.new(640, 480, Color.BLACK)
	mask.image.set_pixel(11, 2, Color8(255, 255, 255))
	mask.image.set_pixel(12, 2, Color8(63, 63, 63))
	sr._surface_cache[path] = mask
	var selected: HyStageTransition = p.engine.profile.stage_transition(21)
	check(selected.paint == HyStageTransition.Paint.RULE and selected.kernel == 13
		and selected.ticks == 32 and selected.mask_path == path,
		"StripesB uses its own supported scheduled k13")
	_dispatch(p, 21)
	var vm := p.engine.vm
	check(vm.waiting_stage and vm.pc == 8, "StripesB must hold the VM during its own effect")
	if not vm.waiting_stage:
		return
	sr.render_avg_frame(p.build_avg_render_state())
	check(fb.get_pixel(11, 2) == Color.BLACK, "StripesB p=0 draws all old")
	p._process(1.0 / 30.0)
	check(fb.get_pixel(11, 2) == Color8(15, 15, 15) and fb.get_pixel(12, 2) == Color.BLACK,
		"StripesB on p=16 starts by subtracting from its authored mask")
	p._process(14.0 / 30.0)
	check(fb.get_pixel(12, 2) == Color8(47, 47, 47),
		"StripesB tick 15 reaches p=240; a generic soft rule would look different")
	# The native 16-step clock jumps from 240 to 256. 255 is not a
	# sampled interior frame and must not be inserted into the route.
	p._process(1.0 / 30.0)
	check(fb.get_pixel(11, 2) == Color.WHITE and fb.get_pixel(12, 2) == Color8(63, 63, 63),
		"StripesB skips p=255 and at p=256 uses the original alpha plane")
	p._process(15.0 / 30.0)
	check(vm.waiting_stage and fb.get_pixel(10, 2) == Color8(239, 239, 239),
		"StripesB late p=496 adds and saturates but doesn't release the VM")
	p._process(1.0 / 30.0)
	check(not vm.waiting_stage and vm.pc == 16 and vm.wait_timer_ms == 1000
		and fb.get_pixel(10, 2) == Color.WHITE,
		"StripesB terminal p=511 commits whole then starts the next whole timer")


func _unimplemented(p: KogadoHyMainPlayer) -> void:
	var sr := p.surface_renderer
	# 14/15 are dedicated kernels, not the ordinary 0..255 rule operator.
	for id in [14, 15]:
		_dispatch(p, id)
		check(sr.is_transition_active() and not p.engine.vm.waiting_stage,
			"specialized selector %d remains a nonblocking visual fallback" % id)
		var effect: Object = sr.get("_stage_effect")
		check(effect != null and effect.get("ticks") == 0,
			"selector %d does not schedule an unimplemented native compositor" % id)
		sr.set_transition_progress(0.5)
		sr.render_avg_frame({"bg_id": -3, "mes_visible": false})
		check(p.framebuffer.surface.image.get_pixel(0, 2) == Color8(127, 127, 127)
			and p.framebuffer.surface.image.get_pixel(id, 2) == Color8(127, 127, 127),
			"specialized selector %d does not use a misleading rule asset" % id)


func _soft_palette_vectors() -> void:
	var mask := Image.create(3, 1, false, Image.FORMAT_RGBA8)
	mask.set_pixel(0, 0, Color8(1, 2, 2, 255))
	mask.set_pixel(1, 0, Color8(255, 255, 210, 0))
	mask.set_pixel(2, 0, Color8(250, 249, 248, 17))
	var values := HyStageTransition.rule_mask_values(mask)
	check(values == PackedByteArray([1, 240, 249]), "native palette floor-average ignores image alpha")
	var old := PackedByteArray([0, 255, 63, 255, 0, 255, 63, 255, 0, 255, 63, 255])
	var dst := PackedByteArray([255, 0, 67, 255, 255, 0, 67, 255, 255, 0, 67, 255])
	var one := HyStageTransition.blend_rule_rgba(old, dst, values, 1)
	check(one == PackedByteArray([0, 255, 63, 255, 135, 119, 65, 255, 255, 0, 67, 255]),
		"native soft-rule vector uses bright-mask incoming polarity and signed-arithmetic floor")
	check(HyStageTransition.blend_rule_rgba(old, dst, values, 0) == old
		and HyStageTransition.blend_rule_rgba(old, dst, values, 32) == dst,
		"tick endpoints bypass the mask and use the whole selected source")
	var unavailable := UnavailableBlendCodec.new()
	check(HyStageTransition.blend_rule_rgba(old, dst, values, 1, 14, unavailable) == one
		and unavailable.calls == 1, "native unavailable sentinel retains the deterministic fallback")


func _rule_lane_equivalence() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 14802
	var mask := PackedByteArray()
	var old := PackedByteArray()
	var incoming := PackedByteArray()
	const PIXELS := 2048
	mask.resize(PIXELS)
	old.resize(PIXELS * 4)
	incoming.resize(PIXELS * 4)
	var boundary := [0, 1, 127, 128, 254, 255]
	for i in PIXELS:
		mask[i] = i & 255
		for c in 4:
			old[i * 4 + c] = boundary[(i + c) % boundary.size()] if i < 256 else rng.randi_range(0, 255)
			incoming[i * 4 + c] = boundary[(i - c) % boundary.size()] if i < 256 else rng.randi_range(0, 255)
	var codec: Object = null
	if ClassDB.class_exists("UrgalHyCodec"):
		codec = ClassDB.instantiate("UrgalHyCodec")
	for kernel in [13, 14]:
		for tick in 33:
			var expected := _scalar_rule_reference(old.duplicate(), incoming, mask, tick, kernel)
			var actual := HyStageTransition.blend_rule_rgba(old, incoming, mask, tick, kernel)
			check(actual == expected, "rule lane packing preserves every RGBA byte (k%d tick%d)" % [kernel, tick])
			if codec != null and codec.has_method("masked_crossfade_q7_rgba"):
				var native := HyStageTransition.blend_rule_rgba(old, incoming, mask, tick, kernel, codec)
				check(native == expected, "native rule preserves every RGBA byte (k%d tick%d)" % [kernel, tick])


func _scalar_rule_reference(old: PackedByteArray, incoming: PackedByteArray,
		mask: PackedByteArray, tick: int, kernel: int) -> PackedByteArray:
	if tick == 0:
		return old
	if tick == 32:
		return incoming
	for i in mask.size():
		var m := int(mask[i])
		var alpha := 17 * clampi(m + 8 * tick - 240, 0, 15)
		if kernel == 13:
			alpha = clampi(m - (255 - 16 * tick), 0, 255) if tick < 16 \
				else clampi(m + 16 * tick - 256, 0, 255)
		var w := (alpha + 1) >> 1
		for c in 4:
			var j := i * 4 + c
			var before := old[j]
			old[j] = before + (((incoming[j] - before) * w) >> 7)
	return old


func _missing_masks_and_sources(p: KogadoHyMainPlayer) -> void:
	var sr := p.surface_renderer
	var fb := p.framebuffer.surface.image
	var case25 := "SR/FadeMask13_RadiationR"
	var noise := "SR/FadeMask16_Noise"
	sr._surface_cache.erase(case25)
	sr._surface_cache.erase(noise)
	sr._surface_cache[case25 + "bmp"] = UrgalSurface.new(640, 480, Color.WHITE)
	sr._surface_cache[noise] = UrgalSurface.new(32, 10, Color.WHITE)
	for id in [25, 28]:
		_dispatch(p, id)
		var vm := p.engine.vm
		check(vm.pc == 16 and vm.wait_timer_ms == 1000 and not vm.waiting_stage
			and sr._stage_effect.paint == HyStageTransition.Paint.MISSING_RULE,
			"missing exact spelling or invalid geometry (%d) is explicit and must not block the VM" % id)
		sr.set_transition_progress(0.5)
		sr.render_avg_frame({"bg_id": -3, "mes_visible": false})
		check(fb.get_pixel(0, 0) == Color8(127, 127, 127)
			and fb.get_pixel(40, 20) == Color8(127, 127, 127),
			"missing or invalid rule (%d) gets uniform visual fallback, not guessed artwork" % id)
	# A missing stage image must never borrow prior stage color. Separately
	# test each captured source at the appropriate endpoint.
	var effect: HyStageTransition = p.engine.profile.stage_transition(4)
	var missing := {"bg_entry": "stage-selector-test-missing", "mes_visible": false}
	sr.snapshot_stage_for_effect(missing, effect)
	sr.render_avg_frame({"bg_id": -3, "mes_visible": false})
	check(fb.get_pixel(50, 50) == Color.BLACK, "missing previous image gets deterministic black")
	sr.set_transition_progress(1.0)
	sr.render_avg_frame(missing)
	check(fb.get_pixel(50, 50) == Color.BLACK, "missing incoming image gets deterministic black at commit")


func _original_mask_pixels(dir: String) -> void:
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	var provider := HyPackVFSProvider.new()
	var mounted := codec != null and provider.open(dir.path_join("SR.pak"), codec)
	check(mounted, "mount existing private SR mask archive in place")
	if not mounted:
		return
	var vfs := UrgalVFS.new()
	vfs.mount_provider("SR", provider, 20)
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(vfs, fb)
	var profile := SrTitleProfile.new()
	for id in [4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 24, 25, 26, 27, 28]:
		var rule := profile.stage_transition(id)
		var asset := sr.load_surface(rule.mask_path)
		if id == 25 and asset == null:
			check(vfs.exists("SR/FadeMask13_RadiationRbmp")
				and sr.stage_effect_for_presentation(rule).paint == HyStageTransition.Paint.MISSING_RULE,
				"this original archive's undotted entry does not silently become the dotted native rule")
			continue
		check(asset != null and asset.get_width() == 640 and asset.get_height() == 480,
			"real named mask for selector %d" % id)
		if asset == null:
			continue
		sr.snapshot_stage_for_effect({"bg_id": -2, "mes_visible": false}, rule)
		sr.set_transition_progress(0.5)
		sr.render_avg_frame({"bg_id": -3, "mes_visible": false})
		var raw := vfs.read_bytes(rule.mask_path)
		check(raw.decode_u16(28) == 8 and raw.decode_s32(18) == 640 and raw.decode_s32(22) == 480,
			"native mask %d is a bottom-up indexed Windows BMP" % id)
		if raw.decode_u16(28) != 8 or raw.decode_s32(18) != 640 or raw.decode_s32(22) != 480:
			continue
		var stated := raw.decode_u32(10)
		var palette := 14 + raw.decode_u32(14)
		var soft_hits := 0
		var compared := 0
		for y in range(1, 480, 11):
			for x in range(1, 640, 13):
				var idx := palette + int(raw[stated + (479 - y) * 640 + x]) * 4
				var m := floori((raw[idx] + raw[idx + 1] + raw[idx + 2]) / 3.0)
				var alpha := m if id == 21 else clampi(m + 128 - 240, 0, 15) * 17
				var output := (255 * ((alpha + 1) >> 1)) >> 7
				compared += 1 if fb.surface.image.get_pixel(x, y) == Color8(output, output, output) else 0
				soft_hits += 1 if output > 0 and output < 255 else 0
		check(compared == 44 * 50 and soft_hits > 0, "real authored selector %d shape/edge matches computed Stage RGB rule" % id)
	fb.free()


func _dispatch(p: KogadoHyMainPlayer, selector: int) -> void:
	var vm := p.engine.vm
	vm.reset_execution()
	vm.pending_bg = -3
	vm.active_bg = -2
	vm.code = PackedByteArray([1, 0, 0, 0, 0, 0, 0x61, 0, 1, 0, 0xe8, 3, 0, 0, 0x48, 0, 0x49, 0])
	vm.code.encode_s32(2, selector)
	p._last_committed_stage_state = {"bg_id": -2, "chars": [-1, -1, -1]}
	p.surface_renderer.set_transition_progress(1.0)
	p._step_vm_until_pause()
