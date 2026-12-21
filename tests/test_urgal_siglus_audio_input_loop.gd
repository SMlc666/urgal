extends SceneTree

const _AudioHost = preload("res://engines/siglus/audio/urgal_siglus_audio_host.gd")
const _InputBridge = preload("res://engines/siglus/input/urgal_siglus_input_bridge.gd")
const _Renderer = preload("res://engines/siglus/render/urgal_siglus_godot_renderer.gd")
const _Retirement = preload("res://tests/fixture_audio_retirement.gd")
const _VfsDelegate = preload("res://addons/urgal_core/vfs/urgal_godot_vfs_delegate.gd")

## End-to-end Godot 4.7 verification of:
## 1. UrgalSiglusInputBridge (InputEventKey / MouseButton / MouseMotion -> UrgalCoreHost.push_input_event)
## 2. UrgalSiglusAudioHost (AudioStreamGenerator + AudioStreamPlayer + consumed sample count + PCM metrics)
## 3. UrgalSiglusGodotRenderer Vulkan RenderingDevice execution (when --backend rd_vulkan)


class _MockSiglusCoreHost:
	extends RefCounted

	var events: Array[Dictionary] = []
	var phase: float = 0.0
	var se_boost_frames: int = 0

	func push_input_event(kind: int, code: int, x: float, y: float, pressed: int) -> bool:
		events.append({"type": kind, "x": x, "y": y, "code": code, "pressed": pressed})
		if pressed == 1 and (kind == 1 or kind == 3): # POINTER_DOWN or KEY_DOWN
			se_boost_frames = 512
		return true

	func pull_audio_f32_bytes(frame_count: int) -> PackedByteArray:
		var out := PackedFloat32Array()
		out.resize(frame_count * 2)
		var sample_rate: float = 48000.0
		for i in range(frame_count):
			var s: float = 0.25 * sin(2.0 * PI * 440.0 * phase / sample_rate)
			if se_boost_frames > 0:
				s += 0.35 * sin(2.0 * PI * 880.0 * phase / sample_rate)
				se_boost_frames -= 1
			out[i * 2] = clampf(s, -1.0, 1.0)
			out[i * 2 + 1] = clampf(s, -1.0, 1.0)
			phase += 1.0
		return out.to_byte_array()



class _MockNativeStereoCoreHost:
	extends RefCounted

	var phase: float = 0.0
	var _last_peak: float = 0.0
	var _last_rms: float = 0.0

	func pull_audio_stereo_frames(frame_count: int) -> PackedVector2Array:
		var out := PackedVector2Array()
		out.resize(frame_count)
		var peak: float = 0.0
		var sum_sq: float = 0.0
		var sample_rate: float = 48000.0
		for i in range(frame_count):
			var s: float = clampf(0.30 * sin(2.0 * PI * 440.0 * phase / sample_rate), -1.0, 1.0)
			out[i] = Vector2(s, s)
			peak = maxf(peak, absf(s))
			sum_sq += s * s * 2.0
			phase += 1.0
		_last_peak = peak
		_last_rms = sqrt(sum_sq / float(maxi(1, frame_count * 2)))
		return out

	func get_last_audio_peak() -> float:
		return _last_peak

	func get_last_audio_rms() -> float:
		return _last_rms


