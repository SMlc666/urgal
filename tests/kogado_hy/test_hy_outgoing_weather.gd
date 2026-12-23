extends SceneTree
## Asset-free production opcode/bank/pixel regression. Not native images.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const RetainedWeather := preload("res://engines/kogado_hy/hy_retained_window_weather.gd")
const OLD_PANE := Rect2i(8, 64, 192, 300)
const NEW_PANE := Rect2i(405, 64, 227, 300)
const OLD_RGB := Color8(61, 88, 113)
const NEW_RGB := Color8(26, 39, 55)
const ACTOR := Vector2i(140, 185)
const MARK := Vector2i(140, 184)
const EYE := Vector2i(141, 185)
const FEATHER := Vector2i(142, 185)
const TOP := Vector2i(25, 5)
const BOTTOM := Vector2i(25, 475)
var failures := 0

class CountingFrames extends UrgalFramebuffer:
	var submitted := 0
	func present() -> void:
		super.present()
		submitted += 1

class Source extends RefCounted:
	var entries := {
		"EyeAnime.csv": "#,#,#,#,!\n*,actor,x,y,\n#,1,21,185,\n".to_utf8_buffer(),
		"FeaAnime.csv": "#,#,#,#,!\n*,actor,x,y,\n#,1,22,185,\n".to_utf8_buffer(),
	}
	func has_entry(path: String) -> bool:
		return entries.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return entries.get(path, PackedByteArray())

class ConstantWeather extends HyRainEffect.WindowRandom:
	var calls := 0
	func below(bound: int, _mask: int) -> int:
		calls += 1
		return 14 if bound == 640 else 152


func _unmasked_no_visible_change() -> void:
	var rain := HyRainEffect.new(0, true)
	var gen := ConstantWeather.new()
	rain._window_rng = gen
	rain.x.fill(19)
	rain.y.fill(241)
	for kind in ["white", "saturated-columns", "missing-geometry"]:
		var width := 639 if kind == "missing-geometry" else 640
		var target := UrgalSurface.new(width, 480, Color.WHITE)
		if kind != "white":
			target.image.fill_rect(Rect2i(301, 0, width - 301, 480), Color.BLACK)
		var bank := RetainedWeather.new(rain, null, 4, kind != "white")
		bank.base = target.image.duplicate()
		bank.record(target)
		var pixels := target.image.get_data()
		var calls_before := gen.calls
		need(not bank.advance(target, 1) and gen.calls == calls_before,
			"one retained tick performs neither a raster write nor RNG: " + kind)
		need(not bank.advance(target, 1) and gen.calls == calls_before + 256
			and target.image.get_data() == pixels,
			"no-color-change old bank still consumes its native field even on unpaintable geometry: " + kind)
		if kind == "saturated-columns":
			need(not bank.advance(target, 2) and gen.calls == calls_before + 512,
				"identical nonzero field still advances RNG without a redundant repair")


func _independent_unmasked(target: UrgalSurface, bank: HyRainEffect, tier: int) -> void:
	for i in range(int((tier + 1) * 128 / 5)):
		var x := bank.x[i]
		if x < 0 or x >= 640:
			continue
		for y in range(maxi(bank.y[i], 0), mini(480, bank.y[i] + 241)):
			var c := target.image.get_pixel(x, y)
			target.image.set_pixel(x, y, Color8(mini(255, c.r8 + 32), mini(255, c.g8 + 32),
				mini(255, c.b8 + 32), c.a8))


func _initialize() -> void:
	call_deferred("_run")

func need(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)

func _rain_source(rgb: Color, pane: Rect2i, power := 96) -> UrgalSurface:
	var out := UrgalSurface.new(640, 480, Color8(rgb.r8, rgb.g8, rgb.b8, 0))
	out.image.fill_rect(pane, Color8(rgb.r8, rgb.g8, rgb.b8, power))
	return out

