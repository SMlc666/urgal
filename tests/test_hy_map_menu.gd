extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Fixture := preload("res://tests/test_hy_map_resume.gd")
const PIN := Vector2(539, 117)
const Points := preload("res://tests/kogado_hy/form_points.gd")

class ExitSource extends Fixture.Source:
	var has_exit := true

	func has_entry(path: String) -> bool:
		return super.has_entry(path) or (has_exit and path in ["ExitFrame", "ExitYes", "ExitNo"])

	func read_entry(path: String) -> PackedByteArray:
		if has_exit and path == "ExitFrame":
			return UrgalSurface.new(208, 108, Color.YELLOW).image.save_png_to_buffer()
		if has_exit and path in ["ExitYes", "ExitNo"]:
			var art := UrgalSurface.new(46, 66, Color.RED)
			art.image.fill_rect(Rect2i(0, 22, 46, 22), Color.GREEN)
			art.image.fill_rect(Rect2i(0, 44, 46, 22), Color.BLUE)
			return art.image.save_png_to_buffer()
		return super.read_entry(path)


var failures := 0
var private_path := ""


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	private_path = OS.get_environment("URGAL_SR_DIR")
	_exercise_avg_exit(false)
	_case(false)
	if not private_path.is_empty():
		_exercise_avg_exit(true)
		_case(true)
		# Stopped WAV playback is released asynchronously by the audio thread.
		var deadline := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < deadline:
			await process_frame
	print("Hy map pause UI failures=", failures)
	quit(1 if failures else 0)


func _make(live: bool, profile_dir: String = "") -> KogadoHyMainPlayer:
	var p := KogadoHyMainPlayer.new()
	# The private runner exports both resource variables. Keep _ready from
	# booting the original game before this fixture chooses its own source.
	var had_auto_boot := OS.has_environment("KOGADO_SR_DIR")
	var auto_boot := OS.get_environment("KOGADO_SR_DIR")
	OS.unset_environment("KOGADO_SR_DIR")
	var attached := Isolation.attach(root, p)
	if had_auto_boot:
		OS.set_environment("KOGADO_SR_DIR", auto_boot)
	if not attached:
		p.free()
		return null
	p.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	p.framebuffer.size = Vector2(640, 480)
	if not profile_dir.is_empty():
		p.saves.configure("symphonic_rain", profile_dir)
	if live:
		if p.boot_game(private_path) != OK:
			p.free()
			return null
	else:
		var src := ExitSource.new()
		src.has_pin = true
		src.has_exit = false
		p.vfs.mount_provider("Script", src)
		p.vfs.mount_provider("SR", src)
		check(not p.surface_renderer.prepare_map_exit({}), "missing art refuses invisible exit targets")
		src.has_exit = true
		p.engine.dfm_forms["TExitUnit"] = preload("res://tests/kogado_hy/fixture_runtime_forms.gd").map_exit()
		p.engine.codec = ClassDB.instantiate("UrgalHyCodec")
		p.engine.vm = SR01ScriptVM.new()
		p._connect_vm_signals()
	return p


