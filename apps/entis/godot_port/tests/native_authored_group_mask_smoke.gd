extends "res://tests/native_modal_focus_smoke.gd"

const GroupMask = preload("res://scripts/native_group_mask.gd")

func _run() -> void:
	Engine.max_fps = 90
	var args := OS.get_cmdline_user_args()
	var game := TestSupport.resolve_game_dir(args)
	if game.is_empty() or args.size() < 2:
		printerr("FAIL provide original game and authored ScenarioLoop")
		quit(2)
		return
	var before := _original_hashes(game)
	var scenario: String = args[1]
	player = load("res://scenes/adv_player.tscn").instantiate()
	player.game_dir = game
	player.start_in_title = false
	player.start_scenario = scenario
	save_dir = TestSupport.configure_player_saves(player, "native_group_mask")
	root.add_child(player)
	if not await _wait(func() -> bool: return player.is_initialized and player.vm != null and TestSupport.uses_isolated_saves(player.host, save_dir), 900):
		_expect(false, "boot original ScenarioLoop")
	else:
		var result := await _find_and_verify_mask()
		_expect(result, "original route must produce both revealed and retained samples under one mask")
	await _teardown()
	_expect(before == _original_hashes(game), "authored demo left original assets unchanged")
	for error: String in errors:
		printerr("FAIL ", error)
	if errors.is_empty():
		print("PASS authored grouped transition ",scenario," projection binding, mixed raster pixels and retirement")
	quit(int(not errors.is_empty()))


func _find_and_verify_mask() -> bool:
	for frame in range(4000):
		await process_frame
		var window := _active_window()
		if window == null:
			continue
		for spr: Host.HostSprite in window.root_sprites:
			if spr.alpha_range <= 0 or spr.alpha_range >= 256 or not spr.is_activating or spr.children.is_empty():
				continue
			if spr.blending < 100 or spr.blending > 155:
				continue
			var wrapper := player.host_sprite_controls.get(spr.get_instance_id()) as Control
			if not _expect(wrapper != null and wrapper.has_meta(GroupMask.MATERIAL_KEY) and wrapper.material is ShaderMaterial,
					"Visible old frame must be in a render group with the authored mask"):
				return false
			var mat := wrapper.material as ShaderMaterial
			_expect(mat.get_shader_parameter("alpha_image") == spr.alpha_texture, "bind genuine native resource")
			var raster := spr.readback_bitmap_subtree()
			if not _expect(raster.image != null, "raster readback must succeed"):
				return false
			var clear := 0
			var opaque := 0
			for y in range(30, raster.image.get_height() - 25, 13):
				for x in range(30, raster.image.get_width() - 25, 13):
					var a := raster.image.get_pixel(x, y).a
					clear += int(a < 0.05)
					opaque += int(a > 0.95)
			print("GROUP_AUTHORED mid_step=", spr.blending, " clear=", clear, " retained=", opaque)
			if clear < 20 or opaque < 20:
				continue
			var id := spr.get_instance_id()
			_expect(await _wait(func() -> bool:
				return not player.host_sprite_controls.has(id) or not spr.is_visible or not spr.is_activating, 180),
				"authored activation retires normally")
			return true
		if player.host.is_waiting_input and frame % 10 == 0:
			player._advance_line()
	return false
