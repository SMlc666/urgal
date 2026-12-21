extends SceneTree

## Asset-free Godot 4.7 end-to-end test for PR #4:
##   1. UrgalCoreHost GDExtension lifecycle, VFS/overlay, step, input, audio, FB, IR, message_box
##   2. UrgalSiglusGodotRenderer 6 SpriteBlend modes, ClipRect, color transforms, Wipe, FrameCapture,
##      3D/E-mote RD pass descriptors, and fail-closed rejection
##   3. UrgalSiglusEngine 4-family detection (siglus/reallive/avg32/uk2) & UrgalVFS patch mounting

var _tmp_root: String = ""
var _passed_sections := 0


func _write_text(path: String, text: String) -> void:
	var parent: String = path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(parent)
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to open file for writing: " + path)
	f.store_string(text)
	f.close()


func _remove_dir_recursive(dir_path: String) -> void:
	var da: DirAccess = DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	while true:
		var name: String = da.get_next()
		if name.is_empty():
			break
		if name == "." or name == "..":
			continue
		var full: String = dir_path.path_join(name)
		if da.current_is_dir():
			_remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(full)
	da.list_dir_end()
	DirAccess.remove_absolute(dir_path)


func _test_urgal_core_host() -> void:
	assert(ClassDB.class_exists("UrgalCoreHost"), "UrgalCoreHost GDExtension class not registered")
	var host: Object = ClassDB.instantiate("UrgalCoreHost")
	assert(host != null, "Failed to instantiate UrgalCoreHost")

	var proj_root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	var mock_so: String = proj_root.path_join("native/build/liburgal_mock_core.so")
	assert(FileAccess.file_exists(mock_so), "Missing mock core library: " + mock_so)

	var ok_load: bool = bool(host.call("load_core", mock_so))
	assert(ok_load, "load_core failed: " + String(host.call("get_last_error")))
	assert(String(host.call("get_core_name")) == "urgal_mock_core", "Unexpected core name: " + String(host.call("get_core_name")))
	assert(int(host.call("get_supported_render_modes")) != 0, "Expected non-zero supported_render_modes")
	assert(String(host.call("get_last_error")).is_empty(), "Expected empty last_error after successful load")

	# Prepare synthetic game_dir, overlay_dir, save_dir with game/boot.txt in overlay_dir
	var game_dir: String = _tmp_root.path_join("mock_game")
	var overlay_dir: String = _tmp_root.path_join("mock_overlay")
	var save_dir: String = _tmp_root.path_join("mock_save")
	DirAccess.make_dir_recursive_absolute(game_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)
	_write_text(overlay_dir.path_join("game/boot.txt"), "overlay_boot_marker")
	_write_text(overlay_dir.path_join("slot.txt"), "P")
	_write_text(save_dir.path_join("slot.txt"), "S")

	host.call("set_overlay_dir", overlay_dir)
	var ok_create: bool = bool(host.call("create_instance", game_dir, save_dir, 0, 64, 48))
	assert(ok_create, "create_instance failed: " + String(host.call("get_last_error")))
	assert(bool(host.call("is_instance_active")), "Instance should be active")

	# Push pointer & key events. Reject values outside the narrower C ABI,
	# then verify ordinary inputs still reach the same active instance.
	assert(not bool(host.call("push_input_event", 0, 1, 1e300, 12.0, 0)), "Out-of-range coordinate should be rejected")
	assert(not bool(host.call("push_input_event", 3, 0x100000000, 0.0, 0.0, 1)), "Out-of-range key should be rejected")
	assert(bool(host.call("push_input_event", 0, 1, 24.0, 12.0, 0)), "Pointer move failed")
	assert(bool(host.call("push_input_event", 1, 1, 24.0, 12.0, 1)), "Pointer down failed")
	assert(bool(host.call("push_input_event", 3, 65, 0.0, 0.0, 1)), "Key down failed")

	# Reject invalid millisecond-to-microsecond conversions before stepping
	# the core; both paths leave frame ownership untouched.
	var clock_limit := 0x7FFFFFFFFFFFFFFF
	assert(int(host.call("step", clock_limit, 0)) == -1, "Invalid dt was forwarded to the core")
	assert(int(host.call("step", 16, clock_limit)) == -1, "Invalid time was forwarded to the core")
	assert(int(host.call("get_frame_index")) == 0, "Invalid clock arguments should not step")
	assert(int(host.call("step", 0, 0)) >= 0, "Zero is a valid virtual clock")
	assert(String(host.call("get_last_error")).is_empty(), "Successful step should clear host diagnostic")
	var flags: int = int(host.call("step", 16, 1016))
	assert(flags >= 0, "step failed with status %d" % flags)
	assert((flags & 1) != 0, "Expected URGAL_STEP_FLAG_FRAME_DIRTY bit")

	# Pull stereo float32 PCM audio (256 frames * 2 channels * 4 bytes = 2048 bytes)
	var pcm_bytes: PackedByteArray = host.call("pull_audio_f32_bytes", 256)
	assert(pcm_bytes.size() == 256 * 2 * 4, "Unexpected audio byte count: %d" % pcm_bytes.size())
	var has_nonzero_audio: bool = false
	for bi in range(pcm_bytes.size()):
		if pcm_bytes[bi] != 0:
			has_nonzero_audio = true
			break
	assert(has_nonzero_audio, "Expected non-zero audio PCM bytes from mock core")

	# Acquire RGBA8 framebuffer and verify dimensions & overlay VFS boot marker (alpha == 0xFF)
	var fb: PackedByteArray = host.call("acquire_framebuffer_rgba8")
	assert(int(host.call("get_framebuffer_width")) == 64, "Expected fb width 64")
	assert(int(host.call("get_framebuffer_height")) == 48, "Expected fb height 48")
	assert(fb.size() == 64 * 48 * 4, "Unexpected fb byte size: %d" % fb.size())
	assert(fb[3] == 0xFF, "Expected overlay game/boot.txt to be visible through host VFS (alpha=0xFF)")
	assert(fb[8] == 0xC3, "Expected a scoped save read/write to select the save root, not the patch")
	assert(FileAccess.get_file_as_string(save_dir.path_join("slot.txt")) == "New", "Staged save was not published")
	assert(FileAccess.get_file_as_string(overlay_dir.path_join("slot.txt")) == "P", "Save modified the patch overlay")

	# Render IR JSON & message_box checks (mock core is CPU_FRAMEBUFFER-only)
	var ir_json: String = String(host.call("acquire_render_ir_json"))
	assert(ir_json.is_empty(), "Mock core has no Render IR, expected empty JSON")
	assert(String(host.call("pop_message_box")).is_empty(), "Expected no queued message_box")

	# Destroy instance
	host.call("destroy_instance")
	assert(not bool(host.call("is_instance_active")), "Instance should be inactive after destroy_instance")
	assert(int(host.call("get_frame_index")) == 0, "Destroyed instance should not retain the old clock/frame")
	assert((host.call("acquire_framebuffer_rgba8") as PackedByteArray).is_empty(), "No frame is owned after destroy")
	_passed_sections += 1
	print("[PASS] UrgalCoreHost lifecycle, VFS overlay, step, input, audio, framebuffer, IR, destroy")


