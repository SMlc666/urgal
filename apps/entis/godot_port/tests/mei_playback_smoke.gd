extends SceneTree

const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")
const TestSupport = preload("res://tests/test_support.gd")
const PlaybackWitness = preload("res://tests/native_mei_background_playback.gd")
const Group = preload("res://scripts/mei_group_decoder.gd")

var test_save_dir := ""
var test_player: Node


class FailingGopCodec extends RefCounted:
	var decoded_b_frames := 0
	var pixels := PackedByteArray([0, 0, 0, 255])

	func decode_mei_p_frame(_bytes: PackedByteArray, _index: int, _previous: PackedByteArray, _flags: int) -> Dictionary:
		return {"ok": true, "rgba": pixels, "reference_rgba": pixels, "width": 1, "height": 1}

	func decode_mei_b_frame(_bytes: PackedByteArray, _index: int, _previous: PackedByteArray, _next: PackedByteArray, _flags: int) -> Dictionary:
		decoded_b_frames += 1
		if decoded_b_frames == 2:
			return {"ok": false, "error": "injected B-frame failure"}
		return {"ok": true, "rgba": pixels, "width": 1, "height": 1}


func _initialize() -> void:
	_run.call_deferred()


func _check_initial_frame_guard(player) -> bool:
	var pixels := PackedByteArray([0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255])
	var valid := {"first_frame_decoded": true, "video_frame_info": [{"picture_type": "I"}],
		"width": 2, "height": 2, "first_frame_rgba": pixels, "first_frame_reference_rgba": pixels}
	var incomplete := valid.duplicate(true)
	incomplete["first_frame_decoded"] = false
	var truncated := valid.duplicate(true)
	truncated["first_frame_rgba"] = PackedByteArray([0, 0, 0, 255])
	return player._has_valid_mei_initial_frame(valid) and not player._has_valid_mei_initial_frame(incomplete) \
		and not player._has_valid_mei_initial_frame(truncated)


func _wait_for_picture(player, previous: int, delta: float) -> int:
	player._process_mei_movie(delta)
	var deadline := Time.get_ticks_usec() + PlaybackWitness.MediaSmokeDriver.DEADLINE_USEC
	while player.mei_movie_active and player.mei_movie_displayed_index == previous \
			and Time.get_ticks_usec() < deadline:
		await process_frame
		PlaybackWitness.MediaSmokeDriver.controls(player)
		player._process_mei_movie(0.0)
	return int(player.mei_movie_displayed_index)


func _tick_real(player, previous_usec: int) -> int:
	var now := Time.get_ticks_usec()
	PlaybackWitness.MediaSmokeDriver.controls(player)
	player._advance_mei_pcm_loop_splice()
	player._process_mei_movie(float(now - previous_usec) / 1_000_000.0)
	return now


