extends SceneTree
## Port-only authored-resource route. No controller, clock or score writes.
## Results are semantic; framebuffer submit and mixer PCM are not physical output.
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const PROFILE := "res://tools/runtime_compare/profiles/hy_sr_rhythm_port.json"
const S := KogadoHyMainPlayer.AppState
const M := preload("res://engines/kogado_hy/musicu_controller.gd")
const RenderTrace := preload("res://tools/runtime_compare/drivers/hy_rhythm_render_trace.gd")
var _render_trace: RenderTrace
var _host: UrgalLauncher
var _paired_dir := ""
var _paired_open := false


func _initialize() -> void:
	call_deferred("_run")


func _end(stage: String, receipt: Dictionary = {}) -> void:
	if _host != null:
		_host.stop_game()
	print("HY_RHYTHM_PORT=" + (stage if receipt.is_empty() else JSON.stringify(receipt)))
	quit(2 if receipt.is_empty() else 0)


func _run() -> void:
	var profile: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PROFILE))
	_paired_dir = OS.get_environment("URGAL_HY_PAIRED_DIR")
	if not _paired_dir.is_empty() and (not _paired_dir.is_absolute_path()
			or OS.get_environment("URGAL_HY_COMPOSITE_TRACE") != "1"
			or not FileAccess.file_exists(_paired_dir.path_join("launch"))
			or FileAccess.file_exists(_paired_dir.path_join("go"))):
		_end("paired_configuration")
		return
	var game := OS.get_environment("URGAL_PRIVATE_HY_GAME")
	var saves := OS.get_environment("URGAL_PRIVATE_HY_SAVES")
	var dir := DirAccess.open(saves) if saves.is_absolute_path() else null
	if (not game.is_absolute_path() or dir == null or not dir.get_files().is_empty()
			or not dir.get_directories().is_empty()):
		_end("configuration")
		return
	var song_dir := game.path_join("Song").path_join(profile.tag)
	if (FileAccess.get_sha256(song_dir.path_join("Song.pak")) != profile.packed_sha256
			or FileAccess.get_sha256(song_dir.path_join("song.adp")) != profile.track_sha256):
		_end("fixture")
		return

	root.size = Vector2i(640, 480)
	_host = LAUNCHER.instantiate() as UrgalLauncher
	_host.save_root = saves
	root.add_child(_host)
	if not _host.boot_game_dir(game).ok or not _host.active_player is KogadoHyMainPlayer:
		_end("boot")
		return
	var p := _host.active_player as KogadoHyMainPlayer
	var fs := p.framebuffer
	fs.perf_sample = true
	for frame in range(2):
		await process_frame
	var title := p.surface_renderer.title_rect("free_play")
	if (not p.is_title_boot_ready() or not title.has_area()
			or not p.surface_renderer.has_touch_title_action("free_play")
			or p.surface_renderer.hit_test_title(title.get_center()) != "free_play"
			or not _tap(fs, title.get_center())):
		_end("title")
		return

	var deadline := Time.get_ticks_msec() + 12000
	while p.app_state == S.SONG_SELECT and p._page_wipe.active() and Time.get_ticks_msec() < deadline:
		await process_frame
	var extra := p.extra_ui_renderer
	var play := extra.component_rect("TSongSelectMenu", "BtnPlay")
	if (p.app_state != S.SONG_SELECT or not extra.uses_authored_form("TSongSelectMenu")
			or p._page_wipe.active() or p.selected_song_code() != profile.tag
			or not play.has_area() or not extra.song_action_enabled("play")
			or extra.hit_test_song_select(play.get_center()) != "play"):
		_end("selector")
		return
	if not _paired_dir.is_empty() and not await _paired_start(p):
		_end("paired_start_unavailable")
		return
	if (p.config_state.rank != 1 or p.config_state.auto_free != 0 or p.config_state.timing_mode != 0
			or not _tap(fs, play.get_center()) or p.app_state != S.MUSICU):
		_end("play")
		return

	var capture := AudioEffectCapture.new()
	AudioServer.add_bus_effect(0, capture) # tap only; leaves the mixed samples unchanged
	var receipt := await _observe(p, profile, song_dir.path_join("song.adp"), capture)
	AudioServer.remove_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1)
	if _render_trace != null:
		# Keep measuring native cadence past the normal driver's early
		# receipt. End at row 2's cursor, or fail short rather than pad.
		var trace_deadline := Time.get_ticks_msec() + 400
		while (not receipt.has("stage") and p.app_state == S.MUSICU
				and _render_trace.collecting() and Time.get_ticks_msec() < trace_deadline):
			await process_frame
		if _paired_open:
			print("HY_PAIR_WINDOW=closed")
		var records := _render_trace.finish()
		if not receipt.has("stage"):
			_emit_trace(records)
	if receipt.has("stage"):
		_end(receipt.stage)
	else:
		_end("observed", receipt)