class _StepCore extends RefCounted:
	var payload := ""
	var flags := UrgalSiglusEngine.IR_DIRTY | UrgalSiglusEngine.FRAME_DIRTY
	var cpu_reads := 0

	func is_instance_active() -> bool:
		return true

	func step(_delta_ms: int, _now_ms: int) -> int:
		return flags

	func acquire_render_ir_json() -> String:
		return payload

	func acquire_framebuffer_rgba8() -> PackedByteArray:
		cpu_reads += 1
		return PackedByteArray([15, 25, 35, 255])

	func get_framebuffer_width() -> int:
		return 1

	func get_framebuffer_height() -> int:
		return 1


class _RefusingRenderer extends UrgalSiglusGodotRenderer:
	var calls := 0

	func execute_draw_plan(_plan: Variant, _target_fb: Variant = null) -> Dictionary:
		calls += 1
		return {"ok": false, "error": "Renderer cannot present this command"}


func _test_ir_step_has_no_fallback() -> void:
	var engine := UrgalSiglusEngine.new()
	var mock := _StepCore.new()
	var refusing := _RefusingRenderer.new()
	engine.is_booted = true
	engine.core_host = mock
	engine.renderer = refusing
	for payload: String in ["", "{no}", "{}", JSON.stringify({
		"schema_version": 1, "logical_width": 4, "logical_height": 4, "sprites": [],
	})]:
		mock.payload = payload
		engine.tick(0.016)
		assert(engine.last_step_flags < 0 and not engine.last_error.is_empty() and mock.cpu_reads == 0,
			"Missing, invalid or refused IR must not be reported as a successful CPU fallback")
	assert(refusing.calls == 1, "Valid JSON integers should get as far as the renderer")
	mock.flags = UrgalSiglusEngine.FRAME_DIRTY
	engine.tick(0.016)
	assert(engine.last_step_flags == mock.flags and engine.last_error.is_empty() and mock.cpu_reads == 1,
		"An explicitly selected native CPU frame remains legal")
	assert(not UrgalSiglusGodotRenderer.new().set_backend_mode("software").ok,
		"The production renderer cannot opt into scalar test rendering")
	_passed_sections += 1
	print("[PASS] Siglus IR missing, malformed, normalization failure, and render refusal stop the step; CPU mode remains usable")


