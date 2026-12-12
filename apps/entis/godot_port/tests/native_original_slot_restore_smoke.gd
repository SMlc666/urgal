extends "res://tests/native_story_save_cross_process_smoke.gd"
## Opt-in integration test: official game resources + original save copies.
## No save contents, filenames obtained from the script, or dialogue are logged.

const Context = preload("res://scripts/native_save_context.gd")
var _slot_filename := "Save000.dat"
var _slot_form_id := "ID_SELECT01"


func _run() -> void:
	Engine.max_fps = 90
	var args := OS.get_cmdline_user_args()
	if args.size() not in [2, 3] or not args[0].is_absolute_path() or not args[1].is_absolute_path():
		await _fail_phase("usage: -- /absolute/game-dir /absolute/native-save-directory [zero-based-slot-0-to-5]")
		return
	if args.size() == 3:
		if not args[2].is_valid_int() or int(args[2]) not in range(6):
			await _fail_phase("select a slot on the first page (0 to 5)")
			return
		_slot_filename = "Save%03d.dat" % int(args[2])
		_slot_form_id = "ID_SELECT%02d" % (int(args[2]) + 1)
	var input_files: Array[String] = [_slot_filename, "system.dat", "config.dat"]
	_game_dir = args[0]
	var source_dir: String = args[1]
	_save_dir = TestSupport.new_save_dir("native_original_slot")
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_save_dir)) != OK:
		await _fail_phase("cannot create isolated save directory")
		return
	# The standalone invocation must provide its own isolated XDG_DATA_HOME.
	if not _is_safe_save_dir(_save_dir) or not FileAccess.file_exists(_game_dir.path_join("system/yosuga.csx")):
		await _fail_phase("missing original game directory or isolated test save directory")
		return
	var hashes := {}
	for name: String in input_files:
		var source: String = source_dir.path_join(name)
		hashes[name] = FileAccess.get_sha256(source)
		if hashes[name].is_empty() or DirAccess.copy_absolute(source, ProjectSettings.globalize_path(_save_dir.path_join(name))) != OK:
			await _fail_phase("cannot stage native save copy")
			return
	var slot_path := _save_dir.path_join(_slot_filename)
	var decoded := Context.read(slot_path)
	if not decoded.get("ok", false):
		await _fail_phase(str(decoded.get("error", "native slot decode failed")))
		return
	var source_fields: Dictionary = decoded["payload"]["fields"]
	var saved_scenario: String = source_fields["scenarioCall"]
	var saved_step := int(source_fields["hitretCount"]["value"])
	var player: Node = await _start_player(true)
	if player == null or not player.is_initialized or not player.is_title_mode or not TestSupport.uses_isolated_saves(player.host, _save_dir):
		await _fail_phase("cold start did not enter original Title")
		return

	var continue_button: TextureButton
	var title_deadline := Time.get_ticks_msec() + 35_000
	while Time.get_ticks_msec() < title_deadline:
		await process_frame
		var window := _active_window(player)
		var menu := _find_form_page(window.root_sprites, "ID_PAGE_MENU") if window != null else null
		continue_button = _native_button(player, menu.find_form_item("ID_CONTINUE") if menu != null else null)
		if _usable(continue_button):
			break
	if not _usable(continue_button):
		await _fail_phase("Title Continue missing")
		return
	await _click(continue_button)
	if not await _wait_for_stack(player, "LoadSaveWindow::run", 900):
		await _fail_phase("Title Continue did not enter authored slot selector")
		return

	var button: TextureButton
	var loaded_thumbnail := false
	for frame in range(240):
		await process_frame
		var window := _active_window(player)
		var page := _find_form_page(window.root_sprites, "ID_PAGE_LOAD") if window != null else null
		var card := page.find_form_item(_slot_form_id) if page != null else null
		button = _native_button(player, card.find_form_item("ID_SELECT") if card != null else null)
		if window != null:
			for sprite: Host.HostSprite in window.root_sprites:
				loaded_thumbnail = loaded_thumbnail or _find_slot_thumbnail(sprite)
		if _usable(button) and loaded_thumbnail:
			break
	if not _usable(button) or not loaded_thumbnail:
		await _fail_phase("authored slot card or 120×90 native thumbnail not selectable: enabled=%s thumbnail=%s host=%s" % [_usable(button), loaded_thumbnail, player.host.last_error])
		return
	await _click(button)
	var confirm: TextureButton
	for frame in range(300):
		await process_frame
		if _stack_contains(player.vm.call_stack, "Confirm"):
			var window := _active_window(player)
			confirm = _native_button(player, _find_button(window.root_sprites, "ID_YES") if window != null else null)
		if _usable(confirm):
			break
	if not _usable(confirm):
		await _fail_phase("authored load confirmation did not appear")
		return
	var before: Variant = player.vm.globals_by_name.get("scObj")
	if not before is VM.CsxInstance:
		await _fail_phase("Title did not initialize the original ScenarioObject")
		return
	before.set_field("scenarioCall", "NONEXISTENT_NATIVE_RESTORE_SENTINEL")
	await _click(confirm)

	for frame in range(900):
		if not player.is_title_mode:
			break
		await process_frame
	var loaded: Variant = player.vm.globals_by_name.get("scObj")
	if player.is_title_mode or not loaded is VM.CsxInstance or loaded.get_field("scenarioCall") != saved_scenario or loaded.get_field("hitretCount") != saved_step:
		await _fail_phase("authored load did not hand off the exact native scenario cursor (%s)" % player.host.last_error)
		return
	var checkpoints: Array[int] = []
	var input_pulses := 0
	var pulses_for_wait := 0
	for frame in range(3600):
		await process_frame
		if not player.vm.last_error.is_empty():
			break
		if not player.host.is_waiting_input:
			continue
		var step: Variant = loaded.get_field("hitretCount")
		if not step is int:
			break
		if checkpoints.is_empty() or step != checkpoints.back():
			if step != saved_step + checkpoints.size():
				break
			checkpoints.append(step)
			_capture_reference(player, checkpoints.size() - 1)
			if checkpoints.size() == 4:
				break
			pulses_for_wait = 0
		if pulses_for_wait >= 4:
			break
		player._advance_line()
		if player.host.is_waiting_input:
			break
		input_pulses += 1
		pulses_for_wait += 1
	if checkpoints.size() != 4:
		await _fail_phase("did not reach the saved wait and 3 consecutive script waits (%d/%d, %d pulses)" % [checkpoints.size(), 4, input_pulses])
		return

	for name: String in input_files:
		if FileAccess.get_sha256(source_dir.path_join(name)) != hashes[name] or FileAccess.get_sha256(_save_dir.path_join(name)) != hashes[name]:
			await _fail_phase("load mutated a native original or staged copy")
			return
	print("PASS native original slot: authored Title/Continue/slot/Confirm, native thumbnail, exact cursor and 4 Story waits; files unchanged")
	await _finish(0)


