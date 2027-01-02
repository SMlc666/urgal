extends SceneTree

## Unit and integration checks for Issue #484 Phase 2 mobile features:
## one-click ZIP save backup & transactional restore (UrgalSaveArchive) and
## VFS overlay patch management (enable/disable, layer-isolated priority
## ordering, external patch directories, SAF grant lifecycle, engine capability
## declaration, and GameManagePanel UI).

const Store := preload("res://core/launcher/mobile/library_store.gd")
const SaveArchive := preload("res://addons/urgal_core/save/save_archive.gd")
const Grant := preload("res://addons/urgal_core/platform/android_tree_grant.gd")
const Launcher := preload("res://scenes/urgal_main.tscn")
const Pe := preload("res://tests/kogado_hy/fixture_pe_forms.gd")
const Hy := preload("res://tests/kogado_hy/test_hy_launcher.gd")

var failures := 0
var checks := 0


# Only the native chooser UI is replaced. All four production actions,
# installation checks, files, ZIPs, patches and cover caches remain real.
class PickerPanel extends "res://core/launcher/mobile/game_manage_panel.gd":
	var completed: Callable
	var modes: Array[int] = []
	var filenames := PackedStringArray()
	var next_error: Error = OK

	func _show_native_dialog(_title: String, filename: String, mode: DisplayServer.FileDialogMode,
			_filters: PackedStringArray, callback: Callable) -> Error:
		completed = callback
		modes.append(mode)
		filenames.append(filename)
		var err := next_error
		next_error = OK
		return err


class MockGrants extends UrgalAndroidTreeGrant:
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

	func _permission_state(uri: String) -> int:
		return GRANT_PRESENT if bool(valid_trees.get(uri, false)) else GRANT_ABSENT

	func _take_read_permission(uri: String) -> String:
		valid_trees[uri] = true
		return ""

	func _release_read_permission(uri: String) -> bool:
		if fail_release:
			return false
		valid_trees.erase(uri)
		released.append(uri)
		return true

	func store_tree(uri: String, make_active := true) -> bool:
		if make_active:
			active = uri
		valid_trees[uri] = true
		return true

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


func _test_save_archive_roundtrip_limits_and_rollback(tmp: String) -> bool:
	var save_root := tmp.path_join("saves")
	var sb_src := UrgalSaveSandbox.new()
	_check(sb_src.configure_installation("kogado_hy", "symphonic_rain", "content://synthetic/tree/storage%3Ag1", save_root) == OK,
		"Configure source save sandbox")

	# Empty sandbox export fails cleanly
	var empty_zip := tmp.path_join("empty.zip")
	var empty_res := SaveArchive.export_sandbox(sb_src, empty_zip, {"engine_id": "kogado_hy", "game_id": "symphonic_rain"})
	_check(not bool(empty_res["ok"]), "Refuse to export empty save sandbox")

	# Populate root + nested save files
	_check(sb_src.write_bytes_atomic("a_slot01.sav", "SAVE-ALPHA".to_utf8_buffer()) == OK, "Write root save file")
	_write_text(sb_src.get_game_dir().path_join("sub/b_config.dat"), "CFG-BETA")
	var summary := SaveArchive.summarize_sandbox(sb_src)
	_check(int(summary["file_count"]) == 2 and int(summary["total_bytes"]) == 18,
		"Summarize root and nested save files")

	# P1-1: Export enforces identical file-count and total-byte limits as import
	var over_count := SaveArchive.export_sandbox(sb_src, tmp.path_join("over_cnt.zip"), {}, {"max_files": 1})
	_check(not bool(over_count["ok"]), "Export rejects sandbox exceeding max_files limit")
	var over_bytes := SaveArchive.export_sandbox(sb_src, tmp.path_join("over_bytes.zip"), {}, {"max_total_bytes": 10})
	_check(not bool(over_bytes["ok"]), "Export rejects sandbox exceeding max_total_bytes limit")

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
	_check(sb_dst.read_bytes("a_slot01.sav").get_string_from_utf8() == "SAVE-ALPHA", "Restored root save matches byte-for-byte")
	_check(FileAccess.get_file_as_string(sb_dst.get_game_dir().path_join("sub/b_config.dat")) == "CFG-BETA",
		"Restored nested save matches byte-for-byte")

	# P1-3: Mid-import write failure rolls back overwritten file cleanly via on-disk backup
	_check(sb_dst.write_bytes_atomic("a_slot01.sav", "ORIGINAL-BEFORE-IMPORT".to_utf8_buffer()) == OK,
		"Seed existing save before simulated write failure")
	DirAccess.remove_absolute(sb_dst.get_game_dir().path_join("sub/b_config.dat"))
	var fail_second := func(sb: UrgalSaveSandbox, rel: String, data: PackedByteArray) -> Error:
		if rel == "sub/b_config.dat":
			return ERR_FILE_CANT_WRITE
		return SaveArchive._write_sandbox_entry(sb, rel, data)
	var rb_res := SaveArchive.import_to_sandbox(sb_dst, zip_path, {
		"engine_id": "kogado_hy",
		"game_id": "symphonic_rain",
	}, {}, fail_second)
	_check(not bool(rb_res["ok"]) and bool(rb_res.get("rolled_back", false)),
		"Mid-import write failure reports verified rollback")
	_check(sb_dst.read_bytes("a_slot01.sav").get_string_from_utf8() == "ORIGINAL-BEFORE-IMPORT",
		"Verified rollback restores exact pre-import save bytes")

	# P1-3: If rollback itself also fails, report rolled_back=false and preserve on-disk backup dir
	var fail_both_calls := [0]
	var fail_rollback := func(sb: UrgalSaveSandbox, rel: String, data: PackedByteArray) -> Error:
		fail_both_calls[0] += 1
		if fail_both_calls[0] == 1:
			return SaveArchive._write_sandbox_entry(sb, rel, data)
		return ERR_FILE_CANT_WRITE
	var rb_fail := SaveArchive.import_to_sandbox(sb_dst, zip_path, {
		"engine_id": "kogado_hy",
		"game_id": "symphonic_rain",
	}, {}, fail_rollback)
	var preserved_bak := String(rb_fail.get("backup_dir", ""))
	_check(not bool(rb_fail["ok"]) and not bool(rb_fail.get("rolled_back", true))
		and not preserved_bak.is_empty() and DirAccess.dir_exists_absolute(preserved_bak)
		and FileAccess.get_file_as_bytes(preserved_bak.path_join("a_slot01.sav")).get_string_from_utf8() == "ORIGINAL-BEFORE-IMPORT",
		"Failed rollback reports honestly and preserves on-disk backup directory")
	SaveArchive._remove_tree(preserved_bak)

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
	return true


