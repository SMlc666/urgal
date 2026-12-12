extends "res://tests/native_modal_focus_smoke.gd"


func _run() -> void:
	Engine.max_fps = 90
	var args := OS.get_cmdline_user_args()
	var game := TestSupport.resolve_game_dir(args)
	if game.is_empty():
		printerr("FAIL Pass the original game directory after --")
		quit(2)
		return
	var before := _original_hashes(game)
	var from_title := args.has("--title")
	if await _boot(game, from_title):
		if not from_title or await _from_original_title():
			if _expect(await _wait(_story_ready, 900), "Reach the authored Story quick menu"):
				await _verify_quick_load(args.has("--render-pixels"))
	await _teardown()
	_expect(not before.has("") and before == _original_hashes(game), "The original game files must remain unchanged")
	for error: String in errors:
		printerr("FAIL ", error)
	if errors.is_empty():
		print("PASS authored Q.Load veil, color/layer ownership, pointer No and Yes, read-only fixture")
	quit(0 if errors.is_empty() else 1)


func _from_original_title() -> bool:
	if not _expect(await _wait(func() -> bool:
		return player.is_title_mode and _stack("GetCommand") and _is_interactive(_button(_find("ID_START"))), 3600),
		"The normal --title entry must expose the original Start button"):
		return false
	_pointer_click(_button(_find("ID_START")))
	return _expect(await _wait(func() -> bool: return not player.is_title_mode, 900),
		"Pointer Start must enter native Story from the normal Title entry")


func _verify_quick_load(render_pixels: bool) -> void:
	if not _expect(_activate(_find("ID_QSAVE")), "Create an actual QSave in isolated saves"):
		return
	var qsave_ready := await _wait(func() -> bool:
		return FileAccess.file_exists(save_dir.path_join("QSave.dat")) and _is_interactive(_button(_find("ID_QLOAD"))), 900)
	if not _expect(qsave_ready, "QSave must be written and original Q.Load must be interactive"):
		return
	var scene_before: Image
	if render_pixels:
		await RenderingServer.frame_post_draw
		scene_before = root.get_texture().get_image()
	if not _expect(_activate(_find("ID_QLOAD")), "Open actual Q.Load confirmation"):
		return
	if not await _wait_for_confirm():
		return
	var frame: Variant = player.vm.front_native_modal_frame()
	var veil: Host.HostSprite = frame.get_local("sprBlack")
	var dialog: Host.HostSprite = frame.get_local("sprBase")
	var form: Host.HostSprite = frame.get_local("sprFrame")
	var message: Host.HostSprite = frame.get_local("msprMessage")
	if not _expect(veil != null and dialog != null and form != null and message != null and form == _find("ID_PAGE_CONFIRM", true),
		"Confirm must expose the actual native veil, dialog, form and message"):
		return
	var wrappers: Dictionary = player.host_sprite_controls
	var back: Control = wrappers.get(veil.get_instance_id())
	var front: Control = wrappers.get(dialog.get_instance_id())
	var skin: Control = wrappers.get(form.get_instance_id())
	var text: Control = wrappers.get(message.get_instance_id())
	if not _expect(back != null and front != null and skin != null and text != null, "Each native layer must project"):
		return
	var roots_before: Array = _active_window().root_sprites.duplicate()
	_expect(back.get_parent() == front.get_parent() and veil.z_order == dialog.z_order and back.get_index() < front.get_index(),
		"The same-native-depth veil must paint before Confirm, not over its band and text")
	_expect(back.is_visible_in_tree() and is_equal_approx(back.modulate.a, 0.5) and veil.image.get_pixel(400, 300) == Color.BLACK,
		"Preserve the authored half-opacity black scene mask")
	var form_alpha := form.image.get_pixel(400, 14).a
	_expect(skin.get_parent() == front and text.get_parent() == front and skin.get_index() < text.get_index()
		and is_equal_approx(front.modulate.a, 1.0) and is_equal_approx(skin.modulate.a, 1.0)
		and is_equal_approx(text.modulate.a, 1.0) and form_alpha > 0.0 and form_alpha < 1.0
		and str(message.message_style.get("text", {}).get("color", "")) == "00FFFFFFH",
		"Keep skin alpha and the exposed authored white message; do not tint descendants")
	_expect(player.find_child("ConfirmModal", true, false) == null, "A native Confirm must not also show the Godot fallback")
	if render_pixels:
		await RenderingServer.frame_post_draw
		_verify_pixels(scene_before, root.get_texture().get_image(), form.image)
	_expect(roots_before == _active_window().root_sprites, "Projection must not mutate the authored root order")
	_pointer_click(_button(_find("ID_NO")))
	if not _expect(await _wait(func() -> bool: return not _stack("Confirm") and _is_interactive(_button(_find("ID_QLOAD"))), 900),
		"Pointer No must close the original confirmation and restore Q.Load input"):
		return
	_pointer_click(_button(_find("ID_QLOAD")))
	if not await _wait_for_confirm():
		return
	_pointer_click(_button(_find("ID_YES")))
	_expect(await _wait(func() -> bool: return not _stack("Confirm") and not _stack("QuickLoad") and _story_ready(), 900),
		"Pointer Yes must complete the real Q.Load and restore Story")


func _wait_for_confirm() -> bool:
	return _expect(await _wait(func() -> bool:
		var frame: Variant = player.vm.front_native_modal_frame()
		if frame == null or frame.name != "Confirm":
			return false
		var veil: Host.HostSprite = frame.get_local("sprBlack")
		return veil != null and veil.transparency == 128 and _is_interactive(_button(_find("ID_NO"))) and _is_interactive(_button(_find("ID_YES"))), 900),
		"Authored Confirm must finish its opening fade and accept Yes/No")


func _verify_pixels(before: Image, showing: Image, form_bitmap: Image) -> void:
	if not _expect(before != null and showing != null and before.get_size() == Vector2i(800, 600) and showing.get_size() == before.get_size(),
		"Rendered pixel mode needs an 800×600 client viewport"):
		return
	var scene_before := before.get_pixel(400, 60)
	var scene_after := showing.get_pixel(400, 60)
	_expect(_rgb_distance(scene_before, Color.BLACK) > 0.12 and _rgb_distance(scene_before.lerp(Color.BLACK, 0.5), scene_after) < 0.035,
		"Real framebuffer must retain the black veil over the scene outside Confirm")
	var band_at := Vector2i(400, 254)
	var band := form_bitmap.get_pixel(band_at.x, band_at.y - 240)
	var covered_scene := before.get_pixelv(band_at).lerp(Color.BLACK, 0.5)
	var expected := covered_scene.lerp(band, band.a)
	_expect(_rgb_distance(expected, showing.get_pixelv(band_at)) < 0.055,
		"Real framebuffer band must composite original skin after darkening the scene")
	var lightest := 0.0
	for y in range(270, 294):
		for x in range(290, 510):
			var pixel := showing.get_pixel(x, y)
			lightest = maxf(lightest, minf(pixel.r, minf(pixel.g, pixel.b)))
	_expect(lightest > 0.9, "Real framebuffer must expose the white Confirm glyphs above the veil")


static func _rgb_distance(left: Color, right: Color) -> float:
	return maxf(absf(left.r - right.r), maxf(absf(left.g - right.g), absf(left.b - right.b)))
