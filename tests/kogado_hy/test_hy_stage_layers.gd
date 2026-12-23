extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
## Synthetic asset resolution / calendar gates, plus optional original A01.
## Never write to the original resource directory or an existing player profile.
var failures := 0


class CountingWeatherRenderer extends HySurfaceRenderer:
	var frames := 0
	var resolves := 0

	func _resolve_stage_surface(asset: int) -> UrgalSurface:
		resolves += 1
		return super._resolve_stage_surface(asset)

	func render_avg_frame(state: Dictionary, publish: bool = true) -> bool:
		frames += 1
		return super.render_avg_frame(state, publish)


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func _opcode(vm: SR01ScriptVM, op: int, args: Array) -> void:
	vm.stack.assign([777])
	for arg in args:
		vm.stack.append(int(arg))
	vm.code = PackedByteArray([op, 0])
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack == [777], "%02x operand count" % op)


func _cold_calendar_deliveries(sr: HySurfaceRenderer) -> void:
	var ui := sr._avg_panels()
	var layer := UrgalSurface.new(640, 480, Color.TRANSPARENT)
	var stage := {"bg_id": 2360, "date_enabled": true, "time_enabled": true,
		"date_month": 11, "date_day": 27, "time_hour": 18, "time_minute": 0}
	var profile := SrTitleProfile.new()
	check(profile.cold_wait_entry_calendar("a01", 22, 56, 2360, 3), "owned first A01 stage accepts")
	for wrong in [["a02", 22, 56, 2360, 3], ["a01", 24, 56, 2360, 3],
			["a01", 22, 58, 2360, 3], ["a01", 22, 56, 1585, 3], ["a01", 22, 56, 2360, 1]]:
		check(not profile.cold_wait_entry_calendar(wrong[0], wrong[1], wrong[2], wrong[3], wrong[4]),
			"unproved route, cursor, background or selector does not own the opening slide")
	check(not HyTitleProfile.new().cold_wait_entry_calendar("a01", 22, 56, 2360, 3),
		"other title profiles do not opt in")
	var date_size := ui.tree.rect("DateWin").size
	var time_size := ui.tree.rect("TimeWin").size
	var frame := Rect2i(0, 0, 640, 480)
	for hz in [30, 60, 120]:
		ui.seed_entry_calendar(stage)
		for level in range(5):
			ui.draw_calendar(layer, stage)
			check(ui.tree.rect("DateWin").position == Vector2i(-int(date_size.x * (4 - level) / 4),
				-int(date_size.y * (4 - level) / 4))
				and ui.tree.rect("TimeWin").position == Vector2i(640 - int(time_size.x * level / 4),
				-int(time_size.y * (4 - level) / 4)), "opening calendar positions %d/%d" % [hz, level])
			if level == 0:
				check(not frame.intersects(ui.tree.rect("DateWin")) and not frame.intersects(ui.tree.rect("TimeWin")),
					"both opening panels clipped")
			check(not ui.tick_calendar(0.0, false), "zero cannot advance opening geometry")
			if level == 4:
				check(not ui.tick_calendar(8.0 / 30.0, false), "settled calendar stops invalidating")
				break
			for n in range(int(hz / 30)):
				check(ui.tick_calendar(1.0 / hz, false) == (n + 1 == int(hz / 30)), "only positive deliveries move")
	ui.seed_entry_calendar(stage)
	check(ui.tick_calendar(8.0 / 30.0, false), "batched callback is one move")
	ui.draw_calendar(layer, stage)
	check(ui.tree.rect("DateWin").position.x == -int(date_size.x * 3 / 4),
		"elapsed ticks must not accelerate entry movement")
	check(not ui.tick_calendar(0.0, true), "opening skip waits for a positive delivery")
	check(ui.tick_calendar(1.0 / 30.0, true), "positive skip settles the opening calendar")
	ui.draw_calendar(layer, stage)
	check(ui.tree.rect("DateWin").position == Vector2i.ZERO and ui.tree.rect("TimeWin").position.y == 0,
		"skip snaps to settled geometry")
	stage.time_enabled = false
	ui.seed_entry_calendar(stage)
	ui.tick_calendar(1.0 / 30.0, false)
	ui.draw_calendar(layer, stage)
	check(ui.tree.visible("DateWin") and not ui.tree.visible("TimeWin"), "opening respects independent enables")
	ui.reset_calendar()
	check(not ui.tick_calendar(1.0 / 30.0, false), "cancel must drop the fresh entry arm")
	ui.draw_calendar(layer, stage)
	check(ui.tree.rect("DateWin").position == Vector2i.ZERO, "ordinary calendar unaffected after reset")


