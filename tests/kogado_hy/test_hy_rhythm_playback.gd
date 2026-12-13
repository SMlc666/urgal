extends SceneTree

## Drive the player's actual keyboard route and a controlled mixer completion.
## No manual jumps of chart time. Production cold/old completion handling is used.
const S = KogadoHyMainPlayer.AppState
var failures := 0

class Mixer extends HyAudioManager:
	var jobs: Array[Dictionary] = []

	func play_bgm_file_async(path: String, _loop: bool = true, ready: Callable = Callable(), _vm: bool = false) -> bool:
		if not FileAccess.file_exists(path):
			return false
		_async_generation += 1
		jobs.append({"generation": _async_generation, "path": path, "ready": ready})
		return true

	func complete(job: int, valid := true, frames := 80000) -> void:
		var wav := AudioStreamWAV.new()
		wav.mix_rate = 8000
		var bytes := PackedByteArray()
		bytes.resize(frames)
		wav.data = bytes
		var rec := jobs[job]
		_finish_async_bgm(rec.path, rec.path, wav if valid else null, rec.generation, rec.ready)

class TestEngine extends UrgalKogadoHyEngine:
	var valid_chart := true
	func load_song(_code: String) -> bool:
		return musicu.load_chart_bytes(("0,0,k,d\n88200,1,k,s" if valid_chart else "0,0,k,d\nbad,0,k,s").to_ascii_buffer())

class Player extends KogadoHyMainPlayer:
	func _ready() -> void:
		_ensure_initialized()


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	root.push_input(event)


func _run() -> void:
	var p := Player.new()
	var mixer := Mixer.new()
	var engine := TestEngine.new()
	p.audio_mgr.free()
	p.audio_mgr = mixer
	p.engine = engine
	engine.musicu = HyMusicuController.new()
	engine.vm = SR01ScriptVM.new()
	engine.profile = SrTitleProfile.new()
	var temp := DirAccess.create_temp("rhythm-clock")
	if not temp or not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		quit(1)
		return
	p.set_process(false)
	p._connect_vm_signals()
	engine.game_dir = temp.get_current_dir()
	var song := engine.game_dir.path_join("Song/SR01")
	DirAccess.make_dir_recursive_absolute(song)
	for file in ["Song.pak", "song.adp"]:
		FileAccess.open(song.path_join(file), FileAccess.WRITE).close()
	var mc := engine.musicu
	for broken in ["0,0,k,d\noops", "50,0,k,d\n25,0,k,s", "-100,0,k,d", "bad,0,k,s", "0,0,k,"]:
		check(not mc.load_chart_bytes(broken.to_ascii_buffer()) and mc.notes.is_empty(),
			"invalid chart must not leave playable notes")
	p.open_song_select()
	mixer.play_bgm_file_async(song.path_join("Song.pak"), false)
	mixer.complete(0)
	mixer.bgm_player.seek(3.0)
	mixer.jobs.clear()
	check(mixer.bgm_player.playing, "old BGM active before PLAY")
	key(KEY_ENTER)
	check(not mixer.bgm_player.playing, "stop old track before decoding the new song")
	check(p.app_state == S.MUSICU and mixer.jobs.size() == 1, "PLAY dispatched through window input")
	p._process(0.25)
	key(KEY_D)
	check(not mc.is_playing and mc.current_pcm_pos == 0 and mc.last_judgment == -1,
		"cold 250 ms decode cannot advance, miss or accept a key")
	key(KEY_ESCAPE)
	key(KEY_ENTER)
	check(mixer.jobs.size() == 2, "cancel then start same song")
	mixer.complete(0)
	p._process(0.25)
	check(not mc.is_playing and mc.current_pcm_pos == 0 and not mixer.bgm_player.playing,
		"late completion cannot start a subsequent performance")
	mixer.complete(1)
	check(mixer.bgm_player.playing and mc.is_playing, "actual matching playback starts session")
	p.config_state.timing_mode = 1 # deterministic frame zero, independent of host paint cost
	key(KEY_D)
	p.config_state.timing_mode = 0
	check(mc.score == 35 and mc.last_judgment == HyMusicuController.Judgment.GREAT, "QWERTY reaches first note")
	mixer.bgm_player.stream_paused = true
	var before := mc.current_pcm_pos
	p._process(0.3)
	check(mc.current_pcm_pos == before, "paused sound master never accrues wall-clock time")
	mixer.bgm_player.stream_paused = false
	p.config_state.timing_mode = 1
	p._process(1.5)
	check(mc.current_pcm_pos == before + 132300, "selected timer mode uses elapsed time after readiness")
	p.config_state.timing_mode = 0
	p._process(0.35)
	check(mc.current_pcm_pos == before + 132300, "lagging sound source cannot drive speculative delta")
	key(KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT, "aborted play returns to Free Play")
	p.app_state = S.AVG
	var vm := engine.vm
	vm.code = PackedByteArray([0x7C, 0, 1, 0, 0xe8, 3, 0, 0, 0x48, 0, 0x49, 0])
	vm.stack.assign([17, 1])
	engine.valid_chart = false
	check(vm.step() and vm.waiting_rhythm and vm.stack == [17], "actual story opcode owns one wait")
	check(p.app_state != S.AVG, "invalid chart offers recovery instead of deadlocking AVG")
	engine.valid_chart = true
	key(KEY_ENTER)
	if mixer.jobs.size() == 3:
		mixer.complete(2, false)
		key(KEY_ENTER)
		if mixer.jobs.size() == 4:
			mixer.complete(3)
	check(mixer.jobs.size() == 4 and mc.is_playing and vm.waiting_rhythm and vm.stack == [17],
		"retry invalid chart, retry failed audio, no manufactured score or second VM dispatch")
	key(KEY_ESCAPE)
	check(p.app_state == S.AVG and vm.stack == [17, 0] and not vm.waiting_rhythm, "explicit abort once after successful retry")
	check(vm.pc == 10 and vm.wait_timer_ms == 1000, "keep authored wait after retry and abort")
	p._process(0.999)
	check(vm.pc == 10 and vm.wait_timer_ms == 1, "post-rhythm timer cannot expire early")
	p._process(0.001)
	check(vm.pc == 12 and vm.waiting_click and vm.stack == [17, 0], "resume once at click after rhythm")
	p.open_song_select()
	key(KEY_ENTER)
	if mixer.jobs.size() == 5:
		mixer.complete(4, true, 800)
		mixer.bgm_player.stop()
		mixer.bgm_player.finished.emit()
		p._process(0.1)
		check(not mc.is_playing and not p._performance.error.is_empty(), "truncated track cannot silently complete")
		key(KEY_ESCAPE)
	else:
		check(false, "truncated track fixture reached")
	DirAccess.remove_absolute(song.path_join("song.adp"))
	key(KEY_ENTER)
	p._process(0.5)
	check(not mc.is_playing and mc.current_pcm_pos == 0, "missing audio cannot run a silent chart")
	key(KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT, "return to picker after missing audio")
	p.app_state = S.AVG
	vm.code = PackedByteArray([0x7C, 0, 0x49, 0])
	vm.pc = 0
	vm.waiting_click = false
	vm.stack.assign([19, 0])
	check(vm.step() and vm.waiting_rhythm and p.app_state == S.MUSICU, "missing selector is recoverable")
	key(KEY_ESCAPE)
	check(p.app_state == S.TITLE and vm.stack == [19] and vm.waiting_rhythm,
		"explicit error exit does not invent a VM result")
	check(p.system_data.high_scores.is_empty(), "failed and aborted tracks never persist score")
	p.free()
	var game := OS.get_environment("URGAL_SR_DIR")
	if not game.is_empty():
		await _original_first_note(game)
	await create_timer(0.6).timeout # Drain queued mixer releases before tearing down the runner.
	print("Hy rhythm playback failures=", failures)
	quit(0 if failures == 0 else 1)

