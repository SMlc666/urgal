extends SceneTree

## Synthetic Cotopha container, not an injected vm.image. Exercise the actual
## launcher, file loader, prologues, main entry, cooperative wait and teardown.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const CSX_VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const ENTIS_COMPARE := preload("res://tools/runtime_compare/drivers/entis_config.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


static func _u32(value: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(4)
	data.encode_u32(0, value)
	return data


static func _name(value: String) -> PackedByteArray:
	return _u32(value.length()) + value.to_utf16_buffer()


static func _section(key: String, contents: PackedByteArray) -> PackedByteArray:
	var tag := key.to_ascii_buffer()
	tag.resize(8)
	return tag + _u32(contents.size()) + _u32(0) + contents


static func _write_fixture(path: String, finish := false) -> void:
	var enter := PackedByteArray([4]) + _name("main") + _u32(0)
	var push := PackedByteArray([2, 0, 4])
	var sleep := PackedByteArray([8, 5]) + _u32(1) + _name("Sleep")
	var code := enter + push + _u32(73) + push + _u32(60000) + sleep + PackedByteArray([9, 1])
	if finish:
		code = enter + push + _u32(73) + PackedByteArray([9, 1])
	# A two-op prologue must not be counted as entry execution.
	var functions := _u32(1) + _u32(code.size()) + _u32(0) + _u32(1) + _u32(0) + _name("main")
	code.append_array(push + _u32(7) + PackedByteArray([9, 0]))
	var body := _section("image", code) + _section("function", functions)
	var header := "456e7469731a0000".hex_decode() + _u32(0xffffffff) + _u32(0)
	header.append_array("Cotopha Image file".to_ascii_buffer())
	header.resize(56)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(header + _u32(body.size()) + _u32(0) + body)
	file.close()


# Host-side fixture, not additional CSX bytecode. Use the live player's own
# VM factories, projection and command queue; do not replace its host or VM.
func _exercise_choice(player: Variant, filename: String) -> bool:
	var vm: Variant = player.vm
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	var sprite: Variant = vm.create_object("Sprite")
	sprite.create_sprite(0x04000001, 64, 64)
	sprite.position = Vector2i(16, 16)
	sprite.is_visible = true
	sprite.is_button = true
	sprite.btn_id = "SYNTHETIC_RIGHT"
	sprite.image.fill(Color.CORNFLOWER_BLUE)
	sprite.btn_normal_img = sprite.image
	sprite.btn_normal_tex = ImageTexture.create_from_image(sprite.image)
	sprite.texture = sprite.btn_normal_tex
	window.add_sprite(1, sprite)
	var cmd: Variant = vm.create_object("Command")
	_check(vm._dispatch_window_method(window, "GetCommand", [cmd, 0]) == 0, "New window must have no input")
	player._sync_host_window_canvas()
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	var button := wrapper.get_node_or_null("NativeButton") as TextureButton if wrapper else null
	if button == null or not player.is_ancestor_of(button):
		_check(false, "Player did not own the projected button")
		return false
	var bitmap: Variant = window.readback_bitmap().image
	_check(bitmap != null and bitmap.get_pixel(32, 32).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32() \
		and bitmap.get_pixel(0, 0).a == 0 and button.texture_normal == sprite.texture, "Wrong native window image")
	_check(button.is_visible_in_tree() and not button.disabled, "Projected choice must be interactive")
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = button.get_global_rect().get_center()
		root.push_input(event, true)
	_check(player.host.pending_command_count() == 1, "Click must generate one command")
	_check(vm._dispatch_window_method(window, "GetCommand", [cmd, 0]) == 1 \
		and cmd.get_field("strID") == sprite.btn_id and player.host.pending_command_count() == 0, "Wrong selection")
	return player.host.save_object_file(filename, cmd, {"ok": true, "has_image": false})


func _exercise_continue_load_classifier(player: Variant) -> void:
	var title := CSX_VM.StackFrame.new("Title", 0x25196)
	var poll := CSX_VM.StackFrame.new("GetCommand", 0x33cba)
	var operation := CSX_VM.CsxInstance.new("LoadSaveWindow")
	operation.set_field("fLoad", -1)
	var modal := CSX_VM.StackFrame.new("LoadSaveWindow::run", 0x27233, operation)
	_check(player._is_continue_load_poll([title, modal, poll]), "Continue Load poll must qualify")
	operation.set_field("fLoad", 0)
	_check(not player._is_continue_load_poll([title, modal, poll]), "Save mode is not Continue Load")
	operation.set_field("fLoad", -1)
	modal.return_ip = 0x1a0b4
	var story := CSX_VM.StackFrame.new("AdvScreen::callLoadSave", 0x15d00)
	_check(not player._is_continue_load_poll([title, story, modal, poll]),
		"Story Save/Load cannot reuse Title provenance")
	modal.return_ip = 0x27233
	poll.return_ip = 0x37622
	_check(not player._is_continue_load_poll([title, modal, poll]), "A different poll cannot qualify")


func _exercise_new_game_trace(player: Variant, path: String) -> void:
	var vm: Variant = player.vm
	var saved_frames: Array = vm.call_stack.duplicate()
	var saved_trace: Variant = player._runtime_trace
	var saved_title: bool = player._runtime_trace_title
	var saved_story: bool = player._runtime_trace_story
	var trace := UrgalRuntimeTrace.new()
	trace._file = FileAccess.open(path, FileAccess.WRITE)
	_check(trace._file != null, "Could not open synthetic Entis trace")
	player._runtime_trace = trace
	player._runtime_trace_title = false
	player._runtime_trace_story = false
	var fresh := CSX_VM.StackFrame.new("ScenarioLoop", 0x251eb)
	fresh.add_local("func", "00_Z000")
	vm.call_stack.assign([fresh])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "New game before title is not a route")
	player._runtime_trace_title = true
	var continued := CSX_VM.StackFrame.new("ScenarioLoop", 0x2525f)
	continued.add_local("func", "00_Z000")
	vm.call_stack.assign([continued])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "Continue to the exact same scene is not New Game")
	fresh.set_local("func", "00_Z005")
	vm.call_stack.assign([fresh])
	player._note_runtime_trace_story()
	_check(not player._runtime_trace_story, "The right call site alone is not the authored first scenario")
	fresh.set_local("func", "00_Z000")
	player._note_runtime_trace_story()
	player._note_runtime_trace_story()
	trace.finish()
	var records := FileAccess.get_file_as_string(path).split("\n", false)
	_check(player._runtime_trace_story and records.size() == 2,
		"Only one committed New Game entry and one terminal record are allowed")
	if records.size() == 2:
		var entry = JSON.parse_string(records[0])
		_check(entry is Dictionary and entry.get("event") == "scene.entered"
			and entry.get("fields") == {"scene": "00_Z000"}, "Wrong New Game entry")
	vm.call_stack.assign(saved_frames)
	player._runtime_trace = saved_trace
	player._runtime_trace_title = saved_title
	player._runtime_trace_story = saved_story
	DirAccess.remove_absolute(path)