func _stage_events(sr: HySurfaceRenderer, fb: UrgalFramebuffer) -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.surface_renderer = sr
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	vm.reset_execution()
	vm.stage_command.connect(p._on_vm_stage)
	var events := []
	vm.stage_command.connect(func(cmd, args): events.append([cmd, args]))
	vm.active_bg = 2360
	vm.date_month = 11
	vm.date_day = 27
	vm.time_hour = 18
	vm.time_minute = 0
	var ui := sr._avg_panels()
	check(vm.screen_fx1 and vm.screen_fx2, "native reset enables both calendar panels")
	for c in [[0x87, -7, false, true], [0x89, 1, false, false], [0x86, 1, true, false], [0x88, 1, true, true]]:
		events.clear()
		_opcode(vm, c[0], [c[1]])
		_opcode(vm, c[0], [0])
		check(events.size() == 1 and events[0][1] == [c[0] % 2 == 0, true], "only changed flags signal, nonzero snaps %02x" % c[0])
		ui.draw_calendar(fb.surface, p.build_avg_render_state())
		check(ui.tree.visible("DateWin") == c[2] and ui.tree.visible("TimeWin") == c[3], "independent calendar flags %02x" % c[0])

	_opcode(vm, 0x87, [0])
	_opcode(vm, 0x89, [0])
	check(not ui.tick_calendar(1.0 / 60.0, false), "half a logical tick is not a slide step")
	for positions in [[Vector2i(-20, -10), Vector2i(580, -6)], [Vector2i(-41, -20), Vector2i(600, -13)]]:
		check(ui.tick_calendar(1.0 / 60.0 if positions[0].x == -20 else 1.0 / 30.0, false), "calendar tick")
		ui.draw_calendar(fb.surface, p.build_avg_render_state())
		check(ui.tree.rect("DateWin").position == positions[0] and ui.tree.rect("TimeWin").position == positions[1],
			"four-step diagonal motion, including odd-sized panel rounding")
	_opcode(vm, 0x86, [0])
	_opcode(vm, 0x86, [1])
	ui.tick_calendar(1.0 / 30.0, false)
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(ui.tree.rect("DateWin").position == Vector2i(-20, -10) and ui.tree.rect("TimeWin").position == Vector2i(620, -19),
		"reverse in place, duplicate immediate request does not interrupt")
	ui.tick_calendar(1.0 / 30.0, false)
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(ui.tree.rect("DateWin").position == Vector2i.ZERO and not ui.tree.visible("TimeWin"), "independent endpoints")
	_opcode(vm, 0x88, [0])
	ui.tick_calendar(0.0, true)
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(ui.tree.rect("TimeWin").position == Vector2i(559, 0) and ui.tree.visible("TimeWin"), "skip snaps the slide")
	vm.novel_mode = true
	_opcode(vm, 0x87, [0])
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(not ui.tree.visible("DateWin") and not ui.tree.visible("TimeWin"), "novel suppression")
	vm.novel_mode = false
	ui.draw_calendar(fb.surface, p.build_avg_render_state())
	check(not ui.tree.visible("DateWin") and ui.tree.visible("TimeWin"), "suppression does not reset requests")

	# Both shifts move the entire pending bank and drop one edge,
	# even if all slots are occupied. Verify the actual old pixels of the
	# following wipe independently, not by re-rendering the same dictionary.
	sr._surface_cache["EvBG/srbg365"] = UrgalSurface.new(640, 480, Color.GREEN)
	sr._surface_cache["EvBG/srbg361"] = UrgalSurface.new(640, 480, Color8(221, 175, 139))
	for id in [1, 2, 3]:
		sr._surface_cache["EvCG/srchr%03d" % id] = UrgalSurface.new(8, 8, [Color.RED, Color.BLUE, Color.YELLOW][id - 1])
	for c in [[0x84, [-1, 1, 2], [Color.GREEN, Color.RED, Color.BLUE]],
			[0x85, [2, 3, -1], [Color.BLUE, Color.YELLOW, Color.GREEN]]]:
		vm.place_id = 1
		vm.pending_chars.assign([1, 2, 3])
		_opcode(vm, 0x62, [2360, -1])
		check(p.build_avg_render_state().stage_asset == 365, "old variant is wet dusk")
		vm.place_id = 0
		vm.pending_bg = 1361
		_opcode(vm, c[0], [])
		check(vm.active_chars == c[1] and vm.pending_chars == c[1] and vm.active_bg == 2360, "full bank shift %02x" % c[0])
		vm.pending_chars.fill(-1)
		_opcode(vm, 0x61, [14])
		check(sr.is_transition_active(), "shift then immediate transition")
		check(p.build_avg_render_state().stage_asset == 361, "new variant is dry dusk")
		var before := sr._prev_stage_surface.image
		for slot in range(3):
			check(before.get_pixel(160 + slot * 160, 240) == c[2][slot], "old packed BG and shifted slot %02x/%d" % [c[0], slot])
		sr.set_transition_progress(1.0)
		sr.render_avg_frame(p.build_avg_render_state())
		check(fb.surface.image.get_pixel(320, 240) == Color8(221, 175, 139), "next packed BG with cleared bank")
	p.free()


func _clock_pixels(sr: HySurfaceRenderer, fb: UrgalFramebuffer) -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.surface_renderer = sr
	p.framebuffer = fb
	p.app_state = p.AppState.AVG
	p.engine.vm = SR01ScriptVM.new()
	var vm := p.engine.vm
	vm.reset_execution()
	vm.active_bg = 360
	vm.date_month = 11
	vm.date_day = 27
	vm.time_hour = 18
	vm.time_minute = 30
	vm.waiting_click = true
	vm.message_visible = false
	p.avg_mes_visible = false
	sr._surface_cache["SR/CalSlash"] = UrgalSurface.new(19, 26, Color.CORAL)
	var digits := UrgalSurface.new(22, 260, Color.TRANSPARENT)
	for i in 10:
		digits.image.fill_rect(Rect2i(0, i * 26, 11, 21), Color8(36 + 11 * i, 61, 87))
	sr._surface_cache["SR/CalTimeNum"] = digits
	sr._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, Color.YELLOW)
	var make_layer := func() -> Image:
		var layer := UrgalSurface.new(640, 480, Color.TRANSPARENT)
		sr._avg_panels().draw_calendar(layer, p.build_avg_render_state())
		return layer.image
	p._render_current_state()
	var on: Image = make_layer.call()
	var sep := sr._avg_panels().tree.rect("TimeSep")
	check(on.get_pixelv(sep.position) == Color.YELLOW, "TimeSep starts visible at phase zero")
	var before := p.build_avg_render_state()
	p._process(14.0 / 30.0)
	check(make_layer.call().get_data() == on.get_data(), "first fourteen authored ticks leave TimeSep unchanged")
	p._process(1.0 / 60.0)
	check(make_layer.call().get_data() == on.get_data(), "fractional host tick alone cannot erase the colon")
	p._process(1.0 / 60.0)
	var off: Image = make_layer.call()
	check(off.get_pixelv(sep.position).a8 == 0, "fifteenth authored tick erases TimeSep")
	var emitted_off := fb.surface.image.duplicate() as Image
	check(emitted_off.get_pixelv(sep.position) != Color.YELLOW, "separator phase itself schedules an AVG redraw")
	var visible_data := on.get_data()
	var erased_data := off.get_data()
	var changed := 0
	var outside := 0
	for y in range(45):
		for x in range(640):
			var at := (y * 640 + x) * 4
			if visible_data[at] != erased_data[at] or visible_data[at + 1] != erased_data[at + 1] \
					or visible_data[at + 2] != erased_data[at + 2] or visible_data[at + 3] != erased_data[at + 3]:
				changed += 1
				if not sep.has_point(Vector2i(x, y)):
					outside += 1
	check(changed > 0 and outside == 0 and off.get_pixelv(sep.position + Vector2i(9, 0)).a8 > 0,
		"erase only the colon ROI and retain adjacent digit ink even where rectangles overlap")
	check(p.build_avg_render_state().time_hour == before.time_hour \
		and p.build_avg_render_state().time_minute == before.time_minute, "separator animation never changes narrative time")
	p.avg_menu_open = true
	p._process(1.0)
	p.avg_menu_open = false
	check(make_layer.call().get_data() == off.get_data(), "modal pause freezes the separator phase")
	p._process(14.0 / 30.0)
	check(make_layer.call().get_data() == off.get_data(), "TimeSep stays erased through tick 29")
	p._process(1.0 / 30.0)
	check(make_layer.call().get_data() == on.get_data(), "phase wraps and restores original pixels at tick 30")
	vm.screen_fx2 = false
	p._process(15.0 / 30.0)
	check(make_layer.call().get_region(Rect2i(550, 0, 90, 45)).get_used_rect().has_area() == false,
		"clock flag hides the panel independently of the separator phase")
	vm.screen_fx2 = true
	check(make_layer.call().get_data() == off.get_data(), "hidden TimeWin does not reset the separator phase")
	p.framebuffer = null
	p.free()


