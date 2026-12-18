extends SceneTree

## Opt-in original-resource test of the port only, not device timing.
## After import and native build, use a disposable user data directory:
## KOGADO_SR_DIR= URGAL_SR_DIR=/path/to/original godot --headless --audio-driver Dummy \
##   --script res://tests/kogado_hy/test_hy_actor_story_weather.gd
## Repeat with -- --simple to drive the actual Option setting before Start.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const DT := 1.0 / 30
const BASE_TICKS := 150
# Starting open at counter 1000, maximum next lead-in yields phases at
# 159,161,163,165. Those can be beyond the unrelated effects' base window.
const MAX_EYE_TICKS := 165
var _reported_failure := false
var p: KogadoHyMainPlayer

func _initialize() -> void:
	call_deferred("_run")

func _fail(reason: String) -> bool:
	if not _reported_failure:
		_reported_failure = true
		print("HY_ACTOR_WEATHER_FAILURE=", reason)
	return false

func key(code: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e, true)

func click(pos: Vector2i) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = Vector2(pos)
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		root.push_input(e, true)

func end(code: int) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
	quit(code)

func _await_wipe() -> bool:
	for _tick in range(240):
		if not p._page_wipe.active():
			return true
		await create_timer(DT).timeout
		p._process(DT)
	return false


func _select_simple() -> bool:
	var cfg := p.system_ui_renderer.config_layout
	click(p.surface_renderer.title_rect("config").get_center())
	if p.app_state != p.AppState.CONFIG_MENU or not (await _await_wipe()):
		return false
	click(cfg.rect("fx_simple").get_center())
	if not cfg.uses_authored_form or p.config_state.effect_mode != 1:
		return false
	click(cfg.rect("cfg_exit").get_center())
	return p.app_state == p.AppState.TITLE and (await _await_wipe())


func _wait_key(v: SR01ScriptVM) -> Array:
	return [v.pc, v.script_id, v.time_hour, v.time_minute, v.active_chars.duplicate(),
		v.active_bg, v.message_buffer, v.dialogue_log.size(), v.stack.duplicate(),
		v.waiting_click, v.revealing_text, v.pause_phase]


func _mask_rect(mask: Image) -> Rect2i:
	var bounds := Rect2i()
	var d := mask.get_data()
	for y in mask.get_height():
		for x in mask.get_width():
			if d[(y * mask.get_width() + x) * 4 + 3] >= 8:
				var cell := Rect2i(x, y, 1, 1)
				bounds = bounds.merge(cell) if bounds.has_area() else cell
	return bounds


func _check_rain_mask(a: PackedByteArray, b: PackedByteArray, roi: Rect2i, mask: Image) -> bool:
	for y in roi.size.y:
		for x in roi.size.x:
			var idx := (roi.size.x * y + x) * 4
			if a[idx] != b[idx] or a[idx + 1] != b[idx + 1] or a[idx + 2] != b[idx + 2]:
				if mask.get_pixel(x + roi.position.x, y + roi.position.y).a8 < 8:
					return false
	return true


