extends SceneTree

## Opt-in port-only story route with existing original resources.
## After project import and native build, run from the project root:
## KOGADO_SR_DIR= URGAL_SR_DIR=/path/to/original godot --headless --audio-driver Dummy \
##   --script res://tests/test_hy_map_story_window.gd
## Timer mode shortens wall time without submitting a chart result from the test.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const DT := 1.0 / 30.0

# Read the caller-owned result immediately before the normal dispatcher
# consumes it. The released event may synchronously install another scene.
class Witness extends KogadoHyMainPlayer:
	var armed_map: SR01ScriptVM
	var map_receipts: Array[int] = []

	func _step_vm_until_pause(max_steps: int = 64) -> void:
		var vm := engine.vm
		if vm == armed_map and vm != null and vm.script_id == 8 and vm.pc == 1534 \
				and not vm.waiting_map and not vm.stack.is_empty():
			map_receipts.append(int(vm.stack.back()))
		super._step_vm_until_pause(max_steps)

var p: Witness
var confirms := 0
var movie_count := 0
var song_starts := 0
var chart: HyMusicuController
var prior_pcm := -1
var route_map_count := 0
var gate_ready := false


func _initialize() -> void:
	call_deferred("_run")


func key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = down
	root.push_input(e, true)


func button(pos: Vector2i, down: bool, kind := MOUSE_BUTTON_LEFT, canceled := false) -> void:
	var e := InputEventMouseButton.new()
	e.position = Vector2(pos)
	e.button_index = kind
	e.pressed = down
	e.canceled = canceled
	root.push_input(e, true)