func _player() -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		return null
	p.set_process(false)
	var old := p.framebuffer
	p.framebuffer = CountingFrames.new()
	p.add_child(p.framebuffer)
	old.free()
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.engine.profile = SrTitleProfile.new()
	p.engine.vm = SR01ScriptVM.new()
	p.engine.vm.stage_command.connect(p._on_vm_stage)
	p.app_state = p.AppState.AVG
	p.avg_mes_visible = false
	var vm := p.engine.vm
	vm.screen_fx1 = false
	vm.screen_fx2 = true
	vm.time_hour = 18
	vm.time_minute = 0
	vm.rain_level = 0
	return p

func _apply_stage(vm: SR01ScriptVM, bg: int, selector: int, chars: Array) -> bool:
	vm.waiting_click = false
	vm.pending_chars.assign(chars)
	vm.code = PackedByteArray([0x62, 0, 0x49, 0])
	vm.pc = 0
	vm.stack.assign([bg, selector])
	return vm.step() and vm.pc == 2 and vm.stack.is_empty()

func _partition(a: Image, b: Image) -> Array[int]:
	var first := a.get_data()
	var next := b.get_data()
	var out: Array[int] = [0, 0, 0]
	for y in 480:
		for x in 640:
			var i := (y * 640 + x) * 4
			if first[i] == next[i] and first[i + 1] == next[i + 1] and first[i + 2] == next[i + 2] \
					and first[i + 3] == next[i + 3]:
				continue
			var pos := Vector2i(x, y)
			out[0 if OLD_PANE.has_point(pos) else (1 if NEW_PANE.has_point(pos) else 2)] += 1
	return out