func _test_renderer_2d_blends_clip_wipe_and_fail_closed() -> void:
	var r := preload("res://tests/siglus/siglus_reference_renderer.gd").new()
	r.register_solid_texture("bg_gray", 8, 8, Color(0.5, 0.5, 0.5, 1.0))
	r.register_solid_texture("fg_half", 4, 4, Color(0.4, 0.2, 0.8, 1.0))
	r.register_solid_texture("wipe_a", 8, 8, Color(1.0, 0.0, 0.0, 1.0))
	r.register_solid_texture("wipe_b", 8, 8, Color(0.0, 0.0, 1.0, 1.0))

	# 1. All 6 SpriteBlend modes + ClipRect
	var blend_names: Array[String] = ["Normal", "Add", "Sub", "Mul", "Screen", "Overlay"]
	for bn: String in blend_names:
		var frame: Dictionary = {
			"schema_version": 1,
			"logical_width": 8,
			"logical_height": 8,
			"clear_color": [0.0, 0.0, 0.0, 1.0],
			"sprites": [
				{
					"sorter_order": 0,
					"visible": true,
					"image_key": "bg_gray",
					"fit": "FullScreen",
					"blend": "Normal",
					"alpha": 255,
					"tr": 255,
				},
				{
					"sorter_order": 1,
					"visible": true,
					"image_key": "fg_half",
					"fit": "PixelRect",
					"size_mode": "Intrinsic",
					"blend": bn,
					"x": 2,
					"y": 2,
					"alpha": 255,
					"tr": 255,
					"dst_clip": {"left": 2, "top": 2, "right": 4, "bottom": 4},
				},
			],
		}
		var norm: Dictionary = UrgalRenderIR.normalize_draw_plan(frame)
		assert(bool(norm.get("ok", false)), "normalize_draw_plan failed for blend " + bn)
		var res: Dictionary = r.execute_draw_plan(norm["plan"])
		assert(bool(res.get("ok", false)), "execute_draw_plan failed for blend %s: %s" % [bn, String(res.get("error", ""))])
		var rgba: PackedByteArray = res["rgba8"]
		assert(rgba.size() == 8 * 8 * 4, "Unexpected output RGBA8 size")

		# Pixel (0, 0) outside clip rect must remain bg_gray (~128)
		assert(abs(int(rgba[0]) - 128) <= 1, "ClipRect violated at (0,0) for blend " + bn)
		# Pixel (2, 2) inside clip rect
		var idx: int = (2 * 8 + 2) * 4
		var pr: int = int(rgba[idx])
		if bn == "Add":
			assert(pr > 200, "Add blend expected brighter R, got %d" % pr)
		elif bn == "Sub":
			assert(pr < 40, "Sub blend expected darker R, got %d" % pr)
		elif bn == "Mul":
			assert(abs(pr - 51) <= 2, "Mul blend expected ~51 R, got %d" % pr)
		elif bn == "Screen":
			assert(abs(pr - 179) <= 2, "Screen blend expected ~179 R, got %d" % pr)
		elif bn == "Overlay":
			assert(abs(pr - 102) <= 2, "Overlay blend expected ~102 R, got %d" % pr)

		# Verify FrameCapture readback
		var cap: Dictionary = r.get_last_frame_capture()
		assert(int(cap["width"]) == 8 and int(cap["height"]) == 8, "FrameCapture dimensions mismatch")
		assert(String(cap["sha256"]).length() == 64, "FrameCapture sha256 missing")

	# 2. Dual-source Wipe composite (wipe_type = 0 crossfade, progress = 0.5 -> purple (128, 0, 128))
	var wipe_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 8,
		"logical_height": 8,
		"wipe": {
			"wipe_type": 0,
			"progress": 0.5,
			"current": [{"visible": true, "image_key": "wipe_a", "fit": "FullScreen"}],
			"next": [{"visible": true, "image_key": "wipe_b", "fit": "FullScreen"}],
		},
	}
	var wipe_norm: Dictionary = UrgalRenderIR.normalize_draw_plan(wipe_frame)
	assert(bool(wipe_norm.get("ok", false)), "Wipe normalize failed")
	var wipe_res: Dictionary = r.execute_draw_plan(wipe_norm["plan"])
	assert(bool(wipe_res.get("ok", false)), "Wipe execute failed: " + String(wipe_res.get("error", "")))
	var w_rgba: PackedByteArray = wipe_res["rgba8"]
	assert(abs(int(w_rgba[0]) - 128) <= 2 and int(w_rgba[1]) == 0 and abs(int(w_rgba[2]) - 128) <= 2, "Wipe 0.5 blend mismatch")

	# 3. Page wipe 300 & 301 + 3D/E-mote RD pass descriptors
	var pw300_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 8,
		"logical_height": 8,
		"wipe": {
			"wipe_type": 300,
			"progress": 0.5,
			"current": [{"visible": true, "image_key": "wipe_a", "fit": "FullScreen"}],
			"next": [{"visible": true, "image_key": "wipe_b", "fit": "FullScreen"}],
		},
	}
	var pw300_res: Dictionary = r.execute_draw_plan(UrgalRenderIR.normalize_draw_plan(pw300_frame)["plan"])
	assert(bool(pw300_res.get("ok", false)), "page_wipe_300 failed")
	var pw_rgba: PackedByteArray = pw300_res["rgba8"]
	assert(int(pw_rgba[2]) == 255 and int(pw_rgba[(0 * 8 + 7) * 4]) == 255, "page_wipe_300 horizontal split mismatch")

	var rd_frame: Dictionary = {
		"schema_version": 1,
		"logical_width": 16,
		"logical_height": 16,
		"sprites": [
			{
				"visible": true,
				"mesh_kind": "skinned_mesh",
				"image_key": "char_tex0",
				"normal_image_key": "char_nrm_tex5",
				"toon_lut_image_key": "char_lut_tex6",
				"shadow_cast": true,
				"shadow_receive": true,
				"camera_enabled": true,
				"light_enabled": true,
				"lighting_type": "Toon",
				"emote_render": {
					"render_id": 7,
					"version": 1,
					"width": 16,
					"height": 16,
					"draws": [
						{
							"texture": "em_tex",
							"blend_mode": "Normal",
							"stencil_phases": [1],
							"stencil_sources": ["em_mask"],
						},
					],
				},
			},
		],
	}
	var rd_norm: Dictionary = UrgalRenderIR.normalize_draw_plan(rd_frame)
	assert(bool(rd_norm.get("ok", false)), "3D/E-mote normalize failed")
	var rd_desc: Dictionary = r.build_rd_pass_descriptors(rd_norm["plan"])
	assert(bool(rd_desc.get("ok", false)), "build_rd_pass_descriptors failed: " + String(rd_desc.get("error", "")))
	var rd_passes: Array = rd_desc["rd_passes"]
	assert(rd_passes.size() == 3, "Expected shadow_map + emote_compose + main_scene RD passes")

	# 4. Fail-closed rejection of unknown pass kind and unknown command kind
	var bad_pass_plan: Dictionary = {
		"schema_version": 1,
		"logical_size": [8, 8],
		"passes": [{"name": "unknown_magic_pass", "render_target": "swapchain", "commands": []}],
	}
	assert(not bool(r.execute_draw_plan(bad_pass_plan).get("ok", false)), "Must reject unknown pass kind")

	var bad_cmd_plan: Dictionary = {
		"schema_version": 1,
		"logical_size": [8, 8],
		"passes": [
			{
				"name": "main",
				"render_target": "swapchain",
				"commands": [
					{
						"kind": "bogus_cmd",
						"pass_name": "main",
						"render_target": "swapchain",
						"blend_state": {"blend": "Normal", "blend_code": 0},
						"depth_state": {},
						"uniforms": {},
						"texture_keys": {},
					},
				],
			},
		],
	}
	assert(not bool(r.execute_draw_plan(bad_cmd_plan).get("ok", false)), "Must reject unknown command kind")
	_passed_sections += 1
	print("[PASS] UrgalSiglusGodotRenderer 6 blends, ClipRect, Wipe, PageWipe, FrameCapture, RD descriptors, fail-closed")


