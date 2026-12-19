class_name UrgalPatchCatalog
extends RefCounted

static func resolve(game_dir: String, engine_id: String, game_id: String = "") -> Dictionary:
	var manifest_paths: PackedStringArray = _discover_patches_dir_manifests(game_dir)
	if manifest_paths.is_empty():
		return {"ok": true, "error": "", "ordered": []}

	var manifests: Array = []
	for mp: String in manifest_paths:
		var load_res: Dictionary = UrgalPatchManifest.load_from_file(mp)
		if not bool(load_res.get("ok", false)):
			return {
				"ok": false,
				"error": "Failed to load %s: %s" % [mp, String(load_res.get("error", "invalid manifest"))],
				"ordered": [],
			}
		var manifest: UrgalPatchManifest = load_res["manifest"]
		manifests.append(manifest)

	var resolved: Dictionary = UrgalPatchManifest.resolve_for_game(manifests, engine_id, game_id, game_dir)
	if not bool(resolved.get("ok", false)):
		var errs: Array = resolved.get("errors", [])
		var err_parts: PackedStringArray = PackedStringArray()
		for item: Variant in errs:
			err_parts.append(str(item))
		return {
			"ok": false,
			"error": "; ".join(err_parts),
			"ordered": [],
		}

	return {
		"ok": true,
		"error": "",
		"ordered": resolved.get("ordered", []),
	}


static func apply(
	target_vfs: UrgalVFS,
	resolved_manifests: Array[UrgalPatchManifest],
	engine_id: String
) -> Dictionary:
	if target_vfs == null:
		return {"ok": false, "error": "UrgalVFS is null", "applied": 0}
	var total_applied: int = 0
	for manifest: UrgalPatchManifest in resolved_manifests:
		var apply_res: Dictionary = manifest.apply_to_vfs(target_vfs, engine_id)
		if not bool(apply_res.get("ok", false)):
			return {
				"ok": false,
				"error": String(apply_res.get("error", "Failed to apply patch")),
				"applied": total_applied,
			}
		total_applied += int(apply_res.get("applied", 0))
	return {"ok": true, "error": "", "applied": total_applied}


static func _discover_patches_dir_manifests(game_dir: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if game_dir.is_empty() or UrgalResourcePath.is_saf(game_dir):
		return out
	var root_dir: String = game_dir.rstrip("/")
	var root_manifest: String = UrgalResourcePath.child(root_dir, "urgal_patch.toml")
	if not root_manifest.is_empty() and FileAccess.file_exists(root_manifest):
		out.append(root_manifest)
	for sub: String in ["patches", "patch"]:
		var patches_dir: String = UrgalResourcePath.child(root_dir, sub)
		var da: DirAccess = DirAccess.open(patches_dir) if not patches_dir.is_empty() else null
		if da == null:
			continue
		da.list_dir_begin()
		while true:
			var entry: String = da.get_next()
			if entry.is_empty():
				break
			if entry == "." or entry == ".." or da.is_link(entry):
				continue
			var full: String = patches_dir.path_join(entry)
			if da.current_is_dir():
				var nested: String = UrgalResourcePath.child(full, "urgal_patch.toml")
				if not nested.is_empty() and FileAccess.file_exists(nested):
					out.append(nested)
			elif entry.to_lower().ends_with(".toml"):
				out.append(full)
		da.list_dir_end()
	out.sort()
	return out
