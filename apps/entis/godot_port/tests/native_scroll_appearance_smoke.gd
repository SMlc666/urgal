extends "res://tests/native_modal_focus_smoke.gd"

const ScrollView = preload("res://scripts/native_scroll_view.gd")


func _run() -> void:
	Engine.max_fps = 90
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game.is_empty():
		printerr("FAIL Pass the original game directory after --")
		quit(2)
		return
	var before := _original_hashes(game)
	if await _boot(game, false):
		await _check_config()
	await _teardown()
	_expect(not before.has("") and before == _original_hashes(game), "Original files must not change")
	for error in errors:
		printerr("FAIL ", error)
	if errors.is_empty():
		print("PASS native rail pixels, authored dimensions, active drag, modal dimming and no exit highlight")
	quit(0 if errors.is_empty() else 1)


func _check_config() -> void:
	if not _expect(await _wait(func() -> bool: return _story_ready() and _is_interactive(_button(_find("ID_CONFIG"))), 1800), "Original Story settings ready"):
		return
	if not _expect(_activate(_find("ID_CONFIG")), "Activate original Config"):
		return
	var config := await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	if config == null:
		return
	var source := config.find_form_item("ID_VOL_BGM")
	var slider := _slider(source)
	var art := _control(source, "NativeScrollArt") as ScrollView
	if not _expect(slider != null and art != null, "Native slider requires distinct input and authored paint"):
		return
	_expect(art.get_parent().size == Vector2(218, 13), "An omitted height must not discard authored 218px width")
	_expect(art.track_rect.position == Vector2(8, 0) and art.track_rect.size == Vector2(202, 13)
		and slider.position == art.track_rect.position and slider.size == art.track_rect.size,
		"Rail must use native un-stretched dimensions, with matching input bounds")
	var original_rail := source.fields.get("scroll_normal_column") as Texture2D
	if _expect(original_rail != null and art.column_texture == original_rail, "Use original rail material"):
		var rail := original_rail.get_image()
		_expect(rail.get_pixel(101, 4) == Color.WHITE and rail.get_pixel(101, 8) == Color.WHITE
			and rail.get_pixel(101, 0).a == 0.0,
			"The two unfilled white border rows and transparent padding survive")
	var original_knob := source.fields.get("scroll_normal_bar") as Texture2D
	_expect(slider.get_theme_icon("grabber_disabled").get_image().get_pixel(6, 6).a == 0.0,
		"The Godot theme must not paint a bright disabled grabber")
	var initial_position: int = int(slider.value)
	await create_timer(0.35).timeout
	_pointer_click(slider)
	var origin := _active_window()
	origin.focus_sprite(source)
	player.last_host_input_was_pointer = false
	_expect(await _wait(func() -> bool: return art.visual_state == "focus"),
		"An active keyboard-focused slider can still use authored focus art")
	var next_value: float = clampf(float(initial_position + 13), slider.min_value, slider.max_value)
	slider.value = next_value
	_expect(await _wait(func() -> bool: return int(source.fields.get("scroll_horz_pos", -1)) == int(next_value)),
		"Active slider emits an authored value change")
	var opener := config.find_form_item("ID_VOICE_DETAILS")
	if not _expect(_activate(opener), "Open nested original Voice Details"):
		return
	var details := await _wait_page(DETAILS, "ID_PAGE_VOICE_DETAILS")
	if details == null:
		return
	_expect(art.visual_state == "normal" and art.knob_texture == original_knob and not slider.editable,
		"Obscured parent slider must not swap into the bright Godot disabled texture")
	_probe_background_slider(source)
	_tap(KEY_ESCAPE)
	if not _expect(await _wait(func() -> bool: return not _stack(DETAILS) and _stack(CONFIG) and slider.editable),
		"Escape restores parent without dismissing it"):
		return
	await create_timer(0.4).timeout
	origin.focus_sprite(source)
	player.last_host_input_was_pointer = false
	if not _expect(await _wait(func() -> bool: return art.visual_state == "focus"), "Focus slider before closing Config"):
		return
	var before_cancel_pos := int(source.fields.get("scroll_horz_pos", -1))
	_tap(KEY_ESCAPE)
	slider.value_changed.emit(slider.value + 1)
	_expect(int(source.fields.get("scroll_horz_pos", -1)) == before_cancel_pos,
		"A notification injected in the cancel frame must not change the value")
	var frames := 0
	var saw_visible_retirement := false
	player.set_process(false)
	while _stack(CONFIG) and frames < 700:
		player.run_runtime_frame(1.0 / 90.0, Time.get_ticks_usec())
		frames += 1
		if is_instance_valid(art) and art.is_visible_in_tree():
			saw_visible_retirement = true
			_expect(art.visual_state == "normal" and not slider.editable,
				"While Config recedes the thumb must not relight or keep accepting input")
		await process_frame
	player.set_process(true)
	_expect(saw_visible_retirement and not _stack(CONFIG) and not player.is_title_mode,
		"Capture at least one rendered exit frame before returning to Story")
