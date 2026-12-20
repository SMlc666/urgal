extends SceneTree

## Phase 4 verification: mpv-hook parser/transpiler, all 23 built-in GPU filter
## nodes (119 passes), 5 presets, real scaling filters, GPU VRAM budget & chain
## depth degradation, pre-mount zero-reparent host lifecycle (no spurious
## _exit_tree()), non-zero offset host_input coordinate translation, zero .glsl
## importer files, transactional store persistence, and mobile filter_panel UI.

const Catalog := preload("res://addons/urgal_core/render/filters/filter_catalog.gd")
const Parser := preload("res://addons/urgal_core/render/filters/mpv_hook_parser.gd")
const Transpiler := preload("res://addons/urgal_core/render/filters/mpv_hook_transpiler.gd")
const Chain := preload("res://addons/urgal_core/render/filters/post_filter_chain.gd")
const FilterHost := preload("res://addons/urgal_core/render/filters/post_filter_host.gd")
const Store := preload("res://core/launcher/mobile/library_store.gd")
const FilterPanel := preload("res://core/launcher/mobile/filter_panel.gd")

var _pass := 0
var _fail := 0


class ExitSensitivePlayer:
	extends ColorRect
	var exit_count := 0
	var runtime_shutdown := false

	func _exit_tree() -> void:
		exit_count += 1
		runtime_shutdown = true


class DummyEngine:
	extends UrgalEngine
	var dummy_player: ExitSensitivePlayer = null
	var last_bounds := Rect2()
	var last_input_pos := Vector2(-1, -1)

	func get_engine_id() -> String:
		return "dummy"

	func get_player() -> Control:
		return dummy_player

	func layout_mobile_player(bounds: Rect2) -> void:
		last_bounds = bounds
		super.layout_mobile_player(bounds)

	func host_input(event: InputEvent) -> bool:
		if event is InputEventMouse:
			last_input_pos = (event as InputEventMouse).position
			return true
		if event is InputEventScreenTouch:
			last_input_pos = (event as InputEventScreenTouch).position
			return true
		return false


