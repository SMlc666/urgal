extends SceneTree

## Drive the player's actual keyboard route and a controlled mixer completion.
## No manual jumps of chart time. Production cold/old completion handling is used.
const S = KogadoHyMainPlayer.AppState
# Coordinates only. The test plays generated chart/mixer data, never SR01.
const FIRST_L := 869395
const NEIGHBOR_K := 888294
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

class SubmittedFrame extends UrgalFramebuffer:
	var submissions := 0

	func present() -> void:
		submissions += 1
		super.present()


class WaveFixture extends "res://engines/kogado_hy/hy_rhythm_playback.gd":
	var mixed := 0.0
	var delay := 0.04
	var reads := 0

	func _mixed_seconds() -> float:
		return mixed

	func _driver_delay() -> float:
		reads += 1
		return delay


class TestEngine extends UrgalKogadoHyEngine:
	var valid_chart := true
	var generated_first_l := false
	func load_song(_code: String) -> bool:
		if generated_first_l:
			var chart := "%d,0,key1,o\n%d,0,key2,i\n1000000,0,key3,o" % [FIRST_L, NEIGHBOR_K]
			return musicu.load_chart_bytes(chart.to_ascii_buffer())
		return musicu.load_chart_bytes(("0,0,@,visible\n0,0,key1,e\n88200,1,key2,q" if valid_chart else "0,0,k,d\nbad,0,k,s").to_ascii_buffer())

class Player extends KogadoHyMainPlayer:
	var observe_generated_judge := false
	var judge_calls: Array[Dictionary] = []

	func _ready() -> void:
		_ensure_initialized()

	func _judge_snapshot() -> Array:
		var mc := engine.musicu
		return [_performance._request, mc.get_instance_id(), mc._judgment_start, mc.current_pcm_pos,
			mc.score, mc.gauge, mc.streak, mc.notes[0].duplicate(), mc.notes[1].duplicate()]

	func handle_musicu_key(ch: String) -> Dictionary:
		if not observe_generated_judge:
			return super.handle_musicu_key(ch)
		var before := _judge_snapshot()
		var result := super.handle_musicu_key(ch)
		judge_calls.append({"key": ch, "before": before, "after": _judge_snapshot(), "result": result.duplicate()})
		return result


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


func _test_pending_manual_timeout_scope() -> void:
	const Scope := HyMusicuController.ManualTimeoutScope
	const Unit := HyMusicuController.AUDIO_UNITS_PER_SEC
	const Grace := HyMusicuController.WIN_BAD
	const Observation := preload("res://tools/runtime_compare/drivers/hy_owned_pointer_session.gd")
	var chart := HyMusicuController.new()
	# Entirely generated data. No actual game chart, media, key route or clock
	# is read by this deterministic boundary control.
	var position := 2 * Unit
	var boundary := position + Grace
	check(chart.load_chart_bytes(("%d,0,generated,d" % position).to_ascii_buffer()), "generated manual timeout scope")
	chart.project_chart(1, false)
	chart.start_session()
	var commits: Array[int] = []
	chart.natural_miss_committed.connect(func(tier: int, _before: Array, _after: Array): commits.append(tier))
	check(chart.pending_manual_timeout_scope(boundary - 1) == Scope.BEYOND \
		and chart.pending_manual_timeout_scope(boundary) == Scope.WITHIN \
		and commits.is_empty() and chart.current_pcm_pos == 0, "read-only scope shares exact grace threshold")
	check(Observation._natural_absence_reason(chart, Scope.WITHIN, false) == "clock_stalled" \
		and Observation._natural_absence_reason(chart, Scope.BEYOND, false) == "clock_stalled", "separate stalled clock before/after eligibility")
	check(Observation._natural_window_deadline(55000, 16000) == 23500 \
		and Observation._natural_window_deadline(55000, 54999) == 62499 \
		and Observation._natural_window_deadline(55000, 55001) == 62500, "ordinary settlement plus passive cap never extends")
	chart.advance_clock(0.25)
	check(Observation._natural_absence_reason(chart, Scope.BEYOND, true) == "manual_timeout_beyond_window" \
		and Observation._natural_absence_reason(chart, Scope.WITHIN, true) == "manual_timeout_clock_short", \
		"later nominal onset and actual short delivery remain distinct")
	# The real manual phase is reached at normal PCM+grace, not a
	# future wall-duration-sized forecast. Ordinary play crosses it without
	# committing early. Neither query advances the clock or selects a row.
	chart.advance_clock(float(position - 1 - chart.current_pcm_pos) / Unit)
	check(chart.pending_manual_timeout_scope(chart.current_pcm_pos + Grace) == Scope.BEYOND, "before actual manual phase")
	chart.advance_clock(float(position - chart.current_pcm_pos) / Unit)
	check(chart.pending_manual_timeout_scope(chart.current_pcm_pos + Grace) == Scope.WITHIN and commits.is_empty(),
		"ordinary PCM enters the actual grace phase without forcing a MISS")
	# Same ordinary interval law as Wave. The current cursor reaches the
	# miss boundary, but the scoring cursor still owns its previous crossing.
	chart.advance_clock(float(boundary - chart.current_pcm_pos) / Unit)
	check(chart.current_pcm_pos == boundary and commits.is_empty() \
		and Observation._natural_absence_reason(chart, Scope.WITHIN, true) == "manual_timeout_crossing_unsettled", \
		"open crossing is not a missing MISS")
	# Negative diagnostic control only: an impossible stale ordinary update
	# that moved the judgment cursor without the real commit stays unknown.
	var previous_judgment := chart._judgment_start
	chart._judgment_start = boundary
	check(Observation._natural_absence_reason(chart, Scope.WITHIN, true) == "manual_timeout_due_unobserved", \
		"unobserved due predicate remains a finite reason")
	chart._judgment_start = previous_judgment
	chart.settle_wave_interval()
	check(commits == [HyMusicuController.Judgment.MISS] and chart.pending_manual_timeout_scope(boundary) == Scope.NONE \
		and Observation._natural_absence_reason(chart, Scope.WITHIN, true) == "manual_timeout_state_changed", \
		"ordinary exact grace commit removes eligibility")
	# A different actual manual judgment crossed the window while another
	# eligible event remains. Do not reclassify that as late clock delivery.
	check(chart.load_chart_bytes("88200,0,generated,d\n1764000,0,generated,f".to_ascii_buffer()), "generated manual state change")
	chart.project_chart(1, false)
	chart.start_session()
	var before_counts := chart.counts.duplicate()
	chart.set_clock_pcm(Unit)
	chart.handle_key_press("d")
	check(chart.pending_manual_timeout_scope(Unit) == Scope.BEYOND and chart.counts != before_counts \
		and Observation._natural_absence_reason(chart, Scope.WITHIN, true, chart.counts != before_counts) == "manual_timeout_state_changed", \
		"manual commit cannot masquerade as a late remaining opportunity")
	# Easy's generated assisted note is not a manual-timeout opportunity,
	# despite a valid non-full-auto performance and an advancing cursor.
	check(chart.load_chart_bytes("88200,0,generated,a".to_ascii_buffer()), "generated assisted timeout scope")
	chart.project_chart(0, false)
	chart.start_session()
	chart.advance_clock(0.25)
	check(not chart.full_auto and chart.pending_manual_timeout_scope(10 * Unit) == Scope.NONE \
		and Observation._natural_absence_reason(chart, Scope.NONE, true) == "no_pending_manual_timeout", \
		"rank assistance is not a manual deadline")


