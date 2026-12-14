extends SceneTree
## Signed native actor origins through real 0x65 and the actual AVG
## raster. Generated art only. Full-height poses isolate the horizontal path.
const BG := Color8(32, 64, 96)
const BODY := Color8(74, 98, 142)
const FAR := Color8(39, 190, 72)
const NEAR := Color8(233, 39, 61)
const EDGE := Color8(240, 64, 16, 128)
const EYE := Color8(17, 241, 226)
const FEATHER := Color8(255, 205, 107)
const WET := Color8(112, 132, 255)
var failures := 0


class TableFixture extends RefCounted:
	var entries := {
		"EyeAnime.csv": "#,#,#,#,!\n#,271,39,160,\n#,274,2,1,\n".to_utf8_buffer(),
		"FeaAnime.csv": "#,#,#,#,!\n#,272,359,170,\n#,274,4,480,\n".to_utf8_buffer(),
	}

	func has_entry(name: String) -> bool:
		return entries.has(name)

	func read_entry(name: String) -> PackedByteArray:
		return entries.get(name, PackedByteArray())


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _at(p: KogadoHyMainPlayer, x: int, y: int) -> Color:
	return p.framebuffer.surface.image.get_pixel(x, y)


func _fixture(p: KogadoHyMainPlayer) -> void:
	var sr := p.surface_renderer
	p.vfs.mount_provider("EvCG", TableFixture.new())
	sr._surface_cache["EvBG/srbg585"] = UrgalSurface.new(640, 480, BG)

	var ordinary := UrgalSurface.new(24, 24, BODY)
	ordinary.fill_rect(Rect2i(0, 0, 1, 24), NEAR)
	sr._surface_cache["EvCG/srchr269"] = ordinary

	var odd := UrgalSurface.new(25, 480, BODY)
	odd.fill_rect(Rect2i(0, 0, 1, 480), NEAR)
	odd.fill_rect(Rect2i(24, 0, 1, 480), FAR)
	sr._surface_cache["EvCG/srchr270"] = odd

	var left := UrgalSurface.new(401, 480, BODY)
	left.fill_rect(Rect2i(0, 0, 1, 480), NEAR)
	left.fill_rect(Rect2i(400, 0, 1, 480), FAR)
	left.image.set_pixel(40, 130, EDGE)
	left.image.set_pixel(40, 131, Color.TRANSPARENT)
	sr._surface_cache["EvCG/srchr271"] = left
	var eye := UrgalSurface.new(2, 6, Color.TRANSPARENT)
	for i in 3:
		eye.image.set_pixel(0, 2 * i, NEAR) # screen x=-1, discarded
		eye.image.set_pixel(1, 2 * i, EYE) # screen x=0, retained
	sr._surface_cache["EvCG/sreye271.png"] = eye

	var right := UrgalSurface.new(401, 480, BODY)
	right.fill_rect(Rect2i(0, 0, 1, 480), NEAR)
	right.fill_rect(Rect2i(400, 0, 1, 480), FAR)
	right.image.set_pixel(359, 130, EDGE)
	right.image.set_pixel(359, 131, Color.TRANSPARENT)
	sr._surface_cache["EvCG/srchr272"] = right
	var feather := UrgalSurface.new(2, 6, Color.TRANSPARENT)
	for i in 3:
		feather.image.set_pixel(0, 2 * i, FEATHER) # screen x=639, retained
		feather.image.set_pixel(1, 2 * i, FAR) # screen x=640, discarded
	sr._surface_cache["EvCG/srfea272.png"] = feather

	var short := UrgalSurface.new(9, 25, BODY)
	short.fill_rect(Rect2i(0, 0, 9, 1), NEAR)
	short.fill_rect(Rect2i(0, 24, 9, 1), FAR)
	sr._surface_cache["EvCG/srchr273"] = short

	var tall := UrgalSurface.new(9, 485, BODY)
	for row in [[0, 2, NEAR], [2, 1, FAR], [480, 1, NEAR], [481, 1, FAR], [482, 3, NEAR]]:
		tall.fill_rect(Rect2i(0, row[0], 9, row[1]), row[2])
	sr._surface_cache["EvCG/srchr274"] = tall
	var top_eye := UrgalSurface.new(1, 6, Color.TRANSPARENT)
	var bottom_feather := UrgalSurface.new(1, 9, Color.TRANSPARENT)
	for i in 3:
		top_eye.image.set_pixel(0, 2 * i, NEAR) # screen y=-1, clipped
		top_eye.image.set_pixel(0, 2 * i + 1, EYE) # screen y=0
		bottom_feather.image.set_pixel(0, 3 * i, FEATHER) # screen y=478
		bottom_feather.image.set_pixel(0, 3 * i + 1, EYE) # screen y=479
		bottom_feather.image.set_pixel(0, 3 * i + 2, NEAR) # screen y=480, clipped
	sr._surface_cache["EvCG/sreye274.png"] = top_eye
	sr._surface_cache["EvCG/srfea274.png"] = bottom_feather


