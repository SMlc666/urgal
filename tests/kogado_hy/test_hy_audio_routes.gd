extends SceneTree

const Forms := preload("res://tests/kogado_hy/fixture_runtime_forms.gd")
## Asset-free SR01 dispatch + player gain regression. Optional original-data
## checks use the actual player input and script, not direct mixer commands.

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	call_deferred("_run")


func dispatch(vm: SR01ScriptVM, op: int, args: Array) -> void:
	vm.stack.assign([777])
	for arg in args:
		vm.stack.append(int(arg))
	vm.code = PackedByteArray([op, 0])
	vm.pc = 0
	check(vm.step() and vm.pc == 2 and vm.stack == [777], "stack mismatch for %02x" % op)


func _run() -> void:
	var vm := SR01ScriptVM.new()
	var received := []
	vm.audio_command.connect(func(cmd: String, args: Array): received.append([cmd, args]))
	for item in [
		[0x4D, [0, -100]], [0x4B, [1005]], [0x4B, [1006]],
		[0x57, [-100, 100]], [0x54, [45]], [0x55, []],
		[0x5B, [12, -17]], [0x58, [11, 1]], [0x59, [0]], [0x8E, [12]], [0x8F, []],
		[0x4E, [7, 0]], [0x4F, [1]], [0x51, [8, 1]], [0x52, [0]],
		[0x8A, [13]], [0x8B, []], [0x8C, [19]], [0x8D, []],
		[0x45, [200]],
	]:
		dispatch(vm, item[0], item[1])
		if item[0] in [0x4E, 0x8A]:
			check(vm.looping_bgm_id == item[1][0], "persist loop id")
		elif item[0] in [0x4F, 0x51, 0x52, 0x8B, 0x8C, 0x8D]:
			check(vm.looping_bgm_id == -1, "one-shot/stop must not persist a loop")
		elif item[0] == 0x58:
			check(vm.active_env_id == 11 and vm.active_env_pair == Vector2i(12, -17), "active env pair")
		elif item[0] in [0x59, 0x8F]:
			check(vm.active_env_id == -1, "stop clears environment")
	check(received == [
		["VOICE_PLAY", [1005, Vector2i(0, -100)]], ["VOICE_PLAY", [1006, Vector2i.ZERO]],
		["SE_ONCE", [45, Vector2i(-100, 100)]], ["SE_STOP", []],
		["ENV_PLAY", [11, true, Vector2i(12, -17)]], ["ENV_STOP", [false]],
		["ENV_PLAY", [12, false, Vector2i.ZERO]], ["ENV_STOP", [true]],
		["BGM_PLAY", [7, true, false]], ["BGM_STOP", [true]],
		["BGM_PLAY", [8, false, true]], ["BGM_STOP", [false]],
		["BGM_PLAY", [13, true, true]], ["BGM_STOP", [true]],
		["BGM_PLAY", [19, false, true]], ["BGM_STOP", [true]],
	], "audio command order, flags, or one-use position pair changed")
	check(vm.pending_voice_id == 1006 and vm.text_speed == 200, "text speed cannot replace voice id")

	var player := KogadoHyMainPlayer.new()
	player.engine.vm = vm
	player._ensure_initialized()
	player.audio_mgr._ensure_players()
	player.config_state.bgm_vol = 80
	player.config_state.se_vol = 80
	player.config_state.voice_vol = 80
	player.config_state.rear_vol = 80
	vm.audio_command.connect(player._on_vm_audio)
	received.clear()
	for item in [[0x50, 70], [0x53, 25], [0x4C, 50], [0x56, 40], [0x5A, 75], [0x83, 0]]:
		dispatch(vm, item[0], [item[1]])
		dispatch(vm, item[0], [-1])
		dispatch(vm, item[0], [101])
	check(received.size() == 6 and vm.rain_volume_pct == 0, "reject invalid gain without clamping")
	player.apply_config()
	var audio := player.audio_mgr
	check(is_equal_approx(audio.bgm_player.volume_linear, 0.2), "BGM gain and rain independent")
	check(is_equal_approx(audio.voice_player.volume_linear, 0.4), "voice gain")
	check(is_equal_approx(audio.se_player.volume_linear, 0.32), "SE gain")
	check(is_equal_approx(audio.env_player.volume_db, -16.0), "environment gain")
	var generation := audio._async_generation
	audio.stop_bgm()
	audio._finish_async_bgm("late", "late", AudioStreamWAV.new(), generation, Callable())
	check(audio.bgm_player.stream == null, "late asynchronous completion must not restart stopped BGM")
	var sample := AudioStreamWAV.new()
	audio._finish_async_bgm("vm", "vm", sample, audio._async_generation, Callable(), true)
	check(is_equal_approx(audio.bgm_player.volume_db, -32.0), "VM starts at 80 x 25 percent")
	dispatch(vm, 0x50, [0])
	audio._process(1.0 / 60.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -32.0), "half tick holds gain")
	audio._process(1.0 / 60.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -32.8), "second half tick advances gain")
	audio._process(1.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -100.0), "zero is native mute")
	dispatch(vm, 0x50, [51])
	audio._process(1.0)
	check(is_equal_approx(audio.bgm_player.volume_db, -24.0), "integer target and clamped overshoot")
	audio._finish_async_bgm("ordinary", "ordinary", sample, audio._async_generation, Callable())
	audio._process(1.0)
	check(is_equal_approx(audio.bgm_player.volume_linear, 0.408), "non-VM playback retains its linear gain")
	await _env_fades(player, vm)
	await _event_lookup()
	player.free()
	await _fade_slots()
	await _title_bgm()
	await _worker_and_clock()

	var dir := OS.get_environment("URGAL_SR_DIR")
	if dir.is_empty():
		dir = OS.get_environment("KOGADO_SR_DIR")
	if not dir.is_empty():
		await _real_routes(dir)
		await _real_title_bgm(dir)
		await create_timer(0.15).timeout # Allow the audio thread to retire stopped streams.
	print("SR01 audio routes: failures=", failures)
	quit(1 if failures else 0)



