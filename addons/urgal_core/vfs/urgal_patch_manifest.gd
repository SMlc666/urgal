class_name UrgalPatchManifest
extends RefCounted

const SUPPORTED_SCHEMA_VERSION := 1
const MAX_MANIFEST_BYTES := 1048576 # 1 MiB safety cap
const KNOWN_SECTIONS := ["", "target_sha256", "font_map"]
const KNOWN_ARRAY_TABLES := ["file_overlays", "archive_overlays"]

var schema_version: int = SUPPORTED_SCHEMA_VERSION
var id: String = ""
var name: String = ""
var version: String = ""
var engine: String = "any"
var priority: int = 100
var target_game_ids: PackedStringArray = PackedStringArray()
var target_sha256: Dictionary = {} # rel_path -> lower hex sha256
var nls_override: String = ""
var font_map: Dictionary = {} # logical_name -> virtual/relative font path
var key_override_hex: String = "" # optional engine-specific hex key
var save_profile: String = ""
var requires: PackedStringArray = PackedStringArray()
var conflicts_with: PackedStringArray = PackedStringArray()
var file_overlays: Array[Dictionary] = [] # {mount_point, path, priority}
var archive_overlays: Array[Dictionary] = [] # {archive_id, inner_prefix, path, priority}
var patch_root: String = ""

static func load_from_file(manifest_path: String) -> Dictionary:
	manifest_path = UrgalResourcePath.checked_file(manifest_path)
	if manifest_path.is_empty():
		return _err("Invalid patch manifest path")
	var label := UrgalResourcePath.logical_path(manifest_path)
	if not FileAccess.file_exists(manifest_path):
		return _err("Patch manifest not found: " + label)
	var file := FileAccess.open(manifest_path, FileAccess.READ)
	if file == null:
		return _err("Failed to open patch manifest: " + label)
	var length := file.get_length()
	if length < 0 or length > MAX_MANIFEST_BYTES:
		file.close()
		return _err("Patch manifest exceeds size limit (%d bytes): %s" % [MAX_MANIFEST_BYTES, label])
	var raw := file.get_buffer(length)
	file.close()
	if raw.size() != length or raw.has(0):
		return _err("Patch manifest is truncated or not text: " + label)
	var text := raw.get_string_from_utf8()
	if text.to_utf8_buffer() != raw:
		return _err("Patch manifest is not valid UTF-8: " + label)
	var res := parse_toml(text)
	if not bool(res.get("ok", false)):
		return res
	var manifest: UrgalPatchManifest = res["manifest"]
	manifest.patch_root = UrgalResourcePath.parent_dir(manifest_path)
	return res

