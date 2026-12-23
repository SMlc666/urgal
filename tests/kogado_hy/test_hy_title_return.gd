extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const WAIT_ORIGIN := Vector2i(384, 392)
const WATCH := [Vector2i(12, 18), Vector2i(250, 200), Vector2i(560, 240), Vector2i(400, 400), Vector2i(500, 440)]
const NOISE := "FadeMask16_Noise.bmp"
var _failures := 0

class Art extends RefCounted:
	var bad_mask := false
	func has_entry(key: String) -> bool:
		return key in ["TitleBack", "TitleLoad", "AlbumBG1", "AlbumBtnExit", "Menu08", "Wait", NOISE]

	func read_entry(key: String) -> PackedByteArray:
		var image: Image
		match key:
			"TitleBack":
				image = UrgalSurface.new(640, 480, Color8(180, 104, 54)).image
			"TitleLoad":
				image = UrgalSurface.new(80, 60, Color8(210, 147, 90)).image
			"AlbumBG1":
				image = UrgalSurface.new(640, 480, Color8(32, 80, 190)).image
			"AlbumBtnExit":
				image = UrgalSurface.new(60, 56, Color8(50, 60, 70)).image
				image.fill_rect(Rect2i(0, 28, 60, 14), Color8(250, 180, 45))
			"Menu08":
				image = UrgalSurface.new(180, 120, Color8(90, 175, 35)).image
			"Wait":
				image = UrgalSurface.new(240, 352, Color8(240, 240, 240)).image
				image.fill_rect(Rect2i(0, 72, 240, 28), Color8(250, 35, 210))
			NOISE:
				if bad_mask:
					return UrgalSurface.new(8, 8, Color.BLACK).image.save_png_to_buffer()
				image = UrgalSurface.new(640, 480, Color8(0, 0, 0)).image
				image.fill_rect(Rect2i(210, 0, 210, 480), Color8(111, 124, 128))
				image.fill_rect(Rect2i(420, 0, 220, 480), Color8(240, 240, 240))
			_:
				return PackedByteArray()
		return image.save_png_to_buffer()


class CanvasProbe extends RefCounted:
	# Observe the pixels handed to ImageTexture, not merely the mutable
	# backing canvas. This is a CPU submission check, not display readback.
	var counts := Vector2i.ZERO
	var paired := true
	var pixels := PackedByteArray()

	func _init(fb: UrgalFramebuffer) -> void:
		fb.texture.changed.connect(_texture_changed)
		fb.canvas_submitted.connect(_canvas_submitted)

	func _texture_changed() -> void:
		counts.x += 1

	func _canvas_submitted(_sequence: int, _stamp: int, image: Image) -> void:
		counts.y += 1
		paired = paired and counts.x == counts.y
		pixels = image.get_data()

	func matches(before: Vector2i, deliveries: int, expected: Image) -> bool:
		return counts == before + Vector2i.ONE * deliveries and paired \
			and pixels == expected.get_data()


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("[FAIL] ", message)