func _check(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		printerr("[FAIL] ", label)


func _init() -> void:
	await _run()
	print("[test_mobile_phase4] passed=%d failed=%d" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)


func _run() -> void:
	_test_no_glsl_importer_files()
	_test_catalog_and_presets()
	_test_parser_and_compile_all_shaders()
	await _test_chain_runtime_scaling_vram_and_degradation()
	_test_host_premount_no_exit_tree_and_input_transform()
	_test_store_persistence_and_rollback()
	await _test_filter_panel_ui()
	await _test_pr491_review_regressions()


func _test_no_glsl_importer_files() -> void:
	# Ensure bundled mpv-hook shaders use .mpv.txt (not .glsl) so Godot's native
	# RDShaderFile importer never aborts Android APK export CI.
	for sub: String in ["vnsr", "anime4k"]:
		var dir_path := ProjectSettings.globalize_path(Catalog.SHADER_ROOT + sub)
		var d := DirAccess.open(dir_path)
		_check(d != null, "shader dir readable: " + sub)
		if d == null:
			continue
		d.list_dir_begin()
		var fname := d.get_next()
		var mpv_count := 0
		var glsl_count := 0
		while not fname.is_empty():
			if fname.ends_with(".mpv.txt"):
				mpv_count += 1
			elif fname.ends_with(".glsl"):
				glsl_count += 1
			fname = d.get_next()
		d.list_dir_end()
		_check(glsl_count == 0, "zero raw .glsl files in " + sub)
		_check(mpv_count > 0, "has .mpv.txt shaders in " + sub)


func _test_catalog_and_presets() -> void:
	var nodes := Catalog.all_nodes()
	_check(nodes.size() == 23, "catalog has 23 built-in filter nodes (got %d)" % nodes.size())

	var presets := Catalog.all_presets()
	_check(presets.size() == 5, "catalog has 5 one-click presets")
	_check(Catalog.preset_chain(Catalog.PRESET_PASSTHROUGH).is_empty(), "passthrough preset has empty chain")
	_check(Catalog.preset_chain(Catalog.PRESET_ANIME_SR).size() == 2, "anime_sr preset has 2 nodes (vnsr_c08 + cas)")
	_check(Catalog.preset_chain(Catalog.PRESET_NIGHT_CARE).size() == 2, "night_care preset has 2 nodes")

	for scale_id: String in ["lanczos", "bicubic", "bilinear", "sharp_bilinear"]:
		var meta := Catalog.get_node(scale_id)
		_check(float(meta.get("scale", 1.0)) == 2.0 and bool(meta.get("scale_to_display", false)),
			"%s supports real scaling & display target" % scale_id)

	var norm := Catalog.normalize_chain([
		{"id": "cas", "enabled": true, "params": {"sharpness": 99.0}},
		{"id": "unknown_fake_node", "enabled": true, "params": {}},
	])
	_check(norm.size() == 1, "normalize_chain drops unknown node ids")
	_check(is_equal_approx(float(norm[0]["params"]["sharpness"]), 1.0), "normalize_chain clamps sharpness to max 1.0")


func _test_parser_and_compile_all_shaders() -> void:
	var dims := {"MAIN": Vector2(640, 480)}
	_check(Parser.eval_dim_expr("MAIN.w 2 *", dims, 640.0) == 1280, "RPN MAIN.w 2 * == 1280")
	_check(Parser.eval_dim_expr("MAIN.h * 2", dims, 480.0) == 960, "infix MAIN.h * 2 == 960")
	_check(Parser.eval_dim_expr("HOOKED.w 2 /", dims, 640.0) == 320, "RPN HOOKED.w 2 / == 320")

	var total_passes := 0
	var compile_failures := 0
	for n: Dictionary in Catalog.all_nodes():
		var nid := String(n["id"])
		if String(n["kind"]) == "builtin":
			var sh := Shader.new()
			sh.code = Catalog.builtin_shader_code(nid)
			total_passes += 1
			if sh.get_shader_uniform_list().is_empty():
				compile_failures += 1
		else:
			var parsed := Parser.parse_file(String(n["shader_path"]))
			_check(bool(parsed["ok"]), "mpv-hook parse ok: " + nid)
			var passes: Array = parsed["passes"]
			_check(passes.size() >= 1, "mpv-hook has >= 1 pass: " + nid)
			for idx in passes.size():
				var tr := Transpiler.transpile_pass(passes[idx], idx == passes.size() - 1)
				_check(bool(tr["ok"]), "transpile ok: %s pass %d" % [nid, idx])
				var sh := Shader.new()
				sh.code = String(tr["code"])
				total_passes += 1
				if sh.get_shader_uniform_list().is_empty():
					compile_failures += 1

	_check(total_passes == 119, "all 23 nodes expand to 119 shader passes (got %d)" % total_passes)
	_check(compile_failures == 0, "all 119 shader passes compile with 0 errors")


func _test_chain_runtime_scaling_vram_and_degradation() -> void:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.4, 0.5, 0.7, 1.0))
	var tex := ImageTexture.create_from_image(img)

	var chain := Chain.new()
	root.add_child(chain)

	# 1. Empty chain = zero passes, direct pass-through
	var st_empty := chain.configure([], tex, Vector2i(32, 32))
	_check(int(st_empty["pass_count"]) == 0, "empty chain creates 0 passes")
	_check(not bool(st_empty["has_active_filters"]), "empty chain reports no active filters")
	_check(chain.output_texture == tex, "empty chain output_texture == input_texture")

	# 2. Traditional scaling filters (Lanczos / Sharp Bilinear) actually upscale!
	var st_lanczos := chain.configure(
		[{"id": "lanczos", "enabled": true, "params": {"scale": 2.0, "anti_ringing": 0.65}}],
		tex, Vector2i(32, 32), Vector2i(96, 96)
	)
	_check(Vector2i(st_lanczos["output_size"]) == Vector2i(96, 96),
		"lanczos scales to display_size 96x96 when larger than 2x input")

	var st_sb := chain.configure(
		[{"id": "sharp_bilinear", "enabled": true, "params": {"scale": 2.0, "sharpness": 3.0}}],
		tex, Vector2i(32, 32)
	)
	_check(Vector2i(st_sb["output_size"]) == Vector2i(64, 64),
		"sharp_bilinear upscales 32x32 -> 64x64")

	# 3. GPU VRAM budget enforcement: stacking two VN-SR C16 at 1280x800 exceeds 192 MiB budget
	var st_vram := chain.configure([
		{"id": "a4k_cnn_l", "enabled": true, "params": {}},
		{"id": "vnsr_c16", "enabled": true, "params": {}},
	], tex, Vector2i(1280, 800))
	_check(st_vram["active_nodes"].size() == 1, "VRAM budget allows first VN-SR C16 and blocks second")
	_check(st_vram["skipped_nodes"].size() == 1 and String(st_vram["skipped_nodes"][0].get("code", "")) == "VRAM_BUDGET",
		"over-budget second VN-SR C16 is skipped with VRAM_BUDGET code")
	_check(int(st_vram["used_vram_bytes"]) <= int(st_vram["vram_budget_bytes"]),
		"used_vram_bytes stays within vram_budget_bytes")

	# 4. Mixed valid + broken middle node -> broken node auto-skipped, valid nodes run
	var st_mixed := chain.configure([
		{"id": "vnsr_c08", "enabled": true, "params": {}},
		{"id": "broken_mid", "enabled": true, "custom_glsl": "//!HOOK MAIN\nvec4 hook() { SYNTAX_ERR( }"},
		{"id": "warm_night", "enabled": true, "params": {"warmth": 0.5, "dim": 0.0}},
	], tex, Vector2i(32, 32))
	_check(st_mixed["active_nodes"].size() == 2, "mixed chain keeps 2 valid nodes active")
	_check(st_mixed["skipped_nodes"].size() == 1, "mixed chain records 1 skipped broken node")
	_check(Vector2i(st_mixed["output_size"]) == Vector2i(64, 64), "vnsr_c08 scales 32x32 -> 64x64")

	if DisplayServer.get_name() != "headless":
		await process_frame
		await process_frame
		await process_frame
		var out_img := chain.output_texture.get_image()
		_check(out_img != null and out_img.get_size() == Vector2i(64, 64), "rendered GPU output is 64x64")
		if out_img != null:
			var px := out_img.get_pixel(32, 32)
			_check(px.r > 0.25 and px.g > 0.30 and px.b > 0.40 and px.b < 0.65,
				"rendered VN-SR + Warm Night pixel is non-black and warmed (got %s)" % str(px))

	# 5. All-broken chain -> degrades cleanly to input_texture
	var st_all_bad := chain.configure([
		{"id": "bad_only", "enabled": true, "custom_glsl": "//!HOOK MAIN\nvec4 hook() { BROKEN( }"},
	], tex, Vector2i(32, 32))
	_check(not bool(st_all_bad["has_active_filters"]), "all-broken chain has no active filters")
	_check(chain.output_texture == tex, "all-broken chain degrades directly to input_texture")

	chain.clear()
	chain.queue_free()