static func parse_toml(text: String) -> Dictionary:
	var sections := {"": {}}
	var current_section := ""
	var current_array_table := ""
	var array_tables: Dictionary = {} # name -> Array[Dictionary]

	var lines := text.replace("\r\n", "\n").split("\n")
	for i in range(lines.size()):
		var raw_line := lines[i].strip_edges()
		if raw_line.is_empty() or raw_line.begins_with("#"):
			continue
		var line := _strip_inline_comment(raw_line).strip_edges()
		if line.is_empty():
			continue

		# Array of tables: [[section]]
		if line.begins_with("[[") and line.ends_with("]]"):
			var tbl_name := line.substr(2, line.length() - 4).strip_edges()
			if tbl_name.is_empty():
				return _err("Empty array table header at line %d" % (i + 1))
			if not KNOWN_ARRAY_TABLES.has(tbl_name):
				return _err("Unknown array table [[%s]] at line %d" % [tbl_name, i + 1])
			if not array_tables.has(tbl_name):
				array_tables[tbl_name] = []
			var entry := {}
			(array_tables[tbl_name] as Array).append(entry)
			current_array_table = tbl_name
			current_section = ""
			continue

		# Table header: [section]
		if line.begins_with("[") and line.ends_with("]"):
			var sec_name := line.substr(1, line.length() - 2).strip_edges()
			if sec_name.is_empty():
				return _err("Empty section header at line %d" % (i + 1))
			if not KNOWN_SECTIONS.has(sec_name):
				return _err("Unknown section [%s] at line %d" % [sec_name, i + 1])
			if sections.has(sec_name):
				return _err("Duplicate section [%s] at line %d" % [sec_name, i + 1])
			sections[sec_name] = {}
			current_section = sec_name
			current_array_table = ""
			continue

		# Key = Value (find '=' outside quotes)
		var eq_idx := _find_unquoted_eq(line)
		if eq_idx <= 0:
			return _err("Invalid TOML assignment at line %d: %s" % [i + 1, raw_line])
		var raw_key := line.substr(0, eq_idx).strip_edges()
		var parsed_key := _parse_key(raw_key)
		if not bool(parsed_key.get("ok", false)):
			return _err("Line %d: %s" % [i + 1, str(parsed_key.get("error", "invalid key"))])
		var key: String = parsed_key["value"]
		var val_str := line.substr(eq_idx + 1).strip_edges()
		var parsed := _parse_value(val_str)
		if not bool(parsed.get("ok", false)):
			return _err("Line %d (%s): %s" % [i + 1, key, str(parsed.get("error", "invalid value"))])

		var table: Dictionary
		if not current_array_table.is_empty():
			var arr: Array = array_tables[current_array_table]
			table = arr[arr.size() - 1]
		else:
			table = sections[current_section]
		if table.has(key):
			return _err("Duplicate key '%s' at line %d" % [key, i + 1])
		table[key] = parsed["value"]

	return _build_manifest(sections, array_tables)