func _run() -> void:
	_test_pending_manual_timeout_scope()
	_test_wait_strip()
	_test_fade_parity()
	_test_bank_coverage()
	_rank_projection()
	_test_curtain()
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
	check(mc.clef_phase == 6 and mc.note_visual_y(mc.notes[0]) == 16,
		"paused transport does not advance clef or hit animation")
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
	check(mc.gauge == 20 and mc.score == 0, "story retry starts a fresh gauge")
	mixer.played.clear()
	p.config_state.timing_mode = 1
	p._process(1.1)
	check(mixer.played == ["key1", "key2"] and mc.gauge == 22 and mc.score == 0,
		"ADV auto plays every crossed sound exactly once and increments only gauge")
	p._process(0.01)
	check(mixer.played.size() == 2 and mc.gauge == 22, "no repeated automatic notes")
	key(KEY_ESCAPE)
	check(p.app_state == S.AVG and vm.stack == [17, 0] and not vm.waiting_rhythm, "explicit abort once after successful retry")
	check(vm.pc == 10 and vm.wait_timer_ms == 1000, "keep authored wait after retry and abort")
	p._process(0.999)
	check(vm.pc == 10 and vm.wait_timer_ms == 1, "post-rhythm timer cannot expire early")
	p._process(0.001)
	check(vm.pc == 10 and vm.pause_ticks == 0, "zero still waits")
	p._process(1.0 / 30)
	check(vm.pc == 10 and not vm.waiting_click, "unlock only")
	p._process(1.0 / 30)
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
		check(mc.gauge == 20 and mc.score == 0, "Free Play starts at 20 for rank %d" % rank)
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
			check(mc.gauge == 22 and mc.score == 35 and mixer.played == ["key1", "key2"], "Easy auto only outside central four")
		else:
			key(KEY_D)
			check(mc.score == 0 and mc.gauge == 21 and mixer.played == ["key1"], "Free auto does not double-score a coincident press")
			p._process(1.2)
			check(mc.gauge == 22 and mc.score == 0 and mixer.played == ["key1", "key2"], "Free auto across frame gap")
		key(KEY_ESCAPE)
	_test_fractional_timer_wave_handoff(p, mixer, mc)
	_test_wave(p, mixer, mc)
	_test_wave_tree_resume(p, mixer, engine)
	_test_mobile_rhythm_suspend(p, mixer, engine)
	_test_generated_first_l(p, mixer, engine)
	_test_lamp_delivery(p, mixer, engine)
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

func _test_wave_tree_resume(p: Player, mixer: Mixer, engine: TestEngine) -> void:
	var wave := WaveFixture.new(p)
	p._performance = wave
	p.config_state.rank = 1
	p.config_state.auto_free = 0
	p.config_state.timing_mode = 0
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	var mc := engine.musicu
	wave.mixed = 0.98
	p._process(0.01)
	check(mc.current_pcm_pos == 82908 and wave.reads == 1 and not mc.notes[1].judged,
		"Wave owns a calibrated, unjudged note before whole-tree pause")
	var track := mixer.bgm_player.stream
	engine._hosted_player = p
	var overlay := engine.create_mobile_overlay(p)
	root.add_child(overlay)
	# Exercise an actual SceneTree pause without a delivered player tick or a
	# second app notification that could hide a missing tree lifecycle hook.
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
	check(paused and not p.can_process() and mixer.bgm_player.stream_paused,
		"overlay suspends the Wave player and its owned transport")
	wave.delay = 0.12
	wave.mixed = 1.05
	key(KEY_E)
	check(mc.current_pcm_pos == 82908 and wave.reads == 1,
		"suspended player cannot poll the changed output delay")
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
	check(not paused and p.can_process() and p._performance.can_judge()
		and mixer.bgm_player.stream == track and wave.reads == 1,
		"resume keeps the track without querying the driver in a notification")

	# Actual key dispatch before the first process tick. The new sample is
	# behind the current cursor (0.93 s vs 0.94 s) and must not rewind it.
	key(KEY_E)
	check(mc.current_pcm_pos == 82908 and wave.reads == 2 and mc.score == 0,
		"first resumed input refreshes the Wave sample without rewinding")
	wave.mixed = 1.10
	p._process(0.01)
	check(mc.current_pcm_pos == 86436 and not mc.notes[1].judged,
		"first resumed paint follows the new audible head, not the old delay")
	wave.mixed = 1.12
	key(KEY_A)
	check(mc.current_pcm_pos == 88200 and mc.score == 35 and wave.reads == 2
		and mc.notes[1].judgment == HyMusicuController.Judgment.GREAT,
		"resumed Wave judges the note using the new calibration without polling again")
	overlay.retire()
	overlay.free()
	engine._hosted_player = null
	key(KEY_ESCAPE)


func _strip_touch(keys: Control, cell: Vector2, index: int, pressed := true, canceled := false) -> void:
	var touch := InputEventScreenTouch.new()
	var rect := keys.get_global_rect()
	touch.position = rect.position + rect.size * cell / Vector2(10, 3)
	touch.index = index
	touch.pressed = pressed
	touch.canceled = canceled
	root.push_input(touch, true)