func _test_self_backup_inventory(tmp: String) -> bool:
	var sb := UrgalSaveSandbox.new()
	_check(sb.configure_installation("kogado_hy", "inventory_fixture", "content://synthetic/tree/storage%3Ainventory", tmp.path_join("inventory")) == OK,
		"Configure isolated backup-in-own-sandbox fixture")
	_check(sb.write_bytes_atomic("slot.sav", "GENUINE-SAVE".to_utf8_buffer()) == OK, "Write actual save")
	var nested := sb.get_game_dir().path_join("nested")
	DirAccess.make_dir_recursive_absolute(nested)
	# A ZIP may itself be a legitimate game save. Exclude only the exact
	# current destination, never other files by extension or directory.
	var legitimate := nested.path_join("legitimate.zip")
	var packer := ZIPPacker.new()
	_check(packer.open(legitimate) == OK, "Create legitimate nested ZIP save")
	packer.start_file("native-save")
	packer.write_file("ZIP-SAVE".to_utf8_buffer())
	packer.close_file()
	packer.close()
	var zip_save := FileAccess.get_file_as_bytes(legitimate)
	var dest := nested.path_join("current.zip")
	var limits := {"max_files": 2, "max_total_bytes": 4096}
	var first := SaveArchive.export_sandbox(sb, dest, {}, limits)
	_check(first.ok and first.file_count == 2, "First in-sandbox backup includes both genuine saves")
	var alias := sb.get_game_dir().path_join("nested/../nested/current.zip")
	var second := SaveArchive.export_sandbox(sb, alias, {}, limits)
	_check(second.ok and second.get("file_count", 0) == 2,
		"Repeated nested export excludes only the same canonical destination before count limit")
	var reader := ZIPReader.new()
	_check(reader.open(dest) == OK, "Read repeated actual ZIP")
	_check(reader.file_exists("slot.sav") and reader.read_file("slot.sav") == "GENUINE-SAVE".to_utf8_buffer()
		and reader.file_exists("nested/legitimate.zip") and reader.read_file("nested/legitimate.zip") == zip_save
		and not reader.file_exists("nested/current.zip"),
		"Repeated backup contains legitimate ZIP and actual save, not its own previous output")
	reader.close()
	# Destination alone must not exhaust the raw-size budget either.
	var oversized := FileAccess.open(dest, FileAccess.WRITE)
	oversized.resize(8192)
	oversized.close()
	var third := SaveArchive.export_sandbox(sb, dest, {}, {"max_files": 3, "max_total_bytes": 4096})
	_check(third.ok and third.get("file_count", 0) == 2 and third.get("total_bytes", 0) == zip_save.size() + 12,
		"Prior destination bytes excluded from inventory and budget, not other save bytes")
	_check(FileAccess.get_file_as_bytes(legitimate) == zip_save and sb.read_bytes("slot.sav") == "GENUINE-SAVE".to_utf8_buffer(),
		"Repeated exports preserve unrelated ZIP and genuine save")
	_check(SaveArchive.summarize_sandbox(sb).file_count == 3,
		"Ordinary shelf inventory still reports every save file when not exporting")
	return true


func _write_generated_archive(path: String, rows: Array) -> bool:
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return false
	for row: Array in rows:
		if zip.start_file(String(row[0])) != OK:
			zip.close()
			return false
		var err := zip.write_file(String(row[1]).to_utf8_buffer())
		var closed := zip.close_file()
		if err != OK or closed != OK:
			zip.close()
			return false
	return zip.close() == OK


