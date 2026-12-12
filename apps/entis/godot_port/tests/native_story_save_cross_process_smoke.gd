extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const TestSupport = preload("res://tests/test_support.gd")

const SAVE_SLOT := 3
const STORY_SCENARIO := "00_Z000"
const RESTORE_SENTINEL_PREFIX := "__CROSS_PROCESS_RESTORE_SENTINEL__"
const COLD_TITLE_TIMEOUT_USEC := 15_000_000
const COLD_TITLE_POLL_SEC := 0.01

var _owned_player: Node = null
var _game_dir := ""
var _save_dir := ""
var _expected_path := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3:
		printerr("FAIL Usage: <save|restore> <game-dir> <shared-user-save-dir>")
		quit(2)
		return
	var stage := str(args[0])
	_game_dir = str(args[1])
	_save_dir = str(args[2])
	_expected_path = _save_dir.path_join("story-save-expected.json")
	if not _verify_save_dir_guard():
		printerr("FAIL Save-directory containment guard regression")
		quit(2)
		return
	if not _is_safe_save_dir(_save_dir):
		printerr("FAIL Refusing save directory outside the resolved isolated test root: %s" % _save_dir)
		quit(2)
		return
	if not _game_dir.is_absolute_path() or not FileAccess.file_exists(_game_dir.path_join("system/yosuga.csx")):
		printerr("FAIL Original game directory is invalid: %s" % _game_dir)
		quit(2)
		return
	if not _save_dir.begins_with(TestSupport.SAVE_ROOT + "/"):
		printerr("FAIL Refusing non-isolated save directory: %s" % _save_dir)
		quit(2)
		return
	print("CHILD_PID=%d STAGE=%s SAVE_DIR=%s" % [OS.get_process_id(), stage, _save_dir])
	match stage:
		"save":
			await _run_original_story_save_ui()
		"restore":
			await _run_cold_title_restore()
		_:
			printerr("FAIL Unknown stage: %s" % stage)
			await _finish(2)


func _verify_save_dir_guard() -> bool:
	return (
		_is_safe_save_dir(TestSupport.SAVE_ROOT.path_join("story_cross_process_guard_test"))
		and not _is_safe_save_dir(TestSupport.SAVE_ROOT.path_join("../outside"))
		and not _is_safe_save_dir(TestSupport.SAVE_ROOT + "_outside/save")
		and not _is_safe_save_dir(TestSupport.SAVE_ROOT.path_join("nested/save"))
		and _verify_thumbnail_metadata_validation()
	)


func _verify_thumbnail_metadata_validation() -> bool:
	var valid_filename := "Save003.dat.123456_42.png"
	var valid_hash := "0123456789abcdef".repeat(4)
	var invalid_cases: Array[Dictionary] = [
		{"file": 123, "hash": valid_hash},
		{"file": valid_filename, "hash": 123},
		{"file": valid_filename + "\n", "hash": valid_hash},
		{"file": valid_filename, "hash": valid_hash + "\n"},
	]
	for test_case in invalid_cases:
		if bool(_validate_thumbnail_metadata(test_case["file"], test_case["hash"]).get("ok", false)):
			printerr("FAIL Thumbnail metadata validator accepted invalid synthetic case: %s" % str(test_case))
			return false
	return bool(_validate_thumbnail_metadata(valid_filename, valid_hash).get("ok", false))


func _is_safe_save_dir(path: String) -> bool:
	if not path.begins_with(TestSupport.SAVE_ROOT + "/"):
		return false
	var resolved_root := _resolve_path(ProjectSettings.globalize_path(TestSupport.SAVE_ROOT))
	var resolved_save := _resolve_path(ProjectSettings.globalize_path(path))
	return not resolved_root.is_empty() and not resolved_save.is_empty() and resolved_save.get_base_dir() == resolved_root


func _resolve_path(path: String) -> String:
	var output: Array[String] = []
	var exit_code: int = OS.execute("realpath", PackedStringArray(["-m", path]), output, false)
	if exit_code != 0 or output.is_empty():
		return ""
	return output[0].strip_edges()


