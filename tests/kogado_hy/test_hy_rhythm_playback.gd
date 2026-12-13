extends SceneTree

## Drive the player's actual keyboard route and a controlled mixer completion.
## No manual jumps of chart time. Production cold/old completion handling is used.
const S = KogadoHyMainPlayer.AppState
var failures := 0

class Bank extends RefCounted:
	var reads: Array[String] = []

	func hypack_list_tsv(_path: String) -> String:
		var names := ""
		for i in range(225):
			names += "Key%d\t16\n" % i
		return names

	func hypack_read_entry(_path: String, id: String) -> PackedByteArray:
		reads.append(id)
		var data := "ADP1".to_ascii_buffer()
		data.resize(16)
		data.encode_u32(4, 1)
		data.encode_u32(8, 44100)
		data.encode_u32(12, 1)
		return data

	func decode_adp1_pcm(_data: PackedByteArray) -> PackedByteArray:
		return PackedByteArray([0, 0])


class Mixer extends HyAudioManager:
	var jobs: Array[Dictionary] = []
	var played: Array[String] = []

	func trigger_keysound(keysound_name: String) -> bool:
		played.append(keysound_name)
		return true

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
		return musicu.load_chart_bytes(("0,0,@,visible\n0,0,key1,e\n88200,1,key2,q" if valid_chart else "0,0,k,d\nbad,0,k,s").to_ascii_buffer())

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


func _rank_projection() -> void:
	var mc := HyMusicuController.new()
	var chart := ""
	var raw := "asdfjkl;ghqweruioptyzxcvm,./bn".replace(",", "<")
	for i in range(raw.length()):
		chart += "%d,0,s,%s\n" % [i, raw[i]]
	check(mc.load_chart_bytes(chart.to_ascii_buffer()), "native 30-key chart")
	for rank in [1, 0, 2]:
		mc.project_chart(rank, false)
		var displayed := ""
		var manual := 0
		for note in mc.notes:
			displayed += note.key
			if not note.automatic:
				manual += 1
		check(displayed == ("asdfjkl;ghqweruioptyzxcvm,./bn" if rank == 2 else "asdfjkl;fj".repeat(3)),
			"reproject all rows and folded columns without losing source, rank %d" % rank)
		check(manual == (18 if rank == 0 else 30), "assist flags match the active rank")


func _run() -> void:
	_test_wait_strip()
	_rank_projection()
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
	var bank := Bank.new()
	mixer.codec = bank
	var path := song.path_join("Key.pak")
	FileAccess.open(path, FileAccess.WRITE).close()
	var refs: Array[Dictionary] = [{"keysound":"key224"}, {"keysound":"KEY224"}, {"keysound":"key98"}]
	check(mixer.preload_chart_keysounds(path, refs) == 2 and bank.reads == ["Key98", "Key224"],
		"late bank entries are decoded once each, skipping all unused samples")
	check(mixer.preload_chart_keysounds(path, []) == 0 and mixer.get_keysound_stream("key224") == null,
		"new empty chart cannot reuse previous samples")
	mixer.codec = null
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
	p.config_state.auto_adv = 1
	p.config_state.word_mode = 2
	p.config_state.main_vol = 35
	p.config_state.bgm_vol = 80
	p.config_state.key_vol = 50
	p.apply_config()
	mixer.complete(1)
	check(is_equal_approx(mixer.bgm_player.volume_db, -26.0), "MainSound uses native attenuation, independent of BGM")
	check(is_equal_approx(mixer.keysound_pool[0].volume_db, -20.0), "keyboard volume uses its own attenuation")
	p.config_state.main_vol = 0
	p.apply_config()
	check(is_equal_approx(mixer.bgm_player.volume_db, -100.0), "muting main does not restore BGM gain")
	check(mixer.bgm_player.playing and mc.is_playing, "actual matching playback starts session")
	p.config_state.timing_mode = 1 # deterministic frame zero, independent of host paint cost
	p._process(0.0)
	check(mc.active_lyric.is_empty() and mc.lyrics.size() == 1, "OFF hides lyrics without dropping timed records")
	p.config_state.word_mode = 1
	p.apply_config()
	p._process(0.0)
	check(mc.active_lyric == "visible", "re-enable lyrics in same session")
	check(mc.notes[0].key == "d" and mc.notes[1].key == "a", "Normal projects E/Q onto D/A in the displayed chart")
	key(KEY_E)
	check(mc.score == 0 and not mc.notes[0].judged, "Normal rejects raw E for projected D")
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
	check(is_equal_approx(mixer.bgm_player.volume_linear, 0.8), "retiring song restores ordinary BGM gain")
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
	mixer.played.clear()
	p.config_state.timing_mode = 1
	p._process(1.1)
	check(mixer.played == ["key1", "key2"] and mc.gauge == 32 and mc.score == 0,
		"ADV auto plays every crossed sound exactly once and increments only gauge")
	p._process(0.01)
	check(mixer.played.size() == 2 and mc.gauge == 32, "no repeated automatic notes")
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
	for rank in [2, 0, 1]:
		p.config_state.rank = rank
		p.config_state.auto_free = int(rank == 1)
		mixer.played.clear()
		key(KEY_ENTER)
		mixer.complete(mixer.jobs.size() - 1)
		if rank == 2:
			check(mc.notes[0].key == "e" and mc.notes[1].key == "q", "Hard retains multi-row chart")
			key(KEY_D)
			check(not mc.notes[0].judged, "Hard rejects folded D")
			key(KEY_E)
			check(mc.score == 35, "Hard accepts E")
		elif rank == 0:
			key(KEY_D)
			p._process(0.9)
			key(KEY_A)
			check(mc.score == 35 and not mc.notes[1].judged, "Easy cannot manually consume outside D/F/J/K")
			p._process(0.2)
			check(mc.gauge == 32 and mc.score == 35 and mixer.played == ["key1", "key2"], "Easy auto only outside central four")
		else:
			key(KEY_D)
			check(mc.score == 0 and mc.gauge == 31 and mixer.played == ["key1"], "Free auto does not double-score a coincident press")
			p._process(1.2)
			check(mc.gauge == 32 and mc.score == 0 and mixer.played == ["key1", "key2"], "Free auto across frame gap")
		key(KEY_ESCAPE)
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

