extends SceneTree

## Slice G Live Test: Clean-Room Native MPEG-1 PS + Video + MP2 Audio Decoder (Google Highway SIMD)
## Verifies UrgalMpeg1Decoder GDExtension + KogadoHyMainPlayer AppState.OPENING real SROP.mpg playback.

func _initialize() -> void:
	var sr_dir := OS.get_environment("KOGADO_SR_DIR")
	if sr_dir.is_empty():
		sr_dir = OS.get_environment("URGAL_SR_DIR")
	if sr_dir.is_empty():
		print("[SKIP] KOGADO_SR_DIR not set; verifying UrgalMpeg1Decoder class registration only.")
		if not ClassDB.class_exists(&"UrgalMpeg1Decoder"):
			push_error("UrgalMpeg1Decoder GDExtension class not registered!")
			quit(1)
			return
		var probe: Object = ClassDB.instantiate(&"UrgalMpeg1Decoder")
		print("[PASS] UrgalMpeg1Decoder registered (SIMD=%s)" % String(probe.call("get_simd_target")))
		quit(0)
		return

	if not ClassDB.class_exists(&"UrgalMpeg1Decoder"):
		push_error("UrgalMpeg1Decoder GDExtension class not registered!")
		quit(1)
		return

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

	if player.opening_audio_samples_pushed < 44100:
		push_error("Expected >= 44100 stereo MP2 samples, got %d" % player.opening_audio_samples_pushed)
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

	print("[PASS] Slice G MPEG-1/MP2 SROP.mpg live playback OK (SIMD=%s, frames=%d, audio_samples=%d, non_black=%d, host_children=3)" % [
		simd_target, player.opening_frames_decoded, player.opening_audio_samples_pushed, non_black
	])
	player.queue_free()
	quit(0)
