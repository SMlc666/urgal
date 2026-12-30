extends SceneTree
## Ordinary authored Option controls and cold boot, with two existing saved
## configuration formats. Every altered file belongs to a disposable fixture.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const JSON_NAME := "SRConfig.json"
const INI_NAME := "SR.ini"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_CONFIG_RECOVERY_FAIL ", label)
	return ok


func _click(p: KogadoHyMainPlayer, logical: Vector2i) -> void:
	var rect := p.framebuffer.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var pos := rect.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale_factor
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = pos
		root.push_input(event, true)


func _wait_state(p: KogadoHyMainPlayer, state: int) -> bool:
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		if p.app_state == state and not p._page_wipe.active():
			return true
		await process_frame
	return false


func _boot(host: UrgalLauncher, game: String) -> KogadoHyMainPlayer:
	if not check(host.boot_game_dir(game).ok, "ordinary cold boot"):
		return null
	var p := host.active_player as KogadoHyMainPlayer
	return p if check(await _wait_state(p, p.AppState.TITLE), "ordinary title owner") else null


func _stop(host: UrgalLauncher) -> void:
	host.stop_game()
	await process_frame


func _set_saved_file(saves: UrgalSaveSandbox, filename: String, value: Variant) -> void:
	if value == null:
		if saves.has_file(filename):
			check(DirAccess.remove_absolute(saves.get_file_path(filename)) == OK, "remove disposable " + filename)
	else:
		var bytes: PackedByteArray = value if value is PackedByteArray else value.to_utf8_buffer()
		check(saves.write_bytes_atomic(filename, bytes) == OK, "write disposable " + filename)


func _check_cold(host: UrgalLauncher, game: String, saves: UrgalSaveSandbox, json: Variant, ini: Variant,
		expected: Dictionary, label: String) -> void:
	_set_saved_file(saves, JSON_NAME, json)
	_set_saved_file(saves, INI_NAME, ini)
	var before_json := saves.read_bytes(JSON_NAME)
	var before_ini := saves.read_bytes(INI_NAME)
	var p := await _boot(host, game)
	if p != null:
		check(p.config_state.to_dict() == expected, label + " exact live config")
		check(p.saves.read_bytes(JSON_NAME) == before_json and p.saves.read_bytes(INI_NAME) == before_ini,
			label + " read-only recovery never rewrites either private file")
	await _stop(host)


func _blocked(saves: UrgalSaveSandbox, name: String) -> String:
	var folder := saves.get_file_path(name)
	check(DirAccess.make_dir_absolute(folder) == OK, "prepare unreplaceable " + name)
	var sentinel := folder.path_join("keep")
	var file := FileAccess.open(sentinel, FileAccess.WRITE)
	file.store_string("independent sentinel")
	file.close()
	return sentinel


func _write_failure_controls(root_dir: String, want: Dictionary) -> void:
	for blocked_name: String in [INI_NAME, JSON_NAME]:
		var saves := UrgalSaveSandbox.new()
		check(saves.configure(blocked_name.get_basename(), root_dir) == OK, "generated failure profile")
		var keep := _blocked(saves, blocked_name)
		var cfg := HyConfigState.new()
		cfg.from_dict(want)
		# The writer must not advertise successful pair persistence if either
		# atomic destination failed. The other usable file can still recover.
		check(cfg.save_to_sandbox(saves) != OK and FileAccess.get_file_as_string(keep) == "independent sentinel",
			" truthful independent failure " + blocked_name)
		var restored := HyConfigState.new()
		check(restored.load_from_sandbox(saves) and restored.to_dict() == want,
			"surviving real saved representation recovers after " + blocked_name)