func _case(live: bool) -> void:
	var p := _make(live)
	if p == null:
		check(false, "create player")
		return
	if live:
		if not p.engine.load_scene("a01").is_empty():
			p.app_state = p.AppState.AVG
			_drive(p, false)
	else:
		p.engine.vm.load_script(p.vfs.read_bytes("Script/scr0001"))
		p.engine.vm.map_enabled[9] = true
		p.engine.vm.map_enabled[15] = true
		p.engine.vm.place_id = 4
		p.engine.vm.ret_reg = 73
		p.engine.vm.stack.assign([37])
		p.engine.vm.step()
	var vm := p.engine.vm
	if not vm.waiting_map or p.app_state != p.AppState.MAP_SELECT:
		check(false, "first pending map")
		p.free()
		return
	var pc := vm.pc
	var state := vm.stack.duplicate()
	var mask := vm.map_enabled.duplicate()
	var owner := p._map_owner_id
	var menu_owner := p._map_menu_owner_id
	p.open_map_select() # Manual presentation supplies neither capability.
	_key(p, KEY_ESCAPE)
	check(not p.avg_menu_open, "untrusted map cannot open MenuWin")
	p.open_save_menu(p.AppState.MAP_SELECT)
	p.open_load_menu(p.AppState.MAP_SELECT)
	p.open_config_menu(p.AppState.MAP_SELECT)
	check(p.app_state == p.AppState.MAP_SELECT and not p.saves.has_file("SR00.sav"), "untrusted map cannot open public dialogs")
	p._map_owner_id = owner
	p._map_menu_owner_id = menu_owner

	_mouse(p, PIN, MOUSE_BUTTON_LEFT)
	check(p._map_pressed == 9, "real left-down owns pin")
	_mouse(p, PIN, MOUSE_BUTTON_RIGHT)
	check(p.avg_menu_open and p._map_pressed == -1, "real right-down acquires modal and drops old capture")
	_mouse(p, PIN, MOUSE_BUTTON_LEFT, false)
	# Probe the native settled Save area while the rows are still offscreen.
	_mouse(p, Vector2(300, 237), MOUSE_BUTTON_LEFT)
	_ticks(p)
	var save_row := Vector2(Points.menu(p, "save"))
	_mouse(p, save_row, MOUSE_BUTTON_LEFT, false)
	check(p.system_ui_renderer.menu_win.get_focus_ids() == PackedStringArray(["save", "load", "config", "title", "exit"]),
		"stable map enables Exit with usable art")
	_mouse(p, Vector2(Points.menu(p, "hide")), MOUSE_BUTTON_LEFT) # blocked message action
	_mouse(p, save_row, MOUSE_BUTTON_LEFT, false)
	check(p.system_ui_renderer.menu_win.is_ready(), "disabled row cannot arm a map action")
	_mouse(p, save_row, MOUSE_BUTTON_LEFT)
	check(p.system_ui_renderer.menu_win.is_ready(), "map Save waits for release")
	_mouse(p, Vector2(Points.menu(p, "load")), MOUSE_BUTTON_LEFT, false)
	check(p.system_ui_renderer.menu_win.is_ready(), "Save to Load drag queues neither action")
	_mouse(p, save_row, MOUSE_BUTTON_LEFT)
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_mouse(p, PIN, MOUSE_BUTTON_LEFT, false)
	check(not p.avg_menu_open and p.app_state == p.AppState.MAP_SELECT and p.engine.vm == vm and vm.pc == pc
		and vm.waiting_map and vm.stack == state and vm.map_enabled == mask, "cancel and late release preserve map")

	p.save_selected_slot = 8
	p.save_scroll_top = 2
	_exercise_exit(p, live, false)
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_mouse(p, save_row, MOUSE_BUTTON_LEFT, false)
	check(p.system_ui_renderer.menu_win.is_ready(), "reopen discards the pre-ESC capture")
	_mouse(p, save_row, MOUSE_BUTTON_LEFT)
	_mouse(p, save_row, MOUSE_BUTTON_RIGHT)
	_mouse(p, save_row, MOUSE_BUTTON_LEFT, false)
	_ticks(p)
	check(not p.avg_menu_open and p.app_state == p.AppState.MAP_SELECT and vm.waiting_map,
		"right-down dismisses the menu without committing held Save")
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_click(p, save_row)
	check(p.avg_menu_open and not p.system_ui_renderer.menu_win.is_ready() and p.app_state == p.AppState.MAP_SELECT,
		"matching release defers Save until close finishes")
	_ticks(p)
	check(p.app_state == p.AppState.SAVE_MENU and p.save_selected_slot == -1 and p.save_scroll_top == 0,
		"map Save starts unselected and at top of list")
	_click(p, Points.save_button(p))
	check(p.app_state == p.AppState.SAVE_MENU and not p.saves.has_file("SR00.sav"), "unselected action never targets slot zero")
	_mouse(p, Points.save_button(p), MOUSE_BUTTON_RIGHT)
	check(p.app_state == p.AppState.MAP_SELECT and vm.pc == pc and p.save_selected_slot == 8
		and p.save_scroll_top == 2, "right-click Save cancel restores the ordinary picker")
	_open_action(p, "load")
	_click(p, Points.slot(p, 2))
	_click(p, Points.save_button(p))
	check(p.app_state == p.AppState.LOAD_MENU and p.save_selected_slot == -1 and p.engine.vm == vm, "Load refuses empty slot")
	_key(p, KEY_ESCAPE)
	_open_action(p, "config")
	check(p.app_state == p.AppState.CONFIG_MENU, "Config is available")
	_key(p, KEY_ESCAPE)
	check(p.app_state == p.AppState.MAP_SELECT and vm.pc == pc and vm.stack == state
		and not p.saves.has_file(HyConfigState.CONFIG_FILENAME), "unchanged Config cancel has no side effects")

	_open_action(p, "save")
	_click(p, Points.slot(p, 2))
	_mouse(p, Points.save_button(p), MOUSE_BUTTON_LEFT)
	check(p.app_state == p.AppState.SAVE_MENU and not p.saves.has_file("SR02.sav"),
		"pressing Save does not create a slot")
	_mouse(p, Points.save_button(p, "close"), MOUSE_BUTTON_LEFT, false)
	check(p.app_state == p.AppState.SAVE_MENU and not p.saves.has_file("SR02.sav"),
		"releasing over Close cannot write or leave the map picker")
	# Irreversible operation witness: use an isolated sentinel, not a normal profile.
	var sentinel := PackedByteArray([8, 6, 7, 5, 3, 0, 9])
	check(p.saves.write_bytes_atomic("SR02.sav", sentinel) == OK, "create disposable overwrite sentinel")
	for _i in range(3):
		_mouse(p, Points.slot(p, 0), MOUSE_BUTTON_WHEEL_DOWN)
	_click(p, Points.save_button(p))
	check(p.app_state == p.AppState.SAVE_MENU and p.save_scroll_top == 3 and p.saves.read_bytes("SR02.sav") == sentinel,
		"scrolling a selected slot offscreen cannot overwrite it")
	for _i in range(3):
		_mouse(p, Points.slot(p, 0), MOUSE_BUTTON_WHEEL_UP)
	_click(p, Points.slot(p, 2))
	_click(p, Points.save_button(p))
	check(p.app_state == p.AppState.MAP_SELECT and vm.waiting_map and p.engine.vm == vm and vm.pc == pc
		and vm.stack == state and p.saves.has_file("SR02.sav"), "Save returns to same trusted pending map")
	_open_action(p, "load")
	_click(p, Points.slot(p, 2))
	# A recognized slot can become unreadable while its list is open.
	var original := p.saves.read_bytes("SR02.sav")
	check(p.saves.write_bytes_atomic("SR02.sav", PackedByteArray([1])) == OK, "make selected slot unreadable")
	_click(p, Points.save_button(p))
	check(p.app_state == p.AppState.LOAD_MENU and p.engine.vm == vm and vm.pc == pc
		and vm.stack == state and vm.waiting_map, "failed map-origin Load preserves selection and paused VM")
	check(p.saves.write_bytes_atomic("SR02.sav", original) == OK, "restore authorized test slot")
	_key(p, KEY_ESCAPE)
	_open_action(p, "load")
	_click(p, Points.slot(p, 2))
	_click(p, Points.save_button(p))
	check(p.app_state == p.AppState.MAP_SELECT and p.engine.vm != vm and p.save_selected_slot == 8
		and p.save_scroll_top == 2, "successful map-origin load restores the ordinary picker")
	var profile: DirAccess = p.get_meta("_test_profile")
	var q := _make(live, profile.get_current_dir())
	if q == null:
		check(false, "fresh player")
		p.free()
		return
	q.save_selected_slot = 2
	q.open_load_menu()
	check(q.save_slots_meta[2].loadable and q.save_selected_slot == -1,
		"Title Load opens unarmed even with an inherited valid native slot")
	_click(q, Points.slot(q, 2))
	_click(q, Points.save_button(q))
	var restored := q.engine.vm
	check(q.app_state == q.AppState.MAP_SELECT and restored.waiting_map and restored.pc == pc
		and restored.stack == state and restored.map_enabled == mask, "fresh Load chooses decoded map dispatcher")
	# Begin from the actual UI. While no map action is pending, a release
	# cannot answer; a fresh complete gesture submits exactly one raw tag.
	_mouse(q, PIN, MOUSE_BUTTON_LEFT, false)
	check(restored.waiting_map and restored.pc == pc, "fresh late release inert")
	if live:
		_drive(q, true)
	else:
		_click(q, PIN)
		check(restored.waiting_click and not restored.waiting_map and restored.ret_reg == 9
			and restored.stack == [37, 9, 4], "one authored raw tag answer")
	q.free()
	_exercise_exit(p, live, true)
	p.free()


