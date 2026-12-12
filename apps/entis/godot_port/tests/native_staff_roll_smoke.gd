extends "res://tests/native_story_release_route.gd"
## Targeted authored credits smoke. Direct scenario start deliberately does not
## substitute for walking the full route or for cold-save verification.

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		await _reject("pass only the isolated original game directory")
		return
	_game_dir = args[0]
	_save_dir = "user://test_saves/native_staff_roll_%d" % OS.get_process_id()
	if not _is_safe_save_dir(_save_dir):
		await _reject("unsafe staff-roll save directory")
		return
	var scene: PackedScene = load("res://scenes/adv_player.tscn")
	var player: Node = scene.instantiate()
	_owned_player = player
	player.game_dir = _game_dir
	player.start_in_title = false
	player.start_scenario = "00_B033"
	player.save_dir_override = _save_dir
	root.add_child(player)
	for frame in range(600):
		if player.is_initialized and player.host != null and player.vm != null:
			break
		await process_frame
	if not player.is_initialized or player.vm == null or not TestSupport.uses_isolated_saves(player.host, _save_dir):
		await _reject("credits did not initialize in an isolated profile")
		return
	player.set_process(false)
	clock_us = maxi(Time.get_ticks_usec(), 1_000_000)
	var staff_frames := 0
	for frame in range(16000):
		_tick(player)
		if not player.is_running or not player.vm.last_error.is_empty():
			await _reject("credits halted at 0x%X: %s" % [player.vm.ip, player.vm.last_error])
			return
		if player.is_title_mode:
			if staff_frames < 2:
				await _reject("Title surfaced without advancing authored staff roll")
				return
			print("PASS NATIVE_STAFF_ROLL authored_return_to_title=true staff_frames=%d" % staff_frames)
			await _finish(0)
			return
		if _stack_contains(player.vm.call_stack, "StaffRoll"):
			staff_frames += 1
		elif player.host.is_waiting_input:
			player._advance_line()
		if frame % 16 == 0:
			await process_frame
	await _reject("credits did not return to title; staff_frames=%d stack=%s" % [staff_frames, _stack(player.vm.call_stack)])