func _test_duplicate_archive_entries(tmp: String) -> bool:
	var sb := UrgalSaveSandbox.new()
	_check(sb.configure("duplicate-entry-fixture", tmp.path_join("duplicate-saves")) == OK,
		"Configure disposable archive ambiguity fixture")
	var nested := sb.get_game_dir().path_join("sub/slot.sav")
	var expected := {"engine_id":"kogado_hy", "game_id":"duplicate_fixture"}
	var matching := JSON.stringify({"schema_version":1, "engine_id":"kogado_hy", "game_id":"duplicate_fixture"})
	var conflicting := JSON.stringify({"schema_version":1, "engine_id":"entis_gls", "game_id":"other"})
	var cases := [
		["exact", [["sub/slot.sav","FIRST"], ["sub/slot.sav","SECOND"]]],
		["slash_alias", [["sub/slot.sav","FIRST"], ["sub\\slot.sav","SECOND"]]],
		["manifest", [[SaveArchive.MANIFEST_NAME,matching], [SaveArchive.MANIFEST_NAME,conflicting], ["sub/slot.sav","NEW"]]],
	]
	for spec: Array in cases:
		_check(UrgalSaveSandbox.write_local_bytes_atomic(nested, "PRIOR".to_utf8_buffer()) == OK
			and sb.write_bytes_atomic("other.sav", "PRIOR-OTHER".to_utf8_buffer()) == OK,
			"Prepare independent prior saves before ambiguity " + String(spec[0]))
		if FileAccess.file_exists(sb.get_file_path("new.sav")):
			DirAccess.remove_absolute(sb.get_file_path("new.sav"))
		var rows: Array = spec[1].duplicate()
		rows.append_array([["other.sav","OTHER"], ["new.sav","NEW"]])
		var path := tmp.path_join("duplicate-%s.zip" % spec[0])
		_check(_write_generated_archive(path, rows), "Author real ambiguous ZIP: " + String(spec[0]))
		var before_dirs := DirAccess.get_directories_at(sb.get_game_dir())
		var result := SaveArchive.import_to_sandbox(sb, path, expected)
		_check(not result.ok and String(result.get("error", "")).contains("重复"),
			"Refuse ambiguous normalized ZIP before writes: " + String(spec[0]))
		_check(FileAccess.get_file_as_string(nested) == "PRIOR"
			and sb.read_bytes("other.sav").get_string_from_utf8() == "PRIOR-OTHER"
			and not FileAccess.file_exists(sb.get_file_path("new.sav"))
			and DirAccess.get_directories_at(sb.get_game_dir()) == before_dirs,
			"Repeated file name leaves every previous save and unrelated path intact: " + String(spec[0]))

	# Repeated harmless directory markers and a single backslash spelling
	# remain compatible with ordinary raw PC ZIPs; only duplicate logical
	# file names are ambiguous.
	var unique := tmp.path_join("unambiguous.zip")
	_check(_write_generated_archive(unique, [["sub/",""], ["sub/",""], ["sub\\slot.sav","UNIQUE"], ["other.sav","OTHER"]]),
		"Author unambiguous raw ZIP using existing normalized path convention")
	var result := SaveArchive.import_to_sandbox(sb, unique, expected)
	_check(result.ok and result.get("file_count", 0) == 2 and FileAccess.get_file_as_string(nested) == "UNIQUE"
		and sb.read_bytes("other.sav").get_string_from_utf8() == "OTHER",
		"Unambiguous raw ZIP with repeated directory markers still restores byte-for-byte")
	return true


