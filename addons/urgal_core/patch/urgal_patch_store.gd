class_name UrgalPatchStore
extends RefCounted

## Manages persistent, sandboxed patch installation, activation, disable, and
## rollback per (engine_id, game_id). Copies validated patch bytes into private
## app storage so Android SAF permission revocation never breaks active patches,
## and failed imports never disturb the original game or last working patch.

const DEFAULT_ROOT := "user://urgal_patches"
const STATE_FILE := "state.json"

var store_root: String = DEFAULT_ROOT


func _init(p_root: String = DEFAULT_ROOT) -> void:
	store_root = p_root


func _verify_target(pkg: UrgalPatchPackage, game_dir: String, engine_id: String, game_id: String) -> Dictionary:
	return pkg.verify_target(game_dir, engine_id, game_id)


func _game_slot_dir(engine_id: String, game_id: String) -> String:
	var root_abs := ProjectSettings.globalize_path(store_root).simplify_path()
	return root_abs.path_join(engine_id).path_join(game_id)


func _state_path(engine_id: String, game_id: String) -> String:
	return _game_slot_dir(engine_id, game_id).path_join(STATE_FILE)


func _read_state(engine_id: String, game_id: String) -> Dictionary:
	var path := _state_path(engine_id, game_id)
	if not FileAccess.file_exists(path):
		return {
			"active": null,
			"previous": null,
			"last_error": "",
			"last_error_code": "",
		}
	var raw := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return {
			"active": null,
			"previous": null,
			"last_error": "补丁状态文件损坏，已忽略。",
			"last_error_code": "STATE_CORRUPT",
		}
	var d: Dictionary = parsed
	return {
		"active": d.get("active", null),
		"previous": d.get("previous", null),
		"last_error": String(d.get("last_error", "")),
		"last_error_code": String(d.get("last_error_code", "")),
	}


func _write_state(engine_id: String, game_id: String, state: Dictionary) -> bool:
	var dir := _game_slot_dir(engine_id, game_id)
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var target := dir.path_join(STATE_FILE)
	var payload := JSON.stringify(state, "\t").to_utf8_buffer()
	return _atomic_write_bytes(target, payload)


