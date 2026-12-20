class_name UrgalSaveArchive
extends RefCounted

## Portable ZIP backup and restore for UrgalSaveSandbox installations.
## Uses Godot's built-in ZIPPacker/ZIPReader and stages through a local temp
## file so Android SAF content:// document URIs work without extra permissions.

const MANIFEST_NAME := "urgal_save_backup.json"
const SCHEMA_VERSION := 1
const MAX_FILES := 512
const MAX_TOTAL_BYTES := 64 * 1024 * 1024 # 64 MiB uncompressed safety cap


static func summarize_sandbox(sandbox: UrgalSaveSandbox) -> Dictionary:
	if sandbox == null:
		return {"file_count": 0, "total_bytes": 0, "files": PackedStringArray()}
	var root := sandbox.get_game_dir()
	var files := _collect_relative_files(root)
	var total := 0
	for rel: String in files:
		var full := root.path_join(rel)
		var size := FileAccess.get_size(full)
		if size > 0:
			total += size
	return {"file_count": files.size(), "total_bytes": total, "files": files}


static func export_sandbox(
	sandbox: UrgalSaveSandbox,
	dest_zip_path: String,
	metadata: Dictionary = {}
) -> Dictionary:
	if sandbox == null or dest_zip_path.is_empty():
		return _fail("无效的存档目录或导出路径。")
	var summary := summarize_sandbox(sandbox)
	var files: PackedStringArray = summary["files"]
	if files.is_empty():
		return _fail("当前游戏还没有可导出的本机存档。")

	var root := sandbox.get_game_dir()
	var temp_zip := _temp_path("export")
	var packer := ZIPPacker.new()
	var err := packer.open(temp_zip)
	if err != OK:
		return _fail("无法创建临时存档压缩包（%s）。" % error_string(err))

	var manifest := {
		"schema_version": SCHEMA_VERSION,
		"engine_id": String(metadata.get("engine_id", "")),
		"game_id": String(metadata.get("game_id", "")),
		"installation_id": sandbox.game_id,
		"title": String(metadata.get("title", "")),
		"created_unix": int(Time.get_unix_time_from_system()),
		"files": Array(files),
	}
	var manifest_bytes := JSON.stringify(manifest, "\t").to_utf8_buffer()
	err = _pack_entry(packer, MANIFEST_NAME, manifest_bytes)
	if err != OK:
		packer.close()
		_remove_if_exists(temp_zip)
		return _fail("写入备份清单失败（%s）。" % error_string(err))

	var total_bytes := 0
	for rel: String in files:
		var raw := FileAccess.get_file_as_bytes(root.path_join(rel))
		if raw.is_empty() and FileAccess.get_open_error() != OK:
			packer.close()
			_remove_if_exists(temp_zip)
			return _fail("读取存档文件失败：%s" % rel)
		err = _pack_entry(packer, rel, raw)
		if err != OK:
			packer.close()
			_remove_if_exists(temp_zip)
			return _fail("压缩存档文件失败：%s" % rel)
		total_bytes += raw.size()

	err = packer.close()
	if err != OK:
		_remove_if_exists(temp_zip)
		return _fail("完成压缩包写入失败（%s）。" % error_string(err))

	var zip_bytes := FileAccess.get_file_as_bytes(temp_zip)
	_remove_if_exists(temp_zip)
	if zip_bytes.is_empty():
		return _fail("生成的存档备份为空。")

	var write_err := _write_destination_bytes(dest_zip_path, zip_bytes)
	if write_err != OK:
		return _fail("无法写入目标文件（%s），请检查存储空间或目录权限。" % error_string(write_err))

	return {
		"ok": true,
		"error": "",
		"file_count": files.size(),
		"total_bytes": total_bytes,
		"archive_bytes": zip_bytes.size(),
	}


