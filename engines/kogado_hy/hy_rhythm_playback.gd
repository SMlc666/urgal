extends RefCounted

## One transport owner for both story and Free Play. A loaded chart is not
## playable until the corresponding non-looping stream has actually started.
const State = KogadoHyMainPlayer.AppState
const UNITS := HyMusicuController.AUDIO_UNITS_PER_SEC

# Optional owned observation, only after the ordinary host delivered a result.
signal result_delivered(request: int, chart: HyMusicuController, result: Dictionary)

var host: KogadoHyMainPlayer
var pending := false
var error := ""
var _request := 0
var _generation := -1
var _source: AudioStreamPlayer
var _track: AudioStreamWAV
var _eof := false
var _stopped := false
var _output_delay := -1.0
var _path := ""
var _song_mode := 0
var _animate_top_plane := true
const WaitPage := preload("res://engines/kogado_hy/profiles/sr_wait_page.gd")
var _wait: WaitPage
var _swirl: FreePlaySwirl
var _prepared_song := {}
var _free_stage := false
var _prepare := preload("res://engines/kogado_hy/hy_song_prepare.gd").new()


# Supervisor transition 20 (not script StageUnit selector 20).
# SR 421D97 → 41F908 captures the current Wait and prepared Musicu
# separately; 41F604 selects Swirl and kernel 14. 412488 → 4116AC
# uses 8*elapsed logical ticks, copying the clean target at 32.
class FreePlaySwirl:
	const MASK_PATH := "SR/FadeMask07_Swirl"
	const SIZE := Vector2i(640, 480)
	const END := 32
	const TICKS_PER_SECOND := 30.0
	var ticks := 0.0
	var _source := PackedByteArray()
	var _target := PackedByteArray()
	var _mask := PackedByteArray()

	func capture(renderer: HyMusicuRenderer, chart: HyMusicuController) -> bool:
		var sr := renderer.surface_renderer
		var visible := sr.framebuffer.surface
		var rule := sr.load_surface(MASK_PATH)
		if visible == null or rule == null or not visible.is_valid() or not rule.is_valid() 				or visible.image.get_size() != SIZE or rule.image.get_size() != SIZE 				or visible.image.get_format() != Image.FORMAT_RGBA8 or rule.image.get_format() != Image.FORMAT_RGBA8:
			return false
		var destination := renderer.capture_musicu_frame(chart)
		if destination == null or destination.get_size() != SIZE or destination.get_format() != Image.FORMAT_RGBA8:
			return false
		_source = visible.image.get_data()
		_target = destination.get_data()
		_mask = HyStageTransition.rule_mask_values(rule.image)
		return true

	func phase() -> int:
		return mini(END, floori(ticks + 0.000001))

	func advance(delta: float) -> bool:
		var before := phase()
		ticks = minf(float(END), ticks + maxf(delta, 0.0) * TICKS_PER_SECOND)
		return phase() != before

	func paint(dst: UrgalSurface, codec: Object) -> void:
		var pixels := HyStageTransition.blend_rule_rgba(_source, _target, _mask, phase(), 14, codec)
		dst.image.set_data(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8, pixels)


func _init(player: KogadoHyMainPlayer) -> void:
	host = player


func invalidate_output_delay() -> void:
	_output_delay = -1.0


func retire() -> void:
	_request += 1
	host.audio_mgr.replace_keysound_bank()
	_prepare.cancel()
	_prepared_song = {}
	_swirl = null
	host.musicu_renderer.clear_curtain()
	host.musicu_renderer.anime_layer = null
	_free_stage = false
	_wait = null
	if is_instance_valid(_source) and _source.finished.is_connected(_finished):
		_source.finished.disconnect(_finished)
	if (pending or _source != null) and _generation == host.audio_mgr._async_generation:
		host.audio_mgr.stop_bgm()
	pending = false
	error = ""
	_source = null
	_track = null
	_output_delay = -1.0
	_eof = false
	_stopped = false
	_generation = -1


