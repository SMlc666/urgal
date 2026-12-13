extends SceneTree
## Asset-free production viewport and framebuffer observations. Logical dt is
## supplied by this fixture; counts are texture submissions, not physical FPS.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const AUTO_COLORS := [Color.RED, Color.BLUE, Color.GREEN, Color.YELLOW,
	Color.CYAN, Color.WHITE, Color.MAGENTA]
const POSE := Color8(43, 78, 101)
const POSE_2 := Color8(121, 69, 29)
const EYE_ORIGIN := Vector2i(312, 460)
const WING_ORIGIN := Vector2i(316, 466)
const ACTOR_GUARD := Vector2i(308, 459)
const ROOM_GUARD := Vector2i(282, 446)
const BASE_A := Color8(200, 120, 40)
const BASE_B := Color8(20, 60, 140)
const STAGE_GUARD := Color8(71, 92, 113)
const MARKS := [Vector2i(12, 10), Vector2i(14, 10), Vector2i(16, 10), Vector2i(18, 10)]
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
		for i in int(hz * 0.6):
			deltas.append(1.0 / hz + (0.000001 if i == 0 else 0.0))
		var t := _auto_trace(deltas)
		if t.is_empty():
			continue
		var cadence_correct := true
		var elapsed := 0.0
		for i in deltas.size():
			elapsed += deltas[i]
			var phase := floori(elapsed / 0.05)
			var expected := int([2, 3, 4, 3][(phase / 3) % 4])
			cadence_correct = cadence_correct and t.ticks[i + 1] == phase and t.colors[i + 1] == AUTO_COLORS[expected]
		_need(cadence_correct and _has_auto_roundtrip(t) and t.guard_stable,
			"Auto observes all four atlas steps and stable neighbor at %d Hz" % hz)
		_need(t.uploads.max() <= 1 and t.uploads.count(1) == 12,
			"Auto submits 12 changes in 0.6 s with no duplicate upload per host tick at %d Hz" % hz)
		if hz == 60:
			var mutant := _auto_trace(deltas, true)
			_need(mutant.colors.front() == t.colors.front() and mutant.colors.back() == t.colors.back()
				and mutant.ticks == t.ticks and mutant.guard_stable and not _has_auto_roundtrip(mutant),
				"same endpoints and logical phases cannot hide a frozen Auto raster")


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


func _long_auto(strict: bool) -> void:
	var smooth := _auto_trace([0.050001, 0.05, 0.05])
	var jitter := _auto_trace([0.040001, 0.02, 0.037, 0.043, 0.01])
	var stalled := _auto_trace([0.150001, 0.0, 0.0])
	if smooth.is_empty() or jitter.is_empty() or stalled.is_empty():
		return
	_need(smooth.ticks == [0, 1, 2, 3] and smooth.colors.back() == Color.YELLOW,
		"three ordinary updates establish the reference phase")
	_need(jitter.guard_stable and jitter.ticks.back() == 3 and jitter.colors.back() == smooth.colors.back()
		and jitter.uploads.count(1) == 3 and jitter.uploads.max() <= 1,
		"jitter schedule with the same total elapsed produces the same Auto phase and three actual submissions")
	_need(stalled.guard_stable and stalled.uploads.max() <= 1, "long host update cannot submit twice or change unrelated pixels")
	# A backlog of previously elapsed time causing visible movement on 0 dt
	# is demonstrably a host-time scheduling issue; catch-up versus dropping
	# unseen cells requires independent native timer evidence.
	var no_motion_at_zero: bool = (stalled.ticks[1] == stalled.ticks[2] and stalled.ticks[2] == stalled.ticks[3]
		and stalled.colors[1] == stalled.colors[3] and stalled.uploads[1] == 0 and stalled.uploads[2] == 0)
	print("Auto cadence ", "PASS" if no_motion_at_zero else "OPEN", ": smooth phases=", smooth.ticks,
		" stalled(150ms,0,0) phases=", stalled.ticks, " texture submissions=", stalled.uploads)
	if strict:
		_need(no_motion_at_zero, "Auto may not visibly drain previous-frame debt during zero elapsed time")


func _run() -> void:
	_auto()
	_long_auto("--require-no-auto-debt" in OS.get_cmdline_user_args())
	_actors()
	_transitions()
	print("Hy motion matrix: failure count=", failures)
	quit(int(failures > 0))
