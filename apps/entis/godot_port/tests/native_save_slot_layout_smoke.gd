extends "res://tests/native_modal_focus_smoke.gd"
## Real Story Save/Load forms, their persisted card presentation, and Quick Load gate.

const VM = preload("res://scripts/csx_vm.gd")
const SLOT_ID := "ID_SELECT02"
const SLOT_ORIGIN := Vector2i(224, 29)

func _run() -> void:
	Engine.max_fps = 100
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	var hashes: Array[String] = _original_hashes(game) if not game.is_empty() else []
	var failure := await _exercise(game)
	await _teardown()
	if not game.is_empty() and (hashes.has("") or hashes != _original_hashes(game)):
		failure = "original resource hashes changed"
	if not failure.is_empty():
		printerr("FAIL native save slot layout: ", failure)
		quit(1)
	else:
		print("PASS authored Save/Load slot origin, persisted metadata and thumbnail, Quick Load gate")
		quit(0)

func _exercise(game: String) -> String:
	if game.is_empty() or not await _boot(game, false) or not await _wait(_story_ready, 1200):
		return "isolated Story did not launch"
	if not _activate(_find("ID_SAVE")):
		return "authored Save command unavailable"
	var page := await _wait_page(SAVE_LOAD, "ID_PAGE_SAVE")
	var slot := page.find_form_item(SLOT_ID) if page != null else null
	if slot == null or slot.position != SLOT_ORIGIN or _projected_origin(slot) != Vector2(SLOT_ORIGIN):
		return "Save card did not use its authored form object position"
	var hover_error := await _verify_card_hover(slot)
	if not hover_error.is_empty():
		return "Save " + hover_error
	var save_button := slot.find_form_item("ID_SELECT")
	if not _activate(save_button):
		return "authored slot not interactive"
	if save_button.is_button_checked() or save_button.btn_state == "pushed":
		return "saving a slot must not leave its momentary card selected"
	var save_path: String = player.host.get_save_path("Save001.dat")
	if not await _wait(func() -> bool: return FileAccess.file_exists(save_path), 450):
		return "click did not persist the slot in the isolated directory"
	var initial_digest := FileAccess.get_sha256(save_path)
	await create_timer(0.8).timeout
	if _stack(SAVE_LOAD):
		_tap(KEY_ESCAPE)
	if initial_digest.is_empty() or not await _wait(_story_ready, 450):
		return "save did not complete or return to Story: " + _describe_state()

	if not _activate(_find("ID_LOAD")):
		return "authored Load command unavailable"
	page = await _wait_page(SAVE_LOAD, "ID_PAGE_LOAD")
	slot = page.find_form_item(SLOT_ID) if page != null else null
	if slot == null or slot.position != SLOT_ORIGIN or _projected_origin(slot) != Vector2(SLOT_ORIGIN):
		return "Load card did not use its authored form object position"
	hover_error = await _verify_card_hover(slot)
	if not hover_error.is_empty():
		return "Load " + hover_error
	var load_button := slot.find_form_item("ID_SELECT")
	if load_button.is_button_checked() or load_button.btn_state == "pushed":
		return "a saved slot must not retain a selected card background"
	var badge := slot.find_form_item("ID_NEW")
	var number := slot.find_form_item("ID_NUMBER")
	var date := slot.find_form_item("ID_DATE")
	var comment := slot.find_form_item("ID_COMMENT")
	var thumb := _authored_thumbnail()
	if badge == null or number == null or date == null or comment == null or thumb == null:
		return "missing authored slot presentation"
	var thumbnail_relative := thumb.position - slot.position
	if (not thumb.is_visible or thumb.size != Vector2i(120, 90)
		or thumbnail_relative != Vector2i(95, 5)
		or _projected_origin(thumb) - _projected_origin(slot) != Vector2(thumbnail_relative)):
		return "persisted thumbnail did not land at the authored top-right position"
	var thumb_rect := Rect2i(thumbnail_relative, thumb.size)
	if (badge.transparency != 0 or not badge.is_visible
		or thumb_rect.intersects(Rect2i(badge.position, badge.size))
		or thumb_rect.intersects(Rect2i(number.position, number.size))):
		return "thumbnail occludes the latest badge or slot number"
	for field in [number, date, comment]:
		var sprite := field as Host.HostSprite
		var label := _control(sprite, "NativeText") as RichTextLabel
		if label == null or not label.is_visible_in_tree() or label.text.is_empty() or label.text != sprite.display_text():
			return "slot label was not projected from its authored CSX text"
	if FileAccess.get_sha256(save_path) != initial_digest:
		return "viewing persisted slot changed the save"
	var quick := page.find_form_item("ID_QSAVE")
	if quick == null or quick.transparency != 256 or _is_interactive(_button(quick)):
		return "Quick Load must remain authored but hidden without a quick save"

	# A form can be painted before its opening activation / flush has finished.
	await create_timer(0.4).timeout
	_tap(KEY_ESCAPE)
	if not await _wait(_story_ready, 450):
		return "Load did not return to Story: " + _describe_state()
	if not _activate(_find("ID_QSAVE")):
		return "authored Quick Save command unavailable in Story"
	var quick_path: String = player.host.get_save_path("QSave.dat")
	if not await _wait(func() -> bool: return FileAccess.file_exists(quick_path) and _story_ready(), 450):
		return "original Quick Save did not persist"
	if not _activate(_find("ID_LOAD")):
		return "cannot reopen authored Load"
	page = await _wait_page(SAVE_LOAD, "ID_PAGE_LOAD")
	quick = page.find_form_item("ID_QSAVE") if page != null else null
	if quick == null or quick.transparency != 0 or not _is_interactive(_button(quick)):
		return "Quick Load must be visible and interactive once native Quick Save exists"
	return ""

func _authored_thumbnail() -> Host.HostSprite:
	for frame in player.vm.call_stack:
		if frame.name == SAVE_LOAD and frame.this_obj is VM.CsxInstance:
			var thumbnails: Variant = frame.this_obj.get_field("sprThumbBase")
			if thumbnails is Array and thumbnails.size() > 1:
				return thumbnails[1] as Host.HostSprite
	return null

func _projected_origin(sprite: Host.HostSprite) -> Vector2:
	var wrapper := player.host_sprite_controls.get(sprite.get_instance_id()) as Control
	return wrapper.position if wrapper != null else Vector2(-1, -1)


func _verify_card_hover(card: Host.HostSprite) -> String:
	var face := card.find_form_item("ID_SELECT")
	var button := _button(face)
	if not _is_interactive(button):
		return "slot button is not interactive"
	var face_view: Control = player.host_sprite_controls.get(face.get_instance_id())
	for id in ["ID_NUMBER", "ID_DATE", "ID_COMMENT", "ID_NEW"]:
		var child := card.find_form_item(id)
		var layer: Control = player.host_sprite_controls.get(child.get_instance_id()) if child != null else null
		if layer == null or layer.get_parent() != face_view.get_parent() or layer.get_index() <= face_view.get_index():
			return "card foreground (%s) is painted under the button" % id
	var motion := InputEventMouseMotion.new()
	motion.position = button.get_global_rect().position + Vector2(20, 45)
	motion.global_position = motion.position
	root.push_input(motion, true)
	await process_frame
	var chosen := button.texture_hover
	if chosen == null or chosen != face.btn_focus_tex or chosen == face.btn_normal_tex:
		return "pointer hover must select the distinct authored focus artwork"
	if not _is_interactive(button):
		return "pointer hover must retain slot clickability"
	return ""