func _test_mobile_rhythm_suspend(p: Player, mixer: Mixer, engine: TestEngine) -> void:
	p.config_state.rank = 1
	p.config_state.auto_free = 0
	p.config_state.timing_mode = 1
	mixer.played.clear()
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	var mc := engine.musicu
	check(p._performance.can_judge() and mc.current_pcm_pos == 0 and mc.score == 0,
		"generated track started at the first note for the touch lifecycle")
	engine._hosted_player = p
	var overlay: Variant = engine.create_mobile_overlay(p)
	root.add_child(overlay)
	overlay._process(0.0)
	overlay.adjust_game_bounds(Rect2(0, 0, 500, 300))
	var keys: Control = overlay.keys
	var seen: Array[String] = []
	keys.connect("key_pressed", func(glyph: String) -> void: seen.append(glyph))

	# Unmapped notes are deliberate so the touches can be observed without scoring.
	var e := Vector2(2.5, 0.5)
	var r := Vector2(3.5, 0.5)
	var d := Vector2(2.5, 1.5)
	_strip_touch(keys, e, 0)
	_strip_touch(keys, r, 1)
	_strip_touch(keys, r, 1)
	_strip_touch(keys, e, 0, false, true)
	_strip_touch(keys, e, 0)
	check(seen == ["e", "r", "e"] and mc.score == 0, "real touch contacts independently deduplicate and cancel")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_strip_touch(keys, e, 1)
	check(seen == ["e", "r", "e", "e"], "new contact can reuse an index after application focus loss")

	var track := mixer.bgm_player.stream
	var deliveries := seen.size()
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_PAUSED)
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	check(paused and not p.can_process() and mixer.bgm_player.stream_paused, "overlay pauses both player and transport")
	# A contact delivered while paused has no foreground owner. Without its up
	# event, it still must not block the first real contact after returning.
	_strip_touch(keys, d, 0)
	check(seen.size() == deliveries and mc.current_pcm_pos == 0 and mc.score == 0
		and not mc.notes[0].judged and mixer.played.is_empty(), "paused touch reaches neither strip nor chart")
	overlay.platform_event(Node.NOTIFICATION_APPLICATION_RESUMED)
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	check(not paused and p.can_process() and p._performance.can_judge()
		and mixer.bgm_player.stream == track, "resume preserves the owned track, not a replacement")
	_strip_touch(keys, d, 0)
	check(seen.size() == deliveries + 1 and seen.back() == "d" and mc.score == 35
		and mc.notes[0].judgment == HyMusicuController.Judgment.GREAT and mixer.played == ["key1"],
		"fresh same-index touch earns one GREAT after resume")
	_strip_touch(keys, d, 0, false)
	p._process(1.0)
	check(mc.current_pcm_pos == 88200 and not mc.notes[1].judged, "resumed chart advances on the next delivery")
	overlay.retire()
	overlay.free()
	engine._hosted_player = null
	key(KEY_ESCAPE)


func _test_generated_first_l(p: Player, mixer: Mixer, engine: TestEngine) -> void:
	# Scoped CPU fixture: genuine Godot Window route, modeled mixer time.
	# This has no X RECORD receipt or optical/native coverage.
	var mc := engine.musicu
	var wave := WaveFixture.new(p)
	p._performance = wave
	p.config_state.rank = 1
	p.config_state.timing_mode = 0
	p.config_state.auto_free = 0
	engine.generated_first_l = true
	for scenario in ["great", "good", "none", "wrong_key", "late", "neighbor"]:
		key(KEY_ENTER)
		mixer.complete(mixer.jobs.size() - 1, true, 160000)
		if not p._performance.can_judge() or mc.notes.size() != 3:
			check(false, "generated first-L chart owned after prepared PLAY")
			key(KEY_ESCAPE)
			break
		var before_pcm := FIRST_L + (3000 if scenario == "good" else -2400)
		var current := FIRST_L + (5000 if scenario == "good" else 2200)
		if scenario == "neighbor":
			before_pcm = NEIGHBOR_K - 800
			current = NEIGHBOR_K + 400
		wave.mixed = wave.delay + float(before_pcm) / 88200.0
		p._process(0.01)
		check(mc.current_pcm_pos == before_pcm and mc.score == 0
			and mc.notes[0].pcm_pos == FIRST_L and mc.notes[0].key == "l"
			and mc.notes[1].pcm_pos == NEIGHBOR_K and mc.notes[1].key == "k",
			"generated exact first and neighbor at previous paint: " + scenario)
		if scenario == "late":
			current = FIRST_L + 14500
			wave.mixed = wave.delay + float(current) / 88200.0
			p._process(0.01)
			p._process(0.01) # A second real delivery closes the old interval.
		wave.mixed = wave.delay + float(current) / 88200.0
		p.judge_calls.clear()
		p.observe_generated_judge = true
		if scenario == "none":
			for echo in [false, true]:
				var event := InputEventKey.new()
				event.keycode = KEY_L
				event.pressed = echo # release, then autorepeat, neither judges
				event.echo = echo
				root.push_input(event)
		else:
			key(KEY_K if scenario in ["wrong_key", "neighbor"] else KEY_L)
		p.observe_generated_judge = false
		if scenario == "none":
			check(p.judge_calls.is_empty() and mc.score == 0 and not mc.notes[0].judged,
				"generated release/echo cannot create a judge callback")
		elif p.judge_calls.size() != 1:
			check(false, "one generated Window press yields at most one sampled callback: " + scenario)
		else:
			var call: Dictionary = p.judge_calls[0]
			var pre: Array = call.before
			var post: Array = call.after
			check(pre.slice(0,4) == post.slice(0,4) and pre[0] == wave._request
				and pre[1] == mc.get_instance_id()
				and pre[2] == (current if scenario == "late" else before_pcm + 1) and pre[3] == current,
				"same callback uses dispatch-time clock and exact request/controller: " + scenario)
			if scenario in ["great", "good"]:
				var great: bool = scenario == "great"
				var tier := HyMusicuController.Judgment.GREAT if great else HyMusicuController.Judgment.GOOD
				check(pre.slice(4,7) == [0,20,0] and not pre[7].judged
					and post.slice(4,7) == ([35,21,1] if great else [8,20,0])
					and call.key == "l" and int(call.result.get("judgment", -1)) == tier and post[7].judgment == tier
					and pre[8] == post[8] and not mc.notes[2].judged,
					"award commits only the first L, not its neighbor or later L: " + scenario)
				for phase in range(5):
					check(mc.notes[0].judgment == tier and mc.note_visual_y(mc.notes[0]) == 16 - 4 * phase
						and mc.note_visual_y(mc.notes[1]) == 0, "same generated note state, not sampled pixels")
					wave.mixed = wave.delay + float(current + 441 * (phase+1)) / 88200.0
					p._process(1.0 / 30.0)
			elif scenario == "neighbor":
				check(call.key == "k" and call.result.matched and post[4] == 35
					and post[8].judged and post[7].judgment == HyMusicuController.Judgment.MISS,
					"same numeric award on K is not a first-L receipt")
			else:
				check(not call.result.matched and pre[4] == 0 and post[4] == 0
					and pre[7] == post[7] and pre[8] == post[8],
					"wrong or late key cannot mint a first-L commit: " + scenario)
		key(KEY_ESCAPE)
	engine.generated_first_l = false


