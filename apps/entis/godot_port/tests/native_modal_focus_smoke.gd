extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const TestSupport = preload("res://tests/test_support.gd")
const SAVE_LOAD := "LoadSaveWindow::run"
const CONFIG := "ConfigWindow::run"
const DETAILS := "ConfigWindow::voiceDetails"
const HISTORY := "HistoryWindow::run"

var player: Variant
var save_dir := ""
var errors: Array[String] = []
var audit_step := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.max_fps = 90
	var args := OS.get_cmdline_user_args()
	var game := TestSupport.resolve_game_dir(args)
	if game.is_empty():
		printerr("FAIL Pass the original game directory after --")
		quit(2)
		return
	var before := _original_hashes(game)
	if args.has("--story-only"):
		if await _boot(game, false):
			await _story()
		await _teardown()
	else:
		if await _boot(game, true):
			await _title()
			if not args.has("--title-only") and errors.is_empty():
				var start := _find("ID_START")
				if _expect(_activate(start), "Start real Story from the recovered original Title"):
					_audit("title_start_queued", _find("ID_PAGE_MENU", true), start)
					await _story()
		await _teardown()
	_expect(not before.has("") and before == _original_hashes(game), "Original CSX and NOA hashes must not change")
	if not errors.is_empty():
		for error: String in errors:
			printerr("FAIL ", error)
		quit(1)
	else:
		print("PASS original modal input ownership: focused and pointer controls, stale callbacks, recovery, readonly fixtures")
		quit(0)


func _boot(game: String, title: bool) -> bool:
	player = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = game
	player.start_in_title = title
	player.start_scenario = "00_Z000"
	save_dir = TestSupport.configure_player_saves(player, "native_modal_owner")
	root.add_child(player)
	var ready := await _wait(func() -> bool:
		return player.is_initialized and player.vm != null and TestSupport.uses_isolated_saves(player.host, save_dir), 750)
	return _expect(ready, "Actual game must boot with an isolated save directory")


func _title() -> void:
	if not _expect(await _wait(func() -> bool:
		var menu := _find("ID_PAGE_MENU", true)
		return menu != null and _stack("GetCommand") and _is_interactive(_button(menu.find_form_item("ID_START"))) and _is_interactive(_button(menu.find_form_item("ID_CONFIG"))), 3600), "Original Title must reach its visible authored menu"):
		return
	var menu := _find("ID_PAGE_MENU", true)
	var title_start := menu.find_form_item("ID_START")
	var config_entry := menu.find_form_item("ID_CONFIG")
	_audit("title_ready", menu, config_entry)
	if not _expect(_activate(config_entry), "Open native Title Config through its button"):
		return
	var config_page := await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	if config_page == null:
		return
	_probe_background("Title Config → lower Start", title_start)
	# In the original Title context ID_TITLE and ID_END are transparent,
	# not alternate ways to force a Confirm. The live Yes/No path is
	# driven from Story Config below.
	await create_timer(0.4).timeout
	root.propagate_notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	if not _expect(await _wait(func() -> bool: return not _stack(CONFIG) and player.is_title_mode and _is_interactive(_button(_find("ID_START")))), "Original Title menu input must recover after system Back closes Config: " + _describe_state()):
		return
	title_start = _find("ID_START")
	if not _expect(_activate(_find("ID_CONTINUE")), "Open native Title Continue"):
		return
	if await _wait_page(SAVE_LOAD, "ID_PAGE_LOAD") == null:
		return
	_probe_background("Title Load → lower Start", title_start)
	await create_timer(0.4).timeout
	_tap(KEY_ESCAPE)
	var returned := await _wait(func() -> bool: return not _stack(SAVE_LOAD) and _is_interactive(_button(_find("ID_START"))))
	_expect(returned, "Scoped Escape must close the native Title Load and restore its menu: " + _describe_state())


