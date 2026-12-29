extends SceneTree
## Asset-free production viewport and framebuffer observations. Logical dt is
## supplied by this fixture; counts are texture submissions, not physical FPS.
const CanvasWindow := preload("res://tools/runtime_compare/drivers/owned_canvas_window.gd")
const FixtureLauncher := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const ChoiceFixture := preload("res://tests/kogado_hy/fixture_owned_choice.gd")
const OwnedPointer := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const TitleChannel := preload("res://tools/runtime_compare/drivers/hy_title_channel.gd")
const OwnedWire := preload("res://tests/generated_explorer_wire.gd")
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const AUTO_COLORS := [Color.RED, Color.BLUE, Color.GREEN, Color.YELLOW,
	Color.CYAN, Color.WHITE, Color.MAGENTA]
const POSE := Color8(43, 78, 101)
const POSE_2 := Color8(121, 69, 29)
const EYE_ORIGIN := Vector2i(312, 232)
const WING_ORIGIN := Vector2i(316, 238)
const ACTOR_GUARD := Vector2i(308, 231)
const ROOM_GUARD := Vector2i(282, 446)
const BASE_A := Color8(200, 120, 40)
const BASE_B := Color8(20, 60, 140)
const STAGE_GUARD := Color8(71, 92, 113)
const MARKS := [Vector2i(12, 10), Vector2i(14, 10), Vector2i(16, 10), Vector2i(18, 10)]
const ACTOR_EYES := [Color.YELLOW, Color.ORANGE_RED, Color.CYAN]
const OTHER_FEATHERS := [Color.SALMON, Color.AQUAMARINE, Color.VIOLET]
const PHASE_CHANNELS := ["eye", "feather"]
const PHASE_SCOPE := "hy_generated_actor"
const PASSIVE_SCOPE := "hy_generated_idle_actor"
const WEATHER_SCOPE := "hy_generated_idle_weather"
const WEATHER_CHANNELS := ["eye", "feather", "rain", "colon"]
# A narrow part of the generated wet pane. The authored window RNG gives
# it two visible streak intervals and dry endpoints during the fixed delivery.
const WEATHER_PANE := Rect2i(112, 80, 8, 140)
const WEATHER_RGB := Color8(100, 120, 248)
const IDLE_DELIVERIES := 24
const WEATHER_DELTA := 2.0 / 30.0
enum TimedWeather {NONE = 0, HEALTHY = 8, RAIN_LATE, COLON_LATE, OTHER_COLON,
	RAIN_LATE_OTHER_COLON, STALE}
const IDLE_PREFIX := "HY_GENERATED_IDLE_ACTOR_V1 "
const FEATHERS := [Color.RED, Color.GREEN, Color.BLUE]
var failures := 0


class PresentProbe extends UrgalFramebuffer:
	var submitted := 0
	func present() -> void:
		super.present()
		if surface != null and texture != null:
			submitted += 1


class Fixture extends RefCounted:
	var entries := {}
	func has_entry(path: String) -> bool:
		return entries.has(path)
	func read_entry(path: String) -> PackedByteArray:
		return entries.get(path, PackedByteArray())


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] == "--generated-hy-owned-idle-v1":
		call_deferred("_run_idle_channel", args.slice(1))
	else:
		call_deferred("_run")