# Optional private-gate witness. Do not drive the chart clock or use the
# controller's key method, even in headless/Dummy mode.
func _original_first_note(game: String) -> void:
	var p := Player.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p) or p.boot_game(game) != OK:
		check(false, "boot original song fixture")
		p.free()
		return
	var all_song_ids: Array[int] = []
	for id in range(1, 21):
		all_song_ids.append(id)
	var catalog := p.engine.profile.free_play_songs(game, all_song_ids)
	check(catalog.size() == 17, "original fixture exposes its 17 installed charts")
	for code in catalog:
		check(p.engine.load_song(code), "original chart parses: " + code)
	p.config_state.timing_mode = 0
	p.title_hovered = "free_play"
	key(KEY_ENTER)
	check(p.app_state == S.SONG_SELECT, "window Enter opens Free Play")
	key(KEY_ENTER)
	var mc := p.engine.musicu
	if p.app_state != S.MUSICU or mc.notes.is_empty():
		check(false, "window Enter loads the first chart")
		p.free()
		return
	var note := mc.notes[0]
	var source := p.audio_mgr.bgm_player
	var deadline := Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not source.playing or not mc.is_playing:
			continue
		var audio := roundi(source.get_playback_position() * HyMusicuController.AUDIO_UNITS_PER_SEC)
		if audio >= int(note.pcm_pos) - 1700:
			key(String(note.key).to_upper().unicode_at(0))
			print("SR01 first note: audio=", audio, " chart=", mc.current_pcm_pos, " target=", note.pcm_pos,
				" judgment=", mc.last_judgment, " score=", mc.score)
			check(mc.score > 0 and note.judged, "natural playback and window event hit first note")
			key(KEY_ESCAPE)
			check(p.app_state == S.SONG_SELECT, "Escape returns to Free Play")
			p.free()
			return
	check(false, "first audio event before deadline")
	p.free()
