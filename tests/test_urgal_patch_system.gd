extends SceneTree

## Asset-free end-to-end verification for Urgal's pure-data patch system (Issue #117 Part A).
## Covers:
## 1. Synthetic JP -> zh-Hans SR01 runtime replacement (dialogue 0x40 + 4-choice 0x78)
##    preserving branching, voice ID, save compatibility, and SRAuthoredRead-v1 keys
## 2. Disable restores original JP and never mutates original game directory
## 3. Version/fingerprint mismatch, corrupt archive, SHA-256 tamper, path traversal,
##    executable file rejection, and duplicate ID/path conflict rejection
## 4. Failed import never disrupts active working patch or original game
## 5. Restart persistence, one-step rollback, and simulated Android SAF permission revocation
## 6. Read-only VFS asset override and clean unmount on disable
## 7. Simplified Chinese glyph coverage, line wrapping, and narrow-rect clipping check

class SafStore extends UrgalPatchStore:
	var fingerprints: Dictionary = {}
	var opened := PackedStringArray()

	func _read_fingerprint(uri: String) -> String:
		opened.append(uri)
		return String(fingerprints.get(uri, ""))

	func _verify_target(pkg: UrgalPatchPackage, game_dir: String, engine_id: String, game_id: String) -> Dictionary:
		return pkg.verify_target(game_dir, engine_id, game_id, _read_fingerprint)


var _failures: int = 0
var _tmp_root: String = ""


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		push_error("FAIL: " + msg)
		print("FAIL: " + msg)
		_failures += 1
	else:
		print("PASS: " + msg)


func _push_imm(buf: PackedByteArray, val: int) -> void:
	var p := buf.size()
	buf.resize(p + 6)
	buf.encode_u16(p, 0x01)
	buf.encode_s32(p + 2, val)


func _emit_op(buf: PackedByteArray, op: int) -> void:
	var p := buf.size()
	buf.resize(p + 2)
	buf.encode_u16(p, op)


func _build_synthetic_sr01(script_id: int, strings_utf8_or_sjis: Array[PackedByteArray], code_bytes: PackedByteArray) -> PackedByteArray:
	var fname := "main".to_ascii_buffer()
	fname.append(0)
	var func_total := 12 + fname.size() + code_bytes.size()
	var code_sec := PackedByteArray()
	code_sec.resize(12)
	code_sec.encode_u32(0, func_total)
	code_sec.encode_u16(4, fname.size())
	code_sec.encode_u32(8, code_bytes.size())
	code_sec.append_array(fname)
	code_sec.append_array(code_bytes)

	var str_sec := PackedByteArray()
	for raw_s in strings_utf8_or_sjis:
		var entry := PackedByteArray()
		entry.resize(2)
		entry.encode_u16(0, raw_s.size() + 3)
		entry.append_array(raw_s)
		entry.append(0)
		str_sec.append_array(entry)

	var hdr := PackedByteArray()
	hdr.resize(52)
	hdr.fill(0)
	var magic := "SR01".to_ascii_buffer()
	for i in 4:
		hdr[i] = magic[i]
	hdr.encode_u32(8, script_id)
	hdr.encode_u32(28, 52)
	hdr.encode_u32(32, code_sec.size())
	hdr.encode_u32(36, 1)
	hdr.encode_u32(40, 52 + code_sec.size())
	hdr.encode_u32(44, str_sec.size())
	hdr.encode_u32(48, strings_utf8_or_sjis.size())
	hdr.append_array(code_sec)
	hdr.append_array(str_sec)
	return hdr


func _write_zip(zip_path: String, entries: Dictionary) -> void:
	var zp := ZIPPacker.new()
	assert(zp.open(zip_path) == OK, "Failed to open ZIPPacker: " + zip_path)
	for rel in entries.keys():
		assert(zp.start_file(String(rel)) == OK)
		var val: Variant = entries[rel]
		if val is PackedByteArray:
			zp.write_file(val)
		else:
			zp.write_file(String(val).to_utf8_buffer())
		zp.close_file()
	zp.close()