func _window_weather_pixels() -> void:
	# Golden sampler vectors: standalone trace of 4E0284/4E0300/4E0344
	# starting from the original seed table, not a live SR RNG timeline.
	var sample := HyRainEffect.new(0, true)
	check(Vector2i(sample.x[0], sample.y[0]) == Vector2i(531, 203) \
		and Vector2i(sample.x[2], sample.y[2]) == Vector2i(557, 109) \
		and Vector2i(sample.x[127], sample.y[127]) == Vector2i(225, -62), "native RNG range and rejection path")
	sample.reset()
	check(Vector2i(sample.x[0], sample.y[0]) == Vector2i(368, 47), "effect reseed draws from the continuing native RNG algorithm")
	sample.x.fill(0)
	sample.y.fill(-1)
	sample.x[0] = 1
	sample.y[0] = 0
	sample.x[24] = 2
	sample.y[24] = 0
	sample.x[25] = 3
	sample.y[25] = 0
	var small := UrgalSurface.new(4, 242, Color8(128, 220, 255))
	var small_mask := Image.create(4, 242, false, Image.FORMAT_RGBA8)
	small_mask.fill(Color8(0, 0, 0, 255))
	small_mask.set_pixel(1, 1, Color8(0, 0, 0, 7))
	small_mask.set_pixel(1, 2, Color8(0, 0, 0, 8))
	sample.render_masked_window(small, small_mask, 0)
	check(small.image.get_pixel(1, 1).r8 == 128 and small.image.get_pixel(1, 2).r8 == 129 \
		and small.image.get_pixel(1, 240).r8 == 159 and small.image.get_pixel(1, 241).r8 == 128 \
		and small.image.get_pixel(2, 240).r8 == 159 and small.image.get_pixel(3, 240).r8 == 128 \
		and small.image.get_pixel(0, 0).r8 == 255, "inclusive endpoint, 25-drop tier zero, overlaps and exact unsigned mask rounding")
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	var sr := CountingWeatherRenderer.new()
	p.surface_renderer = sr
	sr.configure(p.vfs, p.framebuffer)
	var mask := UrgalSurface.new(640, 480, Color8(100, 120, 248, 0))
	var pane := Rect2i(8, 80, 144, 240)
	mask.image.fill_rect(pane, Color8(100, 120, 248, 96))
	sr._surface_cache["EvBG/srbg265"] = mask
	p.app_state = p.AppState.AVG
	p.engine.vm = SR01ScriptVM.new()
	var vm := p.engine.vm
	vm.reset_execution()
	vm.active_bg = 1260
	vm.time_hour = 18
	vm.place_id = 2
	vm.waiting_click = true
	vm.message_visible = false
	vm.screen_fx1 = false
	vm.screen_fx2 = false
	p.avg_mes_visible = false
	p._on_vm_stage("STAGE_DRAW", [1260, [-1, -1, -1], -1])
	p._render_current_state()
	var before := p.framebuffer.surface.image.get_data()
	var source := mask.image.get_data()
	var changed := 0
	var outside := 0
	var bad := 0
	for y in 480:
		for x in 640:
			var at := (y * 640 + x) * 4
			if before[at] != source[at]:
				changed += 1
				if not pane.has_point(Vector2i(x, y)):
					outside += 1
				if (before[at] - source[at]) % 12 != 0 or before[at + 2] != 255:
					bad += 1
	check(not vm.rain_active and changed > 0 and outside == 0 and bad == 0,
		"localized Type 5 is independent of opcode rain, multiplies by mask, saturates, and leaves zero-mask RGB alone")
	p._process(1.0 / 30.0)
	check(p.framebuffer.surface.image.get_data() == before, "one native tick retains seeded window rain")
	p._process(1.0 / 30.0)
	var after := p.framebuffer.surface.image.get_data()
	check(after != before, "second native tick invalidates and redraws window rain without mouse or script input")
	check(mask.image.get_data() == source, "window weather does not mutate its archived color/mask")
	p.system_ui_renderer.set_subwin_form(Forms.subwin())
	p._actions.open_menu_win()
	var frames := sr.frames
	for i in 30:
		p._process(1.0 / 30.0)
	check(p.avg_menu_open and sr.frames == frames, "modal pause does not render the masked-weather layer")
	p.avg_menu_open = false
	p._render_current_state()
	check(p.framebuffer.surface.image.get_data() == after, "modal pause does not tick masked weather")
	p.config_state.effect_mode = 1
	p._process(1.0)
	p._render_current_state()
	check(p.framebuffer.surface.image.get_data() == after, "Simple mode freezes the window-rain update")
	p.config_state.effect_mode = 0
	sr.snapshot_stage_for_transition(p.build_avg_render_state(), 3, true)
	check(sr._prev_stage_surface.image.get_data() == after, "outgoing transition keeps the composited window rain")
	sr.set_transition_progress(1.0)
	var actor := UrgalSurface.new(400, 480, Color.TRANSPARENT)
	actor.image.set_pixel(20, 181, Color.MAGENTA)
	sr._surface_cache["EvCG/srchr001"] = actor
	vm.active_chars.assign([-1, 1, -1])
	p._on_vm_stage("CHARA_COMMIT", [0, vm.active_chars])
	sr._window_weather.x.fill(0)
	sr._window_weather.x[0] = 140
	sr._window_weather.y.fill(0)
	p._render_current_state()
	check(p.framebuffer.surface.image.get_pixel(140, 180) == Color8(112, 132, 255)
		and p.framebuffer.surface.image.get_pixel(140, 181) == Color.MAGENTA,
		"the same streak brightens exposed pane pixels but never actor pixels above the pane")
	vm.active_chars.assign([-1, -1, -1])
	p._on_vm_stage("CHARA_COMMIT", [0, vm.active_chars])
	# Match a selected Type 5 variant with absent mask art, as opposed to
	# the next dry stage that has no Type 5 selection at all.
	var dry_fallback := UrgalSurface.new(640, 480, Color8(40, 50, 60))
	sr._surface_cache["EvBG/srbg270"] = dry_fallback
	vm.active_bg = 1270
	p._on_vm_stage("STAGE_DRAW", [1270, [-1, -1, -1], -1])
	p._process(1.0)
	check(p.build_avg_render_state().masked_window_rain \
		and p.framebuffer.surface.image.get_data() == dry_fallback.image.get_data(),
		"an opaque fallback neither leaks the old mask nor synthesizes unmasked global rain")
	frames = sr.frames
	var resolves := sr.resolves
	for i in 30:
		p._process(1.0 / 30.0)
	check(sr.frames == frames and sr.resolves == resolves,
		"opaque fallback performs no identical redraws or background lookup across 30 idle callbacks (draws=%d, resolves=%d)" \
		% [sr.frames - frames, sr.resolves - resolves])
	vm.screen_fx2 = true
	vm.time_minute = 0
	p._render_current_state()
	frames = sr.frames
	for i in 30:
		p._process(1.0 / 30.0)
	check(sr.frames - frames == 2, "the clock still redraws twice independently of an opaque weather fallback")
	vm.screen_fx2 = false
	# Invalidate eligibility when the selected asset (same stage key)
	# is supplanted by a real mask and then by an ineffective alpha plane.
	sr._surface_cache["EvBG/srbg275"] = mask
	p._render_current_state()
	frames = sr.frames
	for i in 4:
		p._process(1.0 / 30.0)
	check(sr.frames - frames == 2, "an effective mask now animates for the same requested stage key")
	sr._surface_cache["EvBG/srbg275"] = UrgalSurface.new(640, 480, Color8(30, 35, 40, 7))
	p._render_current_state()
	frames = sr.frames
	resolves = sr.resolves
	for i in 30:
		p._process(1.0 / 30.0)
	check(sr.frames == frames and sr.resolves == resolves,
		"new source with no mask value above the native lift threshold does not redraw")
	sr._surface_cache["EvBG/srbg261"] = UrgalSurface.new(640, 480, Color8(81, 58, 34))
	vm.active_bg = 260
	vm.place_id = 0
	p._on_vm_stage("STAGE_DRAW", [260, [-1, -1, -1], -1])
	p._process(1.0)
	check(p.framebuffer.surface.image.get_pixel(80, 180) == Color8(81, 58, 34),
		"no stale window mask after committing the dry stage")
	p.free()