func _run_original_story_save_ui() -> void:
	var player: Node = await _start_player(false)
	if player == null or not bool(player.get("is_initialized")):
		await _finish(1)
		return
	if not TestSupport.uses_isolated_saves(player.host, _save_dir):
		printerr("FAIL Child 1 did not use the shared isolated save directory")
		await _finish(1)
		return

	var story_ready := false
	for frame in range(1200):
		await process_frame
		if player.host.is_waiting_input and player.story_window_compositor_active:
			story_ready = true
			break
	if not story_ready:
		printerr("FAIL Child 1 did not reach the original Story input wait")
		await _finish(1)
		return

	var story_window: Host.HostWindow = _active_window(player)
	var save_sprite: Host.HostSprite = _find_button(story_window.root_sprites, "ID_SAVE") if story_window != null else null
	var save_button: TextureButton = _native_button(player, save_sprite)
	if save_button == null or save_button.disabled or not save_button.is_visible_in_tree():
		printerr("FAIL Original Story HostWindow has no active ID_SAVE control")
		await _finish(1)
		return
	print("CHILD1_STORY_WAIT stack=%s; dispatching InputEventMouseButton to original ID_SAVE" % _stack(player.vm.call_stack))
	await _click(save_button)
	if not await _wait_for_stack(player, "LoadSaveWindow::run", 900):
		printerr("FAIL Original Story ID_SAVE did not enter LoadSaveWindow::run; stack=%s queue=%s vm_error='%s' host_error='%s'" % [_stack(player.vm.call_stack), str(player.host.pending_commands_snapshot()), player.vm.last_error, player.host.last_error])
		await _finish(1)
		return

	var save_window: Host.HostWindow = _active_window(player)
	var save_page: Host.HostSprite = _find_form_page(save_window.root_sprites, "ID_PAGE_SAVE") if save_window != null else null
	var slot_page: Host.HostSprite = save_page.find_form_item("ID_SELECT04") if save_page != null else null
	var slot_sprite: Host.HostSprite = slot_page.find_form_item("ID_SELECT") if slot_page != null else null
	var slot_button: TextureButton = _native_button(player, slot_sprite)
	if slot_button == null or slot_button.disabled or not slot_button.is_visible_in_tree():
		printerr("FAIL Original Story Save page does not expose an active Save003 ID_SELECT04")
		await _finish(1)
		return
	if slot_sprite.full_btn_id != "ID_PAGE_SAVE\\\\ID_SELECT04\\\\ID_SELECT":
		printerr("FAIL Unexpected original Save003 command path: %s" % slot_sprite.full_btn_id)
		await _finish(1)
		return

	var slot_path: String = player.host.get_save_path("Save003.dat")
	var system_path: String = player.host.get_save_path("system.dat")
	var system_hash_before: String = FileAccess.get_sha256(system_path) if FileAccess.file_exists(system_path) else ""
	await _click(slot_button)
	var saved := false
	for frame in range(600):
		await process_frame
		if FileAccess.file_exists(slot_path) and FileAccess.file_exists(system_path):
			saved = true
			break
	if not saved:
		printerr("FAIL Original Story save UI did not create Save003.dat and system.dat; stack=%s" % _stack(player.vm.call_stack))
		await _finish(1)
		return

	var data_bytes := FileAccess.get_file_as_bytes(slot_path).size()
	var thumbnail := _inspect_committed_thumbnail(slot_path)
	var thumbnail_bytes := int(thumbnail.get("byte_size", 0))
	var system_hash_after: String = FileAccess.get_sha256(system_path)
	var slot_info: Dictionary = player.get_slot_info(SAVE_SLOT)
	var sc_obj: Variant = player.vm.globals_by_name.get("scObj", null)
	var scenario_call := str(sc_obj.get_field("scenarioCall")) if sc_obj is VM.CsxInstance else ""
	if (
		data_bytes <= 0 or not bool(thumbnail.get("ok", false))
		or system_hash_before.is_empty() or system_hash_after == system_hash_before
		or not bool(slot_info.get("exists", false))
		or str(slot_info.get("comment", "")).is_empty()
		or scenario_call.is_empty()
		or not player.vm.last_error.is_empty()
	):
		printerr("FAIL Original Story save artifacts/state invalid: data=%d thumb=%d system_changed=%s slot=%s scenarioCall='%s' vm_error='%s'" % [data_bytes, thumbnail_bytes, str(system_hash_after != system_hash_before), str(slot_info), scenario_call, player.vm.last_error])
		await _finish(1)
		return

	var expected := {
		"save_slot": SAVE_SLOT,
		"scenario_call": scenario_call,
		"save_comment": str(slot_info.get("comment", "")),
		"save_sha256": FileAccess.get_sha256(slot_path),
		"thumbnail_file": str(thumbnail.get("file", "")),
		"thumbnail_sha256": str(thumbnail.get("sha256", "")),
		"thumbnail_byte_size": thumbnail_bytes,
		"thumbnail_width": int(thumbnail.get("width", 0)),
		"thumbnail_height": int(thumbnail.get("height", 0)),
		"system_sha256": system_hash_after,
		"child1_pid": OS.get_process_id()
	}
	var expected_file := FileAccess.open(_expected_path, FileAccess.WRITE)
	if expected_file == null:
		printerr("FAIL Could not record expected cross-process state at %s" % _expected_path)
		await _finish(1)
		return
	expected_file.store_string(JSON.stringify(expected, "\t"))
	expected_file.flush()
	expected_file.close()
	print("CHILD1_SAVE_ABS=%s" % ProjectSettings.globalize_path(_save_dir))
	print("CHILD1_EXPECTED=%s" % ProjectSettings.globalize_path(_expected_path))
	print("PASS STORY_SAVE_CHILD slot=Save003 data_bytes=%d thumbnail_bytes=%d system_changed=true scenarioCall='%s' comment='%s' stack=%s" % [data_bytes, thumbnail_bytes, scenario_call, str(slot_info.get("comment", "")), _stack(player.vm.call_stack)])
	await _finish(0)


