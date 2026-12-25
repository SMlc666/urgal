extends SceneTree
## Asset-free exact MesWin X collapse: raw input and every offscreen frame.
const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const SlotFixture := preload("res://tests/test_hy_vm_resume.gd")
const PlaceFixture := preload("res://tests/kogado_hy/test_hy_place_label.gd")
const MotionFixture := preload("res://tests/kogado_hy/test_hy_motion_matrix.gd")
const TICK := 1.0 / 30.0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func mouse(p: KogadoHyMainPlayer, where: Vector2i, down: bool, canceled: bool = false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.canceled = canceled
	e.position = p.framebuffer.get_global_rect().position + Vector2(where) + Vector2(0.5, 0.5)
	p._input(e)


# Keyboard/pointer modal tests enter via the viewport, including real release
# routing, instead of calling button callbacks or injecting resulting states.
func viewport_mouse(p: KogadoHyMainPlayer, where: Vector2i, button: int, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = down
	e.position = p.framebuffer.get_global_rect().position + Vector2(where) + Vector2(0.5, 0.5)
	root.push_input(e, true)


func viewport_click(p: KogadoHyMainPlayer, where: Vector2i, button := MOUSE_BUTTON_LEFT) -> void:
	viewport_mouse(p, where, button, true)
	viewport_mouse(p, where, button, false)


func viewport_key(code: int, down: bool, location := KEY_LOCATION_UNSPECIFIED, echo := false) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = down
	e.location = location
	e.echo = echo
	root.push_input(e, true)


func tap(code: int) -> void:
	viewport_key(code, true)
	viewport_key(code, false)


func _tick_menu(p: KogadoHyMainPlayer) -> void:
	for i in range(HySystemUiRenderer.MenuWin.SLIDE_TICKS + 1):
		p._process(TICK)


func _test_viewport_modal_and_ctrl(p: KogadoHyMainPlayer, btn: Vector2i, outside: Vector2i) -> void:
	var vm := _seed_vm(p)
	var menu := p.system_ui_renderer.menu_win
	viewport_key(KEY_CTRL, true, KEY_LOCATION_LEFT)
	check(p._forms.ctrl_skip_held(), "viewport accepts fresh Ctrl on visible AVG")
	p.avg_skip_mode = true
	p.avg_skip_accum = 0.19
	viewport_click(p, btn)
	check(not p.avg_mes_visible and vm.waiting_click and vm.pc == 2, "viewport X release acquires modal")
	check(not p._forms.ctrl_skip_held() and p.avg_skip_mode and is_zero_approx(p.avg_skip_accum),
		"begin hide clears only momentary Ctrl and its accumulator, not independent toggle")
	p.avg_skip_mode = false
	p._process(TICK)
	tap(KEY_ESCAPE)
	viewport_click(p, outside, MOUSE_BUTTON_RIGHT)
	tap(KEY_ENTER)
	viewport_click(p, outside)
	check(not p.avg_menu_open and not p.avg_mes_visible and vm.pc == 2, "mid-hide Esc/right/left/Enter cannot change owners")
	viewport_key(KEY_CTRL, false, KEY_LOCATION_LEFT)
	viewport_key(KEY_CTRL, true, KEY_LOCATION_RIGHT)
	check(not p._forms.ctrl_skip_held(), "new Ctrl down during hide cannot latch")
	viewport_key(KEY_CTRL, false, KEY_LOCATION_RIGHT)
	for i in range(5):
		p._process(TICK)

	tap(KEY_ESCAPE)
	check(p.avg_menu_open and not p.avg_mes_visible and vm.waiting_click and vm.pc == 2,
		"settled hidden Esc opens nested MenuWin without restoring or consuming wait")
	if p.avg_menu_open:
		_tick_menu(p)
		check(menu.is_ready() and not menu.get_focus_ids().has("hide"), "nested MenuWin disables hidden message controls")
		var hide_row: Rect2i = menu.get_paint_rows()[0].rect
		viewport_click(p, hide_row.get_center())
		viewport_click(p, outside)
		check(menu.is_ready() and p.manual_mes_owns_input() and not p.avg_mes_visible and vm.pc == 2,
			"disabled row and outside click stay in top menu and cannot restore")
		tap(KEY_ESCAPE)
		_tick_menu(p)
		check(not p.avg_menu_open and p.manual_mes_owns_input() and not p.avg_mes_visible and vm.pc == 2,
			"Esc cancel closes only top MenuWin")

	viewport_click(p, outside, MOUSE_BUTTON_RIGHT)
	check(p.avg_menu_open and not p.avg_mes_visible and vm.pc == 2, "real right click reopens MenuWin on settled hide")
	if p.avg_menu_open:
		_tick_menu(p)
		viewport_mouse(p, outside, MOUSE_BUTTON_RIGHT, true)
		_tick_menu(p)
		check(not p.avg_menu_open and p.manual_mes_owns_input() and not p.avg_mes_visible and vm.pc == 2,
			"right-down cancel closes only top MenuWin")
		viewport_mouse(p, outside, MOUSE_BUTTON_RIGHT, false)
		check(not p.avg_menu_open and not p.avg_mes_visible and vm.pc == 2,
			"late right-up neither reopens nor restores")

	viewport_key(KEY_CTRL, true, KEY_LOCATION_LEFT)
	check(not p._forms.ctrl_skip_held(), "fresh Ctrl down during settled hide stays rejected")
	viewport_click(p, outside)
	check(p.avg_mes_visible and vm.waiting_click and vm.pc == 2, "left click restores but cannot consume current wait")
	p._process(TICK)
	tap(KEY_ESCAPE)
	viewport_click(p, outside, MOUSE_BUTTON_RIGHT)
	viewport_click(p, outside)
	viewport_key(KEY_CTRL, true, KEY_LOCATION_RIGHT)
	check(not p._forms.ctrl_skip_held() and not p.avg_menu_open and p.avg_mes_visible and vm.pc == 2,
		"mid-show rejects menu, left click and fresh Ctrl")
	for i in range(5):
		p._process(TICK)
	p._process(1.0)
	viewport_key(KEY_CTRL, true, KEY_LOCATION_LEFT, true)
	p._process(1.0)
	check(not p._forms.ctrl_skip_held() and vm.waiting_click and vm.pc == 2,
		"held Ctrl across restore, including auto-repeat, must not restart skip")
	viewport_key(KEY_CTRL, false, KEY_LOCATION_LEFT)
	viewport_key(KEY_CTRL, false, KEY_LOCATION_RIGHT)
	viewport_key(KEY_CTRL, true, KEY_LOCATION_RIGHT)
	check(p._forms.ctrl_skip_held(), "new Ctrl press after terminal settle is accepted")
	p._process(1.0)
	check(vm.waiting_click and vm.pc == 4, "fresh Ctrl after restoration advances exactly the existing wait")
	viewport_key(KEY_CTRL, false, KEY_LOCATION_RIGHT)
	p._process(1.0)
	check(not p._forms.ctrl_skip_held() and vm.waiting_click and vm.pc == 4,
		"physical release still stops skip globally after restoration")


func _fully_hide(p: KogadoHyMainPlayer, btn: Vector2i) -> void:
	viewport_click(p, btn)
	for i in range(6):
		p._process(TICK)
	check(p.manual_mes_is_hidden() and not p.avg_mes_visible, "picker fixture starts in settled hidden AVG")


func _open_hidden_picker(p: KogadoHyMainPlayer, action: String, state: int) -> bool:
	tap(KEY_ESCAPE)
	_tick_menu(p)
	var menu := p.system_ui_renderer.menu_win
	for row in menu.get_paint_rows():
		if row.id != action:
			continue
		var center: Vector2i = row.rect.get_center()
		viewport_mouse(p, center, MOUSE_BUTTON_LEFT, true)
		check(menu.is_ready() and p.app_state == p.AppState.AVG, action + " row down cannot commit")
		viewport_mouse(p, center, MOUSE_BUTTON_LEFT, false)
		_tick_menu(p)
		check(p.app_state == state, action + " release and modal terminal reach its picker")
		return p.app_state == state
	check(false, "MenuWin row is absent: " + action)
	return false


func _test_picker_round_trips(p: KogadoHyMainPlayer, btn: Vector2i, outside: Vector2i) -> void:
	if p.engine.profile == null:
		p.engine.profile = SrTitleProfile.new()
	var vm := _seed_vm(p)
	_fully_hide(p, btn)
	if _open_hidden_picker(p, "save", p.AppState.SAVE_MENU):
		viewport_key(KEY_CTRL, true, KEY_LOCATION_LEFT)
		p._process(1.0)
		check(not p._forms.ctrl_skip_held() and vm.waiting_click and vm.pc == 2, "Ctrl and time cannot leak through Save")
		tap(KEY_ESCAPE)
		check(p.app_state == p.AppState.AVG and p.engine.vm == vm and vm.waiting_click and vm.pc == 2,
			"Esc cancels Save to the same VM and WAIT")
		check(p.manual_mes_is_hidden() and not p.avg_mes_visible, "Save cancel preserves settled hidden MesWin")
		viewport_key(KEY_CTRL, true, KEY_LOCATION_LEFT, true)
		p._process(1.0)
		viewport_key(KEY_CTRL, false, KEY_LOCATION_LEFT)
		check(not p._forms.ctrl_skip_held() and vm.pc == 2, "Ctrl pressed in Save cannot leak after cancel")
		if p.manual_mes_is_hidden():
			viewport_click(p, outside)
			for i in range(6):
				p._process(TICK)
			check(p.avg_mes_visible and not p.manual_mes_owns_input() and vm.waiting_click and vm.pc == 2,
				"first click after Save cancel restores MesWin, not the script")

	vm = _seed_vm(p)
	_fully_hide(p, btn)
	if _open_hidden_picker(p, "load", p.AppState.LOAD_MENU):
		var layout := p.system_ui_renderer.save_layout
		var close_at: Vector2i = layout.button("close", false).rect.get_center()
		viewport_mouse(p, close_at, MOUSE_BUTTON_LEFT, true)
		check(p.app_state == p.AppState.LOAD_MENU, "Load close only on captured release")
		viewport_mouse(p, close_at, MOUSE_BUTTON_LEFT, false)
		check(p.app_state == p.AppState.AVG and p.engine.vm == vm and vm.waiting_click and vm.pc == 2,
			"click cancels Load to same VM and WAIT")
		check(p.manual_mes_is_hidden() and not p.avg_mes_visible, "Load cancel preserves settled hidden MesWin")

	# A stale picker must not resurrect the previous VM's hidden latch. This
	# deliberately changes the VM behind a still-open picker without navigation.
	vm = _seed_vm(p)
	_fully_hide(p, btn)
	if _open_hidden_picker(p, "save", p.AppState.SAVE_MENU):
		var replacement := SR01ScriptVM.new()
		p.engine.vm = replacement
		tap(KEY_ESCAPE)
		check(p.app_state == p.AppState.AVG and p.engine.vm == replacement
			and not p.manual_mes_owns_input() and p.avg_mes_visible, "picker cancel rejects stale VM identity")
		p.engine.vm = vm # Even the earlier object must not recover the stale token.
		check(not p.manual_mes_owns_input(), "stale picker token was consumed, not retained")

	vm = _seed_vm(p)
	_fully_hide(p, btn)
	if _open_hidden_picker(p, "save", p.AppState.SAVE_MENU):
		var stale_close: Vector2i = p.system_ui_renderer.save_layout.button("close", true).rect.get_center()
		viewport_mouse(p, stale_close, MOUSE_BUTTON_LEFT, true)
		p.enter_title()
		viewport_mouse(p, stale_close, MOUSE_BUTTON_LEFT, false)
		check(p.app_state == p.AppState.TITLE, "stale picker release is not a cancel in Title")
		p.app_state = p.AppState.AVG
		check(p.engine.vm == vm and not p.manual_mes_owns_input() and p.avg_mes_visible,
			"leaving picker for Title discards hidden state even if VM is reused")

	# Reuse the normal checkpoint fixture and the real pointer action; a
	# successful load must replace the VM and cannot restore the old latch.
	vm = _seed_vm(p)
	var src := SlotFixture.Source.new()
	var script_builder := SlotFixture.new()
	src.script_bytes = script_builder.make_script()
	script_builder.free()
	p.vfs.mount_provider("Script", src)
	p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
	check(vm.load_script(src.script_bytes), "load reset fixture uses valid SR01")
	vm.run_steps(1, false, false)
	vm.message_visible = true
	vm.message_buffer = "paused"
	check(vm.waiting_click and vm.pc == 16, "valid ordinary slot fixture at first WAIT")
	p._render_current_state()
	_fully_hide(p, btn)
	if _open_hidden_picker(p, "save", p.AppState.SAVE_MENU):
		var layout := p.system_ui_renderer.save_layout
		viewport_click(p, layout.tree.rect("SaveData1").get_center())
		check(p.save_selected_slot == 0, "same-scene Save selects the isolated first slot")
		var save_at: Vector2i = layout.button("action", true).rect.get_center()
		viewport_click(p, save_at)
		check(p.saves.has_file("SR00.sav") and vm.waiting_click and vm.pc == 16,
			"successful Save through viewport writes the slot without advancing the VM")
		if p.app_state == p.AppState.SAVE_MENU:
			tap(KEY_ESCAPE)
		check(p.app_state == p.AppState.AVG and p.engine.vm == vm and p.manual_mes_is_hidden() and not p.avg_mes_visible,
			"after saving, eventual return to the same scene keeps its hidden owner")
	if not p.manual_mes_is_hidden():
		_fully_hide(p, btn) # Continue replacement checks on the red baseline, too.
	if _open_hidden_picker(p, "load", p.AppState.LOAD_MENU):
		var layout := p.system_ui_renderer.save_layout
		check(p.save_selected_slot == 0 and p.save_slots_meta[0].loadable and layout.tree.visible("MenuLight")
			and p._load_backdrop == null, "same-scene Load retains the selected valid row without a title backdrop")
		var row_at := layout.tree.rect("SaveData1").get_center()
		viewport_click(p, row_at)
		check(p.save_selected_slot == 0, "real first-row click selects bound checkpoint")
		var action_at: Vector2i = layout.button("action", false).rect.get_center()
		viewport_click(p, action_at)
		check(p.app_state == p.AppState.AVG and p.engine.vm != vm and p.engine.vm.waiting_click and p.engine.vm.pc == 16,
			"successful Load through viewport installs the replacement VM")
		check(p.avg_mes_visible and not p.manual_mes_owns_input() and not p._forms.ctrl_skip_held(),
			"successful Load does not inherit the old hidden or held Ctrl state")

	# Scene activation reuses the engine VM object in this path; identity alone
	# is not sufficient to keep a suspended hidden latch.
	_fully_hide(p, btn)
	if _open_hidden_picker(p, "load", p.AppState.LOAD_MENU):
		var reused := p.engine.vm
		check(p.start_new_game("scr0001"), "new game resets the same supported scene")
		check(p.app_state == p.AppState.AVG and p.engine.vm == reused and not p.manual_mes_owns_input()
			and p.avg_mes_visible, "new scene does not inherit hidden latch even on same VM object")


func _seed_vm(p: KogadoHyMainPlayer) -> SR01ScriptVM:
	p.app_state = p.AppState.TITLE # Retire any previous active owner first.
	var vm := SR01ScriptVM.new()
	vm.message_visible = true
	vm.message_buffer = "paused"
	vm.waiting_click = true
	vm.code = PackedByteArray([0x49, 0, 0x49, 0, 0x49, 0])
	vm.pc = 2
	p.engine.vm = vm
	p.avg_visible_chars = 6
	p.config_state.mes_alpha = 0
	p.app_state = p.AppState.AVG
	p._render_current_state()
	return vm


func chrome(p: KogadoHyMainPlayer, area: Rect2i, phase: int, label: String) -> void:
	var cut := int((area.size.y >> 1) * phase / 5)
	var px := area.position.x + 7
	var image := p.framebuffer.surface.image
	var top := area.position.y + cut
	var bottom := area.end.y - cut - 1
	if cut > 0:
		check(image.get_pixel(px, top - 1) == Color.BLACK, label + " true upper crop")
		check(image.get_pixel(px, bottom + 1) == Color.BLACK, label + " true lower crop")
	if top <= bottom:
		check(image.get_pixel(px, top) == Color.RED, label + " outer top edge moves inward")
		check(image.get_pixel(px, bottom) == Color.GREEN, label + " outer lower edge moves inward")
		check(image.get_pixel(px, area.get_center().y) == Color.BLUE, label + " center back color stays in place")
	else:
		check(image.get_pixel(px, area.get_center().y) == Color.BLACK, label + " full collapse exposes stage")


# Ordinary SR01 commands start a date slide and place ribbon at one real
# click-wait. Their clocks can leave the retained chrome wholly unchanged.
func _test_hidden_hud(p: KogadoHyMainPlayer, btn: Vector2i, outside: Vector2i) -> void:
	var src := SlotFixture.Source.new()
	var builder := SlotFixture.new()
	src.script_bytes = builder.make_script().slice(0, 66)
	builder.free()
	# BG 360 (cut); 11/27 18:30; show MesWin; slide out date; label 5;
	# WAIT; label again; WAIT; live rain tier 4; WAIT; actor; WAIT; wet blend; WAIT.
	var body := ("0100680100000100ffffffff62000100670400006d0001002607000072004300"
		+ "01000000000087000100050000006c0049000100050000006c004900"
		+ "01000400000069006a00490001003a0100000100010000000100ffffffff65004900"
		+ "010069010000010002000000620049000f00").hex_decode()
	src.script_bytes.encode_u32(32, 14 + body.size())
	src.script_bytes.encode_u32(52, 14 + body.size())
	src.script_bytes.encode_u32(60, body.size())
	src.script_bytes.append_array(body)
	p.vfs.mount_provider("Script", src, -50)
	p.vfs.mount_provider("SR", PlaceFixture.Source.new())
	var motion := MotionFixture.new()
	var actor_art := MotionFixture.Fixture.new()
	actor_art.entries = motion._actor_motion_files(Vector2i(4, 4), Vector2i(8, 10), false, "")
	p.vfs.mount_provider("EvCG", actor_art)
	motion._seed_actor_motion(p)
	motion.free()
	p.surface_renderer.stage_actors.clear_assets()
	p.engine.profile = SrTitleProfile.new()
	p.surface_renderer._surface_cache["EvBG/srbg361"] = UrgalSurface.new(640, 480, Color.DARK_SLATE_GRAY)
	p.surface_renderer._surface_cache["SR/CalColon"] = UrgalSurface.new(11, 21, Color.YELLOW)
	p.surface_renderer._surface_cache["SR/CalSlash"] = UrgalSurface.new(19, 26, Color.CORAL)
	p._connect_vm_signals()
	check(p.start_new_game("scr0001"), "load authored generated HUD commands")
	var vm := p.engine.vm
	for _i in range(9):
		if vm.waiting_click:
			break
		p._process(TICK)
	var ui := p.surface_renderer._avg_panels()
	var sep := ui.tree.rect("TimeSep").position
	var image := p.framebuffer.surface.image
	check(vm.waiting_click and vm.message_visible and not vm.screen_fx1 and vm.screen_fx2
		and ui._calendar_slides.has("DateWin") and p.avg_place_tick == 0
		and (image.get_pixelv(sep) == Color.YELLOW) == ui.time_separator_visible(),
		"real first wait has a moving date and label, with current separator ink")
	var pc := vm.pc
	p._process(TICK / 2) # Offset the live HUD's fraction from the fresh manual crop.
	p.framebuffer.perf_sample = true
	viewport_click(p, btn)
	check(p.manual_mes_owns_input() and not p.avg_mes_visible and vm.pc == pc,
		"actual X release keeps the wait; the crop owns presentation")
	var trace := HashingContext.new()
	trace.start(HashingContext.HASH_SHA256)
	var start := p.framebuffer.perf_submit_sequence
	var same_crop := true
	for i in range(6):
		var old := image.get_data()
		p._process(TICK / 2)
		same_crop = same_crop and image.get_data() == old
		if i == 0:
			check(ui._calendar_slides.get("DateWin", {}).get("level") == 3 and p.avg_place_tick == 1,
				"suppressed date/place clocks still spend their first tick")
		trace.update(image.get_data())
		var before := p.framebuffer.perf_submit_sequence
		p._process(TICK / 2)
		trace.update(image.get_data())
		check(p.framebuffer.perf_submit_sequence == before + 1, "changed crop or terminal handoff still submits")
	var hiding := p.framebuffer.perf_submit_sequence - start
	check(same_crop and hiding == 6 and p.manual_mes_is_hidden() and ui._calendar_slides.is_empty(),
		"staggered invisible HUD work adds no texture submissions during the crop")
	var blank := image.get_data()
	var old_phase: int = ui._separator_phase
	start = p.framebuffer.perf_submit_sequence
	var same_hidden := true
	for i in range(80):
		p._process(TICK)
		var current := image.get_data()
		same_hidden = same_hidden and current == blank
		trace.update(current)
	var hidden := p.framebuffer.perf_submit_sequence - start
	check(same_hidden and hidden == 0 and ui._separator_phase == (old_phase + 80) % 30
		and p.avg_place_tick == -1 and vm.pc == pc and vm.waiting_click,
		"hidden colon/label clocks advance and expire without a redundant texture or VM dispatch")
	for _i in range(30):
		if ui._separator_phase == 22:
			break
		p._process(TICK)
	viewport_click(p, outside)
	for i in range(6):
		p._process(TICK)
		trace.update(image.get_data())
	check(not p.manual_mes_owns_input() and vm.pc == pc and ui._separator_phase == 28
		and image.get_pixelv(sep) != Color.YELLOW and image.get_pixel(0, 65) != Color.RED,
		"restored HUD observes the current clock and does not resurrect the expired label")
	start = p.framebuffer.perf_submit_sequence
	p._process(2 * TICK)
	trace.update(image.get_data())
	check(p.framebuffer.perf_submit_sequence == start + 1 and image.get_pixelv(sep) == Color.YELLOW,
		"visible separator still paints exactly when the retained clock wraps")
	viewport_click(p, outside)
	p._process(TICK)
	trace.update(image.get_data())
	check(vm.pc > pc and vm.waiting_click and p.avg_place_tick == 1 and image.get_pixel(0, 65) == Color.RED,
		"next independent click runs authored place command, whose visible first slide still paints")
	viewport_click(p, outside)
	check(vm.rain_active and vm.waiting_click, "next ordinary wait carries authored live rain")
	_fully_hide(p, btn)
	pc = vm.pc
	var wet_changes := 0
	for i in range(8):
		var old := image.get_data()
		var before := p.framebuffer.perf_submit_sequence
		p._process(TICK)
		var current := image.get_data()
		trace.update(current)
		if current != old:
			wet_changes += 1
			check(p.framebuffer.perf_submit_sequence == before + 1, "independent wet scene change still submits")
	check(wet_changes > 0 and p.manual_mes_is_hidden() and vm.pc == pc and vm.waiting_click,
		"real stage rain remains visible and the same fully hidden wait owns input")
	print("MesWin hidden HUD crop=", hiding, " hidden=", hidden, " wet_changes=", wet_changes,
		" rgba_timeline=", trace.finish().hex_encode())
	_test_hidden_rain(p, btn, outside)


func _test_hidden_rain(p: KogadoHyMainPlayer, btn: Vector2i, outside: Vector2i) -> void:
	var vm := p.engine.vm
	var renderer := p.surface_renderer
	var rain := renderer.rain_effect
	var image := p.framebuffer.surface.image
	var trace := HashingContext.new()
	trace.start(HashingContext.HASH_SHA256)
	var observe := func() -> void:
		trace.update(image.get_data())
		trace.update(var_to_bytes([p.avg_rain_time, renderer._last_rain_time,
			rain.tick_counter, rain._time_accum, rain.x, rain.y, p._manual_mes.concealed, vm.pc]))
	var wait := vm.pc
	for lane in ["zero", "60 Hz", "30 Hz", "jitter"]:
		var start := p.framebuffer.perf_submit_sequence
		var changed := 0
		for i in range(36):
			var dt: float = {"zero": 0.0, "60 Hz": TICK / 2, "30 Hz": TICK,
				"jitter": [0.0, TICK / 4, TICK / 3, TICK * 1.17, 2 * TICK, 0.0][i % 6]}[lane]
			var old := image.get_data()
			var before := p.framebuffer.perf_submit_sequence
			p._process(dt)
			if image.get_data() != old:
				changed += 1
				check(p.framebuffer.perf_submit_sequence == before + 1, "every changed hidden wet RGBA is submitted")
			check(p.manual_mes_is_hidden() and vm.waiting_click and vm.pc == wait
				and p._presented_avg.get("rain_time") == p.avg_rain_time, "same WAIT and exact committed rain stamp")
			observe.call()
		var emitted := p.framebuffer.perf_submit_sequence - start
		print("MesWin hidden rain ", lane, " submits=", emitted, " distinct=", changed)
		check(emitted == changed and (changed == 0 if lane == "zero" else changed > 0)
			and (changed < 36 if lane in ["60 Hz", "jitter"] else true), "only visible settled wet frames submit: " + lane)

	# Loss of the matching settled canvas receipt is not proof of equal pixels.
	for bad in [{}, {"manual_mes_cut": 4}, {"mes_visible": true}]:
		if bad.is_empty():
			p._presented_avg.clear()
		else:
			p._presented_avg.merge(bad, true)
		var before := p.framebuffer.perf_submit_sequence
		p._process(0.0)
		check(p.framebuffer.perf_submit_sequence == before + 1
			and p._presented_avg.get("manual_mes_cut") == 5, "unknown or stale hidden presentation forces a real submit")
		observe.call()

	viewport_click(p, outside)
	for i in range(6):
		var before := p.framebuffer.perf_submit_sequence
		p._process(TICK)
		check(p.framebuffer.perf_submit_sequence == before + 1 and vm.pc == wait, "wet reopen retains every crop delivery")
		observe.call()
	check(not p.manual_mes_owns_input() and p.avg_mes_visible and vm.waiting_click, "wet reopen is ready after the separate handoff")
	viewport_click(p, outside)
	check(vm.pc > wait and vm.waiting_click and vm.active_chars[1] == 314, "next normal advance commits the real actor")
	wait = vm.pc
	viewport_click(p, btn)
	for i in range(5):
		p._process(TICK)
		observe.call()
	var before_handoff := p.framebuffer.perf_submit_sequence
	p._process(0.0)
	viewport_click(p, outside)
	check(not p.manual_mes_is_hidden() and not p.avg_mes_visible and vm.pc == wait
		and p._manual_mes.concealed == 5 and p.framebuffer.perf_submit_sequence == before_handoff + 1,
		"pre-handoff wet crop may look hidden but retains its old draw and input boundary")
	observe.call()
	p._process(TICK)
	observe.call()
	check(p.manual_mes_is_hidden() and vm.pc == wait, "positive delivery hands off to fully hidden owner")
	var actor_only := 0
	for i in range(42):
		var before := p.framebuffer.perf_submit_sequence
		var actor_pixel := image.get_pixelv(MotionFixture.WING_ORIGIN)
		var particles := [rain.x.duplicate(), rain.y.duplicate()]
		p._process([0.0, 1.0 / 120, 1.0 / 90, 0.039, TICK * 2, 0.0, 1.0 / 60][i % 7])
		if image.get_pixelv(MotionFixture.WING_ORIGIN) != actor_pixel and particles == [rain.x, rain.y]:
			actor_only += 1
			check(p.framebuffer.perf_submit_sequence == before + 1, "independent actor pixels submit with unchanged rain particles")
		observe.call()
	check(actor_only > 0 and p.manual_mes_is_hidden() and vm.pc == wait, "actual actor-only motion survives the hidden rain gate")

	viewport_click(p, outside)
	for i in range(6):
		p._process(TICK)
		observe.call()
	viewport_click(p, outside)
	check(vm.waiting_stage and renderer.is_transition_active(), "next ordinary advance enters the wet stage transition")
	var transition_paints := 0
	for i in range(8):
		var before := p.framebuffer.perf_submit_sequence
		p._process(TICK)
		transition_paints += p.framebuffer.perf_submit_sequence - before
		observe.call()
	check(transition_paints == 8 and renderer.is_transition_active(), "wet stage still presents intermediate transition phases")
	print("MesWin wet owners actor_only=", actor_only, " transition=", transition_paints,
		" rgba_and_rain_timeline=", trace.finish().hex_encode())


func _run() -> void:
	var p := KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p):
		check(false, "isolated synthetic host")
		quit(1)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	var r := p.surface_renderer
	var back := r.subwin_rect("MesBack")
	var frame := r.subwin_rect("MesFrame")
	var btn := r.subwin_rect("MesLook").get_center()
	var outside := Vector2i(80, 120)
	r._surface_cache["SR/MesBack"] = UrgalSurface.new(back.size.x, back.size.y, Color.BLUE)
	var trim := UrgalSurface.new(frame.size.x, frame.size.y, Color.TRANSPARENT)
	trim.image.fill_rect(Rect2i(0, 0, frame.size.x, 1), Color.RED)
	trim.image.fill_rect(Rect2i(0, frame.size.y - 1, frame.size.x, 1), Color.GREEN)
	r._surface_cache["SR/MesFrame"] = trim
	var vm := _seed_vm(p)
	check(back.position == frame.position and back.size.y == frame.size.y, "fixture crop baseline uses common origin/height")
	chrome(p, back, 0, "steady")
	mouse(p, btn, true)
	check(p.avg_mes_visible and vm.pc == 2, "X down retains panel")
	mouse(p, outside, false)
	check(p.avg_mes_visible and vm.pc == 2, "mismatch release keeps panel")
	mouse(p, btn, true)
	mouse(p, btn, false, true)
	check(p.avg_mes_visible and vm.pc == 2, "cancel does not hide")
	mouse(p, btn, true)
	mouse(p, btn, false)
	check(not p.avg_mes_visible, "matching eligible X release sets hidden intent")
	chrome(p, back, 0, "release/full authored chrome")
	for phase in range(1, 6):
		p._process(TICK)
		chrome(p, back, phase, "hide/%d" % phase)
		var frame_again := p.framebuffer.surface.image.get_data()
		p._render_current_state()
		p._process(0.0)
		check(p.framebuffer.surface.image.get_data() == frame_again, "redraw never moves the logical crop")
		check(vm.pc == 2 and vm.waiting_click, "hide phase cannot advance VM")
		mouse(p, outside, true)
		mouse(p, outside, false)
		check(not p.avg_mes_visible and vm.pc == 2, "unsettled hide cannot accept restore")
	p._process(TICK)
	mouse(p, outside, true)
	mouse(p, outside, false)
	check(p.avg_mes_visible and vm.pc == 2 and vm.waiting_click, "a fresh press restores but does not consume WAIT")
	chrome(p, back, 5, "restore/initial")
	for phase in range(4, -1, -1):
		p._process(TICK)
		chrome(p, back, phase, "restore/%d" % phase)
		check(vm.pc == 2 and vm.waiting_click, "restore phase cannot advance VM")
	p._process(TICK)
	chrome(p, back, 0, "restored steady")
	mouse(p, outside, true)
	mouse(p, outside, false)
	check(vm.pc == 4 and vm.waiting_click, "first separate post-restore press can advance")

	# 4377F8 falls back to ordinary advance when no hide owner is enabled.
	vm = _seed_vm(p)
	vm.waiting_click = false
	vm.revealing_text = true
	vm.dispatch_override = true
	p.avg_visible_chars = 0
	mouse(p, btn, true)
	mouse(p, btn, false)
	check(p.avg_mes_visible and vm.revealing_text and vm.pc == 2 and p.avg_visible_chars == 0,
		"protected reveal cannot be hidden, completed or advanced by X")
	vm.dispatch_override = false
	mouse(p, btn, true)
	mouse(p, btn, false)
	check(p.avg_mes_visible and vm.waiting_click and vm.pc == 4,
		"unprotected X fallback reveals to next WAIT rather than hiding")
	vm.waiting_click = false
	vm.waiting_choice = true
	vm.active_choices = PackedStringArray(["one", "two"])
	mouse(p, btn, true)
	mouse(p, btn, false)
	check(p.avg_mes_visible and vm.waiting_choice and vm.pc == 4, "choice ownership still outranks X")

	vm = _seed_vm(p)
	mouse(p, btn, true)
	mouse(p, btn, false)
	p._process(2.0)
	chrome(p, back, 1, "delayed update does not jump through all intermediate native steps")
	p.app_state = p.AppState.TITLE
	vm = _seed_vm(p)
	chrome(p, back, 0, "new scene owner never inherits a stale collapse")
	check(vm.waiting_click and vm.pc == 2 and p.avg_mes_visible, "reentry retains only current owner")
	_test_viewport_modal_and_ctrl(p, btn, outside)
	_test_hidden_hud(p, btn, outside)
	_test_picker_round_trips(p, btn, outside)
	p.free()
	print("MesWin X crop/pointer failures=", failures)
	quit(1 if failures else 0)