func _test_wait_strip() -> void:
	var wait := preload("res://engines/kogado_hy/profiles/sr_song_wait.gd").new()
	wait.atlas = UrgalSurface.new(240, 352)
	wait.atlas.image.set_pixel(1, 1, Color.WHITE)
	for row in 11:
		wait.atlas.image.set_pixel(0, 44 + row * 28, Color8(row + 1, 0, 0))
	var dst := UrgalSurface.new(640, 480, Color.BLUE)
	wait.background = dst.image.duplicate()
	for tick in 41:
		var slot := 0 if tick < 30 or tick == 40 else tick - 29
		if tick == 0 or wait.advance(1.0 / 30):
			check(wait.paint(dst), "valid Wait atlas")
		check(dst.image.get_pixel(385, 393) == Color.WHITE and dst.image.get_pixel(384, 392) == Color.BLUE,
			"fixed header and black key reveal backing")
		check(dst.image.get_pixel(384, 436).r8 == slot + 1, "heartbeat tick " + str(tick))


func _wait_prepare(p: Player) -> void:
	var until := Time.get_ticks_msec() + 15000
	while p._performance.pending and Time.get_ticks_msec() < until:
		await process_frame
	check(not p._performance.pending, "bounded prepare completion")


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
	p.config_state.rank = 1
	p.config_state.auto_free = 0
	p.config_state.timing_mode = 0
	p.title_hovered = "free_play"
	key(KEY_ENTER)
	check(p.app_state == S.SONG_SELECT, "window Enter opens Free Play")
	var original: Image = p.framebuffer.surface.image.duplicate()
	var started := Time.get_ticks_usec()
	key(KEY_ENTER)
	print("Free Play cold dispatch us=", Time.get_ticks_usec() - started)
	check(p._performance.pending and not p.audio_mgr.bgm_player.playing, "visible cold frame before mixer starts")
	var image := p.framebuffer.surface.image
	var sample := Vector2i(214, 235)
	var before := original.get_pixelv(sample)
	var dim := image.get_pixelv(sample)
	check(before.r > 0.6 and absf(dim.r - before.r * 0.2) < 0.01, "retained, dimmed program card")
	var atlas := p.surface_renderer.load_surface("SR/Wait")
	var mismatch := 0
	for y in 72:
		for x in 240:
			var pixel := atlas.image.get_pixel(x, y)
			if pixel != Color.BLACK and image.get_pixel(x + 384, y + 392) != pixel:
				mismatch += 1
	check(mismatch == 0, "native Wait header and baseline, mismatches=" + str(mismatch))
	await process_frame
	key(KEY_D)
	check(p._performance.pending and p.engine.musicu.last_judgment == -1, "no judgment during prepare")
	key(KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT and not p.audio_mgr.bgm_player.playing, "escape while worker active")
	# Keep the visible title eligible while making its actual chart undecodable.
	# An abandoned successful worker must not mask the replacement failure.
	var empty := DirAccess.create_temp("corrupt-song")
	assert(empty.make_dir_recursive("Song/SR01") == OK)
	var corrupt := FileAccess.open(empty.get_current_dir().path_join("Song/SR01/Song.pak"), FileAccess.WRITE)
	assert(corrupt != null)
	corrupt.store_string("not a valid chart pack")
	corrupt.close()
	p.engine.game_dir = empty.get_current_dir()
	key(KEY_ENTER)
	await _wait_prepare(p)
	check(p._performance.error == "Chart unavailable" and not p.audio_mgr.bgm_player.playing, "failed replacement")
	p.engine.game_dir = game
	key(KEY_ENTER)
	check(p._performance.pending and image.get_pixelv(sample) == dim, "retry reuses clean backdrop, not error frame")
	await _wait_prepare(p)
	check(p._performance.can_judge() and p.musicu_keysounds_loaded > 0, "retry commits prepared track with keys")
	var mc := p.engine.musicu
	if p.app_state != S.MUSICU or mc.notes.is_empty():
		check(false, "window Enter loads the first chart")
		p.free()
		return
	for n in mc.notes:
		if p.audio_mgr.get_keysound_stream(n.keysound) == null:
			check(false, "real performance did not prepare all note samples")
			break
	var note := mc.notes[0]
	check(note.chart_key == "o" and note.key == "l", "Normal SR01 projects the first O as L")
	var source := p.audio_mgr.bgm_player
	var deadline := Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if not source.playing or not mc.is_playing:
			continue
		var audio := roundi(source.get_playback_position() * HyMusicuController.AUDIO_UNITS_PER_SEC)
		if audio >= int(note.pcm_pos) - 1700:
			key(KEY_L)
			print("SR01 first note: raw=", note.chart_key, " shown=", note.key, " audio=", audio, " chart=", mc.current_pcm_pos, " target=", note.pcm_pos,
				" judgment=", mc.last_judgment, " score=", mc.score)
			check(mc.score > 0 and note.judged, "natural playback and window event hit first note")
			key(KEY_ESCAPE)
			check(p.app_state == S.SONG_SELECT, "Escape returns to Free Play")
			await _check_preparation_corpus(p)
			p.free()
			return
	check(false, "first audio event before deadline")
	p.free()

