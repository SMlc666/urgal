extends SceneTree
## Exercise projected original settings in each fresh Godot process.
const H = preload("res://scripts/csx_host.gd")
const Support = preload("res://tests/test_support.gd")
const ADV = preload("res://scenes/adv_player.tscn")

var player: Node


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 4 or args[0] not in ["edit", "reopen"] or Support.resolve_game_dir(PackedStringArray([args[1]])).is_empty() or not args[2].begins_with("user://test_saves/") or args[2].contains("..") or not args[3].is_valid_int():
		await _finish("usage: -- edit|reopen /abs/game user://test_saves/new-profile slider-position")
		return
	var path := str(args[2]).path_join("config.dat")
	if not FileAccess.file_exists(path) or DirAccess.open(str(args[2])) == null:
		await _finish("test profile must contain the converted config")
		return
	player = ADV.instantiate()
	player.game_dir = args[1]
	player.save_dir_override = args[2]
	player.start_in_title = true
	root.add_child(player)
	var token: Control
	var title_deadline := Time.get_ticks_msec() + 35000
	while Time.get_ticks_msec() < title_deadline:
		await process_frame
		token = _control("ID_CONFIG", "NativeButton")
		if token != null and not token.disabled:
			break
	if not player.is_initialized or not Support.uses_isolated_saves(player.host, args[2]) or token == null or token.disabled:
		await _finish("authored Title not ready")
		return
	var cnf: Variant = player.vm.globals_by_name.get("cnfObj")
	if cnf == null:
		await _finish("config not loaded by original Initialize")
		return
	var seeded := roundi(float(cnf.get_field("volBgm")) * 256.0)
	if int(cnf.get_field("flgPlayBgm")) != 0 and not await _wait_for_music_resource_gain(seeded):
		await _finish("persisted non-muted volume did not initialize the runtime mixer")
		return
	token.pressed.emit()
	var slider: Range
	for i in 300:
		await process_frame
		slider = _control("ID_VOL_BGM", "NativeScroll") as Range
		if slider != null and slider.editable:
			break
	if slider == null or not slider.editable or roundi(slider.value) != seeded:
		await _finish("authored slider does not agree with persisted cnfObj")
		return
	var target := int(args[3])
	if args[0] == "reopen":
		if seeded != target:
			await _finish("cold process did not reopen the requested volume")
			return
	else:
		if target < slider.min_value or target > slider.max_value or target == seeded:
			await _finish("test edit must change an original slider")
			return
		await create_timer(0.45).timeout
		slider.value = target
		for i in 180:
			await process_frame
			if roundi(float(cnf.get_field("volBgm")) * 256.0) == target:
				break
		if roundi(float(cnf.get_field("volBgm")) * 256.0) != target:
			await _finish("authored scrollbar command did not update configuration")
			return
		if int(cnf.get_field("flgPlayBgm")) != 0 and not await _wait_for_music_resource_gain(target):
			await _finish("authored scrollbar command did not reach the runtime mixer")
			return
		# Leave via the original Cancel input, which commits the config.
		for pressed in [true, false]:
			var esc := InputEventKey.new()
			esc.keycode = KEY_ESCAPE
			esc.pressed = pressed
			root.push_input(esc)
		var persisted := false
		for i in 500:
			await process_frame
			var result: Dictionary = player.host.read_save_snapshot(path, false, true, false)
			var payload: Dictionary = result.get("payload", {})
			var fields: Dictionary = payload.get("fields", {})
			if roundi(float(fields.get("volBgm", -1.0)) * 256.0) == target:
				persisted = true
				break
		if not persisted:
			await _finish("original Config did not persist on exit")
			return
	print("PASS CONFIG_UI_%s pid=%d initial=%d requested=%d" % [args[0].to_upper(), OS.get_process_id(), seeded, target])
	await _finish("")


func _wait_for_music_resource_gain(position: int) -> bool:
	# The authored Title fade can still be running when its buttons become
	# visible. Check resource gain, separately from category/project gain.
	var audio: AudioStreamPlayer = player.host.bgm_player
	for i in 200:
		if audio != null and audio.playing and is_equal_approx(float(audio.get_meta("csx_resource_volume", -1.0)), float(position) / 256.0):
			return true
		await create_timer(0.016).timeout
	return false


func _control(id: String, view_name: String) -> Control:
	if player.vm == null:
		return null
	var window: H.HostWindow = player.vm.native_ui_host_window()
	if window == null:
		return null
	return _find(window.root_sprites, id, view_name)


func _find(sprites: Array, id: String, view_name: String) -> Control:
	for s: H.HostSprite in sprites:
		if s.btn_id == id or s.fields.get("form_item_id", "") == id:
			var wrapper: Control = player.host_sprite_controls.get(s.get_instance_id())
			var view: Control = wrapper.get_node_or_null(view_name) if wrapper != null else null
			if view != null and view.is_visible_in_tree():
				return view
		var match_view := _find(s.children, id, view_name)
		if match_view != null:
			return match_view
	return null


func _finish(error: String) -> void:
	if player != null:
		root.remove_child(player)
		player.queue_free()
		await process_frame
		await process_frame
	if not error.is_empty():
		printerr("FAIL " + error)
	quit(0 if error.is_empty() else 1)
