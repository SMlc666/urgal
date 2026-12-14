class_name UrgalPatchPackage
extends RefCounted

## Pure-data, versioned game patch package (format_version = 1).
## Supports display-layer text overrides (by stable script/string ID) and
## read-only VFS asset overrides. Never executes code or mutates game_dir.

const FORMAT_VERSION := 1
const UNICODE_CJK := "unicode-cjk"
const MAX_MANIFEST_BYTES := 2 * 1024 * 1024
const MAX_ENTRY_BYTES := 32 * 1024 * 1024
const MAX_TOTAL_BYTES := 128 * 1024 * 1024

const FORBIDDEN_EXTENSIONS := [
	".gd", ".gdc", ".gdextension", ".so", ".dll", ".dylib", ".exe",
	".sh", ".bash", ".py", ".bat", ".cmd", ".ps1", ".apk", ".pck",
	".tscn", ".scn", ".tres", ".res", ".jar", ".dex", ".wasm",
]

var ok: bool = false
var error_code: String = ""
var error_message: String = ""

var format_version: int = 0
var patch_id: String = ""
var patch_version: String = ""
var title: String = ""
var engine_id: String = ""
var game_id: String = ""
var locale: String = ""
var text_layout: String = "" # An omitted declaration preserves the engine-native layout.
var target_fingerprints: Dictionary = {} # rel_path -> sha256_hex

# Text lookup tables:
# _text_by_script_name[script_name_lower] = { "sha256": String, "strings": { int(sidx): String } }
# _text_by_script_id[int(script_id)] = { "sha256": String, "strings": { int(sidx): String } }
var _text_by_script_name: Dictionary = {}
var _text_by_script_id: Dictionary = {}
var _asset_bytes: Dictionary = {} # normalized virtual_path -> PackedByteArray
var _asset_hashes: Dictionary = {} # normalized virtual_path -> sha256_hex
var text_entry_count: int = 0
var asset_entry_count: int = 0


class PatchVfsProvider extends RefCounted:
	var _pkg: UrgalPatchPackage

	func _init(pkg: UrgalPatchPackage) -> void:
		_pkg = pkg

	func has_entry(rel_path: String) -> bool:
		return _pkg != null and _pkg.has_asset_override(rel_path)

	func read_entry(rel_path: String) -> PackedByteArray:
		return PackedByteArray() if _pkg == null else _pkg.read_asset_override(rel_path, -1)

	func read_entry_bounded(rel_path: String, limit: int) -> PackedByteArray:
		return PackedByteArray() if _pkg == null else _pkg.read_asset_override(rel_path, limit)

	func list_entries() -> PackedStringArray:
		return PackedStringArray() if _pkg == null else _pkg.list_asset_overrides()


static func load_from_path(path: String) -> UrgalPatchPackage:
	var pkg := UrgalPatchPackage.new()
	if path.is_empty():
		return pkg._fail("INVALID_PATH", "补丁路径为空。")
	if DirAccess.dir_exists_absolute(path):
		return pkg._load_directory(path)
	if not FileAccess.file_exists(path):
		return pkg._fail("NOT_FOUND", "找不到补丁文件：%s" % path)
	return pkg._load_zip_file(path)


