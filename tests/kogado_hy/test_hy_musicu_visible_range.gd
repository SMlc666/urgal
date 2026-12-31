extends SceneTree
## Ordinary generated Free Play, silent authored tracks. Compare each
## visible chart query against the previous linear rule by row identity.
## Optional timing prints are local evidence, never a CI speed threshold.
const Fixture := preload("res://tests/kogado_hy/test_hy_launcher.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const AHEAD := (486 - 84) * 441
const BEHIND := (84 + 18) * 441
const UNITS := 88200
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures += 1
		printerr("HY_VISIBLE_RANGE_FAIL ", label)
	return ok


func _linear(mc: HyMusicuController, ahead: int, behind: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Dictionary in mc.notes:
		var pos := int(row.pcm_pos)
		if pos >= mc.current_pcm_pos - behind and pos <= mc.current_pcm_pos + ahead:
			out.append(row)
	return out


func _same_rows(a: Array[Dictionary], b: Array[Dictionary]) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if not is_same(a[i], b[i]):
			return false
	return true


func _compare(mc: HyMusicuController, ahead: int, behind: int, label: String) -> void:
	check(_same_rows(mc.get_visible_notes(ahead, behind), _linear(mc, ahead, behind)), label)


func _boundaries() -> void:
	var mc := HyMusicuController.new()
	var chart := PackedStringArray(["1,0,key1,k", "10,0,key1,l"])
	for i in 300:
		chart.append("20,0,key1,%s" % ("dfjk"[i % 4]))
	chart.append("30,0,key1,f")
	check(mc.load_chart_bytes("\n".join(chart).to_ascii_buffer()), "sorted inclusive chord fixture")
	mc.start_session()
	mc.set_clock_pcm(20)
	for limits: Vector2i in [Vector2i(0, 0), Vector2i(10, 10), Vector2i(9, 9), Vector2i(-1, -1), Vector2i(-1, 20), Vector2i(20, -1), Vector2i(100, 100)]:
		_compare(mc, limits.x, limits.y, "exact edges and duplicates %s" % limits)
	var visible := mc.get_visible_notes(0, 0)
	check(visible.size() == 300, "query retains all equal-time rows in draw-list order")
	visible.clear()
	check(mc.notes.size() == 303 and mc.get_visible_notes(0, 0).size() == 300,
		"the shallow view keeps independent outer storage and original row identities")
	mc.set_clock_pcm(1)
	_compare(mc, 0, 0, "direct rewind uses current clock, not a cached viewport")
	mc.reset_play_state()
	_compare(mc, 20, 0, "restart resets visible clock, not ordering")
	# Public ad-hoc fixture arrays were accepted before; replacement and
	# changing the owned chart length cannot silently use a sorted index.
	mc.notes.append({"pcm_pos": 5})
	_compare(mc, 6, 0, "changed chart length retains the linear rule")
	check(mc.load_chart_bytes("1,0,k,d\n2,0,k,d\n12,0,k,d\n12,0,k,d".to_ascii_buffer()), "independent replacement control")
	mc.notes = [{"pcm_pos": 12}, {"pcm_pos": 2}, {"pcm_pos": 12}, {"pcm_pos": 1}]
	_compare(mc, 12, 0, "same-sized explicit unsorted replacement retains its independent order")
	check(not mc.load_chart_bytes("20,0,k,d\n10,0,k,d".to_ascii_buffer()) and mc.get_visible_notes().is_empty(), "bad replacement retires old chart")


func _fixture(game: String, count: int, dense: bool) -> void:
	var art := {"SongSheet": UrgalSurface.new(486, 180, Color8(95, 125, 140)).image.save_png_to_buffer()}
	Fixture._make_title_offer_fixture(game, true, false, 0, false, true, "live", "", -1, art, "identity_open")
	var file := FileAccess.open(game.path_join("SR.ini"), FileAccess.WRITE)
	file.store_string("[SR]\nMusicTimingMode=Timer\nMusicRankMode=Normal\nMusicAutoMode=NoAuto\nVolumeMainPlay=0\nVolumeKeyboard=0\n")
	file.close()
	var rows := PackedStringArray()
	for i in count:
		var pos := 8820 * (i + 1 - int(i % 64 == 1))
		if dense and i < 300:
			pos = 8820
		rows.append("%d,0,key1,%s" % [pos, "dfjkl"[i % 5]])
	var song := game.path_join("Song/SR01")
	Fixture._write_pack_entries(song.path_join("Song.pak"), {
		"songtitle": UrgalSurface.new(46, 66, Color.AQUA).image.save_png_to_buffer(),
		"song": "\n".join(rows).to_ascii_buffer(),
		"songbg": UrgalSurface.new(640, 300, Color8(32, 65, 93)).image.save_png_to_buffer()})
	Fixture._write_pack(song.path_join("Key.pak"), "key1", Fixture._generated_rhythm_adp(2))
	# Every sample is zero; duration covers the entire generated chart.
	var wav := "524946460000000057415645666d74201000000001000100401f0000803e0000020010006461746100000000".hex_decode()
	wav.resize(44 + (ceili(float(count) / 10) + 5) * 8000 * 2)
	wav.encode_u32(4, wav.size() - 8)
	wav.encode_u32(40, wav.size() - 44)
	file = FileAccess.open(song.path_join("song.adp"), FileAccess.WRITE)
	file.store_buffer(wav)
	file.close()


func _click(p: KogadoHyMainPlayer, logical: Vector2i) -> void:
	var rect := p.framebuffer.get_global_rect()
	var factor := minf(rect.size.x / 640.0, rect.size.y / 480.0)
	var pos := rect.get_center() + (Vector2(logical) + Vector2(0.5, 0.5) - Vector2(320, 240)) * factor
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


func _state(p: KogadoHyMainPlayer, state: int) -> bool:
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end:
		if p.app_state == state and not p._page_wipe.active():
			return true
		await process_frame
	return false


func _median(samples: Array[float]) -> float:
	samples.sort()
	return samples[samples.size() / 2]


func _actual(temp: String, count: int, dense: bool, bench: bool) -> String:
	var label := "dense" if dense else str(count)
	var game := temp.path_join("game-" + label)
	_fixture(game, count, dense)
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = temp.path_join("save-" + label)
	root.add_child(host)
	if not check(host.boot_game_dir(game).ok, label + " ordinary boot"):
		host.free()
		return ""
	var p := host.active_player as KogadoHyMainPlayer
	if not check(await _state(p, p.AppState.TITLE), label + " title"):
		host.free()
		return ""
	_click(p, p.surface_renderer.title_rect("free_play").get_center())
	if not check(await _state(p, p.AppState.SONG_SELECT), label + " ordinary selector"):
		host.free()
		return ""
	p.set_process(false)
	_click(p, p.extra_ui_renderer.component_rect("TSongSelectMenu", "BtnPlay").get_center())
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until and not p._performance.can_judge() and p._performance.error.is_empty():
		p._process(1.0 / 30.0)
		await process_frame
	if not check(p.app_state == p.AppState.MUSICU and p._performance.can_judge()
			and p.engine.musicu.notes.size() == count and p.config_state.timing_mode == 1, label + " ordinary owned chart"):
		host.free()
		return ""
	var mc := p.engine.musicu
	check(mc.current_pcm_pos == 0 and mc.score == 0, label + " fresh Timer starts at zero")
	var overlay := p.engine.create_mobile_overlay(p)
	root.add_child(overlay)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	p.framebuffer.perf_sample = true
	var frame_times: Array[float] = []
	var query_times: Array[float] = []
	var frames := 0
	var frame_count := 60 if not dense else 24
	var repeat := 48 if bench else 1
	for i in frame_count:
		var seq := p.framebuffer.perf_submit_sequence
		var start := Time.get_ticks_usec()
		p._process(1.0 / 60.0)
		var elapsed := Time.get_ticks_usec() - start
		check(p.framebuffer.perf_submit_sequence == seq + 1, label + " actual one submitted frame")
		hash.update(p.framebuffer.surface.image.get_data())
		frames += 1
		if i >= 8:
			frame_times.append(float(elapsed))
		if i % 6 == 0:
			_compare(mc, AHEAD, BEHIND, label + " exact ordinary viewport rows")
			var expected_size := _linear(mc, AHEAD, BEHIND).size()
			var total := 0
			start = Time.get_ticks_usec()
			for j in repeat:
				total += mc.get_visible_notes(AHEAD, BEHIND).size()
			query_times.append(float(Time.get_ticks_usec() - start) / repeat)
			check(total == expected_size * repeat, label + " repeated query retains rows")
		if i == 5:
			seq = p.framebuffer.perf_submit_sequence
			_key(KEY_D)
			check(mc.current_pcm_pos == 8820 and mc.notes[0].judged and mc.score == 35
				and mc.note_visual_y(mc.notes[0]) == 16 and p.framebuffer.perf_submit_sequence == seq + 1,
				label + " real D judges first equal-time row and paints hit")
			hash.update(p.framebuffer.surface.image.get_data())
			frames += 1
		if i == 14:
			var before := [mc.current_pcm_pos, mc._visual_tick, p.musicu_anim_tick, mc.score]
			overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
			check(paused and not p.can_process(), label + " ordinary mobile owner suspended")
			await process_frame
			overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
			check(not paused and p.can_process() and before == [mc.current_pcm_pos, mc._visual_tick, p.musicu_anim_tick, mc.score],
				label + " resume preserves chart and visual owner")
	check(mc.current_pcm_pos == frame_count * 1470 and mc._visual_tick == frame_count / 2
		and p.musicu_anim_tick == frame_count / 3 and mc.score == 35, label + " final clock, judgment and independent phases")
	var digest := hash.finish().hex_encode()
	print("HY_VISIBLE_RANGE_FRAMES ", label, " ", frames, " ", digest, " score=", mc.score)
	print("HY_VISIBLE_RANGE_BENCH ", label, " query_us=", _median(query_times), " full_tick_us=", _median(frame_times))
	_key(KEY_ESCAPE)
	check(p.app_state == p.AppState.SONG_SELECT, label + " ordinary abort")
	overlay.retire()
	overlay.queue_free()
	host.stop_game()
	host.queue_free()
	await process_frame
	return digest


func _run() -> void:
	root.size = Vector2i(640, 480)
	Engine.max_fps = 60
	var temp := DirAccess.create_temp("urgal-hy-visible-range")
	_boundaries()
	var bench := "--bench" in OS.get_cmdline_user_args()
	var short := await _actual(temp.get_current_dir(), 256, false, bench)
	var long := await _actual(temp.get_current_dir(), 8192, false, bench)
	check(not short.is_empty() and short == long, "all ordinary short/long frames identical for the same visible chart prefix")
	check(not (await _actual(temp.get_current_dir(), 320, true, bench)).is_empty(), "equal-time dense draw-list case completes")
	await create_timer(0.6).timeout
	print("HY_VISIBLE_RANGE failures=", failures)
	quit(0 if failures == 0 else 1)