func _synthetic_case(simple: bool, wet_new: bool, outgoing_wet: bool = true,
		mode := "full", samples: Array[PackedByteArray] = [], unmasked := false) -> Dictionary:
	var p := _player()
	if p == null:
		need(false, "isolated player")
		return {}
	var sr := p.surface_renderer
	var vm := p.engine.vm
	var old := _rain_source(OLD_RGB, OLD_PANE, 7 if mode == "zero-power" else 96) \
		if outgoing_wet and not unmasked else UrgalSurface.new(640, 480, OLD_RGB)
	if unmasked:
		# Inject exact proven no-cover class, not inferred opacity; actual
		# decoded BMP/JPEG provenance is covered by test_hy_unmasked_weather.
		old.set_meta(&"hy_has_no_weather_cover", true)
	var new := _rain_source(NEW_RGB, NEW_PANE) if wet_new else UrgalSurface.new(640, 480, NEW_RGB)
	var old_bytes := old.image.get_data()
	var new_bytes := new.image.get_data()
	sr._surface_cache["EvBG/srbg265" if outgoing_wet else "EvBG/srbg261"] = old
	sr._surface_cache["EvBG/srbg275" if wet_new else "EvBG/srbg271"] = new
	var rule := UrgalSurface.new(640, 480, Color.BLACK)
	# On rule ticks 1 and 2, weight is exactly 0 throughout OLD_PANE,
	# exactly 128 throughout NEW_PANE. Fade progress cannot explain a delta.
	rule.image.fill_rect(NEW_PANE, Color.WHITE)
	sr._surface_cache["SR/FadeMask02_LucasR"] = rule
	sr._surface_cache["SR/StageMaskT"] = UrgalSurface.new(640, 14, Color.NAVY_BLUE)
	sr._surface_cache["SR/StageMaskB"] = UrgalSurface.new(640, 14, Color.DARK_GREEN)
	sr._surface_cache["SR/CalTimeNum"] = UrgalSurface.new(22, 260, Color.CRIMSON)
	sr._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, Color.YELLOW)
	var actor := UrgalSurface.new(400, 480, Color.TRANSPARENT)
	actor.image.fill_rect(Rect2i(8, ACTOR.y + 7, 180, 6), Color8(251, 3, 14, 123))
	actor.image.set_pixel(20, ACTOR.y, Color.MAGENTA)
	sr._surface_cache["EvCG/srchr001"] = actor
	p.vfs.mount_provider("EvCG", Source.new())
	sr._surface_cache["EvCG/sreye001.png"] = UrgalSurface.new(1, 3, Color.GOLD)
	sr._surface_cache["EvCG/srfea001.png"] = UrgalSurface.new(1, 3, Color.PURPLE)
	vm.place_id = 2 if outgoing_wet else 0
	var from_bg := 260 if unmasked else 1260
	need(_apply_stage(vm, from_bg, 0, [-1, 1, -1]) and not vm.waiting_stage, "real cut enters outgoing stage")
	p._render_current_state()
	if mode == "zero-power":
		need(sr._window_weather_mask == null, "alpha 7 has zero Type 5 lift")
	elif outgoing_wet:
		need((sr._window_weather_unmasked if unmasked else sr._window_weather_mask == old.image)
			and not vm.rain_active, "bound Type5 is independent of opcode rain")
		sr._window_weather.x.fill(-1)
		sr._window_weather.y.fill(-1)
		sr._window_weather.x[0] = MARK.x
		sr._window_weather.y[0] = 0
		p._render_current_state()
		need(_pixel(p, MARK) == (Color8(93, 120, 145) if unmasked else Color8(73, 100, 125)),
			"outgoing exact streak exists at initial pane pixel")
	p.config_state.effect_mode = int(simple)
	vm.place_id = 2 if wet_new else 0
	var target_bg := from_bg if mode == "same" else 1270
	var started: bool
	if mode == "actor-only":
		# The port still routes this selector through a generic stage effect,
		# but opcode 0x65's native actor branch cannot retain WeatherBack.
		vm.waiting_click = false
		vm.pending_bg = target_bg
		vm.code = PackedByteArray([0x65, 0, 0x49, 0])
		vm.pc = 0
		vm.stack.assign([-1, 1, 4])
		started = vm.step()
	else:
		started = _apply_stage(vm, target_bg, 4, [-1, -1, -1])
	need(started and vm.waiting_stage and sr.is_transition_active(), "real stage opcode starts the rule wait")
	var should_retain := not simple and outgoing_wet and mode in ["full", "no-retention"]
	need((sr._retained_weather != null) == should_retain, "retain only wet, changing full stage in Normal")
	if should_retain:
		need(sr._retained_weather.particles.x == sr._window_weather.x and
			sr._retained_weather.particles.y == sr._window_weather.y and
			sr._retained_weather.particles.tick_counter == sr._window_weather.tick_counter,
			"retained bank starts from the exact old particle coordinates and counter")
	if mode == "no-retention":
		# Isolate the first bank-0 regeneration with the same initial shared RNG.
		sr._retained_weather = null
		should_retain = false
	p._render_current_state()
	p._process(1.0 / 30.0)
	need(vm.pc == 2 and vm.waiting_stage, "before terminal: no authored wait skips the fade")
	var tick_one := p.framebuffer.surface.image.duplicate() as Image
	var time_rect := sr._avg_panels().tree.rect("TimeWin")
	var colon := sr._avg_panels().tree.rect("TimeSep").position
	need(tick_one.get_pixelv(colon) == Color.YELLOW, "live UI clock paints above retained transition")
	need(tick_one.get_pixelv(ACTOR) == Color.MAGENTA and tick_one.get_pixelv(EYE) == Color.GOLD \
		and tick_one.get_pixelv(FEATHER) == Color.PURPLE and tick_one.get_pixelv(TOP) == Color.NAVY_BLUE \
		and tick_one.get_pixelv(BOTTOM) == Color.DARK_GREEN, "old actor/eye/feather and stage masks remain above outgoing pane")
	var previous_source := sr._prev_stage_surface.image.get_data()
	var script_rng := sr.rain_effect.x.duplicate()
	need(not sr.advance_window_weather(0.0, simple), "zero delivered ticks cannot advance either bank")
	if mode == "injected":
		# Synthetic positive control, not an application or native behavior:
		# move one known old-only bright pixel without touching the rule.
		var old_canvas := sr._prev_stage_surface.image
		old_canvas.set_pixelv(MARK, OLD_RGB)
		old_canvas.set_pixelv(MARK + Vector2i.LEFT, Color8(73, 100, 125))
	p._process(1.0 / 30.0)
	need(vm.pc == 2 and vm.waiting_stage, "both samples anchored inside the same rule transition")
	var tick_two := p.framebuffer.surface.image.duplicate() as Image
	var partition := _partition(tick_one, tick_two)
	need(tick_one.get_region(time_rect).get_data() == tick_two.get_region(time_rect).get_data(),
		"the complete live clock ROI is unchanged between both weather phases")
	if mode in ["full", "no-retention"] and wet_new and outgoing_wet and not simple:
		samples.append(tick_one.get_region(NEW_PANE).get_data())
		samples.append(tick_two.get_region(NEW_PANE).get_data())
	need(tick_two.get_pixelv(ACTOR) == Color.MAGENTA and tick_two.get_pixelv(EYE) == Color.GOLD \
		and tick_two.get_pixelv(FEATHER) == Color.PURPLE and tick_two.get_pixelv(TOP) == Color.NAVY_BLUE \
		and tick_two.get_pixelv(BOTTOM) == Color.DARK_GREEN, "actor/eye/feather and masks remain invariant")
	if not unmasked:
		need(partition[2] == 0, "any changed pixel must belong to one of the synthetic weather panes")
	need(not vm.rain_active and sr.rain_effect.x == script_rng,
		"retained Type5 movement never starts or spends the script's rain particles")
	need(old.image.get_data() == old_bytes and new.image.get_data() == new_bytes, "color/mask source images stay immutable")
	var outgoing_source_changed := previous_source != sr._prev_stage_surface.image.get_data()
	if unmasked and should_retain:
		need(outgoing_source_changed, "no-cover old-only color changes inside the actual rule transition")
	var damaged := 0
	if should_retain:
		for i in sr._retained_weather._top.size():
			damaged += maxi(0, sr._retained_weather._bottom[i] - sr._retained_weather._top[i])
		need(damaged > 0 and damaged < (640 * 480 if unmasked else OLD_PANE.get_area()) / 8,
			"restore only sparse streak spans, not the complete old pane or old frame")
		var oracle := UrgalSurface.new(640, 480, OLD_RGB)
		if unmasked:
			need(sr._retained_weather._mask == null, "bank1 preserves the no-cover draw branch")
			_independent_unmasked(oracle, sr._retained_weather.particles, 0)
		else:
			sr._retained_weather.particles.render_masked_window(oracle, old.image, 0)
		oracle.blit_alpha(sr._surface_cache["SR/StageMaskT"], Rect2i(), Vector2i.ZERO)
		oracle.blit_alpha(sr._surface_cache["SR/StageMaskB"], Rect2i(), Vector2i(0, 466))
		oracle.blit_alpha(actor, Rect2i(), Vector2i(120, 0))
		oracle.blit_alpha(sr._surface_cache["EvCG/sreye001.png"], Rect2i(0, 0, 1, 1), EYE)
		oracle.blit_alpha(sr._surface_cache["EvCG/srfea001.png"], Rect2i(0, 0, 1, 1), FEATHER)
		need(oracle.image.get_data() == sr._prev_stage_surface.image.get_data(),
			"sparse old-bank damage matches complete repaint with partial-alpha actor and exact atlas cells")
	var old_owner: HyRainEffect = sr._retained_weather.particles if should_retain else null
	var preterminal_x := old_owner.x.duplicate() if old_owner != null else PackedInt32Array()
	p._process(30.0 / 30.0)
	if old_owner != null and unmasked:
		need(old_owner.x != preterminal_x, "old bank spends its terminal delivery before kernel14 releases it")
	need(vm.pc == 4 and vm.waiting_click and not vm.waiting_stage and not sr.is_transition_active(),
		"clean stage terminal resumes the same next VM wait")
	need(sr._retained_weather == null, "terminal releases the retained weather bank")
	p._process(0.0)
	if not wet_new:
		need(_pixel(p, MARK) == NEW_RGB and _pixel(p, ACTOR) == NEW_RGB, "dry terminal has only the new stage; no stale actor or rain")
		var uploads: int = p.framebuffer.submitted
		p._process(1.0)
		need(p.framebuffer.submitted == uploads, "dry terminal has no stale weather redraw")
	p.free()
	return {"old": partition[0], "new": partition[1], "old_source_changed": outgoing_source_changed,
		"replaced_old_pixels": damaged}

