extends SceneTree

## Unit and integration checks for Issue #484 Phase 2 mobile features:
## one-click ZIP save backup & transactional restore (UrgalSaveArchive) and
## VFS overlay patch management (enable/disable, priority ordering, external
## patch directories, SAF grant lifecycle, and GameManagePanel UI).

const Store := preload("res://core/launcher/mobile/library_store.gd")
const SaveArchive := preload("res://addons/urgal_core/save/save_archive.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const Pe := preload("res://tests/kogado_hy/fixture_pe_forms.gd")
const Hy := preload("res://tests/kogado_hy/test_hy_launcher.gd")

var failures := 0
var checks := 0


class MockGrants:
	var active := ""
	var valid_trees := {}
	var released := []
	var fail_release := false

	func selected_root() -> String:
		return active

	func persisted_read_grants() -> Dictionary:
		var out := {}
		for k: String in valid_trees.keys():
			if bool(valid_trees[k]):
				out[k] = true
		return out

	func has_read_grant(path: String) -> bool:
		return bool(valid_trees.get(path, false))

	func remember_tree(path: String) -> String:
		active = path
		valid_trees[path] = true
		return ""

	func release_tree(path: String) -> bool:
		if fail_release:
			return false
		valid_trees.erase(path)
		released.append(path)
		if active == path:
			active = ""
			for k: String in valid_trees.keys():
				if bool(valid_trees[k]):
					active = k
					break
		return true


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func _initialize() -> void:
	call_deferred("_run")


func _wait_ready(view: Variant) -> void:
	for _i in 300:
		await process_frame
		if not view.visible or not view._busy:
			return
	_check(false, "Timed out waiting for mobile library")


static func _write_text(path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(content)
	f.close()


func _test_save_archive_roundtrip_and_security(tmp: String) -> void:
	var save_root := tmp.path_join("saves")
	var sb_src := UrgalSaveSandbox.new()
	_check(sb_src.configure_installation("kogado_hy", "symphonic_rain", "content://synthetic/tree/storage%3Ag1", save_root) == OK,
		"Configure source save sandbox")

	# Empty sandbox export fails cleanly
	var empty_zip := tmp.path_join("empty.zip")
	var empty_res := SaveArchive.export_sandbox(sb_src, empty_zip, {"engine_id": "kogado_hy", "game_id": "symphonic_rain"})
	_check(not bool(empty_res["ok"]), "Refuse to export empty save sandbox")

	# Populate root + nested save files
	_check(sb_src.write_bytes_atomic("slot01.sav", "SAVE-ALPHA".to_utf8_buffer()) == OK, "Write root save file")
	_write_text(sb_src.get_game_dir().path_join("sub/config.dat"), "CFG-BETA")
	var summary := SaveArchive.summarize_sandbox(sb_src)
	_check(int(summary["file_count"]) == 2 and int(summary["total_bytes"]) == 18,
		"Summarize root and nested save files")

	var zip_path := tmp.path_join("backup.zip")
	var exp := SaveArchive.export_sandbox(sb_src, zip_path, {
		"engine_id": "kogado_hy",
		"game_id": "symphonic_rain",
		"title": "Symphonic Rain",
	})
	_check(bool(exp["ok"]) and int(exp["file_count"]) == 2 and FileAccess.file_exists(zip_path),
		"Export sandbox to ZIP archive with manifest")

	# Restore into a fresh sandbox (simulating reinstall / device migration)
	var sb_dst := UrgalSaveSandbox.new()
	_check(sb_dst.configure_installation("kogado_hy", "symphonic_rain", "content://synthetic/tree/storage%3Ag1_new", save_root) == OK,
		"Configure destination save sandbox")
	var imp := SaveArchive.import_to_sandbox(sb_dst, zip_path, {
		"engine_id": "kogado_hy",
		"game_id": "symphonic_rain",
	})
	_check(bool(imp["ok"]) and int(imp["file_count"]) == 2, "Import ZIP backup into destination sandbox")
	_check(sb_dst.read_bytes("slot01.sav").get_string_from_utf8() == "SAVE-ALPHA", "Restored root save matches byte-for-byte")
	_check(FileAccess.get_file_as_string(sb_dst.get_game_dir().path_join("sub/config.dat")) == "CFG-BETA",
		"Restored nested save matches byte-for-byte")

	# Mismatched game_id or engine_id must be rejected without modifying existing saves
	var sb_other := UrgalSaveSandbox.new()
	sb_other.configure_installation("entis_gls", "entis_gls_title", "content://synthetic/tree/storage%3Aother", save_root)
	sb_other.write_bytes_atomic("keep.sav", "KEEP".to_utf8_buffer())
	var bad_engine := SaveArchive.import_to_sandbox(sb_other, zip_path, {
		"engine_id": "entis_gls",
		"game_id": "entis_gls_title",
	})
	_check(not bool(bad_engine["ok"]) and sb_other.read_bytes("keep.sav").get_string_from_utf8() == "KEEP",
		"Reject mismatched engine/game backup without altering existing saves")

	# Zip-slip traversal archive must be rejected
	var evil_zip := tmp.path_join("evil.zip")
	var packer := ZIPPacker.new()
	_check(packer.open(evil_zip) == OK, "Create synthetic traversal ZIP")
	packer.start_file("../escape.txt")
	packer.write_file("EVIL".to_utf8_buffer())
	packer.close_file()
	packer.close()
	var evil_res := SaveArchive.import_to_sandbox(sb_other, evil_zip, {"engine_id": "entis_gls", "game_id": "entis_gls_title"})
	_check(not bool(evil_res["ok"]) and not FileAccess.file_exists(save_root.path_join("escape.txt")),
		"Reject zip-slip path traversal archive")

	# Corrupt non-ZIP file must be rejected
	var corrupt_zip := tmp.path_join("corrupt.zip")
	_write_text(corrupt_zip, "not a zip file")
	var corrupt_res := SaveArchive.import_to_sandbox(sb_other, corrupt_zip, {})
	_check(not bool(corrupt_res["ok"]), "Reject corrupt non-ZIP file")

	# Manual raw ZIP without manifest (e.g. PC saves) is allowed if paths are safe
	var raw_zip := tmp.path_join("manual_pc.zip")
	var rp := ZIPPacker.new()
	_check(rp.open(raw_zip) == OK, "Create manual raw ZIP")
	rp.start_file("pc_slot.sav")
	rp.write_file("PC-SAVE".to_utf8_buffer())
	rp.close_file()
	rp.close()
	var raw_res := SaveArchive.import_to_sandbox(sb_other, raw_zip, {"engine_id": "entis_gls", "game_id": "entis_gls_title"})
	_check(bool(raw_res["ok"]) and sb_other.read_bytes("pc_slot.sav").get_string_from_utf8() == "PC-SAVE",
		"Allow importing safe raw ZIP without manifest")


func _test_patch_catalog_options_and_store_rollback(tmp: String) -> void:
	var game_dir := tmp.path_join("patch_game")
	var p1_dir := game_dir.path_join("patches/base_tl")
	var p2_dir := tmp.path_join("external_patch_hi")
	_write_text(p1_dir.path_join("overlay/script.txt"), "BASE-TEXT")
	_write_text(p1_dir.path_join("urgal_patch.toml"), """
schema_version = 1
id = "base_tl"
name = "Base Translation"
version = "1.0"
engine = "any"
priority = 100

[[file_overlays]]
path = "overlay"
mount_point = ""
priority = 100
""")
	_write_text(p2_dir.path_join("overlay/script.txt"), "OVERRIDE-TEXT")
	_write_text(p2_dir.path_join("urgal_patch.toml"), """
schema_version = 1
id = "hi_fix"
name = "Font & Script Fix"
version = "1.2"
engine = "any"
priority = 200

[[file_overlays]]
path = "overlay"
mount_point = ""
priority = 200
""")

	# Validate external patch dir
	_check(bool(UrgalPatchCatalog.validate_patch_dir(p2_dir)["ok"]), "Valid external patch directory passes validation")
	var empty_dir := tmp.path_join("not_a_patch")
	DirAccess.make_dir_recursive_absolute(empty_dir)
	_check(not bool(UrgalPatchCatalog.validate_patch_dir(empty_dir)["ok"]), "Directory without urgal_patch.toml fails validation")

	# Resolve with external dir & default priority (hi_fix wins over base_tl)
	var res_default := UrgalPatchCatalog.resolve(game_dir, "siglus", "demo", {"extra_dirs": [p2_dir]})
	_check(bool(res_default["ok"]) and (res_default["ordered"] as Array).size() == 2,
		"Resolve game-local and external patch manifests together")
	var vfs1 := UrgalVFS.new()
	var typed1: Array[UrgalPatchManifest] = []
	for m: UrgalPatchManifest in res_default["ordered"]:
		typed1.append(m)
	_check(bool(UrgalPatchCatalog.apply(vfs1, typed1, "siglus")["ok"]), "Apply default-ordered patches to VFS")
	_check(vfs1.read_bytes("script.txt").get_string_from_utf8() == "OVERRIDE-TEXT",
		"Higher priority patch wins in VFS by default")

	# Reverse priority order via priority_order (base_tl now overrides hi_fix)
	var res_reordered := UrgalPatchCatalog.resolve(game_dir, "siglus", "demo", {
		"extra_dirs": [p2_dir],
		"priority_order": ["hi_fix", "base_tl"],
	})
	_check(bool(res_reordered["ok"]), "Resolve reordered patches")
	var vfs2 := UrgalVFS.new()
	var typed2: Array[UrgalPatchManifest] = []
	for m: UrgalPatchManifest in res_reordered["ordered"]:
		typed2.append(m)
	UrgalPatchCatalog.apply(vfs2, typed2, "siglus")
	_check(vfs2.read_bytes("script.txt").get_string_from_utf8() == "BASE-TEXT",
		"User-reordered priority_order overrides manifest default priority in VFS")

	# Disable hi_fix -> only base_tl active
	var res_disabled := UrgalPatchCatalog.resolve(game_dir, "siglus", "demo", {
		"extra_dirs": [p2_dir],
		"disabled_ids": ["hi_fix"],
	})
	_check(bool(res_disabled["ok"]) and (res_disabled["ordered"] as Array).size() == 1
		and String((res_disabled["ordered"][0] as UrgalPatchManifest).id) == "base_tl",
		"Disabled patch is excluded from resolution")

	# Store persistence & rollback on unwritable path
	var cfg := tmp.path_join("p2-store.cfg")
	var st := Store.new(cfg, tmp.path_join("p2-leg.cfg"))
	var u := "content://synthetic/tree/storage%3Apgame"
	st.upsert_game(u, "Patch Game", "siglus", 1000, true, "demo")
	_check(st.add_extra_patch_dir(u, p2_dir), "Persist extra patch dir")
	_check(st.set_patch_enabled(u, "hi_fix", false), "Persist disabled patch state")
	_check(st.move_patch_priority(u, "hi_fix", -1, PackedStringArray(["base_tl", "hi_fix"])),
		"Persist patch priority move")

	# Rollback when store path becomes unwritable
	st.path = tmp.path_join("no_such_dir/p2-store.cfg")
	_check(not st.set_patch_enabled(u, "hi_fix", true), "set_patch_enabled fails on unwritable store")
	_check(st.get_patch_options(u)["disabled_ids"].has("hi_fix"), "Failed set_patch_enabled rolls back memory")
	st.path = cfg

	var st2 := Store.new(cfg, tmp.path_join("p2-leg.cfg"))
	st2.load_store()
	var opts := st2.get_patch_options(u)
	_check(opts["extra_dirs"].has(p2_dir) and opts["disabled_ids"].has("hi_fix")
		and opts["priority_order"] == PackedStringArray(["hi_fix", "base_tl"]),
		"Reload persisted per-game patch preferences cleanly")


func _test_mobile_manage_panel_end_to_end(tmp: String) -> void:
	root.content_scale_size = Vector2i(400, 720)
	var hy := tmp.path_join("hy")
	Hy._make_fixture(hy, false)
	for name in ["EvBG.pak", "EvCG.pak", "EvSE.pak"]:
		Hy._write_pack(hy.path_join(name), "fixture", PackedByteArray([1]))
	Pe.write(hy.path_join("SR.exe"))
	var art := Image.create(200, 100, false, Image.FORMAT_RGBA8)
	art.fill(Color.CORNFLOWER_BLUE)
	var atlas := Image.create(18, 30, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.WHITE)
	Hy._write_pack_entries(hy.path_join("SR.pak"), {
		"FixtureBackground": art.save_png_to_buffer(),
		"FixtureButton": atlas.save_png_to_buffer(),
	})

	var ext_patch := tmp.path_join("ext_hy_patch")
	_write_text(ext_patch.path_join("overlay/dummy.txt"), "PATCHED")
	_write_text(ext_patch.path_join("urgal_patch.toml"), """
schema_version = 1
id = "hy_zh"
name = "Hy Chinese Patch"
version = "0.9"
engine = "any"
priority = 150

[[file_overlays]]
path = "overlay"
mount_point = ""
priority = 150
""")

	var tree_hy := "content://synthetic/tree/storage%3Ahy_p2"
	var tree_patch := "content://synthetic/tree/storage%3Ahy_patch_p2"
	var grants := MockGrants.new()
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = tmp.path_join("mobile_saves")
	root.add_child(host)
	host._start_mobile(grants, func(uri: String) -> String:
		if uri == tree_hy:
			return hy
		if uri == tree_patch:
			return ext_patch
		return ""
	)
	var view: Variant = host.mobile.library
	view.store = Store.new(tmp.path_join("m2-lib.cfg"), tmp.path_join("m2-leg.cfg"))
	view._settings_panel.store = view.store
	view._manage_panel.store = view.store
	view.store.load_store()
	view._apply_appearance()
	await _wait_ready(view)

	# Launch Hy once so it joins shelf and creates its save sandbox
	view._selected(true, [tree_hy], 0)
	await _wait_ready(view)
	view._primary.pressed.emit()
	await _wait_ready(view)
	_check(host.active_engine != null and host.save_sandbox != null, "Launch Hy with isolated save sandbox")
	_check(host.save_sandbox.write_bytes_atomic("save01.dat", "MY-HY-PROGRESS".to_utf8_buffer()) == OK,
		"Write live save into Hy sandbox")
	host.stop_game()
	await _wait_ready(view)

	# Open GameManagePanel for Hy
	view._open_manage(tree_hy)
	await process_frame
	var panel: Variant = view._manage_panel
	_check(panel.visible and not view._stack.visible, "Open GameManagePanel from bookshelf")
	_check(not panel._export_btn.disabled and panel._save_summary_label.text.contains("1 个存档文件"),
		"Manage panel displays live save count and enables export")

	# Export ZIP, corrupt/overwrite sandbox save, then restore via import
	var exported := tmp.path_join("hy_backup.zip")
	var exp_res: Dictionary = panel.export_saves_to_path(exported)
	_check(bool(exp_res["ok"]) and FileAccess.file_exists(exported), "Panel exports Hy saves to ZIP")
	var sb_check := UrgalSaveSandbox.new()
	sb_check.root_dir = host.save_root
	sb_check.game_id = UrgalSaveSandbox.installation_id("kogado_hy", String(view.store.get_game(tree_hy).get("game_id", "")), tree_hy)
	sb_check.write_bytes_atomic("save01.dat", "OVERWRITTEN".to_utf8_buffer())
	var imp_res: Dictionary = panel.import_saves_from_path(exported)
	_check(bool(imp_res["ok"]) and sb_check.read_bytes("save01.dat").get_string_from_utf8() == "MY-HY-PROGRESS",
		"Panel restores Hy save from exported ZIP")

	# Add external SAF patch directory, verify grant + card, toggle disable, test rollback on release failure, then remove
	var add_res: Dictionary = panel.add_external_patch_dir(tree_patch)
	await process_frame
	_check(bool(add_res["ok"]) and grants.has_read_grant(tree_patch) and panel._patch_items.size() == 1,
		"Add external SAF patch directory and render patch card")

	panel._toggle_patch("hy_zh", false)
	await process_frame
	_check(view.store.get_patch_options(tree_hy)["disabled_ids"].has("hy_zh"),
		"Toggle patch disabled from manage panel")

	# Failed SAF release rolls back removal of external patch dir
	grants.fail_release = true
	_check(not panel.remove_external_patch_dir(tree_patch), "Failed SAF release blocks external patch removal")
	_check(view.store.get_patch_options(tree_hy)["extra_dirs"].has(tree_patch),
		"Failed SAF release rolls back external patch directory in store")
	grants.fail_release = false

	_check(panel.remove_external_patch_dir(tree_patch) and grants.released.has(tree_patch)
		and not view.store.get_patch_options(tree_hy)["extra_dirs"].has(tree_patch),
		"Remove external patch directory cleanly and release SAF grant")

	# Back closes GameManagePanel
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(not panel.visible and view._stack.visible, "Back closes GameManagePanel to bookshelf")

	host.free()


func _run() -> void:
	var temp := DirAccess.create_temp("urgal-mobile-phase2")
	var tmp := temp.get_current_dir()
	_test_save_archive_roundtrip_and_security(tmp)
	_test_patch_catalog_options_and_store_rollback(tmp)
	await _test_mobile_manage_panel_end_to_end(tmp)
	print("Phase 2 mobile checks: ", checks, "; failures=", failures)
	quit(1 if failures else 0)