func _pose(p: KogadoHyMainPlayer, id: int, slot: int, bg: int = 585) -> void:
	var vm := p.engine.vm
	vm.waiting_click = false
	vm.pc = 0
	vm.code = PackedByteArray([0x65, 0])
	vm.pending_chars.fill(-1)
	vm.pending_bg = bg
	vm.stack.assign([id, slot, -1])
	var expected := [-1, -1, -1]
	expected[slot] = id
	_check(vm.step() and vm.pc == 2 and vm.active_chars == expected,
		"opcode 0x65 commits live actor placement: %s" % [expected])
	vm.waiting_click = true
	p._render_current_state()


func _alpha_at(p: KogadoHyMainPlayer, x: int) -> bool:
	# Independent straight-alpha oracle on an opaque destination. Allow one
	# quantization unit for Godot's integer blending; this is not RGB565.
	var pixel := _at(p, x, 130)
	var source_channels := [EDGE.r8, EDGE.g8, EDGE.b8]
	var dest_channels := [BG.r8, BG.g8, BG.b8]
	var actual := [pixel.r8, pixel.g8, pixel.b8]
	for i in 3:
		var expected := float(source_channels[i] * 128 + dest_channels[i] * 127) / 255.0
		if absi(actual[i] - roundi(expected)) > 1:
			return false
	return pixel.a8 == 255


func _vertical_poses(p: KogadoHyMainPlayer) -> void:
	_pose(p, 273, 1)
	# (480-25)/2 truncates to 227. The last source row is at 251.
	_check(_at(p, 316, 226) == BG and _at(p, 316, 227) == NEAR
		and _at(p, 316, 251) == FAR and _at(p, 316, 252) == BG,
		"odd short actor centered with both clean background margins")

	_pose(p, 274, 1)
	# (480-485)/2 truncates to -2, not floor(-2.5)=-3.
	# Visible base rows are exactly source 2 through 481.
	_check(_at(p, 315, 0) == BG and _at(p, 316, 0) == FAR
		and _at(p, 316, 1) == BODY and _at(p, 316, 478) == NEAR
		and _at(p, 316, 479) == FAR and _at(p, 315, 479) == BG,
		"odd oversized actor clips exactly two top and three bottom source rows")
	_check(_at(p, 318, 0) == EYE and _at(p, 318, 1) == BODY
		and _at(p, 320, 477) == BODY and _at(p, 320, 478) == FEATHER and _at(p, 320, 479) == EYE,
		"eye and feather share signed Y and preserve the correct visible atlas texels")

	var sr := p.surface_renderer
	var pc := p.engine.vm.pc
	sr.snapshot_stage_for_effect(p.build_avg_render_state(), HyStageTransition.legacy(1))
	var snapshot := sr._prev_stage_surface.image
	_check(snapshot.get_pixel(316, 0) == FAR and snapshot.get_pixel(316, 479) == FAR
		and snapshot.get_pixel(318, 0) == EYE and snapshot.get_pixel(320, 478) == FEATHER
		and snapshot.get_pixel(320, 479) == EYE and p.engine.vm.pc == pc and p.engine.vm.waiting_click,
		"outgoing snapshot shares base/patch origins and does not spend the VM wait")
	sr.set_transition_progress(1.0)


