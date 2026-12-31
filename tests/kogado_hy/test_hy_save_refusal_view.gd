extends SceneTree
## Ordinary generated Story → Menu → Save; obstruct a disposable new slot
## with a real directory so the shared atomic writer cannot replace it.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
const TitleFixture := preload("res://tests/kogado_hy/fixture_title_dfm.gd")
const SubWin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const SLOT0 := "SR00.sav"
const SLOT1 := "SR01.sav"
const TEXT := "A generated dialogue."
const SENTINEL := "generated non-save directory marker"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_SAVE_REFUSAL_FAIL ", label)
	return ok


func _fixture(game: String) -> void:
	var art := {"MesBack": UrgalSurface.new(540, 120, Color8(20, 70, 130)).image.save_png_to_buffer(),
		"MesFrame": UrgalSurface.new(545, 120, Color.TRANSPARENT).image.save_png_to_buffer(),
		"SaveSaveScreen": Forms.SaveArt.new().read_entry("SaveSaveScreen")}
	for btn in [HyOriginalLayout.MES_LOOK_BTN, HyOriginalLayout.MES_AUTO_BTN, HyOriginalLayout.MES_SKIP_BTN]:
		var strip := UrgalSurface.new(btn.w, btn.h * btn.blocks)
		for i in range(btn.blocks):
			strip.image.fill_rect(Rect2i(0, i * btn.h, btn.w, btn.h), Color8(20 + 30 * i, 80, 200 - 20 * i))
		art[btn.res.get_file()] = strip.image.save_png_to_buffer()
	for i in range(1, 10):
		art["Menu%02d.png" % i] = UrgalSurface.new(180, 24 * 5, Color8(20 * i, 120, 60)).image.save_png_to_buffer()
	Fixture._make_title_offer_fixture(game, false, false, 0, false, true, "", "", -1, art, "identity_open")
	var script := Fixture._fixture_script(true, TEXT)
	# A checkpoint resumes at an instruction, not the end of the image.
	var strings := script.decode_u32(40)
	script = script.slice(0, strings) + PackedByteArray([0x0f, 0]) + script.slice(strings)
	for offset in [32, 40, 52, 60]:
		script.encode_u32(offset, script.decode_u32(offset) + 2)
	script.encode_u32(12, 0x13579bdf)
	Fixture._write_pack_entries(game.path_join("Script.pak"), {"a01": script, "scr0001": script})
	var panels := SubWin._fallback()
	panels["class"] = "TSubWinUnit"
	for node: Dictionary in Forms.subwin().children:
		if node.name == "MenuWin" or node.props.get("Parent") == "MenuWin":
			panels.children.append(node)
	var stream := FileAccess.open(game.path_join("FixtureRuntime.exe"), FileAccess.READ_WRITE)
	stream.seek_end()
	stream.store_buffer(TitleFixture.serialize(panels))
	stream.close()
	stream = FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	stream.store_string("[SR]\nUserTextSpeed=0\n")
	stream.close()


func _click(p: KogadoHyMainPlayer, logical: Vector2i, touch: bool) -> void:
	var rect := p.framebuffer.get_global_rect()
	var factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var pos := rect.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - Vector2(320, 240)) * factor
	for down: bool in [true, false]:
		if touch:
			var event := InputEventScreenTouch.new()
			event.window_id = root.get_window_id()
			event.index = 0
			event.position = root.get_final_transform() * pos
			event.pressed = down
			Input.parse_input_event(event)
			Input.flush_buffered_events()
		else:
			var event := InputEventMouseButton.new()
			event.position = pos
			event.button_index = MOUSE_BUTTON_LEFT
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
			event.pressed = down
			root.push_input(event, true)


