extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const SlotFixture := preload("res://tests/test_hy_vm_resume.gd")
const TICK := 1.0 / 30.0
const PANE := Vector2i(26, 210)


class StoryFixture extends RefCounted:
	var bytes := PackedByteArray()

	func has_entry(path: String) -> bool:
		return path == "a01"

	func read_entry(_path: String) -> PackedByteArray:
		return bytes

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _expect(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	var cfg := HyConfigState.new()
	_expect(cfg.auto_delay == 2000 and is_equal_approx(cfg.get_auto_advance_delay(), 2.0),
		"native ADV default is two seconds")
	for ms in [0, 37, 100, 1234, 2000, 4999, 5000]:
		cfg.from_sr_ini("[SR]\r\nAutoSkipWait=%d\r\n" % ms)
		_expect(cfg.auto_delay == ms and cfg.to_sr_ini().contains("AutoSkipWait=%d\r\n" % ms),
			"native INI millisecond round trip %d" % ms)
		var roundtrip := HyConfigState.new()
		var json: Dictionary = JSON.parse_string(JSON.stringify(cfg.to_dict()))
		roundtrip.from_dict(json)
		_expect(roundtrip.auto_delay == ms, "new JSON preserves ms including 0..100")
	cfg.from_sr_ini("AutoSkipWait=9000")
	_expect(cfg.auto_delay == 5000, "clamp above native track max")
	cfg.from_sr_ini("AutoSkipWait=-1")
	_expect(cfg.auto_delay == 0, "clamp below native track min")
	cfg.from_sr_ini("AutoSkipWait=invalid")
	_expect(cfg.auto_delay == 0, "leave existing value on malformed input")
	for ms in [0, 25, 100, 2000, 5000]:
		cfg.from_dict({"auto_delay": ms})
		_expect(cfg.auto_delay == ms, "untagged JSON preserves literal %d ms" % ms)
	cfg.from_dict({"auto_delay": 99, "auto_delay_ms": 37})
	_expect(cfg.auto_delay == 37, "explicit new ms key takes precedence")
	cfg.set_slider_value("auto_delay", 1234)
	_expect(is_equal_approx(cfg.get_auto_advance_delay(), 37.0 / 30.0), "native AUTO tick truncation")
	_panel()
	await _runtime_option()
	print("Hy AutoSkipWait failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _panel() -> void:
	var player := KogadoHyMainPlayer.new()
	var old := OS.get_environment("KOGADO_SR_DIR")
	var had_old := OS.has_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, player)
	if had_old:
		OS.set_environment("KOGADO_SR_DIR", old)
	if not attached:
		_expect(false, "attach isolated player")
		player.free()
		return
	var resources := OS.get_environment("URGAL_SR_DIR")
	if not resources.is_empty():
		_expect(player.boot_game(resources) == OK, "boot mounted original assets")
		# Private copies may ship a user-edited INI; the default is tested
		# separately. Compare against the original file's literal ms value.
		var ini_path := resources.path_join("SR.ini")
		var expected_ms := 2000
		if FileAccess.file_exists(ini_path):
			var ini := FileAccess.get_file_as_string(ini_path)
			var pattern := RegEx.create_from_string("(?m)^[ \t]*AutoSkipWait[ \t]*=[ \t]*([+-]?[0-9]+)[ \t]*\r?$")
			for found in pattern.search_all(ini):
				expected_ms = clampi(found.get_string(1).to_int(), 0, 5000)
		_expect(player.config_state.auto_delay == expected_ms, "private SR.ini opens at its literal native wait")
	var wipe := preload("res://tests/kogado_hy/manual_page_wipe.gd").new()
	player._page_wipe = wipe
	player.open_config_menu()
	if player._page_wipe.active():
		wipe.advance(player, 32.0 / 30.0) # terminal composite
		wipe.advance(player, 0.0) # separate completion dispatch
	var cfg := player.config_state
	var layout := player.system_ui_renderer.config_layout
	var left := layout.rect("auto_delay_l").get_center()
	var right := layout.rect("auto_delay_r").get_center()
	cfg.set_slider_value("auto_delay", 1730)
	player.handle_logical_click(left)
	_expect(cfg.auto_delay == 1700, "native left snaps to previous 100ms")
	player.handle_logical_click(left)
	_expect(cfg.auto_delay == 1600, "native left boundary moves one full step")
	cfg.set_slider_value("auto_delay", 1730)
	player.handle_logical_click(right)
	_expect(cfg.auto_delay == 1800, "native right snaps to next 100ms")
	cfg.set_slider_value("auto_delay", 0)
	player.handle_logical_click(left)
	_expect(cfg.auto_delay == 0, "native arrow lower bound")
	cfg.set_slider_value("auto_delay", 5000)
	player.handle_logical_click(right)
	_expect(cfg.auto_delay == 5000, "native arrow upper bound")
	player.handle_logical_click(layout.rect("auto_delay").get_center())
	_expect(cfg.auto_delay == 2500, "Config midpoint uses 0..5000 ms scale")
	player.close_system_screen()
	var fresh := HyConfigState.new()
	_expect(fresh.load_from_sandbox(player.saves) and fresh.auto_delay == 2500
		and player.saves.read_bytes("SR.ini").get_string_from_ascii().contains("AutoSkipWait=2500\r\n"),
		"real Config close persists matching JSON and native INI")
	player.config_state = fresh
	var vm := SR01ScriptVM.new()
	vm.code = PackedByteArray([0x49, 0])
	vm.waiting_click = true
	player.engine.vm = vm
	player.app_state = player.AppState.AVG
	player.avg_auto_mode = true
	player._process(2.499)
	_expect(vm.pc == 0 and vm.waiting_click, "AUTO waits for configured 2.5 seconds")
	player._process(0.002)
	_expect(vm.pc == 2 and vm.waiting_click, "AUTO advances to the next authored wait once")
	vm.pc = 0
	player.config_state.set_slider_value("auto_delay", 1234)
	player._process(36.0 / 30.0)
	_expect(vm.pc == 0, "nonmultiple delay cannot advance on tick 36")
	player._process(1.0 / 30.0 + 0.000001)
	_expect(vm.pc == 2, "1234ms advances on native truncated tick 37")
	vm.pc = 0
	player.config_state.set_slider_value("auto_delay", 0)
	player._process(0.0)
	_expect(vm.pc == 0, "literal zero still waits a native tick")
	player._process(1.0 / 30.0)
	_expect(vm.pc == 2, "literal zero uses one tick, not the old 540ms floor")
	vm.code = PackedByteArray([0x49, 0, 0x49, 0])
	vm.pc = 0
	player.config_state.set_slider_value("auto_delay", 1000)
	player._process(0.75)
	player.advance_or_confirm()
	_expect(vm.pc == 2 and not player.avg_auto_mode and is_zero_approx(player.avg_auto_accum),
		"manual advance cancels Auto and resets elapsed time at the next wait")
	player._process(1.3)
	_expect(vm.pc == 2, "cancelled Auto cannot consume the next wait")
	player.avg_auto_mode = true
	player._process(0.3)
	_expect(vm.pc == 2, "re-enabled Auto does not inherit 750ms from the prior line")
	player._process(0.701)
	_expect(vm.pc == 4 and player.avg_auto_mode, "scheduled Auto still advances after its own full second")
	player.free()


func _pointer(p: KogadoHyMainPlayer, pos: Vector2i, pressed: bool, button := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = Vector2(pos) + Vector2(0.5, 0.5)
	event.pressed = pressed
	event.button_index = button
	p.get_viewport().push_input(event, true)


func _click(p: KogadoHyMainPlayer, pos: Vector2i) -> void:
	Isolation.authored_click(p, Vector2(pos))


func _finish_option_wipe(p: KogadoHyMainPlayer) -> void:
	for _i in range(40):
		if not p._page_wipe.active():
			return
		p._process(TICK)


func _set_from_option(p: KogadoHyMainPlayer, ms: int) -> void:
	p.enter_title()
	_click(p, p.surface_renderer.title_rect("config").get_center())
	_finish_option_wipe(p)
	var layout := p.system_ui_renderer.config_layout
	_expect(p.app_state == p.AppState.CONFIG_MENU and layout.uses_authored_form, "normal Option release owns the authored form")
	if ms == 2000:
		_click(p, layout.rect("adv_default").get_center())
	else:
		var rail := layout.rect("auto_delay")
		var end := rail.end.x - 1 if ms == 5000 else rail.position.x
		_click(p, Vector2i(end, rail.get_center().y))
		for _i in range(0 if ms == 5000 else ms / 100):
			var marker := layout.rect("auto_delay_r").get_center()
			var before := p.config_state.auto_delay
			_pointer(p, marker, true)
			_expect(p.config_state.auto_delay == before, "Auto delay arrow is release-owned")
			_pointer(p, marker, false)
	_click(p, layout.rect("cfg_exit").get_center())
	_finish_option_wipe(p)
	var restored := HyConfigState.new()
	_expect(p.app_state == p.AppState.TITLE and restored.load_from_sandbox(p.saves) and restored.auto_delay == ms
		and p.saves.read_bytes("SR.ini").get_string_from_ascii().contains("AutoSkipWait=%d\r\n" % ms),
		"ordinary return writes both isolated settings and keeps %d ms" % ms)
	p.config_state = restored


func _start_auto(p: KogadoHyMainPlayer) -> void:
	p.enter_title()
	_click(p, p.surface_renderer.title_rect("start").get_center())
	for _i in range(15):
		if p.app_state == p.AppState.AVG and p.engine.vm.waiting_click:
			break
		p._process(TICK)
	_expect(p.app_state == p.AppState.AVG and p.engine.vm.waiting_click and p.engine.vm.message_buffer == "A",
		"normal Start reaches first generated authored click wait")
	var auto := p.surface_renderer.subwin_rect("MesAuto").get_center()
	_pointer(p, auto, true)
	_expect(not p.avg_auto_mode, "actual Auto down does not select")
	_pointer(p, auto, false)
	_expect(p.avg_auto_mode and p.avg_auto_accum == 0.0, "actual Auto release starts the waiting lane")


func _boundary(p: KogadoHyMainPlayer, deltas: Array, label: String) -> void:
	_start_auto(p)
	var vm := p.engine.vm
	var area := p.surface_renderer.subwin_rect("MesText")
	var origin := area.position + Vector2i(0, p.surface_renderer.font._font_size - 3)
	var first := [0, 0]
	var delivery := [0]
	var saw_ink := func(sequence: int, _usec: int, image: Image) -> void:
		if first[0] == 0 and image.get_pixelv(origin + Vector2i(4, 0)) == Color.WHITE:
			first.assign([delivery[0], sequence])
	_expect(p.framebuffer.surface.image.get_pixelv(origin) == Color.WHITE
		and p.framebuffer.surface.image.get_pixelv(origin + Vector2i(4, 0)) != Color.WHITE,
		"actual first-dialogue and fresh-dialogue pixels are distinct")
	p.framebuffer.canvas_submitted.connect(saw_ink)
	var original_wait := vm.pc
	for i in deltas.size():
		delivery[0] = i + 1
		p._process(deltas[i])
		if i < deltas.size() - 1:
			_expect(vm.waiting_click and vm.pc == original_wait and first[0] == 0, "no premature Auto dispatch: " + label)
	var exact: bool = first[0] == deltas.size() and vm.dialogue_log.size() == 2 and vm.message_buffer == "B"
	if not exact:
		delivery[0] += 1
		p._process(TICK)
	_expect(exact, "first fresh CPU ink belongs to the exact configured deadline: " + label)
	p.framebuffer.canvas_submitted.disconnect(saw_ink)
	p._process(0.0)
	_expect(vm.waiting_click and vm.dialogue_log.size() == 2 and p.avg_auto_accum == 0.0,
		"new authored wait gets no leftover frame debt")
	print("Hy Auto Option ", label, " expected=", deltas.size(), " submitted=", first[0])


func _hold_controls(p: KogadoHyMainPlayer) -> void:
	var auto := p.surface_renderer.subwin_rect("MesAuto").get_center()
	for action in ["hide", "disable"]:
		_start_auto(p)
		var vm := p.engine.vm
		p._process(0.1)
		if action == "hide":
			_click(p, p.surface_renderer.subwin_rect("MesLook").get_center())
			for _i in range(6):
				p._process(TICK)
			p._process(0.25)
			_expect(p.manual_mes_is_hidden(), "dialogue hold keeps its own input owner")
			_click(p, PANE)
			for _i in range(6):
				p._process(TICK)
		elif action == "disable":
			_click(p, auto)
			p._process(0.3)
			_expect(not p.avg_auto_mode, "ordinary Auto release really disables the scheduler")
			_click(p, auto)
		p._process(0.1 - 0.000001)
		p._process(0.0)
		_expect(vm.waiting_click and vm.message_buffer == "A", "no new elapsed time leaks through " + action)
		p._process(0.000001)
		_expect(vm.message_buffer == "B" and p.avg_auto_mode, "existing elapsed ownership retained: " + action)


func _ordinary_confirm(p: KogadoHyMainPlayer, pointer: bool) -> void:
	if pointer:
		_click(p, PANE)
	else:
		Isolation.authored_key(p, KEY_ENTER, true)
		Isolation.authored_key(p, KEY_ENTER, false)


func _manual_controls(p: KogadoHyMainPlayer, src: StoryFixture) -> void:
	var skip := p.surface_renderer.subwin_rect("MesSkip").get_center()
	for pointer: bool in [true, false]:
		for mode in ["auto", "skip"]:
			_start_auto(p)
			if mode == "skip":
				_click(p, skip)
			_expect(p.avg_skip_mode == (mode == "skip") and p.avg_auto_mode == (mode == "auto"),
				"real button action selects the requested mode")
			_ordinary_confirm(p, pointer)
			p._process(0.0) # Closed instant reveal reaches its authored next wait.
			var vm := p.engine.vm
			_expect(vm.waiting_click and vm.message_buffer == "B" and vm.authored_text_was_read,
				"actual manual confirm consumes exactly the current already-read wait")
			_expect(not p.avg_auto_mode and not p.avg_skip_mode and p.avg_auto_accum == 0.0,
				"normal %s turns off %s at a click wait" % ["pointer" if pointer else "Enter", mode])
			p._process(0.3)
			_expect(vm.waiting_click and vm.message_buffer == "B", "manual confirm cannot leave scheduled advance")

	# The same ordinary controls fill a real unfinished reveal without
	# also consuming the next wait or retaining the automatic mode.
	src.bytes = _option_story_bytes(false, true)
	for pointer: bool in [true, false]:
		_start_auto(p)
		p._process(0.201)
		var vm := p.engine.vm
		_expect(vm.revealing_text and vm.message_buffer == "B" and p.avg_auto_mode,
			"scheduled Auto reaches an actual unfinished reveal and stays selected")
		_ordinary_confirm(p, pointer)
		_expect(vm.waiting_click and not vm.revealing_text and vm.message_buffer == "B"
			and not p.avg_auto_mode, "normal confirm cancels Auto during reveal without crossing next wait")
		p._process(0.3)
		_expect(vm.waiting_click and vm.message_buffer == "B", "newly finished reveal remains at its wait")
	src.bytes = _option_story_bytes(false)


func _silent_sample(seconds: float) -> AudioStreamWAV:
	# Hand-authored silence solely for exercising the real playback state.
	var sample := AudioStreamWAV.new()
	var pcm := PackedByteArray()
	sample.mix_rate = 22050
	pcm.resize(roundi(sample.mix_rate * seconds))
	sample.data = pcm
	return sample


func _voice_hold(p: KogadoHyMainPlayer) -> void:
	var voice := p.audio_mgr.voice_player
	var se := p.audio_mgr.se_player
	for natural_end: bool in [false, true]:
		_start_auto(p)
		var vm := p.engine.vm
		p._process(0.1)
		var sample := _silent_sample(0.35)
		voice.stream = sample
		voice.play()
		_expect(voice.playing, "test voice transport is actually active")
		p._process(0.5)
		_expect(vm.waiting_click and vm.message_buffer == "A" and p.avg_auto_mode
			and is_equal_approx(p.avg_auto_accum, 0.1) and voice.playing,
			"natural Auto neither consumes nor charges elapsed ticks nor cuts active voice")
		if natural_end:
			var deadline := Time.get_ticks_msec() + 1500
			while voice.playing and Time.get_ticks_msec() < deadline:
				await process_frame
		else:
			p.audio_mgr.stop_voice()
		_expect(not voice.playing and voice.stream == sample, "real playback ended while assigned resource remains")
		se.stream = _silent_sample(0.35)
		se.play()
		p._process(0.1 - 0.000001)
		p._process(0.0)
		_expect(vm.waiting_click and vm.message_buffer == "A", "ended voice resumes only the remaining Auto budget")
		p._process(0.000001)
		p._process(0.0)
		_expect(vm.waiting_click and vm.message_buffer == "B" and p.avg_auto_mode and se.playing,
			"Auto resumes after finished voice, independent SE does not block or get cut")
		se.stop()


func _runtime_option() -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		p.free()
		_expect(false, "isolated runtime Option player")
		return
	p.set_process(false)
	p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.position = Vector2.ZERO
	p.framebuffer.size = Vector2(640, 480)
	p.engine.profile = SrTitleProfile.new()
	p.system_data.authored_reads.load_from(p.saves)
	p.engine.vm = SR01ScriptVM.new()
	p._connect_vm_signals()
	var r := p.surface_renderer
	r._surface_cache["SR/TitleBack"] = UrgalSurface.new(640, 480, Color.BLACK)
	for key in ["TitleStart", "TitleOption"]:
		r._surface_cache["SR/" + key] = UrgalSurface.new(46, 66, Color.DARK_BLUE)
	r._surface_cache["SR/MesAuto"] = UrgalSurface.new(17, 119, Color.GREEN)
	r.set_title_form(Forms.title())
	var src := StoryFixture.new()
	src.bytes = _option_story_bytes(false)
	p.vfs.mount_provider("Script", src)
	for i in range(3):
		var ink := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
		ink.fill(Color.WHITE)
		r.font._glyph_cache[65 + i] = {"img": ink, "off": Vector2i(i * 4, 0), "adv": 8}
	_set_from_option(p, 200)
	for hz in [30, 60, 120]:
		var deltas := []
		deltas.resize(hz / 5)
		deltas.fill(1.0 / hz)
		_boundary(p, deltas, "200ms %dHz" % hz)
	_boundary(p, [0.2 - 0.000001, 0.0, 0.000001], "200ms 1us short plus zero")
	_hold_controls(p)
	_manual_controls(p, src)
	await _voice_hold(p)
	_set_from_option(p, 500)
	_boundary(p, [TICK / 2, TICK / 4, TICK * 1.25, 0.0, TICK * 2.25, TICK * 3.5,
		TICK, TICK * 5, TICK * 1.25], "500ms jitter")
	var micros := [57836, 31052, 4908, 70993, 159641, 62846, 28967, 83757]
	_boundary(p, micros.map(func(us: int) -> float: return us / 1000000.0), "500ms mixed microseconds")
	_set_from_option(p, 2000)
	var default_deltas := []
	default_deltas.resize(120)
	default_deltas.fill(1.0 / 60.0)
	_boundary(p, default_deltas, "2000ms default 60Hz")
	_set_from_option(p, 0)
	_boundary(p, [0.0, TICK / 2, 0.0, TICK / 2], "0ms minimum logical tick")
	src.bytes = _option_story_bytes(true)
	_visible_wet_auto(p)
	p.free()


func _option_story_bytes(wet: bool, slow_second := false) -> PackedByteArray:
	var builder := SlotFixture.new()
	var data := builder.make_script().slice(0, 66)
	builder.free()
	# Authored instant A; WAIT; clear and output B; WAIT; clear and output C; WAIT.
	var ops := ("0100000000004500" + ("01000400000069006a00" if wet else "")
		+ "010001000000400049004200" + ("6b00" if wet else "")
		+ ("0100640000004500" if slow_second else "")
		+ "010002000000400049004200010003000000400049000f00").hex_decode()
	var strings := PackedByteArray([3, 0, 65, 3, 0, 66, 3, 0, 67])
	data.encode_u32(32, 14 + ops.size())
	data.encode_u32(40, 66 + ops.size())
	data.encode_u32(44, strings.size())
	data.encode_u32(48, 3)
	data.encode_u32(52, 14 + ops.size())
	data.encode_u32(60, ops.size())
	data.append_array(ops)
	data.append_array(strings)
	return data

func _strip(tile: int, colors: Array) -> UrgalSurface:
	var art := UrgalSurface.new(tile, tile * colors.size())
	for i in colors.size():
		art.image.fill_rect(Rect2i(0, i * tile, tile, tile), colors[i])
	return art


func _visible_wet_auto(p: KogadoHyMainPlayer) -> void:
	_set_from_option(p, 5000)
	var r := p.surface_renderer
	var auto_colors := [Color.DARK_BLUE, Color.PURPLE, Color.RED, Color.GREEN, Color.BLUE, Color.ORANGE, Color.GRAY]
	var wait_colors := [Color.DARK_BLUE, Color.SALMON, Color.YELLOW, Color.LIGHT_BLUE, Color.FUCHSIA, Color.DARK_RED, Color.WHITE]
	r._surface_cache["SR/MesAuto"] = _strip(17, auto_colors)
	r._surface_cache["SR/MesWait"] = _strip(20, wait_colors)
	_start_auto(p)
	var vm := p.engine.vm
	var wait_pc := vm.pc
	var viewport_image := p.framebuffer.surface.image
	var auto_point := r.subwin_rect("MesAuto").get_center()
	var wait_point := r.subwin_rect("MesWait").get_center()
	_expect(vm.rain_active and vm.waiting_click and p.avg_mes_visible
		and p.framebuffer.surface.image.get_pixelv(auto_point) == Color.RED
		and r._avg_panels().tree.visible("MesWait"), "actual wet waited text, selected Auto and visible wait icon")

	var trace := HashingContext.new()
	trace.start(HashingContext.HASH_SHA256)
	var observe := func() -> void:
		trace.update(viewport_image.get_data())
		trace.update(var_to_bytes([p.avg_rain_time, r._last_rain_time, r.rain_effect.tick_counter,
			r.rain_effect._time_accum, r.rain_effect.x, r.rain_effect.y, p.avg_anim_tick,
			r.wait_tick(false), p.avg_auto_accum, vm.rain_active, vm.pc, vm.click_wait_epoch]))
	p.framebuffer.perf_sample = true

	# The earlier #600 path already avoids these duplicates when Auto is off.
	_click(p, auto_point)
	var spans := {"ordinary": [TICK / 2], "zero": [0.0], "30 Hz": [TICK],
		"60 Hz": [TICK / 2], "120 Hz": [TICK / 4], "jitter": [0.0, TICK / 4, TICK / 3, TICK * 1.17, TICK * 2, 0.0]}
	var auto_edges := 0
	var wait_edges := 0
	for lane in spans:
		if lane == "zero":
			_click(p, auto_point)
		_expect(p.avg_auto_mode == (lane != "ordinary"), "ordinary Auto toggle owns visible rainy case: " + lane)
		var before_lane := p.framebuffer.perf_submit_sequence
		var duplicate := 0
		var changed := 0
		for i in range(36):
			var before := p.framebuffer.perf_submit_sequence
			var old_frame := viewport_image.get_data()
			var old_auto := viewport_image.get_pixelv(auto_point)
			var old_wait := viewport_image.get_pixelv(wait_point)
			var dt: float = spans[lane][i % spans[lane].size()]
			p._process(dt)
			var differs := viewport_image.get_data() != old_frame
			var emits := p.framebuffer.perf_submit_sequence - before
			var drawn_auto := viewport_image.get_pixelv(auto_point)
			var drawn_wait := viewport_image.get_pixelv(wait_point)
			auto_edges += int(drawn_auto != old_auto)
			wait_edges += int(drawn_wait != old_wait)
			var tick: int = p.build_avg_render_state().auto_anim_tick
			_expect(not p.avg_auto_mode or drawn_auto == auto_colors[[2, 3, 4, 3][(tick / 3) % 4]],
				"real selected Auto round-trip pixels follow the visible clock")
			_expect(drawn_wait == wait_colors[(r.wait_tick(false) / 3) % 7],
				"real animated wait pixels follow their independent clock")
			changed += int(differs)
			duplicate += int(not differs and emits != 0)
			_expect(emits == 1 if differs else emits <= 1, "each changed full CPU canvas reached a texture")
			_expect(vm.waiting_click and vm.pc == wait_pc and p._presented_avg.get("rain_time") == p.avg_rain_time,
				"same authored wait and committed rain clock")
			observe.call()
		print("Hy wet Auto ", lane, " submits=", p.framebuffer.perf_submit_sequence - before_lane,
			" changed=", changed, " unchanged_submits=", duplicate)
		_expect(duplicate == 0 and (changed == 0 if lane == "zero" else changed > 0),
			"steady wet dialogue submits changed pixels only: " + lane)
	_expect(auto_edges > 0 and wait_edges > 0, "real Auto tile and wait pixels still change during the wet wait")

	# A retained/foreign plane or a held input owner cannot certify a fresh visible Auto canvas.
	for stale in [{"auto_mode": false}, {"manual_mes_cut": 5}, {"mes_visible": false}]:
		p._presented_avg.merge(stale, true)
		var before := p.framebuffer.perf_submit_sequence
		p._process(0.0)
		_expect(p.framebuffer.perf_submit_sequence == before + 1, "unproved visible Auto stamp forces a real submission")
		observe.call()
	_pointer(p, auto_point, true)
	var before_hold := p.framebuffer.perf_submit_sequence
	p._process(0.0)
	_expect(r.avg_has_capture() and p.framebuffer.perf_submit_sequence == before_hold + 1, "real pressed Auto capture remains outside the idle gate")
	_pointer(p, PANE, false)
	_expect(not r.avg_has_capture() and p.avg_auto_mode and vm.pc == wait_pc, "foreign release does not toggle or advance")

	var elapsed_before_menu := p.avg_auto_accum
	var rain_before_menu := r._last_rain_time
	for _i in range(2):
		_pointer(p, PANE, true, MOUSE_BUTTON_RIGHT)
		_pointer(p, PANE, false, MOUSE_BUTTON_RIGHT)
		Isolation.deliver_menu_phases(p)
	_expect(not p.avg_menu_open and p.avg_auto_mode and vm.pc == wait_pc
		and p.avg_auto_accum == elapsed_before_menu and r._last_rain_time == rain_before_menu,
		"ordinary MenuWin round trip retains wet dialogue but spends no AUTO/rain pause time")
	observe.call()

	# The normal Auto handler must actually consume the wait and its next
	# RainOff/TEXT, not advance the old wet clock on a speculative pre-pass.
	var spot := r.subwin_rect("MesText").position + Vector2i(4, r.font._font_size - 3)
	var arrived := [0]
	var dispatch := [false]
	var on_submit := func(_sequence: int, _usec: int, image: Image) -> void:
		if dispatch[0]:
			trace.update(image.get_data())
		if image.get_pixelv(spot) == Color.WHITE and not vm.rain_active:
			arrived[0] += 1
	var off := []
	var on_stage := func(command: String, _args: Array) -> void:
		if command == "RAIN_OFF":
			off.append(r._last_rain_time)
	p.framebuffer.canvas_submitted.connect(on_submit)
	vm.stage_command.connect(on_stage)
	p._process(5.0 - p.avg_auto_accum - 0.000001)
	observe.call()
	p._process(0.0)
	_expect(vm.pc == wait_pc and vm.waiting_click and vm.rain_active and arrived[0] == 0,
		"near deadline no new ink, RainOff or accepted Auto input")
	var last_wet_delivery := r._last_rain_time
	dispatch[0] = true
	p._process(0.000002)
	observe.call()
	p.framebuffer.canvas_submitted.disconnect(on_submit)
	vm.stage_command.disconnect(on_stage)
	_expect(vm.pc > wait_pc and vm.message_buffer == "B" and not vm.rain_active and arrived[0] == 1,
		"ordinary Auto discharges once into actual RainOff and first B CPU ink")
	_expect(off == [last_wet_delivery], "RAIN_OFF receiver precedes advancing the old rain clock on that deadline")
	p._process(0.0)
	observe.call()
	_expect(vm.dialogue_log.size() == 2 and vm.waiting_click and p.avg_auto_accum == 0.0,
		"no duplicate acceptance or leftover elapsed work")
	print("Hy wet Auto timeline=", trace.finish().hex_encode(), " auto=", auto_edges, " wait=", wait_edges,
		" accepted=", vm.dialogue_log.size() - 1, " first_submits=", arrived[0])
