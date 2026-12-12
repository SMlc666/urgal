extends SceneTree

const Isolation := preload("res://tests/kogado_hy/isolated_player.gd")
const Fixture := preload("res://tests/test_hy_map_resume.gd")
const PIN := Vector2(539, 117)
const ACTION := Vector2(340, 340)
const SLOT_2 := Vector2(221, 156)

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
	_case(false)
	if not private_path.is_empty():
		_case(true)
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
		var src := Fixture.Source.new()
		src.has_pin = true
		p.vfs.mount_provider("Script", src)
		p.vfs.mount_provider("SR", src)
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
	p._map_owner_id = 0
	_key(p, KEY_ESCAPE)
	check(not p.avg_menu_open, "untrusted map cannot open MenuWin")
	p.open_save_menu(p.AppState.MAP_SELECT)
	p.open_load_menu(p.AppState.MAP_SELECT)
	p.open_config_menu(p.AppState.MAP_SELECT)
	check(p.app_state == p.AppState.MAP_SELECT and not p.saves.has_file("SR00.sav"), "untrusted map cannot open public dialogs")
	p._map_owner_id = owner

	_mouse(p, PIN, MOUSE_BUTTON_LEFT)
	check(p._map_pressed == 9, "real left-down owns pin")
	_mouse(p, PIN, MOUSE_BUTTON_RIGHT)
	check(p.avg_menu_open and p._map_pressed == -1, "real right-down acquires modal and drops old capture")
	_mouse(p, PIN, MOUSE_BUTTON_LEFT, false)
	_click(p, Vector2(300, 237))
	_ticks(p)
	check(p.system_ui_renderer.menu_win.get_focus_ids() == PackedStringArray(["save", "load", "config", "title"]),
		"stable map mask and intentional disabled Exit")
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_mouse(p, PIN, MOUSE_BUTTON_LEFT, false)
	check(not p.avg_menu_open and p.app_state == p.AppState.MAP_SELECT and p.engine.vm == vm and vm.pc == pc
		and vm.waiting_map and vm.stack == state and vm.map_enabled == mask, "cancel and late release preserve map")

	p.save_selected_slot = 8
	p.save_scroll_top = 2
	_open_action(p, 3)
	check(p.app_state == p.AppState.SAVE_MENU and p.save_selected_slot == -1 and p.save_scroll_top == 0,
		"map Save starts unselected and at top of list")
	_click(p, ACTION)
	check(p.app_state == p.AppState.SAVE_MENU and not p.saves.has_file("SR00.sav"), "unselected action never targets slot zero")
	_mouse(p, ACTION, MOUSE_BUTTON_RIGHT)
	check(p.app_state == p.AppState.MAP_SELECT and vm.pc == pc and p.save_selected_slot == 8
		and p.save_scroll_top == 2, "right-click Save cancel restores the ordinary picker")
	_open_action(p, 4)
	_click(p, SLOT_2)
	_click(p, ACTION)
	check(p.app_state == p.AppState.LOAD_MENU and p.save_selected_slot == -1 and p.engine.vm == vm, "Load refuses empty slot")
	_key(p, KEY_ESCAPE)
	_open_action(p, 5)
	check(p.app_state == p.AppState.CONFIG_MENU, "Config is available")
	_key(p, KEY_ESCAPE)
	check(p.app_state == p.AppState.MAP_SELECT and vm.pc == pc and vm.stack == state
		and not p.saves.has_file(HyConfigState.CONFIG_FILENAME), "unchanged Config cancel has no side effects")

	_open_action(p, 3)
	_click(p, SLOT_2)
	_click(p, ACTION)
	check(p.app_state == p.AppState.MAP_SELECT and vm.waiting_map and p.engine.vm == vm and vm.pc == pc
		and vm.stack == state and p.saves.has_file("SR02.sav"), "Save returns to same trusted pending map")
	_open_action(p, 4)
	_click(p, SLOT_2)
	# A recognized slot can become unreadable while its list is open.
	var original := p.saves.read_bytes("SR02.sav")
	check(p.saves.write_bytes_atomic("SR02.sav", PackedByteArray([1])) == OK, "make selected slot unreadable")
	_click(p, ACTION)
	check(p.app_state == p.AppState.LOAD_MENU and p.engine.vm == vm and vm.pc == pc
		and vm.stack == state and vm.waiting_map, "failed map-origin Load preserves selection and paused VM")
	check(p.saves.write_bytes_atomic("SR02.sav", original) == OK, "restore authorized test slot")
	_key(p, KEY_ESCAPE)
	_open_action(p, 4)
	_click(p, SLOT_2)
	_click(p, ACTION)
	check(p.app_state == p.AppState.MAP_SELECT and p.engine.vm != vm and p.save_selected_slot == 8
		and p.save_scroll_top == 2, "successful map-origin load restores the ordinary picker")
	var profile: DirAccess = p.get_meta("_test_profile")
	var q := _make(live, profile.get_current_dir())
	if q == null:
		check(false, "fresh player")
		p.free()
		return
	q.open_load_menu()
	_click(q, SLOT_2)
	_click(q, ACTION)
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
	p.free()


func _open_action(p: KogadoHyMainPlayer, row: int) -> void:
	_key(p, KEY_ESCAPE)
	_ticks(p)
	_click(p, Vector2(300, 109 + (row + 1) * 32))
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
	for _i in range(15000):
		if not next_scene.is_empty():
			if p.engine.load_scene(next_scene.pop_front()).is_empty():
				break
		if vm.waiting_map:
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
