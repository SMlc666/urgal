extends "res://tests/native_modal_focus_smoke.gd"
## Compare pointer and painted positions with the actual slot labels produced
## by the original Save/Load script, not with the Godot slider value alone.

func _run() -> void:
	Engine.max_fps = 120
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game.is_empty():
		quit(2)
		return
	var before := _original_hashes(game)
	if await _boot(game, false) and _expect(await _wait(_story_ready, 1800), "Story ready"):
		for action: String in ["SAVE", "LOAD"]:
			if not _expect(_activate(_find("ID_" + action)), "Open " + action):
				break
			var page := await _wait_page(SAVE_LOAD, "ID_PAGE_" + action)
			if page == null:
				break
			await create_timer(0.6).timeout
			await _inspect_scroll(page)
			_tap(KEY_ESCAPE)
			if not _expect(await _wait(_story_ready, 800), "Return to Story"):
				break
	await _teardown()
	_expect(not before.has("") and before == _original_hashes(game), "Original resource hashes unchanged")
	for error: String in errors:
		printerr("FAIL ", error)
	if errors.is_empty():
		print("PASS authored Save/Load scrollbar initial, top, bottom, middle and return")
	quit(0 if errors.is_empty() else 1)


func _inspect_scroll(page: Host.HostSprite) -> void:
	var bar: Host.HostSprite
	for child in page.children:
		if child is Host.HostSprite and child.fields.get("scroll_axis") == "vert":
			bar = child
			break
	var slider := _slider(bar)
	var art := _control(bar, "NativeScrollArt")
	if not _expect(slider != null and art != null and slider.editable, "Active authored vertical scrollbar"):
		return
	for edge: String in ["initial", "top", "bottom", "middle", "top"]:
		if edge != "initial":
			var y := 2.0 if edge == "top" else (slider.size.y - 2.0 if edge == "bottom" else slider.size.y * 0.5)
			var mouse := slider.get_global_transform() * Vector2(slider.size.x * 0.5, y)
			await _click_and_check_atomic_page(page, art, mouse)
			await create_timer(0.25).timeout
		var card := page.find_form_item("ID_SELECT01")
		var label := card.find_form_item("ID_NUMBER") if card != null else null
		var track: Rect2 = art.get("track_rect")
		var thumb: Rect2 = art.get("knob_rect")
		var pos := int(bar.fields["scroll_vert_pos"])
		var maximum := int(bar.fields["scroll_vert_range"])
		var visual := (thumb.get_center().y - track.position.y) / track.size.y
		var first := label.display_text() if label != null else "missing"
		var suffix := "%s %s: pos=%d/%d visual=%.3f first=%s" % [page.fields["form_page_id"], edge, pos, maximum, visual, first]
		print("SCROLL ", suffix)
		match edge:
			"initial", "top":
				_expect(pos == 0 and visual < 0.05 and first == "０１", "First page at top " + suffix)
			"bottom":
				_expect(maximum > 0 and pos == maximum and visual > 0.95 and first == "５２", "Last page at bottom " + suffix)
			"middle":
				_expect(absi(pos * 2 - maximum) <= 1 and absf(visual - 0.5) < 0.06 and first in ["２５", "２８"],
					"Middle page and thumb agree " + suffix)

func _slot_numbers(page: Host.HostSprite, projected: bool) -> Array[String]:
	var numbers: Array[String] = []
	for index in range(1, 10):
		var slot := page.find_form_item("ID_SELECT%02d" % index)
		var display := slot.find_form_item("ID_NUMBER") if slot != null else null
		if projected:
			var label := _control(display, "NativeText") as RichTextLabel
			numbers.append(label.text if label != null else "")
		else:
			numbers.append(display.display_text() if display != null else "")
	return numbers


func _click_and_check_atomic_page(page: Host.HostSprite, art: Control, mouse: Vector2) -> void:
	var before := _slot_numbers(page, true)
	var previous_thumb: Rect2 = art.get("knob_rect")
	var pause_budget: int = player.steps_per_frame
	player.set_process(false)
	player.steps_per_frame = 650
	var script_split := false
	var committed := false
	for pressed: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = mouse
		ev.global_position = mouse
		ev.pressed = pressed
		root.push_input(ev, true)
	for frame in range(32):
		player.run_runtime_frame(1.0 / 60.0, Time.get_ticks_usec())
		var authored := _slot_numbers(page, false)
		var visual := _slot_numbers(page, true)
		var thumb: Rect2 = art.get("knob_rect")
		if committed:
			_expect(visual == authored, "Published scroll result must stay synchronized")
		elif visual != before:
			_expect(visual == authored and thumb != previous_thumb and _is_consecutive_page(visual),
				"Scrollbar and all nine card numbers must commit together, got %s" % [visual])
			committed = true
		else:
			if authored != before:
				script_split = true
			_expect(thumb == previous_thumb, "The scrollbar cannot get ahead of its presented list")
			if script_split:
				var old_slot := page.find_form_item("ID_SELECT01").find_form_item("ID_SELECT")
				_expect(not player._queue_host_sprite_command(old_slot, Vector2i.ZERO), "Do not click a stale card during an unfinished update")
		if committed and frame >= 12:
			break
		await process_frame
	player.steps_per_frame = pause_budget
	player.set_process(true)
	if committed:
		_expect(script_split, "Exercise a scroll command that spans native VM slices")

func _is_consecutive_page(numbers: Array[String]) -> bool:
	var first := -1
	for index in numbers.size():
		var text: String = numbers[index]
		if text.length() != 2:
			return false
		var value := (text.unicode_at(0) - "０".unicode_at(0)) * 10 + text.unicode_at(1) - "０".unicode_at(0)
		if index == 0:
			first = value
		elif value != first + index:
			return false
	return first >= 1