func _test_patch_layers_auxiliary_grants_and_rollback(tmp: String) -> bool:
	# P1-2: UrgalAndroidTreeGrant.store_tree(patch_uri, false) must NOT overwrite selected_root()
	var gcfg := tmp.path_join("aux-grants.cfg")
	var g := Grant.new(gcfg)
	var game_uri := "content://synthetic/tree/storage%3Agame_main"
	var patch_uri := "content://synthetic/tree/storage%3Apatch_aux"
	_check(g.store_root(game_uri) and g.store_tree(patch_uri, false), "Store main game root and auxiliary patch tree")
	var g_reload := Grant.new(gcfg)
	_check(g_reload.selected_root() == game_uri and g_reload.remembered_trees().has(patch_uri),
		"Auxiliary patch tree persists without overwriting selected_root() across restart")

	# P2-4: Multi-layer overlays with large intra-patch priority gap (+400 >> 10)
	var game_dir := tmp.path_join("patch_game")
	var p1_dir := game_dir.path_join("patches/base_tl")
	var p2_dir := tmp.path_join("external_patch_hi")
	_write_text(p1_dir.path_join("ov_low/script.txt"), "BASE-LOW")
	_write_text(p1_dir.path_join("ov_high/script.txt"), "BASE-HIGH")
	_write_text(p1_dir.path_join("urgal_patch.toml"), """
schema_version = 1
id = "base_tl"
name = "Base Translation"
version = "1.0"
engine = "any"
priority = 100

[[file_overlays]]
path = "ov_low"
mount_point = ""
priority = 100

[[file_overlays]]
path = "ov_high"
mount_point = ""
priority = 500
""")
	_write_text(p2_dir.path_join("overlay/script.txt"), "HI-FIX-TEXT")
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
priority = 100
""")

	_check(bool(UrgalPatchCatalog.validate_patch_dir(p2_dir)["ok"]), "Valid external patch directory passes validation")
	var empty_dir := tmp.path_join("not_a_patch")
	DirAccess.make_dir_recursive_absolute(empty_dir)
	_check(not bool(UrgalPatchCatalog.validate_patch_dir(empty_dir)["ok"]), "Directory without urgal_patch.toml fails validation")

	# Layer order ["base_tl", "hi_fix"]: hi_fix MUST beat base_tl even though base_tl has overlay priority 500
	var res_hi_wins := UrgalPatchCatalog.resolve(game_dir, "siglus", "demo", {
		"extra_dirs": [p2_dir],
		"priority_order": ["base_tl", "hi_fix"],
	})
	_check(bool(res_hi_wins["ok"]) and (res_hi_wins["ordered"] as Array).size() == 2,
		"Resolve game-local and external patch manifests together")
	var vfs1 := UrgalVFS.new()
	var typed1: Array[UrgalPatchManifest] = []
	for m: UrgalPatchManifest in res_hi_wins["ordered"]:
		typed1.append(m)
	_check(bool(UrgalPatchCatalog.apply(vfs1, typed1, "siglus")["ok"]), "Apply layer-ordered patches to VFS")
	_check(vfs1.read_bytes("script.txt").get_string_from_utf8() == "HI-FIX-TEXT",
		"Higher-ranked patch beats lower-ranked patch even with wide intra-patch overlay offset")

	# Layer order ["hi_fix", "base_tl"]: base_tl's internal high overlay (500) beats its low overlay (100) AND hi_fix
	var res_base_wins := UrgalPatchCatalog.resolve(game_dir, "siglus", "demo", {
		"extra_dirs": [p2_dir],
		"priority_order": ["hi_fix", "base_tl"],
	})
	_check(bool(res_base_wins["ok"]), "Resolve reversed layer order")
	var vfs2 := UrgalVFS.new()
	var typed2: Array[UrgalPatchManifest] = []
	for m: UrgalPatchManifest in res_base_wins["ordered"]:
		typed2.append(m)
	UrgalPatchCatalog.apply(vfs2, typed2, "siglus")
	_check(vfs2.read_bytes("script.txt").get_string_from_utf8() == "BASE-HIGH",
		"Reversed layer order lets higher-ranked patch win while preserving intra-patch overlay order")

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
	return true


func _test_mobile_manage_panel_end_to_end(tmp: String) -> bool:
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

	# P2-5: Engine capability declarations for hosted patches
	_check(host.registry.create_engine("kogado_hy").supports_hosted_patches(),
		"Hy engine declares hosted patch support")
	_check(host.registry.create_engine("siglus").supports_hosted_patches(),
		"Siglus engine declares hosted patch support")
	_check(not host.registry.create_engine("entis_gls").supports_hosted_patches(),
		"Entis engine accurately declares hosted patches not yet connected")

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

	# Export ZIP, overwrite sandbox save, then restore via import
	var exported := tmp.path_join("hy_backup.zip")
	_write_text(exported, "previous local archive")
	_write_text(exported + ".new", "independent draft")
	var exp_res: Dictionary = panel.export_saves_to_path(exported)
	_check(bool(exp_res["ok"]) and FileAccess.file_exists(exported), "Panel exports Hy saves to ZIP")
	_check(FileAccess.get_file_as_string(exported + ".new") == "independent draft",
		"Panel export replaces only the user-selected backup")
	var sb_check := UrgalSaveSandbox.new()
	sb_check.root_dir = host.save_root
	sb_check.game_id = UrgalSaveSandbox.installation_id("kogado_hy", String(view.store.get_game(tree_hy).get("game_id", "")), tree_hy)
	sb_check.write_bytes_atomic("save01.dat", "OVERWRITTEN".to_utf8_buffer())
	var imp_res: Dictionary = panel.import_saves_from_path(exported)
	_check(bool(imp_res["ok"]) and sb_check.read_bytes("save01.dat").get_string_from_utf8() == "MY-HY-PROGRESS",
		"Panel restores Hy save from exported ZIP")
	var inside := sb_check.get_game_dir().path_join("panel.zip")
	var inside_first: Dictionary = panel.export_saves_to_path(inside)
	var inside_second: Dictionary = panel.export_saves_to_path(inside)
	_check(inside_first.ok and inside_second.ok and inside_first.file_count == 1 and inside_second.file_count == 1,
		"Normal manage panel repeatedly exports to its own selected sandbox without recursive ZIP growth")
	DirAccess.remove_absolute(inside)

	# P1-2 + P2-5: Add external SAF patch dir; active game root must stay tree_hy, and Hy must NOT show unsupported notice
	var add_res: Dictionary = panel.add_external_patch_dir(tree_patch)
	await process_frame
	_check(bool(add_res["ok"]) and grants.has_read_grant(tree_patch) and grants.selected_root() == tree_hy
		and panel._patch_items.size() == 1 and not panel._patch_notice.visible,
		"External patch dir preserves active game root and Hy shows no false unsupported warning")

	panel._toggle_patch("hy_zh", false)
	await process_frame
	_check(view.store.get_patch_options(tree_hy)["disabled_ids"].has("hy_zh"),
		"Toggle patch disabled from manage panel")

	# P2-6: Delete manifest from external patch dir -> panel still shows stale external entry so user can remove it
	DirAccess.remove_absolute(ext_patch.path_join("urgal_patch.toml"))
	panel.refresh()
	await process_frame
	_check(panel._patch_items.size() == 1 and not bool(panel._patch_items[0]["valid"])
		and bool(panel._patch_items[0]["external"]) and String(panel._patch_items[0]["extra_uri"]) == tree_patch,
		"Stale/revoked external patch directory remains visible for user removal")

	# Failed SAF release rolls back removal of external patch dir
	grants.fail_release = true
	_check(not panel.remove_external_patch_dir(tree_patch), "Failed SAF release blocks external patch removal")
	_check(view.store.get_patch_options(tree_hy)["extra_dirs"].has(tree_patch),
		"Failed SAF release rolls back external patch directory in store")
	grants.fail_release = false

	_check(panel.remove_external_patch_dir(tree_patch) and grants.released.has(tree_patch)
		and not view.store.get_patch_options(tree_hy)["extra_dirs"].has(tree_patch),
		"Remove stale external patch directory cleanly and release SAF grant")

	# Back closes GameManagePanel; simulated app restart (view.reload) still resolves tree_hy
	host.mobile._notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await process_frame
	_check(not panel.visible and view._stack.visible, "Back closes GameManagePanel to bookshelf")
	view.reload()
	await _wait_ready(view)
	_check(view.current == tree_hy and view.candidate == tree_hy,
		"Simulated restart after external patch lifecycle keeps active game intact")

	host.free()
	return true


func _test_order_ignores_foreign_patch_ids(tmp: String) -> bool:
	var dir := tmp.path_join("family_order")
	for spec: Array in [["00_foreign", "accent", "siglus"], ["10_base", "base", "reallive"], ["20_text", "accent", "reallive"]]:
		var patch_dir := dir.path_join("patches").path_join(spec[0])
		_write_text(patch_dir.path_join("urgal_patch.toml"), "id = '%s'\nengine = '%s'\n[[file_overlays]]\npath = 'overlay'\n" % [spec[1], spec[2]])
		_write_text(patch_dir.path_join("overlay/selected.txt"), spec[0])
	var opts := {"priority_order": ["base", "accent"]}
	var inspection := UrgalPatchCatalog.inspect(dir, "reallive", "demo", opts)
	_check(inspection.ok and inspection.items.size() == 2 and inspection.items[0].id == "base"
		and inspection.items[1].id == "accent", "Inspection orders matching manifests without foreign ID collision")
	var plan := UrgalPatchCatalog.resolve(dir, "reallive", "demo", opts)
	var patches: Array[UrgalPatchManifest] = []
	patches.assign(plan.ordered)
	var vfs := UrgalVFS.new()
	_check(plan.ok and patches.size() == 2 and UrgalPatchCatalog.apply(vfs, patches, "reallive").ok
		and vfs.read_bytes("selected.txt").get_string_from_utf8() == "20_text",
		"An inactive family cannot consume an active patch's preference or change the winning bytes")
	_write_text(dir.path_join("patches/30_duplicate/urgal_patch.toml"), "id = 'accent'\nengine = 'reallive'\n")
	_check(not UrgalPatchCatalog.resolve(dir, "reallive", "demo", opts).ok and not UrgalPatchCatalog.inspect(dir, "reallive", "demo", opts).ok,
		"Duplicate IDs in the selected family still fail closed")
	return true


# A bookshelf keeps the registered adapter ID, not the patch-family ID. Drive
# the real manager and ordinary launcher against the same generated installs.
# Native execution uses our ABI fixture, not an installed game or Android SAF.
func _test_manager_matches_runtime_patch_target(tmp: String) -> bool:
	var host := Launcher.instantiate() as UrgalLauncher
	host.save_root = tmp.path_join("target_saves")
	root.add_child(host)
	var roots := {}
	var read_root := func(uri: String) -> String: return String(roots.get(uri, ""))
	host._start_mobile(MockGrants.new(), read_root)
	var view: Variant = host.mobile.library
	view.store = Store.new(tmp.path_join("target-store.cfg"), tmp.path_join("target-legacy.cfg"))
	view.store.load_store()
	var mock := ProjectSettings.globalize_path("res://native/build/liburgal_mock_core.so")
	host.registry.register_engine("siglus", func() -> UrgalEngine:
		var engine := UrgalSiglusEngine.new()
		engine.core_library_override = mock
		return engine
	)
	for family: String in ["siglus", "reallive", "avg32"]:
		var dir := tmp.path_join(family)
		var grant := "content://synthetic/tree/root%3A" + family
		roots[grant] = dir
		if family == "siglus":
			_write_text(dir.path_join("Scene.pck"), "generated marker")
		else:
			_write_text(dir.path_join("Gameexe.ini"), "INI")
			if family == "reallive":
				var seen := FileAccess.open(dir.path_join("SEEN0000.TXT"), FileAccess.WRITE)
				seen.store_32(0x1d0)
				seen.close()
			else:
				_write_text(dir.path_join("SEEN0000.TXT"), "TPC32")
		var other := "avg32" if family == "siglus" else "siglus"
		for target: String in [family, other]:
			var patch_dir := dir.path_join("patches").path_join(target)
			_write_text(patch_dir.path_join("urgal_patch.toml"), "id = '%s'\nengine = '%s'\n[[file_overlays]]\npath = 'overlay'\n" % [target, target])
			_write_text(patch_dir.path_join("overlay/selected.txt"), target)
		view.store.upsert_game(grant, "Stored title", "siglus", -1, false, family + "_title")
		view._open_manage(grant)
		var panel: Variant = view._manage_panel
		var items: Array = panel._patch_items
		var preview_id := String(items[0].get("id", "")) if items.size() == 1 else ""
		_check(panel._sandbox != null and not DirAccess.dir_exists_absolute(panel._sandbox.get_game_dir()),
			"Opening %s management does not create or modify saves" % family)
		var launch := host.boot_game_dir(dir, grant)
		_check(launch.ok and host.active_patches.size() == 1
			and host.vfs.read_bytes("selected.txt").get_string_from_utf8() == family,
			"Native launcher mounts only the detected %s patch" % family)
		_check(preview_id == family and not panel._patch_notice.visible,
			"Manager and native launcher agree on %s rather than the shelf adapter ID" % family)
		if family == "reallive":
			_check(host.save_sandbox.write_bytes_atomic("owned.sav", "offline".to_utf8_buffer()) == OK,
				"Create a save only after the generated runtime booted")
		host.stop_game()
		view._manage_panel.cancel()

	var offline_grant := "content://synthetic/tree/root%3Areallive"
	var auxiliary_grant := "content://synthetic/tree/root%3Aexternal"
	roots.erase(offline_grant)
	var external_dir := tmp.path_join("still_readable_external")
	roots[auxiliary_grant] = external_dir
	_write_text(external_dir.path_join("urgal_patch.toml"), "id = 'not_verified'\nengine = 'siglus'\n")
	view.store.add_extra_patch_dir(offline_grant, auxiliary_grant)
	view._open_manage(offline_grant)
	var offline: Variant = view._manage_panel
	_check(offline._sandbox != null and offline._sandbox.read_bytes("owned.sav").get_string_from_utf8() == "offline"
		and not offline._export_btn.disabled, "Revoked game access still permits the original local save backup")
	_check(offline._patch_items.size() == 1 and not offline._patch_items[0].get("enabled", false)
		and offline._patch_items[0].extra_uri == auxiliary_grant and offline._patch_notice.visible,
		"Offline patch grants are removable and never presented as validated")
	view._manage_panel.cancel()

	# An Android URI can be reused by its owner for a different game.
	# Inspect the new game without migrating the old installation's saves or
	# overwriting the last *successfully launched* shelf identity on sight.
	roots[offline_grant] = tmp.path_join("avg32")
	view._open_manage(offline_grant)
	var replaced: Variant = view._manage_panel
	var old_id := UrgalSaveSandbox.installation_id("siglus", "reallive_title", offline_grant)
	var new_id := UrgalSaveSandbox.installation_id("siglus", "avg32_title", offline_grant)
	var old_save := host.save_root.path_join(old_id).path_join("owned.sav")
	var preview_save := String(replaced._sandbox.game_id)
	_check(preview_save == new_id and not replaced._sandbox.has_file("owned.sav") and replaced._export_btn.disabled
		and not DirAccess.dir_exists_absolute(host.save_root.path_join(new_id)),
		"Changed files at the same URI cannot present previous game saves as current")
	_check(replaced._resolved_title == "AVG32 Title" and view.store.get_game(offline_grant).game_id == "reallive_title",
		"Management identifies changed files without recording a successful launch")
	var new_launch := host.boot_game_dir(roots[offline_grant], offline_grant)
	_check(new_launch.ok and host.save_sandbox.game_id == preview_save and new_id != old_id
		and FileAccess.get_file_as_string(old_save) == "offline", "New launch uses the preview's namespace; old save bytes stay intact")
	host.stop_game()

	# A provider can map two saved grants to one read directory. Whitespace
	# falls back to the grant; the exact saved URI is used for removal.
	var alias_a := "content://synthetic/tree/patch%3Afirst"
	var alias_b := "content://synthetic/tree/patch%3Asecond"
	var aliases_dir := tmp.path_join("aliased_patch")
	_write_text(aliases_dir.path_join("urgal_patch.toml"), "id = 'aliased'\nengine = 'avg32'\n")
	roots[alias_a] = "  " + aliases_dir + "  "
	roots[alias_b] = aliases_dir
	view.store.add_extra_patch_dir(offline_grant, alias_a)
	view.store.add_extra_patch_dir(offline_grant, alias_b)
	var blank := "content://synthetic/tree/patch%3Aunmapped"
	roots[blank] = "  "
	view.store.add_extra_patch_dir(offline_grant, blank)
	view._open_manage(offline_grant)
	var missing: Array = replaced._patch_items.filter(func(it: Dictionary) -> bool: return it.get("extra_uri", "") == blank)
	_check(missing.size() == 1 and not missing[0].valid,
		"Whitespace-only read mappings leave the original saved grant removable")
	var aliased_items: Array = replaced._patch_items.filter(func(it: Dictionary) -> bool: return it.get("id") == "aliased")
	_check(aliased_items.size() == 1 and aliased_items[0].get("extra_uri") == alias_a,
		"Trimmed/equivalent read roots map generated patch to its first saved grant")
	var removed: bool = replaced.remove_external_patch_dir(alias_a)
	aliased_items = replaced._patch_items.filter(func(it: Dictionary) -> bool: return it.get("id") == "aliased")
	_check(removed and aliased_items.size() == 1 and aliased_items[0].get("extra_uri") == alias_b,
		"Removing one aliased grant keeps the second and its patch available")
	view._manage_panel.cancel()

	var unknown := tmp.path_join("unrecognised_new_content")
	_write_text(unknown.path_join("other.txt"), "not a game")
	roots[offline_grant] = unknown
	view._open_manage(offline_grant)
	_check(replaced._sandbox == null and replaced._export_btn.disabled and FileAccess.get_file_as_string(old_save) == "offline",
		"A readable but unrecognised replacement cannot present the previous game's saves as current")
	view._manage_panel.cancel()

	# A selected local Entis system directory resolves to its installation
	# parent. Its patch is visible but not supported; neither path may apply it.
	var entis_root := tmp.path_join("entis_target")
	var system := entis_root.path_join("system")
	var entis_grant := "content://synthetic/tree/root%3Aentis"
	roots[entis_grant] = system
	_write_text(system.path_join("yosuga.csx"), "generated marker")
	_write_text(entis_root.path_join("patches/entis/urgal_patch.toml"), "id = 'entis_only'\nengine = 'entis_gls'\n")
	view.store.upsert_game(entis_grant, "Stored Entis", "entis_gls", -1, false, "entis_gls_title")
	view._open_manage(entis_grant)
	var ep: Variant = view._manage_panel
	var er := host.boot_game_dir(system, entis_grant)
	_check(not er.ok and int(er.error) == ERR_UNAVAILABLE and host.active_engine == null,
		"Entis runtime refuses unsupported patch from the normalized installation")
	_check(ep._patch_items.size() == 1 and ep._patch_items[0].id == "entis_only" and ep._patch_notice.visible,
		"Entis manager finds the same normalized root and states that patch mounting is unavailable")
	host.free()
	await process_frame
	return true


func _test_native_picker_ownership(tmp: String) -> bool:
	var panel := PickerPanel.new()
	panel.save_root = tmp.path_join("picker_saves")
	panel.cover_cache_dir = tmp.path_join("picker_covers")
	panel.store = Store.new(tmp.path_join("picker.cfg"), "")
	var a := tmp.path_join("offline_copy_a")
	var b := tmp.path_join("offline_copy_b")
	root.add_child(panel)
	# Same engine and game; an archive is compatible with both, so metadata
	# validation alone cannot identify which installation opened the picker.
	for uri: String in [a, b]:
		panel.store.upsert_game(uri, "Generated", "engine", 1, false, "shared")
		panel.open_game(uri)
		_check(panel._sandbox.write_bytes_atomic("slot.sav", uri.get_file().to_utf8_buffer()) == OK,
			"Set a distinct save in each generated installation")
	var b_sandbox := panel._sandbox
	panel.open_game(a)
	var a_zip := tmp.path_join("picker-a.zip")
	_check(panel.export_saves_to_path(a_zip).ok, "Create a genuine compatible ZIP from A")
	var cover := tmp.path_join("picker.png")
	var art := Image.create(32, 48, false, Image.FORMAT_RGBA8)
	art.fill(Color.CORNFLOWER_BLUE)
	_check(art.save_png(cover) == OK, "Create the selected cover")
	var patch := tmp.path_join("picker-overlay")
	_write_text(patch.path_join("layer/x.txt"), "fixture")
	_write_text(patch.path_join("urgal_patch.toml"), "id = 'synthetic'\nengine = 'any'\n[[file_overlays]]\npath = 'layer'\nmount_point = ''\n")
	var wrong_zip := tmp.path_join("picker-stale.zip")
	for op: Array in [[panel._request_upload_cover_dialog, cover], [panel._request_add_patch_dialog, patch],
			[panel._request_export_dialog, wrong_zip], [panel._request_import_dialog, a_zip]]:
		panel.open_game(a)
		(op[0] as Callable).call()
		var from_a := panel.completed
		panel.open_game(b)
		from_a.call(true, PackedStringArray([op[1]]), 0)
	_check(String(panel.store.get_game(b).cover_path).is_empty(), "Stale chooser cannot set B's cover")
	_check(panel.store.get_patch_options(b).extra_dirs.is_empty(), "Stale chooser cannot attach A's patch to B")
	_check(not FileAccess.file_exists(wrong_zip), "Stale chooser cannot export B's saves to A's selected path")
	_check(b_sandbox.read_bytes("slot.sav").get_string_from_utf8() == b.get_file(),
		"Stale chooser cannot replace B's progress with A's otherwise-compatible archive")

	panel.open_game(a)
	panel._request_export_dialog()
	var old := panel.completed
	var opens := panel.modes.size()
	panel.open_game(b)
	panel._request_export_dialog()
	var live := panel.completed
	_check(panel.modes.size() == opens + 1 and panel.modes[-1] == DisplayServer.FILE_DIALOG_MODE_SAVE_FILE
		and panel.filenames[-1] == "shared-saves.zip", "A reopened page starts a fresh, correctly configured picker")
	old.call(false, PackedStringArray(), 0)
	panel.cancel()
	_check(panel.visible, "A late cancellation must not release the new native picker")
	var b_zip := tmp.path_join("picker-b.zip")
	live.call(true, PackedStringArray([b_zip]), 0)
	var reader := ZIPReader.new()
	var opened := reader.open(b_zip) == OK
	_check(opened and reader.read_file("slot.sav") == b.get_file().to_utf8_buffer(), "The new picker exports B only")
	if opened:
		reader.close()
	var duplicate := tmp.path_join("picker-duplicate.zip")
	live.call(true, PackedStringArray([duplicate]), 0)
	_check(not FileAccess.file_exists(duplicate), "A native completion is consumed only once")

	panel.registry = UrgalEngineRegistry.new()
	panel.registry.register_engine("siglus", func() -> UrgalEngine: return UrgalSiglusEngine.new())
	_write_text(b.path_join("Gameexe.ini"), "INI")
	var header := FileAccess.open(b.path_join("SEEN0000.TXT"), FileAccess.WRITE)
	header.store_32(0x1d0)
	header.close()
	panel.open_game(b)
	_check(panel._resolved_game_id == "reallive_title", "Picker opens on the detected generated RealLive installation")
	panel._request_upload_cover_dialog()
	var before_change := panel.completed
	_write_text(b.path_join("SEEN0000.TXT"), "TPC32")
	before_change.call(true, PackedStringArray([cover]), 0)
	_check(String(panel.store.get_game(b).cover_path).is_empty(), "Replacing the game behind one URI revokes its pending write")
	panel._request_upload_cover_dialog()
	panel.completed.call(true, PackedStringArray([cover]), 0)
	_check(FileAccess.file_exists(String(panel.store.get_game(b).cover_path)), "A fresh upload still applies the chosen cover")
	panel._request_add_patch_dialog()
	panel.completed.call(true, PackedStringArray([patch]), 0)
	_check(panel.store.get_patch_options(b).extra_dirs.has(patch), "A fresh directory choice still attaches the patch")
	panel.open_game(a)
	panel._sandbox.write_bytes_atomic("slot.sav", "changed".to_utf8_buffer())
	panel._request_import_dialog()
	panel.completed.call(true, PackedStringArray([a_zip]), 0)
	_check(panel._sandbox.read_bytes("slot.sav") == a.get_file().to_utf8_buffer(), "An accepted import still restores A")
	panel.next_error = ERR_UNAVAILABLE
	panel._request_upload_cover_dialog()
	panel.cancel()
	_check(not panel.visible, "A failed native open releases Back")
	panel.queue_free()
	await process_frame
	return true


func _run() -> void:
	var temp := DirAccess.create_temp("urgal-mobile-phase2")
	var tmp := temp.get_current_dir()
	# Godot can resume a caller after a script error in a dependency. Merely
	# checking failures would pass an aborted test as long as it never reached
	# its failing assertion. Require each test to reach its successful return.
	for suite: Callable in [_test_save_archive_roundtrip_limits_and_rollback, _test_self_backup_inventory,
			_test_duplicate_archive_entries, _test_patch_layers_auxiliary_grants_and_rollback, _test_order_ignores_foreign_patch_ids,
			_test_mobile_manage_panel_end_to_end, _test_manager_matches_runtime_patch_target, _test_native_picker_ownership]:
		var finished: Variant = await suite.call(tmp)
		if finished != true:
			_check(false, "%s did not finish" % suite.get_method())
	print("Phase 2 mobile checks: ", checks, "; failures=", failures)
	quit(1 if failures else 0)
