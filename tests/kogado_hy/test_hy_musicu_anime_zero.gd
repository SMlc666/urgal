extends SceneTree
## Ordinary generated Urgal launcher, real Config and Play/Story controls,
## actual silent owned transport. No original archive, media or song content.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Choices := preload("res://tests/kogado_hy/fixture_owned_choice.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const Session := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
const BG := Color8(29, 61, 91)
const BG_INIT := Color8(81, 42, 112)
const BG_MID := Color8(126, 94, 35)
const BG_CUT := Color8(22, 122, 126)
const RED := Color8(211, 36, 41)
const BLUE := Color8(19, 81, 229)
const GREEN := Color8(41, 179, 66)
const YELLOW := Color8(217, 203, 41)
const PURPLE := Color8(173, 59, 191)
const DT := 1.0 / 30.0
const FIRST_NOTE := 882000
const STATIC := "[Load]\nBGPIC,0,songbg.jpg\n[Init]\nT0,BGPIC,0,0\n[Before]\n[Perform]\n[After]\n"
const LOAD_PICS := "BGPIC,7,bg_init.png\nBGPIC,1,bg_mid.png\nBGPIC,2,bg_cut.png\nBGPIC,31,bg_cut.png\n"
const INIT_PICS := "T0,BGPIC,1,0\nT0,BGPIC,7,0\n"
const LOAD_CHARS := "CHAR00,0,red.png,Off,0\nCHAR00,1,green.png,Off,0\nCHAR01,0,blue.png,Off,0\nCHAR02,0,yellow.png,Off,0\nCHAR03,0,purple.png,Off,0\n"
const INIT_CHARS := "T0,CHAR00,0\nT0,POS00,120,90,\nT0,CHAR01,0\nT0,POS01,140,90,0\nT0,CHAR02,0\nT0,POS02,575,203,0\nT0,CHAR03,0\n"
const PERFORM := "T0,CHAR00,1\nT0,POS00,300,80,0\nT0,POS01,-1,90,0\nT0,POS03,350,110,0\nT0,POS04,40,50,0\nT0,CHAR04,0\n"
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_ANIME_ZERO_FAIL ", label)
	return ok