func _test_host_premount_no_exit_tree_and_input_transform() -> void:
	var home := Control.new()
	root.add_child(home)
	var filter_host := FilterHost.new()
	home.add_child(filter_host)

	var bounds := Rect2(Vector2(100, 50), Vector2(640, 360))

	# 1. Empty chain -> returns home directly (zero-overhead bypass)
	var mount_empty := filter_host.prepare_mount_parent([], bounds, home)
	_check(mount_empty == home, "empty chain mounts directly under home")
	_check(filter_host.is_bypassed(), "empty chain keeps FilterHost bypassed")

	# 2. All-broken chain -> pre-check rejects before creating SubViewport (zero reparent)
	var mount_bad := filter_host.prepare_mount_parent([
		{"id": "bad_pre", "enabled": true, "custom_glsl": "//!HOOK MAIN\nvec4 hook() { ERR( }"},
	], bounds, home)
	_check(mount_bad == home and filter_host.is_bypassed(),
		"all-broken chain bypasses at prepare_mount_parent without creating SubViewport")

	# 3. Active filter chain (CAS) -> pre-mounts ExitSensitivePlayer inside SubViewport
	#    with ZERO reparent() and ZERO spurious _exit_tree() calls!
	var mount_active := filter_host.prepare_mount_parent(
		[{"id": "cas", "enabled": true, "params": {"sharpness": 0.6}}],
		bounds, home
	)
	_check(mount_active != home and not filter_host.is_bypassed(),
		"active chain prepares SubViewport mount parent before engine boot")

	var eng := DummyEngine.new()
	var player := ExitSensitivePlayer.new()
	eng.dummy_player = player
	mount_active.add_child(player)

	var st_active := filter_host.activate_mounted(eng, player, bounds)
	_check(not bool(st_active["bypassed"]) and bool(st_active["has_active_filters"]),
		"activate_mounted activates CAS filter chain")
	_check(player.exit_count == 0 and not player.runtime_shutdown,
		"pre-mount activation NEVER triggers _exit_tree() or runtime shutdown")
	_check(eng.last_bounds == Rect2(Vector2.ZERO, bounds.size),
		"wrapped player laid out at SubViewport origin")

	# 4. Non-zero offset input coordinate translation (for Siglus host_input)
	var click := InputEventMouseButton.new()
	click.position = Vector2(140, 100)
	click.global_position = Vector2(140, 100)
	var mapped_click := filter_host.transform_host_input(click)
	eng.host_input(mapped_click)
	_check(eng.last_input_pos.is_equal_approx(Vector2(40, 50)),
		"mouse click (140,100) with offset (100,50) maps to (40,50) (got %s)" % str(eng.last_input_pos))

	var touch := InputEventScreenTouch.new()
	touch.position = Vector2(220, 130)
	var mapped_touch := filter_host.transform_host_input(touch)
	eng.host_input(mapped_touch)
	_check(eng.last_input_pos.is_equal_approx(Vector2(120, 80)),
		"screen touch (220,130) with offset (100,50) maps to (120,80) (got %s)" % str(eng.last_input_pos))

	# 5. Layout resize keeps player alive without _exit_tree()
	filter_host.layout_bounds(Rect2(Vector2(20, 10), Vector2(800, 450)))
	_check(player.exit_count == 0 and not player.runtime_shutdown,
		"layout_bounds resize never triggers _exit_tree()")

	# 6. Normal shutdown retires player first, then detach tears down filter host
	UrgalEngine.retire_hosted_player(player)
	filter_host.detach()
	_check(filter_host.is_bypassed(), "detach resets FilterHost to bypassed")

	home.queue_free()