func _run_cold_title_restore() -> void:
	var expected_absolute := ProjectSettings.globalize_path(_expected_path)
	if not FileAccess.file_exists(expected_absolute):
		printerr("FAIL Child 2 cannot find Child 1 expected-state record: %s" % expected_absolute)
		await _finish(1)
		return
	var expected: Variant = JSON.parse_string(FileAccess.get_file_as_string(expected_absolute))
	if not expected is Dictionary or str(expected.get("scenario_call", "")).is_empty():
		printerr("FAIL Child 1 expected-state record is malformed: %s" % str(expected))
		await _finish(1)
		return
	var slot_path := ProjectSettings.globalize_path(_save_dir.path_join("Save003.dat"))
	var system_path := ProjectSettings.globalize_path(_save_dir.path_join("system.dat"))
	var thumbnail_before := _inspect_committed_thumbnail(slot_path)
	if (
		not FileAccess.file_exists(slot_path) or not FileAccess.file_exists(system_path)
		or FileAccess.get_sha256(slot_path) != str(expected.get("save_sha256", ""))
		or FileAccess.get_sha256(system_path) != str(expected.get("system_sha256", ""))
		or not _thumbnail_matches_expected(thumbnail_before, expected)
	):
		printerr("FAIL Child 2 did not see Child 1's unchanged save/thumbnail artifacts: thumbnail=%s" % str(thumbnail_before))
		await _finish(1)
		return

	var player: Node = await _start_player(true)
	if player == null or not bool(player.get("is_initialized")) or not player.is_title_mode:
		printerr("FAIL Child 2 did not cold-start into the original Title")
		await _finish(1)
		return
	if not TestSupport.uses_isolated_saves(player.host, _save_dir):
		printerr("FAIL Child 2 did not reuse Child 1's isolated save directory")
		await _finish(1)
		return

	var continue_button := await _wait_for_cold_title_continue(player)
	if continue_button == null:
		printerr("FAIL Cold-start Title did not expose an active original ID_CONTINUE; stack=%s" % _stack(player.vm.call_stack))
		await _finish(1)
		return
	print("CHILD2_TITLE_READY pid=%d; dispatching InputEventMouseButton to original ID_CONTINUE" % OS.get_process_id())
	await _click(continue_button)
	if not await _wait_for_stack(player, "LoadSaveWindow::run", 900):
		printerr("FAIL Original Title Continue did not enter LoadSaveWindow::run")
		await _finish(1)
		return

	var load_window: Host.HostWindow = _active_window(player)
	var load_page: Host.HostSprite = _find_form_page(load_window.root_sprites, "ID_PAGE_LOAD") if load_window != null else null
	var slot_page: Host.HostSprite = load_page.find_form_item("ID_SELECT04") if load_page != null else null
	var slot_sprite: Host.HostSprite = slot_page.find_form_item("ID_SELECT") if slot_page != null else null
	var slot_button: TextureButton = _native_button(player, slot_sprite)
	var slot_comment: Host.HostSprite = slot_page.find_form_item("ID_COMMENT") if slot_page != null else null
	if (
		slot_button == null or slot_button.disabled or not slot_button.is_visible_in_tree()
		or slot_comment == null or slot_comment.text_content != str(expected.get("save_comment", ""))
	):
		printerr("FAIL Cold-start native LoadSaveWindow does not show saved Save003; button=%s comment=%s expected='%s'" % [str(slot_button), str(slot_comment.text_content) if slot_comment != null else "null", str(expected.get("save_comment", ""))])
		await _finish(1)
		return
	await _click(slot_button)

	var confirm_yes_button: TextureButton = null
	for frame in range(240):
		await process_frame
		if _stack_contains(player.vm.call_stack, "Confirm"):
			var confirm_window: Host.HostWindow = _active_window(player)
			var yes_sprite: Host.HostSprite = _find_button(confirm_window.root_sprites, "ID_YES") if confirm_window != null else null
			confirm_yes_button = _native_button(player, yes_sprite)
		if confirm_yes_button != null and confirm_yes_button.is_visible_in_tree() and not confirm_yes_button.disabled:
			break
	if confirm_yes_button == null or not confirm_yes_button.is_visible_in_tree() or confirm_yes_button.disabled:
		printerr("FAIL Cold-start native Save003 selection did not expose the original ID_YES confirmation")
		await _finish(1)
		return

	var pre_load_sc_obj: Variant = player.vm.globals_by_name.get("scObj", null)
	if not pre_load_sc_obj is VM.CsxInstance:
		printerr("FAIL Fresh Title runtime has no scObj restore discriminator")
		await _finish(1)
		return
	var sentinel := RESTORE_SENTINEL_PREFIX + str(OS.get_process_id())
	pre_load_sc_obj.set_field("scenarioCall", sentinel)
	if str(pre_load_sc_obj.get_field("scenarioCall")) != sentinel:
		printerr("FAIL Could not inject cold-process restore sentinel")
		await _finish(1)
		return
	print("CHILD2_BEFORE_CONFIRM scenarioCall='%s'; accepting original ID_YES" % sentinel)
	await _click(confirm_yes_button)
	var resumed := false
	for frame in range(600):
		await process_frame
		if not player.is_title_mode and not _stack_contains(player.vm.call_stack, "LoadSaveWindow::run"):
			resumed = true
			break
	if not resumed:
		printerr("FAIL Native Title restore did not return to a running Story session; stack=%s vm_error='%s' host_error='%s'" % [_stack(player.vm.call_stack), player.vm.last_error, player.host.last_error])
		await _finish(1)
		return

	var restored_sc_obj: Variant = player.vm.globals_by_name.get("scObj", null)
	var restored_scenario_call := str(restored_sc_obj.get_field("scenarioCall")) if restored_sc_obj is VM.CsxInstance else ""
	var restored_cursor: Variant = restored_sc_obj.get_field("hitretCount") if restored_sc_obj is VM.CsxInstance else null
	var saved_cursor: Variant = expected.get("hitret_count")
	var cursor_matches: bool = not expected.has("hitret_count") or (
		restored_cursor is int
		and (saved_cursor is int or (saved_cursor is float and is_finite(saved_cursor) and saved_cursor == floorf(saved_cursor)))
		and saved_cursor == restored_cursor
	)
	# Original Continue leaves main in the interpreter and calls
	# ScenarioLoop itself. The projected Story first becomes visible after
	# the title VM slice, so its entry IP and pending args are already gone.
	# The synthetic launcher-load handoff never retains this native main.
	if (
		not player.is_running or not player._native_application_running
		or not _stack_contains(player.vm.call_stack, "ScenarioLoop")
		or restored_scenario_call != str(expected.get("scenario_call", ""))
		or restored_scenario_call == sentinel or not cursor_matches
		or not player.vm.last_error.is_empty()
	):
		printerr("FAIL Cold-process authored continuation mismatch: expected='%s' actual='%s' saved_cursor=%s actual_cursor=%s stack=%s, vm_error='%s'" %
			[str(expected.get("scenario_call", "")), restored_scenario_call, str(saved_cursor), str(restored_cursor), _stack(player.vm.call_stack), player.vm.last_error])
		await _finish(1)
		return
	print("CHILD2_NATIVE_CONTINUATION scene=%s cursor=%s exact_saved_cursor=%s" %
		[restored_scenario_call, str(restored_cursor), str(expected.has("hitret_count"))])

	if not await _wait_for_distinct_story_waits(player, 600):
		printerr("FAIL Cold-process restored continuation did not advance through two distinct Story input waits; waiting=%s stack=%s" % [str(player.host.is_waiting_input), _stack(player.vm.call_stack)])
		await _finish(1)
		return
	var thumbnail_after := _inspect_committed_thumbnail(slot_path)
	if not _thumbnail_matches_expected(thumbnail_after, expected):
		printerr("FAIL Restore changed or invalidated committed thumbnail metadata/bytes: %s" % str(thumbnail_after))
		await _finish(1)
		return
	if FileAccess.get_sha256(slot_path) != str(expected.get("save_sha256", "")):
		printerr("FAIL Child 2 changed Child 1's Save003.dat while restoring")
		await _finish(1)
		return
	print("PASS STORY_RESTORE_CHILD cold_title_continue=true slot=Save003 pid=%d restored_scenarioCall='%s' sentinel_replaced=true story_waits=2 distinct=true" % [OS.get_process_id(), restored_scenario_call])
	await _finish(0)