# Both game-phase exits use the same TExitUnit, but only AVG permits
# Esc/right-click cancellation. Drive the viewport rather than the action.
func _avg_button(pos: Vector2, down: bool, button: int = MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = pos
	event.pressed = down
	root.push_input(event, true)


func _avg_key(code: int) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event, true)


func _exercise_avg_exit(live: bool) -> void:
	var p := _make(live)
	if p == null:
		check(false, "create AVG exit player")
		return
	if not live:
		p.engine.profile = SrTitleProfile.new()
	p.app_state = p.AppState.AVG
	var vm := p.engine.vm
	vm.waiting_click = true
	vm.active_bg = -3 # White source frame, distinguishable from title.
	vm.message_visible = false
	vm.pc = 73
	vm.stack.assign([17, 25])
	p.avg_visible_chars = 4.0
	p.avg_auto_accum = 0.325
	var bgm := p.audio_mgr.bgm_player
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	var data := PackedByteArray()
	data.resize(44100)
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = data.size()
	bgm.stream = wav
	bgm.play()
	var signals := []
	p.exit_requested.connect(func() -> void: signals.append(true))
	var sr := p.surface_renderer
	for choice in ["no", "escape", "right", "yes"]:
		_avg_key(KEY_ESCAPE)
		_ticks(p)
		var row := Vector2(Points.menu(p, "exit"))
		_avg_button(row, true)
		_avg_button(row, false)
		check(p.avg_menu_open and p.app_state == p.AppState.AVG, "AVG Exit is deferred until slide-out")
		_ticks(p)
		check(p.app_state != p.AppState.TITLE and p.title_modal.is_empty() and not p.avg_menu_open
			and bgm.playing and bgm.stream == wav, "Exit must not go to title or stop audio before confirmation")
		if p.app_state == p.AppState.TITLE or not sr.map_exit_rect("yes").has_area():
			check(false, "missing TExitUnit over AVG")
			break
		check(p.framebuffer.surface.image.get_pixel(10, 10) == Color.WHITE, "AVG backdrop is retained")
		var yes := Vector2(sr.map_exit_rect("yes").get_center())
		var no := Vector2(sr.map_exit_rect("no").get_center())
		_avg_key(KEY_SPACE)
		_avg_key(KEY_A)
		_avg_key(KEY_UP)
		_avg_button(yes, true)
		p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		p.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
		_avg_button(yes, false)
		_avg_button(yes, true)
		_avg_button(no, false)
		p._process(1.0)
		check(signals.is_empty() and not p.avg_auto_mode and p.avg_auto_accum == 0.325
			and not p.avg_menu_open and sr.captured_map_exit().is_empty(), "no dispatch on drag, focus loss or underlying key")
		if choice == "no":
			_avg_button(no, true)
			_avg_button(no, false)
		else:
			_avg_button(yes, true)
			check(signals.is_empty(), "Yes press is not a confirmation")
			if choice == "escape":
				_avg_key(KEY_ESCAPE)
			elif choice == "right":
				_avg_button(no, true, MOUSE_BUTTON_RIGHT)
				_avg_button(no, false, MOUSE_BUTTON_RIGHT)
			_avg_button(yes, false)
		if choice == "yes":
			_avg_button(yes, true)
			_avg_button(yes, false)
			_avg_key(KEY_ESCAPE)
			check(signals.size() == 1, "AVG exit confirmation reaches host once")
		else:
			check(p.app_state == p.AppState.AVG and not p.avg_menu_open and signals.is_empty()
				and bgm.stream == wav and bgm.playing, "AVG cancel preserves playback: " + choice)
		check(p.engine.vm == vm and vm.pc == 73 and vm.stack == [17, 25] and vm.waiting_click
			and p.avg_visible_chars == 4.0, "AVG exit leaves the exact checkpoint untouched")
	p.free()


