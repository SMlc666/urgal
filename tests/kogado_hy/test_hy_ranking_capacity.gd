extends SceneTree
## Ordinary generated Free Play and local Ranking against a full native
## score bank. The fixture authors its own save, chart and silent waveform.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Ranking := preload("res://tests/kogado_hy/test_hy_local_ranking.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const LAST_SCORE := 0x418 + 255 * 16 # native Normal bank, last (SR02) slot
const NOTE := 22050
const ORIGINAL_CARD := Color8(25, 50, 175)
const NEW_CARD := Color8(60, 150, 80)
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_RANK_CAPACITY_FAIL ", label)
	return ok


func _native_full_table() -> PackedByteArray:
	var raw := PackedByteArray()
	raw.resize(0x3470 + 8)
	raw.encode_u32(0x3470, 8)
	raw[0x3459] = 1
	raw[0x345a] = 1
	for slot in range(256):
		var code := ("A%03d" % slot if slot < 255 else "SR02").to_ascii_buffer()
		for j in 4:
			raw[0x18 + slot * 4 + j] = code[j]
		for bank in 3:
			var at := 0x418 + bank * 0x1000 + slot * 16
			raw.encode_u32(at, (1 if bank == 0 else 0) if slot == 255 else 1000 + bank * 256 + slot)
			for j in 8:
				raw[at + 4 + j] = (slot + bank * 13 + j) % 256
			for j in 4:
				raw[at + 12 + j] = 65 + (slot + j + bank) % 26
	return raw


func _fixture(game: String) -> void:
	Fixture._make_title_offer_fixture(game, true, false, 0, false, true, "live", "", -1, {}, "identity_ranking")
	var ini := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	ini.store_string("[SR]\nMusicTimingMode=Timer\nMusicRankMode=Normal\nMusicAutoMode=NoAuto\nVolumeMainPlay=0\nVolumeKeyboard=0\n")
	ini.close()
	# A single generated note at 250 ms and an independently silent track.
	# The real controller decides completion after its ordinary post-roll.
	var bytes := "524946460000000057415645666d74201000000001000100401f0000803e0000020010006461746100000000".hex_decode()
	bytes.resize(44 + 4 * 8000 * 2)
	bytes.encode_u32(4, bytes.size() - 8)
	bytes.encode_u32(40, bytes.size() - 44)
	for code: String in ["SR01", "SR02"]:
		var dir := game.path_join("Song").path_join(code)
		Ranking._pack(dir.path_join("Song.pak"), {
			"songtitle": UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer(),
			"song": ("%d,0.25,key1,d" % NOTE).to_ascii_buffer(),
			"songbg": UrgalSurface.new(640, 300, Color8(55, 70, 85)).image.save_png_to_buffer(),
			"SONG.ID": ("Ver1.02\r\n%s\r\n-\r\n-\r\n-\r\n-\r\n-\r\n-\r\n" % code).to_ascii_buffer(),
			"songname.png": UrgalSurface.new(172, 32, ORIGINAL_CARD if code == "SR02" else NEW_CARD).image.save_png_to_buffer()})
		Fixture._write_pack(dir.path_join("Key.pak"), "key1", Fixture._generated_rhythm_adp(2))
		var track := FileAccess.open(dir.path_join("song.adp"), FileAccess.WRITE)
		track.store_buffer(bytes)
		track.close()


func _click(p: KogadoHyMainPlayer, logical: Vector2i) -> void:
	var fb := p.framebuffer
	var rect := fb.get_global_rect()
	var scale_factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var pos := rect.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale_factor
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = pos
		root.push_input(event, true)


func _field(p: KogadoHyMainPlayer, id: String) -> void:
	_click(p, p.extra_ui_renderer.component_rect("TSongSelectMenu", id).get_center())


func _key() -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_D
		event.physical_keycode = KEY_D
		event.unicode = 100
		event.pressed = down
		root.push_input(event, true)


func _wait_state(p: KogadoHyMainPlayer, state: int) -> bool:
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end:
		if p.app_state == state and not p._page_wipe.active():
			return true
		await process_frame
	return false


