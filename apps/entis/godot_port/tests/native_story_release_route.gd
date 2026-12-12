extends "res://tests/native_story_save_cross_process_smoke.gd"
## Experimental release route gate. Story text, audio and frames are not
## evidence here: the assertions use script cursors and normal menu returns.
const CHECKPOINT_WAITS := 210
const FRAME_LIMIT := 180000
const ADVANCE_MS := 50
const RenderProfile = preload("res://tests/render_profile_samples.gd")

var clock_us := 1_000_000
var waits := 0
var choices := 0
var previous_wait: Array = []
var scenes: Array[String] = []
var choice_latched := false
var milestone: Dictionary = {}
var movie_latched := false
var profile_route := OS.get_environment("Y2K_RENDER_ROUTE_PROFILE") == "1"
var runtime_frames := RenderProfile.new()
var movie_frames := RenderProfile.new()
var other_frames := RenderProfile.new()


func _run_original_story_save_ui() -> void:
	var player: Node = await _start_player(true)
	if player == null or not bool(player.get("is_initialized")) or not TestSupport.uses_isolated_saves(player.host, _save_dir):
		await _reject("new session did not initialize with isolated saves")
		return
	player.set_process(false)
	var started := false
	for frame in range(800):
		_tick(player)
		if _press_named(player, "ID_START"):
			started = true
			break
		if frame % 4 == 0:
			await process_frame
	if not started:
		await _reject("original Title Start never became interactable")
		return
	var state := await _drive(player, true)
	if not state.get("ok", false):
		await _reject(str(state.get("error", "route checkpoint was not reached")))
		return
	var save: Dictionary = player.vm.call_function_sync("NormalSave", [SAVE_SLOT, [], []], 1_000_000)
	var path := player.host.get_save_path("Save003.dat") as String
	var image := _inspect_committed_thumbnail(path)
	var entry: Dictionary = player.get_slot_info(SAVE_SLOT)
	if not save.get("ok", false) or save.get("result") != 0 or not image.get("ok", false) or not entry.get("exists", false):
		await _reject("authored NormalSave did not commit the mid-route checkpoint")
		return
	var fields := {
		"save_slot": SAVE_SLOT,
		"scenario_call": state["scene"],
		"hitret_count": state["cursor"],
		"save_comment": str(entry.get("comment", "")),
		"save_sha256": FileAccess.get_sha256(path),
		"system_sha256": FileAccess.get_sha256(player.host.get_save_path("system.dat")),
		"thumbnail_file": image["file"],
		"thumbnail_sha256": image["sha256"],
		"thumbnail_byte_size": image["byte_size"],
		"thumbnail_width": image["width"],
		"thumbnail_height": image["height"],
		"child1_pid": OS.get_process_id(),
		"waits": waits,
		"choices": choices,
		"scenes": scenes,
	}
	var receipt := FileAccess.open(_expected_path, FileAccess.WRITE)
	if receipt == null:
		await _reject("cannot write the cross-process checkpoint receipt")
		return
	receipt.store_string(JSON.stringify(fields, "", true, true))
	receipt.close()
	print("CHILD1_SAVE_ABS=%s" % ProjectSettings.globalize_path(_save_dir))
	print("CHILD1_EXPECTED=%s" % ProjectSettings.globalize_path(_expected_path))
	print("PASS STORY_SAVE_CHILD route_checkpoint=true waits=%d choices=%d scene=%s cursor=%d" % [waits, choices, state["scene"], state["cursor"]])
	await _finish(0)


func _run_cold_title_restore() -> void:
	var receipt: Variant = JSON.parse_string(FileAccess.get_file_as_string(_expected_path))
	if not receipt is Dictionary or not receipt.has("hitret_count") or int(receipt.get("child1_pid", 0)) == OS.get_process_id():
		await _reject("missing checkpoint or cold process discriminator")
		return
	milestone = receipt
	# The established UI path verifies the file, thumbnail, Continue, slot
	# button and original confirmation before calling the hook below.
	await super._run_cold_title_restore()


func _wait_for_distinct_story_waits(player: Node, _max_frames: int) -> bool:
	var restored: Variant = player.vm.globals_by_name.get("scObj")
	if not restored is VM.CsxInstance or restored.get_field("hitretCount") != int(milestone["hitret_count"]):
		printerr("FAIL route: cold title did not restore the exact saved wait cursor")
		return false
	player.set_process(false)
	waits = int(milestone["waits"])
	choices = int(milestone["choices"])
	scenes.assign(milestone["scenes"])
	previous_wait = [milestone["scenario_call"], int(milestone["hitret_count"])]
	clock_us = maxi(Time.get_ticks_usec(), 1_000_000)
	var ended := await _drive(player, false)
	if not ended.get("ok", false):
		printerr("FAIL route: ", ended.get("error", "terminal not reached"))
		return false
	print("PASS ROUTE_TERMINAL authored_return_to_title=true waits=%d choices=%d scenes=%d" % [waits, choices, scenes.size()])
	return true


