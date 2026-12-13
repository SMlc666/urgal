extends SceneTree

## End-to-end launcher handoff. Without a private SR directory create tiny
## synthetic packs, never requiring or storing the original game's assets.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
var failures := 0
var extra_input := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1


func _write_pack(path: String, entry: String, content: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("HyPack")
	f.store_16(3)
	f.store_32(content.size())
	f.store_32(1)
	f.store_buffer(content)
	var record := entry.to_ascii_buffer()
	record.resize(48)
	record.encode_u32(28, content.size())
	record.encode_u32(32, content.size())
	f.store_buffer(record)
	f.store_16(0)
	f.close()


func _make_fixture(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path)
	var img := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	img.fill(Color.CORNFLOWER_BLUE)
	_write_pack(path.path_join("SR.pak"), "TitleBack", img.save_png_to_buffer())
	# One function "main", containing only HALT. Resolve through the
	# documented alias fallback so the fixture needs no external scene index.
	var data := "SR01".to_ascii_buffer()
	data.resize(52)
	data.encode_u32(8, 1)
	data.encode_u32(28, 52)
	data.encode_u32(32, 19)
	data.encode_u32(36, 1)
	data.encode_u32(40, 71)
	data.resize(64)
	data.encode_u32(52, 19)
	data.encode_u16(56, 5)
	data.encode_u32(60, 2)
	data.append_array("main".to_ascii_buffer())
	data.append_array(PackedByteArray([0, 0x0f, 0]))
	_write_pack(path.path_join("Script.pak"), "a01", data)


func _click(fb: UrgalFramebuffer, pos: Vector2) -> void:
	_button(fb, pos, true)
	_button(fb, pos, false)


func _button(fb: UrgalFramebuffer, pos: Vector2, down: bool) -> void:
	var rect := fb.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = down
	mouse.position = rect.get_center() + (pos - Vector2(320, 240)) * scale_factor
	root.push_input(mouse, true)


func _run() -> void:
	var host := LAUNCHER.instantiate() as UrgalLauncher
	root.add_child(host)
	var fixture := OS.get_cache_dir().path_join("urgal_launcher_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(fixture):
		push_error("Refusing to reuse an existing test directory")
		quit(1)
		return
	_check(host.hy_save_root == "user://urgal_launcher_saves", "Standalone saves must stay separate")
	host.hy_save_root = fixture.path_join("fresh")
	_make_fixture(fixture)
	var choose := host.get_node("VBox/ChooseFolder") as Button
	choose.pressed.emit()
	var dialog := host.get_node("GameFolder") as FileDialog
	dialog.current_dir = fixture
	dialog.get_ok_button().pressed.emit()
	var p := host.active_player as KogadoHyMainPlayer
	_check(not dialog.visible and p != null, "Synthetic Hy folder selection did not produce a player")
	if p != null:
		_check(host.active_engine == p.engine and host.vfs == p.vfs and host.input_bus == p.input_bus \
			and host.audio_clock == p.clock and host.save_sandbox == p.saves, "Launcher must use player's services")
		_check(not host.get_node("VBox").visible and not host.compositor.visible, "Launcher obscures player")
		_check(p.saves.get_game_dir() == fixture.path_join("fresh/symphonic_rain") and p.saves.list_files().is_empty() \
			and not p.system_data.has_global_flag(0x3D), "Synthetic fresh profile must start empty")
		_check(p.framebuffer.surface.image.get_pixel(0, 0).to_rgba32() == Color.CORNFLOWER_BLUE.to_rgba32(), "Title not drawn")
		p.clock.enable_manual_mode()
		host._process(0.025)
		p._process(0.025)
		_check(is_equal_approx(p.clock.get_time_sec(), 0.025), "Clock must tick exactly once")
		host.input_bus.action_triggered.connect(func(_a, _b, _c): extra_input += 1)
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.pressed = true
		host._unhandled_input(key)
		_check(extra_input == 0, "Input double-dispatched")
		var down := InputEventKey.new()
		down.keycode = KEY_DOWN
		down.pressed = true
		p._input(down)
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.title_modal.is_empty() and p.avg_current_script == "a01",
			"Fresh focused Start must load the synthetic a01 without showing SideWin")
		# Prepare a separate SRSys and verify a new player loads it at boot.
		var prepared := UrgalSaveSandbox.new()
		host.hy_save_root = fixture.path_join("prepared")
		prepared.configure("symphonic_rain", host.hy_save_root)
		var unlocked := HySystemData.new()
		unlocked.set_global_flag(0x3D, true)
		_check(unlocked.save_to_sandbox(p.engine.codec, prepared) == OK, "Failed to stage SRSys")
		p.exit_requested.emit()
		var prepared_boot := host.boot_game_dir(fixture)
		await process_frame
		_check(host.active_player != null, "A deferred exit stopped the replacement player")
		p = host.active_player as KogadoHyMainPlayer
		_check(prepared_boot.ok and p != null and p.saves.get_game_dir() == prepared.get_game_dir() \
			and p.system_data.has_global_flag(0x3D), "Prepared player must load side unlock from its own profile")
		if p == null:
			quit(1)
			return
		p._input(down)
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.TITLE and p.title_modal == "side",
			"Flag 0x3D focused Start must enter SideWin, not AVG")
		p._input(key)
		_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.avg_current_script == "a01",
			"Confirming Da Capo in SideWin must load the same synthetic a01")
		_write_pack(fixture.path_join("Script.pak"), "a01", PackedByteArray([0]))
		var rejected := host.boot_game_dir(fixture)
		_check(not rejected.ok and host.active_player == p and host.active_engine == p.engine and p.engine.is_booted,
			"Corrupt game must not replace a running player")
		var previous := p.engine
		p.exit_requested.emit()
		await process_frame
		_check(not previous.is_booted and not is_instance_valid(p) and host.active_engine == null \
			and host.get_node("VBox").visible, "Teardown must release the player and restore the chooser")
	for file in ["SR.pak", "Script.pak"]:
		DirAccess.remove_absolute(fixture.path_join(file))

	var sr := OS.get_environment("URGAL_SR_DIR")
	if sr.is_empty():
		sr = OS.get_environment("KOGADO_SR_DIR")
	if not sr.is_empty():
		for cycle in range(2):
			host.hy_save_root = fixture.path_join("live-%d" % cycle)
			if cycle == 0:
				choose.pressed.emit()
				dialog.current_dir = sr
				dialog.get_ok_button().pressed.emit()
				_check(not dialog.visible, "Chooser must close before entering Hy")
			else:
				_check(host.boot_game_dir(sr).ok, "Direct Hy boot failed")
			p = host.active_player as KogadoHyMainPlayer
			_check(p != null, "Real Hy title boot failed")
			if p != null:
				await process_frame
				_check(p.engine.game_dir == sr.rstrip("/") and p.app_state == KogadoHyMainPlayer.AppState.TITLE, "Wrong title selection")
				_check(p.saves.get_game_dir() == host.hy_save_root.path_join("symphonic_rain") \
					and p.saves.list_files().is_empty() and not p.system_data.has_global_flag(0x3D),
					"Real boot must not inherit synthetic or previous live saves")
				_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("start").get_center()))
				_check(p.title_modal.is_empty(), "Fresh Start must bypass SideWin")
				_check(preload("res://tests/kogado_hy/isolated_player.gd").advance_title_entry(p), "Submitted Start completes both page transitions")
				_check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
				_check(p.app_state == KogadoHyMainPlayer.AppState.AVG and p.avg_current_script == "scr0001" \
					and p.engine.vm.dialogue_log.size() == 1 and not p.engine.vm.message_buffer.is_empty(), "Expected first Da Capo dialogue")
				print("[Urgal] Live launcher: first dialogue count=", p.engine.vm.dialogue_log.size())
				if cycle == 0:
					host.stop_game()
				else:
					p.enter_title()
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("exit").get_center()))
					_check(p.title_modal == "exit", "Real Title Exit opens confirmation")
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("no", "exit").get_center()))
					_check(p.title_modal.is_empty() and host.active_player == p, "Real No stays on title")
					_click(p.framebuffer, Vector2(p.surface_renderer.title_rect("exit").get_center()))
					_button(p.framebuffer, Vector2(p.surface_renderer.title_rect("yes", "exit").get_center()), true)
					_check(p.title_pressed == "yes" and host.active_player == p, "Real Yes waits for release")
					_button(p.framebuffer, Vector2(p.surface_renderer.title_rect("yes", "exit").get_center()), false)
					await process_frame
					_check(host.get_node("VBox").visible, "Real confirmation returns to the chooser")
				_check(not is_instance_valid(p) and host.active_player == null and host.active_engine == null,
					"Live handoff %d left a player attached" % cycle)
		# The audio thread retires stopped WAV playback asynchronously.
		var deadline := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < deadline:
			await process_frame
	host.free()
	for profile in ["fresh", "prepared", "live-0", "live-1"]:
		var profile_root := fixture.path_join(profile)
		var game := profile_root.path_join("symphonic_rain")
		if DirAccess.dir_exists_absolute(game):
			for file in DirAccess.get_files_at(game):
				DirAccess.remove_absolute(game.path_join(file))
			DirAccess.remove_absolute(game)
			DirAccess.remove_absolute(profile_root)
	_check(DirAccess.remove_absolute(fixture) == OK, "Fixture cleanup failed")
	print("[Urgal] Launcher/Hy handoff failures=", failures)
	quit(1 if failures > 0 else 0)