func begin(code: String, story: bool, mode: int = 0) -> bool:
	var retained := _wait
	var free_play := not story and (host.app_state == State.SONG_SELECT or retained != null)
	retire()
	var audio := host.audio_mgr
	audio.stop_bgm() # invalidate any in-flight decode and stop the previous scene's timebase
	host.musicu_song_code = code
	_song_mode = mode if story else 0
	_animate_top_plane = host.config_state.anime_on == 1
	host.musicu_return_to_avg = story
	host.musicu_anim_accum = 0.0
	host.musicu_anim_tick = 0
	host.musicu_keysounds_loaded = 0
	host.app_state = State.MUSICU
	if free_play and host.engine.codec != null and host.is_inside_tree():
		_wait = retained
		if _wait == null:
			_wait = WaitPage.new()
			_wait.capture(host.surface_renderer, host.engine.codec)
		_wait.ticks = 0.0
		host.engine.musicu.reset_play_state()
		_path = UrgalResourcePath.child(host.engine.game_dir, "Song/%s/song.adp" % code)
		pending = true
		_generation = audio._async_generation
		draw_status()
		_prepare.enqueue(host, host.engine.game_dir, code, audio._stream_cache.get(_path + "|0|-1"), _prepared.bind(_request))
		return true
	var archive := host.engine.song_archive_path(code, _song_mode)
	if archive.is_empty() or not (host.engine.load_song(code) if _song_mode == 0 else host.engine.load_song_archive(archive)):
		_fail("Chart unavailable")
		return false
	var dir := "Song/%s/" % code
	var visuals_ready := host.musicu_renderer.load_song_visuals(archive, host.engine.codec)
	var anime_error := host.musicu_renderer.anime_error()
	if not anime_error.is_empty():
		_fail("Song choreography unavailable: " + anime_error)
		return false
	host.musicu_renderer.begin_anime(_animate_top_plane)
	if _song_mode != 0 and not visuals_ready:
		_fail("Song image unavailable")
		return false
	host.musicu_keysounds_loaded = audio.preload_chart_keysounds(UrgalResourcePath.child(host.engine.game_dir, dir + "Key.pak"), host.engine.musicu.notes)
	_path = UrgalResourcePath.child(host.engine.game_dir, dir + "song.adp")
	pending = true
	# Ready may run synchronously on a cache hit. Never overwrite its outcome.
	if not audio.play_bgm_file_async(_path, false, _ready.bind(_request)) and pending:
		_fail("Audio unavailable")
	if pending:
		_generation = audio._async_generation
		draw_status()
	return error.is_empty()


func _prepared(result: Dictionary, request: int) -> void:
	if request != _request or not pending or host.app_state != State.MUSICU:
		return
	var audio := host.audio_mgr
	if _generation != audio._async_generation:
		_fail("Audio request interrupted")
		return
	if result.has("error"):
		_fail(result.error)
		return
	# A cached track must not cut the authored page transition short.
	# Conversely, finishing the fade cannot manufacture a ready track.
	if _wait != null and _wait.fading():
		_prepared_song = result
		return
	_prepared_song = {}
	host.engine.musicu = result.chart
	host.musicu_renderer.song_bg_surface = result.visual.song_bg_surface
	host.musicu_renderer.song_title_surface = result.visual.song_title_surface
	host.musicu_renderer.curtain_title = result.visual.curtain_title
	host.musicu_renderer.anime_layer = result.visual.anime_layer
	host.musicu_renderer.begin_anime(_animate_top_plane)
	host.musicu_keysounds_loaded = result.count
	audio.replace_keysound_bank(result.keys)
	audio._cache_put(_path + "|0|-1", result.wav)
	var renderer := host.musicu_renderer
	if renderer.uses_authored_form and renderer.curtain_title != null and renderer.tree.rect("Curtain00").has_area():
		_free_stage = true
		renderer.curtain = HyMusicuRenderer.Curtain.new()
		var reveal := FreePlaySwirl.new()
		if _wait != null and _wait.has_wait() and reveal.capture(renderer, host.engine.musicu):
			_swirl = reveal
		# Missing or unusable art keeps the previous cut into the curtain.
		draw_status()
		return
	_start_track(request)