func _make_valid_patch_zip(zip_path: String, game_dir: String, patch_id: String, version: String,
		script_sha: String, dialogue_zh: String, choice0_zh: String, choice1_zh: String,
		extra_asset: PackedByteArray = PackedByteArray(), layout: String = "", assets_only := false) -> void:
	var text_obj := {
		"schema": "urgal-text-v1",
		"scripts": {
			"scr0001": {
				"script_sha256": script_sha,
				"strings": {
					"1": dialogue_zh,
					"2": choice0_zh,
					"3": choice1_zh,
				}
			}
		}
	}
	var text_bytes := JSON.stringify(text_obj, "\t").to_utf8_buffer()
	var text_sha := UrgalPatchPackage.sha256_bytes(text_bytes)
	var entries := {
		"text/scripts.json": text_bytes,
	}
	var asset_overrides: Array = []
	if not extra_asset.is_empty():
		entries["assets/menu_title.bin"] = extra_asset
		asset_overrides.append({
			"virtual_path": "SR/MenuTitle",
			"patch_path": "assets/menu_title.bin",
			"sha256": UrgalPatchPackage.sha256_bytes(extra_asset),
		})
	var manifest := {
		"format_version": 1,
		"patch_id": patch_id,
		"patch_version": version,
		"title": "合成简中样例 " + version,
		"engine_id": "kogado_hy",
		"game_id": "symphonic_rain",
		"locale": "zh-Hans",
		"target_fingerprints": {
			"SR.exe": UrgalPatchPackage.sha256_file(game_dir.path_join("SR.exe")),
			"Script.pak": UrgalPatchPackage.sha256_file(game_dir.path_join("Script.pak")),
		},
		"text_tables": [
			{"path": "text/scripts.json", "sha256": text_sha},
		],
		"asset_overrides": asset_overrides,
	}
	if assets_only:
		manifest.text_tables = []
		entries.erase("text/scripts.json")
	if not layout.is_empty():
		manifest.text_layout = layout
	entries["manifest.json"] = JSON.stringify(manifest, "\t").to_utf8_buffer()
	_write_zip(zip_path, entries)


