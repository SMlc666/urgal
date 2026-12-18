class_name UrgalPatchManifest
extends RefCounted

const SUPPORTED_SCHEMA_VERSION := 1
const KNOWN_ENGINES := ["any", "kogado_hy", "entis_gls", "siglus", "reallive", "avg32", "uk2"]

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
var key_override_hex: String = "" # optional hex key (e.g. 32 hex chars = 16-byte Siglus key)
var save_profile: String = ""
var requires: PackedStringArray = PackedStringArray()
var conflicts_with: PackedStringArray = PackedStringArray()
var file_overlays: Array[Dictionary] = [] # {mount_point, path, priority}
var archive_overlays: Array[Dictionary] = [] # {archive_id, inner_prefix, path, priority}
var patch_root: String = ""

static func load_from_file(manifest_path: String) -> Dictionary:
	if not FileAccess.file_exists(manifest_path):
		return {"ok": false, "error": "Patch manifest not found: " + manifest_path, "manifest": null}
	var text := FileAccess.get_file_as_string(manifest_path)
	var res := parse_toml(text)
	if not bool(res.get("ok", false)):
		return res
	var manifest: UrgalPatchManifest = res["manifest"]
	manifest.patch_root = manifest_path.get_base_dir()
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
			if not sections.has(sec_name):
				sections[sec_name] = {}
			current_section = sec_name
			current_array_table = ""
			continue

		# Key = Value
		var eq_idx := line.find("=")
		if eq_idx <= 0:
			return _err("Invalid TOML assignment at line %d: %s" % [i + 1, raw_line])
		var key := line.substr(0, eq_idx).strip_edges()
		var val_str := line.substr(eq_idx + 1).strip_edges()
		if key.begins_with("\"") and key.ends_with("\"") and key.length() >= 2:
			key = key.substr(1, key.length() - 2)
		var parsed := _parse_value(val_str)
		if not bool(parsed.get("ok", false)):
			return _err("Line %d (%s): %s" % [i + 1, key, str(parsed.get("error", "invalid value"))])

		if not current_array_table.is_empty():
			var arr: Array = array_tables[current_array_table]
			(arr[arr.size() - 1] as Dictionary)[key] = parsed["value"]
		else:
			(sections[current_section] as Dictionary)[key] = parsed["value"]

	return _build_manifest(sections, array_tables)

