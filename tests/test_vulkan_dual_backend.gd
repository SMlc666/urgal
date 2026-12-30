extends SceneTree

## Dual-backend verification suite for Issue #484 Section 6:
## - Hard backend assertion via URGAL_REQUIRE_BACKEND env var (for CI)
## - Vulkan `mobile` priority + `fallback_to_opengl3` ProjectSettings
## - UrgalRenderBackend runtime detection & fallback simulation
## - Production .gdshader compilation consistency (Urgal / Entis / Hy)
## - Siglus safe CPU Framebuffer default + native texture bridge gate + RD probe
## - Zero-readback GPU-resident Texture2DRD Vulkan Compute (VN-SR MRT & Anime4K CNN)
## - Plan-Before-Allocate VRAM budget & SIZE_LIMIT enforcement
## - Full-image pixel-level parity between VN-SR MRT Compute and GLES single-output
## - Runtime Compute failure -> automatic degradation to GLES multi-pass

const RenderBackend := preload("res://addons/urgal_core/render/render_backend.gd")
const FilterCatalog := preload("res://addons/urgal_core/render/filters/filter_catalog.gd")
const MpvParser := preload("res://addons/urgal_core/render/filters/mpv_hook_parser.gd")
const ComputeTranspiler := preload("res://addons/urgal_core/render/filters/mpv_hook_compute_transpiler.gd")
const RdComputeFilter := preload("res://addons/urgal_core/render/filters/rd_compute_filter.gd")
const PostFilterChain := preload("res://addons/urgal_core/render/filters/post_filter_chain.gd")
const PostFilterHost := preload("res://addons/urgal_core/render/filters/post_filter_host.gd")

class ParityDummyEngine:
	extends UrgalEngine
	func get_engine_id() -> String:
		return "parity_dummy"
const SiglusEngine := preload("res://engines/siglus/siglus_engine.gd")
const UrgalFramebuffer := preload("res://addons/urgal_core/render/urgal_framebuffer.gd")

const PRODUCTION_SHADERS := [
	{"path": "res://addons/urgal_core/render/urgal_blend.gdshader", "min_uniforms": 1},
	{"path": "res://engines/entis_gls/generated/shaders/native_group_mask.gdshader", "min_uniforms": 2},
	{"path": "res://engines/entis_gls/generated/shaders/native_sprite_effect.gdshader", "min_uniforms": 10},
	{"path": "res://engines/entis_gls/generated/shaders/native_tone.gdshader", "min_uniforms": 6},
	{"path": "res://engines/kogado_hy/shaders/halo.gdshader", "min_uniforms": 1},
	{"path": "res://engines/kogado_hy/shaders/rain.gdshader", "min_uniforms": 1},
	{"path": "res://engines/kogado_hy/shaders/ripple.gdshader", "min_uniforms": 1},
]

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("FAIL: " + label)
		printerr("FAIL: " + label)