func _uniform_stage_boundary(unmasked: bool, selector: int, mode := "full") -> void:
	var p := _player()
	if p == null:
		need(false, "isolated uniform player")
		return
	var sr := p.surface_renderer
	var vm := p.engine.vm
	var old := UrgalSurface.new(640, 480, OLD_RGB) if unmasked else _rain_source(OLD_RGB, OLD_PANE)
	if unmasked:
		old.set_meta(&"hy_has_no_weather_cover", true)
	sr._surface_cache["EvBG/srbg265"] = old
	sr._surface_cache["EvBG/srbg271"] = UrgalSurface.new(640, 480, NEW_RGB)
	sr._surface_cache[HyOriginalLayout.get_fade_mask_path(9)] = UrgalSurface.new(640, 480, Color.GRAY)
	var actor := UrgalSurface.new(400, 480, Color.TRANSPARENT)
	actor.image.fill_rect(Rect2i(8, ACTOR.y + 7, 180, 6), Color8(251, 3, 14, 123))
	sr._surface_cache["EvCG/srchr001"] = actor
	vm.place_id = 2
	need(_apply_stage(vm, 260, 0, [-1, 1, -1]), "uniform control starts on a wet scene")
	p._render_current_state()
	sr._window_weather.x.fill(-1)
	sr._window_weather.y.fill(-1)
	sr._window_weather.x[0] = MARK.x
	sr._window_weather.y[0] = 0
	sr._window_weather.tick_counter = 0
	p._render_current_state()
	p.config_state.effect_mode = int(mode == "simple")
	vm.place_id = 2 if mode == "same" else 0
	var started: bool
	if mode == "actor-only":
		vm.waiting_click = false
		vm.pending_bg = 1270
		vm.code = PackedByteArray([0x65, 0, 0x49, 0])
		vm.pc = 0
		vm.stack.assign([-1, 1, selector])
		started = vm.step()
	else:
		started = _apply_stage(vm, 260 if mode == "same" else 1270, selector, [-1, -1, -1])
	need(started, "uniform control executes the exact stage opcode")
	var supported := selector in [2, 3] and mode == "full"
	if selector == 21:
		need(sr.is_transition_active() and sr._stage_effect.kernel == 13, "StripesB control really starts its own kernel")
	need((sr._retained_weather != null) == supported, "uniform retained weather eligibility: %d %s" % [selector, mode])
	if not supported or sr._retained_weather == null:
		p.free()
		return
	need((sr._retained_weather._mask == null) == unmasked, "retained uniform follows the original mask allocation")
	var frozen_old := sr._prev_stage_surface.image.get_data()
	var span := p.engine.profile.stage_transition(selector).ticks
	var sample := span / 4
	p._process(float(sample) / 30.0)
	need(sr.is_transition_active() and vm.waiting_stage and vm.pc == 2
		and sr._prev_stage_surface.image.get_data() != frozen_old,
		"uniform interior retains the moving weather before releasing dispatch")
	var oracle := UrgalSurface.new(640, 480, OLD_RGB)
	var bank := sr._retained_weather
	if unmasked:
		_independent_unmasked(oracle, bank.particles, 0)
	else:
		bank.particles.render_masked_window(oracle, old.image, 0)
	oracle.blit_alpha(actor, Rect2i(), Vector2i(120, 0))
	var weight := roundi(sr._transition_progress * 128.0)
	var live := HySurfaceRenderer.crossfade(oracle.image.get_data(),
		sr._next_stage_surface.image.get_data(), weight, null)
	var frozen := HySurfaceRenderer.crossfade(frozen_old, sr._next_stage_surface.image.get_data(), weight, null)
	need(oracle.image.get_data() == sr._prev_stage_surface.image.get_data(),
		"uniform sparse repaint equals a whole old-stage rebuild with a partially transparent actor")
	var pane := Rect2i(8, 100, 192, 200)
	var actual := p.framebuffer.surface.image.get_region(pane).get_data()
	var expected := Image.create_from_data(640, 480, false, Image.FORMAT_RGBA8, live).get_region(pane).get_data()
	var negative := Image.create_from_data(640, 480, false, Image.FORMAT_RGBA8, frozen).get_region(pane).get_data()
	need(actual == expected and actual != negative, "actual uniform pane equals fresh live composition, not frozen")
	p._process(float(span - sample) / 30.0)
	need(sr._retained_weather == null, "uniform terminal clears the bank before clean target paint")
	if selector == 2:
		need(span == 16 and not sr.is_transition_active() and vm.waiting_click
			and not vm.waiting_stage and vm.pc == 4 and _pixel(p, MARK) == NEW_RGB,
			"kernel 1 draws its clean 16-tick target and preserves existing next-wait behavior")
		p.free()
		return
	need(span == 32 and not sr.is_transition_active() and vm.waiting_stage and vm.pc == 2
		and _pixel(p, MARK) == NEW_RGB, "dry uniform target presents before the Stage wait releases")
	p._process(1.0 / 30.0)
	need(not vm.waiting_stage and vm.pause_phase == SR01ScriptVM.Pause.RELEASED and vm.pc == 2
		and _pixel(p, MARK) == NEW_RGB, "release tick will not dispatch or draw stale old rain")
	p._process(1.0 / 30.0)
	need(vm.waiting_click and vm.pc == 4 and _pixel(p, MARK) == NEW_RGB,
		"following tick dispatches the same wait without stale rain")
	p.free()