static func _build_manifest(sections: Dictionary, array_tables: Dictionary) -> Dictionary:
	var root: Dictionary = sections.get("", {})
	var m := UrgalPatchManifest.new()

	var sv: Variant = root.get("schema_version", SUPPORTED_SCHEMA_VERSION)
	if not (sv is int):
		return _err("schema_version must be an integer")
	if int(sv) != SUPPORTED_SCHEMA_VERSION:
		return _err("Unsupported schema_version: %d (expected %d)" % [int(sv), SUPPORTED_SCHEMA_VERSION])
	m.schema_version = int(sv)

	m.id = str(root.get("id", "")).strip_edges()
	if m.id.is_empty():
		return _err("Missing required field: id")
	m.name = str(root.get("name", m.id)).strip_edges()
	m.version = str(root.get("version", "")).strip_edges()
	m.engine = str(root.get("engine", "any")).strip_edges().to_lower()
	if not KNOWN_ENGINES.has(m.engine):
		return _err("Unknown engine id: " + m.engine)

	var prio: Variant = root.get("priority", 100)
	if not (prio is int):
		return _err("priority must be an integer")
	m.priority = int(prio)

	m.nls_override = str(root.get("nls_override", "")).strip_edges()
	m.save_profile = str(root.get("save_profile", "")).strip_edges()

	var key_hex := str(root.get("key_override_hex", "")).strip_edges().replace(" ", "").to_lower()
	if not key_hex.is_empty():
		if (key_hex.length() % 2) != 0 or not _is_hex(key_hex):
			return _err("key_override_hex must be valid even-length hexadecimal")
		m.key_override_hex = key_hex

	for gid in _as_array(root.get("target_game_ids", [])):
		m.target_game_ids.append(str(gid))
	for req in _as_array(root.get("requires", [])):
		m.requires.append(str(req))
	for cfl in _as_array(root.get("conflicts_with", [])):
		m.conflicts_with.append(str(cfl))

	var sha_tbl: Dictionary = sections.get("target_sha256", {})
	for k in sha_tbl.keys():
		var h := str(sha_tbl[k]).strip_edges().to_lower()
		if h.length() != 64 or not _is_hex(h):
			return _err("Invalid SHA-256 hex for %s" % str(k))
		m.target_sha256[str(k)] = h

	var fnt_tbl: Dictionary = sections.get("font_map", {})
	for k in fnt_tbl.keys():
		m.font_map[str(k)] = str(fnt_tbl[k]).strip_edges()

	for ov in _as_array(array_tables.get("file_overlays", [])):
		if ov is Dictionary:
			var d: Dictionary = ov
			var p := str(d.get("path", "")).strip_edges()
			if p.is_empty() or _has_parent_traversal(p):
				return _err("Invalid file_overlays path: " + p)
			m.file_overlays.append({
				"mount_point": str(d.get("mount_point", "")).strip_edges(),
				"path": p,
				"priority": int(d.get("priority", m.priority)),
			})

	for aov in _as_array(array_tables.get("archive_overlays", [])):
		if aov is Dictionary:
			var d: Dictionary = aov
			var aid := str(d.get("archive_id", "")).strip_edges()
			var p := str(d.get("path", "")).strip_edges()
			if aid.is_empty() or p.is_empty() or _has_parent_traversal(p):
				return _err("Invalid archive_overlays entry (archive_id=%s, path=%s)" % [aid, p])
			m.archive_overlays.append({
				"archive_id": aid,
				"inner_prefix": str(d.get("inner_prefix", "")).strip_edges(),
				"path": p,
				"priority": int(d.get("priority", m.priority)),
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
		var full := UrgalResourcePath.child(game_dir, str(rel_path))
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
	var applied := 0
	for ov in file_overlays:
		var full := UrgalResourcePath.child(root, str(ov["path"]))
		if full.is_empty():
			return {"ok": false, "error": "Invalid resolved overlay path: " + str(ov["path"]), "applied": applied}
		vfs.mount_directory(str(ov["mount_point"]), full, int(ov["priority"]), "patch:" + id)
		applied += 1
	for aov in archive_overlays:
		var full := UrgalResourcePath.child(root, str(aov["path"]))
		if full.is_empty():
			return {"ok": false, "error": "Invalid resolved archive overlay path: " + str(aov["path"]), "applied": applied}
		vfs.mount_archive_dir_overlay(str(aov["archive_id"]), full, int(aov["priority"]), str(aov["inner_prefix"]), "patch:" + id)
		applied += 1
	return {"ok": true, "error": "", "applied": applied}

static func resolve_set(manifests: Array, engine_id: String) -> Dictionary:
	var active: Array[UrgalPatchManifest] = []
	var by_id: Dictionary = {}
	var errors: Array[String] = []

	for item in manifests:
		if item is UrgalPatchManifest:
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
	var in_quote := false
	var escaped := false
	for i in range(line.length()):
		var ch := line.unicode_at(i)
		if escaped:
			escaped = false
			continue
		if in_quote:
			if ch == 92: # '\'
				escaped = true
			elif ch == 34: # '"'
				in_quote = false
		else:
			if ch == 34:
				in_quote = true
			elif ch == 35: # '#'
				return line.substr(0, i)
	return line

static func _parse_value(val_str: String) -> Dictionary:
	if val_str.is_empty():
		return _err("Empty value")
	if val_str.begins_with("\"") and val_str.ends_with("\"") and val_str.length() >= 2:
		var inner := val_str.substr(1, val_str.length() - 2)
		inner = inner.replace("\\\"", "\"").replace("\\\\", "\\")
		return {"ok": true, "value": inner}
	if val_str == "true":
		return {"ok": true, "value": true}
	if val_str == "false":
		return {"ok": true, "value": false}
	if val_str.is_valid_int():
		return {"ok": true, "value": val_str.to_int()}
	if val_str.begins_with("[") and val_str.ends_with("]"):
		var body := val_str.substr(1, val_str.length() - 2).strip_edges()
		var out: Array = []
		if body.is_empty():
			return {"ok": true, "value": out}
		var parts := _split_top_level_commas(body)
		for p in parts:
			var pv := _parse_value(p.strip_edges())
			if not bool(pv.get("ok", false)):
				return pv
			out.append(pv["value"])
		return {"ok": true, "value": out}
	return _err("Unsupported TOML value: " + val_str)

static func _split_top_level_commas(body: String) -> PackedStringArray:
	var out := PackedStringArray()
	var in_quote := false
	var escaped := false
	var start := 0
	for i in range(body.length()):
		var ch := body.unicode_at(i)
		if escaped:
			escaped = false
			continue
		if in_quote:
			if ch == 92:
				escaped = true
			elif ch == 34:
				in_quote = false
		else:
			if ch == 34:
				in_quote = true
			elif ch == 44: # ','
				out.append(body.substr(start, i - start))
				start = i + 1
	out.append(body.substr(start))
	return out

static func _as_array(v: Variant) -> Array:
	if v is Array:
		return v
	return []

static func _is_hex(s: String) -> bool:
	for i in range(s.length()):
		var c := s.unicode_at(i)
		var is_digit := c >= 48 and c <= 57
		var is_low := c >= 97 and c <= 102
		if not (is_digit or is_low):
			return false
	return true

static func _has_parent_traversal(p: String) -> bool:
	var parts := p.replace("\\", "/").split("/")
	for part in parts:
		if part == "..":
			return true
	return false

static func _err(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "manifest": null}