static func _atomic_write_bytes(target: String, data: PackedByteArray) -> bool:
	var tmp := "%s.%d.%d.new" % [target, OS.get_process_id(), Time.get_ticks_usec()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(data)
	f.flush()
	f.close()
	if not ok or FileAccess.get_file_as_bytes(tmp) != data:
		DirAccess.remove_absolute(tmp)
		return false
	if DirAccess.rename_absolute(tmp, target) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	return true


func get_status(engine_id: String, game_id: String) -> Dictionary:
	var state := _read_state(engine_id, game_id)
	var active: Variant = state.get("active", null)
	var prev: Variant = state.get("previous", null)
	return {
		"enabled": active is Dictionary,
		"active": active,
		"previous": prev,
		"can_rollback": prev is Dictionary,
		"last_error": String(state.get("last_error", "")),
		"last_error_code": String(state.get("last_error_code", "")),
	}


func import_and_enable_file(source_path: String, game_dir: String, expected_engine_id: String, expected_game_id: String) -> Dictionary:
	if source_path.is_empty() or not FileAccess.file_exists(source_path):
		return _record_failure(expected_engine_id, expected_game_id, "NOT_FOUND", "找不到补丁文件：%s" % source_path)
	var size := FileAccess.get_size(source_path)
	if size <= 0 or size > UrgalPatchPackage.MAX_TOTAL_BYTES:
		return _record_failure(expected_engine_id, expected_game_id, "CORRUPT_ARCHIVE", "补丁文件为空或超过体积限制。")
	var bytes := FileAccess.get_file_as_bytes(source_path)
	return import_and_enable_bytes(bytes, game_dir, expected_engine_id, expected_game_id)


func import_and_enable_bytes(bytes: PackedByteArray, game_dir: String, expected_engine_id: String, expected_game_id: String) -> Dictionary:
	var slot_dir := _game_slot_dir(expected_engine_id, expected_game_id)
	var pkg_dir := slot_dir.path_join("packages")
	if DirAccess.make_dir_recursive_absolute(pkg_dir) != OK:
		return _record_failure(expected_engine_id, expected_game_id, "IO_ERROR", "无法创建补丁存储目录。")

	var pkg := UrgalPatchPackage.load_from_bytes(bytes, pkg_dir)
	if not pkg.ok:
		return _record_failure(expected_engine_id, expected_game_id, pkg.error_code, pkg.error_message)

	var check := _verify_target(pkg, game_dir, expected_engine_id, expected_game_id)
	if not bool(check.get("ok", false)):
		return _record_failure(expected_engine_id, expected_game_id, String(check.error_code), String(check.message))

	var archive_sha := UrgalPatchPackage.sha256_bytes(bytes)
	var stored_name := "%s-%s-%s.urgalpatch" % [pkg.patch_id, pkg.patch_version.replace("/", "_"), archive_sha.left(12)]
	var stored_path := pkg_dir.path_join(stored_name)
	if not _atomic_write_bytes(stored_path, bytes):
		return _record_failure(expected_engine_id, expected_game_id, "IO_ERROR", "无法写入补丁到本地沙盒。")

	var state := _read_state(expected_engine_id, expected_game_id)
	var new_record := {
		"patch_id": pkg.patch_id,
		"patch_version": pkg.patch_version,
		"title": pkg.title,
		"locale": pkg.locale,
		"archive_path": stored_path,
		"archive_sha256": archive_sha,
		"text_entry_count": pkg.text_entry_count,
		"asset_entry_count": pkg.asset_entry_count,
	}
	var old_active: Variant = state.get("active", null)
	if old_active is Dictionary and String((old_active as Dictionary).get("archive_sha256", "")) != archive_sha:
		state["previous"] = old_active
	state["active"] = new_record
	state["last_error"] = ""
	state["last_error_code"] = ""
	if not _write_state(expected_engine_id, expected_game_id, state):
		return _record_failure(expected_engine_id, expected_game_id, "IO_ERROR", "无法保存补丁激活状态。")

	return {
		"ok": true,
		"error_code": "",
		"message": "",
		"patch": new_record,
		"package": pkg,
	}


func disable(engine_id: String, game_id: String) -> Dictionary:
	var state := _read_state(engine_id, game_id)
	var old_active: Variant = state.get("active", null)
	if old_active is Dictionary:
		state["previous"] = old_active
	state["active"] = null
	state["last_error"] = ""
	state["last_error_code"] = ""
	if not _write_state(engine_id, game_id, state):
		return {"ok": false, "error_code": "IO_ERROR", "message": "无法停用补丁。"}
	return {"ok": true, "error_code": "", "message": ""}


func rollback(engine_id: String, game_id: String, game_dir: String) -> Dictionary:
	var state := _read_state(engine_id, game_id)
	var prev: Variant = state.get("previous", null)
	if not (prev is Dictionary):
		# No previous patch -> revert cleanly to unpatched original
		return disable(engine_id, game_id)
	var prev_dict: Dictionary = prev
	var prev_path := String(prev_dict.get("archive_path", ""))
	if prev_path.is_empty() or not FileAccess.file_exists(prev_path):
		return _record_failure(engine_id, game_id, "ROLLBACK_MISSING", "上一个可用补丁文件已不存在。")
	var pkg := UrgalPatchPackage.load_from_path(prev_path)
	if not pkg.ok:
		return _record_failure(engine_id, game_id, pkg.error_code, pkg.error_message)
	var check := _verify_target(pkg, game_dir, engine_id, game_id)
	if not bool(check.get("ok", false)):
		return _record_failure(engine_id, game_id, String(check.error_code), String(check.message))
	var old_active: Variant = state.get("active", null)
	state["active"] = prev_dict
	state["previous"] = old_active if old_active is Dictionary else null
	state["last_error"] = ""
	state["last_error_code"] = ""
	if not _write_state(engine_id, game_id, state):
		return _record_failure(engine_id, game_id, "IO_ERROR", "无法写入回退状态。")
	return {"ok": true, "error_code": "", "message": "", "patch": prev_dict, "package": pkg}


func load_active_package(engine_id: String, game_id: String, game_dir: String) -> Dictionary:
	var state := _read_state(engine_id, game_id)
	var active: Variant = state.get("active", null)
	if not (active is Dictionary):
		return {"ok": true, "enabled": false, "package": null, "error_code": "", "message": ""}
	var rec: Dictionary = active
	var path := String(rec.get("archive_path", ""))
	var expected_sha := String(rec.get("archive_sha256", ""))
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"ok": false, "enabled": false, "package": null, "error_code": "MISSING_STORED_PATCH", "message": "已启用的补丁文件丢失，已回退到原版。"}
	if not expected_sha.is_empty() and UrgalPatchPackage.sha256_file(path) != expected_sha:
		return {"ok": false, "enabled": false, "package": null, "error_code": "HASH_MISMATCH", "message": "本地补丁校验失败，已回退到原版。"}
	var pkg := UrgalPatchPackage.load_from_path(path)
	if not pkg.ok:
		return {"ok": false, "enabled": false, "package": null, "error_code": pkg.error_code, "message": pkg.error_message}
	var check := _verify_target(pkg, game_dir, engine_id, game_id)
	if not bool(check.get("ok", false)):
		return {"ok": false, "enabled": false, "package": null, "error_code": String(check.error_code), "message": String(check.message)}
	return {"ok": true, "enabled": true, "package": pkg, "patch": rec, "error_code": "", "message": ""}


func _record_failure(engine_id: String, game_id: String, code: String, msg: String) -> Dictionary:
	var state := _read_state(engine_id, game_id)
	state["last_error_code"] = code
	state["last_error"] = msg
	_write_state(engine_id, game_id, state)
	return {"ok": false, "error_code": code, "message": msg}