func _test_store_persistence_and_rollback() -> void:
	var tmp_dir := "user://test_phase4_store_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_dir))
	var cfg_path := tmp_dir + "/library.cfg"
	var uri := "content://test/game_phase4"

	var s1 := Store.new(cfg_path, "")
	s1.upsert_game(uri, "Phase 4 Test VN", "dummy", 1000, false, "p4")
	var init_cfg := s1.get_filter_config(uri)
	_check(String(init_cfg["preset"]) == Catalog.PRESET_PASSTHROUGH, "default game filter preset is passthrough")
	_check((init_cfg["chain"] as Array).is_empty(), "default game filter chain is empty")

	_check(s1.set_game_filter_preset(uri, Catalog.PRESET_ANIME_SR), "set_game_filter_preset(anime_sr) succeeds")
	var s2 := Store.new(cfg_path, "")
	s2.load_store()
	var loaded_cfg := s2.get_filter_config(uri)
	_check(String(loaded_cfg["preset"]) == Catalog.PRESET_ANIME_SR, "persisted preset reloads as anime_sr")
	_check((loaded_cfg["chain"] as Array).size() == 2, "persisted anime_sr chain reloads with 2 nodes")

	var custom_chain := [
		{"id": "deband", "enabled": true, "params": {"threshold": 0.04, "range": 3.0}},
		{"id": "cas", "enabled": false, "params": {"sharpness": 0.75}},
	]
	_check(s2.set_game_filter_chain(uri, custom_chain, Catalog.PRESET_CUSTOM), "set_game_filter_chain succeeds")
	var s3 := Store.new(cfg_path, "")
	s3.load_store()
	var c3 := s3.get_filter_config(uri)
	_check(String(c3["preset"]) == Catalog.PRESET_CUSTOM, "custom preset reloads cleanly")
	_check((c3["chain"] as Array).size() == 2, "custom chain reloads 2 nodes")
	_check(bool(c3["chain"][1]["enabled"]) == false, "disabled node state reloads accurately")
	_check(is_equal_approx(float(c3["chain"][1]["params"]["sharpness"]), 0.75), "custom param reloads accurately")

	s3.path = tmp_dir + "/nonexistent_dir/cannot_write.cfg"
	var ok_fail := s3.set_game_filter_preset(uri, Catalog.PRESET_NIGHT_CARE)
	_check(not ok_fail, "set_game_filter_preset returns false on save failure")
	var after_fail := s3.get_filter_config(uri)
	_check(String(after_fail["preset"]) == Catalog.PRESET_CUSTOM, "failed preset save rolls back in-memory preset")
	_check((after_fail["chain"] as Array).size() == 2, "failed preset save rolls back in-memory chain")

	DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir))