# Exercise the decoder independently of the profile's unlock table. This is
# not a claim that a fresh player should be allowed to navigate all 17 songs.
func _check_preparation_corpus(p: Player) -> void:
	var all_song_ids: Array[int] = []
	for id in range(1, 21):
		all_song_ids.append(id)
	var catalog := p.engine.profile.free_play_songs(p.engine.game_dir, all_song_ids)
	check(catalog.size() == 17, "private asset preparation covers 17 released charts")
	var checked := 0
	var silent := 0
	for code in catalog:
		check(p.start_musicu_session(code) and p._performance.pending, "visible prepare (including warm cache): " + code)
		await _wait_prepare(p)
		check(p._performance.can_judge() and p.audio_mgr.last_bgm_path.get_base_dir().get_file() == code
			and not p.engine.musicu.notes.is_empty() and p.musicu_keysounds_loaded > 0
			and p.musicu_renderer.song_bg_surface != null, "prepared song and owned track: " + code)
		check(p.engine.musicu.performance_rank == 1 and not p.engine.musicu.full_auto,
			"prepare keeps the selected Normal/manual profile: " + code)
		var required := {}
		for note in p.engine.musicu.notes:
			check(note.key in "asdfjkl;" and not note.automatic, "Normal keyboard domain: " + code)
			checked += 1
			required[String(note.keysound).to_lower()] = true
			if p.audio_mgr.get_keysound_stream(note.keysound) == null:
				silent += 1
		check(p.musicu_keysounds_loaded == required.size(), "prepare exactly the chart's referenced samples: " + code)
		key(KEY_ESCAPE)
		check(p.app_state == S.SONG_SELECT, "cancel to Free Play: " + code)
	print("Prepared catalog note sounds: checked=", checked, " silent=", silent)
	check(checked == 4676 and silent == 0, "all 4,676 prepared catalog notes resolve to decoded audio")
	# Leave a final worker running when the player is unmounted.
	p.start_musicu_session("SR01")
	await process_frame