func _test_lamp_delivery(p: Player, mixer: Mixer, engine: TestEngine) -> void:
	# Two fresh ordinary PLAY owners with the existing generated long-intro
	# chart: no note crosses the lamp partition's elapsed window.
	var prior_mode := p.config_state.timing_mode
	p.config_state.timing_mode = 1
	engine.generated_first_l = true
	var mc := engine.musicu
	var phases := []
	for split in [false, true]:
		key(KEY_ENTER)
		mixer.complete(mixer.jobs.size() - 1, true, 160000)
		if not p._performance.can_judge():
			check(false, "fresh generated lamp session")
			key(KEY_ESCAPE)
			break
		check(p.musicu_anim_tick == 0 and is_zero_approx(p.musicu_anim_accum),
			"each PLAY owner starts a fresh lamp clock")
		if split:
			for i in 24:
				p._process(1.0 / 30.0)
		else:
			p._process(0.8)
		var phase := [p.musicu_anim_tick, p.musicu_anim_accum, mc._visual_tick, mc.current_pcm_pos,
			mc.gauge, mc.score, mc.notes[0].judged]
		phases.append(phase)
		check(phase[0] == 16 and is_zero_approx(phase[1]) and phase.slice(2) == [24, 70560, 20, 0, false],
			"equal elapsed lamp/visual/PCM phases independently: " + str(split))
		# Painting at zero elapsed remains valid; do not replay old lamp
		# steps or alter any chart state simply for another presentation.
		for i in 3:
			p._process(0.0)
		check(phase == [p.musicu_anim_tick, p.musicu_anim_accum, mc._visual_tick, mc.current_pcm_pos,
			mc.gauge, mc.score, mc.notes[0].judged], "zero-time delivery has no expired lamp debt")
		var pause_phase := [p.musicu_anim_tick, p.musicu_anim_accum, mc._visual_tick, mc.current_pcm_pos,
			mc.gauge, mc.score, mc.notes[0].judged]
		mixer.bgm_player.stream_paused = true
		p._process(0.5)
		check(pause_phase == [p.musicu_anim_tick, p.musicu_anim_accum, mc._visual_tick, mc.current_pcm_pos,
			mc.gauge, mc.score, mc.notes[0].judged], "retained phase while real transport paused")
		mixer.bgm_player.stream_paused = false
		key(KEY_ESCAPE)
	check(phases.size() == 2 and phases[0] == phases[1], "one large or 24 regular deliveries end at identical phase")
	engine.generated_first_l = false
	p.config_state.timing_mode = prior_mode


func _test_fractional_timer_wave_handoff(p: Player, mixer: Mixer, mc: HyMusicuController) -> void:
	# The real playback controller chooses which clock owns the same chart.
	# Model only the mixer sample/latency as in the existing Wave tests.
	var wave := WaveFixture.new(p)
	p._performance = wave
	p.config_state.rank = 1
	p.config_state.auto_free = 0
	p.config_state.timing_mode = 1
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	var half_unit := 0.5 / HyMusicuController.AUDIO_UNITS_PER_SEC
	p._process(half_unit)
	check(mc.current_pcm_pos == 1 and is_equal_approx(mc._timer_unit_fraction, -0.5),
		"Timer retains its signed rounding remainder before Wave takeover")
	p.config_state.timing_mode = 0
	wave.mixed = wave.delay + 7.0 / HyMusicuController.AUDIO_UNITS_PER_SEC
	p._process(0.01)
	check(mc.current_pcm_pos == 7 and mc._judgment_start == 2 and is_zero_approx(mc._timer_unit_fraction),
		"Wave exact integer sample overrides Timer fraction and keeps exclusive previous boundary")
	p.config_state.timing_mode = 1
	p._process(half_unit)
	check(mc.current_pcm_pos == 8 and is_equal_approx(mc._timer_unit_fraction, -0.5),
		"returning to Timer accumulates only its newly delivered fraction")
	p._process(0.0)
	check(mc.current_pcm_pos == 8 and is_equal_approx(mc._timer_unit_fraction, -0.5),
		"zero-time Timer dispatch cannot consume or erase rounding residue")
	p.config_state.timing_mode = 0
	wave.mixed = wave.delay + 6.0 / HyMusicuController.AUDIO_UNITS_PER_SEC
	p._process(0.01)
	check(mc.current_pcm_pos == 8 and is_zero_approx(mc._timer_unit_fraction),
		"Wave backward mixer sample never rewinds the chart or retains old Timer credit")
	p.config_state.timing_mode = 1
	p._process(half_unit)
	check(mc.current_pcm_pos == 9 and is_equal_approx(mc._timer_unit_fraction, -0.5),
		"Timer again begins from the integer owned Wave boundary")
	key(KEY_ESCAPE)
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	check(mc.current_pcm_pos == 0 and is_zero_approx(mc._timer_unit_fraction), "fresh PLAY owner resets fractional timer")
	p._process(half_unit)
	p._process(half_unit)
	check(mc.current_pcm_pos == 1 and is_zero_approx(mc._timer_unit_fraction), "fresh two half-unit deliveries have no bias")
	key(KEY_ESCAPE)


