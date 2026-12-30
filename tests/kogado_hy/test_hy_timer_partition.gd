extends SceneTree
## Ordinary generated Free Play with silent PCM and one authored note, near
## the source-backed GREAT/GOOD boundary at exactly two delivered seconds.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const UNITS := 88200
const NOTE := 178215 # 2*88200 + 1815, 50 units outside GREAT.
const ELAPSED := 2 * UNITS
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_TIMER_PARTITION_FAIL ", label)
	return ok


func _fixture(game: String) -> void:
	Fixture._make_title_offer_fixture(game, true, false, 0, false, true, "live", "", -1, {
		"SongSheet": UrgalSurface.new(486, 180, Color8(95, 125, 140)).image.save_png_to_buffer()
	}, "identity_open")
	var file := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	file.store_string("[SR]\nMusicTimingMode=Timer\nMusicRankMode=Normal\nMusicAutoMode=NoAuto\nVolumeMainPlay=0\nVolumeKeyboard=0\n")
	file.close()
	var song := game.path_join("Song/SR01")
	Fixture._write_pack_entries(song.path_join("Song.pak"), {
		"songtitle": UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer(),
		"song": ("%d,2.020578,key1,d" % NOTE).to_ascii_buffer(),
		"songbg": UrgalSurface.new(640, 300, Color8(32, 65, 93)).image.save_png_to_buffer()})
	Fixture._write_pack(song.path_join("Key.pak"), "key1", Fixture._generated_rhythm_adp(2))
	# Long enough that Dummy EOF cannot truncate a measured host delivery;
	# every PCM sample is zero, with no song audio or reconstructive data.
	var wav := "524946460000000057415645666d74201000000001000100401f0000803e0000020010006461746100000000".hex_decode()
	wav.resize(44 + 30 * 8000 * 2)
	wav.encode_u32(4, wav.size() - 8)
	wav.encode_u32(40, wav.size() - 44)
	file = FileAccess.open(song.path_join("song.adp"), FileAccess.WRITE)
	file.store_buffer(wav)
	file.close()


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


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		root.push_input(event, true)


func _wait_state(p: KogadoHyMainPlayer, state: int) -> bool:
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end:
		if p.app_state == state and not p._page_wipe.active():
			return true
		await process_frame
	return false


func _hash(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


func _one(game: String, save_dir: String, mode: String, gaps: Array[float]) -> Dictionary:
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = save_dir
	root.add_child(host)
	if not check(host.boot_game_dir(game).ok, mode + " ordinary boot"):
		host.free()
		return {}
	var p := host.active_player as KogadoHyMainPlayer
	if not check(await _wait_state(p, p.AppState.TITLE), mode + " ordinary title"):
		host.free()
		return {}
	_click(p, p.surface_renderer.title_rect("free_play").get_center())
	if not check(await _wait_state(p, p.AppState.SONG_SELECT), mode + " ordinary Free Play"):
		host.free()
		return {}
	# Only explicit positive host deliveries after actual preparation are
	# counted. This does not manually set note position, judgment or PCM.
	p.set_process(false)
	_click(p, p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until and not p._performance.can_judge() and p._performance.error.is_empty():
		p._process(1.0 / 30.0)
		await process_frame
	if not check(p.app_state == p.AppState.MUSICU and p._performance.can_judge()
			and not p.engine.musicu.full_auto and p.config_state.timing_mode == 1, mode + " real owned Timer Play"):
		host.free()
		return {}
	var mc := p.engine.musicu
	check(mc.current_pcm_pos == 0 and mc._visual_tick == 0 and p.musicu_anim_tick == 0
		and mc.notes.size() == 1 and mc.notes[0].pcm_pos == NOTE and mc.score == 0,
		mode + " fresh session/independent clock zero")
	var overlay: UrgalMobileOverlay = null
	if mode == "144hz":
		overlay = p.engine.create_mobile_overlay(p)
		root.add_child(overlay)
	var i := 0
	for delta in gaps:
		p._process(delta)
		if overlay != null and i == 0:
			# Half-unit Timer remainder belongs to this same track, not to the
			# paused interval. A real overlay pause/resume must not re-seed it.
			var before := [mc.current_pcm_pos, mc._visual_tick, p.musicu_anim_tick]
			overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
			check(paused and not p.can_process(), "actual Timer owner tree suspension")
			await process_frame
			overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
			check(not paused and p.can_process() and before == [mc.current_pcm_pos, mc._visual_tick, p.musicu_anim_tick],
				"paused interval does not advance any owned clock")
		i += 1
	var clock := mc.current_pcm_pos
	check(clock == ELAPSED and mc._visual_tick == 60 and p.musicu_anim_tick == 40
		and mc.score == 0 and not mc.notes[0].judged, mode + " exact chart position after identical elapsed 2s")
	var before_ink := _hash(p.framebuffer.surface.image.get_data())
	p.framebuffer.perf_sample = true # Existing opt-in submission sequence for the actual hit.
	var submitted := p.framebuffer.perf_submit_sequence
	_key(KEY_D)
	check(mc.notes[0].judged and mc.last_judgment == HyMusicuController.Judgment.GOOD
		and mc.score == 8 and mc.gauge == 20 and mc.note_visual_y(mc.notes[0]) == 16 and mc.clef_phase == 4
		and p.framebuffer.perf_submit_sequence == submitted + 1,
		mode + " actual D judges GOOD8 and publishes the ordinary hit")
	var result := {"clock": clock, "score": mc.score, "judgment": mc.last_judgment,
		"visual": mc._visual_tick, "lamp": p.musicu_anim_tick, "before": before_ink,
		"after": _hash(p.framebuffer.surface.image.get_data())}
	print("HY_TIMER_PARTITION_RESULT ", mode, " clock=", clock, " score=", mc.score, " visual=", mc._visual_tick, " lamp=", p.musicu_anim_tick)
	for j in 3:
		p._process(0.0)
	check(mc.current_pcm_pos == clock and mc.score == result.score and mc._visual_tick == result.visual
		and p.musicu_anim_tick == result.lamp, mode + " zero delivery has no clock debt")
	_key(KEY_ESCAPE)
	check(p.app_state == p.AppState.SONG_SELECT, mode + " ordinary abort retires this track")
	if overlay != null:
		overlay.retire()
		overlay.queue_free()
	host.stop_game()
	host.queue_free()
	await process_frame
	return result


func _run() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60
	var temp := DirAccess.create_temp("urgal-hy-timer-partition")
	var game := temp.get_current_dir().path_join("game")
	_fixture(game)
	var single: Array[float] = [2.0]
	var regular: Array[float] = []
	regular.resize(120)
	regular.fill(1.0 / 60.0)
	var high: Array[float] = []
	high.resize(288)
	high.fill(1.0 / 144.0)
	var one := await _one(game, temp.get_current_dir().path_join("one"), "single", single)
	var sixty := await _one(game, temp.get_current_dir().path_join("sixty"), "60hz", regular)
	var faster := await _one(game, temp.get_current_dir().path_join("faster"), "144hz", high)
	check(not one.is_empty() and one == sixty and one == faster,
		"same ordinary Timer state, actual submitted full frames and score across all partitions")
	await create_timer(0.6).timeout # Retire deferred real audio players before runner teardown.
	print("HY_TIMER_PARTITION failures=", failures)
	quit(0 if failures == 0 else 1)