func _initialize() -> void:
	print("=== Urgal Generic Patch System Test (Issue #117 Part A) ===")
	_tmp_root = OS.get_user_data_dir().path_join("patch_test_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var game_dir := _tmp_root.path_join("game")
	var store_dir := _tmp_root.path_join("store")
	var save_dir := _tmp_root.path_join("saves")
	var src_dir := _tmp_root.path_join("downloads")
	for d in [game_dir, store_dir, save_dir, src_dir]:
		DirAccess.make_dir_recursive_absolute(d)

	# Create read-only synthetic game files for fingerprint verification
	var orig_exe_bytes := "MZ_SYNTHETIC_SR_EXE_V1".to_ascii_buffer()
	var orig_pak_bytes := "HyPack_SYNTHETIC_SCRIPT_PAK_V1".to_ascii_buffer()
	var f1 := FileAccess.open(game_dir.path_join("SR.exe"), FileAccess.WRITE)
	f1.store_buffer(orig_exe_bytes)
	f1.close()
	var f2 := FileAccess.open(game_dir.path_join("Script.pak"), FileAccess.WRITE)
	f2.store_buffer(orig_pak_bytes)
	f2.close()
	var exe_sha_before := UrgalPatchPackage.sha256_file(game_dir.path_join("SR.exe"))
	var pak_sha_before := UrgalPatchPackage.sha256_file(game_dir.path_join("Script.pak"))

	# Build synthetic SR01 script with JP CP932 strings:
	# s[0] = "" (unused), s[1] = "雨が降っています" (CP932), s[2] = "行く", s[3] = "待つ", s[4] = "", s[5] = "", s[6] = "scr0002" (GOTO_SCENE target, must NEVER be patched)
	var jp_line := PackedByteArray([0x89, 0x4A, 0x82, 0xAA, 0x8D, 0x7E, 0x82, 0xC1, 0x82, 0xC4, 0x82, 0xA2, 0x82, 0xDC, 0x82, 0xB7]) # 雨が降っています
	var jp_c0 := PackedByteArray([0x8D, 0x73, 0x82, 0xAD]) # 行く
	var jp_c1 := PackedByteArray([0x91, 0xD2, 0x82, 0xC2]) # 待つ
	var empty_b := PackedByteArray()
	var scene_b := "scr0002".to_ascii_buffer()
	var code := PackedByteArray()
	# Voice 0x55 (push voice_id=101, 0x55) -> Dialogue 0x40 (sidx=1) -> WaitClick 0x49 -> 4-choice 0x78 (c0=2, c1=3, c2=4, c3=5) -> Halt 0x00
	_push_imm(code, 101)
	_emit_op(code, 0x55)
	_push_imm(code, 1)
	_emit_op(code, 0x40)
	_emit_op(code, 0x49)
	_push_imm(code, 2)
	_push_imm(code, 3)
	_push_imm(code, 4)
	_push_imm(code, 5)
	_emit_op(code, 0x78)
	_emit_op(code, 0x00)
	var script_raw := _build_synthetic_sr01(1, [jp_line, jp_c0, jp_c1, empty_b, empty_b, scene_b], code)
	var script_sha := UrgalPatchPackage.sha256_bytes(script_raw)

	# 1. Run unpatched baseline
	var saves := UrgalSaveSandbox.new()
	saves.configure("symphonic_rain", save_dir)
	var sys_data := HySystemData.new()
	sys_data.authored_reads.load_from(saves)

	var vm_orig := SR01ScriptVM.new()
	vm_orig.system_data = sys_data
	vm_orig.current_script_file = "scr0001"
	_assert(vm_orig.load_script(script_raw), "Synthetic SR01 script loaded")
	var orig_cap := {"dialogue": "", "choices": PackedStringArray()}
	vm_orig.dialogue_emitted.connect(func(_sp: String, txt: String) -> void: orig_cap["dialogue"] = txt)
	vm_orig.choice_presented.connect(func(ch: PackedStringArray) -> void: orig_cap["choices"] = ch)
	vm_orig.run_steps(50, false, false, true)
	var orig_voice := vm_orig.pending_voice_id
	var orig_read_key := sys_data.authored_reads.key_for(vm_orig.authored_image_sha, vm_orig.script_id, 1)
	vm_orig.complete_authored_text()
	vm_orig.revealing_text = false
	vm_orig.run_steps(50, false, false, true)
	vm_orig.resume_click()
	vm_orig.run_steps(50, false, false, true)
	var orig_emitted: String = orig_cap["dialogue"]
	var orig_choices: PackedStringArray = orig_cap["choices"]
	_assert(orig_emitted == "雨が降っています", "Unpatched dialogue is original JP: " + orig_emitted)
	_assert(orig_choices.size() == 4 and orig_choices[0] == "行く" and orig_choices[1] == "待つ", "Unpatched choices are original JP")
	_assert(sys_data.authored_reads.has_key(orig_read_key), "Original read key recorded in SRAuthoredRead-v1")

	# 2. Import valid zh-Hans patch v1.0.0 via UrgalPatchStore
	var patch_v1 := src_dir.path_join("sr_zh_v1.urgalpatch")
	var asset_v1 := "PATCHED_MENU_BITMAP_V1".to_ascii_buffer()
	_make_valid_patch_zip(patch_v1, game_dir, "sr-zh-sample", "1.0.0", script_sha,
		"外面正在下着雨。", "出发", "等待", asset_v1)

	var store := UrgalPatchStore.new(store_dir)
	var imp1 := store.import_and_enable_file(patch_v1, game_dir, "kogado_hy", "symphonic_rain")
	_assert(bool(imp1.get("ok", false)), "Valid zh-Hans patch v1.0.0 imported & enabled: " + String(imp1.get("message", "")))

	# Simulate Android SAF permission revocation: delete the original downloaded file!
	DirAccess.remove_absolute(patch_v1)
	_assert(not FileAccess.file_exists(patch_v1), "Simulated Android SAF source removed after import")

	# Simulate app restart with a fresh UrgalPatchStore instance
	var store_restarted := UrgalPatchStore.new(store_dir)
	var loaded := store_restarted.load_active_package("kogado_hy", "symphonic_rain", game_dir)
	_assert(bool(loaded.get("ok", false)) and bool(loaded.get("enabled", false)), "Patch persists across restart & SAF source removal")
	var pkg_v1: UrgalPatchPackage = loaded.package
	_assert(pkg_v1.text_layout.is_empty(), "zh-Hans locale never implicitly selects Unicode cells")
	_check_novel_layout(src_dir, game_dir, sys_data)

	# 3. Run VM with patch enabled: verify zh-Hans text, unchanged voice/branch/read-key, and VFS override
	var vm_patched := SR01ScriptVM.new()
	vm_patched.system_data = sys_data
	vm_patched.current_script_file = "scr0001"
	vm_patched.active_patch = pkg_v1
	_assert(vm_patched.load_script(script_raw), "Patched VM loaded original script bytes")
	var p_cap := {"dialogue": "", "choices": PackedStringArray()}
	vm_patched.dialogue_emitted.connect(func(_sp: String, txt: String) -> void: p_cap["dialogue"] = txt)
	vm_patched.choice_presented.connect(func(ch: PackedStringArray) -> void: p_cap["choices"] = ch)
	vm_patched.run_steps(50, false, false, true)
	var patched_emitted: String = p_cap["dialogue"]
	_assert(patched_emitted == "外面正在下着雨。", "Patched dialogue renders zh-Hans: " + patched_emitted)
	_assert(vm_patched.pending_voice_id == orig_voice, "Voice ID unchanged under patch")
	_assert(vm_patched.authored_text_was_read, "Existing SRAuthoredRead-v1 read key still matches under patch")
	_assert(sys_data.authored_reads.key_for(vm_patched.authored_image_sha, vm_patched.script_id, 1) == orig_read_key,
		"Read key is bit-identical under patch")
	vm_patched.complete_authored_text()
	vm_patched.revealing_text = false
	vm_patched.run_steps(50, false, false, true)
	vm_patched.resume_click()
	vm_patched.run_steps(50, false, false, true)
	var patched_choices: PackedStringArray = p_cap["choices"]
	_assert(patched_choices.size() == 4 and patched_choices[0] == "出发" and patched_choices[1] == "等待", "Patched 4-choice SelWin renders zh-Hans")
	_assert(vm_patched._get_str(6) == "scr0002", "Internal script/scene string table remains untouched")
	vm_patched.submit_choice(1)
	_assert(not vm_patched.stack.is_empty() and vm_patched.stack[-1] == 1 and not vm_patched.waiting_choice, "Choice branch index preserved under patch")

	# VFS overlay & clean unmount test
	var vfs := UrgalVFS.new()
	vfs.mount_directory("", game_dir, 0)
	var prov := pkg_v1.create_vfs_provider()
	vfs.mount_provider("", prov, 100)
	_assert(vfs.exists("SR/MenuTitle") and vfs.read_bytes("SR/MenuTitle") == asset_v1, "Read-only VFS asset override active")
	vfs.unmount_provider(prov)
	_assert(not vfs.exists("SR/MenuTitle"), "VFS asset override cleanly unmounted on disable")

	# 4. Negative security & integrity cases — none may break active patch v1.0.0!
	# 4a. Wrong game version (fingerprint mismatch)
	var wrong_ver := src_dir.path_join("wrong_ver.urgalpatch")
	var bad_manifest := {
		"format_version": 1, "patch_id": "bad-ver", "patch_version": "0.1",
		"engine_id": "kogado_hy", "game_id": "symphonic_rain",
		"target_fingerprints": {"SR.exe": "0".repeat(64)},
		"text_tables": [], "asset_overrides": [],
	}
	for invalid in ["auto", "", null, 1, {}]:
		var unsupported := bad_manifest.duplicate()
		unsupported.text_layout = invalid
		_write_zip(wrong_ver, {"manifest.json": JSON.stringify(unsupported)})
		var denied := UrgalPatchPackage.load_from_path(wrong_ver)
		_assert(not denied.ok and denied.error_code == "INVALID_MANIFEST" and denied.error_message.contains("text_layout"),
			"Unknown or malformed layout rejected: %s" % str(invalid))
	_write_zip(wrong_ver, {"manifest.json": JSON.stringify(bad_manifest)})
	var r_ver := store_restarted.import_and_enable_file(wrong_ver, game_dir, "kogado_hy", "symphonic_rain")
	_assert(not bool(r_ver.ok) and r_ver.error_code == "VERSION_MISMATCH", "Version mismatch rejected: " + r_ver.error_code)

	# 4b. Corrupt archive
	var corrupt_p := src_dir.path_join("corrupt.urgalpatch")
	var fc := FileAccess.open(corrupt_p, FileAccess.WRITE)
	fc.store_buffer("NOT_A_ZIP_FILE".to_ascii_buffer())
	fc.close()
	var r_corrupt := store_restarted.import_and_enable_file(corrupt_p, game_dir, "kogado_hy", "symphonic_rain")
	_assert(not bool(r_corrupt.ok) and r_corrupt.error_code == "CORRUPT_ARCHIVE", "Corrupt archive rejected: " + r_corrupt.error_code)

	# 4c. Path traversal inside ZIP
	var trav_p := src_dir.path_join("traversal.urgalpatch")
	_write_zip(trav_p, {"manifest.json": JSON.stringify(bad_manifest), "../evil.txt": "nope"})
	var r_trav := store_restarted.import_and_enable_file(trav_p, game_dir, "kogado_hy", "symphonic_rain")
	_assert(not bool(r_trav.ok) and r_trav.error_code == "PATH_TRAVERSAL", "Path traversal rejected: " + r_trav.error_code)

	# 4d. Executable / GDScript payload inside ZIP
	var exec_p := src_dir.path_join("exec.urgalpatch")
	_write_zip(exec_p, {"manifest.json": JSON.stringify(bad_manifest), "payload.gd": "extends Node"})
	var r_exec := store_restarted.import_and_enable_file(exec_p, game_dir, "kogado_hy", "symphonic_rain")
	_assert(not bool(r_exec.ok) and r_exec.error_code == "EXECUTABLE_REJECTED", "Executable/script rejected: " + r_exec.error_code)

	# 4e. Duplicate text key conflict across text tables
	var t_a := JSON.stringify({"schema": "urgal-text-v1", "scripts": {"scr0001": {"strings": {"1": "A"}}}}).to_utf8_buffer()
	var t_b := JSON.stringify({"schema": "urgal-text-v1", "scripts": {"scr0001": {"strings": {"1": "B"}}}}).to_utf8_buffer()
	var conflict_manifest := {
		"format_version": 1, "patch_id": "conflict-p", "patch_version": "0.1",
		"engine_id": "kogado_hy", "game_id": "symphonic_rain",
		"target_fingerprints": {"SR.exe": exe_sha_before},
		"text_tables": [
			{"path": "text/a.json", "sha256": UrgalPatchPackage.sha256_bytes(t_a)},
			{"path": "text/b.json", "sha256": UrgalPatchPackage.sha256_bytes(t_b)},
		],
		"asset_overrides": [],
	}
	var conf_p := src_dir.path_join("conflict.urgalpatch")
	_write_zip(conf_p, {"manifest.json": JSON.stringify(conflict_manifest), "text/a.json": t_a, "text/b.json": t_b})
	var r_conf := store_restarted.import_and_enable_file(conf_p, game_dir, "kogado_hy", "symphonic_rain")
	_assert(not bool(r_conf.ok) and r_conf.error_code == "CONFLICT", "Duplicate key conflict rejected: " + r_conf.error_code)

	# Verify active patch v1.0.0 is STILL intact after all 5 failed imports!
	var st_after_fail := store_restarted.get_status("kogado_hy", "symphonic_rain")
	_assert(bool(st_after_fail.enabled) and String(st_after_fail.active.patch_version) == "1.0.0",
		"Failed imports left previous working patch v1.0.0 intact")
	_assert(not String(st_after_fail.last_error).is_empty(), "Last failure reason recorded for UI display")

	# 5. Upgrade to v1.1.0, then rollback to v1.0.0, then disable to original
	var patch_v2 := src_dir.path_join("sr_zh_v2.urgalpatch")
	_make_valid_patch_zip(patch_v2, game_dir, "sr-zh-sample", "1.1.0", script_sha,
		"窗外的雨一直没有停。", "立刻出发", "原地等待")
	var imp2 := store_restarted.import_and_enable_file(patch_v2, game_dir, "kogado_hy", "symphonic_rain")
	_assert(bool(imp2.ok) and String(imp2.patch.patch_version) == "1.1.0", "Upgraded to patch v1.1.0")
	var rb := store_restarted.rollback("kogado_hy", "symphonic_rain", game_dir)
	_assert(bool(rb.ok) and String(rb.patch.patch_version) == "1.0.0", "Rolled back cleanly to patch v1.0.0")
	var dis := store_restarted.disable("kogado_hy", "symphonic_rain")
	_assert(bool(dis.ok) and not bool(store_restarted.get_status("kogado_hy", "symphonic_rain").enabled), "Disabled patch cleanly")

	_check_unmapped_saf_store(game_dir, patch_v2, script_sha, exe_sha_before, pak_sha_before)

	# Verify original game directory was NEVER modified
	_assert(UrgalPatchPackage.sha256_file(game_dir.path_join("SR.exe")) == exe_sha_before
		and UrgalPatchPackage.sha256_file(game_dir.path_join("Script.pak")) == pak_sha_before,
		"Original game directory files remain 100% unmodified")

	# 6. Simplified Chinese font rendering, wrapping, and narrow-rect clipping test
	var font := HyBitmapFont.new(20)
	var surf := UrgalSurface.new()
	surf.create(240, 80)
	var zh_sample := "克里斯。现在，外面还在下雨吗？就算琴声被雨声掩盖，也要继续弹奏。"
	var drawn_full := font.draw_text_wrapped(surf, zh_sample, Rect2i(8, 8, 224, 64), Color.WHITE, Color(0, 0, 0, 0.85), 23)
	_assert(drawn_full > 0, "Simplified Chinese text rendered chars: %d" % drawn_full)
	var narrow_surf := UrgalSurface.new()
	narrow_surf.create(120, 32)
	var drawn_narrow := font.draw_text_wrapped(narrow_surf, zh_sample, Rect2i(4, 4, 112, 24), Color.WHITE, Color(0, 0, 0, 0.85), 23)
	_assert(drawn_narrow > 0 and drawn_narrow < zh_sample.length(),
		"Narrow rect clips cleanly without crashing (drawn=%d/%d)" % [drawn_narrow, zh_sample.length()])

	# Cleanup temporary workspace
	_rm_rf(_tmp_root)

	if _failures > 0:
		printerr("FAILED: %d assertion(s) failed." % _failures)
		quit(1)
	else:
		print("=== ALL URGAL PATCH SYSTEM CHECKS PASSED ===")
		quit(0)


func _check_unmapped_saf_store(game_dir: String, v2: String, script_sha: String,
		exe_sha: String, pak_sha: String) -> void:
	const TREE := "content://example.documents/tree/primary%3AUrgal"
	const EXE_URI := TREE + "#SR.exe"
	const PAK_URI := TREE + "#Script.pak"
	const ENGINE := "kogado_hy"
	const GAME := "symphonic_rain"
	var local_store := _tmp_root.path_join("saf_store")
	var v1 := _tmp_root.path_join("saf_v1.urgalpatch")
	_make_valid_patch_zip(v1, game_dir, "saf-test", "1.0.0", script_sha, "测试一", "去", "等")
	var first := SafStore.new(local_store)
	first.fingerprints = {EXE_URI: exe_sha, PAK_URI: pak_sha}
	var imported := first.import_and_enable_file(v1, TREE, ENGINE, GAME)
	_assert(bool(imported.ok) and first.opened.has(EXE_URI) and first.opened.has(PAK_URI),
		"Raw SAF tree import opens both fingerprint documents, not a local directory")
	var restarted := SafStore.new(local_store)
	restarted.fingerprints = first.fingerprints.duplicate()
	var loaded := restarted.load_active_package(ENGINE, GAME, TREE)
	_assert(bool(loaded.enabled) and restarted.opened.size() == 2,
		"Fresh store rechecks raw SAF children when reopening the active patch")
	_assert(bool(restarted.import_and_enable_file(v2, TREE, ENGINE, GAME).ok),
		"Upgrade checks the same granted game tree")
	restarted.fingerprints.erase(PAK_URI)
	var revoked := restarted.load_active_package(ENGINE, GAME, TREE)
	var refused := restarted.rollback(ENGINE, GAME, TREE)
	var after := restarted.get_status(ENGINE, GAME)
	_assert(not bool(revoked.ok) and not bool(revoked.enabled) and not bool(refused.ok)
		and String(after.get("active", {}).get("patch_version", "")) == "1.1.0",
		"An unreadable fingerprint prevents activation and leaves the rollback state unchanged")
	restarted.fingerprints[PAK_URI] = "0".repeat(64)
	_assert(not bool(restarted.load_active_package(ENGINE, GAME, TREE).ok),
		"Accessible SAF documents still have to match the pinned digest")
	restarted.fingerprints[PAK_URI] = pak_sha
	restarted.opened.clear()
	var rollback := restarted.rollback(ENGINE, GAME, TREE)
	_assert(bool(rollback.ok) and String(rollback.get("patch", {}).get("patch_version", "")) == "1.0.0"
		and restarted.opened.size() == 2, "Granted raw SAF tree can validate and roll back")
	restarted.opened.clear()
	var malformed := restarted.load_active_package(ENGINE, GAME, TREE + "#SR.exe")
	_assert(not bool(malformed.ok) and String(malformed.error_code) == "GAME_DIR_MISSING"
		and restarted.opened.is_empty(), "A document child URI cannot act as a game tree")
	_assert(not bool(UrgalPatchStore.new(local_store).load_active_package(ENGINE, GAME, TREE).ok),
		"An inaccessible tree on a host without a SAF backend does not activate a patch")


func _rm_rf(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	d.list_dir_begin()
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		if item == "." or item == "..":
			continue
		var full := path.path_join(item)
		if d.current_is_dir():
			_rm_rf(full)
		else:
			DirAccess.remove_absolute(full)
	d.list_dir_end()
	DirAccess.remove_absolute(path)


func _check_novel_layout(src: String, game: String, system: HySystemData) -> void:
	const SubWin := preload("res://engines/kogado_hy/profiles/sr_subwin.gd")
	const LINE := "你边现还吗A7"
	var path := src.path_join("novel.urgalpatch")
	var code := PackedByteArray()
	for idx in [1, 4, 0, 1, -1, 4]:
		if idx <= 0:
			_emit_op(code, 0x41 if idx == 0 else 0x42)
		else:
			_push_imm(code, idx)
			_emit_op(code, 0x40)
	var src_line := PackedByteArray([65, 0x89, 0x4a, 55]) # A雨7
	var raw := _build_synthetic_sr01(1, [src_line, src_line, src_line, src_line], code)
	var sha := UrgalPatchPackage.sha256_bytes(raw)
	var p := KogadoHyMainPlayer.new()
	var vm := SR01ScriptVM.new()
	p.engine.vm = vm
	p._ensure_initialized()
	vm.system_data = system
	for mode in ["legacy", "mismatch", "assets", "unicode-cjk"]:
		_make_valid_patch_zip(path, game, "novel", "1", sha if mode != "mismatch" else "0".repeat(64),
			LINE, "甲", "乙", PackedByteArray([1]), "" if mode == "legacy" else "unicode-cjk", mode == "assets")
		vm.active_patch = UrgalPatchPackage.load_from_path(path)
		_assert(vm.active_patch.ok and vm.load_script(raw), "Novel fixture loads: " + mode)
		vm.novel_mode = true
		vm.run_steps(5, false, false, true)
		_assert(vm.pending_novel_text != null and vm.message_buffer.is_empty(), "Deferred Novel panel: " + mode)
		p._advance_script_pause(0.1, true)
		p._advance_script_pause(0.1, true)
		if mode != "unicode-cjk":
			_assert(vm.novel_unicode_mask.is_empty() and vm.message_buffer == (LINE if mode == "legacy" else "A雨7"),
				"Legacy, hash mismatch or asset-only does not enable Unicode: " + mode)
	_assert(vm.message_buffer == LINE and vm.novel_unicode_mask.count(1) == LINE.length(), "Matched span after panel release")
	var read_key := system.authored_reads.key_for(vm.authored_image_sha, vm.script_id, 1)
	_assert(not system.authored_reads.has_key(read_key), "Rendering does not complete an authored read")
	vm.complete_authored_text()
	_assert(system.authored_reads.has_key(read_key), "Translation completion marks the original operand")
	vm.revealing_text = false
	vm.run_steps(5, false, false, true)
	var before := p.build_avg_render_state()
	vm.revealing_text = false
	vm.run_steps(5, false, false, true)
	var layout := SubWin.novel_cell_layout(vm.message_buffer, 13, vm.novel_unicode_mask)
	_assert(layout.visible == LINE + "雨\n你边" and layout.cursor == Vector2i(7, 1),
		"Mixed original A雨7 stays native; newline and reveal preserve source offsets")
	_assert(before.novel_unicode_mask.size() == LINE.length(), "Earlier snapshot has no later span")
	# Synthetic atlas, production VM -> render state -> AVG painter -> pixel checks.
	var sr := p.surface_renderer
	sr.font = HyBitmapFont.new(20, [])
	for i in LINE.length():
		var glyph := Image.create(i + 2, 5, false, Image.FORMAT_RGBA8)
		glyph.fill(Color.WHITE)
		sr.font._glyph_cache[LINE.unicode_at(i)] = {"img": glyph, "off": Vector2i(0, -5), "adv": 9}
	sr._surface_cache["SR/MesWait"] = UrgalSurface.new(20, 140, Color.GREEN)
	p.avg_visible_chars = vm.message_buffer.length()
	vm.revealing_text = false
	vm.waiting_click = true
	sr.render_avg_frame(p.build_avg_render_state())
	var ui := sr._avg_panels()
	var row := ui.tree.rect("NovelText").position + Vector2i(0, 24)
	var img := p.framebuffer.surface.image
	for i in LINE.length():
		var pt := row + Vector2i(i * 20 + i + 1, 12)
		_assert(img.get_pixelv(pt).r8 == 255 and img.get_pixelv(pt + Vector2i.RIGHT).r8 != 255,
			"Distinct ink width at Unicode cell " + LINE[i])
	var wait := row + Vector2i(140, 0)
	_assert(ui.tree.rect("NovelWait").position == wait and img.get_pixelv(wait) == Color.GREEN, "Painted wait follows ink")
	vm.waiting_click = false
	vm._position_text(10, 1)
	_assert(vm.novel_unicode_mask.count(1) == LINE.length(), "0x47 replaces only current row provenance")
	vm.run_steps(5, false, false, true)
	_assert(vm.message_buffer == "A雨7" and vm.novel_unicode_mask.is_empty(), "0x42 clears provenance before unmatched text")
	p.free()
