extends SceneTree
## Signed horizontal native anchors through real 0x65 and the actual AVG
## raster. Generated art only. Full-height pose fixtures isolate D06 from Y.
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
		"EyeAnime.csv": "#,#,#,#,!\n#,271,39,160,\n".to_utf8_buffer(),
		"FeaAnime.csv": "#,#,#,#,!\n#,272,359,170,\n".to_utf8_buffer(),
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
	_check(_at(p, 307, 456) == BG and _at(p, 308, 456) == NEAR and _at(p, 308, 455) == BG,
		"ordinary even-width pose and existing Y are unchanged")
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
	_rain_and_actor(p)
	p.free()
	print("AVG actor horizontal placement failures=", failures)
	quit(int(failures > 0))