func move(pos: Vector2i, held := false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = Vector2(pos)
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(e, true)


func click(pos: Vector2i) -> void:
	button(pos, true)
	button(pos, false)


func _finish(code: int) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
	quit(code)


func _wait_wipe() -> bool:
	for _tick in range(240):
		if not p._page_wipe.active():
			return true
		await create_timer(DT).timeout
		p._process(DT)
	return false


func _configure() -> bool:
	var cfg := p.system_ui_renderer.config_layout
	click(p.surface_renderer.title_rect("config").get_center())
	if p.app_state != p.AppState.CONFIG_MENU or not await _wait_wipe():
		return false
	click(cfg.rect("auto_adv_on").get_center())
	click(cfg.rect("timing_timer").get_center())
	if not cfg.uses_authored_form or p.config_state.auto_adv != 1 or p.config_state.timing_mode != 1:
		return false
	click(cfg.rect("cfg_exit").get_center())
	return p.app_state == p.AppState.TITLE and await _wait_wipe()


func _require(ok: bool, label: String) -> bool:
	if not ok:
		printerr("[FAIL] ", label)
	return ok


func _map_wait() -> Array:
	var v := p.engine.vm
	return [v.get_instance_id(), v.script_id, v.pc, v.waiting_map, v.effective_map_mask(),
		v.ret_reg, v.place_id, v.stack.duplicate(), v.flags.duplicate(), p._map_owner_id]


func _pin_rect(tag: int) -> Rect2i:
	var renderer := p.extra_ui_renderer
	return renderer.component_rect("TMapUnit", renderer._pins.get(tag, ""))


func _same_map(wait: Array, capture: int = -1) -> bool:
	return p.app_state == p.AppState.MAP_SELECT and _map_wait() == wait and p._map_pressed == capture


func _map_actions(v: SR01ScriptVM) -> bool:
	if not _require(v.script_id == 8 and v.current_scene_alias == "a03" and v.pc == 1534
			and v.waiting_map and v.effective_map_mask() == 808
			and p._owns_stable_map_wait(v) and p.extra_ui_renderer.uses_authored_form("TMapUnit"),
			"host selects authored a03 map"):
		return false
	var wait := _map_wait()
	p.armed_map = v
	var pin_rect := _pin_rect(9)
	var pin := pin_rect.get_center()
	var other := _pin_rect(3).get_center()
	var renderer := p.extra_ui_renderer
	if not _require(pin_rect.has_area() and renderer.hit_test_map(pin, v.effective_map_mask(), -1) == 9
			and renderer.hit_test_map(other, v.effective_map_mask(), -1) == 3 and not pin_rect.has_point(other),
			"separate selectable authored pins"):
		return false
	var image := p.framebuffer.surface.image
	var clean := image.get_data()
	var normal := image.get_region(pin_rect).get_data()
	var submissions := [0]
	var on_submit := func() -> void: submissions[0] += 1
	p.framebuffer.texture.changed.connect(on_submit)

	move(pin)
	var hover := image.get_region(pin_rect).get_data()
	button(pin, true)
	if not _require(_same_map(wait, 9) and image.get_region(pin_rect).get_data() != hover
			and submissions[0] >= 2, "press submits pin art and captures, without progressing"):
		return false
	var pressed := image.get_data()
	move(other, true)
	if not _require(_same_map(wait, 9) and image.get_data() == pressed,
			"held drag outside keeps originating capture and pressed frame"):
		return false
	button(other, false)
	if not _require(_same_map(wait) and p.map_hovered_place == 3 and image.get_data() != pressed,
			"release over a different visible pin clears without retargeting"):
		return false

	move(pin)
	button(pin, true)
	button(pin, false, MOUSE_BUTTON_LEFT, true)
	button(pin, false)
	if not _require(_same_map(wait) and image.get_region(pin_rect).get_data() == normal,
			"canceled release disarms even a matching button-up"):
		return false

	# An actual modal interrupts a gesture originating on the naturally reached map.
	button(pin, true)
	button(pin, true, MOUSE_BUTTON_RIGHT)
	button(pin, false, MOUSE_BUTTON_RIGHT)
	button(pin, false)
	if not _require(_same_map(wait) and p.avg_menu_open, "map menu cancels pin and eats stale release"):
		return false
	for _tick in range(14):
		p._process(DT)
	if not _require(p.system_ui_renderer.menu_win.phase == p.system_ui_renderer.menu_win.Phase.READY
			and _same_map(wait) and image.get_data() != clean, "map menu publishes without altering the real wait"):
		return false
	key(KEY_ESCAPE, true)
	key(KEY_ESCAPE, false)
	for _tick in range(14):
		p._process(DT)
	if not _require(_same_map(wait) and not p.avg_menu_open and image.get_data() == clean,
			"closing menu restores the exact map and wait"):
		return false

	move(pin)
	button(pin, true)
	if not _require(_same_map(wait, 9), "fresh press still waits for matching release"):
		return false
	button(pin, false)
	p.framebuffer.texture.changed.disconnect(on_submit)
	p.armed_map = null
	print("MAP_HANDOFF receipts=", p.map_receipts, " script=", p.engine.vm.script_id,
		" pc=", p.engine.vm.pc, " submits=", submissions[0])
	return _require(p.app_state == p.AppState.AVG and not p.engine.vm.waiting_map
		and p.map_receipts == [9] and image.get_data() != clean,
		"fresh matching release delivers exactly tag 9 at the consumed caller boundary")


func _check_chart() -> bool:
	if not _require(chart != null and gate_ready and prior_pcm > 0 and chart.is_finished and not chart.is_playing,
			"host reached the real terminal runtime chart clock"):
		return false
	var judged := 0
	for note in chart.notes:
		if note.automatic and note.judged and note.judgment == HyMusicuController.Judgment.GREAT:
			judged += 1
	print("STORY_CHART SR17 notes=", judged, " gauge=", chart.gauge, " score=", chart.score,
		" pcm=", chart.current_pcm_pos)
	return _require(judged == 255 and chart.gauge == 59 and chart.score == 0,
		"real runtime auto mode judged authored notes, without simulated manual score")


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty():
		printerr("Set URGAL_SR_DIR to a local original game and leave KOGADO_SR_DIR empty")
		quit(2)
		return
	p = Witness.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK:
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	await process_frame
	if not await _configure():
		print("Option setup failed ", p.app_state, " auto ", p.config_state.auto_adv, " timer ", p.config_state.timing_mode)
		await _finish(3)
		return
	var start := p.surface_renderer.title_rect("start").get_center()
	click(start)
	for _tick in range(300):
		if p.app_state == p.AppState.AVG:
			break
		p._process(DT)
	if not _require(p.app_state == p.AppState.AVG, "Window Start finishes Title entry"):
		await _finish(9)
		return
	for tick in range(18000):
		var v := p.engine.vm
		if p.app_state == p.AppState.OPENING and movie_count == 0:
			if p.opening_frames_decoded < 1 or v.pc != 2472:
				print("Unexpected movie")
				await _finish(4)
				return
			click(Vector2i(320, 240))
			movie_count += 1
		elif p.app_state == p.AppState.MUSICU:
			if not p._performance.error.is_empty():
				print("Chart failed ", p._performance.error)
				await _finish(5)
				return
			if p._performance.pending:
				await process_frame
			else:
				if song_starts == 0:
					song_starts += 1
					chart = p.engine.musicu
					gate_ready = p._performance.can_judge()
					if not _require(p.musicu_song_code == "SR17" and chart.full_auto and chart.notes.size() == 255
							and v.current_scene_alias == "a02" and v.pc == 7314 and v.waiting_rhythm
							and p.config_state.timing_mode == 1 and gate_ready,
							"actual a02 chart and its Dummy playback gate opened"):
						await _finish(5)
						return
				if not _require(chart == p.engine.musicu and v.waiting_rhythm, "one owned chart until terminal"):
					await _finish(6)
					return
				if chart.current_pcm_pos < prior_pcm:
					printerr("Clock rewound")
					await _finish(6)
					return
				prior_pcm = chart.current_pcm_pos
		elif p.app_state == p.AppState.MAP_SELECT:
			var waited := v.waiting_map and p._owns_stable_map_wait(v)
			if route_map_count == 0:
				if not _check_chart() or not _map_actions(v):
					await _finish(10)
					return
				print("MAP_A03 route_tick=", tick, " authored_pin=9")
				route_map_count += 1
			else:
				var route_ok := waited and v.script_id == 9 and v.current_scene_alias == "a04"
				route_ok = route_ok and v.pc == 530 and v.effective_map_mask() == 296
				print("MAP_A04 route_tick=", tick, " pc=", v.pc, " mask=", v.effective_map_mask(),
					" confirms=", confirms, " movies=", movie_count)
				await _finish(0 if _require(route_ok and movie_count == 1 and song_starts == 1,
					"the genuine next a04 map follows one authored result") else 11)
				return
		elif p.app_state == p.AppState.AVG and (v.waiting_click or v.waiting_choice or
				(v.revealing_text and not v.dispatch_override and v.pause_phase != v.Pause.RELEASED)):
			key(KEY_ENTER, true)
			key(KEY_ENTER, false)
			confirms += 1
		elif p.app_state != p.AppState.AVG:
			print("Unexpected state=", p.app_state, " id=", v.script_id, " pc=", v.pc)
			await _finish(7)
			return
		p._process(DT)
		if tick % 10 == 0:
			await process_frame
	print("Delivery budget exhausted")
	await _finish(8)