func _story() -> void:
	if not _expect(await _wait(_story_ready, 900), "Original Story must reach the authored quick-menu"):
		return
	_audit("story_ready", null, _find("ID_CONFIG"))
	var story_save := _find("ID_QSAVE")
	var config_entry := _find("ID_CONFIG")
	if not _expect(_activate(config_entry), "Open native Story Config"):
		return
	_audit("story_config_queued", null, config_entry)
	var config_page := await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	if config_page == null:
		return
	_probe_background("Story Config → lower quick save", story_save)
	var checkbox := config_page.find_form_item("ID_CHECK_BGM")
	var slider_source := config_page.find_form_item("ID_VOL_BGM")
	var launcher := config_page.find_form_item("ID_VOICE_DETAILS")
	if not _expect(_activate(launcher), "Open original Voice Details"):
		return
	var details_page := await _wait_page(DETAILS, "ID_PAGE_VOICE_DETAILS")
	if details_page == null:
		return
	_probe_background("Voice Details → lower Story quick save", story_save)
	_probe_background("Voice Details → lower BGM checkbox", checkbox)
	_probe_background_slider(slider_source)
	_audit("voice_parent_blocked", details_page, checkbox, slider_source)
	var first_choice: Host.HostSprite
	for child: Host.HostSprite in details_page.children:
		if child.is_button:
			first_choice = child
			break
	if not _expect(first_choice != null, "Voice Details must have an authored check button"):
		return
	var checked_before := first_choice.is_button_checked()
	_pointer_click(_button(first_choice))
	_expect(first_choice.is_button_checked() != checked_before, "The genuine front voice choice must still actuate by pointer")
	_audit("voice_choice_clicked", details_page, first_choice)
	_tap(KEY_ESCAPE)
	if not _expect(await _wait(func() -> bool: return not _stack(DETAILS) and _stack(CONFIG) and _is_interactive(_button(checkbox))), "Closing Voice Details restores exactly its parent"):
		return
	if not _expect(_slider(slider_source) != null and _slider(slider_source).editable, "Parent slider must be restored after Voice Details closes"):
		return
	_audit("escape_to_config", config_page, checkbox, slider_source)
	# Wait for the original voice-close fade and dispatcher to leave its
	# final drain before issuing a second requested close.
	await create_timer(0.35).timeout
	_tap(KEY_ESCAPE)
	if not _expect(await _wait(_story_ready), "After Config closes original Story input must recover: " + _describe_state()):
		return
	_audit("escape_to_story", null, _find("ID_CONFIG"))
	for i in range(4):
		player._advance_line()
		if not await _wait(_story_ready, 240):
			_expect(false, "Advance real Story to accumulate authored history")
			return
	if not _expect(_activate(_find("ID_HISTORY")), "Open original Story History after actual dialogue"):
		return
	if await _wait_page(HISTORY, "ID_PAGE_HISTORY") == null:
		return
	_expect(await _wait(_has_positioned_history_runs),
		"Original History must retain multiple authored text runs and project every prior run")
	_probe_background("History → lower quick save", _find("ID_QSAVE"))
	_tap(KEY_ESCAPE)
	if not _expect(await _wait(_story_ready), "Closing native History restores original Story input"):
		return
	config_entry = _find("ID_CONFIG")
	if not _expect(_activate(_find("ID_SAVE")), "Open original Story Save"):
		return
	if await _wait_page(SAVE_LOAD, "ID_PAGE_SAVE") == null:
		return
	_probe_background("Story Save → lower Config", config_entry)
	await create_timer(0.4).timeout
	_tap(KEY_ESCAPE)
	var returned := await _wait(_story_ready)
	if not _expect(returned, "Scoped Escape must close native Story Save and restore original quick-menu input: " + _describe_state()):
		return
	# Accept an actual confirmation with the safe original return-to-title
	# action. This exercises Yes without asking the headless app to exit.
	if not _expect(_activate(_find("ID_CONFIG")), "Reopen original Story Config to confirm returning to title"):
		return
	config_page = await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	if config_page == null:
		return
	if not _expect(_activate(config_page.find_form_item("ID_TITLE")), "Story Config ID_TITLE must open the original confirmation"):
		return
	if not _expect(await _wait(func() -> bool: return _stack("Confirm") and _is_interactive(_button(_find("ID_YES")))), "Story return confirmation must expose the genuine Yes"):
		return
	var confirmation := _find("ID_PAGE_CONFIRM", true)
	var dialog_root := _sprite_root(_find("ID_YES"))
	_expect(confirmation != null and confirmation.parent_sprite != null and _sprite_root(_find("ID_NO")) == dialog_root,
		"Original Confirm must have its authored nested page and a shared Yes/No branch")
	_print_owner("Story Confirm", confirmation)
	_probe_background("Story Confirm → lower setting", config_page.find_form_item("ID_DEFAULT"))
	var confirm_yes := _button(_find("ID_YES"))
	if not _expect(_is_interactive(confirm_yes), "Confirm Yes must remain eligible after background probes"):
		return
	_pointer_click(confirm_yes)
	if not _expect(await _wait(func() -> bool: return player.is_title_mode and not _stack("Confirm"), 550),
		"Original Yes must promptly unwind Confirm and start the authored title: " + _describe_state()):
		return
	# The accepted transition can replay the original splash/logo script.
	# Keep the modal timing assertion independent of authored intro length,
	# then apply the same visible menu budget as the cold title fixture.
	_expect(await _wait(func() -> bool: return player.is_title_mode and _is_interactive(_button(_find("ID_START"))), 3600),
		"Reentered title must become interactive after its authored intro: " + _describe_state())


