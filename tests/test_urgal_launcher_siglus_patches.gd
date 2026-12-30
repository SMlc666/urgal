extends SceneTree

## Asset-free Godot 4.7 test for PR #6:
##   1. Built-in launcher composition registers kogado_hy, entis_gls, siglus and ethornell.
##   2. UrgalEngineRegistry auto-detects siglus / reallive / avg32 / uk2 game layouts.
##   3. UrgalLauncher.boot_game_dir() auto-scans game_dir/patches/*/urgal_patch.toml,
##      resolves dependencies/conflicts via UrgalPatchManifest.resolve_set(), and applies
##      universal overlays to shared UrgalVFS across engines (zero overhead when absent).

const SessionLifetime := preload("res://tests/fixture_launcher_session_lifetime.gd")
const AudioRetirement := preload("res://tests/fixture_audio_retirement.gd")
var _audio_retirement := AudioRetirement.new()
var _retired_players: Array[WeakRef] = []
var _tmp_root: String = ""


func _write_text(path: String, text: String) -> void:
	var parent: String = path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(parent)
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to write file: " + path)
	f.store_string(text)
	f.close()


func _remove_dir_recursive(dir_path: String) -> void:
	var da: DirAccess = DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	while true:
		var entry: String = da.get_next()
		if entry.is_empty():
			break
		if entry == "." or entry == "..":
			continue
		var full: String = dir_path.path_join(entry)
		if da.current_is_dir():
			_remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(full)
	da.list_dir_end()
	DirAccess.remove_absolute(dir_path)


func _test_builtin_engines_and_family_detection() -> void:
	var launcher: UrgalLauncher = preload("res://engines/builtin_launcher.gd").new()
	launcher._register_engines()
	var ids: PackedStringArray = launcher.registry.list_engine_ids()
	assert(ids.has("kogado_hy"), "Missing builtin engine: kogado_hy")
	assert(ids.has("entis_gls"), "Missing builtin engine: entis_gls")
	assert(ids.has("siglus"), "Missing builtin engine: siglus")
	assert(ids.has("ethornell"), "Missing builtin engine: ethornell")
	assert(ids.size() == 4, "Expected 4 builtin engines, got: " + str(ids))

	# 1. Siglus layout
	var sig_dir: String = _tmp_root.path_join("detect_siglus")
	_write_text(sig_dir.path_join("Scene.pck"), "PCK")
	_write_text(sig_dir.path_join("Gameexe.dat"), "DAT")
	var det_sig: Dictionary = launcher.registry.detect_game(sig_dir)
	var det_sig_details: Dictionary = det_sig["details"]
	assert(bool(det_sig["matched"]) and String(det_sig["engine_id"]) == "siglus", "Failed to detect siglus")
	assert(String(det_sig_details["family"]) == "siglus", "Expected family=siglus")

	# 2. RealLive layout
	var rl_dir: String = _tmp_root.path_join("detect_reallive")
	_write_text(rl_dir.path_join("SEEN.TXT"), "")
	_write_text(rl_dir.path_join("Gameexe.ini"), "INI")
	var seen := FileAccess.open(rl_dir.path_join("SEEN0000.TXT"), FileAccess.WRITE)
	seen.store_32(0x1d0)
	seen.close()
	var det_rl: Dictionary = launcher.registry.detect_game(rl_dir)
	var det_rl_details: Dictionary = det_rl["details"]
	assert(bool(det_rl["matched"]) and String(det_rl["engine_id"]) == "siglus", "Failed to detect reallive via siglus engine")
	assert(String(det_rl_details["family"]) == "reallive", "Expected family=reallive")

	# 3. AVG32 layout
	var avg_dir: String = _tmp_root.path_join("detect_avg32")
	_write_text(avg_dir.path_join("DAT/SEEN001.TXT"), "TPC32")
	_write_text(avg_dir.path_join("Gameexe.ini"), "INI")
	var det_avg: Dictionary = launcher.registry.detect_game(avg_dir)
	var det_avg_details: Dictionary = det_avg["details"]
	assert(bool(det_avg["matched"]) and String(det_avg["engine_id"]) == "siglus", "Failed to detect avg32 via siglus engine")
	assert(String(det_avg_details["family"]) == "avg32", "Expected family=avg32")

	# 4. UK2 layout
	var uk2_dir: String = _tmp_root.path_join("detect_uk2")
	_write_text(uk2_dir.path_join("UK2.CFG"), "START=start.mes1")
	var det_uk2: Dictionary = launcher.registry.detect_game(uk2_dir)
	var det_uk2_details: Dictionary = det_uk2["details"]
	assert(bool(det_uk2["matched"]) and String(det_uk2["engine_id"]) == "siglus", "Failed to detect uk2 via siglus engine")
	assert(String(det_uk2_details["family"]) == "uk2", "Expected family=uk2")

	# Native BGI bootstrap detection requires archive magic; a random
	# system.arc is not enough to claim a playable engine.
	var bgi_dir := _tmp_root.path_join("detect_bgi")
	_write_text(bgi_dir.path_join("system.en.arc"), "BURIKO ARC20")
	var det_bgi := launcher.registry.detect_game(bgi_dir)
	assert(bool(det_bgi["matched"]) and String(det_bgi["engine_id"]) == "ethornell", "Expected native BGI language archive detection")
	_write_text(bgi_dir.path_join("system.en.arc"), "not a BURIKO archive")
	assert(not bool(launcher.registry.detect_game(bgi_dir)["matched"]), "Invalid BGI archive signature must be rejected")

	launcher.free()
	print("[PASS] Builtin engines registered & siglus/reallive/avg32/uk2/ethornell detected via UrgalEngineRegistry")


