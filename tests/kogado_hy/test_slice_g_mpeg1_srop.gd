extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


# Generated movie only. The private path below still boots actual SR resources.
func _released(playback: WeakRef) -> bool:
	return playback.get_ref() == null


func _check_generated(movie: String) -> bool:
	if not FileAccess.file_exists(movie) or movie.get_file() != "SROP.mpg":
		push_error("Generated Slice G requires the temporary SROP.mpg")
		return false
	var decoder: Object = ClassDB.instantiate(&"UrgalMpeg1Decoder")
	if decoder == null or int(decoder.call("open_file", movie)) != 1:
		push_error("Native MPEG-1 decoder did not open the generated stream")
		return false
	var fmt := (
		int(decoder.call("get_width")) == 160
		and int(decoder.call("get_height")) == 120
		and is_equal_approx(float(decoder.call("get_fps")), 30.0)
	)
	var pcm: PackedByteArray = decoder.call("decode_audio_pcm", 2304)
	var rate := int(decoder.call("get_sample_rate"))
	decoder.call("close")
	var peak := 0
	for off in range(0, pcm.size() - 3, 4):
		peak = maxi(peak, maxi(absi(pcm.decode_s16(off)), absi(pcm.decode_s16(off + 2))))
	if not fmt or rate != 44100 or pcm.size() < 2304 * 4 or peak < 200:
		push_error("Native generated media did not decode 160x120@30 and non-silent stereo MP2: rate=%d frames=%d peak=%d" % [rate, pcm.size() / 4, peak])
		return false

	var player := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
		player.free()
		return false
	# Only substitute the generated media's lookup root; exercise the same
	# actual player open/decode/draw/audio/skip path as production.
	player.engine.game_dir = movie.get_base_dir()
	player.engine.profile = SrTitleProfile.new()
	player.has_opening_mpg = true
	player.set_process(false) # The test owns the exact delivered video ticks below.
	player.start_opening()
	var first: PackedByteArray = player.framebuffer.surface.image.get_data()
	for _i in range(12):
		player._process(1.0 / 30.0)
	var image: Image = player.framebuffer.surface.image
	var changed := first != image.get_data()
	var range_seen := Color.BLACK
	for y in range(0, 480, 16):
		for x in range(0, 640, 16):
			var pixel := image.get_pixel(x, y)
			range_seen.r = maxf(range_seen.r, pixel.r)
			range_seen.g = maxf(range_seen.g, pixel.g)
			range_seen.b = maxf(range_seen.b, pixel.b)
	var frames: int = player.opening_frames_decoded
	var audio_frames: int = player.opening_audio_samples_pushed
	var playing := (
		player.opening_mpeg_active and player.opening_source == player.OpeningSource.MPEG
		and image.get_size() == Vector2i(640, 480) and frames >= 12 and audio_frames >= 4410
		and changed and range_seen.r > 0.5 and range_seen.g > 0.5 and range_seen.b > 0.5
	)
	# Prove a real AudioStreamGeneratorPlayback was allocated and ticked by
	# the mixer. The byte count alone proves decoding, not mixer startup.
	var video: AudioStreamPlayer = player.audio_mgr.video_player
	var stream_playback := video.get_stream_playback() as AudioStreamGeneratorPlayback
	if stream_playback == null:
		push_error("Generated Slice G did not start AudioStreamGenerator playback")
		player.free()
		return false
	var space := stream_playback.get_frames_available()
	var mix_deadline := Time.get_ticks_msec() + 1000
	while stream_playback.get_frames_available() <= space and stream_playback.get_skips() == 0:
		if Time.get_ticks_msec() >= mix_deadline:
			push_error("Generated Slice G never observed a Dummy mixer tick for this playback")
			player.free()
			return false
		await process_frame
	var playback_ref: WeakRef = weakref(stream_playback)
	stream_playback = null
	var clicked: bool = player.handle_logical_click(Vector2i(320, 240)) == "opening_skip"
	var stopped := (
		player.app_state == player.AppState.TITLE
		and player.opening_stop == player.OpeningStop.MOUSE_DISMISS
		and not player.opening_mpeg_active and player.opening_decoder == null
		and not video.playing and video.stream == null
	)
	# AudioServer retirement is asynchronous. Keep the owner alive
	# through the deferred mixer cycle, but don't hold the playback itself.
	var retire_deadline := Time.get_ticks_msec() + 1000
	while not _released(playback_ref) and Time.get_ticks_msec() < retire_deadline:
		await process_frame
	var retired := _released(playback_ref)
	player.free()
	await process_frame
	if not (playing and clicked and stopped and retired):
		push_error("Generated Slice G playback not verified: frames=%d audio=%d changed=%s RGB=%s clicked=%s stopped=%s retired=%s" % [frames, audio_frames, changed, range_seen, clicked, stopped, retired])
		return false
	return true