func _wait_for_cold_title_continue(player: Node) -> TextureButton:
	# Authored Logo waits use time, not a number of engine frames. In
	# headless CI hundreds of unpaced process_frames can pass in a flash.
	var deadline := Time.get_ticks_usec() + COLD_TITLE_TIMEOUT_USEC
	while Time.get_ticks_usec() < deadline:
		await create_timer(COLD_TITLE_POLL_SEC, true, false, true).timeout
		if not player.is_running or not player.vm.last_error.is_empty():
			return null
		if not _stack_contains(player.vm.call_stack, "Title"):
			continue
		var window := _active_window(player)
		if window == null:
			continue
		for page_id: String in ["ID_PAGE_MENU", "ID_PAGE_MENU_FULL"]:
			var menu := _find_form_page(window.root_sprites, page_id)
			var button := _native_button(player, menu.find_form_item("ID_CONTINUE") if menu != null else null)
			if button != null and button.is_visible_in_tree() and not button.disabled:
				return button
	return null


func _inspect_committed_thumbnail(save_path: String) -> Dictionary:
	if not FileAccess.file_exists(save_path):
		return {"ok": false, "error": "save document missing"}
	var document: Variant = JSON.parse_string(FileAccess.get_file_as_string(save_path))
	if not document is Dictionary or document.get("__yzk_save_document__", false) != true:
		return {"ok": false, "error": "invalid save-document marker/object"}
	var metadata := _validate_thumbnail_metadata(
		document.get("thumbnail_file", null), document.get("thumbnail_sha256", null)
	)
	if not bool(metadata.get("ok", false)):
		return metadata
	var filename: String = metadata["file"]
	var manifest_hash: String = metadata["sha256"]
	var thumbnail_path := _save_dir.path_join(filename)
	if not FileAccess.file_exists(thumbnail_path):
		return {"ok": false, "error": "referenced thumbnail missing: '%s'" % filename}
	var bytes := FileAccess.get_file_as_bytes(thumbnail_path)
	if bytes.is_empty():
		return {"ok": false, "error": "referenced thumbnail is empty"}
	var hasher := HashingContext.new()
	if hasher.start(HashingContext.HASH_SHA256) != OK or hasher.update(bytes) != OK:
		return {"ok": false, "error": "could not hash referenced thumbnail bytes"}
	var actual_hash := hasher.finish().hex_encode()
	if actual_hash.to_lower() != manifest_hash.to_lower():
		return {"ok": false, "error": "thumbnail bytes do not match manifest hash"}
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK:
		return {"ok": false, "error": "referenced thumbnail bytes are not a decodable PNG"}
	var width := image.get_width()
	var height := image.get_height()
	if width <= 0 or height <= 0 or width > 4096 or height > 4096 or width > (4 * 1024 * 1024) / height:
		return {"ok": false, "error": "thumbnail dimensions out of bounds: %dx%d" % [width, height]}
	return {
		"ok": true,
		"file": filename,
		"sha256": actual_hash,
		"width": width,
		"height": height,
		"byte_size": bytes.size()
	}