func _has_positioned_history_runs() -> bool:
	for frame in player.vm.call_stack:
		if frame.name != HISTORY or frame.this_obj == null:
			continue
		var message: Variant = frame.this_obj.get_field("msprMessage")
		if not message is Host.HostSprite or message.message_retained_runs.size() < 2:
			return false
		var body_rows: Dictionary = {}
		for run: Dictionary in message.message_retained_runs:
			var origin: Vector2i = run.origin
			if run.style.get("id", "") == "ID_FONT_MESSAGE" and origin.x == 0:
				body_rows[origin.y] = true
		var projected := player.host_sprite_controls.get(message.get_instance_id()) as Control
		var runs := projected.get_node_or_null("NativeTextRuns") if projected != null else null
		return body_rows.has(37) and body_rows.has(165) and runs != null and runs.get_child_count() == message.message_retained_runs.size()
	return false


func _probe_background(label: String, sprite: Host.HostSprite) -> void:
	if not _expect(sprite != null, "%s needs a real retained underlay sprite" % label):
		return
	player.set_process(false)
	player._sync_host_window_canvas()
	var window := _active_window()
	var initial_focus: Host.HostSprite = window.focused_sprite if window != null else null
	var commands: Array = player.host.pending_commands_snapshot()
	var checked := sprite.is_button_checked()
	var advance_ticks: int = player.host.advance_ticks
	var view := _button(sprite)
	if view != null:
		if view.focus_mode != Control.FOCUS_NONE:
			view.grab_focus()
		_expect(not view.has_focus() and not _is_interactive(view), "%s must not be keyboard/pointer interactive" % label)
		_tap(KEY_ENTER)
		_pointer_click(view)
		view.pressed.emit()
	else:
		# Simulate a queued callback retaining its old HostSprite after the
		# producer removed the wrapper; no visibility/position assumption.
		player._on_host_sprite_button_pressed(sprite)
	var final_commands: Array = player.host.pending_commands_snapshot()
	# A deliberately uncovered point on an old control may now legitimately
	# hit the active popup. Only commands produced by the blocked source
	# are a leak; don't require the point to be covered by an inert backdrop.
	var leaked := false
	for event: Dictionary in final_commands:
		if not commands.has(event) and int(event.get("source_sprite_id", -1)) == sprite.get_instance_id():
			leaked = true
	_expect(not leaked and sprite.is_button_checked() == checked and player.host.advance_ticks == advance_ticks,
		"%s leaked a command, persistent choice, or Story advance (%s)" % [label, str(final_commands)])
	if final_commands != commands:
		player.host.flush_window_commands(window.get_instance_id())
	if window != null:
		if initial_focus != null:
			window.focus_sprite(initial_focus)
		else:
			window.set_focus("")
	player.host.advance_ticks = advance_ticks
	player.set_process(true)