func _blend_delivery_program(selector: int) -> PackedByteArray:
	# Real script flow: wet room / old actor, wait, dry room / clear actor,
	# wait. No calendar layer to explain a same-fade-phase submission.
	var body := PackedByteArray()
	for op in [[0x87, [1]], [0x89, [1]], [0x72, [1800]], [0x76, [2]], [0x5f, [1, 1]],
			[0x62, [1260, 0]], [0x49, []], [0x76, [0]], [0x60, [1]], [0x62, [1270, selector]], [0x49, []]]:
		for value: int in op[1]:
			var at := body.size()
			body.resize(at + 6)
			body.encode_u16(at, 0x01)
			body.encode_s32(at + 2, value)
		body.append_array(PackedByteArray([op[0], 0]))
	var data := "SR01".to_ascii_buffer()
	data.resize(66)
	data.encode_u32(8, 1)
	data.encode_u32(28, 52)
	data.encode_u32(32, 14 + body.size())
	data.encode_u32(36, 1)
	data.encode_u32(40, 66 + body.size())
	data.encode_u32(52, 14 + body.size())
	data.encode_u16(56, 2)
	data.encode_u32(60, body.size())
	data[64] = 97
	data.append_array(body)
	return data


func _blend_delivery_frames(selector: int, simple: bool) -> void:
	var p := _player()
	if p == null:
		need(false, "isolated normal-input transition fixture")
		return
	var sr := p.surface_renderer
	var vm := p.engine.vm
	var fb := p.framebuffer
	fb.set_anchors_preset(Control.PRESET_TOP_LEFT)
	fb.position = Vector2.ZERO
	fb.size = Vector2(640, 480)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.config_state.effect_mode = int(simple)
	var rule := UrgalSurface.new(640, 480, Color.GRAY)
	rule.image.fill_rect(OLD_PANE, Color.BLACK)
	rule.image.fill_rect(NEW_PANE, Color.WHITE)
	sr._surface_cache["SR/FadeMask02_LucasR"] = rule
	sr._surface_cache["EvBG/srbg265"] = _rain_source(OLD_RGB, OLD_PANE)
	sr._surface_cache["EvBG/srbg271"] = UrgalSurface.new(640, 480, NEW_RGB)
	var actor := UrgalSurface.new(400, 480, Color.TRANSPARENT)
	actor.image.set_pixel(20, ACTOR.y, Color.MAGENTA)
	sr._surface_cache["EvCG/srchr001"] = actor
	sr._surface_cache["EvCG/sreye001.png"] = UrgalSurface.new(1, 3, Color.GOLD)
	sr._surface_cache["EvCG/srfea001.png"] = UrgalSurface.new(1, 3, Color.PURPLE)
	p.vfs.mount_provider("EvCG", Source.new())
	var source := Source.new()
	source.entries["blend-delivery"] = _blend_delivery_program(selector)
	p.vfs.mount_provider("Script", source)
	need(p.start_new_game("blend-delivery") and vm.waiting_click and vm.active_bg == 1260
		and sr._window_weather_mask != null, "authored room enters through the ordinary story loader")
	# Warm up the live old bank. The retained rain clock should regenerate
	# on the first half tick *before* the new fade itself reaches phase one.
	p._process(1.0 / 30)
	p._process(1.0 / 60)
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = Vector2(570.5, 318.5)
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		root.push_input(e, true)
	need(vm.waiting_stage and vm.active_bg == 1270 and sr.is_transition_active()
		and (sr._retained_weather != null) == not simple, "real pointer begins the authored dry-stage barrier")
	if not sr.is_transition_active():
		p.free()
		return
	var pending := vm.pc
	var initial := fb.surface.image.get_region(OLD_PANE).get_data()
	var got: Array[int] = []
	var expected: Array[int] = []
	var delivery := [0]
	var capture := func(_seq: int, _ts: int, _im: Image) -> void: got.append(delivery[0])
	fb.canvas_submitted.connect(capture)
	p._process(0.0)
	for i in range(1, 13):
		delivery[0] = i
		p._process(1.0 / 60)
		need(vm.waiting_stage and vm.pc == pending and sr.is_transition_active(),
			"half-tick samples stay inside the same stage wait")
		need(is_equal_approx(sr._transition_progress * 32.0, float(i >> 1)), "fade phase only uses delivered Stage ticks")
		if i == 1:
			var moved := fb.surface.image.get_region(OLD_PANE).get_data() != initial
			need(moved == not simple, "phase zero renders live retained rain only in Normal")
			need(_pixel(p, ACTOR) == Color.MAGENTA and _pixel(p, EYE) == Color.GOLD and _pixel(p, FEATHER) == Color.PURPLE,
				"old opaque body/eye/feather stay above regenerated bank-1 rain")
		# At even half ticks the blend changes. Leftover rain time advances
		# bank 1 at odd half ticks and regenerates on 1, 5, 9 in Normal.
		if i % 2 == 0 or (not simple and i % 4 == 1):
			expected.append(i)
		delivery[0] = -i
		p._process(0.0)
	fb.canvas_submitted.disconnect(capture)
	need(got == expected, "actual intermediate CPU submissions %s, expected %s" % [got, expected])
	print("D02 phase delivery selector=", selector, " simple=", simple, ": ", got.size(), "/", expected.size())
	p._process(26.0 / 30)
	need(not sr.is_transition_active() and sr._retained_weather == null
		and _pixel(p, ACTOR) == NEW_RGB, "dry terminal cannot keep old actors or weather")
	if selector == 3 and not simple:
		need(vm.waiting_stage and vm.pc == pending, "ordinary uniform terminal paint still precedes release")
		p._process(1.0 / 30)
		need(not vm.waiting_stage and vm.pause_phase == SR01ScriptVM.Pause.RELEASED and vm.pc == pending,
			"uniform release cannot spend the successor barrier")
		p._process(1.0 / 30)
	need(vm.waiting_click and vm.pc == pending + 2, "the later authored wait is presented normally")
	p.free()