func hash_bytes(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()


func _silent_wav(samples: int) -> PackedByteArray:
	var data := "524946460000000057415645666d74201000000001000100401f0000803e0000020010006461746100000000".hex_decode()
	data.resize(44 + samples * 2)
	data.encode_u32(4, data.size() - 8)
	data.encode_u32(40, samples * 2)
	return data


func _program(variant: String) -> String:
	if variant == "absent":
		return ""
	if variant == "static":
		return STATIC
	var dynamic := STATIC.replace("[Init]", LOAD_CHARS + "[Init]").replace("[Before]", INIT_CHARS + "[Before]") \
		.replace("[After]", PERFORM + "[After]")
	var cuts := dynamic.replace("[Init]", LOAD_PICS + "[Init]") \
		.replace("T0,BGPIC,0,0\n", "T0,BGPIC,0,0\n" + INIT_PICS) \
		.replace("[Perform]\n", "[Perform]\nT0,BGPIC,1,0\n").replace("[After]", "T0,BGPIC,2,0\nT0,BGPIC,31,0\n[After]")
	match variant:
		"bg_cuts": return cuts
		"bg_only": return STATIC.replace("[Init]", LOAD_PICS + "[Init]") \
			.replace("[Before]", INIT_PICS + "[Before]").replace("[After]", "T0,BGPIC,31,0\n[After]")
		"bg_limit":
			var program := "[Load]\n"
			for i in 32:
				program += "BGPIC,%d,bg-%02d.png\n" % [i, i]
			return program + "[Init]\nT0,BGPIC,31,0\n[Before]\n[Perform]\n[After]\n"
		"bg_duplicate": return cuts.replace("[Init]", "BGPIC,7,bg_mid.png\n[Init]")
		"bg_bad_id": return cuts.replace("BGPIC,31,bg_cut.png", "BGPIC,32,bg_cut.png")
		"bg_bad_select": return cuts.replace("T0,BGPIC,31,0", "T0,BGPIC,32,0")
		"bg_missing_ref": return cuts.replace("T0,BGPIC,31,0", "T0,BGPIC,30,0")
		"bg_missing_init": return cuts.replace("T0,BGPIC,7,0", "T0,BGPIC,30,0")
		"bg_bad_path": return cuts.replace("bg_init.png", "../bg_init.png")
		"bg_missing_asset": return cuts.replace("bg_init.png", "missing.png")
		"bg_bad_size": return cuts.replace("bg_init.png", "red.png")
		"bg_fade": return cuts.replace("T0,BGPIC,31,0", "T0,BGPIC,31,1")
		"bg_no_init": return cuts.replace("T0,BGPIC,0,0\n" + INIT_PICS, "")
		"nonzero": return dynamic.replace("T0,POS00,300", "T1,POS00,300")
		"before": return dynamic.replace("[Perform]", "T0,POS00,3,4,0\n[Perform]")
		"after": return dynamic + "T0,POS00,3,4,0\n"
		"cerr": return dynamic.replace("[Init]", "CERR00,red.png,Off,0\n[Init]")
		"bg_loop": return dynamic.replace("[Init]", "BGANIM,0,0,1\n[Init]")
		"timed_pos": return dynamic.replace("300,80,0", "300,80,1")
		"duplicate": return dynamic.replace("[Init]", "CHAR00,0,red.png,Off,0\n[Init]")
		"unknown_strip": return dynamic.replace("T0,CHAR00,1", "T0,CHAR00,9")
		"unsafe_name": return dynamic.replace("red.png", "../red.png")
		"unknown_command": return dynamic.replace("[After]", "T0,UNKNOWN,0\n[After]")
		"wrong_sections": return dynamic.replace("[Before]", "[After]")
		"record_budget": return dynamic.replace("[After]", "T0,POS00,120,90,0\n".repeat(520) + "[After]")
		"byte_budget": return "//" + "x".repeat(65536) + "\n" + dynamic
	return dynamic


func _make_game(game: String, variant: String, story: bool, second_static := false) -> void:
	Fixture._make_title_offer_fixture(game, true, false, 0, false, true, "live", "", -1, {
		"SongSheet": UrgalSurface.new(486, 180, Color8(103, 138, 154)).image.save_png_to_buffer()
	}, "identity_open")
	if story:
		# Start at an authored ordinary click wait then enter actual 0x7C
		# for mode 1 (Event.pak). The VM owns the same request until result.
		var body := PackedByteArray([1,0,1,0,0,0,0x40,0,0x49,0,
			1,0,101,0,0,0,0x7c,0,0x02,0,0x42,0,1,0,2,0,0,0,0x40,0,0x49,0,0x0f,0])
		Fixture._write_pack(game.path_join("Script.pak"), "a01",
			Choices._script_image(body, ["Ready for rehearsal.", "Rehearsal is finished."]))
	var ini := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	ini.store_string("[SR]\nMusicTimingMode=Timer\nMusicRankMode=Normal\nMusicAutoMode=NoAuto\nAvgAutoMode=NoAuto\nVolumeMainPlay=0\nVolumeKeyboard=0\nUserTextSpeed=0\n")
	ini.close()
	var bg := UrgalSurface.new(640, 300, BG).image.save_png_to_buffer()
	var red := UrgalSurface.new(64, 192 if variant == "multicell" else 96,
		Color(RED.r, RED.g, RED.b, 0.5) if variant == "alpha" else
		(Color8(RED.r8, RED.g8, RED.b8, 254) if variant == "near_alpha" else RED))
	var entries := {"songtitle": UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer(),
		"song": ("%d,10,key1,d\n1764000,20,key1,d" % FIRST_NOTE).to_ascii_buffer(),
		"songbg": bg, "songbg.jpg": bg, "red.png": red.image.save_png_to_buffer(),
		"bg_init.png": UrgalSurface.new(640, 300, BG_INIT).image.save_png_to_buffer(),
		"bg_mid.png": UrgalSurface.new(640, 300, BG_MID).image.save_png_to_buffer(),
		"bg_cut.png": UrgalSurface.new(640, 300, BG_CUT).image.save_png_to_buffer(),
		"blue.png": UrgalSurface.new(64, 96, BLUE).image.save_png_to_buffer(),
		"green.png": UrgalSurface.new(64, 96, GREEN).image.save_png_to_buffer(),
		"yellow.png": UrgalSurface.new(64, 96, YELLOW).image.save_png_to_buffer(),
		"purple.png": UrgalSurface.new(64, 96, PURPLE).image.save_png_to_buffer()}
	if variant == "bg_limit":
		for i in 32:
			entries["bg-%02d.png" % i] = UrgalSurface.new(640, 300, Color8(30 + i, 60, 100)).image.save_png_to_buffer()
	if variant != "absent":
		var program := _program(variant).to_ascii_buffer()
		if variant == "encoding":
			program.append(0x81) # Truncated CP932 lead byte.
		elif variant == "embedded_nul":
			program.insert(8, 0)
		elif variant == "cp932_comment":
			# Valid CP932 bytes in a stripped comment; script headings
			# and filenames remain the exact supported ASCII grammar.
			program = "2f2f 95b6 8e9a 0d0a".replace(" ", "").hex_decode() + program
		entries["Anime.txt"] = program
	for directory in [game.path_join("Song/SR01"), game.path_join("Song/SR02")]:
		var pack_entries := entries
		if second_static and directory.ends_with("/SR02"):
			pack_entries = entries.duplicate()
			pack_entries["Anime.txt"] = STATIC.to_ascii_buffer()
		Fixture._write_pack_entries(directory.path_join("Song.pak"), pack_entries)
		if story:
			Fixture._write_pack_entries(directory.path_join("Event.pak"), entries)
		# The Key.pak decoder accepts ADP. Two generated samples, keyboard
		# gain zero; no musical sample or chart reconstruction.
		Fixture._write_pack(directory.path_join("Key.pak"), "key1", Fixture._generated_rhythm_adp(2))
		var track := FileAccess.open(directory.path_join("song.adp"), FileAccess.WRITE)
		track.store_buffer(_silent_wav(240000))
		track.close()


func _await_offer(session: Session, action: String) -> Dictionary:
	var end := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < end:
		var offer := session.observe()
		if offer.get("candidates", PackedStringArray()).has(action):
			return offer
		await process_frame
	return {}


func _key(code: Key, symbol := "") -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		if not symbol.is_empty():
			event.unicode = symbol.unicode_at(0)
		root.push_input(event, true)


func _click(fb: UrgalFramebuffer, logical: Vector2i) -> void:
	var area := fb.get_global_rect()
	var scale_factor := minf(area.size.x / 640.0, area.size.y / 480.0)
	var pos := area.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - Vector2(320, 240)) * scale_factor
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = pos
		root.push_input(event, true)