class ClipWitness extends HyRainEffect:
	var seen := Rect2i()
	func render_masked_window(dst: UrgalSurface, alpha: Image, tier: int, clip := Rect2i()) -> void:
		seen = clip
		super.render_masked_window(dst, alpha, tier, clip)


func _window_support_clip() -> void:
	var sr := HySurfaceRenderer.new()
	var target := UrgalSurface.new(640, 480)
	var oracle := UrgalSurface.new(640, 480)
	var rain := ClipWitness.new(0, true)
	sr._window_weather = rain
	var bg := Color8(63, 109, 248)
	var zero := Color8(bg.r8, bg.g8, bg.b8, 0)
	var state := {"bg_id": 1260, "stage_asset": 265, "masked_window_rain": true}
	for bounds: Rect2i in [Rect2i(37, 63, 77, 128), Rect2i(491, 277, 149, 203), Rect2i(0, 0, 640, 480)]:
		var asset := UrgalSurface.new(640, 480, zero)
		asset.image.fill_rect(bounds, Color8(bg.r8, bg.g8, bg.b8, 96))
		# Lift boundary, overlap, inclusive edge and saturation.
		asset.image.set_pixelv(bounds.position, Color8(bg.r8, bg.g8, bg.b8, 8))
		asset.image.set_pixelv(bounds.position + Vector2i(1, 1), Color8(bg.r8, bg.g8, bg.b8, 7))
		sr._surface_cache["EvBG/srbg265"] = asset
		sr.set_window_weather_stage(state)
		sr._render_stage_to(target, state, true)
		for tier in range(5):
			state.rain_level = tier
			rain.x[0] = bounds.position.x
			rain.y[0] = bounds.position.y - 240
			rain.x[1] = bounds.end.x - 1
			rain.y[1] = bounds.end.y - 1
			rain.x[2] = rain.x[1]
			rain.y[2] = rain.y[1]
			oracle.image.fill(bg)
			var exact := HyRainEffect.new()
			exact.x = rain.x
			exact.y = rain.y
			exact.render_masked_window(oracle, asset.image, tier) # unbounded reference
			sr._render_stage_to(target, state, true)
			check(rain.seen == bounds, "live stage passes the current immutable alpha support clip")
			check(target.image.get_data() == oracle.image.get_data(),
				"bounded and unbounded Type 5 render exact RGBA at tier %d" % tier)
			check(sr.advance_window_weather(2.0 / 30.0, false), "seed still advances and marks damage")



# Advance the normal owned player with no input or authored fixture resources.
# The forced arm preserves the old rule: rain requests a paint every delivery.
func _script_rain_player(perspective: bool, simple: bool) -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.app_state = p.AppState.AVG
	p.engine.vm = SR01ScriptVM.new()
	var vm := p.engine.vm
	p.config_state.effect_mode = int(simple)
	p.avg_mes_visible = false
	vm.message_visible = false
	vm.waiting_click = true
	vm.active_bg = 2360 if perspective else 360
	vm.place_id = 2 if perspective else 0
	vm.time_hour = 18
	vm.time_minute = 0
	vm.rain_active = not perspective
	vm.rain_level = 4
	vm.screen_fx1 = false
	vm.screen_fx2 = false
	p.surface_renderer._surface_cache["EvBG/srbg360"] = UrgalSurface.new(640, 480, Color8(71, 74, 99))
	p.surface_renderer._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, Color8(235, 49, 78))
	p._on_vm_stage("STAGE_DRAW", [vm.active_bg, [-1, -1, -1], -1])
	p.framebuffer.perf_sample = true
	p._render_current_state()
	return p


func _compare_script_rain_frame(p: KogadoHyMainPlayer, ref: KogadoHyMainPlayer, phase: String) -> void:
	var w := p.surface_renderer
	var oracle := ref.surface_renderer
	check(p.framebuffer.surface.image.get_data() == ref.framebuffer.surface.image.get_data(),
		phase + " full composed RGBA8")
	check(p.avg_rain_time == ref.avg_rain_time and w._last_rain_time == oracle._last_rain_time
		and w.rain_effect.tick_counter == oracle.rain_effect.tick_counter
		and w.rain_effect._time_accum == oracle.rain_effect._time_accum
		and w.rain_effect.x == oracle.rain_effect.x and w.rain_effect.y == oracle.rain_effect.y,
		phase + " exact clock and particles")


func _idle_script_rain() -> void:
	for lane in ["global", "simple", "perspective", "clock"]:
		var p := _script_rain_player(lane == "perspective", lane == "simple")
		var ref := _script_rain_player(lane == "perspective", lane == "simple")
		if lane == "clock":
			for player in [p, ref]:
				player.engine.vm.screen_fx2 = true
				player._render_current_state()
		var skipped := 0
		var changed := 0
		var trace := HashingContext.new()
		trace.start(HashingContext.HASH_SHA256)
		var from_submission := p.framebuffer.perf_submit_sequence
		var ref_from_submission := ref.framebuffer.perf_submit_sequence
		for frame in 66:
			# Include zero, sub-tick, normal and batched deliveries, not only 60Hz.
			var dt: float = [0.0, 1.0 / 120.0, 1.0 / 30.0, 4.0 / 60.0][frame - 60] \
				if frame >= 60 and frame < 64 else 1.0 / 60.0
			var prior := p.framebuffer.surface.image.get_data()
			var before := p.framebuffer.perf_submit_sequence
			ref.avg_dirty = true
			ref._process(dt)
			p._process(dt)
			_compare_script_rain_frame(p, ref, "%s delivery %d" % [lane, frame])
			var current := p.framebuffer.surface.image.get_data()
			trace.update(current)
			check(p._presented_avg.rain_time == ref._presented_avg.rain_time, lane + " modal backdrop stamp")
			if prior == current:
				skipped += int(p.framebuffer.perf_submit_sequence == before)
			else:
				changed += 1
				check(p.framebuffer.perf_submit_sequence == before + 1, lane + " changed canvas was submitted")
		var observed := p.framebuffer.perf_submit_sequence - from_submission
		var forced := ref.framebuffer.perf_submit_sequence - ref_from_submission
		print("HY_IDLE_RAIN ", lane, ": ", observed, "/", forced, " submissions; ", skipped,
			" duplicate frames omitted; ", changed, " changed; timeline=", trace.finish().hex_encode())
		check(forced == 66 and observed == changed and skipped + observed == forced and skipped >= 20,
			lane + " must omit the identical texture submissions only")
		# An unproved canvas still paints, even on a zero-tick delivery.
		p._presented_avg.clear()
		var invalidated := p.framebuffer.perf_submit_sequence
		ref.avg_dirty = true
		ref._process(0.0)
		p._process(0.0)
		_compare_script_rain_frame(p, ref, lane + " recovery")
		check(p.framebuffer.perf_submit_sequence == invalidated + 1, lane + " unproved prior frame repaints")
		# Transition capture and its scheduled deliveries stay on the
		# old painter; no clock rollback or extra RNG calls.
		for player in [p, ref]:
			player.surface_renderer.snapshot_stage_for_transition(player.build_avg_render_state(), 3, true)
			player.engine.vm.waiting_stage = true
			player.avg_transition_elapsed = 0.0
			player.avg_transition_duration = 1.0
		check(p.surface_renderer._prev_stage_surface.image.get_data() ==
			ref.surface_renderer._prev_stage_surface.image.get_data(), lane + " outgoing snapshot exact")
		for i in 4:
			var before := p.framebuffer.perf_submit_sequence
			ref._process(1.0 / 60.0)
			p._process(1.0 / 60.0)
			_compare_script_rain_frame(p, ref, lane + " transition")
			check(p.framebuffer.perf_submit_sequence == before + 1, lane + " keeps the transition presentation")
		p.free()
		ref.free()