func _run() -> void:
	if not ClassDB.class_exists(&"UrgalMpeg1Decoder"):
		push_error("UrgalMpeg1Decoder GDExtension class not registered!")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--generated":
		if not await _check_generated(args[1]):
			quit(1)
			return
		print("PASS slice_g_mpeg1 generated: CPU_FRAME=CHANGED MP2_PCM=NONZERO SOFTWARE_MIXER=RAN MOUSE_SKIP=RELEASED ORIGINAL=NOT_RUN")
		quit(0)
		return
	if not args.is_empty():
		push_error("Use -- --generated MOVIE, or set KOGADO_SR_DIR for authorized live verification")
		quit(1)
		return
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir.is_empty():
		sr_dir = OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty():
		push_error("No generated movie passed to Slice G and no authorized original game directory")
		quit(1)
		return
	_run_authored(sr_dir)


func _run_authored(sr_dir: String) -> void:
	var player := KogadoHyMainPlayer.new()
	if not preload("res://tests/kogado_hy/isolated_player.gd").attach(root, player):
		quit(1)
		return
	var err := player.boot_game(sr_dir)
	if err != OK:
		push_error("boot_game failed: %d" % err)
		quit(1)
		return

	if player.get_child_count() != 3:
		push_error("Host child invariant violated after boot: %d != 3" % player.get_child_count())
		quit(1)
		return

	player.start_opening()
	if not player.opening_mpeg_active:
		push_error("Expected opening_mpeg_active=true on real SROP.mpg")
		quit(1)
		return

	var simd_target: String = player.opening_simd_target
	print("[SLICE G] SROP.mpg opened via UrgalMpeg1Decoder | SIMD=%s" % simd_target)

	# Step 60 frames (~2.0s into SROP.mpg, past initial black fade-in)
	for _i in range(60):
		player._process(1.0 / 30.0)

	if player.opening_frames_decoded < 60:
		push_error("Expected >= 60 decoded video frames, got %d" % player.opening_frames_decoded)
		quit(1)
		return

	if player.opening_audio_samples_decoded < 44100:
		push_error("Expected >= 44100 decoded stereo MP2 frames, got %d" % player.opening_audio_samples_decoded)
		quit(1)
		return
	# The dummy mixer can only accept the initial buffer during the rapid
	# offline advance above. Decoded samples are not an output receipt.
	if player.opening_audio_samples_pushed <= 0 or player.opening_audio_samples_pushed > player.opening_audio_samples_decoded:
		push_error("SROP delivery did not advertise only actual accepted PCM frames")
		quit(1)
		return

	# Verify 640x480 UrgalFramebuffer actually received non-black upscaled SROP.mpg pixels
	var img: Image = player.framebuffer.surface.image
	var non_black := 0
	for y in range(0, 480, 16):
		for x in range(0, 640, 16):
			var c: Color = img.get_pixel(x, y)
			if c.r > 0.03 or c.g > 0.03 or c.b > 0.03:
				non_black += 1
	if non_black < 100:
		push_error("Framebuffer looks blank after 60 SROP.mpg frames (non_black=%d)" % non_black)
		quit(1)
		return

	# Verify host child count invariant still == 3 during playback
	if player.get_child_count() != 3:
		push_error("Host child invariant violated during OPENING: %d != 3" % player.get_child_count())
		quit(1)
		return

	# Verify click skips cleanly to TITLE and releases decoder
	player.handle_logical_click(Vector2i(320, 240))
	if player.app_state != KogadoHyMainPlayer.AppState.TITLE:
		push_error("Expected click during OPENING to skip to TITLE, got state %d" % player.app_state)
		quit(1)
		return
	if player.opening_mpeg_active or player.opening_decoder != null:
		push_error("Expected opening_decoder to be closed after skipping to TITLE")
		quit(1)
		return
	if player.get_child_count() != 3:
		push_error("Host child invariant violated after skip: %d != 3" % player.get_child_count())
		quit(1)
		return

	print("[PASS] Slice G MPEG-1/MP2 SROP.mpg live playback OK (SIMD=%s, frames=%d, audio_decoded=%d, audio_accepted=%d, non_black=%d, host_children=3)" % [
		simd_target, player.opening_frames_decoded, player.opening_audio_samples_decoded, player.opening_audio_samples_pushed, non_black
	])
	player.queue_free()
	quit(0)