func _set_option(session: Session, p: KogadoHyMainPlayer, enabled: bool) -> bool:
	var offer := await _await_offer(session, "config")
	if offer.is_empty():
		return check(false, "ordinary Config offer")
	var opened := await session.submit(offer.ticket, "config")
	if not check(opened.get("kind") == "action" and p.app_state == p.AppState.CONFIG_MENU, "ordinary Config owner"):
		return false
	var layout := p.system_ui_renderer.config_layout
	# Exercise the real option twice when turning back on, not a direct
	# config-state write. Both are authored DFM control rectangles.
	_click(p.framebuffer, layout.rect("anime_off").get_center())
	if not check(p.config_state.anime_on == 0, "ordinary Animation OFF"):
		return false
	if enabled:
		_click(p.framebuffer, layout.rect("anime_on").get_center())
		if not check(p.config_state.anime_on == 1, "ordinary Animation ON"):
			return false
	offer = await _await_offer(session, "config_exit")
	if offer.is_empty():
		return check(false, "ordinary Config exit offer")
	var closed := await session.submit(offer.ticket, "config_exit")
	return check(closed.get("kind") == "action" and p.app_state == p.AppState.TITLE
		and p.config_state.anime_on == int(enabled), "ordinary Config persists option")


func _top_checks(p: KogadoHyMainPlayer, variant: String, enabled: bool, label: String) -> void:
	var img := p.framebuffer.surface.image
	if variant in ["absent", "static"]:
		check(img.get_pixel(120, 90) == BG and img.get_pixel(300, 80) == BG,
			label + " no phantom character for static pack")
		return
	var background := (BG_CUT if enabled else BG_INIT) if variant == "bg_cuts" else BG
	check(img.get_pixel(10, 10) == background and img.get_pixel(639, 299) == background,
		label + " exact current top-plane picture")
	if enabled:
		check(img.get_pixel(121, 91) == background and img.get_pixel(145, 100) == background
			and img.get_pixel(301, 81) == GREEN and img.get_pixel(355, 115) == PURPLE,
			label + " Perform assignments/placement/removal apply")
	else:
		check(img.get_pixel(121, 91) == RED and img.get_pixel(145, 100) == BLUE
			and img.get_pixel(301, 81) == background and img.get_pixel(355, 115) == background,
			label + " OFF retains Init and stable equal-Y slot paint")
	check(img.get_pixel(638, 298) == YELLOW and img.get_pixel(639, 299) == background,
		label + " upper panel bounds, last valid anchor and unpainted edge")
	# Independent exact generated visual oracle: the authored solid
	# rectangles in Y/tie order over the selected complete 640x300 plane.
	var expected := Image.create(640, 300, false, Image.FORMAT_RGBA8)
	expected.fill(background)
	if enabled:
		expected.fill_rect(Rect2i(300, 80, 64, 96), GREEN)
		expected.fill_rect(Rect2i(350, 110, 64, 96), PURPLE)
	else:
		expected.fill_rect(Rect2i(120, 90, 64, 96), RED)
		expected.fill_rect(Rect2i(140, 90, 64, 96), BLUE)
	expected.fill_rect(Rect2i(575, 203, 64, 96), YELLOW)
	# The ordinary generated fixture's independent clef is drawn later
	# and crosses the top panel during GREAT feedback. The source ink
	# is a 14x132 coral rectangle at (4,8) in a green-keyed 64x160
	# source. Derive its exact rectangular upscale boundary from the
	# authored 96x240 component and actual logical phase; don't mask it
	# or use the product's cached sprite/raster as an expected image.
	var phase := p.engine.musicu.clef_phase
	check(phase >= 2 and phase <= 6 and p.musicu_renderer.tree.rect("GClef") == Rect2i(140, 270, 96, 240),
		label + " generated clef uses supported neutral/GREAT scale")
	var scaled := Vector2i(48 + 8 * phase, 120 + 20 * phase)
	var origin := Vector2i(140, 270) + (Vector2i(96, 240) - scaled) / 2
	var low := Vector2i(ceili(4.0 * scaled.x / 64.0), ceili(8.0 * scaled.y / 160.0))
	var high := Vector2i(ceili(18.0 * scaled.x / 64.0), ceili(140.0 * scaled.y / 160.0))
	var ink := Rect2i(origin + low, high - low).intersection(Rect2i(0, 0, 640, 300))
	if ink.has_area():
		expected.fill_rect(ink, Color.CORAL)
	check(img.get_region(Rect2i(0, 0, 640, 300)).get_data() == expected.get_data(),
		label + " entire generated upper plane exact, not only sample points")