func _run() -> void:
	var sr := HySurfaceRenderer.new()
	var fb := UrgalFramebuffer.new()
	sr.configure(UrgalVFS.new(), fb)
	_cold_calendar_deliveries(sr)
	_clock_pixels(sr, fb)
	_window_weather_pixels()
	_window_support_clip()
	_idle_script_rain()
	var base := UrgalSurface.new(640, 480, Color8(221, 175, 139))
	sr._surface_cache["EvBG/srbg585"] = base
	sr._surface_cache["EvBG/srbg360"] = UrgalSurface.new(640, 480, Color.CYAN)
	sr._surface_cache["EvBG/srbg1585"] = UrgalSurface.new(640, 480, Color.MAGENTA)
	for code in [585, 1585, 2585, 3585]:
		check(sr._resolve_bg_surface(code) == base, "resolve packed code %d via its base, not a raw file alias" % code)
	check(sr._resolve_bg_surface(2360) == sr._surface_cache["EvBG/srbg360"], "ordinary packed stage")
	check(sr._resolve_bg_surface(1998) == null, "no modulo fallback for special backgrounds")
	for c in [[5, 366], [6, 367], [9, 367], [10, 364], [16, 364], [17, 365], [18, 365], [19, 366]]:
		var variant := HySurfaceRenderer.stage_variant(2360, c[0], 2)
		check(variant.stage_asset == c[1] and variant.perspective_rain, "weather and period at %s" % c[0])
	for c in [[1360, 2, 365], [2360, 1, 365], [2360, 0, 361], [1585, 2, 585], [-2, 2, -2]]:
		var variant := HySurfaceRenderer.stage_variant(c[0], 18, c[1])
		check(variant.stage_asset == c[2] and not variant.perspective_rain, "do not leak perspective rain: %s" % [c])
	check(sr._resolve_stage_surface(367) == sr._surface_cache["EvBG/srbg360"], "missing period falls back to day")
	sr._surface_cache["EvBG/srbg365"] = base
	check(sr._resolve_stage_surface(367) == base, "wet alternate precedes day fallback")
	_stage_wet_rgb(sr, fb)
	_stage_masks(sr, UrgalSurface.new(640, 480, Color.BLACK))
	# The character-bank probe below needs its own unmasked synthetic stage.
	sr._surface_cache.erase("SR/StageMaskT")
	sr._surface_cache.erase("SR/StageMaskB")
	sr._surface_cache.erase(HyOriginalLayout.get_fade_mask_path(3))
	sr.clear()
	var rain := HyRainEffect.new()
	rain.x.fill(0)
	rain.y.fill(0)
	rain.x[0] = 480
	rain.x[25] = 320
	rain.render_perspective(fb.surface, 0)
	check(fb.surface.image.get_pixel(520, 120).r8 == 32 and fb.surface.image.get_pixel(480, 120).r8 == 0,
		"effect 6 projects streaks away from centre")
	check(fb.surface.image.get_pixel(320, 120).r8 == 0, "tier zero has exactly 25 drops")
	_stage_events(sr, fb)
	var ui := sr._avg_panels()
	var state := {"date_month": 11, "date_day": 27, "time_hour": 18, "time_minute": 0}
	for c in [[-2, false, false], [-3, false, false], [2360, false, true], [1585, false, false], [499, false, true],
			[500, false, false], [360, true, false], [360, false, true]]:
		state.bg_id = c[0]
		state.novel_mode = c[1]
		ui.draw_calendar(fb.surface, state)
		check(ui.tree.visible("DateWin") == c[2] and ui.tree.visible("TimeWin") == c[2],
			"date and time visibility: bg=%s novel=%s" % [c[0], c[1]])
	state.bg_id = 1585
	state.novel_mode = true
	state.mes_visible = true
	for color in [Color8(221, 175, 139), Color8(221, 175, 139), Color8(11, 80, 251)]:
		base.image.fill(color)
		sr.render_avg_frame(state)
		check(_word(fb.surface.image.get_pixel(320, 100)) == ((_word(color) & 0xf7de) >> 1),
			"NovelWin uses the current composited RGB565 input, including repeated frames")
		check(base.image.get_pixel(320, 100) == color, "source art remains unmodified")
	state.mes_visible = false
	sr.render_avg_frame(state)
	check(fb.surface.image.get_pixel(320, 100) == base.image.get_pixel(320, 100), "hidden NovelWin has no tone")
	fb.free()
	var dir := OS.get_environment("URGAL_SR_DIR")
	if dir.is_empty():
		dir = OS.get_environment("KOGADO_SR_DIR")
	if not dir.is_empty():
		await _real(dir)
	print("Hy stage layers failures=", failures)
	quit(1 if failures else 0)