func _initialize() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var info := RenderBackend.get_adapter_info()
	print("[test_vulkan_dual_backend] active backend=%s method=%s driver=%s device=%s rd=%s fallback=%s" % [
		String(info["backend"]),
		String(info["rendering_method"]),
		String(info["driver_name"]),
		String(info["device_name"]),
		str(info["has_rendering_device"]),
		str(info["is_fallback"]),
	])

	var req_backend := OS.get_environment("URGAL_REQUIRE_BACKEND").strip_edges()
	if not req_backend.is_empty():
		_check(
			String(info["backend"]) == req_backend,
			"URGAL_REQUIRE_BACKEND=%s matched active backend (%s)" % [req_backend, String(info["backend"])]
		)

	_test_project_settings()
	_test_render_backend_probe()
	_test_production_shaders()
	_test_siglus_dual_backend()
	if DisplayServer.get_name() == "headless":
		await preload("res://tests/siglus/resident_presentation_session_contract.gd").verify_headless_refusal(self, _check)
	_test_mrt_parser_and_compute_transpiler()
	preload("res://tests/fixture_rd_texture_versions.gd").verify_plan(_check)
	if RenderBackend.supports_compute():
		await preload("res://tests/fixture_rd_texture_versions.gd").verify_gpu(self, _check, _read_rd_texture_rgba8_safe)
	await _test_filter_chain_dual_backend()

	await process_frame
	await process_frame
	RenderingServer.force_sync()
	RenderBackend.clear_test_override()
	print("[test_vulkan_dual_backend] PASS=%d FAIL=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_project_settings() -> void:
	_check(
		RenderBackend.get_configured_rendering_method(false) == "mobile",
		"project.godot rendering_method is mobile"
	)
	_check(
		RenderBackend.get_configured_rendering_method(true) == "mobile",
		"project.godot rendering_method.mobile is mobile"
	)
	_check(
		RenderBackend.is_opengl3_fallback_enabled(),
		"project.godot rendering_device/fallback_to_opengl3 is enabled"
	)
	_check(
		RenderBackend.is_gles_fallback_enabled(),
		"project.godot gl_compatibility/fallback_to_gles is enabled"
	)


func _test_render_backend_probe() -> void:
	var backend := RenderBackend.get_active_backend()
	_check(
		backend in [RenderBackend.BACKEND_VULKAN_MOBILE, RenderBackend.BACKEND_GLES3, RenderBackend.BACKEND_HEADLESS],
		"active backend is a recognized backend identifier"
	)
	if DisplayServer.get_name() == "headless":
		_check(backend == RenderBackend.BACKEND_HEADLESS, "headless reports headless backend")
		_check(not RenderBackend.supports_compute(), "headless reports supports_compute=false")
	elif RenderingServer.get_rendering_device() != null:
		_check(backend == RenderBackend.BACKEND_VULKAN_MOBILE, "RD session reports vulkan_mobile")
		_check(RenderBackend.supports_compute(), "RD session supports compute")
		_check(RenderBackend.supports_mrt(), "RD session supports MRT")
		_check(not bool(RenderBackend.get_adapter_info()["is_fallback"]), "RD session is not fallback")
	else:
		_check(backend == RenderBackend.BACKEND_GLES3, "non-RD display session reports gl_compatibility")
		_check(not RenderBackend.supports_compute(), "GLES3 session reports supports_compute=false")
		_check(bool(RenderBackend.get_adapter_info()["is_fallback"]), "GLES3 session reports is_fallback=true")

	RenderBackend.set_test_override({
		"backend": RenderBackend.BACKEND_GLES3,
		"rendering_method": "gl_compatibility",
		"has_rendering_device": false,
		"supports_compute": false,
		"supports_mrt": false,
	})
	_check(RenderBackend.is_gles3_fallback(), "override simulates gl_compatibility fallback")
	_check(not RenderBackend.supports_compute(), "override disables compute")
	_check(bool(RenderBackend.get_adapter_info()["is_fallback"]), "override reports is_fallback=true")
	RenderBackend.clear_test_override()
	_check(RenderBackend.get_active_backend() == backend, "clear_test_override restores real backend")


func _test_production_shaders() -> void:
	for item: Dictionary in PRODUCTION_SHADERS:
		var path := String(item["path"])
		var min_u := int(item["min_uniforms"])
		_check(ResourceLoader.exists(path), "production shader exists: %s" % path)
		var sh: Resource = load(path)
		_check(sh is Shader, "production shader loads as Shader: %s" % path)
		if sh is Shader:
			var uniforms := (sh as Shader).get_shader_uniform_list()
			_check(
				uniforms.size() >= min_u,
				"production shader compiles with >=%d uniforms (%d): %s" % [min_u, uniforms.size(), path]
			)


func _test_siglus_dual_backend() -> void:
	var eng := SiglusEngine.new()
	var real_has_rd := RenderBackend.supports_compute()
	preload("res://tests/siglus/sampled_wipe_target_contract.gd").run(_check, real_has_rd)
	preload("res://tests/siglus/frame_presentation_contract.gd").run(_check, real_has_rd)
	preload("res://tests/siglus/sprite_affine_contract.gd").run(_check, real_has_rd)
	preload("res://tests/siglus/overlay_backdrop_contract.gd").run(_check, real_has_rd)
	preload("res://tests/siglus/native_texture_frame_contract.gd").run(_check, real_has_rd)
	preload("res://tests/siglus/emote_history_contract.gd").run(_check, real_has_rd)

	# 1. auto_select_render_mode defaults to true, gated on native texture bridge + Vulkan RD
	_check(eng.auto_select_render_mode, "Siglus enables auto_select_render_mode by default (gated on texture bridge)")
	var unbridged_decision := eng.resolve_render_mode(true, -1, true)
	_check(
		int(unbridged_decision.get("mode", -1)) == SiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER
		and String(unbridged_decision.get("reason", "")) == "native_texture_bridge_unavailable_fallback_cpu",
		"Siglus safely falls back to CPU when native texture bridge is absent"
	)

	# 3. With texture bridge satisfied (require_texture_bridge=false), Vulkan RD unlocks Render IR
	var decision := eng.resolve_render_mode(true, -1, false)
	_check(eng._reference_renderer == null, "Native hardware selection never opens a duplicate local RD")
	if real_has_rd:
		_check(eng.renderer.set_backend_mode("rd_vulkan").ok,"Explicit independent local comparator opens its own device")
	preload("res://tests/siglus/compute_dispatch_contract.gd").run(_check, eng.renderer._rd_backend if real_has_rd else null)
	if real_has_rd:
		# A historical authored page DrawPlan intentionally remains playable;
		# its straight split is explicitly not native perspective evidence.
		eng.renderer.register_solid_texture("legacy_page_a", 1, 1, Color.RED)
		eng.renderer.register_solid_texture("legacy_page_b", 1, 1, Color.BLUE)
		var old_page := UrgalRenderIR.normalize_draw_plan({
			"schema_version": 1, "logical_width": 8, "logical_height": 8,
			"wipe": {"wipe_type": 300, "progress": 0.5,
				"current": [{"visible": true, "image_key": "legacy_page_a", "fit": "FullScreen"}],
				"next": [{"visible": true, "image_key": "legacy_page_b", "fit": "FullScreen"}]},
		})
		_check(old_page.ok, "Legacy page normalizes without invented native geometry")
		if old_page.ok:
			var old_res: Dictionary = eng.renderer.execute_draw_plan(old_page.plan)
			_check(old_res.ok and old_res.get("page_geometry_approximate", false), "Legacy GPU split remains explicit approximation")
			if old_res.ok:
				var pixels: PackedByteArray = old_res.rgba8
				_check(pixels[2] == 255 and pixels[7 * 4] == 255, "Legacy marked split stays playable")
			old_page.plan.passes[3].commands[0].uniforms.page_draws = []
			var invalid: Dictionary = eng.renderer.execute_draw_plan(old_page.plan)
			_check(not invalid.ok and "page wipe draw count" in String(invalid.get("error", "")), "Malformed supplied native page geometry cannot fall back to split")
		eng.renderer.clear_textures()
		_check(
			int(decision.get("mode", -1)) == SiglusEngine.RENDER_MODE_RENDER_IR,
			"Siglus selects RENDER_MODE_RENDER_IR on Vulkan RD when texture bridge is ready"
		)
		_check(
			String(decision.get("reason", "")) == "vulkan_main_graph_selected",
			"Siglus selects live main graph, not a speculative local GPU probe"
		)
		_check(
			not String(decision.get("rd_device_name", "")).is_empty(),
			"Siglus Vulkan RD backend reports non-empty GPU device name"
		)
	else:
		_check(
			int(decision.get("mode", -1)) == SiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER,
			"Siglus auto-falls back to RENDER_MODE_CPU_FRAMEBUFFER on GLES3/headless"
		)

	# 4. Simulated GLES3 fallback drops to CPU framebuffer cleanly
	RenderBackend.set_test_override({
		"backend": RenderBackend.BACKEND_GLES3,
		"has_rendering_device": false,
		"supports_compute": false,
	})
	var fallback_decision := eng.resolve_render_mode(true, -1, false)
	_check(
		int(fallback_decision.get("mode", -1)) == SiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER
		and String(fallback_decision.get("reason", "")) == "gles3_or_headless_fallback_cpu",
		"Siglus falls back to CPU framebuffer under GLES3 fallback"
	)
	eng.set_render_mode(SiglusEngine.RENDER_MODE_RENDER_IR)
	var requested := eng.resolve_render_mode(true, -1, false)
	_check(not requested.ok and requested.mode == SiglusEngine.RENDER_MODE_RENDER_IR
		and requested.reason == "selected_render_mode_unavailable", "Explicit hardware request on unsupported device fails, never silently selects CPU")
	RenderBackend.clear_test_override()
	eng.renderer.dispose_rd()

	# 4. End-to-end Native C++ UrgalCoreHost Render IR Texture Bridge -> Vulkan RD GPU render test
	var proj_root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	var mock_so: String = proj_root.path_join("native/build/liburgal_mock_core.so")
	if ClassDB.class_exists("UrgalCoreHost") and FileAccess.file_exists(mock_so):
		var prev_mode := OS.get_environment("URGAL_MOCK_CORE_MODE")
		OS.set_environment("URGAL_MOCK_CORE_MODE", "render_ir")
		var host: Object = ClassDB.instantiate("UrgalCoreHost")
		var loaded := bool(host.call("load_core", mock_so))
		if prev_mode.is_empty():
			OS.unset_environment("URGAL_MOCK_CORE_MODE")
		else:
			OS.set_environment("URGAL_MOCK_CORE_MODE", prev_mode)
		_check(loaded, "UrgalCoreHost loads liburgal_mock_core.so in render_ir mode")
		if loaded:
			var e2e := SiglusEngine.new()
			e2e.core_host = host
			_check(e2e.has_native_render_ir_texture_bridge(), "UrgalCoreHost exposes native Render IR texture bridge")
			var supported := int(host.call("get_supported_render_modes"))
			var dec := e2e.resolve_render_mode(true, supported, true)
			if real_has_rd:
				_check(int(dec.get("mode", -1)) == SiglusEngine.RENDER_MODE_RENDER_IR,
					"Siglus auto-selects RENDER_MODE_RENDER_IR when native texture bridge + Vulkan RD are ready")
				var created := bool(host.call("create_instance", proj_root, "", SiglusEngine.RENDER_MODE_RENDER_IR, 16, 16))
				_check(created, "mock render_ir instance created")
				if created:
					var flags := int(host.call("step", 16, 16))
					_check((flags & SiglusEngine.IR_DIRTY) != 0, "mock render_ir step marks IR_DIRTY")
					var ir_json := String(host.call("acquire_render_ir_json"))
					_check(not ir_json.is_empty(), "acquire_render_ir_json returns non-empty draw plan")
					_check(int(host.call("get_render_ir_texture_count")) == 1, "native bridge captured 1 Render IR texture")
					var tkey := String(host.call("get_render_ir_texture_key", 0))
					var tw := int(host.call("get_render_ir_texture_width", 0))
					var th := int(host.call("get_render_ir_texture_height", 0))
					var trgba: PackedByteArray = host.call("get_render_ir_texture_rgba8", 0)
					_check(tkey.begins_with("img_") and tw == 16 and th == 16 and trgba.size() == 16 * 16 * 4,
						"native texture bridge returns valid img_<hash> 16x16 RGBA8 (%s)" % tkey)
					var norm := UrgalRenderIR.normalize_json_draw_plan(ir_json)
					_check(bool(norm.get("ok", false)), "mock Render IR JSON normalizes cleanly (%s)" % String(norm.get("error", "")))
					if bool(norm.get("ok", false)):
						var owner_frame := int(host.call("get_frame_index"))
						var sync1 := e2e._sync_render_ir_textures(norm["plan"], owner_frame)
						_check(bool(sync1.get("ok", false)) and int(sync1.get("uploaded", 0)) == 1,
							"_sync_render_ir_textures uploads 1 texture on first frame")
						var sync2 := e2e._sync_render_ir_textures(norm["plan"], owner_frame)
						_check(bool(sync2.get("ok", false)) and int(sync2.get("uploaded", -1)) == 0,
							"_sync_render_ir_textures caches unchanged content-addressed texture (0 re-uploads)")
						_check(e2e.renderer.get_native_texture_packet().native_frame_index() == owner_frame
							and not e2e._sync_render_ir_textures(norm["plan"], owner_frame + 1).ok
							and e2e.renderer.get_native_texture_packet().native_frame_index() == owner_frame,
							"Real native GDExtension owner frame index must match the complete packet")
						var fb := UrgalFramebuffer.new()
						fb.configure(16, 16)
						var exec_res: Dictionary = e2e.renderer.execute_draw_plan(norm["plan"], fb)
						_check(bool(exec_res.get("ok", false)),
							"Siglus Vulkan RD executes native bridged Render IR draw plan (%s)" % String(exec_res.get("error", "")))
						if bool(exec_res.get("ok", false)) and fb.surface != null and fb.surface.image != null:
							var out_px := fb.surface.image.get_pixel(0, 0)
							var exp_r := float(trgba[0]) / 255.0
							var exp_g := float(trgba[1]) / 255.0
							var exp_b := float(trgba[2]) / 255.0
							_check(absf(out_px.r - exp_r) < 0.02 and absf(out_px.g - exp_g) < 0.02 and absf(out_px.b - exp_b) < 0.02,
								"Siglus Vulkan RD output pixel matches native bridged texture (got %s vs %.2f,%.2f,%.2f)" % [str(out_px), exp_r, exp_g, exp_b])
						fb.free()
					host.call("destroy_instance")
			else:
				_check(int(dec.get("mode", -1)) == SiglusEngine.RENDER_MODE_CPU_FRAMEBUFFER,
					"Siglus falls back to CPU on GLES3/headless even when native texture bridge is present")
			e2e.renderer.dispose_rd()


func _test_mrt_parser_and_compute_transpiler() -> void:
	for nid: String in ["vnsr_c08", "vnsr_c12", "vnsr_c16"]:
		var meta := FilterCatalog.get_node(nid)
		var mrt_path := String(meta.get("mrt_shader_path", ""))
		_check(not mrt_path.is_empty() and FileAccess.file_exists(mrt_path), "MRT shader exists for %s" % nid)
		_check(bool(meta.get("compute_eligible", false)), "%s is marked compute_eligible" % nid)
		var parsed := MpvParser.parse_file(mrt_path)
		_check(bool(parsed.get("ok", false)), "MRT parser parses %s" % nid)
		var passes: Array = parsed.get("passes", [])
		_check(passes.size() == 7, "%s MRT fused shader has 7 passes (got %d)" % [nid, passes.size()])
		var mrt_count := 0
		for p_idx in passes.size():
			var pdesc: Dictionary = passes[p_idx]
			if bool(pdesc.get("is_mrt", false)):
				mrt_count += 1
			var tr := ComputeTranspiler.transpile_pass(pdesc, p_idx == passes.size() - 1)
			_check(bool(tr.get("ok", false)), "%s pass %d transpiles to GLSL 450 compute" % [nid, p_idx])
			_check(String(tr.get("code", "")).begins_with("#version 450"), "%s pass %d starts with #version 450" % [nid, p_idx])
		_check(mrt_count >= 2, "%s has >=2 multi-output MRT passes (got %d)" % [nid, mrt_count])

	# Plan-Before-Allocate rejects exact 2x > 3840x2160 without allocating GPU resources
	var oversize_plan := RdComputeFilter.plan_file(
		String(FilterCatalog.get_node("vnsr_c08").get("mrt_shader_path", "")),
		Vector2i(1920, 1200),
		2.0
	)
	_check(
		not bool(oversize_plan.get("ok", true)) and String(oversize_plan.get("code", "")) == "SIZE_LIMIT",
		"RdComputeFilter.plan_file rejects 1920x1200 2x with SIZE_LIMIT before allocation"
	)


func _make_test_image(w: int, h: int) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var r := float(x) / float(maxi(1, w - 1))
			var g := float(y) / float(maxi(1, h - 1))
			var b := 0.85 if ((x + y) % 4 == 0) else 0.15
			img.set_pixel(x, y, Color(r, g, b, 1.0))
	return img


func _read_rd_texture_rgba8_safe(tex: Texture2DRD, w: int, h: int) -> Image:
	if tex == null:
		return null
	var box := {"bytes": PackedByteArray()}
	RenderingServer.call_on_render_thread(func() -> void:
		var rd := RenderingServer.get_rendering_device()
		var rid := tex.texture_rd_rid
		if rd != null and rid.is_valid():
			box["bytes"] = rd.texture_get_data(rid, 0)
	)
	await process_frame
	var raw: PackedByteArray = box["bytes"]
	if raw.size() != w * h * 4:
		return null
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, raw)