func _play_case(game: String, save: String, variant: String, story: bool, enabled: bool, refusal := "") -> Dictionary:
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = save
	root.add_child(host)
	var label := ("story/" if story else "free/") + variant + "/" + str(enabled)
	if not check(host.boot_game_dir(game).ok, label + " ordinary boot"):
		host.free()
		return {}
	var p := host.active_player as KogadoHyMainPlayer
	var session := Session.new(host, Callable(), 10000, false, false, true, false, true, Callable(), Callable(), true)
	if not await _set_option(session, p, enabled):
		host.stop_game()
		host.free()
		return {}
	if story:
		var offer := await _await_offer(session, "start")
		var result := await session.submit(offer.get("ticket"), "start") if not offer.is_empty() else {}
		check(result.get("kind") == "action" and result.get("state") == {"scene": "story_wait"}, label + " ordinary Start")
		_key(KEY_ENTER)
	else:
		var offer := await _await_offer(session, "free_play")
		var result := await session.submit(offer.get("ticket"), "free_play") if not offer.is_empty() else {}
		check(result.get("kind") == "action" and p.app_state == p.AppState.SONG_SELECT, label + " ordinary Free Play")
		offer = await _await_offer(session, "play")
		if not refusal.is_empty():
			# Unsupported program must appear through the actual Play
			# control; avoid waiting for an endpoint that cannot exist.
			_click(p.framebuffer, p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
		else:
			result = await session.submit(offer.get("ticket"), "play") if not offer.is_empty() else {}
			check(result.get("kind") == "action" and result.get("state", {}).get("scene") == "rhythm_ready",
				label + " ordinary Play ready")
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end and not p._performance.can_judge() and p._performance.error.is_empty():
		await process_frame
	var output := {}
	if not refusal.is_empty():
		check(p.app_state == p.AppState.MUSICU and p._performance.error == "Song choreography unavailable: " + refusal
			and not p._performance.can_judge() and not p.audio_mgr.bgm_player.playing,
			label + " explicit unsupported program without fake static ready")
		if story:
			check(p.engine.vm.waiting_rhythm, label + " failed dynamic program never invents story result")
		# Actual ordinary desktop failure must not strand a blank Wait
		# or only expose a private error field. The same recovery view
		# used by mobile carries the finite error and a real return action.
		await process_frame
		await process_frame
		var view := p.get_node_or_null("Recovery") as Control
		var reason := view.get_node_or_null("Reason") as Label if view != null else null
		var leave := view.get_node_or_null("Buttons/Return") as Button if view != null else null
		if check(view != null and reason != null and leave != null and view == p._forms.get("_rhythm_recovery_view")
				and reason.is_visible_in_tree() and reason.text == p._performance.error
				and reason.accessibility_name == p._performance.error,
				label + " desktop shows exact current failure reason"):
			check(view.call("public_reason", "Audio unavailable: /private/unknown.bin") == "Song preparation failed",
				label + " unexpected raw path never displayed")
			check(p.get_global_rect().encloses(view.get_global_rect())
				and view.get_global_rect().encloses(reason.get_global_rect())
				and view.get_global_rect().encloses(leave.get_global_rect()) and leave.size.y >= 48,
				label + " usable desktop recovery bounds")
			var request: int = p._performance._request
			p._forms.call("_recover_desktop_rhythm", false, p.get_instance_id(), request - 1)
			check(p.app_state == p.AppState.MUSICU and p._performance._request == request,
				label + " stale desktop failure return refused")
			for down: bool in [true, false]:
				var event := InputEventMouseButton.new()
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = down
				event.position = leave.get_global_rect().get_center()
				root.push_input(event, true)
			await process_frame
			check(p.app_state == (p.AppState.TITLE if story else p.AppState.SONG_SELECT)
				and reason.text.is_empty() and not view.visible and not p.audio_mgr.bgm_player.playing,
				label + " actual desktop recovery return clears old reason without fabricated result")
	else:
		if check(p._performance.can_judge() and p._performance.error.is_empty(), label + " ordinary owned transport"):
			check(p.get_node_or_null("Recovery") == null, label + " no desktop recovery UI during normal Play")
			p.set_process(false)
			check(p._performance._track.data.count(0) == p._performance._track.data.size()
				and p.config_state.timing_mode == 1 and not p.engine.musicu.full_auto,
				label + " authored silent manual Timer mode")
			_top_checks(p, variant, enabled, label)
			var chart := p.engine.musicu
			var initial := p.framebuffer.surface.image.get_data()
			var lower := p.framebuffer.surface.image.get_region(Rect2i(0, 300, 640, 180)).get_data()
			var advance := float(FIRST_NOTE - chart.current_pcm_pos) / HyMusicuController.AUDIO_UNITS_PER_SEC
			p._process(advance)
			_key(KEY_D, "d")
			check(chart.score == 35 and chart.gauge == 21 and chart.notes[0].judged
				and chart.note_visual_y(chart.notes[0]) == 16 and chart.clef_phase == 6,
				label + " unchanged actual GREAT feedback and score")
			var hit := []
			for i in 5:
				_top_checks(p, variant, enabled, label + " bounce " + str(i))
				hit.append(hash_bytes(p.framebuffer.surface.image.get_region(Rect2i(0, 300, 640, 180)).get_data()))
				if i < 4:
					p._process(DT)
			check(chart.note_visual_y(chart.notes[0]) == 0, label + " unchanged bounce endpoint")
			output = {"initial": hash_bytes(initial), "lower": hash_bytes(lower), "hit": hit}
			_key(KEY_ESCAPE)
			check(p.app_state == (p.AppState.AVG if story else p.AppState.SONG_SELECT),
				label + " ordinary abort retires its performance owner")
			if p.musicu_renderer.has_method("begin_anime"):
				check(p.musicu_renderer.get("anime_layer") == null, label + " no old top-plane owner after abort")
	session.detach_story()
	host.stop_game()
	host.queue_free()
	await process_frame
	await create_timer(0.03).timeout
	return output


func _cancel_preparation(game: String, save: String) -> void:
	_make_game(game, "bg_cuts", false, true)
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = save
	root.add_child(host)
	if not check(host.boot_game_dir(game).ok, "ordinary cancellation boot"):
		host.free()
		return
	var p := host.active_player as KogadoHyMainPlayer
	# Generated save control: both selector entries are unlocked. The
	# actual Next/Play/Cancel actions still travel through the form.
	p.system_data.unlocked_bgm.assign([1, 2])
	var session := Session.new(host, Callable(), 12000, false, false, false, false, true)
	var offer := await _await_offer(session, "free_play")
	var result := await session.submit(offer.get("ticket"), "free_play") if not offer.is_empty() else {}
	check(result.get("kind") == "action" and p.selected_song_code() == "SR01", "dynamic selection offered")
	offer = await _await_offer(session, "play")
	check(not offer.is_empty(), "dynamic Play offered")
	_click(p.framebuffer, p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
	var old_request := p._performance._request
	check(p._performance.pending and p.app_state == p.AppState.MUSICU and not p._performance.can_judge(),
		"actual asynchronous dynamic prepare is pending before paint/transport")
	_key(KEY_ESCAPE)
	check(p.app_state == p.AppState.SONG_SELECT and p._performance._request > old_request
		and not p._performance.pending and not p._performance.can_judge(), "ordinary cancel retires pending dynamic owner")
	offer = await _await_offer(session, "next")
	result = await session.submit(offer.get("ticket"), "next") if not offer.is_empty() else {}
	check(result.get("kind") == "action" and p.selected_song_code() == "SR02", "actual Next after cancelling dynamic request")
	offer = await _await_offer(session, "play")
	result = await session.submit(offer.get("ticket"), "play") if not offer.is_empty() else {}
	if check(result.get("kind") == "action" and p._performance.can_judge()
			and p.musicu_song_code == "SR02" and p._performance._request > old_request,
			"new ordinary static Play has independent prepared owner"):
		p.set_process(false)
		_top_checks(p, "static", true, "static owner after stale dynamic cancellation")
		if p.musicu_renderer.has_method("begin_anime"):
			check(p.musicu_renderer.get("anime_layer").status == "static", "stale dynamic layer cannot cross prepared owner")
		_key(KEY_ESCAPE)
	host.stop_game()
	host.queue_free()
	await process_frame
	await create_timer(0.03).timeout


func _run() -> void:
	root.size = Vector2i(640, 480)

	Engine.max_fps = 60
	var temp := DirAccess.create_temp("urgal-generated-anime-zero")
	var base := temp.get_current_dir()
	var outcomes := {}
	for variant: String in ["dynamic", "bg_cuts"]:
		for story: bool in [false, true]:
			var prefix := variant + ("story" if story else "free")
			for enabled: bool in [false, true]:
				var key := prefix + str(enabled)
				var game := base.path_join(key)
				_make_game(game, variant, story)
				outcomes[key] = await _play_case(game, base.path_join(key + "-saves"), variant, story, enabled)
			var a: Dictionary = outcomes[prefix + "false"]
			var b: Dictionary = outcomes[prefix + "true"]
			check(not a.is_empty() and not b.is_empty() and a.initial != b.initial
				and a.lower == b.lower and a.hit == b.hit, "actual ordinary setting changes only top plane " + prefix)
			if variant == "bg_cuts":
				var prior: Dictionary = outcomes["dynamic" + ("story" if story else "free") + "true"]
				check(not prior.is_empty() and not b.is_empty() and prior.lower == b.lower and prior.hit == b.hit,
					"picture cuts do not alter actual lower plane/feedback " + prefix)
	var absent := base.path_join("absent")
	var stat := base.path_join("static")
	_make_game(absent, "absent", false)
	_make_game(stat, "static", false)
	var a := await _play_case(absent, base.path_join("absent-s"), "absent", false, true)
	var b := await _play_case(stat, base.path_join("static-s"), "static", false, true)
	check(not a.is_empty() and a == b, "known static authored BGPIC equals existing absent-program images")
	for case: Array in [["nonzero", "anime_nonzero_timestamp_unimplemented"], ["before", "anime_before_after_unimplemented"],
			["after", "anime_before_after_unimplemented"], ["cerr", "anime_character_reaction_unimplemented"],
			["bg_loop", "anime_background_animation_unimplemented"], ["timed_pos", "anime_character_timed_position_unimplemented"],
			["duplicate", "anime_duplicate_strip"], ["unknown_strip", "anime_undeclared_strip"],
			["multicell", "anime_character_multicell_unimplemented"], ["alpha", "anime_character_alpha_unimplemented"],
			["near_alpha", "anime_character_alpha_unimplemented"],
			["encoding", "anime_program_encoding"], ["embedded_nul", "anime_program_encoding"],
			["unsafe_name", "anime_character_strip_unimplemented"], ["unknown_command", "anime_phase_command_unimplemented"],
			["wrong_sections", "anime_section_order"], ["record_budget", "anime_program_bounds"],
			["byte_budget", "anime_program_unreadable"], ["bg_duplicate", "anime_duplicate_picture"],
		["bg_bad_id", "anime_background_unimplemented"], ["bg_bad_select", "anime_background_unimplemented"],
		["bg_missing_ref", "anime_undeclared_picture"], ["bg_missing_init", "anime_undeclared_picture"],
		["bg_bad_path", "anime_background_unimplemented"], ["bg_missing_asset", "anime_picture_unavailable"],
		["bg_bad_size", "anime_picture_unavailable"], ["bg_fade", "anime_background_unimplemented"],
		["bg_no_init", "anime_background_unimplemented"]]:
		var game := base.path_join(case[0])
		_make_game(game, case[0], false)
		var renderer := HyMusicuRenderer.new()
		var codec: Object = ClassDB.instantiate("UrgalHyCodec")
		check(not renderer.load_song_visuals(game.path_join("Song/SR01/Song.pak"), codec)
			and renderer.has_method("anime_error") and renderer.call("anime_error") == case[1],
			"bounded parser refuses " + case[0])
		if case[0] in ["nonzero", "bg_fade"]:
			await _play_case(game, base.path_join("unsupported-" + case[0] + "-s"), case[0], false, case[0] == "bg_fade", case[1])
	# Pure picture program (no characters), final Init cut, alias reuse,
	# one-shot Perform, and new owner reset from its initial picture.
	var picture_game := base.path_join("picture-only")
	_make_game(picture_game, "bg_only", false)
	var pict := HyMusicuRenderer.new()
	var picture_codec: Object = ClassDB.instantiate("UrgalHyCodec")
	if check(pict.load_song_visuals(picture_game.path_join("Song/SR01/Song.pak"), picture_codec),
			"pure zero-time picture cut program loads"):
		var backgrounds: Dictionary = pict.anime_layer.get("_backgrounds")
		check(backgrounds.size() == 5 and backgrounds[2] == backgrounds[31], "repeated picture name shares immutable backing")
		pict.begin_anime(true)
		check(pict.song_bg_surface.image.get_pixel(0,0) == BG_INIT, "ordered Init cuts retain last selected picture")
		pict.begin_anime_perform()
		pict.begin_anime_perform()
		check(pict.song_bg_surface.image.get_pixel(0,0) == BG_CUT, "Perform cut delivered once with animation enabled")
		pict.begin_anime(false)
		pict.begin_anime_perform()
		check(pict.song_bg_surface.image.get_pixel(0,0) == BG_INIT, "fresh owner/disabled Perform retains Init picture")
	var limit_game := base.path_join("picture-bound")
	_make_game(limit_game, "bg_limit", false)
	var limit := HyMusicuRenderer.new()
	if check(limit.load_song_visuals(limit_game.path_join("Song/SR01/Song.pak"), picture_codec),
			"all 32 native picture IDs independently load"):
		var backgrounds: Dictionary = limit.anime_layer.get("_backgrounds")
		var unique := {}
		var decoded := 0
		for id: int in backgrounds:
			var backing: UrgalSurface = backgrounds[id]
			unique[backing.get_instance_id()] = true
			decoded += backing.image.get_width() * backing.image.get_height() * 4
			check(backing.image.get_pixel(639,299) == Color8(30 + id, 60, 100), "native picture ID owns exact backing " + str(id))
		check(unique.size() == 32 and decoded == 32 * 640 * 300 * 4
			and limit.song_bg_surface.image.get_pixel(0,0) == Color8(61,60,100), "bounded 32 independent decoded backings and exact final selection")
	var cp932_game := base.path_join("cp932")
	_make_game(cp932_game, "cp932_comment", false)
	var cp932_renderer := HyMusicuRenderer.new()
	var cp932_codec: Object = ClassDB.instantiate("UrgalHyCodec")
	check(cp932_renderer.load_song_visuals(cp932_game.path_join("Song/SR01/Song.pak"), cp932_codec),
		"valid CP932 comment is stripped, not treated as invalid program")
	await _cancel_preparation(base.path_join("prepared-cancellation"), base.path_join("prepared-cancellation-saves"))
	var rejected_story := base.path_join("rejected-story")
	_make_game(rejected_story, "before", true)
	await _play_case(rejected_story, base.path_join("rejected-story-s"), "before", true, true, "anime_before_after_unimplemented")
	print("HY_ANIME_ZERO actual ordinary roles=", outcomes.size(), " failures=", failures)
	quit(0 if failures == 0 else 1)