func _stage_wet_rgb(sr: HySurfaceRenderer, fb: UrgalFramebuffer) -> void:
	# Authored wet backgrounds carry RGB even where their weather mask is zero.
	var wall := Color8(48, 80, 105)
	var pane := Color8(84, 96, 112)
	var art := UrgalSurface.new(640, 480, Color8(wall.r8, wall.g8, wall.b8, 0))
	art.image.fill_rect(Rect2i(515, 115, 24, 12), pane)
	art.image.set_pixel(525, 130, Color8(107, 112, 124, 96))
	sr._surface_cache["EvBG/srbg265"] = art
	var state := HySurfaceRenderer.stage_variant(1260, 18, 2)
	check(state.masked_window_rain, "a01 selects Type 5 behind authored panes")
	check(not HySurfaceRenderer.stage_variant(3260, 18, 2).masked_window_rain, "Type 7 is not Type 5")
	state.merge({"bg_id": 1260, "mes_visible": false, "masked_window_rain": false}, true)
	check(state.stage_asset == 265 and not state.perspective_rain, "a01 wet room variant")
	sr.render_avg_frame(state)
	var output := fb.surface.image
	check(output.get_pixel(220, 210) == wall and output.get_pixel(520, 120) == pane,
		"weather alpha is not presentation opacity, so the wall and pane both render")
	check(output.get_pixel(525, 130) == Color8(107, 112, 124), "fractional mask edge keeps base RGB")
	check(output.detect_alpha() == Image.ALPHA_NONE, "wet stage alone is opaque")
	check(art.image.get_pixel(220, 210).a8 == 0 and art.image.get_pixel(520, 120).a8 == 255 \
		and art.image.get_pixel(525, 130).a8 == 96 and sr._last_bg_surface == art,
		"do not strip the authored weather mask")
	var color_plane := sr._stage_base_color
	sr.render_avg_frame(state)
	check(sr._stage_base_color == color_plane and color_plane != art.image,
		"rain and text redraws reuse the separate cached opaque plane")
	var second := UrgalSurface.new(640, 480, Color8(99, 76, 54, 0))
	sr._surface_cache["EvBG/srbg264"] = second
	state.stage_asset = 264
	sr.render_avg_frame(state)
	check(output.get_pixel(220, 210) == Color8(99, 76, 54) and sr._stage_base_color != color_plane,
		"new render asset invalidates the cached color plane")
	sr._surface_cache.erase("EvBG/srbg264")
	state.stage_asset = 265
	# Preserve existing perspective-rain compositing; this is not a new effect 5 emulation.
	sr.rain_effect.x.fill(0)
	sr.rain_effect.y.fill(0)
	sr.rain_effect.x[0] = 480
	state.perspective_rain = true
	sr.render_avg_frame(state)
	check(output.get_pixel(520, 120) == Color8(pane.r8 + 32, pane.g8 + 32, pane.b8 + 32) \
		and output.get_pixel(220, 210) == wall and art.image.get_pixel(520, 120) == pane,
		"existing rain changes composed pane pixels, not the opaque base or raw source")
	state.perspective_rain = false
	sr.snapshot_stage_for_transition(state, 3, true)
	check(sr._prev_stage_surface.image.get_pixel(220, 210) == wall, "transition snapshots the opaque room")
	sr.set_transition_progress(1.0)
	# Falling back to an independent RGB asset must not reuse wet stage color.
	var fallback := UrgalSurface.new(640, 480, Color8(35, 60, 91))
	sr._surface_cache["EvBG/srbg260"] = fallback
	state.bg_id = 260
	state.stage_asset = 268
	sr.render_avg_frame(state)
	check(output.get_pixel(220, 210) == Color8(35, 60, 91) \
		and sr._last_bg_surface == fallback and sr._stage_base_color == fallback.image,
		"ordinary opaque fallback is not duplicated or shadowed by old wet color")
	sr._surface_cache.erase("EvBG/srbg260")
	sr._surface_cache.erase("EvBG/srbg265")
	_stage_color_bounds(sr)


func _stage_color_bounds(sr: HySurfaceRenderer) -> void:
	# No padding assumption in odd-width artwork; opaque-black pixels and
	# colored RGB hidden by the source mask both become visible stage pixels.
	var art := UrgalSurface.new(19, 13, Color8(0, 0, 0, 0))
	art.image.set_pixel(18, 12, Color8(170, 22, 40, 0))
	art.image.set_pixel(10, 6, Color8(19, 130, 71, 96))
	sr._surface_cache["EvBG/stage-bounds-fixture"] = art
	var state := {"bg_entry": "stage-bounds-fixture"}
	var roomy := UrgalSurface.new(23, 16, Color.BLUE)
	sr._render_stage_to(roomy, state)
	check(roomy.image.get_pixel(0, 0) == Color.BLACK \
		and roomy.image.get_pixel(18, 12) == Color8(170, 22, 40) \
		and roomy.image.get_pixel(19, 12) == Color.BLUE and roomy.image.get_pixel(18, 13) == Color.BLUE,
		"odd-width stage color copy respects the source rectangle and row bounds")
	var clipped := UrgalSurface.new(11, 7, Color.BLUE)
	sr._render_stage_to(clipped, state)
	check(clipped.image.get_pixel(10, 6) == Color8(19, 130, 71) \
		and art.image.get_pixel(10, 6).a8 == 96 and art.image.get_pixel(18, 12).a8 == 0,
		"smaller destination clips the base copy without consuming the raw mask")
	sr._render_stage_to(clipped, {"bg_id": -3})
	check(clipped.image.get_pixel(10, 6) == Color.WHITE,
		"solid stage selection does not paint stale converted room data")
	sr._surface_cache.erase("EvBG/stage-bounds-fixture")


