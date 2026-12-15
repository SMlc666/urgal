extends SceneTree

## Opt-in loaded-original-resources port witness, not part of asset-free CI.
## After importing the project and building the native extension, run:
## KOGADO_SR_DIR= URGAL_SR_DIR=/path/to/local/original godot --headless --audio-driver Dummy \
##   --script res://tests/kogado_hy/test_hy_backlog_story_route.gd
## Advances ordinary delivered ticks and Window input, not a native timing test.

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const DT := 1.0 / 30.0
var observed := PackedStringArray()
var total_confirm := 0
var movie_count := 0
var before_surveyed := false
var failures := 0
var p: KogadoHyMainPlayer


func _initialize() -> void:
	call_deferred("_run")


func key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = down
	root.push_input(e, true)


func click(pos: Vector2i, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = Vector2(pos)
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	root.push_input(e, true)


func move_held(pos: Vector2i) -> void:
	var e := InputEventMouseMotion.new()
	e.position = Vector2(pos)
	e.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(e, true)


func _record(sp: String, txt: String) -> void:
	observed.append(("" if sp.is_empty() else "【%s】" % sp) + txt.replace("\n", " "))


func _finish(code: int) -> void:
	p.audio_mgr.stop_all()
	await create_timer(0.5).timeout
	p.free()
	quit(code)


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _survey(total: int) -> void:
	var vm := p.engine.vm
	var id := vm.get_instance_id()
	var pc := vm.pc
	var prefix := vm.backlog_prefix().duplicate()
	var entries := vm.dialogue_log.duplicate(true)
	var avg := p.framebuffer.surface.image.get_data()
	key(KEY_UP, true)
	key(KEY_UP, false)
	var binding := p.system_ui_renderer.backlog
	var geo := binding.tree
	var text_rect := geo.rect("NovelText")
	var text_top := Rect2i(text_rect.position, Vector2i(text_rect.size.x, 42))
	var last := total - p.BACKLOG_ROWS
	var latest := p.framebuffer.surface.image.get_region(text_top).get_data()
	var track := geo.rect("BacklogBar")
	var thumb := geo.rect("BacklogPos")
	var travel := track.size.y - thumb.size.y
	var near := Vector2i(track.get_center().x, track.position.y)
	var bottom := Vector2i(near.x, near.y + travel)
	_check(p.app_state == p.AppState.BACKLOG and binding.uses_authored_form and travel == 322
		and p._backlog_count() == total and p.backlog_scroll == last
		and thumb.position.y == bottom.y, "latest page selected")
	click(near, true)
	_check(p.backlog_scroll == 0 and geo.rect("BacklogPos").position.y == near.y
		and binding.captured_scroll(), "track press captures top page")
	_check(p.framebuffer.surface.image.get_region(text_top).get_data() != latest,
		"top page and latest page have distinct row pixels")
	var middle_y := travel / 2
	var middle_idx := middle_y * last / travel
	move_held(near + Vector2i(-24, middle_y))
	_check(p.backlog_scroll == middle_idx and binding.captured_scroll()
		and geo.rect("BacklogPos").position.y == near.y + middle_idx * travel / last,
		"captured drag follows authored truncation outside the track")
	move_held(bottom + Vector2i(-24, 0))
	click(bottom + Vector2i(-24, 0), false)
	_check(p.backlog_scroll == last and not binding.has_capture()
		and p.framebuffer.surface.image.get_region(text_top).get_data() == latest,
		"captured drag returns exact latest row and releases outside")
	var close := text_rect.get_center()
	click(close, true)
	click(close, false)
	_check(p.app_state == p.AppState.AVG and p.engine.vm.get_instance_id() == id
		and vm.pc == pc and vm.waiting_click and vm.backlog_prefix() == prefix and vm.dialogue_log == entries
		and p.framebuffer.surface.image.get_data() == avg, "scroll and close preserve original settled wait")
	print("HISTORY_SURVEY script=", vm.script_id, " pc=", vm.pc, " total=", p._backlog_count(),
		" idx=", p.backlog_scroll, " travel=", travel, " failures=", failures)


func _run() -> void:
	var game := OS.get_environment("URGAL_SR_DIR")
	if game.is_empty() or not OS.get_environment("KOGADO_SR_DIR").is_empty():
		printerr("Set URGAL_SR_DIR to an existing local original game directory and leave KOGADO_SR_DIR empty")
		quit(2)
		return
	p = KogadoHyMainPlayer.new()
	if not Isolation.attach(root, p) or p.boot_game(game) != OK:
		quit(2)
		return
	p.set_process(false)
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	p.framebuffer.position = Vector2.ZERO
	await process_frame
	var start := p.surface_renderer.title_rect("start").get_center()
	click(start, true)
	click(start, false)
	for _tick in range(300):
		if p.app_state == p.AppState.AVG:
			break
		p._process(DT)
	var first := p.engine.vm
	if p.app_state != p.AppState.AVG or first == null or first.script_id != 1 or first.dialogue_log.size() != 0:
		await _finish(2)
		return
	first.dialogue_emitted.connect(_record)
	var last_key := []
	var unchanged := 0
	for tick in range(2400):
		var v := p.engine.vm
		if (p.avg_current_script == "scr0002" and p.app_state == p.AppState.AVG
				and v.waiting_click and not v.revealing_text and not v.dialogue_log.is_empty()):
			_check(v.script_id == 2 and v.pc == 3486, "first settled authored a02 dialogue wait")
			_check(observed.size() == 228 and v.session_history == observed.slice(0, 227)
				and v.dialogue_log.size() == 1 and SR01ScriptVM.backlog_line(v.dialogue_log[0]) == observed[227]
				and p._backlog_count() == 228, "227 prior exact records followed once by first a02 record")
			_check(before_surveyed and movie_count == 1, "first scene survey and one film click")
			_survey(228)
			print("A02 tick=", tick, " pc=", v.pc, " confirms=", total_confirm, " movies=", movie_count,
				" retained=", v.session_history.size(), " current=", v.dialogue_log.size(), " failures=", failures)
			await _finish(1 if failures else 0)
			return
		if not before_surveyed and v.script_id == 1 and v.waiting_click and v.dialogue_log.size() == 227:
			_check(v.pc == 3544 and observed.size() == 227 and p._backlog_count() == 227,
				"first scene emitted real history at last wait")
			_survey(227)
			before_surveyed = true
		if p.app_state == p.AppState.OPENING and movie_count == 0:
			if p.opening_frames_decoded < 1 or v.pc != 2472:
				print("Bad opening witness")
				await _finish(3)
				return
			click(Vector2i(320, 240), true)
			click(Vector2i(320, 240), false)
			movie_count += 1
		elif p.app_state == p.AppState.AVG and (v.waiting_click or (v.revealing_text and not v.dispatch_override and v.pause_phase != v.Pause.RELEASED)):
			key(KEY_ENTER, true)
			key(KEY_ENTER, false)
			total_confirm += 1
		elif p.app_state != p.AppState.AVG:
			print("Unexpected state=", p.app_state, " id=", v.script_id, " pc=", v.pc)
			await _finish(4)
			return
		var status := [p.app_state, v.script_id, v.pc, v.dialogue_log.size()]
		if last_key == status:
			unchanged += 1
		else:
			unchanged = 0
			last_key = status
		if unchanged > 1200:
			print("Stall ", status, " phase=", v.pause_phase, " timer=", v.wait_timer_ms, " choice=", v.waiting_choice)
			await _finish(5)
			return
		p._process(DT)
		if tick % 10 == 0:
			await process_frame
	printerr("Authored story delivery budget expired")
	await _finish(6)