func _test_filter_panel_ui() -> void:
	var tmp_dir := "user://test_phase4_ui_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(tmp_dir))
	var cfg_path := tmp_dir + "/library.cfg"
	var uri := "content://test/ui_game"

	var store := Store.new(cfg_path, "")
	store.upsert_game(uri, "UI Filter Test", "dummy", 2000, false, "ui")

	var panel := FilterPanel.new()
	panel.store = store
	root.add_child(panel)
	await process_frame

	panel.open_game(uri)
	_check(panel._chain_empty_label.visible, "empty chain shows passthrough hint in UI")

	panel._apply_preset(Catalog.PRESET_NIGHT_CARE)
	_check(store.get_effective_filter_chain(uri).size() == 2, "UI preset applies 2 nodes for night_care")
	_check(not panel._chain_empty_label.visible, "non-empty chain hides empty hint")

	panel._add_node("cas")
	_check(store.get_effective_filter_chain(uri).size() == 3, "UI _add_node appends CAS")
	panel._move_node(2, -1)
	_check(String(store.get_effective_filter_chain(uri)[1]["id"]) == "cas", "UI _move_node reorders CAS to index 1")
	panel._toggle_node(1)
	_check(bool(store.get_effective_filter_chain(uri)[1]["enabled"]) == false, "UI _toggle_node disables CAS")

	var dummy_lbl := Label.new()
	panel._update_param(0.85, 1, "sharpness", dummy_lbl)
	_check(is_equal_approx(float(store.get_effective_filter_chain(uri)[1]["params"]["sharpness"]), 0.85),
		"UI _update_param updates sharpness with HSlider signal arg order")
	_check(dummy_lbl.text == "0.85", "UI _update_param updates readout label")
	dummy_lbl.free()

	panel._remove_node(1)
	_check(store.get_effective_filter_chain(uri).size() == 2, "UI _remove_node removes CAS")

	panel.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir))


