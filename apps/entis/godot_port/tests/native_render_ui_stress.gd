extends "res://tests/native_modal_focus_smoke.gd"
## Reuse the real application/CSX input bridge, not replacement dialog nodes.
## This manual lane is deliberately outside the asset-free CI allowlist.

const RenderProfile = preload("res://tests/render_profile_samples.gd")
const MAX_ROUNDS := 100
const MAX_RENDER_TEXTURE_BYTES := 256 * 1024 * 1024
const MAX_RSS_KIB := 768 * 1024

var frame_intervals := RenderProfile.new()
var last_presented := 0


func _run() -> void:
	var raw_rounds := OS.get_environment("Y2K_RENDER_UI_ROUNDS")
	var rounds := MAX_ROUNDS if raw_rounds.is_empty() else int(raw_rounds) if raw_rounds.is_valid_int() else 0
	var game := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game.is_empty() or rounds < 1 or rounds > MAX_ROUNDS:
		printerr("FAIL Pass a read-only original game directory after --; Y2K_RENDER_UI_ROUNDS must be 1–100")
		quit(2)
		return
	Engine.max_fps = 120
	var original_hashes := _original_hashes(game)
	var baseline := _snapshot()
	var has_display := DisplayServer.get_name() != "headless"
	var completed := 0
	var first_round := {}
	var final_round := {}
	if await _boot(game, false) and await _prepare_history():
		if has_display:
			RenderingServer.frame_post_draw.connect(_on_frame_post_draw)
		for round_index in range(1, rounds + 1):
			if not await _run_round(round_index):
				break
			completed += 1
			final_round = _snapshot()
			if round_index == 1:
				first_round = final_round
			print("UI_STRESS_ROUND ", JSON.stringify({"round": completed, "counters": final_round}))
			if not _expect(final_round.render_texture_memory_bytes <= MAX_RENDER_TEXTURE_BYTES
				and final_round.rss_kib <= MAX_RSS_KIB, "UI stress exceeded the bounded renderer or process memory budget"):
				break
		if has_display:
			RenderingServer.frame_post_draw.disconnect(_on_frame_post_draw)
	await _teardown()
	# Let queued releases reach the monitor before comparing node counts.
	for i in range(4):
		await process_frame
	var drained := _snapshot()
	_expect(completed == rounds, "Complete exactly %d UI rounds (observed %d)" % [rounds, completed])
	var unchanged := not original_hashes.has("") and original_hashes == _original_hashes(game)
	_expect(unchanged, "Original input resource hashes changed")
	_expect(drained.orphans <= baseline.orphans, "UI teardown must not leave orphan scene nodes")
	_expect(drained.nodes <= baseline.nodes, "UI teardown must not leave attached game scene nodes")
	var timings: Dictionary = frame_intervals.summary()
	if has_display:
		_expect(int(timings.samples) > 0 and not timings.truncated, "Graphical lane must collect framebuffer draw-cadence samples")
	print("UI_STRESS_SUMMARY ", JSON.stringify({
		"completed": completed,
		"requested": rounds,
		"display_server": DisplayServer.get_name(),
		"adapter": RenderingServer.get_video_adapter_name() if has_display else "",
		"draw_cadence": timings,
		"baseline": baseline,
		"first_round": first_round,
		"last_round": final_round,
		"drained": drained,
		"source_hashes_unchanged": unchanged,
	}))
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL ", error)
		quit(1)
		return
	print("PASS native rendered UI stress rounds=", completed, " graphical=", has_display)
	quit(0)


func _prepare_history() -> bool:
	if not _expect(await _wait(_story_ready, 900), "Story must enter native input wait"):
		return false
	for i in range(4):
		player._advance_line()
		if not _expect(await _wait(_story_ready, 300), "Story must resume input after each setup advance"):
			return false
	return true