func _exercise_first_dialogue_trace(player: Variant, path: String) -> void:
	var vm: Variant = player.vm
	var host: Variant = player.host
	var saved_frames: Array = vm.call_stack.duplicate()
	var saved_ip: int = vm.ip
	var saved_sleep: int = vm.cooperative_sleep_deadline_usec
	var saved_yield: bool = vm.cooperative_yield_requested
	var saved_trace: Variant = player._runtime_trace
	var saved_story: bool = player._runtime_trace_story
	var trace := UrgalRuntimeTrace.new()
	trace._file = FileAccess.open(path, FileAccess.WRITE)
	player._runtime_trace = trace
	player._runtime_trace_story = true
	player.set_process(false)

	var scenario := CSX_VM.StackFrame.new("ScenarioLoop", 0x251eb)
	scenario.add_local("func", "00_Z000")
	var script_frame := CSX_VM.StackFrame.new("sc00_Z000", 0x91ff)
	var hit := CSX_VM.StackFrame.new("Hitret", 0xbb55aa)
	var screen := CSX_VM.CsxInstance.new("AdvScreen")
	var message := CSX_VM.CsxInstance.new("MessageFrame")
	var sprite: Variant = vm.create_object("MessageSprite")
	_check(sprite.create_message(120, 28) == 1, "Fixture message sprite must be initialized")
	var saved_vars: Array = vm.data_vars.duplicate()
	var window: Variant = vm.create_object("Window")
	vm.data_vars.resize(5)
	vm.data_vars[4] = {"name": "window", "value": window}
	sprite.is_visible = true
	window.add_sprite(1, sprite)
	sprite.output_message("ABC")
	screen.set_field("msgFrame", message)
	message.set_field("msprMess", sprite)
	message.set_field("isShowBlinkHit", 0)
	var advance := CSX_VM.StackFrame.new("AdvScreen::hitret", 0x28345, screen)
	vm.call_stack.assign([scenario, script_frame, hit, advance])
	vm.cooperative_sleep_deadline_usec = 0
	vm.cooperative_yield_requested = false
	host.is_waiting_input = true
	sprite.message_pending = true
	host.active_messages[sprite.get_instance_id()] = weakref(sprite)

	vm.ip = 0x14c54
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "Broad tracing must not opt into the first dialogue profile")
	trace._events = PackedStringArray(["dialogue.ready"])
	vm.ip = 0x14c7f
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "A call to GetCommand is not the parked VM boundary")
	vm.ip = 0x14c54
	hit.return_ip = 0xbb55ab
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_owner.is_empty(), "Wrong authored Hitret cannot arm the profile")
	hit.return_ip = 0xbb55aa
	player._note_runtime_trace_dialogue()
	_check(not player._dialogue_owner.is_empty() and not player._runtime_trace_dialogue,
		"Same PC and wait flag while revelation pending must only arm the profile")

	sprite.message_pending = false
	host.active_messages.clear()
	message.set_field("isShowBlinkHit", -1)
	vm._story_idle_poll_frame = weakref(advance)
	vm._story_idle_reveal_revision = host.message_reveal_revision
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "An old prompt without a new completed reveal cannot settle")
	host.message_reveal_revision += 1
	vm._story_idle_reveal_revision = host.message_reveal_revision
	host.advance_requested = true
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_retired and not player._runtime_trace_dialogue,
		"Later input invalidates the passive first-wait witness")

	# A fresh observation profile receives the same genuine two phases.
	player._dialogue_owner.clear()
	player._dialogue_retired = false
	message.set_field("isShowBlinkHit", 0)
	sprite.message_pending = true
	host.advance_requested = false
	host.active_messages[sprite.get_instance_id()] = weakref(sprite)
	player._note_runtime_trace_dialogue()
	sprite.message_pending = false
	host.active_messages.clear()
	host.message_reveal_revision += 1
	vm._story_idle_reveal_revision = host.message_reveal_revision
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "Completed reveal without the authored prompt is not ready")
	message.set_field("isShowBlinkHit", -1)
	vm.cooperative_yield_requested = true
	player._note_runtime_trace_dialogue()
	_check(player._dialogue_settled_at < 0, "A cooperative/time wait is not a parked manual wait")
	vm.cooperative_yield_requested = false
	player._note_runtime_trace_dialogue()
	player._note_runtime_trace_dialogue()
	_check(not player._runtime_trace_dialogue, "Two samples in one frame do not show parked VM")
	await process_frame
	player._note_runtime_trace_dialogue()
	player._note_runtime_trace_dialogue()
	trace.finish()
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	_check(player._runtime_trace_dialogue and lines.size() == 2, "One logical event and one end record required")
	if lines.size() == 2:
		var event = JSON.parse_string(lines[0])
		_check(event is Dictionary and event.get("event") == "dialogue.ready" \
			and event.get("fields") == {"scene": "00_Z000", "wait": "first_user_advance"}, "Wrong receipt")
	_check(ENTIS_COMPARE.first_page_cpu(player) == "ink_present", "Owned body must yield real CPU glyph ink")
	sprite.message_style = {"text": {"transparency": "256"}}
	_check(player._runtime_trace_dialogue and ENTIS_COMPARE.first_page_cpu(player) == "no_ink",
		"Suppressing ink must not erase the independent logical receipt")
	window.detach_sprite(sprite)
	_check(ENTIS_COMPARE.first_page_cpu(player) == "unverified", "Detached glyph receiver is not evidence")
	vm.data_vars.assign(saved_vars)
	vm.call_stack.assign(saved_frames)
	vm.ip = saved_ip
	vm.cooperative_sleep_deadline_usec = saved_sleep
	vm.cooperative_yield_requested = saved_yield
	vm._story_idle_poll_frame = null
	vm._story_idle_reveal_revision = -1
	host.is_waiting_input = false
	host.message_reveal_revision = 0
	player._runtime_trace = saved_trace
	player._runtime_trace_story = saved_story
	player.set_process(true)
	DirAccess.remove_absolute(path)