func _start_track(request: int) -> void:
	var audio := host.audio_mgr
	_generation = -1
	_ready(audio.play_bgm_file(_path, false), request)


func _ready(wav: AudioStreamWAV, request: int) -> void:
	if request != _request or not pending or host.app_state != State.MUSICU:
		return
	var audio := host.audio_mgr
	if wav == null or audio.last_bgm_path != _path or audio.bgm_player.stream != wav \
			or not audio.bgm_player.playing or (_generation >= 0 and audio._async_generation != _generation):
		_fail("Audio did not start")
		return
	pending = false
	_wait = null
	_generation = audio._async_generation
	_source = audio.bgm_player
	_track = wav
	_source.finished.connect(_finished)
	apply_mix()
	# Story and Free Play use separate automatic-performance switches.
	var cfg := host.config_state
	host.engine.musicu.project_chart(cfg.rank, (cfg.auto_adv if host.musicu_return_to_avg else cfg.auto_free) == 1)
	host.engine.musicu.start_session()
	host.musicu_renderer.begin_anime_perform()
	host.musicu_renderer.render_musicu_frame(host.engine.musicu, 0)


func apply_mix() -> void:
	# MainSound and Keyboard are independent of scene
	# BGM. Only override the owned stream; stop_bgm restores ordinary gain.
	if _owns_track():
		_source.volume_db = host.audio_mgr._native_gain_db(host.config_state.main_vol)
		host.engine.musicu.show_lyrics = host.config_state.word_mode != 2
		host.engine.musicu.lyric_high_quality = host.config_state.word_mode == 1


func _finished() -> void:
	if _owns_track() and not _source.playing:
		_eof = true


func _owns_track() -> bool:
	return _source != null and _source == host.audio_mgr.bgm_player and _source.stream == _track \
		and _generation == host.audio_mgr._async_generation


func can_judge() -> bool:
	return host.musicu_renderer.curtain == null and _owns_track() and not _source.stream_paused and (_source.playing or _eof)


func _fail(reason: String) -> void:
	var retained := _wait
	retire()
	_wait = retained
	error = reason
	if host.engine.musicu != null:
		host.engine.musicu.is_playing = false
	draw_status()


func draw_status() -> void:
	if _swirl != null:
		_swirl.paint(host.framebuffer.surface, host.engine.codec)
		host.framebuffer.present()
		return
	if host.musicu_renderer.curtain != null:
		host.musicu_renderer.render_musicu_frame(host.engine.musicu, host.musicu_anim_tick)
		return
	# Only an authored Wait page belongs on the game canvas. Preserve the
	# last presentation otherwise; the host can display/recover the error.
	if pending and _wait != null and _wait.paint(host.framebuffer.surface):
		host.framebuffer.present()

func recover(retry: bool) -> void:
	if error.is_empty() or host.app_state != State.MUSICU:
		return
	if retry:
		begin(host.musicu_song_code, host.musicu_return_to_avg, _song_mode)
	elif host.musicu_return_to_avg:
		# No chart was completed. Do not invent a result or resume the VM.
		host.musicu_return_to_avg = false
		host.enter_title()
	else:
		host.open_song_select()


func _deliver_finish(aborted: bool) -> void:
	var request := _request
	var chart := host.engine.musicu
	var result := host.finish_musicu_session(aborted)
	if not result.is_empty() and result_delivered.has_connections():
		result_delivered.emit(request, chart, result)


func request_finish(aborted: bool) -> void:
	if not _free_stage or pending:
		_deliver_finish(aborted)
		return
	if host.musicu_renderer.curtain != null:
		return
	host.audio_mgr.stop_bgm()
	host.musicu_renderer.curtain = HyMusicuRenderer.Curtain.new()
	host.musicu_renderer.curtain.lower(aborted)
	draw_status()