# Optional private pixel evidence: only the authored CG image, not a viewport.
func _capture_reference(player: Node, index: int) -> void:
	var path := OS.get_environment("Y2K_NATIVE_SAVE_CAPTURE")
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		return
	var adv: Variant = player.vm.globals_by_name.get("adv")
	var cg: Variant = adv.get_field("sprCg") if adv is VM.CsxInstance else null
	if cg is Host.HostSprite and cg.image != null:
		cg.image.save_png(path.path_join("cg_%d.png" % index))
		var pos := FileAccess.open(path.path_join("cg_%d.txt" % index), FileAccess.WRITE)
		if pos != null:
			pos.store_line("%d,%d" % [cg.position.x - cg.rev_center.x, cg.position.y - cg.rev_center.y])


func _usable(button: TextureButton) -> bool:
	return button != null and not button.disabled and button.is_visible_in_tree()


func _find_slot_thumbnail(sprite: Host.HostSprite) -> bool:
	if sprite.filename.to_lower() == _slot_filename.to_lower() and sprite.image != null and sprite.image.get_size() == Vector2i(120, 90):
		return true
	for child: Host.HostSprite in sprite.children:
		if _find_slot_thumbnail(child):
			return true
	return false


func _fail_phase(message: String) -> void:
	printerr("FAIL native original slot: " + message)
	await _finish(1)
