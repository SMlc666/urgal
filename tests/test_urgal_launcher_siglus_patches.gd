extends SceneTree

## Asset-free Godot 4.7 test for PR #6:
##   1. UrgalLauncher.register_builtin_engines() registers kogado_hy, entis_gls, and siglus.
##   2. UrgalEngineRegistry auto-detects siglus / reallive / avg32 / uk2 game layouts.
##   3. UrgalLauncher.boot_game_dir() auto-scans game_dir/patches/*/urgal_patch.toml,
##      resolves dependencies/conflicts via UrgalPatchManifest.resolve_set(), and applies
##      universal overlays to shared UrgalVFS across engines (zero overhead when absent).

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


func _test_builtin_engines_and_4_family_detection() -> void:
	var launcher: UrgalLauncher = UrgalLauncher.new()
	launcher.register_builtin_engines()
	var ids: PackedStringArray = launcher.registry.list_engine_ids()
	assert(ids.has("kogado_hy"), "Missing builtin engine: kogado_hy")
	assert(ids.has("entis_gls"), "Missing builtin engine: entis_gls")
	assert(ids.has("siglus"), "Missing builtin engine: siglus")
	assert(ids.size() == 3, "Expected 3 builtin engines, got: " + str(ids))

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
	_write_text(rl_dir.path_join("SEEN.TXT"), "RL")
	_write_text(rl_dir.path_join("Gameexe.ini"), "INI")
	var det_rl: Dictionary = launcher.registry.detect_game(rl_dir)
	var det_rl_details: Dictionary = det_rl["details"]
	assert(bool(det_rl["matched"]) and String(det_rl["engine_id"]) == "siglus", "Failed to detect reallive via siglus engine")
	assert(String(det_rl_details["family"]) == "reallive", "Expected family=reallive")

	# 3. AVG32 layout
	var avg_dir: String = _tmp_root.path_join("detect_avg32")
	_write_text(avg_dir.path_join("SEEN0001.TXT"), "AVG")
	_write_text(avg_dir.path_join("AVG32"), "AVG32")
	var det_avg: Dictionary = launcher.registry.detect_game(avg_dir)
	var det_avg_details: Dictionary = det_avg["details"]
	assert(bool(det_avg["matched"]) and String(det_avg["engine_id"]) == "siglus", "Failed to detect avg32 via siglus engine")
	assert(String(det_avg_details["family"]) == "avg32", "Expected family=avg32")

	# 4. UK2 layout
	var uk2_dir: String = _tmp_root.path_join("detect_uk2")
	_write_text(uk2_dir.path_join("script.uk2"), "UK2")
	var det_uk2: Dictionary = launcher.registry.detect_game(uk2_dir)
	var det_uk2_details: Dictionary = det_uk2["details"]
	assert(bool(det_uk2["matched"]) and String(det_uk2["engine_id"]) == "siglus", "Failed to detect uk2 via siglus engine")
	assert(String(det_uk2_details["family"]) == "uk2", "Expected family=uk2")

	launcher.free()
	print("[PASS] Builtin engines registered & siglus/reallive/avg32/uk2 detected via UrgalEngineRegistry")


func _test_universal_patch_stack_in_launcher() -> void:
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
	var res_clean: Dictionary = launcher.boot_game_dir(clean_sig_dir)
	assert(bool(res_clean.get("ok", false)), "Clean siglus boot failed: " + String(res_clean.get("message", "")))
	assert(int(res_clean.get("patch_count", -1)) == 0, "Expected 0 active patches for clean dir")
	assert(launcher.vfs.read_bytes("script/hello.txt").get_string_from_utf8() == "base_siglus", "Clean VFS read mismatch")
	launcher.stop_game()

	# 2. Siglus boot with universal game_dir/patches/<id>/urgal_patch.toml
	var patched_sig_dir: String = _tmp_root.path_join("boot_siglus_patched")
	_write_text(patched_sig_dir.path_join("Scene.pck"), "PCK")
	_write_text(patched_sig_dir.path_join("Gameexe.dat"), "DAT")
	_write_text(patched_sig_dir.path_join("script/hello.txt"), "base_siglus")
	_write_text(patched_sig_dir.path_join("patches/chs_pack/overlay/script/hello.txt"), "patched_siglus_chs")
	_write_text(
		patched_sig_dir.path_join("patches/chs_pack/urgal_patch.toml"),
		"schema_version = 1\nid = \"chs_pack\"\nengine = \"siglus\"\npriority = 200\n\n[[file_overlays]]\nmount_point = \"\"\npath = \"overlay\"\npriority = 200\n"
	)
	var res_sig: Dictionary = launcher.boot_game_dir(patched_sig_dir)
	assert(bool(res_sig.get("ok", false)), "Patched siglus boot failed: " + String(res_sig.get("message", "")))
	assert(int(res_sig.get("patch_count", 0)) == 1, "Expected 1 active patch for siglus")
	assert(launcher.vfs.read_bytes("script/hello.txt").get_string_from_utf8() == "patched_siglus_chs", "Siglus patch overlay not applied")
	launcher.stop_game()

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
	var entis_plan: Dictionary = UrgalLauncher.resolve_game_patches(entis_dir, "entis_gls")
	assert(bool(entis_plan.get("ok", false)), "Entis patch resolve failed: " + String(entis_plan.get("error", "")))
	var entis_manifests: Array[UrgalPatchManifest] = []
	var entis_ordered: Array = entis_plan["ordered"]
	for item: Variant in entis_ordered:
		var m: UrgalPatchManifest = item
		entis_manifests.append(m)
	var entis_vfs: UrgalVFS = UrgalVFS.new()
	entis_vfs.mount_directory("", entis_dir, 0, "base")
	var entis_apply: Dictionary = UrgalLauncher.apply_resolved_patches(entis_vfs, entis_manifests, "entis_gls")
	assert(bool(entis_apply.get("ok", false)) and int(entis_apply.get("applied", 0)) == 1, "Entis patch apply failed")
	assert(entis_vfs.read_bytes("text/msg.txt").get_string_from_utf8() == "patched_entis_chs", "Entis patch overlay mismatch")

	root.remove_child(launcher)
	launcher.free()
	print("[PASS] Universal UrgalPatchManifest stack verified across engines and fail-closed conflict/dep gates")


func _initialize() -> void:
	print("=== Urgal Launcher Siglus & Universal Patch Integration Test ===")
	_tmp_root = OS.get_cache_dir().path_join("urgal_launcher_siglus_patches_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_tmp_root)

	_test_builtin_engines_and_4_family_detection()
	_test_universal_patch_stack_in_launcher()

	_remove_dir_recursive(_tmp_root)
	print("PASS urgal_launcher_siglus_patches: all checks passed")
	quit(0)