func _driver_delay() -> float:
	return AudioServer.get_output_latency()


func _mixed_seconds() -> float:
	var pos := _source.get_playback_position()
	# The global mixer can already be running before this track's first mix.
	return pos + AudioServer.get_time_since_last_mix() if pos > 0.0 else 0.0


static func audible_pcm(mixed: float, delay: float, previous: int) -> int:
	# Mixer chunks may arrive out of order relative to the main thread.
	# Neither a new latency estimate nor a Timer → Wave switch may rewind.
	if not is_finite(mixed) or not is_finite(delay) or mixed < 0.0 or delay < 0.0:
		return previous
	var units := maxf(0.0, mixed - delay) * UNITS
	return maxi(previous, roundi(units)) if units < 9223372036854775808.0 else previous


func tick(delta: float) -> bool:
	if _swirl != null:
		if _generation != host.audio_mgr._async_generation:
			_fail("Audio request interrupted")
		elif _swirl.advance(delta):
			draw_status()
			if _swirl.phase() == FreePlaySwirl.END:
				_swirl = null
		# The terminal submission is its own phase; do not spend any of
		# its elapsed time on the curtain, chart, PCM or input gate.
		return false
	var curtain := host.musicu_renderer.curtain
	if curtain != null:
		var previous := curtain.steps
		if not curtain.closing and _generation != host.audio_mgr._async_generation:
			_fail("Audio request interrupted")
		elif curtain.advance(delta):
			host.musicu_renderer.clear_curtain()
			if curtain.closing:
				_deliver_finish(curtain.aborted)
			else:
				_start_track(_request)
		elif previous != curtain.steps and (curtain.closing or curtain.steps > curtain.HOLD):
			draw_status()
		return false
	if pending:
		if _generation != host.audio_mgr._async_generation:
			_fail("Audio request interrupted")
		elif _wait != null and not _wait.fading() and not _prepared_song.is_empty():
			_prepared(_prepared_song, _request)
		elif _wait != null and _wait.advance(delta):
			draw_status()
		return false
	if not error.is_empty():
		return false
	if not _owns_track():
		_fail("Audio replaced")
		return false
	if _source.stream_paused:
		_output_delay = -1.0
		return false
	var mc := host.engine.musicu
	if _eof:
		# Allow the authored post-roll to finish, but not silent gameplay
		# when a truncated stream ended before its outstanding notes.
		var end_pcm := roundi(_track.get_length() * UNITS)
		for note in mc.notes:
			if not note.judged and note.pcm_pos > end_pcm:
				_fail("Audio ended early")
				return false
		mc.advance_visual(delta)
		mc.advance_clock(delta)
	elif not _source.playing:
		# The player may be stopped before its finished notification arrives.
		# A stopped source must never turn into an implicit timer.
		if _stopped:
			_fail("Audio stopped")
		_stopped = true
		return false
	elif host.config_state.timing_mode != 0:
		_output_delay = -1.0
		mc.advance_visual(delta)
		mc.advance_clock(delta)
	else:
		# Wave keys and painting use the same audible timeline. Driver queries
		# can block, so sample once per uninterrupted Wave playback interval.
		if _output_delay < 0.0:
			var delay := _driver_delay()
			_output_delay = delay if is_finite(delay) and delay > 0.0 else 0.0
		mc.advance_visual(delta)
		var sample := audible_pcm(_mixed_seconds(), _output_delay, 0)
		var ahead := sample - mc.current_pcm_pos
		if ahead > 0:
			mc.advance_clock(float(ahead) / UNITS)
		elif ahead == 0 and sample > 0 and delta > 0.0:
			# A delivered Wave update consumes the previous crossing even
			# when the audible cursor does not move. An input-only dispatch
			# may still use that crossing; a backward sample is ignored.
			mc.settle_wave_interval()
	for sound in mc.automatic_sounds:
		host.audio_mgr.trigger_keysound(sound)
	mc.automatic_sounds.clear()
	_stopped = false
	return true