func _need(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _new_player() -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		_need(false, "isolated player unavailable")
		return null
	p.set_process(false)
	var old := p.framebuffer
	p.framebuffer = PresentProbe.new()
	p.add_child(p.framebuffer)
	old.free()
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2.ZERO
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.resized.connect(p._forms.framebuffer_resized)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.engine.profile = SrTitleProfile.new()
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.app_state = p.AppState.AVG
	return p


func _click(pos: Vector2i, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = Vector2(pos) + Vector2(0.5, 0.5)
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	root.push_input(e, true)


func _click_config(p: KogadoHyMainPlayer, id: String) -> void:
	var target: Rect2i = p.system_ui_renderer.config_layout.rect(id)
	_need(target.has_area(), "Config has actual active rectangle: " + id)
	_click(target.get_center(), true)
	_click(target.get_center(), false)


func _at(p: KogadoHyMainPlayer, point: Vector2i) -> Color:
	return p.framebuffer.surface.image.get_pixelv(point)


func _install_auto(p: KogadoHyMainPlayer, frozen := false) -> Vector2i:
	var fs := Fixture.new()
	var art := UrgalSurface.new(17, 119, Color.TRANSPARENT)
	for i in AUTO_COLORS.size():
		var cell: Color = AUTO_COLORS[2 if frozen and i in [3, 4] else i]
		art.fill_rect(Rect2i(0, i * 17, 17, 17), cell)
	fs.entries["MesAuto"] = art.image.save_png_to_buffer()
	p.vfs.mount_provider("SR", fs)
	p.engine.vm.message_visible = true
	# An idle VM is intentional here: sample only the selected button
	# animation; never mix it up with the separately scheduled AUTO click.
	p._render_current_state()
	var pos := p.surface_renderer.subwin_rect("MesAuto").get_center()
	_click(pos, true)
	_need(not p.avg_auto_mode, "Auto activation requires release")
	_click(pos, false)
	_need(p.avg_auto_mode and _at(p, pos) == AUTO_COLORS[2], "actual Window ingress starts Auto at first selected cell")
	return pos


func _auto_trace(deltas: Array[float], frozen := false) -> Dictionary:
	var p := _new_player()
	if p == null:
		return {}
	var pos := _install_auto(p, frozen)
	var pc := p.engine.vm.pc
	var guard := _at(p, pos + Vector2i(18, 0))
	var colors: Array[Color] = [_at(p, pos)]
	var ticks: Array[int] = [0]
	var uploads: Array[int] = []
	var guard_stable := true
	for dt in deltas:
		var before: int = p.framebuffer.submitted
		p._process(dt)
		uploads.append(p.framebuffer.submitted - before)
		colors.append(_at(p, pos))
		ticks.append(p.build_avg_render_state().auto_anim_tick)
		guard_stable = guard_stable and _at(p, pos + Vector2i(18, 0)) == guard
	var result := {"colors": colors, "ticks": ticks, "uploads": uploads,
		"guard_stable": guard_stable and p.engine.vm.pc == pc}
	p.free()
	return result


func _has_auto_roundtrip(trace: Dictionary) -> bool:
	var collapsed: Array[Color] = []
	for c: Color in trace.get("colors", []):
		if collapsed.is_empty() or collapsed[-1] != c:
			collapsed.append(c)
	return collapsed == [Color.GREEN, Color.YELLOW, Color.CYAN, Color.YELLOW, Color.GREEN]


func _auto() -> void:
	for hz in [30, 60, 120]:
		var deltas: Array[float] = []
		for i in int(hz * 0.4):
			deltas.append(1.0 / hz + (0.000001 if i == 0 else 0.0))
		var t := _auto_trace(deltas)
		if t.is_empty():
			continue
		var cadence_correct := true
		var elapsed := 0.0
		for i in deltas.size():
			elapsed += deltas[i]
			var phase := floori(elapsed * 30.0 + 0.000001)
			var expected := int([2, 3, 4, 3][(phase / 3) % 4])
			cadence_correct = cadence_correct and t.ticks[i + 1] == phase and t.colors[i + 1] == AUTO_COLORS[expected]
		_need(cadence_correct and _has_auto_roundtrip(t) and t.guard_stable,
			"Auto observes all four atlas steps and stable neighbor at %d Hz" % hz)
		_need(t.uploads.max() <= 1 and t.uploads.count(1) == 4,
			"Auto submits 4 tile changes in 0.4 s, not 12 logical ticks, at %d Hz" % hz)
		if hz == 60:
			var mutant := _auto_trace(deltas, true)
			_need(mutant.colors.front() == t.colors.front() and mutant.colors.back() == t.colors.back()
				and mutant.ticks == t.ticks and mutant.guard_stable and not _has_auto_roundtrip(mutant),
				"same endpoints and logical phases cannot hide a frozen Auto raster")

	var stall := _auto_trace([0.15, 0.05, 0.0, 0.01, 0.09])
	_need(stall.get("ticks", []) == [0, 4, 6, 6, 6, 9]
		and stall.get("colors", []) == [Color.GREEN, Color.YELLOW, Color.CYAN, Color.CYAN, Color.CYAN, Color.YELLOW]
		and stall.get("uploads", []) == [1, 1, 0, 0, 1] and stall.get("guard_stable", false),
		"150 ms stall lands at phase 4 and next color at 200 ms; no expired work on zero-delta frames")
	var full_period := _auto_trace([0.4, 0.0, 1.0 / 60.0, 5.0 / 60.0])
	_need(full_period.get("ticks", []) == [0, 12, 12, 12, 15]
		and full_period.get("uploads", []) == [0, 0, 0, 1]
		and full_period.get("colors", []) == [Color.GREEN, Color.GREEN, Color.GREEN, Color.GREEN, Color.YELLOW],
		"whole animation period returns to the same tile without repaint or debt")
	_auto_unpainted_controls()
	_legacy_skip_cadence()
	_auto_during_timer()
	_auto_host_cap_controls()


func _auto_host_cap_controls() -> void:
	const DeliveryClock := preload("res://engines/kogado_hy/hy_auto_delivery_clock.gd")
	# Exact 10 ms physics periods, not sleep jitter.
	var cases := [
		[220000, 21, 308, 100, 8, 99, 0.080, 40000.0],
		[189999, 21, 308, 100, 8, 99, 0.080, 0.0],
		[190000, 21, 308, 100, 8, 99, 0.080, 0.0],
		[190001, 21, 308, 100, 8, 99, 0.080, 10000.0],
		[280000, 21, 308, 100, 8, 99, 0.080, 100000.0],
		[280001, 21, 308, 100, 8, 99, 0.080, 0.0],
		[220000, 22, 308, 100, 8, 99, 0.080, 0.0],
		[220000, 21, 307, 100, 8, 99, 0.080, 0.0],
		[220000, 21, 309, 100, 8, 99, 0.080, 0.0],
		[220000, 21, 308, 120, 8, 99, 0.080, 0.0],
		[220000, 21, 309, 100, 9, 99, 0.080, 0.0],
		[220000, 21, 308, 100, 8, 98, 0.080, 0.0],
		[99999, 21, 308, 100, 8, 99, 0.080, 0.0],
	]
	for i in cases.size():
		var c: Array = cases[i]
		var delivery := DeliveryClock.new()
		_need(delivery.observe(100000, 20, 300, 100, 8, 99, 0.01) == 0.0,
			"first Auto dispatch is not a host stall")
		_need(delivery.observe(c[0], c[1], c[2], c[3], c[4], c[5], c[6]) == c[7],
			"Auto-only omitted physics budget case %d" % i)
	var delivery := DeliveryClock.new()
	delivery.observe(100000, 20, 300, 100, 8, 99, 0.01)
	delivery.invalidate()
	_need(delivery.observe(220000, 21, 308, 100, 8, 99, 0.080) == 0.0,
		"focus/ownership invalidation must not span a capped gap")

	var p := _new_player()
	if p == null:
		return
	var pos := _install_auto(p)
	p._process(2.0 / 30.0 + 0.012)
	var shared_tick := p.avg_anim_tick
	var uploads: int = p.framebuffer.submitted
	p._auto_recovered_usec = 16666.666667
	p._process(0.010)
	_need(p.avg_anim_tick == shared_tick and p.build_avg_render_state().auto_anim_tick == 3
		and _at(p, pos) == Color.YELLOW and p.framebuffer.submitted == uploads + 1,
		"Auto fractional carry dirties the final atlas tile without a shared tick")
	var retained := p._auto_recovered_usec
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.avg_menu_open = true
	p.avg_menu_open = false
	_need(p._auto_recovered_usec == retained, "reacquiring a screen does not rewind Auto phase")
	p.avg_auto_mode = true
	_need(p._auto_recovered_usec == retained, "reselecting same state must not reset Auto phase")
	p.avg_auto_mode = false
	p.avg_auto_mode = true
	_need(p._auto_recovered_usec == 0.0 and p.build_avg_render_state().auto_anim_tick == 0,
		"an actual Auto toggle starts a new atlas phase")
	p.free()


func _auto_unpainted_controls() -> void:
	for kind in ["hidden", "novel", "invalid_atlas", "one_tile", "disabled"]:
		var p := _new_player()
		if p == null:
			return
		var pos := _install_auto(p)
		match kind:
			"hidden":
				p.avg_mes_visible = false
			"novel":
				p.engine.vm.novel_mode = true
			"invalid_atlas":
				# The explicit filename precedes the fallback provider stem.
				p.surface_renderer._surface_cache["SR/MesAuto.png"] = UrgalSurface.new(5, 5)
			"disabled":
				p.surface_renderer._avg_panels().tree.set_state("MesAuto", {"enabled": false})
			"one_tile":
				var panels := p.surface_renderer._avg_panels()
				panels.tree._nodes["MesAuto"].props["PatSelected"] = 1
		p._render_current_state()
		var painted := _at(p, pos)
		var submitted: int = p.framebuffer.submitted
		p._process(0.15)
		_need(p.framebuffer.submitted == submitted and _at(p, pos) == painted,
			"no animation upload for " + kind)
		if kind in ["hidden", "novel"]:
			_need(p.build_avg_render_state().auto_anim_tick == 0, "phase pauses without visible MesWin: " + kind)
			p.avg_mes_visible = true
			p.engine.vm.novel_mode = false
			p._render_current_state()
			_need(_at(p, pos) == Color.GREEN, "restored indicator starts at retained tile")
			p._process(0.1)
			_need(_at(p, pos) == Color.YELLOW, "restored indicator resumes on logical clock")
		p.free()


func _legacy_skip_cadence() -> void:
	var p := _new_player()
	if p == null:
		return
	_install_auto(p)
	var atlas := UrgalSurface.new(16, 68, Color.RED)
	atlas.fill_rect(Rect2i(0, 3 * 17, 16, 17), Color.BLUE)
	p.surface_renderer._surface_cache["SR/MesSkip"] = atlas
	var pos := p.surface_renderer.subwin_rect("MesSkip").get_center()
	_click(pos, true)
	_click(pos, false)
	_need(p.avg_skip_mode and not p.avg_auto_mode and _at(p, pos) == Color.RED,
		"real input selects legacy Skip's first tile without inheriting Auto selection")
	var uploaded: int = p.framebuffer.submitted
	p._process(0.15)
	_need(p.framebuffer.submitted == uploaded + 1 and _at(p, pos) == Color.BLUE,
		"legacy four-block Skip dirties on its effective shared-clock tile")
	p._process(0.0)
	_need(p.framebuffer.submitted == uploaded + 1 and _at(p, pos) == Color.BLUE,
		"legacy Skip has no second redraw from previous elapsed time")
	p.free()


func _auto_during_timer() -> void:
	var p := _new_player()
	if p == null:
		return
	var pos := _install_auto(p)
	var vm := p.engine.vm
	vm.pause_phase = SR01ScriptVM.Pause.TIMER
	vm.pause_ticks = 30
	vm.wait_timer_ms = 1000
	var uploaded: int = p.framebuffer.submitted
	p._process(0.15)
	_need(p.build_avg_render_state().auto_anim_tick == 4 and _at(p, pos) == Color.YELLOW
		and p.framebuffer.submitted == uploaded + 1 and vm.pc == 0 and vm.pause_ticks == 26,
		"visible Auto updates across the timer early return without advancing the script")
	p.free()


func _set_pose(p: KogadoHyMainPlayer, id: int) -> void:
	var vm := p.engine.vm
	vm.waiting_click = false
	vm.pc = 0
	vm.code = PackedByteArray([0x65, 0])
	vm.stack.assign([id, 1, -1])
	_need(vm.step() and vm.pc == 2 and vm.stack.is_empty(), "real 0x65 commits authored actor")
	vm.waiting_click = true
	p._render_current_state()


func _actor_trace(mutation: String, config := false) -> Dictionary:
	var p := _new_player()
	if p == null:
		return {}
	var fs := Fixture.new()
	fs.entries = {
		"EyeAnime.csv": "#,#,#,#,!\n*,actor,x,y,\n#,314,4,4,\n".to_utf8_buffer(),
		"FeaAnime.csv": "#,#,#,#,!\n*,actor,x,y,\n#,314,8,10,\n".to_utf8_buffer(),
	}
	p.vfs.mount_provider("EvCG", fs)
	var sr := p.surface_renderer
	sr.stage_actors._rng.seed = 1234
	sr._surface_cache["EvCG/srchr314"] = UrgalSurface.new(24, 24, POSE)
	sr._surface_cache["EvCG/srchr315"] = UrgalSurface.new(24, 24, POSE_2)
	if mutation != "blink_missing":
		var eye := UrgalSurface.new(2, 4, Color.YELLOW)
		eye.fill_rect(Rect2i(0, 2, 2, 2), Color.ORANGE_RED)
		sr._surface_cache["EvCG/sreye314.bmp"] = eye
	if mutation != "feather_missing":
		var wing := UrgalSurface.new(2, 6, Color.TRANSPARENT)
		for i in FEATHERS.size():
			wing.fill_rect(Rect2i(0, 2 * i, 1, 2), FEATHERS[i])
		sr._surface_cache["EvCG/srfea314.png"] = wing
	_set_pose(p, 314)
	var slot = sr.stage_actors._slots[1]
	slot.blink_counter = 1015
	var eye_states: Dictionary = {}
	var wing_states: Dictionary = {}
	var stable := true
	var before_guard := _at(p, ROOM_GUARD)
	for i in 17:
		eye_states[_at(p, EYE_ORIGIN)] = true
		wing_states[_at(p, WING_ORIGIN)] = true
		stable = stable and _at(p, ACTOR_GUARD) == POSE and _at(p, ROOM_GUARD) == before_guard \
			and _at(p, WING_ORIGIN + Vector2i.RIGHT) == POSE and p.engine.vm.pc == 2 \
			and p.engine.vm.waiting_click and p.engine.vm.pending_voice_id == -1
		if i < 16:
			p._process(1.0 / 30.0)
	if config:
		p.open_config_menu(p.AppState.AVG)
		_click_config(p, "fx_simple")
		_click_config(p, "cfg_exit")
		_need(p.config_state.effect_mode == 1 and p.app_state == p.AppState.AVG, "Simple selected through actual Config input")
		var frozen := [_at(p, EYE_ORIGIN), _at(p, WING_ORIGIN)]
		var before_ticks := [slot.blink_counter, slot.feather_tick]
		for i in 8:
			p._process(1.0 / 30.0)
			_need([_at(p, EYE_ORIGIN), _at(p, WING_ORIGIN)] == frozen,
				"Simple freezes both painted actor ROIs at logical tick %d" % i)
		_need([slot.blink_counter, slot.feather_tick] == before_ticks,
			"Simple didn't silently keep spending actor ticks")
		p.open_config_menu(p.AppState.AVG)
		_click_config(p, "fx_normal")
		_click_config(p, "cfg_exit")
		_need(p.config_state.effect_mode == 0 and p.app_state == p.AppState.AVG, "Normal selected through actual Config input")
		for i in 2:
			p._process(1.0 / 30.0)
		_need(_at(p, WING_ORIGIN) != frozen[1] and slot.blink_counter != before_ticks[0],
			"Normal reaches active AVG stage, resumes feather raster and eye clock (not only stored config)")
	var before_pose := _at(p, ACTOR_GUARD)
	# Wrong-pose fixture still selects the same VM ID; deliberately route the
	# same visual asset for both IDs to catch an internal no-op renderer.
	if mutation == "pose_aliased":
		sr._surface_cache["EvCG/srchr315"] = sr._surface_cache["EvCG/srchr314"]
	_set_pose(p, 315)
	var pose_switched := before_pose == POSE and _at(p, ACTOR_GUARD) == POSE_2 \
		and _at(p, EYE_ORIGIN) == POSE_2 and _at(p, WING_ORIGIN) == POSE_2 \
		and _at(p, ROOM_GUARD) == before_guard and p.engine.vm.active_chars[1] == 315
	p.free()
	return {"eye": eye_states.has(POSE) and eye_states.has(Color.YELLOW) and eye_states.has(Color.ORANGE_RED),
		"wing": wing_states.has(Color.RED) and wing_states.has(Color.GREEN) and wing_states.has(Color.BLUE),
		"stable": stable, "pose": pose_switched}


func _actors() -> void:
	var correct := _actor_trace("", true)
	_need(correct == {"eye": true, "wing": true, "stable": true, "pose": true},
		"eye, feather and pose independently observable; same VM wait and no unrelated paint")
	for mutation in ["blink_missing", "feather_missing", "pose_aliased"]:
		var actual := _actor_trace(mutation)
		var expected := {"eye": true, "wing": true, "stable": true, "pose": true}
		expected[{"blink_missing": "eye", "feather_missing": "wing", "pose_aliased": "pose"}[mutation]] = false
		_need(actual == expected, "%s must be picked up by only its own ROI/pose oracle" % mutation)


# Minimal authored SR01: place the actor, wait, shift the same donor left,
# wait, shift it back into the center, and wait again.
func _actor_edge_script(second_actor: bool, settle_again := false) -> PackedByteArray:
	var body := "01003b0100000100020000005f00".hex_decode() if second_actor else PackedByteArray()
	body.append_array("01003a01000001000100000001000000000065004900".hex_decode())
	if settle_again:
		body.append_array(PackedByteArray([0x49, 0]))
	body.append_array("85004900840049000f00".hex_decode())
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


func _actor_edge_atlas(colors: Array) -> PackedByteArray:
	var art := UrgalSurface.new(2, 3)
	for i in 3:
		art.image.fill_rect(Rect2i(0, i, 2, 1), colors[i])
	return art.image.save_png_to_buffer()


func _actor_edge_sample(image: Image, points: Array[Vector2i]) -> Array:
	var result := []
	for point in points:
		result.append(null if point == Vector2i(-1, -1) else image.get_pixelv(point))
	return result


func _actor_edge_point(position: Vector2i) -> Vector2i:
	# The generated cell is two columns by one row. A left-hand pixel at
	# -1 is clipped, but the second column at x=0 can still animate.
	if position.x < -1 or position.x > 639 or position.y < 0 or position.y > 479:
		return Vector2i(-1, -1)
	return Vector2i(maxi(position.x, 0), position.y)


func _seed_actor_motion(p: KogadoHyMainPlayer) -> void:
	var sr := p.surface_renderer
	# The production RNG is seeded once to pin the first lead-in, not forced
	# to a selected frame. No clock, VM or framebuffer state is overwritten.
	var rng := RandomNumberGenerator.new()
	var seed_found := false
	for n in range(1024):
		rng.seed = n
		if rng.randi_range(0, 59) == 4:
			sr.stage_actors._rng.seed = n
			seed_found = true
			break
	_need(seed_found, "actor temporal fixture has a bounded first-blink lead-in")


func _actor_motion_files(eye_offset: Vector2i, wing_offset: Vector2i, second_actor: bool, frozen: String) -> Dictionary:
	var files := {}
	files["sreye314.png"] = _actor_edge_atlas(
		[ACTOR_EYES[0], ACTOR_EYES[0], ACTOR_EYES[0]] if frozen == "eye" else ACTOR_EYES)
	files["srfea314.png"] = _actor_edge_atlas(
		[FEATHERS[0], FEATHERS[0], FEATHERS[0]] if frozen == "feather" else FEATHERS)
	files["srchr314"] = UrgalSurface.new(24, 24, POSE).image.save_png_to_buffer()
	files["EyeAnime.csv"] = ("#,314,%d,%d,\n" % [eye_offset.x, eye_offset.y]).to_utf8_buffer()
	var feathers := "#,314,%d,%d,\n" % [wing_offset.x, wing_offset.y]
	if second_actor:
		files["srchr315"] = UrgalSurface.new(24, 24, POSE_2).image.save_png_to_buffer()
		files["srfea315.png"] = _actor_edge_atlas(OTHER_FEATHERS)
		feathers += "#,315,3,18,\n"
	files["FeaAnime.csv"] = feathers.to_utf8_buffer()
	return files


func _mount_actor_motion(p: KogadoHyMainPlayer, eye_offset: Vector2i, wing_offset: Vector2i,
		second_actor: bool, settle_again := false, frozen := "") -> void:
	_seed_actor_motion(p)
	var files := Fixture.new()
	files.entries = _actor_motion_files(eye_offset, wing_offset, second_actor, frozen)
	p.vfs.mount_provider("EvCG", files)
	var scripts := Fixture.new()
	scripts.entries["actor-motion"] = _actor_edge_script(second_actor, settle_again)
	p.vfs.mount_provider("Script", scripts)


func _actor_edge_deliveries(eye_offset: Vector2i, wing_offset: Vector2i, second_actor := false) -> void:
	var p := _new_player()
	if p == null:
		return
	var sr := p.surface_renderer
	var v := p.engine.vm
	_mount_actor_motion(p, eye_offset, wing_offset, second_actor)
	# No unrelated calendar/Wait art in this generated scene.
	sr.set_subwin_form({})
	if not p.start_new_game("actor-motion"):
		_need(false, "generated SR01 enters through the normal story loader")
		p.free()
		return

	var expected_slots := [1, 0, 1]
	var donor = sr.stage_actors._slots[1]
	var recorded_counts: Array[int] = []
	var t := [0]
	for segment in 3:
		var slot: int = expected_slots[segment]
		_need(v.waiting_click and v.active_chars[slot] == 314 and sr.stage_actors._slots[slot] == donor,
			"actual authored Shift preserves the same actor record on segment %d" % segment)
		var origin := Vector2i(160 * (slot + 1) - 12, 228)
		var points: Array[Vector2i] = [_actor_edge_point(origin + eye_offset),
			_actor_edge_point(origin + wing_offset), Vector2i(-1, -1)]
		if second_actor:
			points[2] = Vector2i(471 if slot == 1 else 311, 246)
		var oracle := func(phase: Vector2i) -> Array:
			return [ACTOR_EYES[phase.x] if points[0].x >= 0 else null,
				FEATHERS[phase.y] if points[1].x >= 0 else null,
				OTHER_FEATHERS[phase.y] if points[2].x >= 0 else null]
		var captures: Array = []
		var expected: Array = []
		var unchanged := [true]
		var initial := p.framebuffer.surface.image.get_data()
		var observe := func(_sequence: int, _usec: int, im: Image) -> void:
			captures.append([t[0], _actor_edge_sample(im, points)])
			if points[0].x < 0 and points[1].x < 0 and points[2].x < 0:
				unchanged[0] = unchanged[0] and im.get_data() == initial
		var pc := v.pc
		var last := _actor_edge_reference(t[0])
		var last_pixels: Array = oracle.call(last)
		_need(_actor_edge_sample(p.framebuffer.surface.image, points) == last_pixels,
			"the first real Shift frame shows the preserved eye and wing phases")
		p.framebuffer.canvas_submitted.connect(observe)
		for j in 8:
			t[0] += 1
			var phase := _actor_edge_reference(t[0])
			var pixels: Array = oracle.call(phase)
			if pixels != last_pixels:
				expected.append([t[0], pixels])
			last = phase
			last_pixels = pixels
			# A long host update still delivers one Stage tick, not a burst.
			p._process(4.0 / 30 if j == 2 else 1.0 / 30)
		p.framebuffer.canvas_submitted.disconnect(observe)
		recorded_counts.append(captures.size())
		_need(donor.eye_frame == last.x and donor.feather_frame == last.y and v.pc == pc and v.waiting_click,
			"clipping never stops the independent authored clocks or spends the VM wait")
		_need(captures == expected and unchanged[0],
			"actual CPU submissions equal the frame timeline at %s: %s, wanted %s" % [points, captures, expected])
		if segment < 2:
			# Click genuine viewport input to progress the authored shift.
			_click(Vector2i(570, 318), true)
			_click(Vector2i(570, 318), false)
	print("Hy actor edges ", Vector2i(308, 228) + eye_offset, "/", Vector2i(308, 228) + wing_offset,
		" second actor=", second_actor, " CPU submissions by center/left/center=", recorded_counts)
	p.free()


func _actor_edge_reference(delivery: int) -> Vector2i:
	# Independent, delivered frame expectations for the unmodified double
	# blink with lead-in 4 and one 0,1,2,1 wing cycle every eight deliveries.
	var eye: int = [1, 2, 1, 0, 1, 2, 1, 0][(delivery - 5) >> 1] if delivery >= 5 and delivery < 20 else 0
	var feather: int = [0, 1, 2, 1][(delivery & 7) >> 1]
	return Vector2i(eye, feather)


static func _phase_actor_identity(image: Image) -> int:
	var eye := ACTOR_EYES.find(image.get_pixelv(EYE_ORIGIN))
	var wing := FEATHERS.find(image.get_pixelv(WING_ORIGIN))
	return eye * 3 + wing if eye >= 0 and wing >= 0 and image.get_pixelv(ACTOR_GUARD) == POSE else -1


func _phase_actor_case(kind: String, reference: Array[PackedByteArray]) -> Dictionary:
	var p := _new_player()
	if p == null:
		return {}
	var fb := p.framebuffer
	var vm := p.engine.vm
	var probe := CanvasWindow.new()
	var edge := {"tick": 0, "first": PackedByteArray(), "last": PackedByteArray(), "last_seq": -1}
	var delivery := func(seq: int, _time: int, image: Image) -> void:
		if edge.tick == 0 and edge.first.is_empty() and _phase_actor_identity(image) == 0:
			edge.first = image.get_data()
		if edge.tick == 24:
			edge.last = image.get_data()
			edge.last_seq = seq
	fb.canvas_submitted.connect(delivery)
	_need(probe.attach(fb, _phase_actor_identity, CanvasWindow.MAX_PHASE_SAMPLES,
		CanvasWindow.MAX_ALLOWED_SAMPLE_GAP_US), "actor comparison attaches before the first frame")
	_mount_actor_motion(p, Vector2i(4, 4), Vector2i(8, 10), false, true, kind)
	p.surface_renderer.set_subwin_form({})
	_need(p.start_new_game("actor-motion") and vm.waiting_click, "phase fixture opens its existing generated actor")
	var epoch := vm.click_wait_epoch
	var accepted := [false]
	var consumed := func(seen: int) -> void:
		accepted[0] = seen == epoch and probe.mark_accepted()
	vm.click_wait_consumed.connect(consumed)
	_click(Vector2i(570, 318), true)
	_click(Vector2i(570, 318), false)
	vm.click_wait_consumed.disconnect(consumed)
	_need(accepted[0] and vm.waiting_click and vm.click_wait_epoch == epoch + 1,
		"the actual click binds the next unchanged actor wait")
	var pc := vm.pc
	var receiver := Callable(probe, "_on_submit")
	for tick in range(1, 25):
		edge.tick = tick
		var miss := kind == "gap" and tick == 8
		var before := fb.perf_submit_sequence
		if miss:
			fb.canvas_submitted.disconnect(receiver)
		p._process(1.0 / 30.0)
		if miss:
			_need(fb.perf_submit_sequence == before + 1, "a real CPU update missed only by the phase receiver")
			fb.canvas_submitted.connect(receiver)
	_need(p.engine.vm == vm and vm.waiting_click and vm.pc == pc and vm.click_wait_epoch == epoch + 1,
		"one stable actor owner throughout the finite accepted window")
	_need(edge.first.size() == 640 * 480 * 4 and edge.first == edge.last
		and edge.last_seq == fb.perf_submit_sequence and _phase_actor_identity(fb.surface.image) == 0,
		"complete first and last submitted canvases are identical")
	if reference.is_empty():
		reference.append(edge.first)
	_need(reference[0] == edge.first, "all variants share the same complete endpoints")
	var report := probe.finish_phases(edge.last_seq, PHASE_SCOPE, PackedStringArray(PHASE_CHANNELS), _actor_phase_table())
	var status := "incomplete" if kind == "gap" else "observed"
	_need(report.get("status") == status and (kind != "gap" or report.get("reason") == "producer_sequence_gap"),
		"phase receiver accepts complete windows only")
	fb.canvas_submitted.disconnect(delivery)
	p.free()
	return report


static func _actor_phase_table() -> Dictionary:
	var table := {}
	for eye in 3:
		for wing in 3:
			table[eye * 3 + wing] = [["open", "half", "shut"][eye], ["rest", "first", "second"][wing]]
	return table


class DroppedIdleFrame extends CanvasWindow:
	var dropped := false
	var tail := false
	var tail_armed := false

	func _init(at_tail := false) -> void:
		tail = at_tail

	func _on_submit(seq: int, stamp: int, image: Image) -> void:
		if not dropped and _accepted_us >= 0 and (tail_armed if tail else _frames.size() == 2):
			dropped = true
			return # Only the observer loses a frame; the real producer keeps submitting.
		super._on_submit(seq, stamp, image)


class IdleWeatherPixels extends RefCounted:
	var owner: OwnedPointer
	var clock := Rect2i()
	var neutral: Image
	var _source: Image
	var _lit: PackedByteArray
	var _unlit: PackedByteArray

	func _init(session: OwnedPointer) -> void:
		owner = session

	func _bound() -> bool:
		var p := owner._player
		var sr := p.surface_renderer
		var ui := sr._avg_panels()
		var area := ui.tree.rect("TimeSep")
		if not ui.authored or not ui.tree.visible("TimeWin") or not ui._calendar_slides.is_empty() \
				or area.size != Vector2i(11, 21) or not Rect2i(0, 0, 640, 480).encloses(area) \
				or owner._vm.active_bg != 1260 or owner._vm.rain_active or sr.is_transition_active():
			return false
		if _source != null:
			return area == clock and sr._window_weather_source == _source
		var room := sr.load_surface("EvBG/srbg265")
		var art := sr.load_surface("SR/CalColon")
		if room == null or art == null or sr._window_weather_source != room.image:
			return false
		_source = room.image
		clock = area
		# The generated digit atlas is solid red. Its overlap stays visible
		# when the separator is absent. Compare the entire known separator crop.
		neutral = UrgalSurface.new(area.size.x, area.size.y, WEATHER_RGB).image
		for digit in ["Hour1", "Hour2", "Min1", "Min2"]:
			var overlap := area.intersection(ui.tree.rect(digit))
			if overlap.has_area():
				neutral.fill_rect(Rect2i(overlap.position - area.position, overlap.size), Color.CRIMSON)
		_unlit = neutral.get_data()
		_lit = UrgalSurface.new(area.size.x, area.size.y, Color.YELLOW).image.get_data()
		return true

	func bits(image: Image) -> int:
		if not _bound() or image.get_pixelv(Vector2i(WEATHER_PANE.end.x, WEATHER_PANE.position.y)) != WEATHER_RGB \
				or image.get_pixelv(owner._player.surface_renderer._avg_panels().tree.rect("Hour1").get_center()) != Color.CRIMSON:
			return -1
		var glyph := image.get_region(clock).get_data()
		if glyph != _lit and glyph != _unlit:
			return -1
		var pane := image.get_region(WEATHER_PANE).get_data()
		var wet := false
		for i in range(0, pane.size(), 4):
			var lift := int(pane[i]) - WEATHER_RGB.r8
			# Alpha 96 adds 12 RGB bytes per real streak, with clamping.
			if lift < 0 or (lift % 12 != 0 and pane[i] != 255) or pane[i + 3] != 255 \
					or pane[i + 1] != mini(255, WEATHER_RGB.g8 + lift) \
					or pane[i + 2] != mini(255, WEATHER_RGB.b8 + lift):
				return -1
			wet = wet or lift > 0
		return int(wet) * 2 + int(glyph == _lit)


# Generated counterfactuals only. Inherited weather/clock drawing still
# produces the real pixels. The authored data and accepted input stay the same.
class DeferredRain extends HyRainEffect:
	var defer_once := true

	func advance_ticks(ticks: int = 1) -> bool:
		if defer_once:
			defer_once = false
			return false
		return super.advance_ticks(ticks)


class DeferredColon extends "res://engines/kogado_hy/profiles/sr_subwin.gd":
	var lag := 0

	func time_separator_visible() -> bool:
		return posmod(_separator_phase - lag, 30) < 15


class IdleWeatherDelivery extends RefCounted:
	var _mode: TimedWeather
	var _source: OwnedPointer
	var _ordinal := 0
	var _in_delivery := false
	var _origins := {}
	var _prior_phase := -1

	func _init(owner: OwnedPointer, mode: TimedWeather) -> void:
		_source = owner
		_mode = mode

	func settle_before_advance() -> void:
		# Same ordinary first WAIT. Get a reproducible prior clock origin by
		# delivering native time, never writing a counter or forcing a pose.
		if not _source._story_ready():
			return
		var p := _source._player
		var v := _source._vm
		var ready := [v.pc, v.click_wait_epoch]
		var phase := 6 if _mode in [TimedWeather.OTHER_COLON, TimedWeather.RAIN_LATE_OTHER_COLON] else 2
		for _i in 30:
			if p.surface_renderer._avg_panels()._separator_phase == phase:
				_prior_phase = phase
				return
			p._process(1.0 / 30.0)
			if not _source._story_ready() or ready != [v.pc, v.click_wait_epoch]:
				return

	static func _integer_elapsed(fraction: float) -> bool:
		# Prove the current fractional origin would spend exactly two elapsed
		# ticks on each planned delivery. This does not prescribe actual paint.
		for _i in IDLE_DELIVERIES:
			fraction += WEATHER_DELTA * 30.0
			if floori(fraction + 0.000001) != 2:
				return false
			fraction -= 2.0
		return true

	func anchor() -> void:
		var p := _source._player
		var sr := p.surface_renderer
		var ui := sr._avg_panels()
		_origins = {"rain": "unverified", "colon": "unverified"}
		if _prior_phase >= 0 and _integer_elapsed(ui._separator_fraction):
			_origins.colon = "wait_%d_phase_%d" % [_prior_phase, ui._separator_phase]
		var current := sr._window_weather
		# The generated room binds this particular initial bank, including
		# RNG and unspent countdown. No rain origin is inferred from pixels.
		var expected := HyRainEffect.new(0, true)
		expected.reset()
		if current != null and current._window_rng != null and sr._window_weather_mask != null \
				and p.config_state.effect_mode == 0 and _source._vm.rain_level == 0 \
				and current.x == expected.x and current.y == expected.y and current.tick_counter == expected.tick_counter \
				and current._window_rng._ring == expected._window_rng._ring \
				and current._window_rng._left == expected._window_rng._left \
				and current._window_rng._right == expected._window_rng._right \
				and _integer_elapsed(sr._window_weather_fraction):
			_origins.rain = "fresh_masked_bank"
		if _mode in [TimedWeather.RAIN_LATE, TimedWeather.RAIN_LATE_OTHER_COLON] and current != null:
			sr._window_weather = DeferredRain.new(0, true, current)
		if _mode == TimedWeather.COLON_LATE:
			(ui as DeferredColon).lag = 2

	func ordinal() -> int:
		return _ordinal if _in_delivery or _ordinal == 0 else -1

	func step(delta: float) -> void:
		_ordinal += 1
		_in_delivery = true
		_source._player._process(delta)
		_in_delivery = false

	func result() -> Dictionary:
		return {"basis": "hy_owned_two_tick_delivery", "through": _ordinal, "origins": _origins}


class IdleActorSession extends RefCounted:
	var _owner: OwnedPointer
	var _identify: Callable
	var _table: Dictionary
	var _drop: bool
	var _weather: IdleWeatherPixels
	var _delivery: IdleWeatherDelivery

	func _init(owner: OwnedPointer, identify: Callable, table: Dictionary, drop: bool,
			weather: IdleWeatherPixels = null, delivery: IdleWeatherDelivery = null) -> void:
		_owner = owner
		_identify = identify
		_table = table
		_drop = drop
		_weather = weather
		_delivery = delivery

	func observe() -> Dictionary:
		return _owner.observe()

	func submit(ticket: RefCounted, action: String) -> Dictionary:
		if action != "advance" or not _owner._same_session():
			var other := await _owner.submit(ticket, action)
			if action == "start" and _delivery != null and other.get("accepted") == action:
				_delivery.settle_before_advance()
			return other
		var fb := _owner._fb
		var vm := _owner._vm
		var prior := vm.click_wait_epoch
		var probe: CanvasWindow = DroppedIdleFrame.new(_weather != null) if _drop else CanvasWindow.new()
		var attached := probe.attach(fb, _identify, CanvasWindow.MAX_PHASE_SAMPLES,
			CanvasWindow.MAX_ALLOWED_SAMPLE_GAP_US, _delivery.ordinal if _delivery != null else Callable())
		var edge := await _owner.submit(ticket, action)
		if edge.get("kind") == "action" and edge.get("accepted") == action:
			var scope := WEATHER_SCOPE if _weather != null else PASSIVE_SCOPE
			var packet := _observe_wait(probe, attached, prior, scope)
			if packet.get("status") != "observed":
				var reason: String = packet.get("reason", "unverified")
				var missed_tail := _weather != null and _drop and (probe as DroppedIdleFrame).dropped \
					and reason == "settled_frame_unverified"
				packet = {"status": "incomplete", "boundary": "cpu_canvas_submit", "scope": scope,
					"reason": "capture_gap" if missed_tail or reason in [
						"producer_sequence_gap", "sample_coverage_gap", "capture_budget"] else "unverified"}
			edge["idle_actor"] = packet
		probe.cancel()
		return edge

	func _observe_wait(probe: CanvasWindow, attached: bool, prior: int, scope: String) -> Dictionary:
		if not attached or not _owner._story_ready():
			return {}
		var p := _owner._player
		var vm := _owner._vm
		var fb := _owner._fb
		var actors := p.surface_renderer.stage_actors
		var slot := actors._slots[1]
		var epoch := vm.click_wait_epoch
		var pc := vm.pc
		# This generated actor was placed by the script only on this line.
		# Its lead-in is bounded using the fixture seed, never reset to a
		# chosen phase after the ordinary WAIT accepted the click.
		var anchor: int = _identify.call(fb.surface.image)
		if epoch != prior + 1 or slot.actor_id != 314 or slot.eye == null or slot.feather == null \
				or slot.feather_tick not in [0, 1] or slot.blink_counter not in [0, 1018] \
				or anchor not in ([0, 1] if _weather != null else [0]) \
				or not probe.mark_settled_anchor(fb.perf_submit_sequence):
			return {}
		var first := fb.surface.image.duplicate()
		if _delivery != null:
			_delivery.anchor()
		# Same number of real delivered Stage updates. Weather additionally
		# spends two elapsed 30 Hz ticks per delivery to observe a blink cycle.
		# This is not a comparison of child wall clocks or presented FPS.
		var dt := WEATHER_DELTA if _weather != null else 1.0 / 30.0
		for tick in IDLE_DELIVERIES:
			if _weather != null and _drop and tick == IDLE_DELIVERIES - 1:
				# The latest real delivery is missed. A stale previous canvas
				# must never certify the endpoint, even when its pixels agree.
				(probe as DroppedIdleFrame).tail_armed = true
			if _delivery != null:
				_delivery.step(dt)
			else:
				p._process(dt)
			if not _owner._story_ready() or vm.pc != pc or vm.click_wait_epoch != epoch \
					or actors._slots[1] != slot or actors.motion_active():
				return {}
		if _weather != null:
			# Exact common endpoint: the actor and pane return to baseline,
			# and only the independently derived erased colon may replace ink.
			if _identify.call(fb.surface.image) != 0:
				return {}
			first.blit_rect(_weather.neutral, Rect2i(Vector2i.ZERO, _weather.clock.size), _weather.clock.position)
		if fb.surface.image.get_data() != first.get_data():
			return {}
		var channels := WEATHER_CHANNELS if _weather != null else PHASE_CHANNELS
		return probe.finish_phases(fb.perf_submit_sequence, scope, PackedStringArray(channels),
			_table, CanvasWindow.MAX_PHASE_SAMPLES, _delivery.result() if _delivery != null else {})


func _run_idle_channel(args: PackedStringArray) -> void:
	var variant := OwnedWire.layout(args, ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13"])
	if variant < 0:
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-hy-generated-idle")
	if temp == null:
		quit(2)
		return
	var folder := temp.get_current_dir()
	var game := folder.path_join("game")
	# Same two dialogues and accepted WAIT. The wet fixture adds ordinary
	# authored 18:30, place, and wet-room cut before the existing actor/line.
	var body := "01000100000040004900".hex_decode()
	var extra_art := {}
	if variant >= 4:
		extra_art["CalColon"] = UrgalSurface.new(11, 21,
			Color.TRANSPARENT if variant == 6 else Color.YELLOW).image.save_png_to_buffer()
		extra_art["CalTimeNum"] = UrgalSurface.new(22, 260, Color.CRIMSON).image.save_png_to_buffer()
		body.append_array("010026070000720001000200000076000100ec0400000100ffffffff6200".hex_decode())
	FixtureLauncher._make_title_offer_fixture(game, true, false, 0, false, true, "", "", -1, extra_art)
	if variant >= 4:
		var room := _weather_room(WEATHER_PANE, 7 if variant == 5 else 96)
		FixtureLauncher._write_pack(game.path_join("EvBG.pak"), "srbg265", room.image.save_png_to_buffer())
		FixtureLauncher._append_authored_choice_form(game) # Existing complete generated TSubWin form.
	body.append_array(("01003a0100000100010000000100000000006500"
		+ "4200010002000000400049000f00").hex_decode())
	FixtureLauncher._write_pack(game.path_join("Script.pak"), "a01", ChoiceFixture._script_image(body,
		["An ordinary dialogue.", "The actor waits here."]))
	var frozen := "eye" if variant == 1 else ("feather" if variant == 2 else "")
	FixtureLauncher._write_pack_entries(game.path_join("EvCG.pak"),
		_actor_motion_files(Vector2i(4, 4), Vector2i(8, 10), false, frozen))
	var ini := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	ini.store_string("[SR]\nUserTextSpeed=0\n")
	ini.close()
	root.size = Vector2i(640, 480)
	var host := FixtureLauncher.LAUNCHER.instantiate() as UrgalLauncher
	host.save_root = folder.path_join("saves")
	root.add_child(host)
	var step := -1
	if host.boot_game_dir(game).ok and host.active_patches.is_empty():
		await process_frame
		var p := host.active_player as KogadoHyMainPlayer
		if p != null:
			_seed_actor_motion(p)
			p.system_data.unlocked_bgm.assign([1, 2])
			var owner := OwnedPointer.new(host, Callable(), OwnedPointer.SETTLE_MS, false, false, true)
			var pixels := IdleWeatherPixels.new(owner) if variant >= 4 else null
			var identify := func(image: Image) -> int:
				var actor := _phase_actor_identity(image)
				if pixels == null or actor < 0:
					return actor
				var bits := pixels.bits(image)
				return -1 if bits < 0 else actor * 4 + bits
			var table := _actor_phase_table()
			if pixels != null:
				var joined := {}
				for actor: int in table:
					for bits in 4:
						joined[actor * 4 + bits] = table[actor] + [
							"dry" if bits < 2 else "wet", "off" if (bits & 1) == 0 else "on"]
				table = joined
			var delivery: IdleWeatherDelivery
			if variant >= TimedWeather.HEALTHY:
				delivery = IdleWeatherDelivery.new(owner, variant as TimedWeather)
				if variant == TimedWeather.COLON_LATE:
					var sr := p.surface_renderer
					var panel := DeferredColon.new()
					panel.bind(p.engine.get_dfm_form("TSubWinUnit"), sr.load_surface, sr.blend_codec)
					sr._subwin = panel
			var session := IdleActorSession.new(owner, identify, table,
				variant in [3, 7, TimedWeather.STALE], pixels, delivery)
			var project := func(receipt: Dictionary, _view: Dictionary) -> Dictionary: return receipt.get("idle_actor", {})
			step = await OwnedWire.serve(session,
				args[0], IDLE_PREFIX, TitleChannel.POINTER_ACTIONS.merged({"A": "advance"}),
				TitleChannel._pointer_state, Callable(), Callable(), PackedStringArray(), 2, {}, false, Callable(), project)
			owner.detach_story()
	host.stop_game()
	var clean := host.active_player == null and host.active_engine == null
	host.free()
	temp = null
	OwnedWire.finish(self, IDLE_PREFIX, args[0], step, clean and not DirAccess.dir_exists_absolute(folder))


func _write_phase_actor_report(path: String) -> void:
	var reference: Array[PackedByteArray] = []
	var windows := {}
	for kind in ["reference", "normal", "eye", "feather", "gap"]:
		windows[kind] = _phase_actor_case(kind, reference)
	if failures != 0:
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	_need(file != null, "write the CI-private phase report after fixture cleanup")
	if file != null:
		file.store_string(JSON.stringify(windows))
		_need(file.get_error() == OK, "complete CI-private report write")


func _select_weather_mode(p: KogadoHyMainPlayer, id: String, mode: int) -> bool:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.pressed = pressed
		root.push_input(event, true)
	Isolation.deliver_menu_phases(p)
	var menu := p.system_ui_renderer.menu_win
	if not p.avg_menu_open or not menu.is_ready():
		return false
	var rows := menu.get_paint_rows().filter(func(row: Dictionary) -> bool: return row.id == "config" and row.interactive)
	if rows.size() != 1:
		return false
	var option: Vector2i = rows[0].rect.get_center()
	_click(option, true)
	_click(option, false)
	Isolation.deliver_menu_phases(p)
	if p.app_state != p.AppState.CONFIG_MENU:
		return false
	_click_config(p, id)
	_click_config(p, "cfg_exit")
	return p.app_state == p.AppState.AVG and not p.avg_menu_open and p.config_state.effect_mode == mode


static func _weather_room(pane: Rect2i, strength := 96) -> UrgalSurface:
	var room := UrgalSurface.new(640, 480, Color(WEATHER_RGB, 0.0))
	room.image.fill_rect(pane, Color8(WEATHER_RGB.r8, WEATHER_RGB.g8, WEATHER_RGB.b8, strength))
	return room


class RainCodecProbe extends RefCounted:
	var codec: Object
	var calls := 0
	var refuse := false

	func rain_streaks_rgba(canvas: PackedByteArray, lines: PackedByteArray) -> PackedByteArray:
		calls += 1
		return PackedByteArray() if refuse else codec.call("rain_streaks_rgba", canvas, lines)


func _script_rain_rgba() -> void:
	var probe := RainCodecProbe.new()
	probe.codec = ClassDB.instantiate("UrgalHyCodec")
	if probe.codec == null or not probe.codec.has_method("rain_streaks_rgba"):
		_need(false, "dense scripted rain requires the built native test codec")
		return
	var rain := HyRainEffect.new()
	for i in rain.MAX_DROPS:
		rain.x[i] = i * 31 % 640
		rain.y[i] = -90 + i * 29 % 360
	rain.x[0] = 0
	rain.y[0] = -239 # First visible pixel only.
	rain.x[1] = 639
	rain.y[1] = 479
	rain.x[2] = -1
	rain.x[3] = 640
	rain.x[4] = 0
	rain.y[4] = -8 # Overlap at the clipped start.
	var state := [rain.x.duplicate(), rain.y.duplicate(), rain.tick_counter, rain._rng.state]
	for mode in ["dense", "light", "refused", "saturated", "thin"]:
		if mode == "thin":
			rain.y.fill(-239) # A high tier can still be cheaper on the local path.
		var surface := UrgalSurface.new(640, 480, Color.WHITE if mode == "saturated" else Color8(91, 219, 240, 0))
		var same := UrgalSurface.from_image(surface.image)
		var before := surface.image.get_data()
		surface.partial_alpha_codec = probe
		probe.refuse = mode == "refused"
		probe.calls = 0
		for foreground in [false, true]:
			var tier := 0 if mode == "light" else 4
			rain.render_layer(surface, tier, foreground)
			rain.render_layer(same, tier, foreground)
			_need(surface.image.get_data() == same.image.get_data(), "script rain complete RGBA " + mode)
		var expected := 0 if mode in ["light", "thin"] else 2
		_need(probe.calls == expected, "native rain attempts only dense geometry " + mode)
		_need((surface.image.get_data() == before) == (mode == "saturated"),
			"unchanged saturated canvas and visible rain controls")
		if mode == "dense":
			_need(surface.image.get_pixel(0, 0) == Color8(155, 255, 255, 255)
				and surface.image.get_pixel(639, 479) == Color8(123, 251, 255, 255),
				"native rain exact clipping, repeated lift, and forced alpha")
		if mode != "thin":
			_need([rain.x, rain.y, rain.tick_counter, rain._rng.state] == state,
				"painting never advances particles or time")


# Author both Stage Type1 (RainOn) and Type6 (wet perspective) through
# ordinary SR01 opcodes. Compare an untouched Normal run with the same
# deliveries interrupted by an actual Esc/Option/Simple/Return transaction.
func _rain_mode_snapshot(p: KogadoHyMainPlayer, pane: Rect2i) -> Array:
	var r := p.surface_renderer
	var rain := r.rain_effect
	return [p.avg_rain_time, r._last_rain_time, rain.tick_counter, rain._time_accum,
		rain._rng.state, rain.x.duplicate(), rain.y.duplicate(),
		p.framebuffer.surface.image.get_region(pane).get_data()]


func _rain_mode_story(perspective: bool, use_simple: bool) -> Array:
	var p := _new_player()
	if p == null:
		return []
	var art := Fixture.new()
	art.entries["srbg360"] = UrgalSurface.new(640, 480, Color8(71, 74, 99)).image.save_png_to_buffer()
	p.vfs.mount_provider("EvBG", art)
	var body := "0100260700007200".hex_decode()
	if perspective:
		body.append_array("0100020000007600".hex_decode())
	body.append_array(("010038090000" if perspective else "010068010000").hex_decode())
	body.append_array("0100ffffffff62000100040000006900".hex_decode())
	if not perspective:
		body.append_array("6a00".hex_decode())
	body.append_array("49000f00".hex_decode())
	var scripts := Fixture.new()
	scripts.entries["rain-mode"] = ChoiceFixture._script_image(body, [])
	p.vfs.mount_provider("Script", scripts)
	var label := "perspective rain" if perspective else "script rain"
	var vm := p.engine.vm
	if not p.start_new_game("rain-mode") or not vm.waiting_click:
		_need(false, label + " ordinary authored Stage enters WAIT")
		p.free()
		return []
	var pc := vm.pc
	_need(vm.active_bg == (2360 if perspective else 360) and vm.rain_active != perspective
		and p._last_committed_stage_state.get("perspective_rain") == perspective,
		label + " actual source selects exactly one rain family")
	var pane := Rect2i(40, 100, 560, 205)
	var first := _rain_mode_snapshot(p, pane)
	var from_submission: int = p.framebuffer.submitted
	for dt: float in [1.0 / 30.0, 1.0 / 120.0]:
		p._process(dt)
	var before := _rain_mode_snapshot(p, pane)
	_need(before[7] != first[7] and before[4] != first[4] and p.framebuffer.submitted > from_submission,
		label + " Normal has genuine moving rain pixels, RNG delivery and texture submission")
	var result := [before]
	if use_simple:
		_need(_select_weather_mode(p, "fx_simple", 1), label + " actual settings enters Simple")
		var frozen := _rain_mode_snapshot(p, pane)
		_need(frozen.slice(0, 7) == before.slice(0, 7), label + " settings preserve particle clock")
		var visible := false
		var dry := false
		for i in range(0, frozen[7].size(), 4):
			visible = visible or frozen[7][i] > 71
			dry = dry or frozen[7][i] == 71
			if visible and dry:
				break
		_need(visible and dry, label + " Simple retains visible rain over unmodified background")
		for dt: float in [0.0, 1.0 / 30.0, 1.0 / 120.0, 2.0 / 30.0, 1.0 / 30.0]:
			p._process(dt)
			var sample := _rain_mode_snapshot(p, pane)
			_need(sample.slice(0, 7) == frozen.slice(0, 7),
				label + " Simple freezes clock, fraction and particle field, dt=" + str(dt))
			_need(sample[7] == frozen[7],
				label + " Simple freezes visible pixels, dt=" + str(dt))
		_need(_select_weather_mode(p, "fx_normal", 0), label + " actual settings restores Normal")
		_need(_rain_mode_snapshot(p, pane) == before, label + " Normal restores its own pre-pause frame and fraction")
	from_submission = p.framebuffer.submitted
	for dt: float in [0.0, 1.0 / 120.0, 1.0 / 30.0, 1.0 / 30.0]:
		p._process(dt)
		result.append(_rain_mode_snapshot(p, pane))
	_need(result[-1][7] != before[7] and p.framebuffer.submitted > from_submission,
		label + " Normal resumes actual visible motion in freshly submitted canvas")
	_need(p.engine.vm == vm and vm.pc == pc and vm.waiting_click, label + " settings and ticks preserve exact Story WAIT")
	p.free()
	return result


func _rain_mode_delivery() -> void:
	for perspective in [false, true]:
		var normal := _rain_mode_story(perspective, false)
		var interrupted := _rain_mode_story(perspective, true)
		_need(not normal.is_empty() and interrupted == normal,
			"Normal/Simple/Normal matches uninterrupted ordinary delivery exactly, perspective=" + str(perspective))


func _window_weather_delivery() -> void:
	var p := _new_player()
	if p == null:
		return
	var sr := p.surface_renderer
	var pane := Rect2i(8, 80, 144, 240)
	var room := _weather_room(pane)
	sr._surface_cache["EvBG/srbg265"] = room
	sr._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, Color.YELLOW)
	var vm := p.engine.vm
	vm.active_bg = 1260
	vm.place_id = 2
	vm.time_hour = 18
	vm.time_minute = 0
	vm.screen_fx2 = true
	vm.message_visible = false
	vm.waiting_click = true
	p._on_vm_stage("STAGE_DRAW", [1260, [-1, -1, -1], -1])
	p._render_current_state()
	var pc := vm.pc
	var colon := sr._avg_panels().tree.rect("TimeSep").position
	var guard := pane.position + Vector2i(pane.size.x, 0)
	var stencil := func(image: Image) -> Array:
		return [image.get_region(pane).get_data(), image.get_pixelv(colon), image.get_pixelv(guard)]
	var first: Array = stencil.call(p.framebuffer.surface.image)
	var seeded_ink := false
	for i in range(0, first[0].size(), 4):
		if first[0][i] > 100: # Red lift, not just an alpha difference from the asset mask.
			seeded_ink = true
			break
	_need(seeded_ink and first[1] == Color.YELLOW and not vm.rain_active,
		"bound masked rain and clock are visible on the same generated wet room")

	# Capture borrowed pixels at the CPU submission and independently require
	# the texture's update notification. This is not display readback.
	var frames := []
	var uploads: Array[int] = [0]
	var changed := func() -> void: uploads[0] += 1
	var submitted := func(_seq: int, _stamp: int, image: Image) -> void:
		if p.app_state == p.AppState.AVG and not p.avg_menu_open:
			frames.append([uploads[0], stencil.call(image)])
	p.framebuffer.texture.changed.connect(changed)
	p.framebuffer.canvas_submitted.connect(submitted)

	_need(_select_weather_mode(p, "fx_simple", 1) and frames.size() == 1 and frames[0][1] == first,
		"Esc > Option > Simple > Return restores the same rain and clock pixels")
	frames.clear()
	var before := uploads[0]
	p._process(14.0 / 30.0)
	_need(frames.is_empty() and uploads[0] == before, "Simple emits no window-only updates")
	p._process(1.0 / 30.0)
	var erased := first.duplicate()
	erased[1] = first[2]
	_need(frames == [[before + 1, erased]] and uploads[0] == before + 1,
		"Simple freezes masked rain, but the clock separator still erases in a real texture update")

	frames.clear()
	_need(_select_weather_mode(p, "fx_normal", 0) and frames.size() == 1 and frames[0][1] == erased,
		"Esc > Option > Normal > Return neither reseeds rain nor advances the independent clock")
	frames.clear()
	before = uploads[0]
	p._process(0.0)
	p._process(1.0 / 30.0)
	_need(frames.is_empty() and uploads[0] == before, "no pre-aged Normal rain submission on zero/first tick")
	p._process(1.0 / 30.0)
	_need(frames.size() == 1 and uploads[0] == before + 1 and frames[0][0] == before + 1
		and frames[0][1][0] != erased[0] and frames[0][1].slice(1) == erased.slice(1),
		"Normal resumes masked rain in a fresh texture update, with the guard and clock unchanged")
	_need(p.engine.vm == vm and vm.pc == pc and vm.waiting_click and vm.active_bg == 1260
		and vm.time_hour == 18 and vm.time_minute == 0, "weather modes and Option do not advance the suspended story")
	p.framebuffer.canvas_submitted.disconnect(submitted)
	p.framebuffer.texture.changed.disconnect(changed)
	p.free()


func _stage_pixels(p: KogadoHyMainPlayer) -> Array[Color]:
	var row: Array[Color] = []
	for point: Vector2i in MARKS:
		row.append(_at(p, point))
	return row


func _rule_signature(outgoing: Color, incoming: Color) -> Array:
	var p := _new_player()
	if p == null:
		return []
	var sr := p.surface_renderer
	var prev := UrgalSurface.new(640, 480, outgoing)
	var next := UrgalSurface.new(640, 480, incoming)
	prev.image.set_pixelv(MARKS[3], STAGE_GUARD)
	next.image.set_pixelv(MARKS[3], STAGE_GUARD)
	var rule_size := UrgalSurface.new(640, 480, Color.BLACK)
	rule_size.image.set_pixelv(MARKS[0], Color.WHITE)
	rule_size.image.set_pixelv(MARKS[1], Color8(240, 240, 240))
	sr._surface_cache["EvBG/srbg010"] = prev
	sr._surface_cache["EvBG/srbg020"] = next
	sr._surface_cache["SR/FadeMask02_LucasR"] = rule_size
	var vm := p.engine.vm
	vm.pending_bg = 20
	vm.active_bg = 10
	vm.code = PackedByteArray([1,0,4,0,0,0, 0x61,0, 1,0,232,3,0,0, 0x48,0])
	p._last_committed_stage_state = {"bg_id": 10, "chars": [-1, -1, -1]}
	p._step_vm_until_pause()
	p._render_current_state()
	var rows := [_stage_pixels(p)]
	_need(vm.waiting_stage and vm.pc == 8, "script owns stage at outgoing endpoint")
	p._process(1.0 / 30.0)
	rows.append(_stage_pixels(p))
	p._process(16.0 / 30.0)
	rows.append(_stage_pixels(p))
	_need(vm.waiting_stage and vm.pc == 8, "all intermediate samples are before next VM dispatch")
	p._process(15.0 / 30.0)
	rows.append(_stage_pixels(p))
	_need(not vm.waiting_stage and vm.pc == 16 and vm.wait_timer_ms == 1000,
		"settled stage releases exactly one whole next wait")
	p.free()
	return rows


func _half(from: Color, to: Color) -> Color:
	# In this fixture 240 + 8 - 240 = 8, alpha = 8*17 and Q7 weight68.
	return Color8((from.r8 * 60 + to.r8 * 68) >> 7,
		(from.g8 * 60 + to.g8 * 68) >> 7, (from.b8 * 60 + to.b8 * 68) >> 7)


func _check_rule(rows: Array, a: Color, b: Color) -> bool:
	return rows == [[a, a, a, STAGE_GUARD], [b, _half(a, b), a, STAGE_GUARD],
		[b, b, a, STAGE_GUARD], [b, b, b, STAGE_GUARD]]


func _transitions() -> void:
	for pair in [[BASE_A, BASE_B], [BASE_B, BASE_A]]:
		var a: Color = pair[0]
		var b: Color = pair[1]
		var real := _rule_signature(a, b)
		_need(_check_rule(real, a, b), "ordered mask interior/soft edge and invariant guard, both color directions")
		if real.size() == 4:
			var omitted := [real.front(), real.front(), real.front(), real.back()]
			_need(omitted.front() == real.front() and omitted.back() == real.back()
				and not _check_rule(omitted, a, b), "same endpoint omitted mask animation fails the pixel oracle")


func _long_auto() -> void:
	var smooth := _auto_trace([0.050001, 0.05, 0.05])
	var jitter := _auto_trace([0.040001, 0.02, 0.037, 0.043, 0.01])
	var stalled := _auto_trace([0.150001, 0.0, 0.0])
	if smooth.is_empty() or jitter.is_empty() or stalled.is_empty():
		return
	_need(smooth.ticks == [0, 1, 3, 4] and smooth.colors.back() == Color.YELLOW,
		"three ordinary updates establish the reference phase")
	_need(jitter.guard_stable and jitter.ticks.back() == 4 and jitter.colors.back() == smooth.colors.back()
		and jitter.uploads.count(1) == 1 and jitter.uploads.max() <= 1,
		"jitter schedule with the same total elapsed produces the same Auto phase and one actual submission")
	_need(stalled.guard_stable and stalled.uploads.max() <= 1, "long host update cannot submit twice or change unrelated pixels")
	# Coalesce elapsed logical ticks into one current tile without a later
	# backlog. This is a software cadence check, not native presentation.
	var coalesced: bool = stalled.ticks == [0, 4, 4, 4] and stalled.uploads == [1, 0, 0] \
		and stalled.colors == [Color.GREEN, Color.YELLOW, Color.YELLOW, Color.YELLOW]
	_need(coalesced, "Auto stall publishes at latest phase, with no motion or uploads at zero elapsed time")
	print("Auto cadence ", "PASS" if coalesced else "FAIL", ": smooth phases=", smooth.ticks,
		" stalled(150ms,0,0) phases=", stalled.ticks, " texture submissions=", stalled.uploads)


func _run() -> void:
	_auto()
	_long_auto()
	_actors()
	_actor_edge_deliveries(Vector2i(332, 4), Vector2i(332, 10)) # Right clipped, reenter on Shift.
	_actor_edge_deliveries(Vector2i(331, 4), Vector2i(331, 10)) # Right edge column.
	_actor_edge_deliveries(Vector2i(-310, 4), Vector2i(5, -229), true) # Left/top clipped; other actor still animates.
	_actor_edge_deliveries(Vector2i(-309, 4), Vector2i(5, 252)) # Left edge column; bottom clipped.
	_actor_edge_deliveries(Vector2i(4, -228), Vector2i(5, 251)) # Top/bottom visible edge rows.
	_window_weather_delivery()
	_rain_mode_delivery()
	_script_rain_rgba()
	_transitions()
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--generated-phase-report" and failures == 0:
		_write_phase_actor_report(args[1])
	print("Hy motion matrix: failure count=", failures)
	quit(int(failures > 0))