func _fail(msg: String) -> void:
	printerr("[FAIL] test_urgal_siglus_audio_input_loop: %s" % msg)
	quit(2)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	var backend_mode: String = "auto"
	for idx in range(user_args.size()):
		if user_args[idx] == "--backend" and idx + 1 < user_args.size():
			backend_mode = user_args[idx + 1]

	# 1. Input bridge test: viewport -> logical scaling + key/pointer events
	var core := _MockSiglusCoreHost.new()
	var bridge := _InputBridge.new()
	bridge.configure_viewport(320.0, 240.0, 640.0, 480.0)

	var move_ev := InputEventMouseMotion.new()
	move_ev.position = Vector2(320.0, 240.0)
	var r0: Dictionary = bridge.forward_event(move_ev, core)
	if not bool(r0.get("ok", false)) or not bool(r0.get("forwarded", false)):
		_fail("MouseMotion was not forwarded: %s" % str(r0))
		return

	var click_ev := InputEventMouseButton.new()
	click_ev.button_index = MOUSE_BUTTON_LEFT
	click_ev.pressed = true
	click_ev.position = Vector2(160.0, 120.0)
	var r1: Dictionary = bridge.forward_event(click_ev, core)
	if not bool(r1.get("ok", false)) or not bool(r1.get("forwarded", false)):
		_fail("MouseButton down was not forwarded: %s" % str(r1))
		return

	var key_ev := InputEventKey.new()
	key_ev.keycode = KEY_ENTER
	key_ev.pressed = true
	var r2: Dictionary = bridge.forward_event(key_ev, core)
	if not bool(r2.get("ok", false)) or not bool(r2.get("forwarded", false)):
		_fail("InputEventKey down was not forwarded: %s" % str(r2))
		return

	if core.events.size() != 3 or bridge.get_dispatched_count() != 3:
		_fail("expected 3 forwarded input events, got %d / %d" % [core.events.size(), bridge.get_dispatched_count()])
		return
	if absf(float(core.events[0]["x"]) - 160.0) > 0.01 or absf(float(core.events[0]["y"]) - 120.0) > 0.01:
		_fail("viewport->logical coordinate scaling mismatch: %s" % str(core.events[0]))
		return
	if int(core.events[1]["type"]) != 1 or int(core.events[1]["pressed"]) != 1 \
			or int(core.events[2]["type"]) != 3 or int(core.events[2]["pressed"]) != 1 or int(core.events[2]["code"]) != 13:
		_fail("unexpected event type codes: %s" % str(core.events))
		return

	# 2. Audio host test: AudioStreamGenerator + AudioStreamPlayer
	var sanitized := _AudioHost.interleaved_f32_to_stereo_frames(PackedFloat32Array([NAN, INF, -INF, 0.25, 2.0, -2.0]))
	if sanitized != PackedVector2Array([Vector2.ZERO, Vector2(0.0, 0.25), Vector2(1.0, -1.0)]):
		_fail("nonfinite PCM must be silenced before limiting finite samples")
		return
	var audio_host := _AudioHost.new()
	audio_host.configure(48000, 0.25)
	var player := AudioStreamPlayer.new()
	player.stream = audio_host.stream
	root.add_child(player)
	player.play()
	await process_frame
	var playback: AudioStreamGeneratorPlayback = player.get_stream_playback() as AudioStreamGeneratorPlayback

	if playback == null:
		_fail("generator playback was not bound")
		return
	# Queue a single burst without yielding the Dummy software mixer. Queued
	# frames are not allowed to jump the sample position ahead.
	var empty_ring_capacity: int = playback.get_frames_available()
	for _tick in range(4):
		var stats: Dictionary = audio_host.pump_from_core_host(core, 256, playback)
		if not bool(stats.get("ok", false)):
			_fail("audio pump_from_core_host failed: %s" % str(stats))
			return

	var pushed_total: int = audio_host.get_total_frames_pushed()
	var peak: float = audio_host.get_last_peak()
	var rms: float = audio_host.get_last_rms()
	var sample_pos: int = audio_host.get_sample_position()
	if pushed_total < 1024:
		_fail("expected >= 1024 pushed audio frames, got %d" % pushed_total)
		return
	if peak <= 0.1 or rms <= 0.05:
		_fail("audio PCM waveform too quiet or silent: peak=%.4f rms=%.4f" % [peak, rms])
		return
	if sample_pos < 0 or sample_pos >= pushed_total:
		_fail("sample position counted enqueued frames as consumed: %d / %d" % [sample_pos, pushed_total])
		return
	# A process timer does not establish that the Dummy mixer has seen
	# the burst, particularly when rendering context startup is contended.
	# Observe both the actual playback ring and its published clock.
	var mix_wait_start: int = Time.get_ticks_msec()
	while sample_pos != pushed_total and Time.get_ticks_msec() - mix_wait_start < 1000:
		await process_frame
		sample_pos = audio_host.get_sample_position()
	var free_now: int = playback.get_frames_available()
	if sample_pos != pushed_total or free_now != empty_ring_capacity:
		_fail("software mixer did not consume the queued burst: %d / %d, ring free %d / %d, active=%s" % [
			sample_pos, pushed_total, free_now, empty_ring_capacity, playback.is_playing(),
		])
		return


	# 2b. Native C++ pull_audio_stereo_frames fast path check
	var native_core := _MockNativeStereoCoreHost.new()
	var native_stats: Dictionary = audio_host.pump_from_core_host(native_core, 256, playback)
	if not bool(native_stats.get("ok", false)) or int(native_stats.get("frames_pushed", 0)) != 256:
		_fail("native stereo audio fast path failed: %s" % str(native_stats))
		return
	if audio_host.get_last_peak() <= 0.1 or audio_host.get_last_rms() <= 0.05:
		_fail("native stereo audio fast path metrics invalid: peak=%.4f rms=%.4f" % [
			audio_host.get_last_peak(), audio_host.get_last_rms(),
		])
		return

	# 2c. UrgalGodotVfsDelegate read-only VFS bridge check (overlay + traversal rejection)
	var vfs_tmp := OS.get_user_data_dir().path_join("urgal_vfs_delegate_test_%d" % Time.get_ticks_usec())
	var base_dir := vfs_tmp.path_join("base")
	var ov_dir := vfs_tmp.path_join("overlay")
	DirAccess.make_dir_recursive_absolute(base_dir.path_join("sub"))
	DirAccess.make_dir_recursive_absolute(ov_dir)
	var f_base := FileAccess.open(base_dir.path_join("Gameexe.dat"), FileAccess.WRITE)
	f_base.store_buffer("BASE1234".to_utf8_buffer())
	f_base.close()
	var f_sub := FileAccess.open(base_dir.path_join("sub/info.txt"), FileAccess.WRITE)
	f_sub.store_buffer("SUBDATA".to_utf8_buffer())
	f_sub.close()
	var f_ov := FileAccess.open(ov_dir.path_join("Gameexe.dat"), FileAccess.WRITE)
	f_ov.store_buffer("OVERLAY99".to_utf8_buffer())
	f_ov.close()
	var vfs := _VfsDelegate.new(base_dir, ov_dir)
	var st_ov: String = vfs.vfs_stat("Gameexe.dat")
	if not st_ov.begins_with("1|9|") or not st_ov.ends_with("|1"):
		_fail("vfs_stat overlay precedence failed: %s" % st_ov)
		return
	var st_sub: String = vfs.vfs_stat("sub/info.txt")
	if not st_sub.begins_with("1|7|") or not st_sub.ends_with("|0"):
		_fail("vfs_stat base fallback failed: %s" % st_sub)
		return
	if not vfs.vfs_stat("../escape").is_empty():
		_fail("vfs_stat must reject path traversal")
		return
	var listing: String = vfs.vfs_read_dir("")
	if not listing.contains("F\tGameexe.dat") or not listing.contains("D\tsub"):
		_fail("vfs_read_dir missing expected entries: %s" % listing)
		return
	var opened: String = vfs.vfs_open("Gameexe.dat")
	var open_parts := opened.split("|")
	if open_parts.size() != 2 or int(open_parts[1]) != 9:
		_fail("vfs_open overlay failed: %s" % opened)
		return
	var hid: int = int(open_parts[0])
	var chunk1: PackedByteArray = vfs.vfs_read(hid, 4)
	if chunk1.get_string_from_utf8() != "OVER":
		_fail("vfs_read prefix mismatch: %s" % chunk1.get_string_from_utf8())
		return
	if vfs.vfs_seek(hid, 7) != 7:
		_fail("vfs_seek failed")
		return
	var chunk2: PackedByteArray = vfs.vfs_read(hid, 4)
	if chunk2.get_string_from_utf8() != "99":
		_fail("vfs_read after seek mismatch: %s" % chunk2.get_string_from_utf8())
		return
	vfs.vfs_close(hid)
	if vfs.get_open_handle_count() != 0:
		_fail("vfs_close leaked open handle")
		return
	vfs.close_all()
	DirAccess.remove_absolute(base_dir.path_join("sub/info.txt"))
	DirAccess.remove_absolute(base_dir.path_join("sub"))
	DirAccess.remove_absolute(base_dir.path_join("Gameexe.dat"))
	DirAccess.remove_absolute(base_dir)
	DirAccess.remove_absolute(ov_dir.path_join("Gameexe.dat"))
	DirAccess.remove_absolute(ov_dir)
	DirAccess.remove_absolute(vfs_tmp)

	# 3. Real Vulkan RenderingDevice GPU sanity check when requested
	if backend_mode == "rd_vulkan":
		var renderer := _Renderer.new()
		var mres: Dictionary = renderer.set_backend_mode("rd_vulkan")
		if not bool(mres.get("ok", false)):
			_fail("rd_vulkan init failed: %s" % str(mres))
			return
		var plan := {
			"schema_version": 1,
			"logical_size": [32, 32],
			"passes": [{
				"name": "main_scene",
				"render_target": "swapchain",
				"clear_color": [0.1, 0.2, 0.3, 1.0],
				"commands": [],
			}],
		}
		var ex: Dictionary = renderer.execute_draw_plan(plan)
		if not bool(ex.get("ok", false)) or String(ex.get("execution_backend", "")) != "rd_vulkan":
			renderer.dispose_rd()
			_fail("rd_vulkan execute_draw_plan failed: %s" % str(ex))
			return
		print("[OK] rd_vulkan device='%s' verified in audio+input E2E test" % renderer.get_rd_device_name())
		renderer.dispose_rd()

	var retirement := _Retirement.new()
	var playback_bound := retirement.watch(player)
	player.stop()
	player.stream = null
	playback = null
	if not playback_bound or not await retirement.wait_for_all(self):
		_fail("generator playback was not retired after stopping")
		return
	player.free()
	print(
		"[OK] test_urgal_siglus_audio_input_loop: input_events=%d pushed_frames=%d peak=%.4f rms=%.4f sample_pos=%d playback_bound=%s" % [
			core.events.size(),
			pushed_total,
			peak,
			rms,
			sample_pos,
			str(playback_bound),
		]
	)
	quit(0)