func _test_wave(p: Player, mixer: Mixer, mc: HyMusicuController) -> void:
	# Feed known mix-head times through both real Window input and process.
	# No note positions, selections or judgments are patched.
	var wave := WaveFixture.new(p)
	p._performance = wave
	p.config_state.timing_mode = 0
	p.config_state.auto_free = 0
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	wave.mixed = 0.02
	p._process(2.0)
	check(mc.current_pcm_pos == 0, "do not run ahead while first samples are buffered")
	wave.mixed = 0.99
	p._process(0.01)
	check(mc.current_pcm_pos == 83790, "Wave painting follows audible time, not mixer head")
	wave.mixed = 0.97
	p._process(0.15)
	check(mc.current_pcm_pos == 83790, "backward mixer jitter cannot rewind the chart")
	# Both ends must be late for a GOOD. A tick crossing the note is GREAT.
	wave.mixed = 1.07
	p._process(0.01)
	check(mc.current_pcm_pos == 90846, "previous audible sample is +30 ms")
	wave.mixed = 1.10
	key(KEY_A)
	check(mc.current_pcm_pos == 93492 and mc.score == 8 and mc.notes[1].judgment == HyMusicuController.Judgment.GOOD,
		"dispatch samples audible +60 ms, not the previous paint or the +100 ms mix head")
	check(mc.clef_phase == 4 and mc.note_visual_y(mc.notes[1]) == 16, "actual Window GOOD expands the clef and bounces")
	check(wave.reads == 1, "no per-frame or per-key output latency query")
	mixer.bgm_player.stream_paused = true
	wave.mixed = 1.25
	p._process(0.5)
	check(mc.current_pcm_pos == 93492, "paused playback does not sample a moving mixer")
	mixer.bgm_player.stream_paused = false
	wave.delay = 0.05
	p._process(0.01)
	check(mc.current_pcm_pos == 105840 and wave.reads == 2, "resume refreshes latency")
	p.config_state.timing_mode = 1
	p._process(0.2)
	check(mc.current_pcm_pos == 123480, "Timer does not apply Wave latency")
	p.config_state.timing_mode = 0
	wave.mixed = 1.35
	p._process(0.01)
	check(mc.current_pcm_pos == 123480 and wave.reads == 3, "return to Wave without rewinding")
	key(KEY_ESCAPE)
	wave.delay = 0.03
	wave.mixed = 1.12
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	p._process(0.01)
	check(mc.current_pcm_pos == 96138, "previous audible sample is +90 ms")
	wave.mixed = 1.14
	key(KEY_A)
	check(mc.notes[1].judgment == HyMusicuController.Judgment.BAD and mc.score == 0 and wave.reads == 4,
		"new song refreshes latency; audible +90 to +110 ms is still a zero-score BAD")
	check(mc.clef_phase == 0 and mc.note_visual_y(mc.notes[1]) == 16 and mixer.played.back() == "key2",
		"actual Window BAD contracts the clef while the note bounces and the keysound plays")
	key(KEY_ESCAPE)
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1)
	wave.mixed = 0.98
	p._process(0.01)
	check(mc.current_pcm_pos == 83790, "previous audible sample is -50 ms")
	wave.mixed = 1.09
	key(KEY_A)
	check(mc.current_pcm_pos == 93492 and mc.score == 35 and mc.notes[1].judgment == HyMusicuController.Judgment.GREAT,
		"dispatch crossing the note from -50 to +60 ms scores GREAT")
	key(KEY_ESCAPE)
	# A positive host delivery at the same audible sample is not the
	# original crossing interval, nor a fallback to the Timer clock.
	for verdict in ["same_delivery", "still_same_host_interval", "no_key", "late_key", "still_in_window"]:
		key(KEY_ENTER)
		mixer.complete(mixer.jobs.size() - 1)
		wave.mixed = wave.delay + 86000.0 / 88200.0
		p._process(0.02)
		check(mc.current_pcm_pos == 86000 and not mc.notes[1].judged,
			"Wave negative-side sample before manual note: " + verdict)
		var current := 89900 if verdict == "still_in_window" else 107000
		wave.mixed = wave.delay + float(current) / 88200.0
		if verdict == "same_delivery":
			key(KEY_A)
			check(mc.current_pcm_pos == current and mc.notes[1].judgment == HyMusicuController.Judgment.GREAT,
				"Window dispatch that first crosses the note can consume its interval")
		else:
			p._process(0.02)
			check(mc.current_pcm_pos == current and not mc.notes[1].judged,
				"first forward interval without a key stays eligible: " + verdict)
			if verdict == "still_same_host_interval":
				key(KEY_A)
				check(mc.notes[1].judgment == HyMusicuController.Judgment.GREAT,
					"input-only equal-sample dispatch still shares the last delivered host interval")
				key(KEY_ESCAPE)
				continue
			p._process(0.02)
			check(mc.current_pcm_pos == current, "equal Wave sample does not become a Timer delta: " + verdict)
			if verdict == "still_in_window":
				check(not mc.notes[1].judged, "a repeated sample inside the window is not an automatic MISS")
				key(KEY_A)
				check(mc.notes[1].judgment == HyMusicuController.Judgment.GREAT,
					"a distinct Window key still hits a current in-window note")
			else:
				check(mc.notes[1].judged and mc.notes[1].judgment == HyMusicuController.Judgment.MISS,
					"second delivered update at equal expired sample misses without a key: " + verdict)
				if verdict == "late_key":
					var points := mc.score
					var sounds := mixer.played.size()
					key(KEY_A)
					check(mc.score == points and mixer.played.size() == sounds
						and mc.notes[1].judgment == HyMusicuController.Judgment.MISS,
						"late Window key cannot retain or recover a stale crossing")
		key(KEY_ESCAPE)
	p.config_state.auto_free = 1
	mixer.played.clear()
	key(KEY_ENTER)
	mixer.complete(mixer.jobs.size() - 1, true, 8000)
	wave.mixed = 1.0
	p._process(0.01)
	check(mixer.played == ["key1"] and mc.current_pcm_pos == 85554, "last note has not reached the output yet")
	mixer.bgm_player.stop()
	mixer.bgm_player.finished.emit()
	p._process(0.03)
	check(mixer.played == ["key1", "key2"] and mc.current_pcm_pos == 88200,
		"natural EOF advances from audible position through the buffered tail")
	key(KEY_ESCAPE)