static func import_to_sandbox(
	sandbox: UrgalSaveSandbox,
	src_zip_path: String,
	expected_meta: Dictionary = {}
) -> Dictionary:
	if sandbox == null or src_zip_path.is_empty():
		return _fail("无效的存档目录或备份文件路径。")

	var raw_zip := _read_source_bytes(src_zip_path)
	if raw_zip.is_empty():
		return _fail("无法读取所选备份文件，或文件为空。")

	var temp_zip := _temp_path("import")
	var tf := FileAccess.open(temp_zip, FileAccess.WRITE)
	if tf == null:
		return _fail("无法准备临时解压文件。")
	tf.store_buffer(raw_zip)
	tf.flush()
	var write_err := tf.get_error()
	tf.close()
	if write_err != OK:
		_remove_if_exists(temp_zip)
		return _fail("写入临时解压文件失败。")

	var reader := ZIPReader.new()
	var open_err := reader.open(temp_zip)
	if open_err != OK:
		_remove_if_exists(temp_zip)
		return _fail("所选文件不是有效的 ZIP 存档备份。")

	var entries := reader.get_files()
	if entries.is_empty():
		reader.close()
		_remove_if_exists(temp_zip)
		return _fail("备份压缩包内没有任何文件。")

	# Validate manifest first if present so mismatched games are rejected before any writes.
	var manifest_info := {}
	if reader.file_exists(MANIFEST_NAME):
		var parsed: Variant = JSON.parse_string(reader.read_file(MANIFEST_NAME).get_string_from_utf8())
		if not (parsed is Dictionary):
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("备份清单格式损坏，已取消导入。")
		manifest_info = parsed
		var ver := int(manifest_info.get("schema_version", 0))
		if ver != SCHEMA_VERSION:
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("不支持的存档备份版本：%d。" % ver)
		var exp_engine := String(expected_meta.get("engine_id", ""))
		var got_engine := String(manifest_info.get("engine_id", ""))
		if not exp_engine.is_empty() and not got_engine.is_empty() and exp_engine != got_engine:
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("该备份属于其他引擎（%s），无法导入当前游戏。" % got_engine)
		var exp_game := String(expected_meta.get("game_id", ""))
		var got_game := String(manifest_info.get("game_id", ""))
		if not exp_game.is_empty() and not got_game.is_empty() and exp_game != got_game:
			var got_title := String(manifest_info.get("title", got_game))
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("该备份属于《%s》，与当前游戏不匹配，已取消导入。" % got_title)

	# Extract and validate all payload entries into memory before touching sandbox.
	var payloads: Dictionary = {} # rel_path -> PackedByteArray
	var total_bytes := 0
	for raw_name: String in entries:
		if raw_name == MANIFEST_NAME or raw_name.ends_with("/"):
			continue
		var norm := raw_name.replace("\\", "/")
		if not UrgalResourcePath.is_safe_relative(norm):
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("备份包含不安全的文件路径：%s" % raw_name)
		if payloads.size() >= MAX_FILES:
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("备份文件数量超过安全上限（%d）。" % MAX_FILES)
		var data := reader.read_file(raw_name)
		total_bytes += data.size()
		if total_bytes > MAX_TOTAL_BYTES:
			reader.close()
			_remove_if_exists(temp_zip)
			return _fail("备份解压后体积超过安全上限（64 MB）。")
		payloads[norm] = data

	reader.close()
	_remove_if_exists(temp_zip)

	if payloads.is_empty():
		return _fail("备份压缩包内没有可恢复的存档文件。")

	# Snapshot existing files for rollback if any write fails mid-import.
	var target_root := sandbox.get_game_dir()
	var mk_err := DirAccess.make_dir_recursive_absolute(target_root)
	if mk_err != OK:
		return _fail("无法创建本机存档目录（%s）。" % error_string(mk_err))

	var backup_existing: Dictionary = {} # rel_path -> PackedByteArray
	var written_paths: Array[String] = []
	for rel: String in payloads.keys():
		var full := target_root.path_join(rel)
		if FileAccess.file_exists(full):
			backup_existing[rel] = FileAccess.get_file_as_bytes(full)

	for rel: String in payloads.keys():
		var err := _write_sandbox_entry(sandbox, rel, payloads[rel])
		if err != OK:
			_rollback_sandbox(sandbox, written_paths, backup_existing)
			return _fail("写入存档文件失败（%s），已自动回滚原有存档。" % rel)
		written_paths.append(rel)

	return {
		"ok": true,
		"error": "",
		"file_count": payloads.size(),
		"total_bytes": total_bytes,
		"manifest": manifest_info,
	}