class HeldDecode extends RefCounted:
	var entered := Semaphore.new()
	var release := Semaphore.new()

	func run() -> String:
		entered.post()
		release.wait()
		return "cancelled work"


class MainCodecCounter extends RefCounted:
	var calls := 0

	func decode_adp1_pcm(_raw: PackedByteArray) -> PackedByteArray:
		calls += 1
		return PackedByteArray()


func _await_condition(condition: Callable) -> bool:
	var timeout := Time.get_ticks_msec() + 5000
	while not condition.call():
		if Time.get_ticks_msec() >= timeout:
			return false
		await process_frame
	return true


func _worker_and_clock() -> void:
	var scratch := DirAccess.create_temp("urgal-hy-worker")
	check(scratch != null and ClassDB.class_exists("UrgalHyCodec"), "native generated audio worker prerequisites")
	if scratch == null or not ClassDB.class_exists("UrgalHyCodec"):
		return
	var adp := "ADP1".to_ascii_buffer()
	adp.resize(16 + 22050)
	adp.encode_u32(4, 44100)
	adp.encode_u32(8, 44100)
	adp.encode_u32(12, 1)
	var next := scratch.get_current_dir().path_join("next.adp")
	var latest := scratch.get_current_dir().path_join("latest.adp")
	for path in [next, latest]:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			check(false, "prepare native ADP1")
			return
		var raw := adp.duplicate()
		if path == next:
			raw[16] = 0x17 # A distinct nonmusical decoder input for the retired request.
		file.store_buffer(raw)
		file.close()
	var mixer := HyAudioManager.new()
	root.add_child(mixer)
	var main_codec := MainCodecCounter.new()
	mixer.codec = main_codec
	var worker := HyAudioJobQueue.create(mixer)
	mixer._bgm_jobs = worker
	var blocked := HeldDecode.new()
	var completed: Array[String] = []
	worker.submit(blocked.run, func(_result): completed.append("stale"))
	var entered := await _await_condition(blocked.entered.try_wait)
	check(entered, "background task reached its blocked gate")
	mixer._queue_bgm_file(next, true, "next", func(_wav): completed.append("next"), false)
	mixer._queue_bgm_file(latest, true, "latest", func(wav):
		completed.append("latest" if wav != null else "failed"), false)
	await process_frame
	await process_frame
	check(completed.is_empty() and mixer.bgm_player.stream == null, "frames proceed while retired decode is still active")
	check(mixer.current_bgm_presence() == null, "pending latest BGM is unknown, not stopped")
	blocked.release.post()
	var observed := await _await_condition(func(): return not completed.is_empty())
	check(observed and completed == ["latest"] and mixer.last_bgm_path == latest and mixer.bgm_player.playing
		and mixer.bgm_player.stream.data.size() == 88200 and main_codec.calls == 0,
		"only latest result starts playback through its own native codec; no calls on main codec")
	check(mixer.current_bgm_presence() == true, "actual current playback qualifies after its own decode")
	# Real worker completion vs synchronous replacement of the same
	# generated ADP1. The sync path must retire a queued predecessor,
	# but publish the exact same PCM, loop and ordinary gain.
	var worker_stream := mixer.bgm_player.stream as AudioStreamWAV
	var worker_player := mixer.bgm_player
	var worker_gain := worker_player.volume_linear
	var pending := HeldDecode.new()
	worker.submit(pending.run, func(_result): completed.append("held"))
	check(await _await_condition(pending.entered.try_wait), "replacement predecessor reaches active worker")
	mixer._queue_bgm_file(next, true, "retire", func(_wav): completed.append("retired"), false)
	var pending_generation := mixer._async_generation
	mixer.codec = ClassDB.instantiate("UrgalHyCodec")
	var synchronous := mixer.play_bgm_file(latest, true)
	check(synchronous != null and worker_stream != null and synchronous.data == worker_stream.data
		and synchronous.loop_mode == worker_stream.loop_mode and synchronous.loop_end == worker_stream.loop_end
		and synchronous.mix_rate == worker_stream.mix_rate and synchronous.format == worker_stream.format
		and synchronous.stereo == worker_stream.stereo and mixer.bgm_player == worker_player
		and mixer.bgm_player.stream == synchronous and is_equal_approx(mixer.bgm_player.volume_linear, worker_gain)
		and mixer.last_bgm_path == latest and mixer._async_generation == pending_generation + 1,
		"sync replacement installs the same decoded PCM/loop and retires pending worker generation")
	check(mixer.current_bgm_presence() == true, "cancelled draining decoder cannot weaken current slot coverage")
	pending.release.post()
	check(await _await_condition(func(): return worker._task < 0) and completed == ["latest"]
		and mixer.bgm_player.stream == synchronous, "drained predecessor may not overwrite synchronous playback")
	if synchronous != null:
		print("HY_AUDIO_OWNER_PCM ", synchronous.data.size(), " ", HySaveFormat.slot_digest(synchronous.data).hex_encode())
	var clock := UrgalSampleAudioClock.new()
	clock.attach_player(mixer.bgm_player)
	clock.start()
	await create_timer(0.05).timeout
	clock.pause()
	check(mixer.current_bgm_presence() == null, "paused BGM is not an observed stopped slot")
	var hold := clock.get_time_sec()
	await create_timer(0.05).timeout
	check(hold == clock.get_time_sec(), "paused live clock does not add elapsed mixer time")
	clock.resume()
	check(not mixer.bgm_player.stream_paused, "resume restores the real stream")
	check(mixer.current_bgm_presence() == true, "resume restores current playing witness")
	check(mixer.push_video_pcm_bytes(PackedByteArray([0,0,0,0])) == 0,
		"absent playback cannot report accepted video samples")

	var valid_wave := "524946462800000057415645666d7420100000000100010044ac00008858010002001000646174610400000000000000".hex_decode()
	var audible := mixer.decode_riff_wav(valid_wave)
	check(audible != null and audible.mix_rate == 44100 and audible.data.size() == 4, "bounded PCM remains playable")
	var no_rate := valid_wave.duplicate()
	no_rate.encode_u32(24, 0)
	var truncated := valid_wave.slice(0, valid_wave.size() - 1)
	check(mixer.decode_riff_wav(no_rate) == null and mixer.decode_riff_wav(truncated) == null,
		"refuse impossible sample rate and physically short RIFF")
	check(HyAudioManager._ms_pcm_bytes(9, 10, 1) == 12
		and HyAudioManager._ms_pcm_bytes(14, 14, 2) == 8
		and HyAudioManager._ms_pcm_bytes(HyAudioManager.MAX_AUDIO_PCM_BYTES, 65535, 1) == 0,
		"MS ADPCM validates bounded allocation before decode and accounts for partial blocks")

	var draining := HeldDecode.new()
	worker.submit(draining.run, func(_result): completed.append("disposed"))
	check(await _await_condition(draining.entered.try_wait), "second task started before owner release")
	mixer.queue_free()
	await process_frame
	await process_frame
	check(not is_instance_valid(mixer) and is_instance_valid(worker) and completed == ["latest"],
		"owner queues free without waiting on an in-flight worker")
	var worker_ref: WeakRef = weakref(worker)
	draining.release.post()
	check(await _await_condition(func(): return worker_ref.get_ref() == null) and completed == ["latest"],
		"drained worker releases itself without publishing to the disposed owner")
	# The Dummy backend can be a mix ahead of scene teardown. Allow that
	# retired playback to be released before this test's SceneTree quits.
	await create_timer(0.15).timeout