func _test_curtain() -> void:
	var tree := HyMusicuRenderer.ComponentTree.new()
	var panels := [{"class": "THyRGBPanel", "name": "TitleP", "props": {"OffsetY": 56}}]
	for i in 19:
		panels.append({"class": "THyRGBPanel", "name": "Curtain%02d" % i, "props": {"NumBlock": 3}})
	check(tree.build({"children": panels}), "curtain fixture")
	var stage := HyMusicuRenderer.Curtain.new()
	check(not stage.advance(2.0), "title held for sixty ticks")
	stage.apply(tree)
	check(tree.visible("TitleP") and tree.visible("Curtain18") and tree.frame("Curtain18") == 0, "full curtain")
	stage.advance(1.0 / 60.0)
	stage.advance(1.0 / 60.0)
	stage.apply(tree)
	check(tree.frame("Curtain18") == 0 and stage.steps == 61, "hold switches subphase")
	stage.advance(1.0 / 30.0)
	stage.apply(tree)
	check(tree.frame("Curtain18") == 2 and tree.frame("Curtain17") == 1 and tree.frame("Curtain16") == 0,
		"lower hem rises first")
	check(tree.node("TitleP").state.offset.y == -32, "title travels with the hem")
	stage.advance(15.0 / 30.0)
	stage.apply(tree)
	check(not tree.visible("TitleP") and not tree.visible("Curtain18") and tree.visible("Curtain03"), "title clipped away")
	check(not stage.advance(4.0 / 30.0), "last uncover before transport")
	stage.apply(tree)
	check(not tree.visible("Curtain00") and stage.advance(1.0 / 30.0), "transport boundary")
	stage.lower(false)
	for tick in range(1, 22):
		check(not stage.advance(1.0 / 30.0), "closing before handback")
		stage.apply(tree)
		for i in 19:
			var id := "Curtain%02d" % i
			check(tree.visible(id) == (i < tick) and (i >= tick or tree.frame(id) == maxi(0, 2 - (tick - i - 1))),
				"descending strip %s tick %d" % [id, tick])
	check(stage.advance(1.0 / 30.0) and not stage.aborted, "close then finish")
	stage.clear(tree)
	check(not tree.visible("Curtain00") and not tree.visible("TitleP"), "clean next playback")


func _test_wait_strip() -> void:
	var wait := preload("res://engines/kogado_hy/profiles/sr_wait_page.gd").new()
	wait.atlas = UrgalSurface.new(240, 352)
	wait.atlas.image.set_pixel(1, 1, Color.WHITE)
	for row in 11:
		wait.atlas.image.set_pixel(0, 44 + row * 28, Color8(row + 1, 0, 0))
	var dst := UrgalSurface.new(640, 480, Color.BLUE)
	wait.background = dst.image.duplicate()
	for tick in 73:
		# Blink counter starts after the 32-tick transition, not at Play.
		var pulse := maxi(0, tick - 32) % 40
		var slot := maxi(0, pulse - 29)
		if tick == 0 or wait.advance(1.0 / 30):
			check(wait.paint(dst), "valid Wait atlas")
		var amount := mini(32, tick)
		var header := dst.image.get_pixel(385, 393)
		var backing := dst.image.get_pixel(384, 392)
		check(header.r8 == ((amount * 255) >> 5) and header.b8 == 255
			and backing.b8 == (((32 - amount) * 255) >> 5), "independent page blend at tick " + str(tick))
		if tick >= 32:
			check(dst.image.get_pixel(384, 436).r8 == slot + 1, "heartbeat tick " + str(tick))
	check(wait.background.get_pixel(385, 393) == Color.BLUE, "unmodified retry snapshot")
	wait.advance(30.0 / 30.0)
	wait.paint(dst)
	check(dst.image.get_pixel(384, 436).r8 == 2, "heartbeat moved before departure")
	wait.depart(dst)
	wait.advance(16.0 / 30.0)
	wait.paint(dst)
	check(dst.image.get_pixel(384, 436).r8 == 1, "departure freezes the last visible pose")
	wait.advance(16.0 / 30.0)
	wait.paint(dst)
	check(not wait.fading() and dst.image.get_pixel(385, 393) == Color.BLACK and dst.image.get_pixel(384, 436) == Color.BLACK,
		"type zero reaches the black panel at tick 32")


func _test_bank_coverage() -> void:
	const Prepare := preload("res://engines/kogado_hy/hy_song_prepare.gd")
	var notes: Array[Dictionary] = [{}, {"keysound": ""}]
	check(Prepare._bank_complete(notes, {}), "intentionally silent notes need no sample")
	notes.append({"keysound": "Bell"})
	notes.append({"keysound": "BELL"})
	var wav := AudioStreamWAV.new()
	check(not Prepare._bank_complete(notes, {"bell": wav}), "empty stream cannot satisfy a named key")
	wav.data = PackedByteArray([0, 1, 2, 3])
	check(Prepare._bank_complete(notes, {"bell": wav}), "case-folded repeated sample")
	notes.append({"keysound": "Chime"})
	check(not Prepare._bank_complete(notes, {"bell": wav, "other": wav}), "equal count, wrong names")


func _test_fade_parity() -> void:
	if not ClassDB.class_exists("UrgalHyCodec"):
		return # Extension-free runs still exercise the full software page above.
	var codec: Object = ClassDB.instantiate("UrgalHyCodec")
	check(codec.has_method("crossfade_rgba"), "native uniform crossfade registered")
	if not codec.has_method("crossfade_rgba"):
		return
	var wait := preload("res://engines/kogado_hy/profiles/sr_wait_page.gd").new()
	wait.background = Image.create(256, 1, false, Image.FORMAT_RGBA8)
	wait._target = Image.create(256, 1, false, Image.FORMAT_RGBA8)
	for x in 256:
		wait.background.set_pixel(x, 0, Color8(x, 255 - x, 3, 255))
		wait._target.set_pixel(x, 0, Color8(255 - x, x, 247, x))
	var src := wait.background.get_data()
	var dst := wait._target.get_data()
	for weight in 129:
		var native: PackedByteArray = codec.call("crossfade_rgba", src, dst, weight)
		check(native == wait._blend(weight), "native/software blend weight " + str(weight))
	for invalid in [-1, 129]:
		check(codec.call("crossfade_rgba", src, dst, invalid).is_empty(), "reject invalid weight")
	check(codec.call("crossfade_rgba", src, dst.slice(4), 64).is_empty(), "reject unequal snapshots")
	check(codec.call("crossfade_rgba", src.slice(1), dst.slice(1), 64).is_empty(), "reject partial pixels")


func _check_fade(p: Player, original: Image) -> void:
	var atlas := p.surface_renderer.load_surface("SR/Wait")
	var target := Image.create(640, 480, false, Image.FORMAT_RGBA8)
	target.fill(Color.BLACK)
	target.blit_rect(atlas.image, Rect2i(0, 0, 240, 72), Vector2i(384, 392))
	var src := original.get_data()
	var dst := target.get_data()
	var last := 0
	for tick: int in [0, 5, 11, 16, 23, 29, 32]:
		p._process((tick - last) / 30.0)
		last = tick
		var got := p.framebuffer.surface.image.get_data()
		var diffs := 0
		for i in got.size():
			if got[i] != ((src[i] * (32 - tick) + dst[i] * tick) >> 5):
				diffs += 1
		check(diffs == 0, "Window Play crossfade tick %d: %d channel mismatches" % [tick, diffs])
		check(p._performance.pending and not p.audio_mgr.bgm_player.playing, "slow prepare cannot be replaced by fade completion")