func _back(overlay: UrgalMobileOverlay) -> void:
	if overlay != null:
		overlay.platform_event(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
		return
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = down
		root.push_input(event, true)


func _wait_for(predicate: Callable, max_ms := 5000) -> bool:
	var end := Time.get_ticks_msec() + max_ms
	while Time.get_ticks_msec() < end:
		if predicate.call():
			return true
		await process_frame
	return false


func _open_picker(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay, touch: bool, save: bool) -> bool:
	_back(overlay)
	var menu := p.system_ui_renderer.menu_win
	if not check(await _wait_for(func(): return p.avg_menu_open and menu.is_ready()), "ordinary settled Story Menu"):
		return false
	for row: Dictionary in menu.get_paint_rows():
		if row.id == ("save" if save else "load") and row.interactive:
			_click(p, row.rect.get_center(), touch)
			return check(await _wait_for(func(): return p.app_state == (p.AppState.SAVE_MENU if save else p.AppState.LOAD_MENU)),
				"ordinary " + ("Save" if save else "Load") + " picker")
	return check(false, "authored ordinary Save/Load action")


func _select(p: KogadoHyMainPlayer, touch: bool, row: int) -> void:
	_click(p, p.system_ui_renderer.save_layout.tree.rect("SaveData%d" % row).get_center(), touch)
	check(p.save_selected_slot == row - 1, "ordinary row selection")


func _action(p: KogadoHyMainPlayer, touch: bool, save: bool) -> void:
	_click(p, p.system_ui_renderer.save_layout.tree.rect("SaveButton" if save else "LoadButton").get_center(), touch)


func _status(p: KogadoHyMainPlayer, row: int) -> String:
	var tree := p.system_ui_renderer.save_layout.tree
	return String(tree.node("FileInfo%d" % row).state.get("text", ""))


func _ink(p: KogadoHyMainPlayer, row: int) -> PackedByteArray:
	return p.framebuffer.surface.image.get_region(p.system_ui_renderer.save_layout.tree.rect("FileInfo%d" % row)).get_data()


func _normal_frame(p: KogadoHyMainPlayer, label: String) -> void:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(p.framebuffer.surface.image.get_data())
	print("HY_SAVE_REFUSAL_NORMAL ", label, " ", hash.finish().hex_encode())


func _check_refused(p: KogadoHyMainPlayer, vm: SR01ScriptVM, pc: int, prior: PackedByteArray, sentinel: String, blank: PackedByteArray, label: String) -> void:
	check(p.app_state == p.AppState.SAVE_MENU and p.engine.vm == vm and vm.pc == pc and vm.waiting_click,
		label + " refuses without leaving owner or advancing WAIT")
	check(not p.saves.has_file(SLOT1) and FileAccess.get_file_as_string(sentinel) == SENTINEL
		and p.saves.read_bytes(SLOT0) == prior and not p.save_slots_meta[1].get("exists", false),
		label + " real atomic failure does not create a file or touch prior slot/obstruction")
	check(p.saves.list_files().has(SLOT0) and not p.saves.list_files().has(SLOT1), label + " no false save listing")
	for name in DirAccess.get_directories_at(p.saves.get_game_dir()):
		check(not name.begins_with(".urgal-save-"), label + " failed staging retired")
	check(_status(p, 2) == "Write failed" and p.system_ui_renderer.save_layout.tree.visible("FileInfo2"),
		label + " existing authored FileInfo row reports failure")
	check(_ink(p, 2) != blank, label + " actual right-cell framebuffer shows error ink")


func _one(game: String, save_dir: String, touch: bool) -> void:
	var label := "touch" if touch else "mouse"
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = save_dir
	root.add_child(host)
	if not check(host.boot_game_dir(game).ok, label + " normal boot"):
		host.free()
		return
	var p := host.active_player as KogadoHyMainPlayer
	var overlay: UrgalMobileOverlay
	if touch:
		overlay = p.engine.create_mobile_overlay(p)
		root.add_child(overlay)
	if check(await _wait_for(func(): return p.app_state == p.AppState.TITLE and not p._page_wipe.active()), label + " normal title"):
		_click(p, p.surface_renderer.title_rect("start").get_center(), touch)
		if check(await _wait_for(func(): return p.app_state == p.AppState.AVG and p.engine.vm != null and p.engine.vm.waiting_click and p.engine.vm.message_buffer == TEXT), label + " owned generated dialogue WAIT"):
			await _exercise(p, overlay, touch, label)
	if overlay != null:
		overlay.retire()
		overlay.queue_free()
	host.stop_game()
	host.queue_free()
	await process_frame


func _exercise(p: KogadoHyMainPlayer, overlay: UrgalMobileOverlay, touch: bool, label: String) -> void:
	var vm := p.engine.vm
	var pc := vm.pc
	if not await _open_picker(p, overlay, touch, true):
		return
	_select(p, touch, 1)
	_action(p, touch, true)
	var prior := p.saves.read_bytes(SLOT0)
	if not check(not prior.is_empty() and p.save_slots_meta[0].get("loadable", false), label + " first actual ordinary saved slot"):
		return
	_normal_frame(p, label + " initial saved")
	var obstacle := p.saves.get_file_path(SLOT1)
	if not check(DirAccess.make_dir_absolute(obstacle) == OK, label + " disposable failed new slot directory"):
		return
	var sentinel := obstacle.path_join("marker.txt")
	var marker := FileAccess.open(sentinel, FileAccess.WRITE)
	if not check(marker != null, label + " obstruction marker write"):
		return
	marker.store_string(SENTINEL)
	marker.close()
	_select(p, touch, 2)
	var blank := _ink(p, 2)
	check(_status(p, 2).is_empty(), label + " unsaved row begins clear")
	_normal_frame(p, label + " blank selected")
	_action(p, touch, true)
	_check_refused(p, vm, pc, prior, sentinel, blank, label)
	_select(p, touch, 1)
	check(_status(p, 2).is_empty() and not _status(p, 1).is_empty(), label + " another row never displays stale refusal")
	_select(p, touch, 2)
	check(_status(p, 2).is_empty() and _ink(p, 2) == blank, label + " fresh selection clears old refusal")
	_action(p, touch, true)
	_check_refused(p, vm, pc, prior, sentinel, blank, label + " second attempt")
	_click(p, p.system_ui_renderer.save_layout.tree.rect("CloseButton").get_center(), touch)
	if not check(await _wait_for(func(): return p.app_state == p.AppState.AVG and p.engine.vm == vm and vm.waiting_click and vm.pc == pc), label + " ordinary Close returns same WAIT"):
		return
	if not await _open_picker(p, overlay, touch, true):
		return
	_select(p, touch, 2)
	check(_status(p, 2).is_empty(), label + " reopened picker has no stale refusal")
	_normal_frame(p, label + " reopened clear")
	_action(p, touch, true)
	_check_refused(p, vm, pc, prior, sentinel, blank, label + " reopened attempt")
	check(DirAccess.remove_absolute(sentinel) == OK and DirAccess.remove_absolute(obstacle) == OK, label + " retire only generated obstruction")
	_action(p, touch, true)
	check(p.saves.has_file(SLOT1) and p.save_slots_meta[1].get("loadable", false)
		and _status(p, 2) != "Write failed" and not _status(p, 2).is_empty()
		and p.saves.read_bytes(SLOT0) == prior, label + " visible ordinary retry commits and clears failure")
	_normal_frame(p, label + " retry saved")
	_click(p, p.system_ui_renderer.save_layout.tree.rect("CloseButton").get_center(), touch)
	if not check(await _wait_for(func(): return p.app_state == p.AppState.AVG), label + " ordinary Close before Load"):
		return
	if not await _open_picker(p, overlay, touch, false):
		return
	_select(p, touch, 2)
	_action(p, touch, false)
	check(await _wait_for(func(): return p.app_state == p.AppState.AVG and p.engine.vm != vm and p.engine.vm.waiting_click and p.engine.vm.pc == pc and p.engine.vm.message_buffer == TEXT), label + " ordinary Load restores actual committed WAIT")


func _run() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60
	check(Input.emulate_mouse_from_touch, "production touch emulation enabled")
	var temp := DirAccess.create_temp("urgal-hy-save-refusal")
	var game := temp.get_current_dir().path_join("game")
	_fixture(game)
	for touch: bool in [false, true]:
		print("HY_SAVE_REFUSAL_CASE ", "touch" if touch else "mouse")
		await _one(game, temp.get_current_dir().path_join("touch" if touch else "mouse"), touch)
	await create_timer(0.6).timeout
	print("HY_SAVE_REFUSAL failures=", failures)
	quit(0 if failures == 0 else 1)
