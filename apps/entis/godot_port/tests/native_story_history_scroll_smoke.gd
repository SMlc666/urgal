extends "res://tests/native_modal_focus_smoke.gd"
## Use the original HistoryWindow and its scrollbar. Verify the form geometry
## independently of the input round trip through the native script.

func _run() -> void:
	Engine.max_fps = 120
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game.is_empty():
		printerr("FAIL Pass the original game directory after --")
		quit(2)
		return
	var before := _original_hashes(game)
	if await _boot(game, false) and _expect(await _wait(_story_ready, 1900), "Story must reach its original input loop"):
		await _test_history()
	await _teardown()
	_expect(not before.has("") and before == _original_hashes(game), "Source game resources must remain unchanged")
	if errors.is_empty():
		print("PASS native Story History original scroll rail, wheel and thumb drag")
		quit(0)
	else:
		for error: String in errors:
			printerr("FAIL ", error)
		quit(1)


func _test_history() -> void:
	# Collect enough genuine original-script history to exercise a nonzero range.
	for i in range(12):
		player._advance_line()
		await _wait(_story_ready, 200)
		await create_timer(0.12).timeout
	if not _expect(_activate(_find("ID_HISTORY")), "Open the original History panel"):
		return
	var page := await _wait_page(HISTORY, "ID_PAGE_HISTORY")
	if not _expect(page != null, "Original History page must be presented"):
		return
	var bar := page.find_form_item("ID_SCROLL")
	var slider := _slider(bar)
	if not _expect(slider != null, "Original History must have its vertical slider projection"):
		return
	var wrapper := slider.get_parent() as Control
	var art := wrapper.get_node_or_null("NativeScrollArt") as Control
	if not _expect(art != null and art.is_visible_in_tree(), "Original History rail must be painted"):
		return
	var track: Rect2 = art.get("track_rect")
	var col := art.get("column_texture") as Texture2D
	_expect(bar.size == Vector2i(18, 504) and wrapper.size == Vector2(18, 504),
		"Vertical width-only form must resolve to a 18×504 scrollbar, got %s" % [bar.size])
	_expect(col != null and col.get_size() == Vector2(18, 488) and track.size == Vector2(18, 488),
		"Paint the complete authored 18×488 History rail")
	var in_page := Rect2(wrapper.position + track.position, track.size)
	if not _expect(Rect2(Vector2.ZERO, Vector2(page.size)).encloses(in_page),
		"The authored History rail must lie wholly inside the original History page, got %s" % [in_page]):
		return
	_expect(Rect2(slider.position, slider.size) == track, "The full visible rail must receive pointer input")
	if not _expect(await _wait(func() -> bool: return slider.editable and slider.max_value > 1 and slider.value == slider.min_value and int(bar.fields["scroll_vert_pos"]) == int(slider.max_value)),
		"Original History must start at its latest entry and support scrolling"):
		return
	await create_timer(0.8).timeout
	var latest := _current_rows()
	if not _expect(not latest.is_empty(), "The original script must have rendered genuine History text runs"):
		return
	var middle := slider.get_global_transform() * (slider.size * 0.5)
	_button_at(middle, MOUSE_BUTTON_WHEEL_UP, true)
	if not _expect(await _wait(func() -> bool:
		return int(bar.fields["scroll_vert_pos"]) == int(slider.max_value) - 1 and _current_rows() != latest),
		"Wheel over visible rail must change Host position and redraw authored History"):
		return
	var previous := _current_rows()
	var start := wrapper.get_global_transform() * (art.get("knob_rect") as Rect2).get_center()
	var end := slider.get_global_transform() * Vector2(slider.size.x * 0.5, 3.0)
	_motion_at(start)
	_button_at(start, MOUSE_BUTTON_LEFT, true)
	_motion_at(end, MOUSE_BUTTON_MASK_LEFT)
	_button_at(end, MOUSE_BUTTON_LEFT, false)
	_expect(await _wait(func() -> bool:
		return int(bar.fields["scroll_vert_pos"]) == 0 and _current_rows() != previous),
		"Dragging the authored thumb to the top of the rail must reach oldest rendered History")
	# Open through each actual shortcut, as well as the authored form button.
	for shortcut: String in ["wheel", "authored_h"]:
		_tap(KEY_ESCAPE)
		if not _expect(await _wait(_story_ready), "Closing native History must return to Story"):
			return
		if shortcut == "wheel":
			var outside := Vector2(10, 10)
			_motion_at(outside)
			_button_at(outside, MOUSE_BUTTON_WHEEL_UP, true)
		else:
			_tap(KEY_H)
		if not _expect(await _wait_page(HISTORY, "ID_PAGE_HISTORY") != null,
			"Story %s must open authored History with no Godot replacement" % shortcut):
			return
		_expect(player.find_child("BacklogPanel", true, false) == null, "Native route must not construct a rebuilt History panel")
		await create_timer(0.8).timeout


func _button_at(at: Vector2, button: MouseButton, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = button
	event.pressed = down
	root.push_input(event, true)


func _motion_at(at: Vector2, buttons: MouseButtonMask = 0) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.button_mask = buttons
	root.push_input(event, true)


func _current_rows() -> Array:
	for frame in player.vm.call_stack:
		if frame.name == HISTORY and frame.this_obj != null:
			var message: Host.HostSprite = frame.this_obj.get_field("msprMessage") as Host.HostSprite
			if message != null:
				var rows: Array = []
				for run: Dictionary in message.message_retained_runs:
					rows.append([str(run.content), run.origin])
				return rows
	return []