func _validate_thumbnail_metadata(filename_value: Variant, hash_value: Variant) -> Dictionary:
	if not filename_value is String:
		return {"ok": false, "error": "thumbnail_file must be a String"}
	if not hash_value is String:
		return {"ok": false, "error": "thumbnail_sha256 must be a String"}
	var filename: String = filename_value
	var manifest_hash: String = hash_value
	if not _is_generated_thumbnail_basename(filename):
		return {"ok": false, "error": "unsafe or unsupported thumbnail_file basename"}
	if manifest_hash.length() != 64:
		return {"ok": false, "error": "thumbnail_sha256 must contain exactly 64 hexadecimal characters"}
	for index in range(manifest_hash.length()):
		var codepoint := manifest_hash.unicode_at(index)
		var is_digit := codepoint >= 48 and codepoint <= 57
		var is_lower_hex := codepoint >= 97 and codepoint <= 102
		var is_upper_hex := codepoint >= 65 and codepoint <= 70
		if not (is_digit or is_lower_hex or is_upper_hex):
			return {"ok": false, "error": "thumbnail_sha256 contains a non-hexadecimal character"}
	return {"ok": true, "file": filename, "sha256": manifest_hash}


func _is_generated_thumbnail_basename(filename: String) -> bool:
	# Match _new_thumbnail_filename("Save003.dat"): <save-name>.<ticks_usec>_<randi>.png.
	# Time.get_ticks_usec() is decimal; randi() is a signed decimal integer.
	var prefix := "Save003.dat."
	var suffix := ".png"
	if filename.length() <= prefix.length() + suffix.length():
		return false
	if filename.substr(0, prefix.length()) != prefix:
		return false
	if filename.substr(filename.length() - suffix.length()) != suffix:
		return false
	var generated_parts := filename.substr(prefix.length(), filename.length() - prefix.length() - suffix.length())
	var separator := generated_parts.find("_")
	if separator <= 0 or separator == generated_parts.length() - 1:
		return false
	var ticks := generated_parts.substr(0, separator)
	var random_value := generated_parts.substr(separator + 1)
	if random_value.begins_with("-"):
		random_value = random_value.substr(1)
	if random_value.is_empty():
		return false
	for index in range(ticks.length()):
		var codepoint := ticks.unicode_at(index)
		if codepoint < 48 or codepoint > 57:
			return false
	for index in range(random_value.length()):
		var codepoint := random_value.unicode_at(index)
		if codepoint < 48 or codepoint > 57:
			return false
	return true