func _run() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60
	var temp := DirAccess.create_temp("urgal-hy-config-recovery")
	var base := temp.get_current_dir()
	var game := base.path_join("game")
	Fixture._make_title_offer_fixture(game, true, false, 0, false, true, "", "", -1, {}, "identity_open")
	var original := HyConfigState.new()
	original.auto_delay = 1100
	original.bgm_vol = 77
	var install_ini := original.to_sr_ini()
	var stream := FileAccess.open(game.path_join(INI_NAME), FileAccess.WRITE)
	stream.store_string(install_ini)
	stream.close()
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = base.path_join("saves")
	root.add_child(host)
	var p := await _boot(host, game)
	if p == null:
		host.free()
		quit(1)
		return
	check(p.config_state.to_dict() == original.to_dict(), "initial ordinary installation values")
	_click(p, p.surface_renderer.title_rect("config").get_center())
	if not check(await _wait_state(p, p.AppState.CONFIG_MENU), "actual ordinary Option"):
		host.free()
		quit(1)
		return
	var layout := p.system_ui_renderer.config_layout
	for id: String in ["fps_30", "fx_simple", "place_off", "auto_adv_on", "auto_free_on", "rank_hard", "word_hiqual", "anime_off", "timing_timer"]:
		_click(p, layout.rect(id).get_center())
	for id: String in ["bgm_vol", "voice_vol", "se_vol", "rear_vol", "text_speed", "mes_alpha", "auto_delay", "main_vol", "key_vol"]:
		_click(p, layout.rect(id).get_center())
	var wanted := p.config_state.to_dict()
	check(wanted.rank == 2 and wanted.anime_on == 0 and wanted.timing_mode == 1 and wanted.fps_mode == 2
		and wanted.effect_mode == 1 and wanted.place_show == 0 and wanted.auto_adv == 1 and wanted.auto_free == 1
		and wanted.word_mode == 1 and wanted.auto_delay_ms == 2500 and wanted.text_speed == 50
		and wanted.bgm_vol != original.bgm_vol and wanted.mes_alpha != original.mes_alpha,
		"actual Option controls change independent settings")
	_click(p, layout.rect("cfg_exit").get_center())
	check(await _wait_state(p, p.AppState.TITLE), "actual ordinary Option exit")
	var saves := p.saves
	var json := saves.read_bytes(JSON_NAME)
	var ini := saves.read_bytes(INI_NAME)
	var mirror := HyConfigState.new()
	mirror.from_sr_ini(ini.get_string_from_ascii())
	var json_mirror := HyConfigState.new()
	var parsed: Variant = JSON.parse_string(json.get_string_from_utf8())
	if parsed is Dictionary:
		json_mirror.from_dict(parsed)
	check(parsed is Dictionary and json_mirror.to_dict() == wanted and mirror.to_dict() == wanted,
		"actual ordinary exit writes both exact representations")
	await _stop(host)
	await _check_cold(host, game, saves, json, install_ini, wanted, "valid primary wins stale local mirror")
	for case: Array in [["missing", null], ["invalid syntax", "{"], ["non-object", "[]"], ["unknown object", "{}"],
			["bad known type", "{\"rank\":\"other\"}"], ["bad enum", "{\"rank\":7}"]]:
		await _check_cold(host, game, saves, case[1], ini, wanted, case[0] + " primary recovers local mirror")
	var legacy_ini := ini.get_string_from_ascii().replace("MusicWordMode=HighQuality", "MusicWordMode=High") \
		.replace("AutoSkipWait=2500", "AutoSkipWait=37")
	var legacy := wanted.duplicate()
	legacy.auto_delay_ms = 37
	await _check_cold(host, game, saves, null, legacy_ini, legacy, "local legacy native High/literal milliseconds")
	legacy_ini = legacy_ini.replace("MusicWordMode=High", "MusicWordMode=OFF").replace("UserTextSpeed=50", "UserTextSpeed=$32")
	legacy.word_mode = 2
	await _check_cold(host, game, saves, null, legacy_ini, legacy, "local native hexadecimal text and legacy OFF")
	var partial := HyConfigState.new()
	partial.from_dict({"auto_delay": 37, "rank": 0})
	await _check_cold(host, game, saves, "{\"auto_delay\":37,\"rank\":0}", ini, partial.to_dict(), "valid old partial JSON remains authoritative")
	await _check_cold(host, game, saves, "{\"auto_delay\":\"37\",\"rank\":\"0\"}", ini, partial.to_dict(), "valid old numeric string JSON remains authoritative")
	await _check_cold(host, game, saves, null, null, original.to_dict(), "absent local representations use installation")
	await _check_cold(host, game, saves, "[]", "invalid private INI", original.to_dict(), "unusable local representations use installation")
	await _check_cold(host, game, saves, "[]", "[SR]\r\nVolumeBGM=invalid\r\nMusicAnime=OFF\r\n", original.to_dict(), "damaged mirror is not partially applied")
	await _check_cold(host, game, saves, "[]", "[SR]\r\nMusicAnime=OFF\r\nVolumeBGM\r\n", original.to_dict(), "damaged recognized line is not silently discarded")
	var nul := json.duplicate()
	nul.append(0)
	await _check_cold(host, game, saves, nul, ini, wanted, "embedded NUL primary refuses")
	await _check_cold(host, game, saves, "x".repeat(65537), ini, wanted, "bounded oversized primary refuses")
	_write_failure_controls(base.path_join("failures"), wanted)
	check(FileAccess.get_file_as_string(game.path_join(INI_NAME)) == install_ini, "installed INI never changed")
	host.free()
	print("HY_CONFIG_RECOVERY failures=", failures)
	quit(0 if failures == 0 else 1)