func _rain_and_actor(p: KogadoHyMainPlayer) -> void:
	var sr := p.surface_renderer
	var art := UrgalSurface.new(640, 480, Color8(100, 120, 248, 0))
	for col in [0, 362]:
		art.image.set_pixel(col, 180, Color8(100, 120, 248, 96))
	sr._surface_cache["EvBG/srbg265"] = art
	p.engine.vm.time_hour = 18
	p.engine.vm.place_id = 2
	_pose(p, 271, 0, 1260)
	_check(p.build_avg_render_state().masked_window_rain and not p.engine.vm.rain_active,
		"typed window rain selected independently of general VM rain")
	sr._window_weather.x.fill(-1)
	sr._window_weather.y.fill(0)
	sr._window_weather.x[0] = 0
	sr._window_weather.x[1] = 362
	p._render_current_state()
	_check(_at(p, 0, 180) == BODY and _at(p, 362, 180) == WET and _at(p, 363, 180) == Color8(100, 120, 248),
		"same masked rain is visible only on exposed pixels beside the clipped actor")
	_check(_at(p, 0, 160) == EYE and not p.engine.vm.rain_active,
		"edge atlas survives the simultaneous real masked-rain composition")
	var raster := p.framebuffer.surface.image.get_data()
	var pc := p.engine.vm.pc
	var source: PackedByteArray = sr._surface_cache["EvCG/srchr271"].image.get_data()
	p._render_current_state()
	_check(p.framebuffer.surface.image.get_data() == raster and p.engine.vm.pc == pc
		and p.engine.vm.waiting_click and sr._surface_cache["EvCG/srchr271"].image.get_data() == source,
		"repeated exposure keeps source, composited pixels and VM wait immutable")


func _run() -> void:
	var p := KogadoHyMainPlayer.new()
	p._ensure_initialized()
	p.app_state = p.AppState.AVG
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	p.engine.vm.screen_fx1 = false
	p.engine.vm.screen_fx2 = false
	p.avg_mes_visible = false
	_fixture(p)
	_pose(p, 269, 1)
	_check(_at(p, 307, 228) == BG and _at(p, 308, 228) == NEAR and _at(p, 308, 227) == BG,
		"ordinary even-size pose keeps its X anchor and centers vertically")
	for slot in 3:
		_pose(p, 270, slot)
		var x: int = [148, 308, 468][slot]
		var label: String = ["left", "center", "right"][slot]
		_check(_at(p, x - 1, 140) == BG and _at(p, x, 140) == NEAR
			and _at(p, x + 24, 140) == FAR and _at(p, x + 25, 140) == BG,
			"odd-width %s uses slot center minus half-width" % label)
		print("AVG actor odd ", label, " [guard, left, right, guard]=",
			[_at(p, x - 1, 140), _at(p, x, 140), _at(p, x + 24, 140), _at(p, x + 25, 140)])
	_pose(p, 271, 0)
	_check(_alpha_at(p, 0) and _at(p, 0, 131) == BG and _at(p, 360, 140) == FAR
		and _at(p, 361, 140) == BG, "wide left clips source columns 0..39, not inward translation")
	_check(_at(p, 0, 160) == EYE and _at(p, 1, 160) == BODY,
		"clipped eye strip retains the matching source texel")
	print("AVG actor wide left x0 blend/transparent/eye=",
		[_at(p, 0, 130), _at(p, 0, 131), _at(p, 0, 160)])
	_pose(p, 272, 2)
	_check(_alpha_at(p, 639) and _at(p, 639, 131) == BG and _at(p, 279, 140) == BG
		and _at(p, 280, 140) == NEAR, "wide right retains columns 0..359, not inward translation")
	_check(_at(p, 639, 170) == FEATHER and _at(p, 638, 170) == BODY,
		"clipped right feather shares the signed actor origin")
	print("AVG actor wide right x639 blend/transparent/feather=",
		[_at(p, 639, 130), _at(p, 639, 131), _at(p, 639, 170)])
	_vertical_poses(p)
	_rain_and_actor(p)
	p.free()
	print("AVG actor placement failures=", failures)
	quit(int(failures > 0))