func _probe_background_slider(sprite: Host.HostSprite) -> void:
	var view := _slider(sprite)
	if not _expect(view != null, "Voice Details must retain the original lower BGM slider"):
		return
	player.set_process(false)
	var axis := str(sprite.fields.get("scroll_axis", "horz"))
	var key := "scroll_%s_pos" % axis
	var before: Variant = sprite.fields.get(key, null)
	var commands: Array = player.host.pending_commands_snapshot()
	if view.focus_mode != Control.FOCUS_NONE:
		view.grab_focus()
	_expect(not view.editable and not view.has_focus(), "Voice Details → lower slider must be inert even via keyboard focus")
	_tap(KEY_RIGHT)
	_pointer_click(view)
	view.value_changed.emit(view.value + 1)
	_expect(player.host.pending_commands_snapshot() == commands and sprite.fields.get(key, null) == before,
		"Voice Details → lower slider leaked a notification or mutating value")
	if player.host.pending_commands_snapshot() != commands:
		player.host.flush_window_commands(_active_window().get_instance_id())
	sprite.fields[key] = before
	player.set_process(true)


func _wait_page(frame: String, page_id: String) -> Host.HostSprite:
	var visible := await _wait(func() -> bool:
		var page := _find(page_id, true)
		if page == null or page.transparency != 0 or not _stack(frame):
			return false
		var wrapper: Control = player.host_sprite_controls.get(page.get_instance_id(), null)
		return wrapper != null and wrapper.is_visible_in_tree())
	if not _expect(visible, "%s must project its original %s" % [frame, page_id]):
		return null
	var page := _find(page_id, true)
	_print_owner(frame, page)
	_audit("page_open", page)
	return page


# Test-side only: emit stable authored identifiers instead of Godot object IDs.
# These checkpoints are observations of the port, not official-runtime traces.
func _audit(event: String, page: Host.HostSprite = null, button: Host.HostSprite = null, slider_source: Host.HostSprite = null) -> void:
	audit_step += 1
	var window := _active_window()
	var focused: Host.HostSprite = window.focused_sprite if window != null else null
	var frames: Array[String] = []
	for frame in player.vm.native_modal_frames():
		frames.append(frame.name)
	var commands: Array[Dictionary] = []
	for command: Dictionary in player.host.pending_commands_snapshot():
		commands.append({
			"id": command.get("id", ""),
			"notice": command.get("notification", 0),
			"has_source": command.has("source_sprite_id"),
		})
	var slider := _slider(slider_source)
	print("UI_AUDIT ", JSON.stringify({
		"schema": 1,
		"step": audit_step,
		"event": event,
		"mode": "title" if player.is_title_mode else "story",
		"modal_stack": frames,
		"form": page.fields.get("form_page_id", "") if page != null else "",
		"focus": focused.fields.get("form_item_id", focused.btn_id) if focused != null else "",
		"item": button.fields.get("form_item_id", button.btn_id) if button != null else "",
		"item_interactive": _is_interactive(_button(button)) if button != null else null,
		"item_checked": button.is_button_checked() if button != null else null,
		"slider_presented": slider != null,
		"slider_editable": slider.editable if slider != null else null,
		"commands": commands,
	}))