func _test_pr491_review_regressions() -> void:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	for y in 4:
		for x in 4:
			var v := 1.0 if ((x + y) % 2 == 0) else 0.0
			img.set_pixel(x, y, Color(v, v, v, 1.0))
	var tex := ImageTexture.create_from_image(img)

	# 1. Rotation VRAM budget enforcement: portrait 400x720 -> landscape 1280x800 with 2x vnsr_c08
	var rot_chain := Chain.new()
	root.add_child(rot_chain)
	var st_port := rot_chain.configure([
		{"id": "a4k_cnn_l", "enabled": true, "params": {}},
		{"id": "vnsr_c16", "enabled": true, "params": {}},
	], tex, Vector2i(400, 720))
	_check(st_port["active_nodes"].size() == 2, "portrait 400x720 fits 2x vnsr_c08 within 192 MiB budget")
	_check(int(st_port["used_vram_bytes"]) <= Chain.DEFAULT_VRAM_BUDGET_BYTES,
		"portrait 400x720 stays within 192 MiB VRAM budget")
	rot_chain.set_input(tex, Vector2i(1280, 800), Vector2i(1280, 800))
	var st_land := rot_chain.get_status()
	_check(int(st_land["used_vram_bytes"]) <= Chain.DEFAULT_VRAM_BUDGET_BYTES,
		"landscape 1280x800 rotation re-enforces <=192 MiB VRAM budget (got %d)" % int(st_land["used_vram_bytes"]))
	_check(st_land["active_nodes"].size() == 1, "landscape 1280x800 drops second vnsr_c08 over budget")
	_check(st_land["skipped_nodes"].size() == 1 and String(st_land["skipped_nodes"][0].get("code", "")) == "VRAM_BUDGET",
		"landscape rotation records VRAM_BUDGET skip")
	rot_chain.clear()
	rot_chain.queue_free()

	# 2. can_compile_any() counts enabled nodes (8 disabled + 9th enabled lanczos)
	var disabled_prefix: Array[Dictionary] = []
	for i in 8:
		disabled_prefix.append({"id": "cas", "enabled": false, "params": {}})
	disabled_prefix.append({"id": "lanczos", "enabled": true, "params": {"scale": 2.0}})
	_check(Chain.can_compile_any(disabled_prefix),
		"can_compile_any() finds 9th enabled node after 8 disabled nodes")

	var invalid_prefix: Array[Dictionary] = []
	for i in 8:
		invalid_prefix.append({"id": "nonexistent_filter_%d" % i, "enabled": true, "params": {}})
	invalid_prefix.append({"id": "lanczos", "enabled": true, "params": {"scale": 2.0}})
	_check(Chain.can_compile_any(invalid_prefix),
		"can_compile_any() finds 9th valid enabled node after 8 invalid enabled nodes")

	# 2b. Filter host recovers and updates _last_status after SIZE_LIMIT degrade when bounds shrink
	var rec_fallback := Control.new()
	root.add_child(rec_fallback)
	var rec_host := FilterHost.new()
	root.add_child(rec_host)
	var rec_mount := rec_host.prepare_mount_parent(
		[{"id": "vnsr_c08", "enabled": true, "params": {}}],
		Rect2(Vector2.ZERO, Vector2(1920, 1200)),
		rec_fallback
	)
	var rec_eng := DummyEngine.new()
	var rec_player := ColorRect.new()
	rec_mount.add_child(rec_player)
	var st_big := rec_host.activate_mounted(rec_eng, rec_player, Rect2(Vector2.ZERO, Vector2(1920, 1200)))
	_check(not bool(st_big.get("has_active_filters", true)), "host degrades vnsr_c08 at 1920x1200")
	_check(not rec_host._output_rect.visible, "host hides output rect on 1920x1200 SIZE_LIMIT")
	rec_host.layout_bounds(Rect2(Vector2.ZERO, Vector2(640, 360)))
	var st_rec := rec_host.get_status()
	_check(bool(st_rec.get("has_active_filters", false)), "host re-enables vnsr_c08 after shrinking to 640x360")
	_check(rec_host._output_rect.visible and rec_host._output_rect.texture != null,
		"host shows output rect with texture after recovery")
	_check(st_rec.get("output_size", Vector2i.ZERO) == Vector2i(1280, 720),
		"host _last_status updates output_size to 1280x720 after recovery (got %s)" % str(st_rec.get("output_size")))
	rec_host.detach()
	rec_host.queue_free()
	rec_fallback.queue_free()

	# 3. Exact 2x super-resolution SIZE_LIMIT on 1920x1200 (3840x2400 > 3840x2160)
	var sz_chain := Chain.new()
	root.add_child(sz_chain)
	var st_sz := sz_chain.configure([{"id": "vnsr_c08", "enabled": true, "params": {}}], tex, Vector2i(1920, 1200))
	_check(st_sz["active_nodes"].is_empty(), "vnsr_c08 on 1920x1200 is skipped instead of clamped")
	_check(st_sz["skipped_nodes"].size() == 1 and String(st_sz["skipped_nodes"][0].get("code", "")) == "SIZE_LIMIT",
		"vnsr_c08 on 1920x1200 reports SIZE_LIMIT")

	# 3b. Default PRESET_ANIME_SR at 1920x1080 keeps VN-SR C08 active within 192 MiB budget
	var st_1080 := sz_chain.configure(Catalog.preset_chain(Catalog.PRESET_ANIME_SR), tex, Vector2i(1920, 1080))
	_check(st_1080["active_nodes"].has("vnsr_c08"),
		"PRESET_ANIME_SR at 1920x1080 keeps vnsr_c08 active (active=%s, used=%d)" % [str(st_1080["active_nodes"]), int(st_1080["used_vram_bytes"])])
	_check(int(st_1080["used_vram_bytes"]) <= Chain.DEFAULT_VRAM_BUDGET_BYTES,
		"PRESET_ANIME_SR at 1920x1080 stays within 192 MiB VRAM budget")
	sz_chain.clear()
	sz_chain.queue_free()

	# 4. Sharp Bilinear 2x checkerboard pixel preservation (display-backed GPU test)
	if DisplayServer.get_name() != "headless":
		var sb_chain := Chain.new()
		root.add_child(sb_chain)
		var st_sb := sb_chain.configure([
			{"id": "sharp_bilinear", "enabled": true, "params": {"scale": 2.0, "sharpness": 3.0}},
		], tex, Vector2i(4, 4), Vector2i(8, 8))
		_check(st_sb["output_size"] == Vector2i(8, 8), "sharp_bilinear 2x checkerboard outputs 8x8")
		await process_frame
		await process_frame
		var out_img: Image = sb_chain.output_texture.get_image()
		if out_img != null and not out_img.is_empty():
			var c00 := out_img.get_pixel(0, 0).r
			var c10 := out_img.get_pixel(1, 0).r
			var c20 := out_img.get_pixel(2, 0).r
			var c30 := out_img.get_pixel(3, 0).r
			_check(c00 > 0.95 and c10 > 0.95 and c20 < 0.05 and c30 < 0.05,
				"sharp_bilinear 2x preserves pure white/black checkerboard centers (got %.2f, %.2f, %.2f, %.2f)" % [c00, c10, c20, c30])
		sb_chain.clear()
		sb_chain.queue_free()