func _wait_prepare(p: Player) -> void:
	var until := Time.get_ticks_msec() + 15000
	while p._performance.pending and Time.get_ticks_msec() < until:
		await process_frame
	check(not p._performance.pending, "bounded prepare completion")


# Sample the signed-independent scalar RGB8/Q7 kernel, not the renderer
# under test. At p31, changed pixels can all have full destination weight
# even while ownership is still Swirl (mask >= 7 reaches weight 128).
func _original_swirl_samples(got: PackedByteArray, old: PackedByteArray, dst: PackedByteArray,
		mask: PackedByteArray, phase: int) -> bool:
	for i in range(0, mask.size(), 257):
		var q := (17 * clampi(int(mask[i]) + 8 * phase - 240, 0, 15) + 1) >> 1
		for lane in 4:
			var pos := 4 * i + lane
			if got[pos] != (old[pos] * (128 - q) + dst[pos] * q) >> 7:
				return false
	return true


# Private source only. Disable automatic processing during visual boundary
# checks; keep the worker and audio server running. Stage setup is not a
# presented Curtain: Wait and Swirl each own an independent delivery.
func _original_swirl_terminal(p: Player, code: String) -> bool:
	p._process(32.0 / 30.0) # Wait p32 is its own presentation.
	var until := Time.get_ticks_msec() + 15000
	while p._performance.pending and p._performance._swirl == null and p.musicu_renderer.curtain == null \
			and Time.get_ticks_msec() < until:
		p._process(0.0) # Admit a cached decode, not elapsed Swirl time.
		await process_frame
	var transport := p._performance
	var swirl = transport._swirl
	var renderer := p.musicu_renderer
	if swirl == null or renderer.curtain == null or renderer.curtain_title == null:
		check(false, "prepared Free Play must stage Wait → Swirl → Curtain: " + code)
		return false
	var fb := p.framebuffer as SubmittedFrame
	var image := fb.surface.image
	check(swirl.phase() == 0 and renderer.curtain.steps == 0 and image.get_data() == swirl._source
		and not transport.can_judge(), "retained Wait owns Swirl phase 0: " + code)
	p._process(16.0 / 30.0)
	var mid := image.get_data()
	check(swirl.phase() == 16 and mid != swirl._source and mid != swirl._target
		and _original_swirl_samples(mid, swirl._source, swirl._target, swirl._mask, 16)
		and renderer.curtain.steps == 0 and not transport.can_judge(),
		"authored Swirl midphase mixes both pages without starting the curtain: " + code)
	p._process(15.0 / 30.0)
	check(swirl.phase() == 31 and transport._swirl == swirl and renderer.curtain.steps == 0
		and _original_swirl_samples(image.get_data(), swirl._source, swirl._target, swirl._mask, 31)
		and not transport.can_judge(), "Swirl still owns p31 even if the raster has converged: " + code)
	var published := fb.submissions
	p._process(1.0 / 30.0)
	var terminal: bool = transport._swirl == null and renderer.curtain != null and renderer.curtain.steps == 0 \
		and transport.pending and not transport.can_judge() and not p.audio_mgr.bgm_player.playing \
		and not p.engine.musicu.is_playing and p.engine.musicu.current_pcm_pos == 0 \
		and p.engine.musicu.last_judgment == -1 and image.get_data() == swirl._target \
		and fb.submissions == published + 1
	check(terminal, "separate Swirl p32 publishes exact Curtain p0 before any chart/audio: " + code)
	return terminal