func _test_siglus_engine_and_patch_vfs() -> void:
	var reg: UrgalEngineRegistry = UrgalEngineRegistry.new()
	reg.register_engine("siglus", func() -> UrgalEngine: return UrgalSiglusEngine.new())

	# 1. Siglus detection + patch mounting
	var sig_dir: String = _tmp_root.path_join("fam_siglus")
	_write_text(sig_dir.path_join("Scene.pck"), "PCK")
	_write_text(sig_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(sig_dir.path_join("script/hello.txt"), "original_text")
	_write_text(sig_dir.path_join("patches/cn_patch/overlay/script/hello.txt"), "patched_text")
	_write_text(sig_dir.path_join("patches/cn_patch/urgal_patch.toml"),
		"schema_version = 1\nid = \"cn_patch\"\nengine = \"siglus\"\npriority = 200\n\n[[file_overlays]]\nmount_point = \"\"\npath = \"overlay\"\npriority = 200\n"
	)

	var det_sig: Dictionary = reg.detect_game(sig_dir)
	assert(bool(det_sig["matched"]) and String(det_sig["engine_id"]) == "siglus", "Failed to detect siglus")
	var det_sig_details: Dictionary = det_sig["details"]
	assert(String(det_sig_details["family"]) == "siglus", "Expected family=siglus")

	var eng: UrgalSiglusEngine = UrgalSiglusEngine.new()
	var vfs: UrgalVFS = UrgalVFS.new()
	eng.bind_core(vfs, UrgalSampleAudioClock.new(), null, UrgalInputBus.new(), UrgalSaveSandbox.new())
	var proj_root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	eng.core_library_override = proj_root.path_join("native/build/liburgal_mock_core.so")
	assert(eng.boot(sig_dir) == OK, "SiglusEngine boot failed")
	var read_text: String = vfs.read_bytes("script/hello.txt").get_string_from_utf8()
	assert(read_text == "patched_text", "Expected patch overlay to override script/hello.txt, got: " + read_text)
	var st: Dictionary = eng.get_runtime_status()
	assert(int(st["patch_count"]) == 1 and bool(st["core_active"]), "Expected 1 active patch and active core")
	eng.shutdown()

	# 2. RealLive detection
	var rl_dir: String = _tmp_root.path_join("fam_reallive")
	_write_text(rl_dir.path_join("SEEN.TXT"), "")
	_write_text(rl_dir.path_join("Gameexe.ini"), "INI")
	var seen := FileAccess.open(rl_dir.path_join("SEEN0000.TXT"), FileAccess.WRITE)
	seen.store_32(0x1d0)
	seen.close()
	var det_rl: Dictionary = eng.probe_game_dir(rl_dir)
	var rl_details: Dictionary = det_rl["details"]
	assert(bool(det_rl["matched"]) and String(rl_details["family"]) == "reallive", "Failed to detect reallive")

	# 3. AVG32 detection
	var avg_dir: String = _tmp_root.path_join("fam_avg32")
	_write_text(avg_dir.path_join("DAT/SEEN001.TXT"), "TPC32")
	_write_text(avg_dir.path_join("Gameexe.ini"), "INI")
	var det_avg: Dictionary = eng.probe_game_dir(avg_dir)
	var avg_details: Dictionary = det_avg["details"]
	assert(bool(det_avg["matched"]) and String(avg_details["family"]) == "avg32", "Failed to detect avg32")

	# 4. UK2 detection
	var uk2_dir: String = _tmp_root.path_join("fam_uk2")
	_write_text(uk2_dir.path_join("UK2.CFG"), "START=start.mes1")
	var det_uk2: Dictionary = eng.probe_game_dir(uk2_dir)
	var uk2_details: Dictionary = det_uk2["details"]
	assert(bool(det_uk2["matched"]) and String(uk2_details["family"]) == "uk2", "Failed to detect uk2")

	_passed_sections += 1
	print("[PASS] UrgalSiglusEngine 4-family detection & UrgalVFS patch mount")


func _test_sprite_anchor_and_launcher_input_passthrough() -> void:
	var r := preload("res://tests/siglus/siglus_reference_renderer.gd").new()
	assert(bool(r.register_solid_texture("quad4", 4, 4, Color(1.0, 0.2, 0.4, 1.0)).get("ok", false)))
	var plan: Dictionary = {
		"schema_version": 1,
		"logical_size": [8, 8],
		"passes": [{
			"name": "main",
			"render_target": "swapchain",
			"clear_color": [0.0, 0.0, 0.0, 1.0],
			"commands": [{
				"kind": "sprite_2d",
				"pass_name": "main",
				"render_target": "swapchain",
				"scissor_rect": null,
				"blend_state": {"blend": "Normal", "blend_code": 0, "alpha_blend": true, "alpha_test": false, "culling": false},
				"depth_state": {"depth_test": false, "depth_write": false},
				"texture_keys": {"tex0": "quad4"},
				"transform": {
					"x": 2,
					"y": 2,
					"z": 0.0,
					"fit": "PixelRect",
					"size_mode": "Intrinsic",
					"explicit_width": 4,
					"explicit_height": 4,
					"scale_x": 1.0,
					"scale_y": 1.0,
					"rotate": 0.0,
					"object_anchor": true,
					"pivot_x": 2.0,
					"pivot_y": 2.0,
					"texture_center_x": 0.0,
					"texture_center_y": 0.0,
					"src_clip": null,
				},
				"uniforms": {"alpha": 255, "tr": 255},
			}],
		}],
	}
	var res: Dictionary = r.execute_draw_plan(plan)
	assert(bool(res.get("ok", false)), "object_anchor render failed: %s" % str(res.get("error", "")))
	var px: PackedByteArray = res["rgba8"]
	# (0, 0) must be covered by the anchored 4x4 sprite (top-left = pos(2,2) - pivot(2,2) = (0,0)).
	assert(px[0] == 255 and px[1] == 51 and px[2] == 102, "Expected anchored sprite at (0,0), got (%d,%d,%d)" % [px[0], px[1], px[2]])
	# (5, 5) must stay black background (not shifted down-right into [2..6, 2..6]).
	var idx55: int = (5 * 8 + 5) * 4
	assert(px[idx55] == 0 and px[idx55 + 1] == 0 and px[idx55 + 2] == 0, "Expected background at (5,5)")

	var main_scene := load("res://scenes/urgal_main.tscn") as PackedScene
	assert(main_scene != null, "Failed to load urgal_main.tscn")
	var launcher := main_scene.instantiate() as Control
	assert(launcher.mouse_filter == Control.MOUSE_FILTER_IGNORE, "UrgalMain root must not swallow game pointer/touch input")
	launcher.free()

	_passed_sections += 1
	print("[PASS] Siglus object_anchor/pivot/texture_center transform & UrgalLauncher input passthrough")


func _initialize() -> void:
	print("=== Urgal Core Host & Siglus Renderer E2E Test ===")
	_tmp_root = OS.get_cache_dir().path_join("urgal_core_host_e2e_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_tmp_root)

	_test_urgal_core_host()
	_test_ir_step_has_no_fallback()
	_test_renderer_2d_blends_clip_wipe_and_fail_closed()
	_test_siglus_engine_and_patch_vfs()
	_test_sprite_anchor_and_launcher_input_passthrough()

	_remove_dir_recursive(_tmp_root)
	if _passed_sections != 5:
		printerr("Core host regression stopped before all assertions completed")
		quit(1)
		return
	print("PASS urgal_core_host: all checks passed")
	quit(0)