func _run() -> void:
	var game := OS.get_cache_dir().path_join("entis-frame-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var system := game.path_join("system")
	if DirAccess.make_dir_recursive_absolute(system) != OK:
		quit(1)
		return
	var path := system.path_join("yosuga.csx")
	_write_fixture(path)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(launcher)
	await process_frame
	var choose := launcher.get_node_or_null("VBox/ChooseFolder") as Button
	if choose == null or not choose.is_visible_in_tree() or choose.disabled:
		push_error("No interactive launch path without --game-dir")
		quit(1)
		return
	for pressed in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = choose.get_global_rect().get_center()
		root.push_input(click, true)
	var dialog := launcher.get_node_or_null("GameFolder") as FileDialog
	if dialog == null or not dialog.visible or dialog.file_mode != FileDialog.FILE_MODE_OPEN_DIR \
			or dialog.access != FileDialog.ACCESS_FILESYSTEM:
		push_error("Desktop chooser must allow directory selection")
		quit(1)
		return
	dialog.get_cancel_button().pressed.emit()
	await process_frame
	_check(not dialog.visible and launcher.active_engine == null, "Cancel must leave the launcher idle")
	choose.pressed.emit()
	var empty := game.path_join("empty")
	DirAccess.make_dir_absolute(empty)
	dialog.current_dir = empty
	dialog.get_ok_button().pressed.emit()
	_check(not dialog.visible and launcher.active_engine == null and choose.is_visible_in_tree() \
		and launcher.status_label.text.contains("No matching engine"), "Invalid directory must allow retry")
	# A user can select the system directory containing the entry script.
	# Loading main alone is insufficient if sibling assets are then invisible.
	var loose_path := game.path_join("fixture.txt")
	var loose := FileAccess.open(loose_path, FileAccess.WRITE)
	loose.store_string("sibling")
	loose.close()
	choose.pressed.emit()
	dialog.current_dir = system
	dialog.get_ok_button().pressed.emit()
	_check(not dialog.visible and launcher.active_player != null and not choose.is_visible_in_tree(),
		"Selected system folder failed to launch")
	if launcher.active_player != null:
		var selected: Variant = launcher.active_player
		_check(selected.csx_script_path == path and selected.host.find_loose_game_resource("fixture.txt") == loose_path,
			"Hosted CSX lost sibling resources after selecting the system folder")
		_check(launcher.vfs.read_bytes("fixture.txt").get_string_from_utf8() == "sibling" and launcher.vfs.exists("system/yosuga.csx"),
			"Launcher VFS must share the selected game's root")
		launcher.stop_game()
		var expected_install := UrgalSaveSandbox.installation_id("entis_gls", "entis_gls_title", game)
		_check(launcher.save_sandbox.game_id == expected_install
			and UrgalSaveSandbox.installation_id("entis_gls", "entis_gls_title", game.path_join("other")) != expected_install,
			"Selecting system/ must share the real installation, but other roots must not")
	DirAccess.remove_absolute(loose_path)
	var result := launcher.boot_game_dir(game)
	if not result.get("ok", false) or result.get("engine_id") != "entis_gls":
		push_error("Entis launch failed: %s" % result)
		quit(1)
		return
	var engine := launcher.active_engine as UrgalEntisGlsEngine
	var player: Variant = engine.get_player()
	if player == null:
		push_error("Detection is not execution: no hosted player")
		quit(1)
		return
	_check(launcher.active_player == player and player.get_parent() == launcher, "Launcher must host exactly one player")
	_check(engine.attach_player(launcher) == ERR_ALREADY_IN_USE, "Reject a second VM")
	var initial := engine.get_runtime_status()
	_check(player.vm != null and player.vm.executed_instructions == 2, "Expected two real prologue operations")
	if FileAccess.file_exists("res://engines/entis_gls/generated/tools/yzk_codec.gdextension"):
		_check(initial.has_yzk_codec and ClassDB.class_has_method("YzkCodec", "decode_eri"), "Missing real Entis codec")
	_check(initial.player_attached and not initial.running and initial.vm_executed == 0, "Attachment alone cannot count as execution")
	for i in 5:
		await process_frame
		if engine.get_runtime_status().running:
			break
	var status := engine.get_runtime_status()
	_check(status.running and status.vm_executed == 4, "The scheduler must enter main and reach Sleep: %s" % status)
	if player.vm != null:
		_check(player.host == player.vm.host and player.csx_script_path == path, "Wrong VM host or file")
		_check(player.vm.ip == 51 and player.vm.eval_stack == [73, 0] and player.vm.cooperative_yield_requested, "Missing authored wait")
		_check(player.host.save_dir == launcher.save_sandbox.get_game_dir(), "Save directory must be isolated")
		await process_frame
		_check(player.vm.executed_instructions == 6 and player.vm.ip == 51, "Sleeping VM must not advance")
	var filename := game.get_file() + ".json"
	var save_path := ProjectSettings.globalize_path(str(player.host.get_save_path(filename)))
	if FileAccess.file_exists(save_path) or FileAccess.file_exists(save_path + ".bak"):
		push_error("Refusing to overwrite an existing save")
		quit(1)
		return
	_exercise_continue_load_classifier(player)
	_exercise_new_game_trace(player, game.path_join("new_game_trace.jsonl"))
	await _exercise_first_dialogue_trace(player, game.path_join("first_dialogue_trace.jsonl"))
	var saved := _exercise_choice(player, filename)
	_check(player.vm.ip == 51 and player.vm.executed_instructions == 6, "Host input must not double-step the VM")
	_check(saved, "Failed to save selected command")
	var bad := FileAccess.open(path, FileAccess.WRITE)
	bad.store_string("not a Cotopha file")
	bad.close()
	var rejected := launcher.boot_game_dir(game)
	_check(not rejected.ok and launcher.active_player == player, "Bad CSX must not replace a running game")
	DirAccess.remove_absolute(path)
	var missing := launcher.boot_game_dir(game)
	_check(not missing.ok and launcher.active_player == player, "Failed replacement must retain the current player")
	launcher.stop_game()
	_check(not engine.is_booted and engine.get_player() == null and player.runtime_shutdown, "Detached VM must terminate")
	if saved:
		_write_fixture(path)
		var next := launcher.boot_game_dir(game)
		_check(next.ok and launcher.active_player != player, "Relaunch requires a fresh session")
		if next.ok:
			var fresh: Variant = launcher.active_player
			_check(fresh.host.pending_command_count() == 0 and fresh.vm.native_ui_host_window() == null,
				"Previous window or input leaked into the new session")
			var loaded: Variant = fresh.vm.create_object("Command")
			_check(fresh.host.load_object_file(filename, loaded, fresh.vm) and loaded.get_field("strID") == "SYNTHETIC_RIGHT",
				"Fresh player failed to restore choice")
			launcher.stop_game()
		_check(DirAccess.remove_absolute(save_path) == OK, "Synthetic save not cleaned up")
		DirAccess.remove_absolute(path)
	# Normal return from main must retire this player, not quit Urgal.
	_write_fixture(path, true)
	var short_game := launcher.boot_game_dir(game)
	_check(short_game.ok, "Short application failed to start")
	var completed := launcher.active_engine
	for i in 8:
		await process_frame
		if launcher.active_engine == null:
			break
	_check(completed != null and not completed.is_booted and launcher.active_player == null \
		and launcher.active_engine == null and launcher.get_node("VBox").visible, "Return from main must restore chooser")
	_write_fixture(path)
	choose.pressed.emit()
	dialog.current_dir = game
	dialog.get_ok_button().pressed.emit()
	_check(launcher.active_player != null, "Could not launch after main returned")
	await process_frame
	await process_frame
	_check(launcher.active_engine != null and launcher.active_engine.get_runtime_status().running, "New session did not run")
	launcher.stop_game()
	DirAccess.remove_absolute(path)
	launcher.free()
	DirAccess.remove_absolute(empty)
	DirAccess.remove_absolute(system)
	DirAccess.remove_absolute(game)
	if failures == 0:
		print("PASS hosted native window: bitmap, viewport click, command object save/relaunch")
		print("PASS entis_hosted_player: main, 4 instructions, PC 51, Sleep and teardown")
	quit(1 if failures else 0)