static func _write_sandbox_entry(sandbox: UrgalSaveSandbox, rel_path: String, data: PackedByteArray) -> Error:
	if not rel_path.contains("/"):
		return sandbox.write_bytes_atomic(rel_path, data)
	var full := sandbox.get_game_dir().path_join(rel_path)
	var parent := full.get_base_dir()
	var err := DirAccess.make_dir_recursive_absolute(parent)
	if err != OK:
		return err
	var tmp := full + ".urgal-restore.tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error() if FileAccess.get_open_error() != OK else ERR_CANT_OPEN
	var stored := f.store_buffer(data)
	f.flush()
	err = f.get_error()
	f.close()
	if err == OK and (not stored or FileAccess.get_size(tmp) != data.size()):
		err = ERR_FILE_CANT_WRITE
	if err == OK:
		err = UrgalSaveSandbox.replace_prepared_file(tmp, full)
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	return err


static func _rollback_sandbox(
	sandbox: UrgalSaveSandbox,
	written_paths: Array[String],
	backup_existing: Dictionary
) -> void:
	var target_root := sandbox.get_game_dir()
	for rel: String in written_paths:
		if backup_existing.has(rel):
			_write_sandbox_entry(sandbox, rel, backup_existing[rel])
		else:
			var full := target_root.path_join(rel)
			if FileAccess.file_exists(full):
				DirAccess.remove_absolute(full)


static func _collect_relative_files(root: String, prefix := "") -> PackedStringArray:
	var out := PackedStringArray()
	var dir_path := root if prefix.is_empty() else root.path_join(prefix)
	var d := DirAccess.open(dir_path)
	if d == null:
		return out
	d.list_dir_begin()
	while true:
		var fn := d.get_next()
		if fn.is_empty():
			break
		if fn == "." or fn == ".." or fn.begins_with(".urgal-save-") or d.is_link(fn):
			continue
		var rel := fn if prefix.is_empty() else prefix + "/" + fn
		if d.current_is_dir():
			out.append_array(_collect_relative_files(root, rel))
		elif not fn.ends_with(".tmp"):
			out.append(rel)
	d.list_dir_end()
	out.sort()
	return out


static func _pack_entry(packer: ZIPPacker, rel_path: String, data: PackedByteArray) -> Error:
	var err := packer.start_file(rel_path)
	if err != OK:
		return err
	err = packer.write_file(data)
	if err != OK:
		packer.close_file()
		return err
	return packer.close_file()


static func _write_destination_bytes(dest_path: String, data: PackedByteArray) -> Error:
	if UrgalResourcePath.is_saf(dest_path):
		var f := FileAccess.open(dest_path, FileAccess.WRITE)
		if f == null:
			return FileAccess.get_open_error() if FileAccess.get_open_error() != OK else ERR_CANT_OPEN
		var ok := f.store_buffer(data)
		f.flush()
		var err := f.get_error()
		f.close()
		return err if ok else ERR_FILE_CANT_WRITE
	var parent := dest_path.get_base_dir()
	if not parent.is_empty() and not DirAccess.dir_exists_absolute(parent):
		var mk := DirAccess.make_dir_recursive_absolute(parent)
		if mk != OK:
			return mk
	var tmp := dest_path + ".new"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error() if FileAccess.get_open_error() != OK else ERR_CANT_OPEN
	var ok := f.store_buffer(data)
	f.flush()
	var err := f.get_error()
	f.close()
	if err != OK or not ok or FileAccess.get_size(tmp) != data.size():
		_remove_if_exists(tmp)
		return err if err != OK else ERR_FILE_CANT_WRITE
	var ren := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(dest_path))
	if ren != OK:
		_remove_if_exists(tmp)
	return ren


static func _read_source_bytes(src_path: String) -> PackedByteArray:
	var f := FileAccess.open(src_path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var length := f.get_length()
	if length <= 0 or length > MAX_TOTAL_BYTES:
		f.close()
		return PackedByteArray()
	var bytes := f.get_buffer(length)
	f.close()
	return bytes if bytes.size() == length else PackedByteArray()


static func _temp_path(tag: String) -> String:
	return "user://.urgal-archive-%s-%d-%d.zip" % [tag, OS.get_process_id(), Time.get_ticks_usec()]


static func _remove_if_exists(p: String) -> void:
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}