func _one(game: String, save_dir: String, existing: bool) -> void:
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = save_dir
	root.add_child(host)
	if not check(host.boot_game_dir(game).ok, "ordinary seed boot"):
		host.free()
		return
	var p := host.active_player as KogadoHyMainPlayer
	var raw := _native_full_table()
	var blob := "SR10".to_ascii_buffer()
	blob.resize(8)
	blob.encode_u32(4, raw.size())
	blob.append_array(p.engine.codec.call("range_encode", raw))
	check(p.saves.write_bytes_atomic("SRSys.sav", blob) == OK, "authored full native save")
	host.stop_game()
	await process_frame
	if not check(host.boot_game_dir(game).ok, "ordinary cold boot of full native save"):
		host.free()
		return
	p = host.active_player as KogadoHyMainPlayer
	if not check(p.system_data.high_scores.size() == 256 and p.system_data.get_song_high_score("SR02", 1) == 1
			and not p.system_data.high_scores.has("SR01") and await _wait_state(p, p.AppState.TITLE),
			"ordinary cold boot owns exactly full table and initial title"):
		host.free()
		return
	_click(p, p.surface_renderer.title_rect("free_play").get_center())
	if not check(await _wait_state(p, p.AppState.SONG_SELECT), "ordinary Free Play selection"):
		host.free()
		return
	if existing:
		_field(p, "BtnNext")
	var code := "SR02" if existing else "SR01"
	if not check(p.selected_song_code() == code, "ordinary selected " + code):
		host.free()
		return
	_field(p, "BtnPlay")
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end and not p._performance.can_judge() and p._performance.error.is_empty():
		await process_frame
	if not check(p.app_state == p.AppState.MUSICU and p._performance.can_judge()
			and p.config_state.timing_mode == 1 and not p.engine.musicu.full_auto, "actual manual Timer performance " + code):
		host.free()
		return
	p.set_process(false)
	var chart := p.engine.musicu
	var delivered: Array[Dictionary] = []
	p._performance.result_delivered.connect(func(_id: int, _chart: HyMusicuController, result: Dictionary): delivered.append(result))
	check(chart.current_pcm_pos <= NOTE, "ordinary note ahead of admitted clock")
	p._process(float(NOTE - chart.current_pcm_pos) / HyMusicuController.AUDIO_UNITS_PER_SEC)
	_key()
	check(chart.score == 35 and chart.last_judgment == HyMusicuController.Judgment.GREAT, "actual D key GREAT " + code)
	p._process(float(chart.duration_pcm - chart.current_pcm_pos) / HyMusicuController.AUDIO_UNITS_PER_SEC + 0.01)
	check(p.app_state == p.AppState.SONG_SELECT and p.selected_song_code() == code and delivered.size() == 1
		and delivered[0].score == 35 and not delivered[0].aborted and not p.audio_mgr.bgm_player.playing,
		"natural result returns once with actual score " + code)
	var expected := raw.duplicate()
	if existing:
		expected.encode_u32(LAST_SCORE, 35)
	var saved := p.saves.read_bytes("SRSys.sav")
	var decoded: PackedByteArray = p.engine.codec.call("range_decode", saved.slice(8), saved.decode_u32(4))
	check(decoded == expected, "all 256 original code/record bytes preserved except admitted score " + code)
	check(existing or saved == blob, "full-table new score leaves original file byte identical")
	check(p.system_data.high_scores.size() == 256 and not p.system_data.high_scores.has("SR01") and not p.system_data.dirty,
		"full table never grows or acquires an unsaveable record")
	var cold := HySystemData.new()
	check(cold.load_from_sandbox(p.engine.codec, p.saves) and cold.high_scores.size() == 256
		and not cold.high_scores.has("SR01") and cold.get_song_high_score("SR02", 1) == (35 if existing else 1),
		"cold reload retains all owned scores " + code)
	# Force a malformed oversized dictionary through the serializer itself;
	# no API insertion or ordinary game mutates this scratch clone.
	if existing:
		check(not cold.record_song_score("SR02", 1, 35) and not cold.dirty, "equal existing score stays clean at capacity")
		var below := HySystemData.new()
		check(below.load_from_sandbox(p.engine.codec, p.saves), "independent capacity boundary clone")
		below.high_scores.erase("A254")
		below.rank_metadata.erase("A254")
		check(below.high_scores.size() == 255 and below.record_song_score("SR01", 1, 35)
			and below.high_scores.size() == 256 and below.dirty, "255 to 256 accepts new identity")
		var boundary := HySaveFormat.build_srsys(p.engine.codec, below.unlocked_cgs, below.sys_global_flags,
			below.read_intervals, below.unlocked_bgm, below.high_scores, below.rank_metadata)
		var parsed := HySaveFormat.parse_srsys(p.engine.codec, boundary)
		check(parsed.get("ok", false) and parsed.high_scores == below.high_scores, "exact-capacity dictionary roundtrips both new and existing")
		cold.high_scores["SR01"] = [0, 35, 0]
		cold.dirty = true
		check(cold.save_to_sandbox(p.engine.codec, p.saves) == ERR_INVALID_DATA and cold.dirty
			and p.saves.read_bytes("SRSys.sav") == saved, "oversized serializer refuses without replacing valid file")
	p.set_process(true)
	_field(p, "BtnExit")
	if not check(await _wait_state(p, p.AppState.TITLE), "ordinary selector exit"):
		host.free()
		return
	_click(p, p.surface_renderer.title_rect("ranking").get_center())
	if check(await _wait_state(p, p.AppState.RANKING_MENU), "ordinary Ranking entry after natural Play"):
		var menu := p.extra_ui_renderer.ranking
		var song := menu.tree.rect("PanelSong0").position
		var score := menu.tree.rect("NumScore0").position
		var img := p.framebuffer.surface.image
		check(menu.page_count == 1 and img.get_pixelv(song) == ORIGINAL_CARD
			and img.get_pixelv(score + Vector2i(8 * 17, 0)) == Ranking._color(33 + (5 if existing else 1)),
			"ordinary Ranking displays retained SR02 and exact last score digit " + code)
		check(img.get_pixelv(menu.tree.rect("PanelBase1").position) == Ranking.PAPER, "no fabricated second visible score row")
	host.stop_game()
	host.queue_free()
	await process_frame


func _run() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60
	var temp := DirAccess.create_temp("urgal-hy-rank-capacity")
	var game := temp.get_current_dir().path_join("game")
	_fixture(game)
	await _one(game, temp.get_current_dir().path_join("new"), false)
	await _one(game, temp.get_current_dir().path_join("existing"), true)
	print("HY_RANK_CAPACITY failures=", failures)
	quit(0 if failures == 0 else 1)