# Optional private-gate witness. Do not drive the chart clock or use the
# controller's key method, even in headless/Dummy mode.
func _original_first_note(game: String) -> void:
	var p := Player.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "attach original song fixture")
		p.free()
		return
	p.set_process(false)
	p.framebuffer.free()
	p.framebuffer = SubmittedFrame.new()
	p.add_child(p.framebuffer)
	p.surface_renderer.configure(p.vfs, p.framebuffer)
	p.framebuffer.resized.connect(p._forms.framebuffer_resized)
	if p.boot_game(game) != OK:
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
	var selector_wipe := preload("res://tests/kogado_hy/manual_page_wipe.gd").new()
	p._page_wipe = selector_wipe
	p.title_hovered = "free_play"
	key(KEY_ENTER)
	check(p.app_state == S.SONG_SELECT and selector_wipe.active(), "window Enter opens Free Play through Windmill")
	selector_wipe.advance(p, 1.1)
	selector_wipe.advance(p, 0.04)
	check(not selector_wipe.active(), "selector opens after the separate Windmill terminal delivery")
	var original: Image = p.framebuffer.surface.image.duplicate()
	var started := Time.get_ticks_usec()
	key(KEY_ENTER)
	print("Free Play cold dispatch us=", Time.get_ticks_usec() - started)
	check(p._performance.pending and not p.audio_mgr.bgm_player.playing, "visible cold frame before mixer starts")
	var image := p.framebuffer.surface.image
	_check_fade(p, original)
	await process_frame
	key(KEY_D)
	check(p._performance.pending and p.engine.musicu.last_judgment == -1, "no judgment during prepare")
	var request := p._performance._request
	key(KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT and p._performance._request != request
		and not p._performance.pending and not p._performance._owns_track()
		and not p.engine.musicu.is_playing, "Escape retires the pending game-song owner")
	# A title stream is allowed (and expected, 42254D requests Track14),
	# but it must not be mistaken for the canceled chart's stream.
	var title_path := p.engine.profile.title_bgm_path(game)
	var title_until := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < title_until and not p.audio_mgr.bgm_player.playing:
		await process_frame
	check(p.audio_mgr.owns_title_bgm() and p.audio_mgr.bgm_player.playing
		and p.audio_mgr.last_bgm_path == title_path and title_path.get_file() == "Track14.bgm"
		and not p._performance.can_judge(), "Escape restores only the authored Title Track14 owner")
	# A fast decode must not steal the Wait endpoint. ESC also discards a
	# completed but uncommitted prepared result.
	key(KEY_ENTER)
	var deadline_ready := Time.get_ticks_msec() + 10000
	while p._performance.pending and p._performance._prepared_song.is_empty() and Time.get_ticks_msec() < deadline_ready:
		await process_frame
	p._process(31.0 / 30.0)
	check(p._performance.pending and not p._performance._prepared_song.is_empty()
		and not p.audio_mgr.bgm_player.playing and not p.engine.musicu.is_playing, "staged decode waits for visual endpoint")
	key(KEY_ESCAPE)
	check(p.app_state == S.SONG_SELECT and p._performance._prepared_song.is_empty(), "ESC discards staged result")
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
	# Wrong bank: one sample resolves but the other 123 are absent. A
	# positive decode count alone cannot authorize this chart to start.
	var fixture := empty.get_current_dir().path_join("Song/SR01")
	assert(DirAccess.copy_absolute(game.path_join("Song/SR01/Song.pak"), fixture.path_join("Song.pak")) == OK)
	assert(DirAccess.copy_absolute(game.path_join("Song/SR02/Key.pak"), fixture.path_join("Key.pak")) == OK)
	assert(DirAccess.copy_absolute(game.path_join("Song/SR01/song.adp"), fixture.path_join("song.adp")) == OK)
	key(KEY_ENTER)
	await _wait_prepare(p)
	check(p._performance.error == "Keysounds unavailable" and not p.audio_mgr.bgm_player.playing
		and p.musicu_renderer.curtain == null, "reject partly decoded bank before audio: %s, playing=%s, loaded=%d" %
		[p._performance.error, p.audio_mgr.bgm_player.playing, p.musicu_keysounds_loaded])
	p.engine.game_dir = game
	key(KEY_ENTER)
	check(p._performance.pending and image.get_data() == original.get_data(),
		"retry reuses clean backdrop, not error frame")
	if not await _original_swirl_terminal(p, "SR01"):
		p.free()
		return
	var renderer := p.musicu_renderer
	check(renderer.tree.visible("TitleP") and renderer.tree.visible("Curtain18"),
		"prepared Free Play presents the full lowered curtain")
	if renderer.curtain != null:
		key(KEY_D)
		check(not p._performance.can_judge() and not p.audio_mgr.bgm_player.playing and p.engine.musicu.last_judgment == -1,
			"no song or early key during curtain")
		var strip := p.surface_renderer.load_surface("SR/SongCurtain")
		check(image.get_pixel(320, 252) == strip.image.get_pixel(320, 12), "strip pixels behind moving title")
		var title := renderer.curtain_title
		var opaque := 0
		for y in range(24, 188, 3):
			for x in range(0, 480, 3):
				var pixel := title.image.get_pixel(x, y)
				if pixel.a8 == 255 and image.get_pixel(82 + x, 56 + y) == pixel:
					opaque += 1
		check(opaque > 100, "song-specific title pixels visible in DFM bounds")
	p.set_process(true)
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
			check(mc.score == 35 and note.judged and mc.last_judgment == HyMusicuController.Judgment.GREAT,
				"natural playback and Window L hit the first note for 35 points")
			key(KEY_ESCAPE)
			check(p.app_state == S.MUSICU and not p._performance.can_judge(), "closing blocks keyboard")
			key(KEY_D)
			key(KEY_ESCAPE)
			p._process(21.0 / 30.0)
			check(p.app_state == S.MUSICU and renderer.tree.visible("Curtain18") and renderer.tree.frame("Curtain18") == 0,
				"fully lowered before returning")
			p._process(1.0 / 30.0)
			check(p.app_state == S.SONG_SELECT and renderer.curtain == null, "Escape returns to Free Play")
			await _check_preparation_corpus(p)
			p.free()
			return
	check(false, "first audio event before deadline")
	p.free()

# Exercise the decoder independently of the profile's unlock table. This is
# not a claim that a fresh player should be allowed to navigate all 17 songs.
func _check_preparation_corpus(p: Player) -> void:
	p.set_process(false)
	var all_song_ids: Array[int] = []
	for id in range(1, 21):
		all_song_ids.append(id)
	var catalog := p.engine.profile.free_play_songs(p.engine.game_dir, all_song_ids)
	check(catalog.size() == 17, "private asset preparation covers 17 released charts")
	var checked := 0
	var silent := 0
	for code in catalog:
		check(p.start_musicu_session(code) and p._performance.pending, "visible prepare (including warm cache): " + code)
		if not await _original_swirl_terminal(p, code):
			return
		check(p.musicu_renderer.curtain_title.image.get_size() == Vector2i(480, 188),
			"authored intro: " + code)
		p._process(81.0 / 30.0)
		check(p.musicu_renderer.curtain != null and p.musicu_renderer.curtain.steps == 81
			and p._performance.pending and not p._performance.can_judge()
			and not p.audio_mgr.bgm_player.playing and p.engine.musicu.current_pcm_pos == 0,
			"the full curtain still owns input at p81: " + code)
		p._process(1.0 / 30.0)
		var owned := p._performance.can_judge() and p.audio_mgr.last_bgm_path.get_base_dir().get_file() == code \
			and not p.engine.musicu.notes.is_empty() and p.musicu_keysounds_loaded > 0 \
			and p.musicu_renderer.song_bg_surface != null
		check(owned, "prepared song and owned track: " + code)
		if not owned:
			return # Do not inspect pre-projection records or mask a failed gate.
		check(p.engine.musicu.performance_rank == 1 and not p.engine.musicu.full_auto,
			"prepare keeps the selected Normal/manual profile: " + code)
		var required := {}
		for note in p.engine.musicu.notes:
			check(note.key in "asdfjkl;" and note.has("automatic") and not note.automatic, "Normal keyboard domain: " + code)
			checked += 1
			required[String(note.keysound).to_lower()] = true
			if p.audio_mgr.get_keysound_stream(note.keysound) == null:
				silent += 1
		check(p.musicu_keysounds_loaded == required.size(), "prepare exactly the chart's referenced samples: " + code)
		key(KEY_ESCAPE)
		p._process(22.0 / 30.0)
		check(p.app_state == S.SONG_SELECT, "cancel to Free Play: " + code)
	print("Prepared catalog note sounds: checked=", checked, " silent=", silent)
	check(checked == 4676 and silent == 0, "all 4,676 prepared catalog notes resolve to decoded audio")
	# Leave a final worker running when the player is unmounted.
	p.start_musicu_session("SR01")
	await process_frame