func _observe(p: KogadoHyMainPlayer, profile: Dictionary, track: String,
		capture: AudioEffectCapture) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 30000
	var mc: HyMusicuController
	var before := {}
	var prior_submit := -1
	var pcm_ready := false
	var previous_sample := -1
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not _paired_dir.is_empty() and not _paired_open and _render_trace != null and _render_trace.has_frames():
			_paired_open = true
			print("HY_PAIR_WINDOW=open")
		if p.app_state != S.MUSICU or not p._performance.error.is_empty():
			return {"stage": "playback"}
		var player := p.audio_mgr.bgm_player
		var playing := (p._performance.can_judge() and player.playing
			and player.stream is AudioStreamWAV and p.audio_mgr.last_bgm_path == track)
		if not playing:
			capture.clear_buffer()
			if mc != null:
				return {"stage": "playback"}
			continue
		if mc == null:
			mc = p.engine.musicu
			var render := p.musicu_renderer
			if not render.uses_authored_form or not render.tree.rect("SheetP").has_area():
				return {"stage": "render"}
			if not _anchored(mc, profile):
				return {"stage": "chart"}
			if not _arm_trace(p, mc, profile):
				return {"stage": "render_trace_unavailable"}
			prior_submit = p.framebuffer.perf_submit_sequence
			capture.clear_buffer()
		if p.engine.musicu != mc or not mc.is_playing or mc.is_finished:
			return {"stage": "session"}
		var row: Dictionary = mc.notes[0]
		var sample := mc.current_pcm_pos
		# Do not attribute stale menu PCM to the song; require >0.25s of track
		# progression and samples mixed after the owned song was observed.
		if sample < 22050:
			capture.clear_buffer()
		elif not pcm_ready and capture.get_frames_available() > 0:
			var frames := capture.get_buffer(capture.get_frames_available())
			for frame in frames:
				if maxf(absf(frame.x), absf(frame.y)) > 0.0001:
					pcm_ready = true
					break
		if sample < previous_sample or (mc.notes[1].judged and not row.judged):
			return {"stage": "session"}
		previous_sample = sample
		var fresh_submit := p.framebuffer.perf_submit_sequence > prior_submit
		if not row.judged:
			if mc._judgment_start - int(row.pcm_pos) >= M.WIN_BAD or mc.last_judgment != -1:
				return {"stage": "pre_timeout"}
			if sample > 0 and player.get_playback_position() > 0.0 and pcm_ready and fresh_submit:
				before = {"score": mc.score, "submit": p.framebuffer.perf_submit_sequence}
			continue
		var judged := 0
		for count: int in mc.counts.values():
			judged += count
		if (before.is_empty() or mc.notes[1].judged or judged != 1
				or mc._judgment_start - int(row.pcm_pos) < M.WIN_BAD
				or row.has("hit_visual_tick") or mc.last_judgment != row.judgment
				or int(mc.counts.get(row.judgment, 0)) != 1
				or p.framebuffer.perf_submit_sequence <= before.submit):
			return {"stage": "timeout_unverified"}
		return {"trigger": "timeout", "tier": int(row.judgment),
			"score_before": before.score, "score_after": mc.score, "motion": "unresolved"}
	return {"stage": "timeout_unobserved"}


func _anchored(mc: HyMusicuController, profile: Dictionary) -> bool:
	if (mc == null or mc.performance_rank != 1 or mc.full_auto or mc.notes.size() < 2
			or mc.notes.size() + mc.lyrics.size() != int(profile.count)
			or (not mc.lyrics.is_empty() and int(mc.lyrics[0].pcm_pos) <= int(profile.rows[1].clock))):
		return false
	for i in range(2):
		var row: Dictionary = mc.notes[i]
		var expected: Dictionary = profile.rows[i]
		if (int(row.pcm_pos) != int(expected.clock) or row["automatic"] or row.judged
				or HyOriginalLayout.get_qwerty_tile(row.key) != Vector2i(int(expected.lane), 0)):
			return false
	return true


func _tap(fb: UrgalFramebuffer, point: Vector2i) -> bool:
	var box := fb.get_global_rect()
	var scale := minf(box.size.x / float(fb.logical_size.x), box.size.y / float(fb.logical_size.y))
	if scale <= 0.0:
		return false
	var pos := box.get_center() + (Vector2(point) - Vector2(fb.logical_size) * 0.5) * scale
	var move := InputEventMouseMotion.new()
	move.position = pos
	root.push_input(move, true)
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = pos
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		root.push_input(click, true)
	return true


func _arm_trace(p: KogadoHyMainPlayer, mc: HyMusicuController, profile: Dictionary) -> bool:
	if OS.get_environment("URGAL_HY_COMPOSITE_TRACE") != "1":
		return true
	var render := p.musicu_renderer
	var atlas := render.surface_renderer.load_surface("SR/SongAlphabet")
	var tile := HyOriginalLayout.get_qwerty_tile(String(mc.notes[0].key))
	if atlas == null or not atlas.is_valid() or tile.x < 0 \
			or atlas.image.get_size() != RenderTrace.R.LETTER_SIZE * Vector2i(10, 3):
		return false
	var glyph := atlas.image.get_region(Rect2i(tile * RenderTrace.R.LETTER_SIZE, RenderTrace.R.LETTER_SIZE))
	_render_trace = RenderTrace.new()
	return _render_trace.attach(p.framebuffer, mc, render.tree.rect("SheetP"), glyph,
		tile.x, int(profile.rows[0].clock), int(profile.rows[1].clock))


func _emit_trace(records: Array[Dictionary]) -> void:
	print("HY_COMPOSITE_TRACE=" + JSON.stringify({"schema": 1, "profile": RenderTrace.PROFILE,
		"source": "godot", "surface": "final_game_canvas", "clock": "monotonic_us", "records": records}))


func _paired_start(p: KogadoHyMainPlayer) -> bool:
	print("HY_PAIR_WINDOW=ready")
	var deadline := Time.get_ticks_msec() + 265000
	while p.app_state == S.SONG_SELECT and Time.get_ticks_msec() < deadline:
		if FileAccess.file_exists(_paired_dir.path_join("go")):
			# After a possible long original intro, still require the same
			# manual selector and its normal Play action.
			var ui := p.extra_ui_renderer
			var button := ui.component_rect("TSongSelectMenu", "BtnPlay")
			return p.selected_song_code() == "SR01" and not p._page_wipe.active() \
				and ui.song_action_enabled("play") and button.has_area() \
				and ui.hit_test_song_select(button.get_center()) == "play"
		await process_frame
	return false