func _pixel(p: KogadoHyMainPlayer, point: Vector2i) -> Color:
	return p.framebuffer.surface.image.get_pixelv(point)

func _run() -> void:
	var port_normal := _synthetic_case(false, false)
	var port_simple := _synthetic_case(true, false)
	var live_new: Array[PackedByteArray] = []
	var solo_new: Array[PackedByteArray] = []
	var both_wet := _synthetic_case(false, true, true, "full", live_new)
	_synthetic_case(false, true, true, "no-retention", solo_new)
	need(live_new.size() == 2 and live_new == solo_new,
		"incoming-only pane has exactly the same RGBA at both phases with old weather on or off")
	var incoming_control := _synthetic_case(false, true, false)
	var both_simple := _synthetic_case(true, true)
	var old_pixel_control := _synthetic_case(true, false, true, "injected")
	var unchanged_stage := _synthetic_case(false, true, true, "same")
	var actor_only := _synthetic_case(false, false, true, "actor-only")
	var zero_power := _synthetic_case(false, false, true, "zero-power")
	need(not port_normal.is_empty(), "normal observations available")
	need(old_pixel_control == {"old": 2, "new": 0, "old_source_changed": true, "replaced_old_pixels": 0},
		"synthetic controlled old-only motion is detectable under the same rule")
	need(port_simple.get("old", -1) == 0 and not port_simple.get("old_source_changed", true), "Simple freezes old weather")
	need(both_simple.get("old", -1) == 0 and both_simple.get("new", -1) == 0, "Simple freezes both sources")
	need(incoming_control.get("old", -1) == 0 and incoming_control.get("new", 0) > 0, "incoming-only positive control can detect motion")
	need(both_wet.get("new", 0) > 0, "wet-to-wet keeps incoming source independently animated")
	need(port_normal.get("old", 0) > 0 and port_normal.get("new", -1) == 0
		and both_wet.get("old", 0) > 0, "outgoing and incoming wet banks regenerate independently")
	need(unchanged_stage.get("old", -1) == 0 and not unchanged_stage.get("old_source_changed", true)
		and actor_only.get("old", -1) == 0 and not actor_only.get("old_source_changed", true)
		and zero_power.get("old", -1) == 0 and not zero_power.get("old_source_changed", true),
		"same stage, actor-only selector, and no effective rain mask do not create outgoing motion")
	var old_no_cover := _synthetic_case(false, false, true, "full", [], true)
	var simple_no_cover := _synthetic_case(true, false, true, "full", [], true)
	var same_no_cover := _synthetic_case(false, true, true, "same", [], true)
	var actor_no_cover := _synthetic_case(false, false, true, "actor-only", [], true)
	var both_new: Array[PackedByteArray] = []
	var sole_new: Array[PackedByteArray] = []
	_synthetic_case(false, true, true, "full", both_new, true)
	_synthetic_case(false, true, true, "no-retention", sole_new, true)
	need(both_new.size() == 2 and both_new == sole_new,
		"same-phase incoming masked pixels remain exact with old no-cover active")
	need(old_no_cover.get("old", 0) > 0 and
		not simple_no_cover.get("old_source_changed", true)
		and not same_no_cover.get("old_source_changed", true)
		and not actor_no_cover.get("old_source_changed", true),
		"new retained no-cover path honors Simple, unchanged stage and actor-only scopes")
	_unmasked_no_visible_change()
	_uniform_stage_boundary(false, 3)
	_uniform_stage_boundary(true, 3)
	_uniform_stage_boundary(false, 2)
	_uniform_stage_boundary(true, 2)
	_uniform_stage_boundary(false, 21)
	_uniform_stage_boundary(false, 0, "cut")
	_uniform_stage_boundary(false, 3, "simple")
	_uniform_stage_boundary(false, 3, "same")
	_uniform_stage_boundary(false, 3, "actor-only")
	for selector in [3, 4]:
		for simple in [false, true]:
			_blend_delivery_frames(selector, simple)
	print("D02 PORT ONLY outgoing-no-cover=", old_no_cover, " simple-no-cover=", simple_no_cover)
	print("D02 PORT ONLY normal-wet-dry=", port_normal, " simple-wet-dry=", port_simple,
		" normal-wet-wet=", both_wet, " normal-dry-wet=", incoming_control, " simple-wet-wet=", both_simple,
		" injected-old-pixels=", old_pixel_control, " same-stage=", unchanged_stage, " actor-only=", actor_only, " zero-power=", zero_power)
	print("D02 native reference: NOT_RUN; synthetic control failures=", failures)
	quit(int(failures > 0))