func _run() -> void:
	var game_dir := TestSupport.resolve_game_dir(OS.get_cmdline_user_args())
	if game_dir.is_empty():
		_fail("Pass the original game directory after -- or set YOSUGA_GAME_DIR")
		return
	var fixture := game_dir.path_join("opening.mei")
	var source_sha := FileAccess.get_sha256(fixture)
	if source_sha.is_empty():
		_fail("Original opening.mei is required")
		return
	var scene := load("res://scenes/adv_player.tscn") as PackedScene
	if scene == null:
		_fail("ADV scene failed to load")
		return
	var player = scene.instantiate()
	test_player = player
	test_save_dir = TestSupport.configure_player_saves(player, "mei_playback")
	player.game_dir = game_dir
	player.start_in_title = true
	PlaybackWitness.MediaSmokeDriver.select_native_pcm(player)
	root.add_child(player)
	for _frame in range(600):
		if player.is_initialized:
			break
		await process_frame
	if not player.is_initialized or not TestSupport.uses_isolated_saves(player.host, test_save_dir):
		_fail("AdvPlayer did not initialize with isolated MEI smoke saves")
		return
	player.set_process(false)
	player.mei_movie_audio_clock_enabled = false # test manual due-frame debt, not mock audio
	if not _check_initial_frame_guard(player):
		_fail("MEI initial-frame gate changed")
		return
	var sample_clock = player._mei_stream_clock
	if (not sample_clock.bind(-42, 8000, 0, 4000)
		or not sample_clock.observe(-42, 1280, player.MeiPresentedSampleClock.Flow.RUNNING)
		or sample_clock.picture_index(10, 500) != 3
		or sample_clock.observe(-42, 640, player.MeiPresentedSampleClock.Flow.RUNNING)
		or sample_clock.picture_index(10, 500) != 3):
		_fail("MEI video clock must ignore regressed mixer consumption")
		return
	sample_clock.clear()
	var owner := Host.HostSprite.new(9802, player.host)
	var other := Host.HostSprite.new(9802, player.host)
	var vm := VM.new(player.host)
	if vm._dispatch_sprite_method(owner, "GetTotalFrame", []) != 0 or vm._dispatch_sprite_method(owner, "GetTotalTime", []) != 0:
		_fail("Unopened MovieSprite exposed media metadata")
		return
	if not (await PlaybackWitness.MediaSmokeDriver.open(player, owner, fixture.get_file())) or player.mei_movie_active or player.mei_video_rect.visible:
		_fail("Deferred OpenMovie failed or started presentation early")
		return
	if vm._dispatch_sprite_method(owner, "GetTotalFrame", []) != 2521 or vm._dispatch_sprite_method(owner, "GetTotalTime", []) != 126000:
		_fail("Authored getters did not expose declared Opening metadata")
		return
	var opened_codec: Object = player.mei_movie_codec
	if owner.sprite_id != other.sprite_id or owner.get_instance_id() == other.get_instance_id() \
			or other.begin_background_movie_open(fixture.get_file(), 0) != null \
			or other.begin_background_movie_transport(Host.MovieTransportTicket.Kind.PLAY, 0, -1, -1, false, 0) != null \
			or other.begin_background_movie_seek(0, 0) != null or player.mei_movie_codec != opened_codec:
		_fail("A second MovieSprite acquired, operated or disturbed the shared native decoder")
		return
	opened_codec = null
	var start := Time.get_ticks_usec()
	if not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, 0)) or not player.mei_video_rect.visible or not player.mei_video_backdrop.visible:
		_fail("Deferred PlayMovie did not publish native PCM and its surface")
		return
	var texture: Texture2D = player.mei_video_rect.texture
	var image: Image = player.mei_movie_image
	if texture == null or texture.get_size() != Vector2(800, 600) or player.mei_video_rect.stretch_mode != TextureRect.STRETCH_KEEP_ASPECT_CENTERED:
		_fail("Movie surface geometry differs from the original")
		return
	if not (await PlaybackWitness.MediaSmokeDriver.seek(player, owner, 4)) or owner.get_current_frame() != 4 or not PlaybackWitness.MediaSmokeDriver.at_authored_sample(player, 4) \
			or not (await PlaybackWitness.MediaSmokeDriver.seek(player, owner, 0)) or owner.get_current_frame() != 0 \
			or owner.authored_seek_status(2521) != 1:
		_fail("Native seek did not enforce real B-frame/audio handoff, reset and exclusive declared end")
		return
	if (await PlaybackWitness.MediaSmokeDriver.group(player)) != Group.READY or (await PlaybackWitness.MediaSmokeDriver.group(player)) != Group.READY:
		_fail("Native worker could not prepare two reordered reference groups")
		return
	var queued: Array = player.mei_movie_queue
	if queued.size() < 6:
		_fail("Native worker prepared too few display pictures")
		return
	for i in range(6):
		if int(queued[i].get("index", -1)) != i + 1:
			_fail("Original I/B/P presentation order changed")
			return
	if (await _wait_for_picture(player, 0, player.mei_movie_frame_duration * 3.1)) != 3:
		_fail("Default playback did not catch up with overdue pictures")
		return
	if player.mei_movie_anchor_index <= 0 or player.mei_video_rect.texture != texture or player.mei_movie_image != image:
		_fail("Playback did not reuse and update the original picture surface")
		return
	print("MEI stream startup, two native groups and catch-up: %.1f ms" % (float(Time.get_ticks_usec() - start) / 1000.0))

	owner.stop_movie()
	if player.mei_movie_active or player.mei_video_rect.visible or player.mei_movie_codec == null or owner.get_total_frame() != 2521:
		_fail("StopMovie did not stop playback while retaining opened metadata")
		return
	if not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, 0x0400)) or player.mei_movie_decode_flags != 0x0400:
		_fail("MovieSprite did not forward SDK NoLoopFilter")
		return
	owner.stop_movie()
	if not (await PlaybackWitness.MediaSmokeDriver.seek(player, owner, 0)) or not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, 0x0807)) or player.mei_movie_decode_flags != 0x0800:
		_fail("MovieSprite did not forward SDK UseLoopFilter and NoSkipFrame")
		return
	if (await _wait_for_picture(player, 0, player.mei_movie_frame_duration * 3.1)) != 1 \
			or (await _wait_for_picture(player, 1, 0.0)) != 2:
		_fail("NoSkip dropped overdue original pictures")
		return

	owner.stop_movie()
	if not (await PlaybackWitness.MediaSmokeDriver.seek(player, owner, 4)) or owner.get_current_frame() != 4 or player.mei_movie_active \
			or not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, 0)) or owner.get_current_frame() != 4 or not PlaybackWitness.MediaSmokeDriver.at_authored_sample(player, 4):
		_fail("Stop/seek/Play did not retain and resume the exact native sample and picture position")
		return
	if not is_equal_approx(player._mei_frame_position_seconds(4), float(floori(4.0 * 126000.0 / 2521.0)) / 1000.0):
		_fail("Native time conversion differs from Entis FrameIndexToTime")
		return
	if not (await PlaybackWitness.MediaSmokeDriver.apply_range(player, owner, 0, 2521, true)) or player.mei_movie_loop_end_frame != 2520 \
			or (await PlaybackWitness.MediaSmokeDriver.apply_range(player, owner, 2520, 2521, true)) \
			or not (await PlaybackWitness.MediaSmokeDriver.apply_range(player, owner, 0, 2521, false)) or player.mei_movie_loop:
		_fail("Deferred RANGE changed declared-terminal handling or accepted an unavailable loop start")
		return

	var anchor := -1
	for i in range(10, player.mei_movie_frames.size() - 1):
		if player.mei_movie_frames[i]["picture_type"] == "I":
			anchor = i
			break
	if anchor < 0:
		_fail("Opening has no valid I-frame for an exclusive-end control")
		return
	owner.stop_movie()
	if not (await PlaybackWitness.MediaSmokeDriver.seek(player, owner, anchor)) or not (await PlaybackWitness.MediaSmokeDriver.apply_range(player, owner, anchor, anchor + 1, true)) \
			or not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, player.MEI_PLAY_FLAG_NO_SKIP_FRAME)):
		_fail("Could not start authored one-picture loop on a real Opening anchor")
		return
	player.mei_movie_audio_clock_enabled = true
	var prior := Time.get_ticks_usec()
	var deadline := prior + PlaybackWitness.MediaSmokeDriver.DEADLINE_USEC
	var heard_periods := 0
	while player.mei_movie_active and Time.get_ticks_usec() < deadline and heard_periods < 2:
		prior = _tick_real(player, prior)
		if player.mei_movie_displayed_index != anchor or not PlaybackWitness.MediaSmokeDriver.has_live_pcm(player):
			_fail("Loop published its exclusive end or lost the native ring")
			return
		heard_periods = player._mei_stream_audio.sink.audible_loop_index
		await process_frame
	if heard_periods < 2:
		_fail("Native audio did not consume two repeated intervals at the same held picture")
		return
	owner.stop_movie()
	if not (await PlaybackWitness.MediaSmokeDriver.apply_range(player, owner, anchor, anchor + 1, false)) \
			or not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, player.MEI_PLAY_FLAG_NO_SKIP_FRAME)):
		_fail("Could not start the real non-repeating exclusive interval")
		return
	prior = Time.get_ticks_usec()
	deadline = prior + PlaybackWitness.MediaSmokeDriver.DEADLINE_USEC
	while player.mei_movie_active and Time.get_ticks_usec() < deadline:
		prior = _tick_real(player, prior)
		if player.mei_movie_displayed_index != anchor:
			_fail("repeat=false displayed its exclusive end")
			return
		await process_frame
	if player.mei_movie_active or player.host.is_movie_playing or not player.mei_movie_last_decode_error.is_empty():
		_fail("repeat=false did not finish the original sample and picture interval")
		return

	owner.close_movie()
	if owner.get_total_frame() != 0 or owner.get_current_frame() != -1 or player.mei_movie_codec != null \
			or player._mei_stream_audio != null or player.mei_audio_player.stream != null:
		_fail("CloseMovie left media metadata or a native sink")
		return
	if (await PlaybackWitness.MediaSmokeDriver.open(player, other, "missing_movie_resource.mei")) or (await PlaybackWitness.MediaSmokeDriver.play(player, other, 0)):
		_fail("Missing authored movie unexpectedly opened or played")
		return
	if not (await PlaybackWitness.MediaSmokeDriver.open(player, other, fixture.get_file())) or not (await PlaybackWitness.MediaSmokeDriver.play(player, other, 0)) \
			or player.host.active_movie_instance_id != other.get_instance_id() or owner.is_movie_playing() != 0 or other.is_movie_playing() != 1:
		_fail("Closing the first owner did not transfer native playback to a different object identity")
		return
	other.close_movie()
	if owner.authored_seek_status(0) != 0 or owner.begin_background_movie_seek(0, 0) != null or not (await PlaybackWitness.MediaSmokeDriver.apply_range(player, owner, 0, 2521, true)) \
			or not (await PlaybackWitness.MediaSmokeDriver.open(player, owner, fixture.get_file())) or not (await PlaybackWitness.MediaSmokeDriver.play(player, owner, 0)) \
			or player.mei_movie_loop_start_frame != 0 or player.mei_movie_loop_end_frame != 2520 or not player.mei_movie_loop:
		_fail("Closed seek or preconfigured loop state did not honor authored ownership")
		return
	owner.close_movie()
	var released := Host.HostSprite.new(9804, player.host)
	if not (await PlaybackWitness.MediaSmokeDriver.open(player, released, fixture.get_file())) or released.release() != 0 \
			or player.host.movie_owner_instance_id != released.get_instance_id() or player.mei_movie_codec == null:
		_fail("MovieSprite.Release substituted for CloseMovie")
		return
	released.close_movie()
	if not (await _prepare_unowned_movie(player, fixture.get_file())):
		_fail("Could not stage dropped-owner cleanup")
		return
	# The completed awaited helper may hold its receiver up to the next
	# engine turn; verify actual weak-owner retirement with runtime ticks.
	var release_deadline := Time.get_ticks_usec() + 750_000
	while player.host.movie_owner_instance_id != -1 and Time.get_ticks_usec() < release_deadline:
		await process_frame
		player._advance_background_movie_open()
		player._cleanup_abandoned_movie_owner()
	if player.host.movie_owner_instance_id != -1 or player.host.movie_owner_ref != null or player.mei_movie_codec != null \
			or player._mei_stream_audio != null or player.mei_audio_player.stream != null:
		_fail("Dropping the last MovieSprite reference retained its native media (owner %d, open %s, PCM %s)" % [
			player.host.movie_owner_instance_id, player.mei_movie_codec != null, player._mei_stream_audio != null])
		return

	# Exercise the deterministic decoder unit directly, never an in-app
	# fallback just to make a deliberately failing decoder reachable.
	var failing := FailingGopCodec.new()
	var group := Group.new(0, failing.pixels, 16384)
	var pictures := [{"picture_type": "I"}, {"picture_type": "B"}, {"picture_type": "B"}, {"picture_type": "P"}]
	if group.step(failing, PackedByteArray(), pictures, 0) != Group.ERROR or not group.frames.is_empty() \
			or not group.next_reference_rgba.is_empty() or failing.decoded_b_frames != 2:
		_fail("Partially decoded group must fail atomically")
		return
	var eof := Group.new(0, failing.pixels, 16384)
	if eof.step(failing, PackedByteArray(), [{"picture_type": "I"}], 0) != Group.END_OF_STREAM:
		_fail("Clean EOF did not remain distinct from native decode failure")
		return
	if FileAccess.get_sha256(fixture) != source_sha:
		_fail("Read-only original Opening changed")
		return
	print("PASS native MEI playback, no-WAV PCM, real seek/range/NoSkip, exclusive loops and ownership")
	_cleanup()
	await create_timer(0.1).timeout
	quit(0)


func _prepare_unowned_movie(player, filename: String) -> bool:
	# Keep the strong receiver entirely out of the awaiting caller's
	# coroutine stack. The player retains only its documented WeakRef.
	var owner := Host.HostSprite.new(9805, player.host)
	return await PlaybackWitness.MediaSmokeDriver.open(player, owner, filename)


func _cleanup() -> void:
	if is_instance_valid(test_player):
		test_player.call("_shutdown_runtime_session")
		test_player.free()
	test_player = null
	if not test_save_dir.is_empty():
		TestSupport.remove_test_saves(test_save_dir)
		test_save_dir = ""


func _fail(message: String) -> void:
	printerr("FAIL %s" % message)
	_cleanup()
	quit(1)