func _thumbnail_matches_expected(actual: Dictionary, expected: Dictionary) -> bool:
	return (
		bool(actual.get("ok", false))
		and str(actual.get("file", "")) == str(expected.get("thumbnail_file", ""))
		and str(actual.get("sha256", "")).to_lower() == str(expected.get("thumbnail_sha256", "")).to_lower()
		and int(actual.get("byte_size", 0)) == int(expected.get("thumbnail_byte_size", -1))
		and int(actual.get("width", 0)) == int(expected.get("thumbnail_width", -1))
		and int(actual.get("height", 0)) == int(expected.get("thumbnail_height", -1))
	)


func _wait_for_distinct_story_waits(player: Node, max_frames: int) -> bool:
	var saw_first_wait := false
	var observed_clear_after_advance := false
	var saw_second_wait := false
	for frame in range(max_frames):
		await process_frame
		if not saw_first_wait:
			if player.host.is_waiting_input:
				saw_first_wait = true
				player._advance_line()
				if player.host.is_waiting_input:
					return false
				observed_clear_after_advance = true
			continue
		if not observed_clear_after_advance:
			return false
		if player.host.is_waiting_input:
			saw_second_wait = true
			break
	return saw_first_wait and observed_clear_after_advance and saw_second_wait


func _start_player(start_in_title: bool) -> Node:
	var scene = load("res://scenes/adv_player.tscn")
	if scene == null:
		printerr("FAIL Could not load AdvPlayer scene")
		return null
	var player: Node = scene.instantiate()
	_owned_player = player
	player.game_dir = _game_dir
	player.start_in_title = start_in_title
	player.start_scenario = STORY_SCENARIO
	player.save_dir_override = _save_dir
	root.add_child(player)
	for frame in range(600):
		if player.is_initialized and player.host != null and player.vm != null:
			break
		await process_frame
	return player