func _title_bgm() -> void:
	var scratch := DirAccess.create_temp("urgal-title-bgm")
	check(scratch != null, "Title BGM fixture directory")
	if scratch == null:
		return
	scratch.make_dir("BGM")
	var game_dir := scratch.get_current_dir()
	var path := game_dir.path_join("BGM/Track14.bgm")
	var fixture := FileAccess.open(path, FileAccess.WRITE)
	var pcm := PackedByteArray()
	pcm.resize(4 * 44100)
	pcm.encode_s16(0, -100)
	var header := "524946460000000057415645666d7420100000000100020044ac000010b10200040010006461746100000000".hex_decode()
	header.encode_u32(4, pcm.size() + 36)
	header.encode_u32(40, pcm.size())
	fixture.store_buffer(header)
	fixture.store_buffer(pcm)
	fixture.close()
	var p := KogadoHyMainPlayer.new()
	root.add_child(p)
	p.set_process(false)
	p.audio_mgr.set_process(false)
	p.engine.game_dir = game_dir
	p.engine.profile = SrTitleProfile.new()
	p.engine.vm = SR01ScriptVM.new()
	Forms.bind_map_and_system(p)
	p.engine.vm.bgm_volume_pct = 12
	p.config_state.bgm_vol = 70
	p.apply_config()
	p.enter_title()
	var a := p.audio_mgr
	var title_loop := a.bgm_player.stream as AudioStreamWAV
	var generation := a._async_generation
	check(title_loop != null and a.last_bgm_path == path and a.bgm_player.playing, "Title explicitly requests original Track14")
	check(a.current_bgm_presence() == true, "already-running Title loop is actual playback without a new START")
	if title_loop != null:
		check(title_loop.loop_mode == AudioStreamWAV.LOOP_FORWARD and title_loop.loop_end == 44100,
			"Title loops exact PCM extent")
	check(is_equal_approx(a.bgm_player.volume_db, -12.0), "Title uses native master gain, not stale script percentage")
	p.config_state.bgm_vol = 50
	p.apply_config()
	a._process(1.0)
	check(is_equal_approx(a.bgm_player.volume_db, -20.0), "Option master changes gain without restarting Title")
	p._render_current_state()
	p.open_config_menu()
	p.close_system_screen()
	p.open_load_menu()
	check(not p.load_slot(0), "Empty Load stays in the title audio lifecycle")
	p.close_system_screen()
	p.open_album_menu()
	p.submit_title_return()
	check(a.bgm_player.stream == title_loop and a._async_generation == generation and a.bgm_player.playing,
		"Redraw, modals and Album tour retain the same playback, not only the same cached bytes")
	check(a.current_bgm_presence() == true, "existing menu return keeps the independent current slot witness")
	p.open_music_mode()
	check(not a.bgm_player.playing and a._fading_bgm.stream == title_loop and a._fading_bgm.playing,
		"Music menu fades outgoing Title playback while independent transport stays stopped")
	check(a.current_bgm_presence() == false, "outgoing-only fade does not count as current playback or silence")
	p.enter_title()
	check(a.bgm_player.stream == title_loop and a.bgm_player.playing and a._async_generation > generation,
		"Genuine re-entry starts a new playback on the same cached loop")
	a.stop_title_bgm(false)
	check(a.play_vm_bgm(path, true, false), "Prepare a script-owned loop on the same bytes")
	var script_player := a.bgm_player
	p.app_state = p.AppState.AVG
	p.enter_title()
	check(a.bgm_player != script_player and a._fading_bgm == script_player and a.bgm_player.stream == title_loop,
		"Returning from a real script owner swaps audio slots without keeping that owner as Title")
	var request_before_quit := a._async_generation
	p.title_modal = "exit"
	var quit_event := p._actions.title("yes")
	check(quit_event == "exit_confirm" and not a.bgm_player.playing and not a._fading_bgm.playing,
		"Confirmed native Quit cuts Title immediately")
	a._finish_async_bgm(path, path + "|1|-1", title_loop, request_before_quit, Callable(), true)
	check(not a.bgm_player.playing, "Late Title decode cannot resurrect after confirmed Quit")
	p.free()
	var absent := KogadoHyMainPlayer.new()
	root.add_child(absent)
	absent.engine.game_dir = game_dir.path_join("not-present")
	absent.engine.profile = SrTitleProfile.new()
	absent.enter_title()
	check(absent.app_state == absent.AppState.TITLE and not absent.audio_mgr.bgm_player.playing,
		"Missing audio never blocks Title")
	check(absent.audio_mgr.current_bgm_presence() == false, "missing title loop is observed stopped; no pending decode")
	absent.free()


