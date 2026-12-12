extends "res://tests/native_story_surface_contract_smoke.gd"
## Private visual diagnostics. No screenshots, saves or assets belong in Git.
## Align original captures by the same authored cue, not by elapsed wall time.

const CAPTURE_DIR := "user://render_key_scene_capture"
var completed := 0


func _run() -> void:
	if DisplayServer.get_name() == "headless" or root.size != Vector2i(800, 600):
		printerr("FAIL Run a graphical 800×600 client for logical pixel comparison")
		quit(2)
		return
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game.is_empty() or DirAccess.dir_exists_absolute(CAPTURE_DIR) or FileAccess.file_exists(CAPTURE_DIR):
		printerr("FAIL Pass the read-only game directory and a fresh isolated Godot user-data root")
		quit(2)
		return
	if DirAccess.make_dir_absolute(CAPTURE_DIR) != OK:
		printerr("FAIL Cannot create isolated capture directory")
		quit(2)
		return
	Engine.max_fps = 120
	var before := _original_hashes(game)
	if await _boot(game, false):
		await _capture_story()
		if errors.is_empty():
			await _capture_configuration()
	await _teardown()
	_expect(not before.has("") and before == _original_hashes(game), "Original inputs must remain unchanged")
	if errors.is_empty() and completed == 6:
		print("PASS original-script graphical key-scene captures=", completed)
		quit(0)
		return
	for error in errors:
		printerr("FAIL ", error)
	quit(1)


func _capture_story() -> void:
	var last_advance := 0
	var has_sky := false
	var has_fade_low := false
	var has_fade_high := false
	for frame in range(3500):
		await process_frame
		var window := _active_window()
		if window == null:
			continue
		var adv: Variant = player.vm.globals_by_name.get("adv")
		var incoming: Host.HostSprite = adv.get_field("sprCg") if adv != null else null
		if has_sky and incoming != null and incoming.filename.to_lower() == "ea01e.eri":
			for group: Host.HostSprite in window.root_sprites:
				if group.z_order != 50950:
					continue
				var transparency: int = group.transparency
				if not has_fade_low and transparency >= 60 and transparency <= 80:
					has_fade_low = await _capture("sky-to-train-fade-low", transparency)
				if not has_fade_high and transparency >= 205 and transparency <= 225:
					has_fade_high = await _capture("sky-to-train-fade-high", transparency)
		var message := _find_message(window.root_sprites)
		if message == null or message.message_pending or not player.host.is_waiting_input or frame - last_advance < 6:
			continue
		var content := message.display_text()
		if not has_sky and content.contains(OLD_LINE):
			has_sky = await _capture("sky-before-train")
		elif content.contains(NEW_LINE):
			_expect(has_sky and has_fade_low and has_fade_high, "Capture sky and both real transition phases before the incoming cue")
			await _capture("train-after-sky")
			return
		if content.is_empty() or _stack("AdvScreen::startSelect"):
			continue
		player._advance_line()
		last_advance = frame
	_expect(false, "Timed out finding the authored sky and train cues")


func _capture_configuration() -> void:
	if not _expect(await _wait(_story_ready) and _activate(_find("ID_CONFIG")), "Open authored Story Config"):
		return
	var config := await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	if config == null:
		return
	if not await _capture("story-config"):
		return
	if not _expect(_activate(config.find_form_item("ID_VOICE_DETAILS")), "Open authored Voice Details"):
		return
	if await _wait_page(DETAILS, "ID_PAGE_VOICE_DETAILS") != null:
		await _capture("story-voice-details")


func _capture(cue: String, transition_transparency := -1) -> bool:
	# Sample the just-updated projection without letting another production
	# tick move the fade to a different phase before the render server draws.
	player.set_process(false)
	await RenderingServer.frame_post_draw
	var bitmap := root.get_texture().get_image()
	player.set_process(true)
	if not _expect(bitmap != null and bitmap.get_size() == Vector2i(800, 600), "Framebuffer size changed at %s" % cue):
		return false
	var path := CAPTURE_DIR.path_join(cue + ".png")
	if not _expect(bitmap.save_png(path) == OK, "Could not capture %s" % cue):
		return false
	var story: Variant = player.vm.globals_by_name.get("scObj")
	print("RENDER_CAPTURE ", JSON.stringify({
		"cue": cue,
		"scenario": str(story.get_field("scenarioCall")) if story != null else "",
		"wait_cursor": int(story.get_field("hitretCount")) if story != null else -1,
		"transition_transparency": transition_transparency,
		"width": bitmap.get_width(),
		"height": bitmap.get_height(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"filename": cue + ".png",
		"sha256": FileAccess.get_sha256(path),
	}))
	completed += 1
	return true