func _wet_room_replay(p: KogadoHyMainPlayer) -> void:
	var vm := p.engine.vm
	# Use the public confirm/reveal path and owned timer phases. No script seek.
	for i in 512:
		if vm.script_id != 1 or vm.pc >= 0x32c:
			break
		if vm.waiting_click or (vm.revealing_text and not vm.dispatch_override):
			p.advance_or_confirm()
		else:
			p._process(0.25)
	check(vm.script_id == 1 and vm.pc == 0x32c and vm.waiting_click and not vm.waiting_stage \
		and not p.surface_renderer.is_transition_active() and not vm.novel_mode and vm.message_visible,
		"exact a01 second room passage waits in MesWin, not in the previous NovelWin or transition")
	if vm.pc != 0x32c:
		return
	check(vm.script_checksum == 0x306b85e3 and vm.strings.size() > 37 \
		and vm.message_buffer == vm.strings[36] + "\n" + vm.strings[37],
		"exact compiled a01 room line (text opcodes 0x31e and 0x328)")
	var state := p.build_avg_render_state()
	check(state.bg_id == 1260 and state.get("stage_asset") == 265 and not state.get("perspective_rain", false) \
		and state.get("masked_window_rain", false) and not vm.rain_active,
		"composed current stage is the authored wet dusk room with Type 5, not opcode rain")
	var sr := p.surface_renderer
	var art := sr.load_surface("EvBG/srbg265")
	check(art != null, "load authored srbg265")
	if art == null:
		return
	var output := p.framebuffer.surface.image
	var room := Vector2i(240, 200)
	var src_color := art.image.get_pixelv(room)
	var alpha_full := 0
	var changed_pane := 0
	var changed_mask_zero := 0
	var raw := art.image.get_data()
	var observed := output.get_data()
	# Stay above MesWin and below the stage top/clock; sample the wall
	# as well as the window. Outside a zero mask nothing may change.
	for y in range(64, 319):
		for x in 640:
			var at := (y * 640 + x) * 4
			var changed := observed[at] != raw[at] or observed[at + 1] != raw[at + 1] or observed[at + 2] != raw[at + 2]
			if raw[at + 3] == 255:
				alpha_full += 1
				changed_pane += int(changed)
			elif raw[at + 3] == 0:
				changed_mask_zero += int(changed)
	check(src_color.a8 == 0 and output.get_pixelv(room) == Color8(src_color.r8, src_color.g8, src_color.b8),
		"a01 wall outside the textbox retains visible authored RGB")
	check(changed_pane > 0 and changed_pane < alpha_full and changed_mask_zero == 0,
		"real Type 5 brightens a subset of the window, never the unmasked wall")
	p._process(2.0 / 30.0)
	var next := output.get_data()
	var changed_phase := 0
	var changed_phase_outside := 0
	for y in range(64, 319):
		for x in 640:
			var at := (y * 640 + x) * 4
			if next[at] != observed[at] or next[at + 1] != observed[at + 1] or next[at + 2] != observed[at + 2]:
				changed_phase += 1
				changed_phase_outside += int(raw[at + 3] == 0)
	check(changed_phase > 0 and changed_phase_outside == 0 and vm.pc == 0x32c,
		"window rain animates at the same original script wait without changing the wall")
	check(art.image.get_data() == raw, "original asset in memory remains unchanged")
	var mes := sr._avg_panels().tree.rect("MesBack")
	check(mes.has_area() and output.detect_alpha() == Image.ALPHA_NONE,
		"normal dialog overlays an already opaque full frame")
	if mes.has_area():
		var overlay_rgb := output.get_region(mes)
		var source_rgb := art.image.get_region(mes)
		overlay_rgb.convert(Image.FORMAT_RGB8)
		source_rgb.convert(Image.FORMAT_RGB8)
		check(overlay_rgb.get_data() != source_rgb.get_data(), "MesWin changes RGB within its own rect")
	print("Wet room: PC=", vm.pc, " bg=", state.bg_id, " art=", state.get("stage_asset"),
		" hidden-wall-a=", src_color.a8, " presented-wall-a=", output.get_pixelv(room).a8,
		" brightened panes=", changed_pane, "/", alpha_full, " animated pane pixels=", changed_phase)


func _stage_masks(sr: HySurfaceRenderer, dst: UrgalSurface) -> void:
	# Use unequal heights so the bottom anchor cannot be a baked Y coordinate.
	var top := UrgalSurface.new(640, 3, Color.RED)
	var bottom := UrgalSurface.new(640, 5, Color.BLUE)
	top.image.set_pixel(0, 2, Color8(255, 0, 0, 128))
	sr._surface_cache["SR/StageMaskT"] = top
	sr._surface_cache["SR/StageMaskB"] = bottom
	# A sparse full-height actor deliberately overlaps the lower mask.
	var actor := UrgalSurface.new(2, 480, Color.TRANSPARENT)
	actor.fill_rect(Rect2i(0, 476, 2, 4), Color.YELLOW)
	sr._surface_cache["EvCG/srchr001"] = actor
	var state := {"bg_id": 2360, "stage_asset": 360, "novel_mode": true, "chars": [-1, 1, -1]}
	sr._render_stage_to(dst, state)
	check(dst.image.get_pixel(0, 0) == Color.RED and dst.image.get_pixel(0, 3) == Color.CYAN,
		"upper mask attached to stage, not calendar or text")
	var edge := dst.image.get_pixel(0, 2)
	check(abs(edge.r8 - 128) <= 1 and abs(edge.g8 - 127) <= 1, "mask alpha blends over stage")
	check(dst.image.get_pixel(0, 474) == Color.CYAN and dst.image.get_pixel(0, 475) == Color.BLUE,
		"lower mask anchored by runtime height")
	check(dst.image.get_pixel(319, 479) == Color.YELLOW, "characters above masks")
	sr.snapshot_stage_for_transition(state, 0)
	for code in [997, 998, 999, -2, -3]:
		sr._render_stage_to(dst, {"bg_id": code, "stage_asset": 10 if code == 997 else code})
		check(dst.image.get_pixel(0, 0) != Color.RED and dst.image.get_pixel(0, 479) != Color.BLUE,
			"special stage has no masks: %d" % code)
	sr._render_stage_to(dst, {"bg_id": 1585, "stage_asset": 585})
	check(dst.image.get_pixel(0, 0) != Color.RED and dst.image.get_pixel(0, 479) != Color.BLUE,
		"CG must not inherit stage masks")
	check(sr._prev_stage_surface.image.get_pixel(0, 0) == Color.RED, "transition source retains its own masks")
	# A uniform half fade must use the same coefficient across the frame
	# even with a mask available for the numeric selector.
	sr._surface_cache[HyOriginalLayout.get_fade_mask_path(3)] = UrgalSurface.new(640, 480, Color.BLACK)
	sr.snapshot_stage_for_transition({"bg_id": -2}, 3, true)
	sr.set_transition_progress(0.5)
	sr.render_avg_frame({"bg_id": -3, "mes_visible": false})
	for point in [Vector2i(8, 8), Vector2i(320, 240), Vector2i(615, 458)]:
		check(sr.framebuffer.surface.image.get_pixelv(point) == Color8(127, 127, 127), "uniform stage midpoint")
	sr.set_transition_progress(1.0)


func _word(c: Color) -> int:
	return ((c.r8 >> 3) << 11) | ((c.g8 >> 2) << 5) | (c.b8 >> 3)