static func _build_manifest(sections: Dictionary, array_tables: Dictionary) -> Dictionary:
	var root: Dictionary = sections.get("", {})
	for key in root:
		if not ["schema_version", "id", "name", "version", "engine", "priority", "nls_override",
				"save_profile", "key_override_hex", "target_game_ids", "requires", "conflicts_with"].has(key):
			return _err("Unknown manifest field: " + str(key))
	var m := UrgalPatchManifest.new()

	var sv: Variant = root.get("schema_version", SUPPORTED_SCHEMA_VERSION)
	if not (sv is int):
		return _err("schema_version must be an integer")
	if int(sv) != SUPPORTED_SCHEMA_VERSION:
		return _err("Unsupported schema_version: %d (expected %d)" % [int(sv), SUPPORTED_SCHEMA_VERSION])
	m.schema_version = int(sv)

	var raw_id: Variant = root.get("id", "")
	if not (raw_id is String) or str(raw_id).strip_edges().is_empty():
		return _err("Missing or non-string required field: id")
	m.id = str(raw_id).strip_edges()

	var raw_name: Variant = root.get("name", m.id)
	if not (raw_name is String):
		return _err("name must be a string")
	m.name = str(raw_name).strip_edges()

	var raw_ver: Variant = root.get("version", "")
	if not (raw_ver is String):
		return _err("version must be a string")
	m.version = str(raw_ver).strip_edges()

	var raw_engine: Variant = root.get("engine", "any")
	if not (raw_engine is String):
		return _err("engine must be a string")
	m.engine = str(raw_engine).strip_edges().to_lower()
	if m.engine.is_empty() or m.engine.length() > 64:
		return _err("engine id must contain 1 to 64 characters")
	for ch: String in m.engine:
		if not (ch == "_" or ch == "-" or (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")):
			return _err("engine id contains an invalid character")

	var prio: Variant = root.get("priority", 100)
	if not (prio is int):
		return _err("priority must be an integer")
	m.priority = int(prio)

	var raw_nls: Variant = root.get("nls_override", "")
	if not (raw_nls is String):
		return _err("nls_override must be a string")
	m.nls_override = str(raw_nls).strip_edges()

	var raw_save: Variant = root.get("save_profile", "")
	if not (raw_save is String):
		return _err("save_profile must be a string")
	m.save_profile = str(raw_save).strip_edges()

	var raw_key: Variant = root.get("key_override_hex", "")
	if not (raw_key is String):
		return _err("key_override_hex must be a string")
	var key_hex := str(raw_key).strip_edges().replace(" ", "").to_lower()
	if not key_hex.is_empty():
		if (key_hex.length() % 2) != 0 or not _is_hex(key_hex):
			return _err("key_override_hex must be valid even-length hexadecimal")
		m.key_override_hex = key_hex

	var gids := _require_string_array(root.get("target_game_ids", []), "target_game_ids")
	if not bool(gids["ok"]):
		return _err(str(gids["error"]))
	m.target_game_ids = gids["value"]

	var reqs := _require_string_array(root.get("requires", []), "requires")
	if not bool(reqs["ok"]):
		return _err(str(reqs["error"]))
	m.requires = reqs["value"]

	var cfls := _require_string_array(root.get("conflicts_with", []), "conflicts_with")
	if not bool(cfls["ok"]):
		return _err(str(cfls["error"]))
	m.conflicts_with = cfls["value"]

	var sha_tbl: Dictionary = sections.get("target_sha256", {})
	for k in sha_tbl.keys():
		var rel_k := str(k).strip_edges()
		if not UrgalResourcePath.is_safe_relative(rel_k):
			return _err("Unsafe relative path in [target_sha256]: " + rel_k)
		var v: Variant = sha_tbl[k]
		if not (v is String):
			return _err("SHA-256 value for %s must be a string" % rel_k)
		var h := str(v).strip_edges().to_lower()
		if h.length() != 64 or not _is_hex(h):
			return _err("Invalid SHA-256 hex for %s" % rel_k)
		m.target_sha256[rel_k] = h

	var fnt_tbl: Dictionary = sections.get("font_map", {})
	for k in fnt_tbl.keys():
		var v: Variant = fnt_tbl[k]
		if not (v is String):
			return _err("font_map value for %s must be a string" % str(k))
		var fv := str(v).strip_edges()
		if not UrgalResourcePath.is_safe_relative(fv):
			return _err("Unsafe relative font path in [font_map]: " + fv)
		m.font_map[str(k)] = fv

	for ov in (array_tables.get("file_overlays", []) as Array):
		var d: Dictionary = ov
		for key in d:
			if not ["path", "mount_point", "priority"].has(key):
				return _err("Unknown file_overlays field: " + str(key))
		var raw_p: Variant = d.get("path", "")
		var raw_mp: Variant = d.get("mount_point", "")
		var raw_pr: Variant = d.get("priority", m.priority)
		if not (raw_p is String) or not (raw_mp is String) or not (raw_pr is int):
			return _err("Invalid field type in [[file_overlays]]")
		var p := str(raw_p).strip_edges()
		var mp := str(raw_mp).strip_edges()
		if not UrgalResourcePath.is_safe_relative(p):
			return _err("Invalid file_overlays path: " + p)
		if not mp.is_empty() and not UrgalResourcePath.is_safe_relative(mp):
			return _err("Invalid file_overlays mount_point: " + mp)
		m.file_overlays.append({
			"mount_point": mp,
			"path": p,
			"priority": int(raw_pr),
		})

	for aov in (array_tables.get("archive_overlays", []) as Array):
		var d: Dictionary = aov
		for key in d:
			if not ["archive_id", "inner_prefix", "path", "priority"].has(key):
				return _err("Unknown archive_overlays field: " + str(key))
		var raw_aid: Variant = d.get("archive_id", "")
		var raw_ip: Variant = d.get("inner_prefix", "")
		var raw_p: Variant = d.get("path", "")
		var raw_pr: Variant = d.get("priority", m.priority)
		if not (raw_aid is String) or not (raw_ip is String) or not (raw_p is String) or not (raw_pr is int):
			return _err("Invalid field type in [[archive_overlays]]")
		var aid := str(raw_aid).strip_edges()
		var ip := str(raw_ip).strip_edges()
		var p := str(raw_p).strip_edges()
		if not UrgalResourcePath.is_safe_relative(aid) or not UrgalResourcePath.is_safe_relative(p):
			return _err("Invalid archive_overlays entry (archive_id=%s, path=%s)" % [aid, p])
		if not ip.is_empty() and not UrgalResourcePath.is_safe_relative(ip):
			return _err("Invalid archive_overlays inner_prefix: " + ip)
		m.archive_overlays.append({
			"archive_id": aid,
			"inner_prefix": ip,
			"path": p,
			"priority": int(raw_pr),
		})

	return {"ok": true, "error": "", "manifest": m}

func matches_engine(engine_id: String) -> bool:
	var target := engine_id.strip_edges().to_lower()
	return engine == "any" or engine == target

func get_key_override_bytes() -> PackedByteArray:
	var out := PackedByteArray()
	if key_override_hex.is_empty():
		return out
	for i in range(0, key_override_hex.length(), 2):
		out.append(key_override_hex.substr(i, 2).hex_to_int())
	return out

func verify_target_hashes(game_dir: String) -> Dictionary:
	var mismatches: Array[String] = []
	for rel_path in target_sha256.keys():
		var expected := str(target_sha256[rel_path])
		var full := UrgalResourcePath.checked_child(game_dir, str(rel_path))
		if full.is_empty() or not FileAccess.file_exists(full):
			mismatches.append("missing:" + str(rel_path))
			continue
		var actual := FileAccess.get_sha256(full).to_lower()
		if actual != expected:
			mismatches.append("mismatch:%s (expected=%s actual=%s)" % [str(rel_path), expected, actual])
	return {"ok": mismatches.is_empty(), "mismatches": mismatches}

func apply_to_vfs(vfs: UrgalVFS, engine_id: String = "", root_override: String = "") -> Dictionary:
	if vfs == null:
		return {"ok": false, "error": "UrgalVFS is null", "applied": 0}
	if not engine_id.is_empty() and not matches_engine(engine_id):
		return {"ok": true, "error": "", "applied": 0, "skipped_engine": true}
	var root := root_override if not root_override.is_empty() else patch_root
	if root.is_empty():
		return {"ok": false, "error": "Patch root directory is empty", "applied": 0}
	# Validate every directory before mutating the destination. A typo in the
	# second mount must not leave an apparently enabled half-patch.
	var file_paths := PackedStringArray()
	var archive_paths := PackedStringArray()
	for ov in file_overlays:
		var full := _overlay_dir(root, str(ov["path"]))
		if full.is_empty():
			return {"ok": false, "error": "Missing or invalid overlay directory: " + str(ov["path"]), "applied": 0}
		file_paths.append(full)
	for ov in archive_overlays:
		var full := _overlay_dir(root, str(ov["path"]))
		if full.is_empty():
			return {"ok": false, "error": "Missing or invalid archive overlay directory: " + str(ov["path"]), "applied": 0}
		archive_paths.append(full)
	for i in file_overlays.size():
		var ov: Dictionary = file_overlays[i]
		vfs.mount_directory(str(ov["mount_point"]), file_paths[i], int(ov["priority"]), "patch:" + id)
	for i in archive_overlays.size():
		var ov: Dictionary = archive_overlays[i]
		vfs.mount_archive_dir_overlay(str(ov["archive_id"]), archive_paths[i], int(ov["priority"]), str(ov["inner_prefix"]), "patch:" + id)
	return {"ok": true, "error": "", "applied": file_paths.size() + archive_paths.size()}


static func _overlay_dir(root: String, relative: String) -> String:
	var full := UrgalResourcePath.checked_child(root, relative)
	if full.is_empty() or UrgalResourcePath.is_saf(full):
		# The SAF provider, not desktop DirAccess, supplies directory I/O.
		return full
	return UrgalResourcePath.checked_directory(full)


static func resolve_for_game(manifests: Array, engine_id: String, game_id: String, game_dir: String) -> Dictionary:
	## Actual launch entry point. Engine-only resolve_set() is for editing and
	## conflict inspection; it does not authorize mounting a patch on a game.
	var out := resolve_set(manifests, engine_id)
	if not bool(out["ok"]):
		return out
	var errors: Array[String] = []
	for item in out["ordered"]:
		var manifest: UrgalPatchManifest = item
		if not manifest.target_game_ids.is_empty() and not manifest.target_game_ids.has(game_id):
			errors.append("Patch '%s' does not target game '%s'" % [manifest.id, game_id])
			continue
		var verified := manifest.verify_target_hashes(game_dir)
		if not bool(verified["ok"]):
			errors.append("Patch '%s' does not match this game build: %s" % [manifest.id, ", ".join(verified["mismatches"])])
	if not errors.is_empty():
		return {"ok": false, "errors": errors, "ordered": []}
	return out


static func resolve_set(manifests: Array, engine_id: String) -> Dictionary:
	var active: Array[UrgalPatchManifest] = []
	var by_id: Dictionary = {}
	var errors: Array[String] = []

	for item in manifests:
		if not (item is UrgalPatchManifest):
			errors.append("Invalid manifest element in resolve_set")
			continue
		var m: UrgalPatchManifest = item
		if not m.matches_engine(engine_id):
			continue
		if by_id.has(m.id):
			errors.append("Duplicate patch id: " + m.id)
			continue
		by_id[m.id] = m
		active.append(m)

	for m in active:
		for req in m.requires:
			if not by_id.has(req):
				errors.append("Patch '%s' requires missing patch '%s'" % [m.id, req])
		for cfl in m.conflicts_with:
			if by_id.has(cfl):
				errors.append("Patch '%s' conflicts with active patch '%s'" % [m.id, cfl])

	# Sort ascending so higher-priority patches are mounted last/evaluated first.
	active.sort_custom(func(a: UrgalPatchManifest, b: UrgalPatchManifest) -> bool:
		if a.priority == b.priority:
			return a.id < b.id
		return a.priority < b.priority
	)
	return {"ok": errors.is_empty(), "errors": errors, "ordered": active}

static func _strip_inline_comment(line: String) -> String:
	var in_double := false
	var in_single := false
	var escaped := false
	for i in range(line.length()):
		var ch := line.unicode_at(i)
		if in_double:
			if escaped:
				escaped = false
			elif ch == 92: # '\'
				escaped = true
			elif ch == 34: # '"'
				in_double = false
		elif in_single:
			if ch == 39: # '\''
				in_single = false
		else:
			if ch == 34:
				in_double = true
			elif ch == 39:
				in_single = true
			elif ch == 35: # '#'
				return line.substr(0, i)
	return line

static func _find_unquoted_eq(line: String) -> int:
	var in_double := false
	var in_single := false
	var escaped := false
	for i in range(line.length()):
		var ch := line.unicode_at(i)
		if in_double:
			if escaped:
				escaped = false
			elif ch == 92:
				escaped = true
			elif ch == 34:
				in_double = false
		elif in_single:
			if ch == 39:
				in_single = false
		else:
			if ch == 34:
				in_double = true
			elif ch == 39:
				in_single = true
			elif ch == 61: # '='
				return i
	return -1

static func _parse_key(raw_key: String) -> Dictionary:
	if raw_key.is_empty():
		return _err("Empty key")
	if raw_key.begins_with("\""):
		return _parse_basic_string(raw_key)
	if raw_key.begins_with("'"):
		return _parse_literal_string(raw_key)
	for i in range(raw_key.length()):
		var c := raw_key.unicode_at(i)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c == 45
		if not ok:
			return _err("Invalid bare key: " + raw_key)
	return {"ok": true, "value": raw_key}

static func _parse_basic_string(s: String) -> Dictionary:
	if s.length() < 2 or not s.begins_with("\""):
		return _err("Malformed basic string")
	var out := ""
	var escaped := false
	var closed := false
	var i := 1
	while i < s.length():
		var ch := s.unicode_at(i)
		if escaped:
			if ch == 34:
				out += "\""
			elif ch == 92:
				out += "\\"
			elif ch == 110:
				out += "\n"
			elif ch == 114:
				out += "\r"
			elif ch == 116:
				out += "\t"
			else:
				return _err("Unsupported escape sequence in string")
			escaped = false
		elif ch == 92:
			escaped = true
		elif ch == 34:
			closed = true
			i += 1
			break
		else:
			out += String.chr(ch)
		i += 1
	if not closed or i != s.length():
		return _err("Unterminated or trailing characters after basic string")
	return {"ok": true, "value": out}

static func _parse_literal_string(s: String) -> Dictionary:
	if s.length() < 2 or not s.begins_with("'"):
		return _err("Malformed literal string")
	var close_idx := s.find("'", 1)
	if close_idx < 0 or close_idx != s.length() - 1:
		return _err("Unterminated or trailing characters after literal string")
	return {"ok": true, "value": s.substr(1, close_idx - 1)}

static func _parse_value(val_str: String, allow_array: bool = true) -> Dictionary:
	if val_str.is_empty():
		return _err("Empty value")
	if val_str.begins_with("\""):
		return _parse_basic_string(val_str)
	if val_str.begins_with("'"):
		return _parse_literal_string(val_str)
	if val_str == "true":
		return {"ok": true, "value": true}
	if val_str == "false":
		return {"ok": true, "value": false}
	if val_str.is_valid_int():
		return {"ok": true, "value": val_str.to_int()}
	if val_str.begins_with("[") and val_str.ends_with("]"):
		if not allow_array:
			return _err("Nested arrays are not part of the patch manifest schema")
		var body := val_str.substr(1, val_str.length() - 2).strip_edges()
		var out: Array = []
		if body.is_empty():
			return {"ok": true, "value": out}
		var parts := _split_top_level_commas(body)
		for idx in range(parts.size()):
			var piece := parts[idx].strip_edges()
			# Allow valid TOML trailing comma
			if piece.is_empty() and idx == parts.size() - 1:
				continue
			var pv := _parse_value(piece, false)
			if not bool(pv.get("ok", false)):
				return pv
			out.append(pv["value"])
		return {"ok": true, "value": out}
	return _err("Unsupported TOML value: " + val_str)

static func _split_top_level_commas(body: String) -> PackedStringArray:
	var out := PackedStringArray()
	var in_double := false
	var in_single := false
	var escaped := false
	var depth := 0
	var start := 0
	for i in range(body.length()):
		var ch := body.unicode_at(i)
		if in_double:
			if escaped:
				escaped = false
			elif ch == 92:
				escaped = true
			elif ch == 34:
				in_double = false
		elif in_single:
			if ch == 39:
				in_single = false
		else:
			if ch == 34:
				in_double = true
			elif ch == 39:
				in_single = true
			elif ch == 91: # '['
				depth += 1
			elif ch == 93 and depth > 0: # ']'
				depth -= 1
			elif ch == 44 and depth == 0: # ','
				out.append(body.substr(start, i - start))
				start = i + 1
	out.append(body.substr(start))
	return out

static func _require_string_array(v: Variant, field_name: String) -> Dictionary:
	if not (v is Array):
		return {"ok": false, "error": field_name + " must be an array", "value": PackedStringArray()}
	var out := PackedStringArray()
	for item in (v as Array):
		if not (item is String):
			return {"ok": false, "error": field_name + " elements must be strings", "value": PackedStringArray()}
		var trimmed := str(item).strip_edges()
		if trimmed.is_empty():
			return {"ok": false, "error": field_name + " contains empty string", "value": PackedStringArray()}
		out.append(trimmed)
	return {"ok": true, "error": "", "value": out}

static func _is_hex(s: String) -> bool:
	for i in range(s.length()):
		var c := s.unicode_at(i)
		var is_digit := c >= 48 and c <= 57
		var is_low := c >= 97 and c <= 102
		if not (is_digit or is_low):
			return false
	return true

static func _err(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "manifest": null}
