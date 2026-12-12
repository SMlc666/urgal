extends "res://tests/native_modal_focus_smoke.gd"

var touch_mode := false

func _run() -> void:
	Engine.max_fps = 100
	touch_mode = OS.get_cmdline_user_args().has("--touch")
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	var before: Array[String] = _original_hashes(game) if not game.is_empty() else []
	var failure := await _exercise(game)
	await _teardown()
	if not game.is_empty() and (before.has("") or before != _original_hashes(game)):
		failure = "game resource hashes changed"
	if not failure.is_empty():
		printerr("FAIL native dialogue reveal: ", failure)
		quit(1)
	else:
		print("PASS native dialogue X hides, first %s restores the same line, next %s advances" % ["touch" if touch_mode else "click", "touch" if touch_mode else "click"])
		quit(0)

func _exercise(game: String) -> String:
	if game.is_empty() or not await _boot(game, false):
		return "game directory or isolated runtime unavailable"
	if not await _wait(func() -> bool:
		var close := _find("ID_CLOSE")
		return (_story_ready() and close != null and close.parent_sprite != null
			and close.parent_sprite.parent_sprite != null and close.parent_sprite.parent_sprite.transparency == 0
			and player.host.message_reveal_revision > 0), 1600):
		return "authored visible dialogue not reached"
	var close := _find("ID_CLOSE")
	var box := close.parent_sprite.parent_sprite
	var button := _button(close)
	if button == null or close.parent_sprite.fields.get("form_page_id") != "ID_PAGE_ADV_CLOSE":
		return "expected authored close button"
	var sc: Variant = player.vm.globals_by_name.get("scObj")
	if sc == null:
		return "scenario cursor unavailable"
	var cursor: Variant = sc.get_field("hitretCount")
	var revision: int = player.host.message_reveal_revision
	if touch_mode:
		_click_world(button.get_global_transform_with_canvas() * (button.size * 0.5))
	else:
		_pointer_click(button)
	if not await _wait(func() -> bool:
		for frame in player.vm.call_stack:
			if frame.name == "TestHitret":
				return box.transparency == 256
		return false, 200):
		return "dialogue was not hidden by native close command"
	var click_point := Vector2(640, 350)
	if touch_mode:
		_touch_world(click_point, true)
		await process_frame
		if sc.get_field("hitretCount") != cursor or box.transparency != 256:
			return "dialogue reacted before touch release"
		_touch_world(click_point, false, true)
		await process_frame
		if sc.get_field("hitretCount") != cursor or box.transparency != 256:
			return "OS-canceled touch restored or advanced the dialogue"
	_click_world(click_point)
	if not await _wait(func() -> bool:
		return box.transparency == 0 and _story_ready(), 200):
		return "first click did not restore the native dialogue"
	if sc.get_field("hitretCount") != cursor or player.host.message_reveal_revision != revision or player.host.advance_ticks != 0:
		return "restoring dialogue also advanced or restarted its text"
	_click_world(click_point)
	if not await _wait(func() -> bool:
		return sc.get_field("hitretCount") != cursor and _story_ready(), 200):
		return "subsequent click did not advance the story"
	return ""

func _click_world(point: Vector2) -> void:
	if touch_mode:
		for down in [true, false]:
			_touch_world(point, down)
		return
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _touch_world(point: Vector2, down: bool, canceled := false) -> void:
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.position = point
	touch.pressed = down
	touch.canceled = canceled
	Input.parse_input_event(touch)
	Input.flush_buffered_events()
