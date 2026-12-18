extends SceneTree

class MockProvider:
	extends RefCounted
	var _entries: Dictionary = {}
	var _allow_bounded: bool = true

	func _init(entries: Dictionary, allow_bounded: bool = true) -> void:
		_entries = entries
		_allow_bounded = allow_bounded

	func has_entry(rel: String) -> bool:
		return _entries.has(rel)

	func read_entry(rel: String) -> PackedByteArray:
		return _entries.get(rel, PackedByteArray())

	func read_entry_bounded(rel: String, limit: int) -> PackedByteArray:
		if not _allow_bounded:
			return PackedByteArray()
		var data: PackedByteArray = _entries.get(rel, PackedByteArray())
		if data.size() <= 0 or data.size() > limit:
			return PackedByteArray()
		return data

	func list_entries() -> PackedStringArray:
		var out := PackedStringArray()
		for k in _entries.keys():
			out.append(str(k))
		return out

func _initialize() -> void:
	print("=== Urgal Universal Patch VFS & Manifest Test ===")
	var root := OS.get_cache_dir() + "/urgal_test_patch_vfs"
	var base_dir := root + "/base"
	var patch_dir := root + "/patch"
	var arch_dir := root + "/arch_overlay"
	DirAccess.make_dir_recursive_absolute(base_dir + "/sub")
	DirAccess.make_dir_recursive_absolute(patch_dir + "/sub")
	DirAccess.make_dir_recursive_absolute(arch_dir + "/scripts")

	_write_text(base_dir + "/a.txt", "BASE_A")
	_write_text(base_dir + "/sub/b.txt", "BASE_B")
	_write_text(patch_dir + "/a.txt", "PATCH_A")
	_write_text(patch_dir + "/c.txt", "PATCH_C")
	_write_text(arch_dir + "/scripts/sr01.txt", "ARCH_PATCH")

	# 1. Directory recursive list_entries() + priority overlay
	var vfs := UrgalVFS.new()
	vfs.mount_directory("game", base_dir, 0, "base")
	vfs.mount_directory("game", patch_dir, 50, "patch")
	var listed := vfs.list_entries("game")
	assert(listed.has("game/a.txt"), "Missing game/a.txt in dir list_entries")
	assert(listed.has("game/sub/b.txt"), "Missing nested game/sub/b.txt in dir list_entries")
	assert(listed.has("game/c.txt"), "Missing game/c.txt in dir list_entries")
	assert(listed.size() == 3, "Duplicate entries in list_entries: %s" % [str(listed)])
	assert(vfs.read_bytes("game/a.txt").get_string_from_ascii() == "PATCH_A", "Priority override failed")
	print("[PASS] UrgalVFS recursive dir list_entries + priority override OK")

	# 2. Fail-closed bounded reads
	var big_prov := MockProvider.new({"a.txt": "0123456789".to_ascii_buffer()}, true)
	vfs.mount_provider("game", big_prov, 100, "big")
	assert(vfs.read_bytes("game/a.txt", 4).is_empty(), "Bounded read must fail closed and not fall through")
	assert(vfs.read_bytes("game/a.txt", 10).get_string_from_ascii() == "0123456789", "Bounded read valid limit failed")
	print("[PASS] UrgalVFS fail-closed bounded read OK")

	# 3. Archive-entry overlay (provider + dir + bounded)
	vfs.mount_archive_dir_overlay("Scene.pck", arch_dir, 50, "", "dir_ov")
	assert(vfs.has_archive_entry("scene.pck", "scripts/sr01.txt"), "Archive overlay case-insensitive lookup failed")
	assert(vfs.read_archive_entry("scene.pck", "scripts/sr01.txt").get_string_from_ascii() == "ARCH_PATCH", "Archive dir overlay read failed")
	var arch_prov := MockProvider.new({"sr01.txt": "PROV_PATCH".to_ascii_buffer()}, true)
	vfs.mount_archive_overlay("SCENE.PCK", arch_prov, 100, "scripts", "prov_ov")
	assert(vfs.read_archive_entry("scene.pck", "scripts/sr01.txt").get_string_from_ascii() == "PROV_PATCH", "Archive provider priority failed")
	assert(vfs.read_archive_entry("scene.pck", "scripts/sr01.txt", 3).is_empty(), "Archive bounded read must fail closed")
	var arch_list := vfs.list_archive_entries("scene.pck", "scripts")
	assert(arch_list.has("scripts/sr01.txt") and arch_list.size() == 1, "Archive list_entries dedup failed")
	print("[PASS] UrgalVFS archive-entry overlay OK")

	# 4. Declarative urgal_patch.toml parsing, hash verify, key override, conflict/dep resolution
	var expected_sha := FileAccess.get_sha256(base_dir + "/a.txt").to_lower()
	var toml := """
schema_version = 1
id = "siglus_chs_demo"
name = "Siglus CHS Demo"
version = "1.0.0"
engine = "siglus"
priority = 200
target_game_ids = ["demo_game"]
nls_override = "utf8"
save_profile = "chs_demo"
key_override_hex = "00112233445566778899aabbccddeeff"
requires = []
conflicts_with = ["other_chs"]

[target_sha256]
"a.txt" = "%s"

[font_map]
"default" = "fonts/noto.otf"

[[file_overlays]]
mount_point = "game"
path = "patch"

[[archive_overlays]]
archive_id = "Scene.pck"
inner_prefix = ""
path = "arch_overlay"
""" % expected_sha
	var parsed := UrgalPatchManifest.parse_toml(toml)
	assert(bool(parsed["ok"]), "Manifest parse failed: %s" % str(parsed["error"]))
	var m: UrgalPatchManifest = parsed["manifest"]
	assert(m.id == "siglus_chs_demo" and m.engine == "siglus", "Manifest metadata mismatch")
	assert(m.get_key_override_bytes().size() == 16, "Key override bytes mismatch")
	assert(bool(m.verify_target_hashes(base_dir)["ok"]), "SHA-256 verification failed")
	assert(not bool(m.verify_target_hashes(patch_dir)["ok"]), "SHA-256 mismatch should fail")

	var bad_schema := UrgalPatchManifest.parse_toml("schema_version = 99\nid = \"bad\"")
	assert(not bool(bad_schema["ok"]), "Unsupported schema_version must fail")
	var bad_trav := UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"bad\"\n[[file_overlays]]\nmount_point = \"game\"\npath = \"../escape\"")
	assert(not bool(bad_trav["ok"]), "Path traversal must be rejected")

	var vfs2 := UrgalVFS.new()
	vfs2.mount_directory("game", base_dir, 0, "base")
	var apply_res := m.apply_to_vfs(vfs2, "siglus", root)
	assert(bool(apply_res["ok"]) and int(apply_res["applied"]) == 2, "apply_to_vfs failed")
	assert(vfs2.read_bytes("game/a.txt").get_string_from_ascii() == "PATCH_A", "Applied manifest file overlay mismatch")
	assert(vfs2.read_archive_entry("scene.pck", "scripts/sr01.txt").get_string_from_ascii() == "ARCH_PATCH", "Applied manifest archive overlay mismatch")

	var conflict_m := UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"other_chs\"\nengine = \"siglus\"\npriority = 100")["manifest"]
	var res_set := UrgalPatchManifest.resolve_set([m, conflict_m], "siglus")
	assert(not bool(res_set["ok"]), "Conflicting patches must fail resolve_set")

	var dep_m := UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"addon\"\nengine = \"siglus\"\nrequires = [\"missing_base\"]")["manifest"]
	var dep_res := UrgalPatchManifest.resolve_set([dep_m], "siglus")
	assert(not bool(dep_res["ok"]), "Missing dependency must fail resolve_set")

	print("PASS urgal_patch_vfs: all checks passed")
	quit(0)

static func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to write " + path)
	f.store_string(text)
	f.close()