func _active_window(player: Variant) -> Host.HostWindow:
	if player == null or player.vm == null or player.vm.data_vars.size() <= 4:
		return null
	var value: Variant = player.vm.data_vars[4].get("value", null)
	return value as Host.HostWindow if value is Host.HostWindow else null


func _native_button(player: Variant, sprite: Host.HostSprite) -> TextureButton:
	if player == null or sprite == null:
		return null
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id(), null)
	return wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper != null else null


func _find_button(sprites: Array, button_id: String) -> Host.HostSprite:
	for sprite in sprites:
		if not sprite is Host.HostSprite:
			continue
		var host_sprite := sprite as Host.HostSprite
		if host_sprite.is_button and host_sprite.btn_id == button_id:
			return host_sprite
		var nested := _find_button(host_sprite.children, button_id)
		if nested != null:
			return nested
	return null


func _find_form_page(sprites: Array, page_id: String) -> Host.HostSprite:
	for sprite in sprites:
		if not sprite is Host.HostSprite:
			continue
		var host_sprite := sprite as Host.HostSprite
		if str(host_sprite.fields.get("form_page_id", "")) == page_id:
			return host_sprite
		var nested := _find_form_page(host_sprite.children, page_id)
		if nested != null:
			return nested
	return null


func _click(control: Control) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = control.get_global_rect().get_center()
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)


func _wait_for_stack(player: Variant, frame_name: String, max_frames: int) -> bool:
	for frame in range(max_frames):
		await process_frame
		if _stack_contains(player.vm.call_stack, frame_name):
			return true
	return false


func _stack_contains(frames: Array, frame_name: String) -> bool:
	for frame in frames:
		if str(frame.name) == frame_name:
			return true
	return false


func _stack(frames: Array) -> String:
	var names: PackedStringArray = []
	for frame in frames:
		names.append(str(frame.name))
	return " > ".join(names)


func _finish(exit_code: int) -> void:
	if is_instance_valid(_owned_player):
		if _owned_player.has_method("_shutdown_runtime_session"):
			_owned_player.call("_shutdown_runtime_session")
		if not bool(_owned_player.get("runtime_shutdown")):
			printerr("FAIL Child runtime did not report completed shutdown")
			exit_code = 1
		_owned_player.free()
		_owned_player = null
		await process_frame
		await create_timer(0.25).timeout
	quit(exit_code)