func _real_title_bgm(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	var isolated = load("res://tests/kogado_hy/isolated_player.gd")
	check(isolated.attach(root, p), "Isolate actual title-audio test saves")
	var before := Time.get_ticks_usec()
	var booted := p.boot_game(dir) == OK
	var boot_ms := (Time.get_ticks_usec() - before) / 1000.0
	check(booted and p.is_title_boot_ready(), "Boot and present real title without an audio readiness barrier")
	if booted:
		var a := p.audio_mgr
		var wav := a.bgm_player.stream as AudioStreamWAV
		check(a.last_bgm_path == dir.rstrip("/").path_join("BGM/Track14.bgm") and wav != null and a.bgm_player.playing,
			"Real title attaches original Track14")
		if wav != null:
			var pcm := wav.data
			var sha := HashingContext.new()
			sha.start(HashingContext.HASH_SHA256)
			sha.update(pcm)
			var pcm_hash := sha.finish().hex_encode()
			var first_nonzero := -1
			for i in range(mini(44100, pcm.size() / 4)):
				if pcm.decode_s16(i * 4) != 0 or pcm.decode_s16(i * 4 + 2) != 0:
					first_nonzero = i
					break
			check(wav.stereo and wav.format == AudioStreamWAV.FORMAT_16_BITS and wav.mix_rate == 44100
				and wav.loop_mode == AudioStreamWAV.LOOP_FORWARD and wav.loop_end == 12398412,
				"Real Track14 format and whole original loop bounds")
			check(pcm_hash == "102f38e19d478212a8e76ed0feea0021a6b5e2e1eb237ceb464bb573b649f127" and first_nonzero == 22173,
				"Real title PCM equals original signed stereo bytes and original onset")
			print("Title PCM sha256=", pcm_hash, " onset_frame=", first_nonzero, " synchronous test boot_ms=", boot_ms)
		var gen := a._async_generation
		p.open_album_menu()
		p.submit_title_return()
		check(isolated.finish_title_return(p) and a.bgm_player.stream == wav and a._async_generation == gen,
			"Actual Album return Noise preserves Track14 playback identity and request")
		p._actions.title("start")
		if p.title_modal == "side":
			p._actions.title("dacapo")
		check(not a.owns_title_bgm() and a._fading_bgm.stream == wav and not a.bgm_player.playing,
			"Real Title Start hands Track14 to the actual outgoing BGM slot")
	p.queue_free()
	await process_frame


class EnvSource extends RefCounted:
	func has_entry(path: String) -> bool:
		return path == "012"

	func read_entry(_path: String) -> PackedByteArray:
		var adp := "414450310000000044ac000001000000".hex_decode()
		adp.encode_u32(4, 44100)
		adp.resize(16 + 22050)
		return adp


class OrderedEffectSource extends EnvSource:
	var reads: Array[String] = []
	func has_entry(path: String) -> bool:
		return path in ["012", "0012", "013", "0013", "0014", "015", "0015"]
	func read_entry(path: String) -> PackedByteArray:
		reads.append(path)
		if path == "013":
			return PackedByteArray()
		if path == "015":
			return "not-a-wave-fixture".to_ascii_buffer()
		return super.read_entry(path)


func _event_lookup() -> void:
	var mixer := HyAudioManager.new()
	root.add_child(mixer)
	var src := OrderedEffectSource.new()
	var vfs := UrgalVFS.new()
	vfs.mount_provider("EvSE", src)
	mixer.configure(ClassDB.instantiate("UrgalHyCodec"), vfs)
	var se := mixer.play_se_id(12, false, Vector2i(9, -4))
	var env := mixer.play_env_id(12, true, Vector2i(-2, 5))
	check(se != null and env != null and se.data == env.data and src.reads == ["012", "012"]
		and mixer.se_player != mixer.env_player and mixer.se_player.stream == se and mixer.env_player.stream == env
		and se.loop_mode == AudioStreamWAV.LOOP_DISABLED and env.loop_mode == AudioStreamWAV.LOOP_FORWARD
		and mixer.se_placement.raw == Vector2i(9, -4) and mixer.env_placement.raw == Vector2i(-2, 5),
		"SE and ENV share source order but publish independent real playback/placement")
	check(mixer.play_se_id(13) == null and mixer.se_player.stream == se
		and mixer.play_env_id(13) == null and mixer.env_player.stream == null
		and src.reads == ["012", "012", "013", "013"], "empty first existing entry cannot fall through; SE/ENV retirement remains distinct")
	check(mixer.play_se_id(14) != null and mixer.play_env_id(14) != null
		and src.reads == ["012", "012", "013", "013", "0014", "0014"],
		"only absent primary selects the next authored source")
	var retained := mixer.se_player.stream
	check(mixer.play_se_id(15) == null and mixer.se_player.stream == retained
		and mixer.play_env_id(15) == null and mixer.env_player.stream == null
		and src.reads == ["012", "012", "013", "013", "0014", "0014", "015", "015"],
		"malformed nonempty primary also blocks fallback; distinct retirement remains intact")
	if se != null:
		print("HY_EVENT_OWNER_PCM ", se.data.size(), " ", HySaveFormat.slot_digest(se.data).hex_encode())
	mixer.stop_all()
	mixer.queue_free()
	await create_timer(0.1).timeout


func _env_fades(p: KogadoHyMainPlayer, vm: SR01ScriptVM) -> void:
	var a := p.audio_mgr
	a.reparent(root, false) # Keep the synthetic player out of _ready auto-boot.
	a.set_process(false)
	var vfs := UrgalVFS.new()
	vfs.mount_provider("EvSE", EnvSource.new())
	a.configure(ClassDB.instantiate("UrgalHyCodec"), vfs)
	p.config_state.se_vol = 75
	p.config_state.rear_vol = 41
	dispatch(vm, 0x5A, [50])
	dispatch(vm, 0x58, [12, 1])
	check(a.env_player.playing and is_equal_approx(a.env_player.volume_db, -100.0), "explicit ENV fade-in begins muted")
	await create_timer(0.08).timeout
	var original := a.env_player.stream
	a._process(1.0 / 60.0)
	check(is_equal_approx(a.env_player.volume_db, -100.0), "ENV waits a full tick")
	a._process(1.0 / 60.0)
	check(is_equal_approx(a.env_player.volume_db, -39.2), "ENV first tick")
	a._process(1.0)
	check(is_equal_approx(a.env_player.volume_db, -25.2), "ENV integer front target 37")
	dispatch(vm, 0x59, [1])
	a._process(1.0 / 30.0)
	check(a.env_player.playing and is_equal_approx(a.env_player.volume_db, -26.0), "explicit ENV stop ramps down")
	dispatch(vm, 0x8E, [12])
	check(a.env_player.stream == original and is_equal_approx(a.env_player.volume_db, -26.0), "matching play cancels stop without restart")
	a._process(1.0 / 30.0)
	check(is_equal_approx(a.env_player.volume_db, -25.2), "resume from current gain")
	dispatch(vm, 0x5B, [0, 1])
	dispatch(vm, 0x8E, [12])
	check(a.env_player.stream != original and is_equal_approx(a.env_player.volume_db, -32.0), "new raw pair starts at rear target 20")
	await create_timer(0.08).timeout
	dispatch(vm, 0x5A, [0])
	a._process(1.0)
	check(a.env_player.playing and is_equal_approx(a.env_player.volume_db, -100.0), "mute alone retains loop")
	dispatch(vm, 0x8F, [])
	check(not a.env_player.playing, "muted stop releases immediately")
	dispatch(vm, 0x5A, [100])
	dispatch(vm, 0x8E, [12])
	await create_timer(0.08).timeout
	dispatch(vm, 0x59, [0])
	check(not a.env_player.playing, "explicit hard stop")
	a.reparent(p, false)


func _fade_slots() -> void:
	var a := HyAudioManager.new()
	root.add_child(a)
	a.set_process(false)
	var wav := AudioStreamWAV.new()
	wav.mix_rate = 44100
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	var silence := PackedByteArray()
	silence.resize(88200)
	wav.data = silence
	wav.loop_end = 44100
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	a.set_bgm_gain(100, 51)
	a._finish_async_bgm("a", "a", wav, a._async_generation, Callable(), true)
	await create_timer(0.08).timeout
	var first := a.bgm_player
	var gen := a._async_generation
	check(a.play_vm_bgm("a", true, true) and a._async_generation == gen, "same source/loop never restarts")
	a.stop_vm_bgm(true)
	a._finish_async_bgm("stale", "stale", wav, gen, Callable(), true)
	check(first == a._fading_bgm and first.playing and not a.bgm_player.playing, "fade preserves player and rejects stale completion")
	a.stop_vm_bgm(true)
	a._process(25.0 / 30.0)
	check(first.playing and is_equal_approx(first.volume_db, -39.6), "odd gain retains final tick despite second stop")
	a._process(1.0 / 30.0)
	check(not first.playing and first.stream == null, "release at zero")
	a._finish_async_bgm("b", "b", wav, a._async_generation, Callable(), true)
	await create_timer(0.08).timeout
	a.stop_vm_bgm(false)
	check(not a.bgm_player.playing and not a._fading_bgm.playing, "no-fade option releases immediately")
	a._finish_async_bgm("c", "c", wav, a._async_generation, Callable(), true)
	await create_timer(0.08).timeout
	a.stop_vm_bgm(true)
	a._finish_async_bgm("ordinary", "ordinary", wav, a._async_generation, Callable())
	await create_timer(0.08).timeout
	check(not a._fading_bgm.playing and a.bgm_player.playing, "ordinary playback clears tail")
	a.stop_all()
	a.free()
	await create_timer(0.1).timeout


func _real_routes(dir: String) -> void:
	var p := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, p):
		check(false, "Cannot isolate live test saves")
		p.free()
		return
	p.set_process(false)
	if (not p.engine.is_booted and p.boot_game(dir) != OK) or not p.start_side("dacapo"):
		check(false, "cannot boot Da Capo")
		p.free()
		return
	var vm := p.engine.vm
	check(preload("res://tests/kogado_hy/isolated_player.gd").advance_a01_intro(p), "Da Capo presents the 5 s and 3 s script waits before the letter")
	var a := p.audio_mgr
	if p.engine.vm.dispatch_override and p.engine.vm.revealing_text:
		p._process(10.0) # first line ignores early advances
	for i in range(40):
		if a.last_voice_id == 1005 or vm.halted:
			break
		p.advance_or_confirm()
	check(a.last_voice_id == 1005 and a.voice_player.stream != null, "Da Capo input must load original voice 1005")
	print("Da Capo reached voice ", a.last_voice_id, " at PC ", vm.pc)
	# Probe later commands independently; verify code boundaries/arguments first.
	for site in [[0x3c2, 0x8E, 12], [0x436, 0x8A, 13], [0x812, 0x54, 45]]:
		var pc := int(site[0])
		if vm.script_id != 1 or vm.code.decode_u16(pc) != site[1] or vm.code.decode_u16(pc - 6) != 1 or vm.code.decode_s32(pc - 4) != site[2]:
			check(false, "unexpected scr0001 revision at %x" % pc)
			break
		vm.resume_click()
		vm.pc = pc - 6
		check(vm.step() and vm.step(), "unable to step original command at %x" % pc)
	check(a.last_env_id == 12 and a.env_player.stream != null, "environment 12")
	a.set_process(false)
	var env_loop := a.env_player.stream
	var previous_pc := vm.pc
	p.config_state.se_vol = 100
	p.apply_config()
	a._process(2.0)
	await create_timer(0.08).timeout
	check(vm.code.decode_u16(0x438) == 0x8F, "original scr0001 ENV stop opcode")
	vm.pc = 0x438
	check(vm.step() and vm.active_env_id == -1 and a.env_player.playing, "forget saved ENV immediately, retain playback")
	a._process(49.0 / 30.0)
	check(a.env_player.stream == env_loop and is_equal_approx(a.env_player.volume_db, -39.2), "actual ENV tick 49")
	a._process(1.0 / 30.0)
	check(not a.env_player.playing, "actual ENV tick 50 releases")
	vm.pc = 0x3bc
	check(vm.step() and vm.step() and a.env_player.playing and is_zero_approx(a.env_player.volume_db), "original 8E starts at target")
	vm.pc = previous_pc
	check(a.last_bgm_path.get_file() == "Track13.bgm" and a.bgm_player.stream != null, "BGM 13")
	check(a.last_se_id == 45 and a.se_player.stream != null, "SE 45")
	print("Original channels: ", a.last_bgm_path.get_file(), " / SE ", a.last_se_id, " / env ", a.last_env_id)
	if a.bgm_player.stream is AudioStreamWAV:
		check(a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD, "0x8A must loop")
	await create_timer(0.08).timeout
	# The probed PC is on a real instruction boundary. Save with two loops,
	# switch to different audio, then load without executing another opcode.
	vm.bgm_volume_pct = 37
	vm.env_volume_pct = 74
	vm.pending_env_pair = Vector2i(7, 99)
	p.config_state.bgm_vol = 80
	p.config_state.se_vol = 50
	p.config_state.rear_vol = 20
	var pc_before := vm.pc
	check(p.save_slot(7) == OK, "save real loops")
	a.stop_bgm()
	a.play_env_id(12, true, Vector2i(7, 99))
	a.play_se_id(45)
	a.play_voice_id(1005, dir, 1)
	await create_timer(0.08).timeout
	var stale_generation := a._async_generation
	check(p.load_slot(7), "restore real loops")
	vm = p.engine.vm
	check(vm.pc == pc_before and vm.event_log.is_empty(), "no opcode replay")
	check(a.bgm_player.playing and a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and a.last_bgm_path.get_file() == "Track13.bgm", "real looping Track13 resumed")
	check(a.env_player.playing and a.env_player.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and a.last_env_id == 12 and a.env_placement.raw == Vector2i.ZERO, "restore active environment placement")
	check(vm.pending_env_pair == Vector2i(7, 99) and not a.voice_player.playing and not a.se_player.playing, "keep pending pair, stop transient channels")
	check(is_equal_approx(a.bgm_player.volume_db, -28.4) and is_equal_approx(a.env_player.volume_db, -25.2), "restore loop gain sources")
	var active_env := a.env_player.stream
	dispatch(vm, 0x8F, [])
	a._process(1.0 / 30.0)
	await create_timer(0.08).timeout
	check(p.load_slot(7) and a.env_player.stream == active_env, "reuse identical active environment")
	vm = p.engine.vm
	a._process(1.0)
	check(a.env_player.playing and is_equal_approx(a.env_player.volume_db, -25.2), "load cancels pending ENV stop")
	check(a._async_generation != stale_generation, "invalidate pending pre-load BGM")
	await create_timer(0.08).timeout
	check(vm.load_script(p.vfs.read_bytes("Script/scr0112")), "original ENV gain script")
	p.config_state.se_vol = 100
	vm.env_volume_pct = 100
	p.apply_config()
	a._process(2.0)
	for site in [[0xa0c, 30, -0.8, -28.0], [0xa76, 100, -27.2, 0.0]]:
		var pos := int(site[0])
		if vm.code.decode_u16(pos) != 0x5A or vm.code.decode_u16(pos - 6) != 1 or vm.code.decode_s32(pos - 4) != site[1]:
			check(false, "unexpected scr0112 ENV gain site %x" % pos)
			break
		vm.pc = pos - 6
		check(vm.step() and vm.step(), "step original 0x5A")
		a._process(1.0 / 30.0)
		check(is_equal_approx(a.env_player.volume_db, site[2]), "first ENV gain tick")
		a._process(34.0 / 30.0)
		check(a.env_player.stream == active_env and is_equal_approx(a.env_player.volume_db, site[3]), "35th ENV gain tick, no restart")
	var active_track := a.bgm_player.stream
	p.config_state.bgm_vol = 100
	check(vm.load_script(p.vfs.read_bytes("Script/scr0002")), "original BGM gain script")
	vm.bgm_volume_pct = 100
	p.apply_config()
	a._process(2.0)
	for site in [[0x50ac, 50, 0.0, -0.8, -20.0], [0x5156, 100, -20.0, -19.2, 0.0]]:
		var pos := int(site[0])
		if vm.code.decode_u16(pos) != 0x50 or vm.code.decode_u16(pos - 6) != 1 or vm.code.decode_s32(pos - 4) != site[1]:
			check(false, "unexpected scr0002 gain site %x" % pos)
			break
		vm.pc = pos - 6
		check(vm.step() and vm.step() and vm.bgm_volume_pct == site[1], "step original 0x50")
		check(is_equal_approx(a.bgm_player.volume_db, site[2]), "command only sets target")
		a._process(1.0 / 30.0)
		check(is_equal_approx(a.bgm_player.volume_db, site[3]), "first BGM tick")
		a._process(24.0 / 30.0)
		check(is_equal_approx(a.bgm_player.volume_db, site[4]), "25th BGM tick")
		check(a.bgm_player.stream == active_track and a.bgm_player.playing, "same playing loop throughout")
	check(vm.load_script(p.vfs.read_bytes("Script/scr0001")), "loop script")
	var previous := a.bgm_player
	var generation := a._async_generation
	_step_bgm(vm, 0x436, 0x8A, 13)
	check(a.bgm_player == previous and a._async_generation == generation, "repeat original Track13 without restarting")
	_step_bgm(vm, 0x7f2, 0x8B)
	check(previous == a._fading_bgm and previous.playing and previous.stream == active_track and not a.bgm_player.playing, "0x8B preserves playing source")
	a._process(1.0 / 30.0)
	check(is_equal_approx(previous.volume_db, -0.8), "outgoing gain after first tick")
	_step_bgm(vm, 0xb44, 0x8A, 13)
	await create_timer(0.08).timeout
	check(previous.playing and a.bgm_player.playing and is_zero_approx(a.bgm_player.volume_db), "start at full target alongside fading slot")
	var second := a.bgm_player
	check(vm.load_script(p.vfs.read_bytes("Script/scr0106")), "one-shot script")
	_step_bgm(vm, 0x1108, 0x8C, 19)
	await create_timer(0.08).timeout
	check(a.bgm_player == previous and a._fading_bgm == second and second.playing and second.stream == active_track, "replacement evicts oldest tail only")
	check(a.last_bgm_path.get_file() == "Track19.bgm" and a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED, "0x8C one-shot")
	_step_bgm(vm, 0x11dc, 0x8D)
	check(a._fading_bgm == previous and previous.playing and not second.playing, "0x8D retires one-shot")
	check(p.load_slot(7) and not a._fading_bgm.playing and a.bgm_player.playing, "load clears outgoing slot")
	await create_timer(0.08).timeout
	vm = p.engine.vm
	dispatch(vm, 0x51, [13, 1])
	await create_timer(0.08).timeout
	check(a._fading_bgm.playing and a.bgm_player.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED, "same ID different loop must transition")
	dispatch(vm, 0x52, [0])
	check(not a._fading_bgm.playing, "explicit immediate stop also drops older tail")
	dispatch(vm, 0x55, [])
	dispatch(vm, 0x8F, [])
	a._process(2.0)
	check(not a.bgm_player.playing and not a.se_player.playing and not a.env_player.playing, "stop routes")
	a.stop_all()
	p.free()


func _step_bgm(vm: SR01ScriptVM, pos: int, op: int, track: int = -1) -> void:
	if vm.code.decode_u16(pos) != op or (track >= 0 and (vm.code.decode_u16(pos - 6) != 1 or vm.code.decode_s32(pos - 4) != track)):
		check(false, "unexpected BGM script at %x" % pos)
		return
	vm.pc = pos - 6 if track >= 0 else pos
	check((track < 0 or vm.step()) and vm.step(), "original BGM opcode %x" % op)