func _stop_and_observe(launcher: UrgalLauncher, engine: UrgalSiglusEngine) -> bool:
	var player := launcher.active_player
	var observed := is_instance_valid(player) and _audio_retirement.watch(engine._audio_player)
	if is_instance_valid(player):
		_retired_players.append(weakref(player))
	launcher.stop_game()
	return (observed and launcher.active_player == null and player.get_parent() == null
		and player.is_queued_for_deletion())


func _test_universal_patch_stack_in_launcher() -> bool:
	var main_packed: PackedScene = load("res://scenes/urgal_main.tscn") as PackedScene
	assert(main_packed != null, "Failed to load res://scenes/urgal_main.tscn")
	var launcher: UrgalLauncher = main_packed.instantiate() as UrgalLauncher
	assert(launcher != null, "Root of urgal_main.tscn must be UrgalLauncher")
	root.add_child(launcher)

	# 1. Zero patches/ directory: no side effects
	var clean_sig_dir: String = _tmp_root.path_join("boot_siglus_clean")
	_write_text(clean_sig_dir.path_join("Scene.pck"), "PCK")
	_write_text(clean_sig_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(clean_sig_dir.path_join("script/hello.txt"), "base_siglus")
	var res_missing: Dictionary = launcher.boot_game_dir(clean_sig_dir)
	assert(not bool(res_missing.get("ok", true)), "Missing core must leave launcher idle; marker filenames do not mean the game booted")
	assert(launcher.active_engine == null and launcher.active_player == null, "Missing core must not create a session")
	assert(not String(res_missing.get("message", "")).is_empty(), "Missing core must give a launch diagnostic")

	# Exercise the real Launcher -> GDExtension -> C ABI with a generated core.
	# Its pixels encode viewport coordinates and native keyboard transition,
	# so a fake boot or a four-argument adapter cannot satisfy this test.
	var mock: String = ProjectSettings.globalize_path("res://native/build/liburgal_mock_core.so")
	assert(FileAccess.file_exists(mock), "Missing generated mock core")
	launcher.registry.register_engine("siglus", func() -> UrgalEngine:
		var engine := UrgalSiglusEngine.new()
		engine.core_library_override = mock
		return engine
	)
	var res_clean: Dictionary = launcher.boot_game_dir(clean_sig_dir)
	assert(bool(res_clean.get("ok", false)), "Clean mock-core launch failed: " + String(res_clean.get("message", "")))
	assert(int(res_clean.get("patch_count", -1)) == 0, "Expected 0 active patches for clean dir")
	assert(launcher.vfs.read_bytes("script/hello.txt").get_string_from_utf8() == "base_siglus", "Clean VFS read mismatch")
	var game: UrgalSiglusEngine = launcher.active_engine as UrgalSiglusEngine
	assert(bool(game.get_runtime_status()["core_active"]), "Launcher must have a live native core")
	assert(launcher.active_player != null and game.framebuffer != null, "No visible framebuffer bound by the real launcher")
	assert(not launcher.get_node("VBox").visible and game.framebuffer.is_visible_in_tree(), "Game surface did not replace the picker")
	launcher.active_player.set_anchors_preset(Control.PRESET_TOP_LEFT)
	game.framebuffer.set_anchors_preset(Control.PRESET_TOP_LEFT)
	game.framebuffer.position = Vector2.ZERO
	game.framebuffer.size = Vector2(1280, 800) # Letterboxed y=40..759.
	var outside := InputEventMouseButton.new()
	outside.button_index = MOUSE_BUTTON_LEFT
	outside.pressed = true
	outside.position = Vector2(100, 10)
	launcher._unhandled_input(outside)
	launcher._process(0.016)
	var held_px := game.framebuffer.surface.image.get_pixel(0, 0)
	assert(held_px.g8 == 0, "A click in the black bar must not reach the core")
	var left := InputEventMouseButton.new()
	left.button_index = MOUSE_BUTTON_LEFT
	left.pressed = true
	left.position = Vector2(100, 90)
	launcher._unhandled_input(left)
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	launcher._unhandled_input(enter)
	launcher._process(0.016)
	var fb := game.framebuffer.surface.image
	assert(fb.get_pixel(0, 0).g8 == 119, "Native core missed pointer x=100 / left click")
	assert(fb.get_pixel(0, 0).b8 == 13, "Native core missed Enter(VK_RETURN)")
	assert(fb.get_pixel(1, 0).b8 == 1, "Native core missed key down")
	enter.pressed = false
	launcher._unhandled_input(enter)
	launcher._process(0.016)
	assert(fb.get_pixel(1, 0).b8 == 0, "Native core missed key up")
	# The actual hosted native core receives the same unambiguous standard VK
	# domain as the Entis XML reader, not merely a standalone enum lookup.
	for pair: Array in [[KEY_KP_0,0x60],[KEY_KP_9,0x69],[KEY_KP_MULTIPLY,0x6a],[KEY_KP_ADD,0x6b],
			[KEY_KP_SUBTRACT,0x6d],[KEY_KP_PERIOD,0x6e],[KEY_KP_DIVIDE,0x6f],[KEY_F13,0x7c],[KEY_F24,0x87],
			[KEY_CLEAR,0x0c],[KEY_ALT,0x12],[KEY_PAUSE,0x13],[KEY_CAPSLOCK,0x14],[KEY_PRINT,0x2c],
			[KEY_HELP,0x2f],[KEY_MENU,0x5d],[KEY_NUMLOCK,0x90],[KEY_SCROLLLOCK,0x91],[KEY_INSERT,0x2d],
			[KEY_KP_ENTER,0x0d],[KEY_META,0x5b]]:
		var standard := InputEventKey.new()
		standard.keycode = pair[0]
		standard.pressed = true
		launcher._unhandled_input(standard)
		launcher._process(0.016)
		fb = game.framebuffer.surface.image
		assert(fb.get_pixel(0,0).b8 == pair[1] and fb.get_pixel(1,0).b8 == 1,
			"Native hosted core missed standard VK %02x" % pair[1])
		standard.pressed = false
		launcher._unhandled_input(standard)
		launcher._process(0.016)
		fb = game.framebuffer.surface.image
		assert(fb.get_pixel(0,0).b8 == pair[1] and fb.get_pixel(1,0).b8 == 0,
			"Native hosted core missed released standard VK %02x" % pair[1])
	var oem := InputEventKey.new()
	oem.keycode = KEY_SEMICOLON
	oem.pressed = true
	launcher._unhandled_input(oem)
	launcher._process(0.016)
	fb = game.framebuffer.surface.image
	assert(fb.get_pixel(0,0).b8 == 0x5b and fb.get_pixel(1,0).b8 == 0, "Do not infer an OEM VK")
	print("PASS hosted native standard VK routes: 21 press/release pairs and unmapped OEM")
	var status := game.get_runtime_status()
	assert(int(status["software_audio_frames"]) > 0 and float(status["software_audio_peak"]) > 0.1, "No native PCM reached Godot playback")

	# Replacement failure must not destroy the previous live game.
	var next_dir: String = _tmp_root.path_join("wrong_core")
	_write_text(next_dir.path_join("Scene.pck"), "PCK")
	_write_text(next_dir.path_join("Gameexe.dat"), "DAT")
	launcher.registry.register_engine("siglus", func() -> UrgalEngine:
		var engine := UrgalSiglusEngine.new()
		engine.core_library_override = mock + ".absent"
		return engine
	)
	var rejected: Dictionary = launcher.boot_game_dir(next_dir)
	assert(not bool(rejected.get("ok", true)) and launcher.active_engine == game and game.is_booted, "Failed launch replaced the previous game")
	if not _stop_and_observe(launcher, game) or game.is_booted:
		push_error("Launcher stop must close the native core and detach its real player/mixer")
		launcher.free()
		return false
	launcher.registry.register_engine("siglus", func() -> UrgalEngine:
		var engine := UrgalSiglusEngine.new()
		engine.core_library_override = mock
		return engine
	)

	# 2. Siglus boot with universal game_dir/patches/<id>/urgal_patch.toml
	var patched_sig_dir: String = _tmp_root.path_join("boot_siglus_patched")
	_write_text(patched_sig_dir.path_join("Scene.pck"), "PCK")
	_write_text(patched_sig_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(patched_sig_dir.path_join("script/hello.txt"), "base_siglus")
	_write_text(patched_sig_dir.path_join("patches/chs_pack/overlay/script/hello.txt"), "patched_siglus_chs")
	_write_text(patched_sig_dir.path_join("patches/chs_pack/overlay/game/boot.txt"), "native overlay receipt")
	_write_text(
		patched_sig_dir.path_join("patches/chs_pack/urgal_patch.toml"),
		"schema_version = 1\nid = \"chs_pack\"\nengine = \"siglus\"\npriority = 200\n\n[[file_overlays]]\nmount_point = \"\"\npath = \"overlay\"\npriority = 200\n"
	)
	var res_sig: Dictionary = launcher.boot_game_dir(patched_sig_dir)
	assert(bool(res_sig.get("ok", false)), "Patched siglus boot failed: " + String(res_sig.get("message", "")))
	assert(int(res_sig.get("patch_count", 0)) == 1, "Expected 1 active patch for siglus")
	assert(launcher.vfs.read_bytes("script/hello.txt").get_string_from_utf8() == "patched_siglus_chs", "Siglus patch overlay not applied")
	launcher._process(0.016)
	var patched_engine := launcher.active_engine as UrgalSiglusEngine
	assert(patched_engine.framebuffer.surface.image.get_pixel(0, 0).a8 == 255, "Native core did not see the overlay during its create callback")
	_write_text(
		patched_sig_dir.path_join("patches/unavailable/urgal_patch.toml"),
		"id = 'second'\nengine = 'siglus'\n[[file_overlays]]\npath = 'second'\n"
	)
	_write_text(patched_sig_dir.path_join("patches/unavailable/second/file.txt"), "another overlay")
	var unsupported: Dictionary = launcher.boot_game_dir(patched_sig_dir)
	assert(not bool(unsupported.get("ok", true)) and launcher.active_engine == patched_engine,
		"Do not report a native patch stack that the host can only partially mount")
	if not _stop_and_observe(launcher, patched_engine):
		push_error("Patched native session did not detach its real player/mixer")
		launcher.free()
		return false

	# 3. Conflict detection fails closed BEFORE booting engine
	var conflict_dir: String = _tmp_root.path_join("boot_siglus_conflict")
	_write_text(conflict_dir.path_join("Scene.pck"), "PCK")
	_write_text(conflict_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(
		conflict_dir.path_join("patches/p_a/urgal_patch.toml"),
		"schema_version = 1\nid = \"patch_a\"\nengine = \"siglus\"\nconflicts_with = [\"patch_b\"]\n"
	)
	_write_text(
		conflict_dir.path_join("patches/p_b/urgal_patch.toml"),
		"schema_version = 1\nid = \"patch_b\"\nengine = \"siglus\"\n"
	)
	var res_conflict: Dictionary = launcher.boot_game_dir(conflict_dir)
	assert(not bool(res_conflict.get("ok", true)), "Conflicting patches must fail closed before engine boot")
	assert(launcher.active_engine == null, "Engine must remain inactive when patch resolution fails")

	# 4. Missing dependency fails closed BEFORE booting engine
	var dep_dir: String = _tmp_root.path_join("boot_siglus_missing_dep")
	_write_text(dep_dir.path_join("Scene.pck"), "PCK")
	_write_text(dep_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(
		dep_dir.path_join("patches/addon/urgal_patch.toml"),
		"schema_version = 1\nid = \"addon_patch\"\nengine = \"siglus\"\nrequires = [\"base_missing\"]\n"
	)
	var res_dep: Dictionary = launcher.boot_game_dir(dep_dir)
	assert(not bool(res_dep.get("ok", true)), "Missing patch dependency must fail closed")
	assert(launcher.active_engine == null, "Engine must remain inactive when patch dependency is missing")

	# 5. Invalid urgal_patch.toml syntax fails closed BEFORE booting engine
	var bad_toml_dir: String = _tmp_root.path_join("boot_siglus_bad_toml")
	_write_text(bad_toml_dir.path_join("Scene.pck"), "PCK")
	_write_text(bad_toml_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(
		bad_toml_dir.path_join("patches/broken/urgal_patch.toml"),
		"schema_version = 1\nid = \"unterminated\n[[[bad_header\n"
	)
	var res_bad_toml: Dictionary = launcher.boot_game_dir(bad_toml_dir)
	assert(not bool(res_bad_toml.get("ok", true)), "Invalid urgal_patch.toml syntax must fail closed")
	assert(launcher.active_engine == null, "Engine must remain inactive when urgal_patch.toml has invalid syntax")

	# 6. Universal patch stack also resolves and applies cleanly for entis_gls and kogado_hy via shared helpers
	var entis_dir: String = _tmp_root.path_join("patch_entis")
	_write_text(entis_dir.path_join("archive.noa"), "Entis")
	_write_text(entis_dir.path_join("start.csx"), "CSX")
	_write_text(entis_dir.path_join("text/msg.txt"), "base_entis")
	_write_text(entis_dir.path_join("patches/entis_chs/overlay/text/msg.txt"), "patched_entis_chs")
	_write_text(
		entis_dir.path_join("patches/entis_chs/urgal_patch.toml"),
		"schema_version = 1\nid = \"entis_chs\"\nengine = \"entis_gls\"\npriority = 150\n\n[[file_overlays]]\nmount_point = \"\"\npath = \"overlay\"\npriority = 150\n"
	)
	var entis_plan: Dictionary = UrgalPatchCatalog.resolve(entis_dir, "entis_gls")
	assert(bool(entis_plan.get("ok", false)), "Entis patch resolve failed: " + String(entis_plan.get("error", "")))
	var entis_manifests: Array[UrgalPatchManifest] = []
	var entis_ordered: Array = entis_plan["ordered"]
	for item: Variant in entis_ordered:
		var m: UrgalPatchManifest = item
		entis_manifests.append(m)
	var entis_vfs: UrgalVFS = UrgalVFS.new()
	entis_vfs.mount_directory("", entis_dir, 0, "base")
	var entis_apply: Dictionary = UrgalPatchCatalog.apply(entis_vfs, entis_manifests, "entis_gls")
	assert(bool(entis_apply.get("ok", false)) and int(entis_apply.get("applied", 0)) == 1, "Entis patch apply failed")
	assert(entis_vfs.read_bytes("text/msg.txt").get_string_from_utf8() == "patched_entis_chs", "Entis patch overlay mismatch")

	root.remove_child(launcher)
	launcher.free()
	print("[PASS] Universal UrgalPatchManifest stack verified across engines and fail-closed conflict/dep gates")
	return true


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	print("=== Urgal Launcher Siglus & Universal Patch Integration Test ===")
	_tmp_root = OS.get_cache_dir().path_join("urgal_launcher_siglus_patches_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_tmp_root)

	_test_builtin_engines_and_family_detection()
	var passed: bool = _test_universal_patch_stack_in_launcher()
	var lifetime: Variant = await SessionLifetime.new().run(self, _tmp_root, _audio_retirement)
	_remove_dir_recursive(_tmp_root)
	var retired_audio := await _audio_retirement.wait_for_all(self)
	await process_frame # Queued player ownership must have ended as well.
	for player: WeakRef in _retired_players:
		if player.get_ref() != null:
			push_error("Old native player was not freed after launcher stop")
			quit(1)
			return
	if not (passed and lifetime == true and retired_audio):
		quit(1)
		return
	print("PASS urgal_launcher_siglus_patches: all checks passed")
	quit(0)