func _drive(player: Node, stop_for_save: bool) -> Dictionary:
	var start_waits := waits
	var seen_story := not bool(player.is_title_mode)
	for frame in range(FRAME_LIMIT):
		var movie_was_active: bool = player.mei_movie_active
		_tick(player)
		if movie_was_active or player.mei_movie_active:
			# Native-only MEI uses consumed PCM as its clock. The Dummy
			# driver still needs wall time to consume registered samples.
			await create_timer(0.01, true, false, true).timeout
		elif frame % 16 == 0:
			await process_frame
		if frame % 2000 == 0:
			print("ROUTE_TICK frames=%d waits=%d choices=%d ip=0x%X waiting=%s stack=%s" % [frame, waits, choices, player.vm.ip, player.host.is_waiting_input, _stack(player.vm.call_stack)])
		if not player.is_running or not player.vm.last_error.is_empty():
			return {"error": "VM stopped at 0x%X stack=%s" % [player.vm.ip, _stack(player.vm.call_stack)]}
		if player.is_title_mode:
			if seen_story:
				if stop_for_save or waits - start_waits < 2 or choices < 1 or scenes.size() < 2:
					return {"error": "Title returned before enough authored route progress"}
				var end_window: Host.HostWindow = _active_window(player)
				if _stack_contains(player.vm.call_stack, "Title") and end_window != null:
					# Completing a route can unlock the original full title menu.
					for menu_id: String in ["ID_PAGE_MENU", "ID_PAGE_MENU_FULL"]:
						var menu := _find_form_page(end_window.root_sprites, menu_id)
						var start_button := _native_button(player, menu.find_form_item("ID_START") if menu != null else null)
						if start_button != null and start_button.is_visible_in_tree() and not start_button.disabled:
							print("ROUTE_TITLE_ACTIVE form=%s ip=0x%X" % [menu_id, player.vm.ip])
							return {"ok": true}
			continue
		seen_story = true
		var story: Variant = player.vm.globals_by_name.get("scObj")
		if not story is VM.CsxInstance:
			continue
		var id: Variant = story.get_field("scenarioCall")
		if not id is String or id.is_empty():
			continue
		if scenes.is_empty() or scenes.back() != id:
			scenes.append(id)
			print("ROUTE_SCENE ordinal=%d id=%s waits=%d" % [scenes.size(), id, waits])
		if _stack_contains(player.vm.call_stack, "AdvScreen::startSelect"):
			if not choice_latched:
				var choices_here: Array[Host.HostSprite] = []
				var win := player.vm.native_ui_host_window() as Host.HostWindow
				if win != null:
					_collect_choices(win.root_sprites, choices_here)
				for index in choices_here.size():
					var option := choices_here[index]
					if _press(player, win, option):
						choice_latched = true
						choices += 1
						print("ROUTE_CHOICE ordinal=%d selected=%d options=%d" % [choices, index + 1, choices_here.size()])
						break
				if frame % 2000 == 0 and not choice_latched:
					var visible := 0
					var enabled := 0
					for option: Host.HostSprite in choices_here:
						var button := _native_button(player, option)
						if button != null and button.is_visible_in_tree():
							visible += 1
							if not button.disabled:
								enabled += 1
					print("ROUTE_CHOICE_WAIT rows=%d visible=%d enabled=%d" % [choices_here.size(), visible, enabled])
			continue
		choice_latched = false
		if not player.host.is_waiting_input:
			continue
		var cursor: Variant = story.get_field("hitretCount")
		if cursor is int and [id, cursor] != previous_wait:
			previous_wait = [id, cursor]
			waits += 1
			if stop_for_save and waits >= CHECKPOINT_WAITS and scenes.size() >= 2:
				return {"ok": true, "scene": id, "cursor": cursor}
		player._advance_line()
	return {"error": "bounded route did not terminate; scenes=%d waits=%d choices=%d stack=%s" % [scenes.size(), waits, choices, _stack(player.vm.call_stack)]}


func _tick(player: Node) -> void:
	clock_us += ADVANCE_MS * 1000
	# Do not stop the production PCM player. Dummy is the output driver,
	# not a substitute clock; the ordinary mixer/decoder must reach EOF.
	if player.mei_movie_active:
		if not movie_latched:
			print("ROUTE_MOVIE exact_frame_decode=true consumed_pcm_clock=dummy_driver")
		movie_latched = true
	else:
		movie_latched = false
	if not profile_route:
		player.run_runtime_frame(float(ADVANCE_MS) / 1000.0, clock_us)
		return
	var started := Time.get_ticks_usec()
	player.run_runtime_frame(float(ADVANCE_MS) / 1000.0, clock_us)
	var elapsed := Time.get_ticks_usec() - started
	runtime_frames.record(elapsed)
	(movie_frames if movie_latched else other_frames).record(elapsed)


func _finish(exit_code: int) -> void:
	if profile_route:
		print("ROUTE_FRAME_PROFILE ", JSON.stringify({
			"schema": 1,
			"stage": str(OS.get_cmdline_user_args()[0]),
			"route_exit": exit_code,
			"clock_step_ms": ADVANCE_MS,
			"waits": waits,
			"choices": choices,
			"scenes": scenes,
			"display_server": DisplayServer.get_name(),
			"runtime_cpu_ticks": runtime_frames.summary(),
			"movie_cpu_ticks": movie_frames.summary(),
			"other_cpu_ticks": other_frames.summary(),
		}))
	await super._finish(exit_code)


func _press_named(player: Node, id: String) -> bool:
	var win := _active_window(player)
	return win != null and _press(player, win, _find_button(win.root_sprites, id))


func _press(player: Node, win: Host.HostWindow, sprite: Host.HostSprite) -> bool:
	var button := _native_button(player, sprite)
	if button == null or button.disabled or not button.is_visible_in_tree():
		return false
	win.focus_sprite(sprite)
	# Use the projected option's logical coordinate, not the physical cursor
	# left on the cold-load Confirm dialog by the earlier pointer input.
	return bool(player._queue_host_sprite_command(sprite, player._host_sprite_logical_center(sprite)))


func _collect_choices(items: Array, out: Array[Host.HostSprite]) -> void:
	for sprite: Host.HostSprite in items:
		if sprite.is_button and sprite.btn_id == "ID_SELECT":
			out.append(sprite)
		_collect_choices(sprite.children, out)


func _reject(message: String) -> void:
	printerr("FAIL route: ", message)
	await _finish(1)