func _print_owner(label: String, owner: Host.HostSprite) -> void:
	var window := _active_window()
	var roots: Array[String] = []
	if window != null:
		for sprite: Host.HostSprite in window.root_sprites:
			roots.append("%s@%d" % [str(sprite.fields.get("form_page_id", "(unmarked)")), sprite.z_order])
	print("MODAL_OWNER ", label, " layout=", roots,
		" page=", owner.fields.get("form_page_id", "(unmarked)") if owner != null else "(none)",
		" depth=", owner.z_order if owner != null else -1, " top_level=", owner != null and owner.parent_sprite == null)


func _wait(predicate: Callable, limit: int = 300) -> bool:
	for pending in limit:
		await create_timer(0.012).timeout
		if predicate.call():
			return true
	return false


func _describe_state() -> String:
	var stack: Array[String] = []
	for frame in player.vm.call_stack:
		stack.append(frame.name)
	return "stack=%s wait=%s title=%s pc=%d" % [str(stack), str(player.host.is_waiting_input), str(player.is_title_mode), player.vm.ip]


func _story_ready() -> bool:
	return _stack("AdvScreen::hitret") and not (_stack(CONFIG) or _stack(DETAILS) or _stack(HISTORY) or _stack(SAVE_LOAD)) and player.host.is_waiting_input and _is_interactive(_button(_find("ID_CONFIG")))


func _stack(name: String) -> bool:
	return player._native_stack_contains(name)


func _find(name: String, page: bool = false) -> Host.HostSprite:
	var window := _active_window()
	return _find_in(window.root_sprites, name, page) if window != null else null


func _find_in(sprites: Array, name: String, page: bool) -> Host.HostSprite:
	for sprite: Host.HostSprite in sprites:
		if (str(sprite.fields.get("form_page_id", "")) == name if page else (sprite.is_button and sprite.btn_id == name)):
			return sprite
		var nested := _find_in(sprite.children, name, page)
		if nested != null:
			return nested
	return null


func _active_window() -> Host.HostWindow:
	if player.vm == null or player.vm.data_vars.size() <= 4:
		return null
	return player.vm.data_vars[4].get("value", null) as Host.HostWindow


func _sprite_root(sprite: Host.HostSprite) -> Host.HostSprite:
	while sprite != null and sprite.parent_sprite != null:
		sprite = sprite.parent_sprite
	return sprite


func _button(sprite: Host.HostSprite) -> TextureButton:
	return _control(sprite, "NativeButton") as TextureButton


func _slider(sprite: Host.HostSprite) -> Slider:
	return _control(sprite, "NativeScroll") as Slider


func _control(sprite: Host.HostSprite, name: String) -> Control:
	if sprite == null:
		return null
	var wrapper := player.host_sprite_controls.get(sprite.get_instance_id(), null) as Control
	return wrapper.get_node_or_null(name) as Control if is_instance_valid(wrapper) else null


func _is_interactive(button: TextureButton) -> bool:
	return button != null and button.is_visible_in_tree() and not button.disabled and button.mouse_filter != Control.MOUSE_FILTER_IGNORE


func _activate(sprite: Host.HostSprite) -> bool:
	var control := _button(sprite)
	if not _is_interactive(control):
		return false
	# Direct signal injection models a keyboard/programmatic activation;
	# a prior projected pointer probe must not supply this caller's cursor.
	player.last_host_input_was_pointer = false
	control.pressed.emit()
	return true


func _pointer_click(control: Control) -> void:
	if control == null:
		return
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = control.get_global_rect().get_center()
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)


func _tap(key: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = pressed
		root.push_input(event)


func _teardown() -> void:
	if player != null:
		player._shutdown_runtime_session()
		player.free()
		player = null
	await process_frame
	if not save_dir.is_empty():
		TestSupport.remove_test_saves(save_dir)
		save_dir = ""


func _original_hashes(game: String) -> Array[String]:
	var hashes: Array[String] = []
	for path: String in ["system/yosuga.csx", "system/frame.noa", "system/title.noa", "data1.noa"]:
		hashes.append(FileAccess.get_sha256(game.path_join(path)))
	return hashes


func _expect(condition: bool, message: String) -> bool:
	if not condition:
		errors.append(message)
	return condition