static func load_from_bytes(bytes: PackedByteArray, temp_dir: String = "") -> UrgalPatchPackage:
	var pkg := UrgalPatchPackage.new()
	if bytes.is_empty() or bytes.size() > MAX_TOTAL_BYTES:
		return pkg._fail("CORRUPT_ARCHIVE", "补丁内容为空或超过体积限制。")
	var base := temp_dir if not temp_dir.is_empty() else OS.get_user_data_dir()
	var tmp := base.path_join(".urgal_patch_probe_%d_%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec()])
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return pkg._fail("IO_ERROR", "无法写入临时补丁校验文件。")
	f.store_buffer(bytes)
	f.close()
	var loaded := pkg._load_zip_file(tmp)
	DirAccess.remove_absolute(tmp)
	return loaded


static func sha256_bytes(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not data.is_empty():
		ctx.update(data)
	return ctx.finish().hex_encode()


static func sha256_file(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while not f.eof_reached():
		var chunk := f.get_buffer(65536)
		if chunk.is_empty():
			break
		ctx.update(chunk)
	f.close()
	return ctx.finish().hex_encode()


static func is_safe_rel_path(path: String) -> bool:
	if path.is_empty() or path.length() > 512:
		return false
	if path.find("\\") != -1 or path.find(":") != -1:
		return false
	if path.begins_with("/") or path.ends_with("/"):
		return false
	for seg in path.split("/"):
		if seg.is_empty() or seg == "." or seg == "..":
			return false
		for i in seg.length():
			if seg.unicode_at(i) < 0x20:
				return false
	return true


static func _has_forbidden_extension(path: String) -> bool:
	var lower := path.to_lower()
	for ext in FORBIDDEN_EXTENSIONS:
		if lower.ends_with(ext):
			return true
	return false


static func _is_valid_id(val: String) -> bool:
	if val.is_empty() or val.length() > 64:
		return false
	for i in val.length():
		var c := val.unicode_at(i)
		var is_alnum := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
		if not is_alnum and c != 45 and c != 95 and c != 46: # - _ .
			return false
	return true


static func _is_valid_sha256(val: String) -> bool:
	if val.length() != 64:
		return false
	var lower := val.to_lower()
	for i in 64:
		var c := lower.unicode_at(i)
		var ok_hex := (c >= 48 and c <= 57) or (c >= 97 and c <= 102)
		if not ok_hex:
			return false
	return true


func _fail(code: String, msg: String) -> UrgalPatchPackage:
	ok = false
	error_code = code
	error_message = msg
	return self


func _load_zip_file(zip_path: String) -> UrgalPatchPackage:
	var zr := ZIPReader.new()
	if zr.open(zip_path) != OK:
		return _fail("CORRUPT_ARCHIVE", "无法打开补丁压缩包，文件可能已损坏。")
	var files := zr.get_files()
	if files.is_empty():
		zr.close()
		return _fail("CORRUPT_ARCHIVE", "补丁压缩包为空。")
	var seen := {}
	for raw_name in files:
		var name := String(raw_name)
		if name.ends_with("/"):
			continue
		if not is_safe_rel_path(name):
			zr.close()
			return _fail("PATH_TRAVERSAL", "补丁内包含非法或越界路径：%s" % name)
		if _has_forbidden_extension(name):
			zr.close()
			return _fail("EXECUTABLE_REJECTED", "补丁禁止包含可执行或脚本文件：%s" % name)
		if seen.has(name):
			zr.close()
			return _fail("CONFLICT", "补丁内存在重复条目：%s" % name)
		seen[name] = true
	if not seen.has("manifest.json"):
		zr.close()
		return _fail("INVALID_MANIFEST", "补丁缺少 manifest.json。")
	var read_fn := func(rel: String, max_bytes: int) -> Dictionary:
		if not seen.has(rel):
			return {"ok": false, "code": "MISSING_FILE", "msg": "补丁缺少声明文件：%s" % rel}
		var data := zr.read_file(rel)
		if data.size() > max_bytes:
			return {"ok": false, "code": "OVERSIZED_ENTRY", "msg": "补丁条目超过体积限制：%s" % rel}
		return {"ok": true, "bytes": data}
	var res := _parse_with_reader(read_fn)
	zr.close()
	return res


func _load_directory(dir_path: String) -> UrgalPatchPackage:
	var all_files: Array[String] = []
	var scan_err := _scan_dir_safe(dir_path, "", all_files)
	if not scan_err.is_empty():
		return _fail(scan_err.code, scan_err.msg)
	var seen := {}
	for rel in all_files:
		if _has_forbidden_extension(rel):
			return _fail("EXECUTABLE_REJECTED", "补丁禁止包含可执行或脚本文件：%s" % rel)
		seen[rel] = true
	if not seen.has("manifest.json"):
		return _fail("INVALID_MANIFEST", "补丁目录缺少 manifest.json。")
	var read_fn := func(rel: String, max_bytes: int) -> Dictionary:
		if not is_safe_rel_path(rel) or not seen.has(rel):
			return {"ok": false, "code": "MISSING_FILE", "msg": "补丁缺少声明文件：%s" % rel}
		var full := dir_path.path_join(rel)
		var size := FileAccess.get_size(full)
		if size < 0 or size > max_bytes:
			return {"ok": false, "code": "OVERSIZED_ENTRY", "msg": "补丁条目超过体积限制：%s" % rel}
		var data := FileAccess.get_file_as_bytes(full)
		return {"ok": true, "bytes": data}
	return _parse_with_reader(read_fn)


func _scan_dir_safe(root: String, prefix: String, out: Array[String]) -> Dictionary:
	var full_dir := root if prefix.is_empty() else root.path_join(prefix)
	var d := DirAccess.open(full_dir)
	if d == null:
		return {"code": "IO_ERROR", "msg": "无法读取补丁目录：%s" % full_dir}
	d.list_dir_begin()
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		if item == "." or item == "..":
			continue
		if d.is_link(item):
			d.list_dir_end()
			return {"code": "PATH_TRAVERSAL", "msg": "补丁禁止包含符号链接：%s" % item}
		var rel := item if prefix.is_empty() else prefix + "/" + item
		if not is_safe_rel_path(rel):
			d.list_dir_end()
			return {"code": "PATH_TRAVERSAL", "msg": "补丁内包含非法路径：%s" % rel}
		if d.current_is_dir():
			var sub := _scan_dir_safe(root, rel, out)
			if not sub.is_empty():
				d.list_dir_end()
				return sub
		else:
			out.append(rel)
	d.list_dir_end()
	return {}


func _parse_with_reader(read_fn: Callable) -> UrgalPatchPackage:
	var m_res: Dictionary = read_fn.call("manifest.json", MAX_MANIFEST_BYTES)
	if not bool(m_res.get("ok", false)):
		return _fail(String(m_res.get("code", "INVALID_MANIFEST")), String(m_res.get("msg", "无法读取 manifest.json")))
	var manifest_text := (m_res.bytes as PackedByteArray).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(manifest_text)
	if not (parsed is Dictionary):
		return _fail("INVALID_MANIFEST", "manifest.json 不是有效的 JSON 对象。")
	var m: Dictionary = parsed

	if int(m.get("format_version", 0)) != FORMAT_VERSION:
		return _fail("UNSUPPORTED_FORMAT", "不支持的补丁格式版本：%s" % str(m.get("format_version", "")))
	format_version = FORMAT_VERSION
	if m.has("text_layout"):
		if not m.text_layout is String or m.text_layout != UNICODE_CJK:
			return _fail("INVALID_MANIFEST", "不支持的 text_layout；请使用 unicode-cjk 或省略该字段。")
		text_layout = m.text_layout

	patch_id = String(m.get("patch_id", "")).strip_edges()
	patch_version = String(m.get("patch_version", "")).strip_edges()
	title = String(m.get("title", patch_id)).strip_edges()
	engine_id = String(m.get("engine_id", "")).strip_edges()
	game_id = String(m.get("game_id", "")).strip_edges()
	locale = String(m.get("locale", "")).strip_edges()

	if not _is_valid_id(patch_id) or patch_version.is_empty() or engine_id.is_empty() or game_id.is_empty():
		return _fail("INVALID_MANIFEST", "manifest.json 缺少有效的 patch_id / patch_version / engine_id / game_id。")

	var fps: Variant = m.get("target_fingerprints", {})
	if not (fps is Dictionary) or (fps as Dictionary).is_empty():
		return _fail("INVALID_MANIFEST", "manifest.json 必须声明 target_fingerprints 以绑定目标游戏版本。")
	for rel_k in (fps as Dictionary).keys():
		var rel := String(rel_k)
		var sha := String((fps as Dictionary)[rel_k]).to_lower()
		if not is_safe_rel_path(rel) or not _is_valid_sha256(sha):
			return _fail("INVALID_MANIFEST", "target_fingerprints 含非法路径或校验值：%s" % rel)
		target_fingerprints[rel] = sha

	var total_bytes := (m_res.bytes as PackedByteArray).size()

	# Load and verify text tables
	var tables: Variant = m.get("text_tables", [])
	if not (tables is Array):
		return _fail("INVALID_MANIFEST", "text_tables 必须是数组。")
	for item in (tables as Array):
		if not (item is Dictionary):
			return _fail("INVALID_MANIFEST", "text_tables 条目必须是对象。")
		var t_path := String((item as Dictionary).get("path", ""))
		var t_sha := String((item as Dictionary).get("sha256", "")).to_lower()
		if not is_safe_rel_path(t_path):
			return _fail("PATH_TRAVERSAL", "文本表路径非法：%s" % t_path)
		if not _is_valid_sha256(t_sha):
			return _fail("INVALID_MANIFEST", "文本表缺少有效 sha256：%s" % t_path)
		var t_res: Dictionary = read_fn.call(t_path, MAX_ENTRY_BYTES)
		if not bool(t_res.get("ok", false)):
			return _fail(String(t_res.get("code", "MISSING_FILE")), String(t_res.get("msg", "")))
		var t_bytes: PackedByteArray = t_res.bytes
		total_bytes += t_bytes.size()
		if total_bytes > MAX_TOTAL_BYTES:
			return _fail("OVERSIZED_PATCH", "补丁总解码体积超过上限。")
		if sha256_bytes(t_bytes) != t_sha:
			return _fail("HASH_MISMATCH", "文本表校验失败（SHA-256 不匹配）：%s" % t_path)
		var parse_err := _merge_text_table(t_bytes.get_string_from_utf8(), t_path)
		if not parse_err.is_empty():
			return _fail(parse_err.code, parse_err.msg)

	# Load and verify asset overrides
	var assets: Variant = m.get("asset_overrides", [])
	if not (assets is Array):
		return _fail("INVALID_MANIFEST", "asset_overrides 必须是数组。")
	for item in (assets as Array):
		if not (item is Dictionary):
			return _fail("INVALID_MANIFEST", "asset_overrides 条目必须是对象。")
		var vpath := String((item as Dictionary).get("virtual_path", ""))
		var ppath := String((item as Dictionary).get("patch_path", ""))
		var asha := String((item as Dictionary).get("sha256", "")).to_lower()
		if not is_safe_rel_path(vpath) or not is_safe_rel_path(ppath):
			return _fail("PATH_TRAVERSAL", "资源覆写路径非法：%s -> %s" % [ppath, vpath])
		if _has_forbidden_extension(vpath) or _has_forbidden_extension(ppath):
			return _fail("EXECUTABLE_REJECTED", "资源覆写禁止可执行后缀：%s" % vpath)
		if not _is_valid_sha256(asha):
			return _fail("INVALID_MANIFEST", "资源覆写缺少有效 sha256：%s" % vpath)
		if _asset_bytes.has(vpath):
			return _fail("CONFLICT", "补丁存在重复的虚拟资源路径冲突：%s" % vpath)
		var a_res: Dictionary = read_fn.call(ppath, MAX_ENTRY_BYTES)
		if not bool(a_res.get("ok", false)):
			return _fail(String(a_res.get("code", "MISSING_FILE")), String(a_res.get("msg", "")))
		var a_bytes: PackedByteArray = a_res.bytes
		total_bytes += a_bytes.size()
		if total_bytes > MAX_TOTAL_BYTES:
			return _fail("OVERSIZED_PATCH", "补丁总解码体积超过上限。")
		if sha256_bytes(a_bytes) != asha:
			return _fail("HASH_MISMATCH", "资源覆写校验失败（SHA-256 不匹配）：%s" % ppath)
		_asset_bytes[vpath] = a_bytes
		_asset_hashes[vpath] = asha
		asset_entry_count += 1

	ok = true
	return self


func _merge_text_table(json_text: String, source_name: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		return {"code": "INVALID_TEXT_TABLE", "msg": "文本表不是有效的 JSON 对象：%s" % source_name}
	var root: Dictionary = parsed
	if String(root.get("schema", "")) != "urgal-text-v1":
		return {"code": "INVALID_TEXT_TABLE", "msg": "不支持的文本表 schema：%s" % source_name}

	var by_name: Variant = root.get("scripts", {})
	if by_name is Dictionary:
		for sname_k in (by_name as Dictionary).keys():
			var sname := String(sname_k).strip_edges().to_lower()
			var entry: Variant = (by_name as Dictionary)[sname_k]
			if sname.is_empty() or not (entry is Dictionary):
				return {"code": "INVALID_TEXT_TABLE", "msg": "脚本文本表项格式错误：%s" % sname}
			var expected_sha := String((entry as Dictionary).get("script_sha256", "")).to_lower()
			if not expected_sha.is_empty() and not _is_valid_sha256(expected_sha):
				return {"code": "INVALID_TEXT_TABLE", "msg": "script_sha256 非法：%s" % sname}
			var strings_map: Variant = (entry as Dictionary).get("strings", {})
			if not (strings_map is Dictionary):
				return {"code": "INVALID_TEXT_TABLE", "msg": "strings 字段必须是对象：%s" % sname}
			if not _text_by_script_name.has(sname):
				_text_by_script_name[sname] = {"sha256": expected_sha, "strings": {}}
			else:
				var existing_sha: String = _text_by_script_name[sname]["sha256"]
				if not expected_sha.is_empty() and not existing_sha.is_empty() and expected_sha != existing_sha:
					return {"code": "CONFLICT", "msg": "脚本指纹声明冲突：%s" % sname}
				if existing_sha.is_empty():
					_text_by_script_name[sname]["sha256"] = expected_sha
			var dst_strings: Dictionary = _text_by_script_name[sname]["strings"]
			for idx_k in (strings_map as Dictionary).keys():
				var idx_str := String(idx_k)
				if not idx_str.is_valid_int():
					return {"code": "INVALID_TEXT_TABLE", "msg": "非整数字符串编号：%s:%s" % [sname, idx_str]}
				var sidx := int(idx_str)
				if sidx <= 0:
					return {"code": "INVALID_TEXT_TABLE", "msg": "字符串编号必须 > 0：%s:%s" % [sname, idx_str]}
				if dst_strings.has(sidx):
					return {"code": "CONFLICT", "msg": "重复台词编号冲突：%s#%d" % [sname, sidx]}
				var val: Variant = (strings_map as Dictionary)[idx_k]
				if not (val is String):
					return {"code": "INVALID_TEXT_TABLE", "msg": "台词译文必须是字符串：%s#%d" % [sname, sidx]}
				dst_strings[sidx] = String(val)
				text_entry_count += 1

	var by_id: Variant = root.get("by_script_id", {})
	if by_id is Dictionary:
		for sid_k in (by_id as Dictionary).keys():
			var sid_str := String(sid_k)
			if not sid_str.is_valid_int():
				return {"code": "INVALID_TEXT_TABLE", "msg": "by_script_id 键必须是整数：%s" % sid_str}
			var sid := int(sid_str)
			var entry: Variant = (by_id as Dictionary)[sid_k]
			if not (entry is Dictionary):
				return {"code": "INVALID_TEXT_TABLE", "msg": "by_script_id 条目格式错误：%d" % sid}
			var expected_sha := String((entry as Dictionary).get("script_sha256", "")).to_lower()
			if not expected_sha.is_empty() and not _is_valid_sha256(expected_sha):
				return {"code": "INVALID_TEXT_TABLE", "msg": "script_sha256 非法：sid=%d" % sid}
			var strings_map: Variant = (entry as Dictionary).get("strings", {})
			if not (strings_map is Dictionary):
				return {"code": "INVALID_TEXT_TABLE", "msg": "strings 字段必须是对象：sid=%d" % sid}
			if not _text_by_script_id.has(sid):
				_text_by_script_id[sid] = {"sha256": expected_sha, "strings": {}}
			var dst_strings: Dictionary = _text_by_script_id[sid]["strings"]
			for idx_k in (strings_map as Dictionary).keys():
				var idx_str := String(idx_k)
				if not idx_str.is_valid_int():
					return {"code": "INVALID_TEXT_TABLE", "msg": "非整数字符串编号：sid=%d:%s" % [sid, idx_str]}
				var sidx := int(idx_str)
				if sidx <= 0:
					return {"code": "INVALID_TEXT_TABLE", "msg": "字符串编号必须 > 0：sid=%d:%s" % [sid, idx_str]}
				if dst_strings.has(sidx):
					return {"code": "CONFLICT", "msg": "重复台词编号冲突：sid=%d#%d" % [sid, sidx]}
				var val: Variant = (strings_map as Dictionary)[idx_k]
				if not (val is String):
					return {"code": "INVALID_TEXT_TABLE", "msg": "台词译文必须是字符串：sid=%d#%d" % [sid, sidx]}
				dst_strings[sidx] = String(val)
				text_entry_count += 1
	return {}


func verify_target(game_dir: String, expected_engine_id: String = "", expected_game_id: String = "",
		fingerprint_reader: Callable = sha256_file) -> Dictionary:
	if not ok:
		return {"ok": false, "error_code": error_code, "message": error_message}
	if not expected_engine_id.is_empty() and engine_id != expected_engine_id:
		return {
			"ok": false,
			"error_code": "ENGINE_MISMATCH",
			"message": "补丁目标引擎不匹配：需要 %s，实际为 %s。" % [engine_id, expected_engine_id],
		}
	if not expected_game_id.is_empty() and game_id != expected_game_id:
		return {
			"ok": false,
			"error_code": "GAME_MISMATCH",
			"message": "补丁目标游戏不匹配：需要 %s，实际为 %s。" % [game_id, expected_game_id],
		}
	# Android DirAccess treats a content:// tree as a filesystem path. For a
	# tree, prove access by opening its required children through FileAccess's
	# SAF backend. Accepting the URI shape alone is never enough.
	var saf := UrgalResourcePath.is_saf(game_dir)
	if game_dir.is_empty() or (saf and not UrgalResourcePath.is_tree(game_dir)) \
			or (not saf and not DirAccess.dir_exists_absolute(game_dir)):
		return {"ok": false, "error_code": "GAME_DIR_MISSING", "message": "目标游戏目录无效或不存在。"}
	if target_fingerprints.is_empty():
		return {"ok": false, "error_code": "INVALID_MANIFEST", "message": "补丁未声明游戏指纹。"}
	for rel in target_fingerprints.keys():
		var full := UrgalResourcePath.child(game_dir, String(rel))
		var actual := "" if full.is_empty() else String(fingerprint_reader.call(full))
		if actual.is_empty():
			return {
				"ok": false,
				"error_code": "VERSION_MISMATCH",
				"message": "无法读取游戏指纹文件（文件缺失或目录授权已失效）：%s" % rel,
			}
		var expected := String(target_fingerprints[rel])
		if actual != expected:
			return {
				"ok": false,
				"error_code": "VERSION_MISMATCH",
				"message": "游戏版本不匹配（%s 指纹不一致）。" % rel,
			}
	return {"ok": true, "error_code": "", "message": ""}


func lookup_text(script_name: String, script_id: int, script_sha_hex: String, sidx: int) -> Variant:
	if not ok or sidx <= 0:
		return null
	var lower_name := script_name.strip_edges().to_lower()
	if not lower_name.is_empty() and _text_by_script_name.has(lower_name):
		var rec: Dictionary = _text_by_script_name[lower_name]
		var req_sha: String = rec["sha256"]
		if req_sha.is_empty() or req_sha == script_sha_hex:
			var strings_map: Dictionary = rec["strings"]
			if strings_map.has(sidx):
				return strings_map[sidx]
	if script_id >= 0 and _text_by_script_id.has(script_id):
		var rec_id: Dictionary = _text_by_script_id[script_id]
		var req_sha_id: String = rec_id["sha256"]
		if req_sha_id.is_empty() or req_sha_id == script_sha_hex:
			var strings_map_id: Dictionary = rec_id["strings"]
			if strings_map_id.has(sidx):
				return strings_map_id[sidx]
	return null


func has_asset_override(virtual_path: String) -> bool:
	return _asset_bytes.has(_norm_vpath(virtual_path))


func read_asset_override(virtual_path: String, limit: int = -1) -> PackedByteArray:
	var key := _norm_vpath(virtual_path)
	if not _asset_bytes.has(key):
		return PackedByteArray()
	var data: PackedByteArray = _asset_bytes[key]
	if limit >= 0 and data.size() > limit:
		return PackedByteArray()
	return data


func list_asset_overrides() -> PackedStringArray:
	var out := PackedStringArray()
	for k in _asset_bytes.keys():
		out.append(String(k))
	out.sort()
	return out


func create_vfs_provider() -> RefCounted:
	return PatchVfsProvider.new(self)


func summary() -> Dictionary:
	return {
		"ok": ok,
		"patch_id": patch_id,
		"patch_version": patch_version,
		"title": title,
		"engine_id": engine_id,
		"game_id": game_id,
		"locale": locale,
		"text_entry_count": text_entry_count,
		"asset_entry_count": asset_entry_count,
		"error_code": error_code,
		"error_message": error_message,
	}


static func _norm_vpath(p: String) -> String:
	var s := p.replace("\\", "/").strip_edges()
	while s.begins_with("/"):
		s = s.substr(1)
	while s.ends_with("/"):
		s = s.substr(0, s.length() - 1)
	return s