func _exercise_exit(p: KogadoHyMainPlayer, live: bool, confirm: bool) -> void:
	var vm := p.engine.vm
	var pc := vm.pc
	var stack := vm.stack.duplicate()
	var mask := vm.map_enabled.duplicate()
	var signals := []
	var count := func() -> void: signals.append(true)
	p.exit_requested.connect(count)
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_click(p, Vector2(Points.menu(p, "exit")))
	check(p.app_state == p.AppState.MAP_SELECT and p.avg_menu_open, "Exit waits for MenuWin closing")
	_click(p, Vector2(300, 250)) # native Yes area, before modal is shown
	_ticks(p)
	check(p.app_state == p.AppState.MAP_EXIT and not p.avg_menu_open and signals.is_empty(), "Exit opens over map without title")
	var sr := p.surface_renderer
	var yes := Vector2(sr.map_exit_rect("yes").get_center())
	var no := Vector2(sr.map_exit_rect("no").get_center())
	check(sr.hit_test_map_exit(Vector2i(294,244)) == "yes" and sr.hit_test_map_exit(Vector2i(339,265)) == "yes"
		and sr.hit_test_map_exit(Vector2i(340,244)) == "" and sr.hit_test_map_exit(Vector2i(352,244)) == "no"
		and sr.hit_test_map_exit(Vector2i(398,244)) == "", "TExitUnit half-open button bounds")
	if live:
		var form := p.engine.get_dfm_form("TExitUnit")
		check(not sr._parse_map_exit(form).is_empty(), "live TExitUnit accepted without title Text")
		var moved := form.duplicate(true)
		for node in moved.get("children", []):
			if node.name == "ExitWin":
				node.props.OffsetX = 50
		check(sr.prepare_map_exit(moved) and sr.hit_test_map_exit(Vector2i(344,244)) == "yes"
			and sr.hit_test_map_exit(Vector2i(294,244)) == "", "DFM runtime parent moves the modal")
		check(sr.prepare_map_exit(form), "restore original TExitUnit")
	elif not confirm:
		var img := p.framebuffer.surface.image
		check(img.get_pixel(216,186) == Color.YELLOW and img.get_pixel(300,250) == Color.RED, "authored fallback art origin")
		p.handle_logical_move(Vector2i(yes))
		check(img.get_pixel(300,250) == Color.GREEN, "focus uses block 1")
	_mouse(p, yes, MOUSE_BUTTON_LEFT)
	if not live:
		check(p.framebuffer.surface.image.get_pixel(300,250) == Color.BLUE, "down uses block 2")
	_mouse(p, no, MOUSE_BUTTON_LEFT, false)
	_click(p, PIN)
	_key(p, KEY_ESCAPE)
	_mouse(p, PIN, MOUSE_BUTTON_RIGHT)
	_ticks(p)
	check(p.app_state == p.AppState.MAP_EXIT and signals.is_empty() and not p._can_checkpoint_map(vm),
		"drag, map pin and menu keys cannot confirm, answer or checkpoint")
	if confirm:
		_click(p, yes)
		_click(p, yes)
		_click(p, PIN)
		check(signals.size() == 1, "confirmed exit sends one request")
	else:
		_click(p, no)
		_mouse(p, PIN, MOUSE_BUTTON_LEFT, false)
		check(p.app_state == p.AppState.MAP_SELECT and signals.is_empty() and p._map_pressed == -1, "No returns to unarmed map")
	check(p.engine.vm == vm and vm.waiting_map and vm.pc == pc and vm.stack == stack and vm.map_enabled == mask,
		"Exit never advances or replaces the pending map")
	p.exit_requested.disconnect(count)