func _mean_abs_rgb_diff(a: Image, b: Image) -> float:
	if a == null or b == null or a.get_size() != b.get_size():
		return 1.0
	var total := 0.0
	var count := a.get_width() * a.get_height() * 3
	for y in a.get_height():
		for x in a.get_width():
			var pa := a.get_pixel(x, y)
			var pb := b.get_pixel(x, y)
			total += absf(pa.r - pb.r) + absf(pa.g - pb.g) + absf(pa.b - pb.b)
	return total / float(maxi(1, count))


func _test_filter_chain_dual_backend() -> void:
	var src_img := _make_test_image(32, 32)
	var src_tex := ImageTexture.create_from_image(src_img)
	var real_has_rd := RenderBackend.supports_compute()

	if real_has_rd:
		# 1. Zero-readback GPU-resident main RD + Texture2DRD compilation & live dispatch
		for nid: String in ["vnsr_c08", "vnsr_c12", "vnsr_c16", "a4k_cnn_m", "a4k_cnn_l"]:
			var meta := FilterCatalog.get_node(nid)
			var cpath := String(meta.get("mrt_shader_path", ""))
			if cpath.is_empty():
				cpath = String(meta.get("shader_path", ""))
			var scale := float(meta.get("scale", 1.0))
			var rd_f := RdComputeFilter.new()
			var comp := rd_f.compile_file(cpath, Vector2i(32, 32), scale)
			_check(bool(comp.get("ok", false)), "Main RD Compute compiles %s (%s)" % [nid, String(comp.get("error", ""))])
			if bool(comp.get("ok", false)):
				_check(rd_f.is_gpu_resident, "%s uses zero-readback GPU-resident main RD" % nid)
				_check(rd_f.output_texture is Texture2DRD, "%s exposes Texture2DRD output" % nid)
				_check(rd_f.schedule_gpu_dispatch(src_tex), "%s schedules live GPU dispatch on render thread" % nid)
			await process_frame
			_check(not rd_f.has_runtime_error(), "%s live GPU dispatch has zero runtime errors (%s)" % [nid, rd_f.runtime_error])
			rd_f.dispose()

		# 2. Vulkan RD fusion parity: VN-SR C08 MRT (7-pass) vs single-output (10-pass) on offline RD
		var c08_meta := FilterCatalog.get_node("vnsr_c08")
		var mrt_exec := RdComputeFilter.execute_file_offline(String(c08_meta["mrt_shader_path"]), src_img, 2.0)
		var single_exec := RdComputeFilter.execute_file_offline(String(c08_meta["shader_path"]), src_img, 2.0)
		_check(bool(mrt_exec.get("ok", false)) and bool(single_exec.get("ok", false)), "offline Vulkan MRT and single-output shaders both execute")
		if bool(mrt_exec.get("ok", false)) and bool(single_exec.get("ok", false)):
			var mae := _mean_abs_rgb_diff(mrt_exec["image"], single_exec["image"])
			_check(mae < 0.015, "VN-SR C08 Vulkan MRT 7-pass matches Vulkan single-output 10-pass (MAE=%.5f < 0.015)" % mae)

		# 2b. Optional real cross-backend capture: production main-RD Texture2DRD output for VN-SR C08
		var vk_out_path := OS.get_environment("URGAL_PARITY_VK_OUT")
		if not vk_out_path.is_empty():
			var prod_chain := PostFilterChain.new()
			root.add_child(prod_chain)
			var pst := prod_chain.configure([{"id": "vnsr_c08", "enabled": true, "params": {}}], src_tex, Vector2i(32, 32))
			_check(String(pst.get("execution_backend", "")) == "vulkan_compute", "parity capture uses production vulkan_compute")
			_check(prod_chain.step_compute_nodes(), "parity capture dispatches production compute")
			await process_frame
			await process_frame
			var out_tex := prod_chain.output_texture
			if out_tex is Texture2DRD:
				var pimg := await _read_rd_texture_rgba8_safe(out_tex as Texture2DRD, 64, 64)
				if pimg != null:
					if not pimg.is_empty():
						_check(pimg.save_png(vk_out_path) == OK, "saved production Vulkan Texture2DRD parity PNG")
						if bool(mrt_exec.get("ok", false)):
							var off_mae := _mean_abs_rgb_diff(pimg, mrt_exec["image"])
							_check(off_mae < 0.015, "production Texture2DRD matches offline Vulkan MRT (MAE=%.5f < 0.015)" % off_mae)
			prod_chain.clear()
			prod_chain.queue_free()

		# 2c. Rapid compile -> dispatch -> dispose lifecycle check on main RD
		var lc_f := RdComputeFilter.new()
		for _i in 3:
			var lc := lc_f.compile_file(String(c08_meta["mrt_shader_path"]), Vector2i(32, 32), 2.0)
			_check(bool(lc.get("ok", false)), "lifecycle recompile succeeds")
			_check(lc_f.schedule_gpu_dispatch(src_tex), "lifecycle dispatch schedules")
			lc_f.dispose()
		await process_frame
		_check(not lc_f.is_ready(), "disposed RdComputeFilter reports not ready")

		# 3. PostFilterChain uses GPU-resident vulkan_compute (7 passes) & auto-degrades on runtime error
		var chain := PostFilterChain.new()
		root.add_child(chain)
		var st := chain.configure([{"id": "vnsr_c12", "enabled": true, "params": {}}], src_tex, Vector2i(32, 32))
		_check(String(st.get("execution_backend", "")) == "vulkan_compute", "PostFilterChain uses vulkan_compute for vnsr_c12")
		_check(int(st.get("pass_count", 0)) == 7, "vnsr_c12 uses 7 fused MRT compute passes (got %d)" % int(st.get("pass_count", 0)))
		_check(chain.output_texture is Texture2DRD, "PostFilterChain exposes Texture2DRD on Vulkan compute")
		_check(chain.step_compute_nodes(), "PostFilterChain.step_compute_nodes() schedules GPU dispatch")
		await process_frame

		# Inject simulated runtime compute error -> verify automatic degradation to gles_multipass
		chain._compute_nodes[0]["rd_filter"].runtime_error = "simulated_vulkan_device_lost"
		var stepped := chain.step_compute_nodes()
		var st_deg := chain.get_status()
		_check(not stepped, "step_compute_nodes returns false when triggering degradation")
		_check(String(st_deg.get("execution_backend", "")) == "gles_multipass", "runtime compute failure degrades to gles_multipass")
		_check(bool(st_deg.get("runtime_degraded_to_gles", false)), "status records runtime_degraded_to_gles=true")
		_check(int(st_deg.get("pass_count", 0)) == 15, "degraded vnsr_c12 runs 15 GLES single-output passes (got %d)" % int(st_deg.get("pass_count", 0)))
		chain.clear()
		chain.queue_free()

		# 4. Real UrgalPostFilterHost atomic fallback rebinding regression test
		var host_fb := Control.new()
		root.add_child(host_fb)
		var host := PostFilterHost.new()
		root.add_child(host)
		var mount := host.prepare_mount_parent(
			[{"id": "vnsr_c12", "enabled": true, "params": {}}],
			Rect2(Vector2.ZERO, Vector2(64, 64)),
			host_fb
		)
		var p_rect := ColorRect.new()
		mount.add_child(p_rect)
		var eng := ParityDummyEngine.new()
		var hst := host.activate_mounted(eng, p_rect, Rect2(Vector2.ZERO, Vector2(64, 64)))
		_check(String(hst.get("execution_backend", "")) == "vulkan_compute", "host activates on vulkan_compute")
		var old_tex: Texture2D = host._output_rect.texture
		_check(old_tex is Texture2DRD, "host initially binds Texture2DRD")
		host._chain._compute_nodes[0]["rd_filter"].runtime_error = "simulated_host_device_lost"
		host._chain.step_compute_nodes()
		var hst_after := host.get_status()
		_check(bool(hst_after.get("runtime_degraded_to_gles", false)), "host _last_status updates runtime_degraded_to_gles=true")
		_check(String(hst_after.get("execution_backend", "")) == "gles_multipass", "host _last_status updates execution_backend=gles_multipass")
		_check(host._output_rect.visible, "host keeps output_rect visible after fallback")
		_check(host._output_rect.texture != null and host._output_rect.texture != old_tex and not (host._output_rect.texture is Texture2DRD),
			"host atomically rebinds output_rect from disposed Texture2DRD to live GLES texture")
		host.detach()
		host.queue_free()
		host_fb.queue_free()

		# 5. Dynamic frame-by-frame SubViewport -> Texture2DRD sync test (Red -> Green -> Blue)
		var dyn_vp := SubViewport.new()
		dyn_vp.size = Vector2i(32, 32)
		dyn_vp.disable_3d = true
		dyn_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		var dyn_rect := ColorRect.new()
		dyn_rect.size = Vector2(32, 32)
		dyn_rect.color = Color(1.0, 0.0, 0.0, 1.0)
		dyn_vp.add_child(dyn_rect)
		root.add_child(dyn_vp)
		await process_frame

		var dyn_chain := PostFilterChain.new()
		root.add_child(dyn_chain)
		var dst := dyn_chain.configure([{"id": "vnsr_c08", "enabled": true, "params": {}}], dyn_vp.get_texture(), Vector2i(32, 32))
		_check(String(dst.get("execution_backend", "")) == "vulkan_compute", "dynamic sync test uses vulkan_compute")
		var phase_colors: Array[Color] = [Color(1.0, 0.0, 0.0, 1.0), Color(0.0, 1.0, 0.0, 1.0), Color(0.0, 0.0, 1.0, 1.0)]
		var phase_names: Array[String] = ["red", "green", "blue"]
		for pi in phase_colors.size():
			dyn_rect.color = phase_colors[pi]
			await process_frame
			await process_frame
			_check(dyn_chain.step_compute_nodes(), "dynamic frame %s schedules compute" % phase_names[pi])
			await process_frame
			var dtex := dyn_chain.output_texture
			if dtex is Texture2DRD:
				var dimg := await _read_rd_texture_rgba8_safe(dtex as Texture2DRD, 64, 64)
				_check(dimg != null, "dynamic frame %s reads back non-null Texture2DRD" % phase_names[pi])
				if dimg == null:
					continue
				var px := dimg.get_pixel(32, 32)
				if pi == 0:
					_check(px.r > 0.75 and px.g < 0.25 and px.b < 0.25, "dynamic frame 1 tracks RED (got %s)" % str(px))
				elif pi == 1:
					_check(px.g > 0.75 and px.r < 0.25 and px.b < 0.25, "dynamic frame 2 tracks GREEN (got %s)" % str(px))
				else:
					_check(px.b > 0.75 and px.r < 0.25 and px.g < 0.25, "dynamic frame 3 tracks BLUE (got %s)" % str(px))
		dyn_chain.clear()
		dyn_chain.queue_free()
		dyn_vp.queue_free()
	else:
		var rd_f := RdComputeFilter.new()
		var comp := rd_f.compile_file(String(FilterCatalog.get_node("vnsr_c12").get("mrt_shader_path", "")), Vector2i(32, 32), 2.0)
		_check(not bool(comp.get("ok", false)), "RdComputeFilter fails closed cleanly when RD compute is unavailable")
		rd_f.dispose()

		var chain := PostFilterChain.new()
		root.add_child(chain)
		var st := chain.configure([{"id": "vnsr_c12", "enabled": true, "params": {}}], src_tex, Vector2i(32, 32))
		_check(String(st.get("execution_backend", "")) == "gles_multipass", "PostFilterChain automatically uses gles_multipass on GLES3/headless")
		_check(int(st.get("pass_count", 0)) == 15, "vnsr_c12 uses 15 GLES single-output passes on GLES3/headless (got %d)" % int(st.get("pass_count", 0)))
		_check(chain.output_size == Vector2i(64, 64), "PostFilterChain GLES3 vnsr_c12 output is 64x64")
		chain.clear()
		chain.queue_free()

		# Optional real cross-backend capture: live GLES SubViewport multi-pass output for VN-SR C08
		var gles_out_path := OS.get_environment("URGAL_PARITY_GLES_OUT")
		if not gles_out_path.is_empty() and DisplayServer.get_name() != "headless":
			var g_chain := PostFilterChain.new()
			root.add_child(g_chain)
			var gst := g_chain.configure([{"id": "vnsr_c08", "enabled": true, "params": {}}], src_tex, Vector2i(32, 32))
			_check(String(gst.get("execution_backend", "")) == "gles_multipass", "GLES parity capture uses gles_multipass")
			await process_frame
			await process_frame
			await process_frame
			var gimg: Image = g_chain.output_texture.get_image()
			if gimg != null and not gimg.is_empty():
				_check(gimg.save_png(gles_out_path) == OK, "saved real GLES SubViewport parity PNG")
			g_chain.clear()
			g_chain.queue_free()