func _survey(v: SR01ScriptVM, simple: bool) -> bool:
	var r := p.surface_renderer
	var slot := r.stage_actors._slots[1]
	var body := r._resolve_char_surface(slot.actor_id)
	var mask := r._window_weather_mask
	var subwin := r._avg_panels()
	if not subwin.authored or slot.actor_id != 90 or slot.eye == null or slot.feather == null \
			or body == null or mask == null or mask.get_format() != Image.FORMAT_RGBA8 \
			or r.stage_actors.motion_active() or r.is_transition_active() \
			or p.config_state.effect_mode != int(simple):
		return _fail("bindings")
	var origin := r.StageActors.origin_for(1, Vector2i(body.get_width(), body.get_height()), 480)
	var clock := subwin.tree.rect("TimeSep")
	var regions := [Rect2i(origin + slot.eye.origin, slot.eye.cell),
		Rect2i(origin + slot.feather.origin, slot.feather.cell), _mask_rect(mask), clock]
	var guards := [subwin.tree.rect("Hour1"), subwin.tree.rect("Min2"), Rect2i(460, 150, 40, 45)]
	for a in range(regions.size()):
		if not regions[a].has_area() or not Rect2i(0, 0, 640, 480).encloses(regions[a]):
			return _fail("roi_invalid")
		for b in range(a):
			if regions[a].intersects(regions[b]):
				return _fail("roi_overlap")
		for guard in guards:
			if regions[a].intersects(guard):
				return _fail("guard_overlap")
	var img := p.framebuffer.surface.image
	var old := regions.map(func(roi): return img.get_region(roi).get_data())
	var stationary := guards.map(func(roi): return img.get_region(roi).get_data())
	var expected := _wait_key(v)
	var previous_logic := [slot.eye_frame, slot.feather_frame, r.time_separator_visible()]
	var changes := [0, 0, 0, 0]
	var transitions := [0, 0, 0]
	var submissions := [0]
	var submitted := func() -> void: submissions[0] += 1
	p.framebuffer.texture.changed.connect(submitted)
	var valid := true
	for tick in range(MAX_EYE_TICKS):
		# Never extend a mismatch after the eye already scheduled four phases.
		# Clock/rain/feather/Simple retain exactly the original base window.
		if tick >= BASE_TICKS and (simple or transitions[0] >= 4):
			break
		var eye_only := tick >= BASE_TICKS
		var before_submissions := int(submissions[0])
		p._process(DT)
		if p.engine.vm != v or _wait_key(v) != expected or p.app_state != p.AppState.AVG \
				or r.stage_actors._slots[1] != slot or r._window_weather_mask != mask \
				or r.is_transition_active() or r.stage_actors.motion_active():
			_fail("wait_changed")
			valid = false
			break
		var new := regions.map(func(roi): return img.get_region(roi).get_data())
		var active := [slot.eye_frame, slot.feather_frame, r.time_separator_visible()]
		for a in range(regions.size()):
			if old[a] != new[a]:
				if int(submissions[0]) <= before_submissions:
					_fail("submission_missing")
					valid = false
				if not eye_only or a == 0:
					changes[a] += 1
				if a == 2 and not _check_rain_mask(old[a], new[a], regions[a], mask):
					_fail("rain_mask_escape")
					valid = false
				if a != 2 and active[mini(a, 2)] == previous_logic[mini(a, 2)]:
					_fail("phase_independence")
					valid = false
		for j in range(active.size()):
			if active[j] != previous_logic[j] and (not eye_only or j == 0):
				transitions[j] += 1
		if stationary != guards.map(func(roi): return img.get_region(roi).get_data()):
			_fail("guard_changed")
			valid = false
		old = new
		previous_logic = active
		if not valid:
			break
	p.framebuffer.texture.changed.disconnect(submitted)
	print("ACTOR_WEATHER simple=", simple, " changes=", changes, " phases=", transitions, " submits=", submissions[0])
	if not valid:
		return false
	if changes[3] != 10 or transitions[2] != changes[3]:
		return _fail("clock_cadence")
	if simple:
		return (changes.slice(0, 3) == [0, 0, 0] and transitions.slice(0, 2) == [0, 0]) \
			or _fail("simple_effect_changed")
	if changes[0] < 4:
		return _fail("eye_phases_short" if transitions[0] < 4 else "eye_pixels_short")
	if changes[1] < 60:
		return _fail("feather_phases_short" if transitions[1] < 60 else "feather_pixels_short")
	if changes[2] < 40:
		return _fail("rain_pixels_short")
	return (transitions[0] >= changes[0] and transitions[1] >= changes[1]) or _fail("phase_count")


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty():
		_fail("fixture_environment")
		quit(2)
		return
	var simple := "--simple" in OS.get_cmdline_user_args()
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK:
		_fail("boot")
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	await process_frame
	if simple and not (await _select_simple()):
		_fail("simple_select")
		await end(3)
		return
	click(p.surface_renderer.title_rect("start").get_center())
	for _tick in range(300):
		if p.app_state == p.AppState.AVG:
			break
		p._process(DT)
	if p.app_state != p.AppState.AVG:
		_fail("entry")
		await end(5)
		return
	var confirms := 0
	for tick in range(1400):
		var v := p.engine.vm
		if p.app_state != p.AppState.AVG or v == null or v.script_id != 1:
			break
		if v.pc == 1796 and v.waiting_click and not v.revealing_text and v.pause_phase == v.Pause.NONE \
				and v.current_scene_alias == "a01" and v.time_hour == 18 and v.time_minute == 30 \
				and v.date_month == 11 and v.date_day == 27 and v.active_bg == 1260:
			print("TARGET pc=", v.pc, " deliveries=", tick, " confirms=", confirms)
			await end(0 if _survey(v, simple) else 4)
			return
		if v.waiting_click or (v.revealing_text and not v.dispatch_override and v.pause_phase != v.Pause.RELEASED):
			key(KEY_ENTER)
			confirms += 1
		p._process(DT)
		if tick % 10 == 0:
			await process_frame
	_fail("target_unavailable")
	await end(5)
