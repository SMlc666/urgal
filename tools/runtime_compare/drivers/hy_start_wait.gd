extends SceneTree
## One normal Start, then one optional advance per authenticated wait.
const SCENE := "a01"
const SCRIPT := 1
const CRC := 0x306b85e3
const IMAGE := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VOICED_INK := preload("res://tools/runtime_compare/drivers/hy_voiced_ink.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var game := OS.get_environment("URGAL_PRIVATE_HY_GAME")
	var output := OS.get_environment(UrgalRuntimeTrace.DIRECTORY_ENV)
	var saves := OS.get_environment("URGAL_PRIVATE_HY_SAVES")
	var plan := _wait_plan()
	if game.is_empty() or output.is_empty() or saves.is_empty() or plan.is_empty():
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
	var measure_voiced := plan.size() == 5 and OS.get_environment("URGAL_HY_MEASURE_VOICED_INK") == "1"
	var ink_receipt := {}
	var next := 0
	var deadline := Time.get_ticks_msec() + 55000
	while Time.get_ticks_msec() < deadline:
		await create_timer(0.05).timeout
		var ready := _wait_prefix(trace, plan)
		if ready < 0 or ready > next + 1:
			break
		if ready <= next:
			continue
		var vm := player.engine.vm
		var pc := int(plan[next][0])
		var style: String = plan[next][1]
		if (vm == null or vm.current_scene_alias != SCENE or vm.script_id != SCRIPT
				or vm.script_checksum != CRC or vm.authored_image_sha.hex_encode() != IMAGE
				or vm.pc != pc or vm.novel_mode != (style == "novel")
				or not vm.waiting_click or vm.revealing_text or vm.pause_phase != vm.Pause.NONE
				or player.avg_auto_mode or player.avg_skip_mode
				or player.surface_renderer.is_transition_active()):
			break
		if style == "message":
			print("HY_PORT_PACING cell_delay_units=%d user_delay_percent=%d total_chars=%d skip_at_wait=%d" % [
				player._typewriter_interval(), player.config_state.text_speed,
				vm.message_buffer.length(), int(player.avg_skip_mode),
			])
		next += 1
		if next == plan.size():
			if not ink_receipt.is_empty():
				print("HY_PORT_VOICED_CPU_INK lower_us=%d upper_us=%d" % [ink_receipt.lower_us, ink_receipt.upper_us])
			host.stop_game()
			print("HY_PORT_WAIT=OBSERVED start_pairs=1 advance_pairs=%d" % (next - 1))
			quit(0)
			return
		# The longer letter path uses the same background point as the port-only
		# witness. Check actual hit ownership, not merely a screen rectangle.
		var logical := Vector2i(370, 270) if plan.size() == 5 else Vector2i(320, 240)
		if player.surface_renderer.hit_test_avg(logical, player.build_avg_render_state()).get("type") != "advance":
			break
		var cursor := player.framebuffer.get_global_rect().get_center() + (Vector2(logical) - Vector2(320, 240)) * scale
		if measure_voiced and pc == 230:
			var witness := await VOICED_INK.observe(self, player, func(mark: Callable) -> void: _tap(cursor, mark))
			if not witness.clicked:
				break
			if witness.has("lower_us"):
				ink_receipt = witness
		else:
			_tap(cursor)
		deadline = Time.get_ticks_msec() + 22000
	host.stop_game()
	print("HY_PORT_WAIT=NOT_RUN stage=settled_wait")
	quit(2)


func _wait_plan() -> Array:
	var encoded := OS.get_environment("URGAL_HY_WAIT_ROUTE")
	if encoded.is_empty():
		# Retain the original standalone driver entry, not used by the paired run.
		return [[134, "novel"], [174, "message"]] if OS.get_environment("URGAL_HY_ADVANCE_ONCE") == "1" else [[134, "novel"]]
	var plan: Variant = JSON.parse_string(encoded)
	if not plan is Array or plan.size() not in [1, 2, 5]:
		return []
	var last := -1
	for stop: Variant in plan:
		if (not stop is Array or stop.size() != 2 or typeof(stop[0]) != TYPE_FLOAT
				or stop[0] != floorf(stop[0]) or stop[0] <= last or stop[0] > 65535
				or stop[1] not in ["novel", "message"]):
			return []
		last = int(stop[0])
	return plan


func _wait_prefix(path: String, plan: Array) -> int:
	if not FileAccess.file_exists(path):
		return 0
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 65536:
		return -1
	var observed := 0
	for line in file.get_as_text().split("\n", false):
		var row: Variant = JSON.parse_string(line)
		if not row is Dictionary:
			return -1
		if row.get("event") != "hy.wait.presented":
			continue
		var fields: Variant = row.get("fields")
		if (observed == plan.size() or not fields is Dictionary
				or fields.get("alias") != SCENE or fields.get("script") != SCRIPT
				or fields.get("image") != IMAGE or fields.get("crc") != CRC
				or fields.get("pc") != plan[observed][0] or fields.get("presentation") != plan[observed][1]):
			return -1
		observed += 1
	return observed


func _tap(pos: Vector2, mark: Callable = Callable()) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pos
	root.push_input(move, true)
	var down := InputEventMouseButton.new()
	down.position = pos
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	if mark.is_valid():
		mark.call()
	root.push_input(down, true)
	var up := InputEventMouseButton.new()
	up.position = pos
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	root.push_input(up, true)