func _run_round(round_index: int) -> bool:
	var config_button := _find("ID_CONFIG")
	if not _expect(_activate(config_button), "Round %d: enter original Config" % round_index):
		return false
	var config_page := await _wait_page(CONFIG, "ID_PAGE_CONFIG")
	if config_page == null:
		return false
	var original_slider := config_page.find_form_item("ID_VOL_BGM")
	if not _expect(_activate(config_page.find_form_item("ID_VOICE_DETAILS")), "Open authored Voice Details"):
		return false
	if await _wait_page(DETAILS, "ID_PAGE_VOICE_DETAILS") == null:
		return false
	var slider := _slider(original_slider)
	if not _expect(slider != null and not slider.editable and not slider.has_focus(), "Lower slider must remain inert in Voice Details"):
		return false
	_tap(KEY_ESCAPE)
	if not _expect(await _wait(func() -> bool:
		var parent_slider := _slider(original_slider)
		return not _stack(DETAILS) and _stack(CONFIG) and parent_slider != null and parent_slider.editable), "Escape must restore the originally projected parent slider"):
		return false
	# Voice Details can restore parent input eligibility during its authored
	# exit fade. Do not inject a second Escape into that same transition.
	await create_timer(0.35).timeout
	_tap(KEY_ESCAPE)
	if not _expect(await _wait(_story_ready), "Config Escape must restore Story input"):
		return false
	for surface: Array in [
		["ID_HISTORY", HISTORY, "ID_PAGE_HISTORY"],
		["ID_SAVE", SAVE_LOAD, "ID_PAGE_SAVE"],
		["ID_LOAD", SAVE_LOAD, "ID_PAGE_LOAD"],
	]:
		var save_load_owners_before := _current_root_ids()
		if not _expect(_activate(_find(surface[0])), "Open original %s" % surface[0]):
			return false
		if await _wait_page(surface[1], surface[2]) == null:
			return false
		if not _expect(not _is_interactive(_button(_find("ID_CONFIG"))), "%s must own input over Story" % surface[2]):
			return false
		# The original file dialog consumes no selection during this UI
		# pressure test. Do not create real user saves or change game assets.
		await create_timer(0.4).timeout
		_tap(KEY_ESCAPE)
		if not _expect(await _wait(_story_ready), "Escape must return control from %s" % surface[2]):
			return false
		if surface[1] == SAVE_LOAD and OS.get_environment("Y2K_RENDER_UI_REQUIRE_STEADY") == "1":
			if not _expect(await _wait(func() -> bool:
				return _current_root_ids() == save_load_owners_before),
				"%s must retire its authored attachment without changing Story ownership" % surface[2]):
				return false
	return true


func _current_root_ids() -> PackedInt64Array:
	var ids := PackedInt64Array()
	var window := _active_window()
	if window != null:
		for sprite: Host.HostSprite in window.root_sprites:
			ids.append(sprite.get_instance_id())
	ids.sort()
	return ids


func _on_frame_post_draw() -> void:
	var now := Time.get_ticks_usec()
	if last_presented != 0:
		frame_intervals.record(now - last_presented)
	last_presented = now


func _snapshot() -> Dictionary:
	return {
		"rss_kib": _linux_rss_kib(),
		"window_root_count": _current_root_ids().size() if player != null else 0,
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"static_memory_bytes": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"render_video_memory_bytes": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"render_texture_memory_bytes": int(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
	}


func _linux_rss_kib() -> int:
	if not OS.has_feature("linux"):
		return 0
	var process_status := FileAccess.open("/proc/self/status", FileAccess.READ)
	if process_status == null:
		return 0
	# procfs pseudo-files advertise zero length, so read lines directly.
	for _line_index in range(192):
		var line := process_status.get_line()
		if line.begins_with("VmRSS:"):
			var values := line.trim_prefix("VmRSS:").strip_edges().split(" ", false)
			return int(values[0]) if not values.is_empty() else 0
		if process_status.eof_reached():
			break
	return 0
