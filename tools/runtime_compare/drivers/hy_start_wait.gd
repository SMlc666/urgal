extends SceneTree
## One normal Start, with one optional advance after the exact letter wait.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var game := OS.get_environment("URGAL_PRIVATE_HY_GAME")
	var output := OS.get_environment(UrgalRuntimeTrace.DIRECTORY_ENV)
	var saves := OS.get_environment("URGAL_PRIVATE_HY_SAVES")
	if game.is_empty() or output.is_empty() or saves.is_empty():
		print("HY_PORT_WAIT=NOT_RUN stage=configuration")
		quit(2)
		return
	root.size = Vector2i(640, 480)
	var host := LAUNCHER.instantiate() as UrgalLauncher
	host.hy_save_root = saves
	root.add_child(host)
	if not host.boot_game_dir(game).ok:
		print("HY_PORT_WAIT=NOT_RUN stage=boot")
		quit(2)
		return
	var player := host.active_player as KogadoHyMainPlayer
	await process_frame
	await process_frame
	var start := player.surface_renderer.title_rect("start")
	if (not player.is_title_boot_ready() or not start.has_area()
			or player.surface_renderer.hit_test_title(start.get_center()) != "start"):
		print("HY_PORT_WAIT=NOT_RUN stage=title_start")
		host.stop_game()
		quit(2)
		return
	var box := player.framebuffer.get_global_rect()
	var scale := minf(box.size.x / 640.0, box.size.y / 480.0)
	if scale <= 0:
		print("HY_PORT_WAIT=NOT_RUN stage=viewport")
		host.stop_game()
		quit(2)
		return
	var pos := box.get_center() + (Vector2(start.get_center()) - Vector2(320, 240)) * scale
	_tap(pos)
	if player.app_state == player.AppState.TITLE:
		print("HY_PORT_WAIT=NOT_RUN stage=start_dispatch")
		host.stop_game()
		quit(2)
		return
	var trace := output.path_join(UrgalRuntimeTrace.BASENAME)
	var advance := OS.get_environment("URGAL_HY_ADVANCE_ONCE") == "1"
	var advanced := false
	var deadline := Time.get_ticks_msec() + 55000
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		var target := 174 if advanced else 134
		var style := "message" if advanced else "novel"
		if not _has_wait(trace, target, style):
			continue
		if advance and not advanced:
			var vm := player.engine.vm
			if (vm == null or vm.current_scene_alias != "a01" or vm.script_id != 1 or vm.pc != 134
					or not vm.novel_mode or not vm.waiting_click or vm.revealing_text
					or player.surface_renderer.is_transition_active()):
				break
			advanced = true
			_tap(player.framebuffer.get_global_rect().get_center())
			deadline = Time.get_ticks_msec() + 22000
			continue
		if advanced:
			print("HY_PORT_PACING cell_delay_units=%d user_delay_percent=%d total_chars=%d skip_at_wait=%d" % [
				player._typewriter_interval(), player.config_state.text_speed,
				player.engine.vm.message_buffer.length(), int(player.avg_skip_mode),
			])
		host.stop_game()
		print("HY_PORT_WAIT=OBSERVED start_pairs=1 advance_pairs=%d" % int(advanced))
		quit(0)
		return
	host.stop_game()
	print("HY_PORT_WAIT=NOT_RUN stage=settled_wait")
	quit(2)


func _has_wait(path: String, pc: int, style: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var row: Variant = JSON.parse_string(line)
		if not row is Dictionary or row.get("event") != "hy.wait.presented":
			continue
		var fields: Dictionary = row.get("fields", {})
		if (fields.get("alias") == "a01" and fields.get("script") == 1
				and fields.get("pc") == pc and fields.get("presentation") == style):
			return true
	return false


func _tap(pos: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pos
	root.push_input(move, true)
	var down := InputEventMouseButton.new()
	down.position = pos
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	root.push_input(down, true)
	var up := InputEventMouseButton.new()
	up.position = pos
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	root.push_input(up, true)