func _real(dir: String) -> void:
	var p := preload("res://scenes/main.tscn").instantiate() as KogadoHyMainPlayer
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p) or (not p.engine.is_booted and p.boot_game(dir) != OK):
		check(false, "isolated boot")
		p.free()
		return
	p.set_process(false)
	await process_frame
	var vm := p.engine.vm
	var sr := p.surface_renderer
	var press := InputEventMouseButton.new()
	var bounds := p.framebuffer.get_global_rect()
	var ratio := minf(bounds.size.x / 640.0, bounds.size.y / 480.0)
	press.position = bounds.get_center() + (Vector2(sr.title_rect("start").get_center()) - Vector2(320, 240)) * ratio
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	root.push_input(press, true)
	press = press.duplicate()
	press.pressed = false
	root.push_input(press, true)
	check(p.app_state == p.AppState.TITLE_ENTRY, "submitted Start owns a separate screen before AVG")
	var title := p.framebuffer.surface.image.duplicate()
	var original_pc := vm.pc
	p._process(16.0 / 30.0)
	check(p.framebuffer.surface.image.get_pixel(320, 240).r8 == title.get_pixel(320, 240).r8 >> 1, "halfway from title to Wait")
	check(p.handle_logical_click(sr.title_rect("start").get_center()).is_empty() and not p.submit_title_side("dacapo"), "repeat submit rejected")
	p._handle_key(KEY_ESCAPE)
	p._handle_key(KEY_ENTER)
	root.push_input(press, true)
	p._process(16.0 / 30.0)
	check(p.app_state == p.AppState.TITLE_ENTRY and vm.pc == original_pc and not p.avg_menu_open, "input cannot dismiss the wait or run AVG")
	var atlas := sr.load_surface("SR/Wait")
	var expected := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	expected.fill(Color.BLACK)
	expected.blit_rect(atlas.image, Rect2i(0, 0, 240, 72), Vector2i(384, 392))
	check(p.framebuffer.surface.image.get_data() == expected.get_data(), "full black-backed Wait precedes VM dispatch")
	p._process(0.0)
	p._process(16.0 / 30.0)
	var half := p.framebuffer.surface.image.get_region(Rect2i(384, 392, 240, 72)).get_data()
	var full := expected.get_region(Rect2i(384, 392, 240, 72)).get_data()
	var exact := true
	for i in half.size():
		if i % 4 != 3 and half[i] != (full[i] >> 1):
			exact = false
			break
	check(exact, "Wait fades towards a black panel, not rain")
	p._process(15.0 / 30.0)
	check(p.app_state == p.AppState.TITLE_ENTRY and vm.pc == p.engine.resolve_scene("a01").start_pc
		and not vm.waiting_stage and vm.wait_timer_ms == 0, "outgoing Wait still owns tick 31")
	var held := press.duplicate() as InputEventMouseButton
	held.pressed = true
	root.push_input(held, true)
	p._process(1.0 / 30.0)
	root.push_input(press, true)
	check(p.app_state == p.AppState.AVG and vm.script_id == 1 and vm.waiting_stage
		and not p.avg_menu_open and not p.avg_skip_mode and vm.wait_timer_ms == 0, "release after handoff cannot advance A01")
	# Render the actual DFM children onto a clean surface so sky/rain
	# changes cannot masquerade as working date/time digits.
	var initial := p.build_avg_render_state()
	check(initial.bg_id == 2360 and initial.date_enabled and initial.time_enabled, "A01 requests both HUDs at the sky")
	var opening_hud := sr._avg_panels()
	var frame_bounds := Rect2i(0, 0, 640, 480)
	check(not frame_bounds.intersects(opening_hud.tree.rect("DateWin"))
		and not frame_bounds.intersects(opening_hud.tree.rect("TimeWin")),
		"fresh A01 holds both calendar panels outside its first active frame")
	var hud = sr.SubWin.new()
	hud.bind(p.engine.get_dfm_form("TSubWinUnit"), sr.load_surface, p.engine.codec)
	for flags in [[true, true], [false, true], [true, false], [false, false]]:
		var layer := UrgalSurface.new(640, 480, Color.TRANSPARENT)
		initial.date_enabled = flags[0]
		initial.time_enabled = flags[1]
		hud.draw_calendar(layer, initial)
		var left := layer.image.get_region(Rect2i(0, 0, 120, 60)).get_used_rect()
		var right := layer.image.get_region(Rect2i(520, 0, 120, 60)).get_used_rect()
		check(left.has_area() == flags[0] and right.has_area() == flags[1], "DFM digit pixels for %s" % [flags])
	# The scheduler owns the two pre-dialogue waits. Follow the live render
	# path, without changing the PC, skipping a wait, or clicking through text.
	var sky: PackedByteArray
	var sky_samples := 0
	for i in range(40):
		if vm.waiting_click:
			break
		p._process(0.5)
		if vm.pc == 64 and vm.wait_timer_ms in [4000, 3500]:
			var state := p.build_avg_render_state()
			check(state.get("stage_asset") == 365 and state.get("perspective_rain", false),
				"opening clock and place choose cloud art with perspective rain")
			check(sr._avg_panels().tree.visible("DateWin") and sr._avg_panels().tree.visible("TimeWin"),
				"opening sky still shows the clock")
			var top := sr.load_surface("SR/StageMaskT")
			var bottom := sr.load_surface("SR/StageMaskB")
			var frame := p.framebuffer.surface.image
			check(top != null and top.image.get_size() == Vector2i(640, 60)
				and frame.get_region(Rect2i(112, 0, 416, 45)).get_data() == top.image.get_region(Rect2i(112, 0, 416, 45)).get_data(),
				"sky top mask over perspective rain")
			check(bottom != null and bottom.image.get_size() == Vector2i(640, 60)
				and frame.get_region(Rect2i(0, 435, 640, 45)).get_data() == bottom.image.get_region(Rect2i(0, 15, 640, 45)).get_data(),
				"sky bottom mask includes right-hand logo")
			var crop := Rect2i(100, 100, 440, 280)
			var cloudy := sr.load_surface("EvBG/srbg365")
			var actual := p.framebuffer.surface.image.get_region(crop)
			# Image metrics are in byte units. Streaks brighten isolated
			# pixels by 32; using a different sky changes the entire crop.
			check(cloudy != null and actual.compute_image_metrics(cloudy.image.get_region(crop), false).mean < 2.0,
				"sky crop must be close to cloudy dusk art")
			if not sky.is_empty():
				check(sky != actual.get_data(), "rain must animate over the sky")
			sky = actual.get_data()
			sky_samples += 1
	check(sky_samples == 2, "scheduler must visit both sky checkpoints")
	print("Hy original Start sky samples=", sky_samples, " first wait PC=", vm.pc)
	check(vm.pc == 134 and vm.waiting_click and vm.novel_mode and vm.active_bg == 1585,
		"original A01 first wait retains the packed code")
	var art := UrgalSurface.from_bytes(p.vfs.read_bytes("EvBG/srbg585"))
	if art == null:
		check(false, "original letter asset")
	else:
		var image := p.framebuffer.surface.image
		for point in [Vector2i(321, 96), Vector2i(112, 339), Vector2i(516, 308), Vector2i(606, 410),
				Vector2i(125, 15), Vector2i(540, 468)]:
			var word := _word(art.image.get_pixelv(point))
			check(word != 0 and _word(image.get_pixelv(point)) == ((word & 0xf7de) >> 1),
				"letter art and native steady tone at %s" % point)
	var ui := sr._avg_panels()
	check(not ui.tree.visible("DateWin") and not ui.tree.visible("TimeWin"), "calendar absent at letter wait")
	check(p.system_data.is_cg_unlocked(85), "resolved CG 585 unlocks its own bit, not 1585")
	_wet_room_replay(p)
	# Opening SideWin does not start either side. A submitted Al Fine must
	# retain that choice through preparation rather than defaulting to Da Capo.
	p.system_data.set_global_flag(0x3D, true)
	p.enter_title()
	check(p.handle_logical_click(sr.title_rect("start").get_center()) == "open_side" and p.app_state == p.AppState.TITLE, "selector stays interactive")
	check(p.handle_logical_click(sr.title_rect("alfine", "side").get_center()) == "start_alfine", "confirmed Al Fine")
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_title_entry(p)
		and p.avg_current_script == "scr0109", "SideWin entry keeps the selected route")
	p.audio_mgr.stop_all()
	# Keep the players alive while the dummy mixer releases stopped WAV playbacks.
	await create_timer(0.50).timeout
	p.free()
	await process_frame
