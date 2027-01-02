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
		if data.size() < 0 or data.size() > limit:
			return PackedByteArray()
		return data

	func list_entries() -> PackedStringArray:
		var out := PackedStringArray()
		for k in _entries.keys():
			out.append(str(k))
		return out

func _initialize() -> void:
	print("=== Urgal Universal Patch VFS & Manifest Test ===")
	var root := OS.get_cache_dir() + "/urgal_test_patch_vfs_%d" % OS.get_process_id()
	var base_dir := root + "/base"
	var patch_dir := root + "/patch"
	var patch2_dir := root + "/patch2"
	var backup_dir := root + "/backup"
	var arch_dir := root + "/arch_overlay"
	DirAccess.make_dir_recursive_absolute(base_dir + "/sub")
	DirAccess.make_dir_recursive_absolute(patch_dir + "/sub")
	DirAccess.make_dir_recursive_absolute(patch2_dir)
	DirAccess.make_dir_recursive_absolute(backup_dir)
	DirAccess.make_dir_recursive_absolute(arch_dir + "/scripts")

	_write_text(base_dir + "/a.txt", "BASE_A")
	_write_text(base_dir + "/sub/b.txt", "BASE_B")
	_write_text(patch_dir + "/a.txt", "PATCH_A")
	_write_text(patch_dir + "/c.txt", "PATCH_C")
	_write_text(patch2_dir + "/a.txt", "PATCH_A_TIEBREAK")
	_write_text(backup_dir + "/x.txt", "BACKUP_X")
	_write_text(arch_dir + "/scripts/sr01.txt", "ARCH_PATCH")

	# 1. Directory recursive list_entries(), prefix boundary, traversal guard & equal-priority tiebreak
	var vfs := UrgalVFS.new()
	vfs.mount_directory("game", base_dir, 0, "base")
	vfs.mount_directory("game", patch_dir, 50, "patch1")
	vfs.mount_directory("game", patch2_dir, 50, "patch2")
	vfs.mount_directory("game_backup", backup_dir, 0, "backup")
	var listed := vfs.list_entries("game")
	assert(listed.has("game/a.txt"), "Missing game/a.txt in dir list_entries")
	assert(listed.has("game/sub/b.txt"), "Missing nested game/sub/b.txt in dir list_entries")
	assert(listed.has("game/c.txt"), "Missing game/c.txt in dir list_entries")
	assert(not listed.has("game_backup/x.txt"), "Prefix boundary leaked sibling mount game_backup")
	assert(listed.size() == 3, "Duplicate or leaked entries in list_entries: %s" % [str(listed)])
	assert(vfs.read_bytes("game/a.txt").get_string_from_ascii() == "PATCH_A_TIEBREAK", "Equal-priority latest mount must win")
	assert(vfs.read_bytes("game/sub/b.txt", 5).is_empty(), "Bounded directory read must respect its byte limit")
	assert(vfs.read_bytes("game/sub/b.txt", 6).get_string_from_ascii() == "BASE_B",
		"A directory resource exactly at the byte limit remains readable")
	assert(not vfs.exists("game/../base/a.txt"), "Path traversal must be rejected in exists()")
	assert(vfs.read_bytes("game/../base/a.txt").is_empty(), "Path traversal must be rejected in read_bytes()")
	if OS.get_name() == "Linux":
		var dir := DirAccess.open(base_dir)
		assert(dir.create_link(base_dir, base_dir.path_join("loop")) == OK, "Could not create generated directory cycle")
		assert(vfs.list_entries("game").size() == 3, "Directory enumeration followed a symlink")
		assert(DirAccess.remove_absolute(base_dir.path_join("loop")) == OK, "Could not remove generated symlink")
		var alias := base_dir.path_join("alias.txt")
		assert(dir.create_link(base_dir.path_join("a.txt"), alias) == OK, "Could not create generated internal alias")
		assert(UrgalResourcePath.checked_file(alias).is_empty(), "Local file aliases are not accepted")
		assert(UrgalResourcePath.checked_child(base_dir, "alias.txt").is_empty(), "Checked join must reject file aliases")
		assert(DirAccess.remove_absolute(alias) == OK, "Could not remove generated alias")
		assert(UrgalResourcePath.checked_child(base_dir, "sub/b.txt") == base_dir.path_join("sub/b.txt"),
			"Existing ordinary subdirectory remains readable")
	print("[PASS] UrgalVFS recursive dir list_entries, prefix boundary, tiebreak, cycle and traversal guards OK")

	# 2. Android SAF nested #fragment child() & parent_dir()
	var saf_tree := "content://com.android.externalstorage.documents/tree/primary%3AGames"
	var saf_sub := UrgalResourcePath.child(saf_tree, "patch/sub")
	assert(saf_sub == saf_tree + "#patch/sub", "SAF child failed: " + saf_sub)
	var saf_nested := UrgalResourcePath.child(saf_sub, "a.txt")
	assert(saf_nested == saf_tree + "#patch/sub/a.txt", "SAF nested #fragment child failed: " + saf_nested)
	assert(UrgalResourcePath.parent_dir(saf_nested) == saf_sub, "SAF parent_dir nested failed")
	assert(UrgalResourcePath.parent_dir(saf_tree + "#urgal_patch.toml") == saf_tree, "SAF parent_dir root failed")
	assert(UrgalResourcePath.child(base_dir, "../escape").is_empty(), "Desktop traversal must fail in UrgalResourcePath.child")
	var encoded_name := saf_tree + "#%e9%9f%b3+menu/100%25.txt"
	var decoded_name := "音+menu/100%.txt"
	assert(UrgalResourcePath.logical_path(encoded_name) == decoded_name, "A literal plus is part of a SAF file name")
	assert(UrgalResourcePath.canonical(encoded_name) == UrgalResourcePath.child(saf_tree, decoded_name),
		"SAF canonicalization and checked join must produce the same Unicode URI")
	assert(UrgalResourcePath.is_tree(saf_tree) and not UrgalResourcePath.is_tree(saf_sub),
		"Grant URI and relative SAF address have separate contracts")
	assert(UrgalResourcePath.canonical(saf_tree + "#name%GG.txt").is_empty(), "Malformed URI escaping is invalid")
	assert(UrgalResourcePath.saf_relative_child(saf_tree, encoded_name) == decoded_name,
		"exact SAF projection retains Unicode/plus/literal percent")
	assert(UrgalResourcePath.saf_relative_child(saf_tree, saf_tree + "2#patch").is_empty(),
		"another selected tree cannot become a relative origin")
	assert(UrgalResourcePath.saf_relative_child(saf_sub, saf_nested) == "a.txt",
		"nested SAF origin is relative to that exact root")
	var manifest := UrgalPatchManifest.new()
	manifest.patch_root = saf_tree + "#patches/disabled"
	assert(UrgalPatchCatalog._native_base_exclusions(saf_tree, manifest.patch_root + "/urgal_patch.toml", manifest) ==
		PackedStringArray(["patches/disabled"]), "disabled same-tree origin is hidden in native base")
	manifest.patch_root = saf_tree
	manifest.file_overlays = [{"path":"patch/overlay", "mount_point":"", "priority":100}]
	assert(UrgalPatchCatalog._native_base_exclusions(saf_tree, saf_tree + "#urgal_patch.toml", manifest) ==
		PackedStringArray(["patch/overlay", "urgal_patch.toml"]), "root manifest only hides declared source paths")
	manifest.patch_root = base_dir
	assert(UrgalPatchCatalog._native_base_exclusions(saf_tree, base_dir.path_join("urgal_patch.toml"), manifest).is_empty(),
		"external private patch is not part of the SAF base")
	print("[PASS] UrgalResourcePath SAF nested fragment & parent_dir OK")

	# 3. Fail-closed bounded reads & provider normalization
	var big_prov := MockProvider.new({"a.txt": "0123456789".to_ascii_buffer(), "/sub\\b.txt": "NORM".to_ascii_buffer()}, true)
	vfs.mount_provider("game", big_prov, 100, "big")
	assert(vfs.read_bytes("game/a.txt", 4).is_empty(), "Bounded read must fail closed and not fall through")
	assert(vfs.read_bytes("game/a.txt", 10).get_string_from_ascii() == "0123456789", "Bounded read valid limit failed")
	var dedup_list := vfs.list_entries("game")
	assert(dedup_list.size() == 3, "Provider normalization dedup failed: %s" % [str(dedup_list)])
	print("[PASS] UrgalVFS fail-closed bounded read & provider dedup OK")

	# 4. Archive-entry overlay (provider + dir + bounded)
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

	# 5. Declarative urgal_patch.toml parsing, strict validation, literal strings, trailing commas
	var expected_sha := FileAccess.get_sha256(base_dir + "/a.txt").to_lower()
	var toml := """
schema_version = 1
id = "siglus_chs_demo"
name = 'Siglus #1 CHS Demo'
version = "1.0.0"
engine = "siglus"
priority = 200
target_game_ids = ["demo_game",]
nls_override = "utf8"
save_profile = "chs_demo"
key_override_hex = "00112233445566778899aabbccddeeff"
requires = []
conflicts_with = ["other_chs",]

[target_sha256]
"a.txt" = "%s"

[font_map]
"default" = 'fonts/noto.otf'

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
	assert(m.id == "siglus_chs_demo" and m.name == "Siglus #1 CHS Demo", "Manifest literal string mismatch")
	assert(m.get_key_override_bytes().size() == 16, "Key override bytes mismatch")
	assert(bool(m.verify_target_hashes(base_dir)["ok"]), "SHA-256 verification failed")
	assert(not bool(m.verify_target_hashes(patch_dir)["ok"]), "SHA-256 mismatch should fail")

	# Strict negative checks
	assert(not bool(UrgalPatchManifest.parse_toml("schema_version = 99\nid = \"bad\"")["ok"]), "Unsupported schema_version must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"foo\" \"bar\"")["ok"]), "Malformed double-quoted string must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"bad\"\n[unknown_sec]\nx = 1")["ok"]), "Unknown section must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"bad\"\nrequires = \"not_array\"")["ok"]), "Non-array requires must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"bad\"\n[target_sha256]\n\"../secret\" = \"%s\"" % expected_sha)["ok"]), "target_sha256 traversal must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"bad\"\n[[file_overlays]]\nmount_point = \"game\"\npath = \"../escape\"")["ok"]), "file_overlays traversal must fail")

	assert(not bool(UrgalPatchManifest.parse_toml("id = 'demo'\npriority = 1\npriority = 2")["ok"]), "Duplicate keys must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("id = 'demo'\ntarget_games_ids = ['demo_game']")["ok"]), "Misspelled targeting field must fail")
	assert(not bool(UrgalPatchManifest.parse_toml("id = 'demo'\nrequires = [['dep']]")["ok"]), "Nested arrays must fail")
	assert(bool(UrgalPatchManifest.resolve_for_game([m], "siglus", "demo_game", base_dir)["ok"]), "Exact manifest target must match")
	assert(not bool(UrgalPatchManifest.resolve_for_game([m], "siglus", "different_game", base_dir)["ok"]), "Wrong game target must fail")
	assert(not bool(UrgalPatchManifest.resolve_for_game([m], "siglus", "demo_game", patch_dir)["ok"]), "Wrong game build must fail")
	assert(bool(UrgalPatchManifest.resolve_for_game([m], "entis_gls", "different_game", patch_dir)["ok"]), "Other engine manifests must not block a game")

	var vfs2 := UrgalVFS.new()
	vfs2.mount_directory("game", base_dir, 0, "base")
	var apply_res := m.apply_to_vfs(vfs2, "siglus", root)
	assert(bool(apply_res["ok"]) and int(apply_res["applied"]) == 2, "apply_to_vfs failed")
	assert(vfs2.read_bytes("game/a.txt").get_string_from_ascii() == "PATCH_A", "Applied manifest file overlay mismatch")
	assert(vfs2.read_archive_entry("scene.pck", "scripts/sr01.txt").get_string_from_ascii() == "ARCH_PATCH", "Applied manifest archive overlay mismatch")

	var incomplete: UrgalPatchManifest = UrgalPatchManifest.parse_toml(
		"id = 'incomplete'\n[[file_overlays]]\npath = 'patch2'\nmount_point = 'game'\npriority = 900\n[[archive_overlays]]\narchive_id = 'Scene.pck'\npath = 'missing'"
	)["manifest"]
	assert(not bool(incomplete.apply_to_vfs(vfs2, "siglus", root)["ok"]), "Missing overlay must fail")
	assert(vfs2.read_bytes("game/a.txt").get_string_from_ascii() == "PATCH_A", "Failed patch left a partially mounted overlay")

	var conflict_m: UrgalPatchManifest = UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"other_chs\"\nengine = \"siglus\"\npriority = 100")["manifest"]
	var res_set := UrgalPatchManifest.resolve_set([m, conflict_m], "siglus")
	assert(not bool(res_set["ok"]), "Conflicting patches must fail resolve_set")

	var dep_m: UrgalPatchManifest = UrgalPatchManifest.parse_toml("schema_version = 1\nid = \"addon\"\nengine = \"siglus\"\nrequires = [\"missing_base\"]")["manifest"]
	var dep_res := UrgalPatchManifest.resolve_set([dep_m], "siglus")
	assert(not bool(dep_res["ok"]), "Missing dependency must fail resolve_set")

	print("PASS urgal_patch_vfs: all checks passed")
	quit(0)

static func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to write " + path)
	f.store_string(text)
	f.close()