func _button(at: Vector2, pressed: bool, button := MOUSE_BUTTON_LEFT, canceled := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = at
	ev.pressed = pressed
	ev.button_index = button
	ev.canceled = canceled
	root.push_input(ev, true)


func _key(code: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	root.push_input(ev, true)


func _copy(p: KogadoHyMainPlayer) -> Image:
	return p.framebuffer.surface.image.duplicate()


func _rgb(a: Color, b: Color, w: int) -> Color:
	return Color8((a.r8 * (128 - w) + b.r8 * w) >> 7, (a.g8 * (128 - w) + b.g8 * w) >> 7,
		(a.b8 * (128 - w) + b.b8 * w) >> 7)


func _wait_at(atlas: Image, loc: Vector2i, row: int) -> Color:
	var point := loc - WAIT_ORIGIN
	if not Rect2i(Vector2i.ZERO, Vector2i(240, 72)).has_point(point):
		return Color.BLACK
	if row > 0 and point.y >= 44:
		point.y += 28 * row
	return atlas.get_pixelv(point)


func _player(game: String, bad_mask := false) -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		return null
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	if game.is_empty():
		p.engine.profile = SrTitleProfile.new()
		var art := Art.new()
		art.bad_mask = bad_mask
		p.vfs.mount_provider("SR", art)
		p.surface_renderer.set_title_form(Forms.title())
		p.enter_title()
	elif p.boot_game(game) != OK:
		p.free()
		return null
	return p


func _album(p: KogadoHyMainPlayer, probe: CanvasProbe) -> Image:
	p.open_album_menu()
	var at := Vector2(p.extra_ui_renderer.component_rect("TAlbumMenu", "ExitBtn").get_center())
	for button in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_WHEEL_UP]:
		_button(at, true, button)
		_button(at, false, button)
	_button(at, true)
	_button(at, false, MOUSE_BUTTON_LEFT, true)
	_button(at, false)
	_button(at, true)
	_button(Vector2(641, 480), false)
	_expect(p.app_state == p.AppState.ALBUM_MENU, "non-left, cancellation and clipped release cannot leave Album")
	var before := probe.counts
	_button(at, true)
	var held := _copy(p)
	_expect(p.app_state == p.AppState.ALBUM_MENU and probe.matches(before, 1, held),
		"Album Exit press submits the held frame without leaving")
	before = probe.counts
	_button(at, false)
	_expect(p.app_state == p.AppState.TITLE_RETURN and probe.matches(before, 0, held),
		"Album Exit release retains the already submitted source")
	return held


func _avg(p: KogadoHyMainPlayer, probe: CanvasProbe) -> Image:
	var vm := SR01ScriptVM.new()
	vm.waiting_stage = true
	p.engine.vm = vm
	p.avg_mes_visible = true
	p.app_state = p.AppState.AVG
	p._render_current_state()
	_button(Vector2(5, 5), true, MOUSE_BUTTON_RIGHT)
	Isolation.deliver_menu_phases(p)
	var save := Vector2.ZERO
	var leave := Vector2.ZERO
	for row in p.system_ui_renderer.menu_win.get_paint_rows():
		if row.id == "save": save = Vector2(row.rect.get_center())
		if row.id == "title": leave = Vector2(row.rect.get_center())
	_expect(leave != Vector2.ZERO and p.avg_menu_open, "AVG raw right press opens authored menu")
	_button(save, true)
	_button(save, false)
	_expect(p.system_ui_renderer.menu_win.is_ready(), "disabled Save cannot commit from a stage wait")
	_key(KEY_ESCAPE)
	Isolation.deliver_menu_phases(p)
	_expect(not p.avg_menu_open and p.app_state == p.AppState.AVG, "cancel closes MenuWin without a supervisor return")
	_button(Vector2(5, 5), true, MOUSE_BUTTON_RIGHT)
	Isolation.deliver_menu_phases(p)
	var before := probe.counts
	_button(leave, true)
	p._process(20.0 / 30.0)
	_expect(p.avg_menu_open and p.system_ui_renderer.menu_win.is_ready() and probe.matches(before, 0, _copy(p)),
		"AVG Title press retains the settled menu frame until release")
	_button(leave, false)
	_expect(p.app_state == p.AppState.AVG and probe.matches(before, 1, _copy(p)),
		"AVG Title release submits the start of menu close before the return")
	before = probe.counts
	Isolation.deliver_menu_phases(p, 12)
	var held := _copy(p)
	_expect(probe.matches(before, 12, held), "AVG menu close submits its last outgoing frame")
	before = probe.counts
	p._process(1.0 / 30.0)
	_expect(p.app_state == p.AppState.TITLE_RETURN and probe.matches(before, 0, held),
		"AVG supervisor handoff retains the last submitted outgoing frame")
	return held


func _phase_pixels(p: KogadoHyMainPlayer, probe: CanvasProbe, outgoing: Image, title: Image, label: String) -> void:
	var atlas := p.surface_renderer.load_surface("SR/Wait")
	var noise := p.surface_renderer.load_surface("SR/" + NOISE)
	if atlas == null or noise == null:
		_expect(false, label + " missing exact Wait/Noise resources")
		return
	var load_at := Vector2(p.surface_renderer.title_rect("load").get_center())
	_expect(p.app_state != p.AppState.TITLE and _copy(p).get_data() == outgoing.get_data(),
		label + " release retains frozen outgoing before first tick")
	var before := probe.counts
	_button(load_at, true)
	_button(load_at, false)
	_key(KEY_ESCAPE)
	p._process(0.0)
	_expect(p.app_state == p.AppState.TITLE_RETURN and probe.matches(before, 0, outgoing),
		label + " ignores early input and a zero-delta delivery")
	var previous_tick := 0
	for tick in [1, 16, 32]:
		before = probe.counts
		p._process(float(tick - previous_tick) / 30.0)
		previous_tick = tick
		var frame := _copy(p)
		_expect(probe.matches(before, 1, frame), label + " source→Wait tick%d submits its own texture update" % tick)
		for loc in WATCH:
			_expect(frame.get_pixelv(loc) == _rgb(outgoing.get_pixelv(loc), _wait_at(atlas.image, loc, 0), tick * 4),
				label + " source→Wait tick%d pixel %s" % [tick, loc])
	var wait0 := _copy(p)
	before = probe.counts
	var offscreen := UrgalSurface.new(640, 480, Color.WHITE)
	_expect(p.surface_renderer.paint_title_base_into(offscreen) and offscreen.image.get_data() == title.get_data(),
		label + " offscreen Title contains the complete image including alpha buttons")
	_expect(_copy(p).get_data() == wait0.get_data() and probe.matches(before, 0, wait0),
		label + " offscreen Title assembly neither changes nor submits the live Wait surface")
	# A delayed preparation tick shows heartbeat 1 before the Noise stage.
	p._process(1.0)
	var expected_wait := UrgalSurface.new(640, 480, Color.BLACK).image
	expected_wait.blit_rect(atlas.image, Rect2i(0, 0, 240, 72), WAIT_ORIGIN)
	expected_wait.blit_rect(atlas.image, Rect2i(0, 72, 240, 28), WAIT_ORIGIN + Vector2i(0, 44))
	_expect(_copy(p).get_data() == expected_wait.get_data() and probe.matches(before, 1, expected_wait),
		label + " preparation submits only the complete heartbeat")
	before = probe.counts
	p._process(0.0)
	_expect(probe.matches(before, 0, expected_wait), label + " no elapsed reveal cannot submit preassembled Title")
	previous_tick = 0
	for tick in [1, 16]:
		before = probe.counts
		p._process(float(tick - previous_tick) / 30.0)
		previous_tick = tick
		var reveal := _copy(p)
		_expect(probe.matches(before, 1, reveal), label + " Noise tick%d submits its own texture update" % tick)
		for loc in WATCH:
			var mask := noise.image.get_pixelv(loc)
			var m := int((mask.r8 + mask.g8 + mask.b8) / 3)
			var w := (17 * clampi(m + tick * 8 - 240, 0, 15) + 1) >> 1
			_expect(reveal.get_pixelv(loc) == _rgb(_wait_at(atlas.image, loc, 1), title.get_pixelv(loc), w),
				label + " Noise tick%d removes Wait pixels by native mask at %s" % [tick, loc])
	_button(load_at, true) # No matching press can leak from inside the wipe.
	before = probe.counts
	var terminal: Array[Array] = []
	var witness := func(seq: int) -> void: terminal.append([seq, p.app_state, probe.pixels == title.get_data()])
	p._title_return.terminal_title_submitted.connect(witness)
	p._process(16.0 / 30.0)
	p._title_return.terminal_title_submitted.disconnect(witness)
	_expect(p.app_state == p.AppState.TITLE and _copy(p).get_data() == title.get_data() and probe.matches(before, 1, title),
		label + " terminal Title pixels become the only active page and texture")
	_expect(terminal == [[p.framebuffer.perf_submit_sequence, p.AppState.TITLE_RETURN, true]],
		label + " endpoint receipt is exactly the submitted full Title image before ownership unlock")
	before = probe.counts
	_button(load_at, false)
	_expect(p.app_state == p.AppState.TITLE and probe.matches(before, 0, title),
		label + " late release cannot retarget or repaint the new Title")
	_button(load_at, true)
	_button(load_at, false)
	_expect(p.app_state == p.AppState.LOAD_MENU, label + " fresh matching action works after presentation")


func _missing_rule_fallback() -> void:
	var p := _player("", true)
	if p == null:
		_expect(false, "Malformed Noise fixture cannot boot")
		return
	var title := _copy(p)
	_album(p, CanvasProbe.new(p.framebuffer))
	p._process(12.0) # A late frame must still publish the whole Wait0 first.
	var wait := p.surface_renderer.load_surface("SR/Wait")
	_expect(p.app_state != p.AppState.TITLE and _copy(p).get_pixelv(WAIT_ORIGIN) == wait.image.get_pixel(0, 0),
		"late arrival still presents Wait0")
	p._process(0.0)
	_expect(p.app_state == p.AppState.TITLE and _copy(p).get_data() == title.get_data(),
		"malformed exact Noise falls back to Title without locking input")
	p.free()


func _run() -> void:
	OS.unset_environment("KOGADO_SR_DIR")
	_missing_rule_fallback()
	var cases := [""]
	var original := OS.get_environment("URGAL_SR_DIR")
	if not original.is_empty():
		cases.append(original)
	for game: String in cases:
		for route: String in ["Album", "AVG MenuWin"]:
			var p := _player(game)
			if p == null:
				_expect(false, route + " cannot boot")
				continue
			var title := _copy(p)
			var probe := CanvasProbe.new(p.framebuffer)
			var outgoing := _album(p, probe) if route == "Album" else _avg(p, probe)
			_phase_pixels(p, probe, outgoing, title, route)
			p.free()
	print("Hy Title return failures=", _failures)
	quit(1 if _failures else 0)