func _open_action(p: KogadoHyMainPlayer, action: String) -> void:
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_click(p, Vector2(Points.menu(p, action)))
	_ticks(p)


func _ticks(p: KogadoHyMainPlayer) -> void:
	for _i in range(13):
		p._process(1.0 / 30.0)


func _mouse(p: KogadoHyMainPlayer, pos: Vector2, kind: int, down: bool = true) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = kind
	event.position = pos
	event.pressed = down
	p._input(event)


func _click(p: KogadoHyMainPlayer, pos: Vector2) -> void:
	_mouse(p, pos, MOUSE_BUTTON_LEFT)
	_mouse(p, pos, MOUSE_BUTTON_LEFT, false)


func _key(p: KogadoHyMainPlayer, code: int) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	p._input(event)


func _drive(p: KogadoHyMainPlayer, after_load: bool) -> void:
	var vm := p.engine.vm
	vm.scene_requested.disconnect(p._on_vm_scene)
	vm.rhythm_triggered.disconnect(p._on_vm_rhythm)
	vm.audio_command.disconnect(p._on_vm_audio)
	var next_scene: Array[String] = []
	vm.scene_requested.connect(func(target: String) -> void: next_scene.append(target))
	if after_load:
		_click(p, PIN)
		check(not vm.waiting_map, "actual restored tag 9 gesture accepted")
	var skipped_movie := false
	for _i in range(15000):
		if not next_scene.is_empty():
			if p.engine.load_scene(next_scene.pop_front()).is_empty():
				break
		if vm.waiting_stage:
			p._process(p.avg_transition_duration)
			continue
		if vm.pause_phase != SR01ScriptVM.Pause.NONE:
			p._process(maxf(1.0 / 30, vm.wait_timer_ms / 1000.0))
			continue
		if vm.waiting_media != SR01ScriptVM.Media.NONE:
			if after_load or skipped_movie or not Isolation.skip_a01_movie(p):
				check(false, "unexpected movie or failed a01 skip")
				return
			skipped_movie = true
			continue
		if vm.waiting_map:
			check(skipped_movie == (not after_load), "only the pre-save route crosses the a01 movie")
			check(p.app_state == p.AppState.MAP_SELECT and vm.script_id == (9 if after_load else 8)
				and vm.pc == (530 if after_load else 1534)
				and vm.effective_map_mask() == (296 if after_load else 808), "original map route PC and mask")
			print("Original map checkpoint route: ", vm.current_scene_alias, " @ ", vm.pc)
			return
		if vm.waiting_rhythm:
			var code := String(p.engine.profile.decode_rhythm_trigger(vm.pending_song_id).get("song_code", ""))
			if code != "SR17" or not p.engine.load_song(code):
				break
			vm.submit_rhythm_result(int(p.engine.musicu.simulate_perfect_autoplay().get("gauge", 0)))
		if vm.waiting_choice:
			vm.submit_choice(0)
		elif vm.waiting_click or vm.revealing_text:
			vm.resume_click()
		elif vm.wait_timer_ms > 0:
			vm.tick_wait(vm.wait_timer_ms)
		elif vm.visibility_yield:
			vm.visibility_yield = false
		elif not vm.step() and next_scene.is_empty():
			break
	check(false, "original route halted at %s:%d" % [vm.current_scene_alias, vm.pc])
