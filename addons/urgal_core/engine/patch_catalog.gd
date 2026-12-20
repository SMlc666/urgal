class_name UrgalPatchCatalog
extends RefCounted

static func resolve(
	game_dir: String,
	engine_id: String,
	game_id: String = "",
	options: Dictionary = {}
) -> Dictionary:
	var extra_dirs := _to_string_array(options.get("extra_dirs", []))
	var disabled_ids := _to_string_set(options.get("disabled_ids", []))
	var priority_order := _to_string_array(options.get("priority_order", []))

	var manifest_paths := _discover_all_manifests(game_dir, extra_dirs)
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
		if disabled_ids.has(manifest.id):
			continue
		manifests.append(manifest)

	if manifests.is_empty():
		return {"ok": true, "error": "", "ordered": []}

	_apply_priority_order(manifests, priority_order)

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


static func inspect(
	game_dir: String,
	engine_id: String,
	game_id: String = "",
	options: Dictionary = {}
) -> Dictionary:
	var extra_dirs := _to_string_array(options.get("extra_dirs", []))
	var disabled_ids := _to_string_set(options.get("disabled_ids", []))
	var priority_order := _to_string_array(options.get("priority_order", []))

	var manifest_paths := _discover_all_manifests(game_dir, extra_dirs)
	var items: Array[Dictionary] = []
	var enabled_manifests: Array = []
	var load_errors: PackedStringArray = PackedStringArray()

	for mp: String in manifest_paths:
		var is_external := _is_from_extra_dir(mp, extra_dirs)
		var load_res: Dictionary = UrgalPatchManifest.load_from_file(mp)
		if not bool(load_res.get("ok", false)):
			var err_msg := String(load_res.get("error", "invalid manifest"))
			load_errors.append(err_msg)
			items.append({
				"id": mp.get_file(),
				"name": mp.get_file(),
				"version": "",
				"priority": 0,
				"enabled": false,
				"valid": false,
				"error": err_msg,
				"manifest_path": mp,
				"source_root": _source_root_for(mp, extra_dirs),
				"external": is_external,
				"overlay_count": 0,
			})
			continue
		var manifest: UrgalPatchManifest = load_res["manifest"]
		if not engine_id.is_empty() and not manifest.matches_engine(engine_id):
			continue
		var is_enabled := not disabled_ids.has(manifest.id)
		if is_enabled:
			enabled_manifests.append(manifest)
		items.append({
			"id": manifest.id,
			"name": manifest.name if not manifest.name.is_empty() else manifest.id,
			"version": manifest.version,
			"priority": manifest.priority,
			"enabled": is_enabled,
			"valid": true,
			"error": "",
			"manifest_path": mp,
			"source_root": _source_root_for(mp, extra_dirs),
			"external": is_external,
			"overlay_count": manifest.file_overlays.size() + manifest.archive_overlays.size(),
			"requires": Array(manifest.requires),
			"conflicts_with": Array(manifest.conflicts_with),
		})

	_apply_priority_order(enabled_manifests, priority_order)
	var resolve_errors := PackedStringArray()
	if not enabled_manifests.is_empty():
		var res := UrgalPatchManifest.resolve_for_game(enabled_manifests, engine_id, game_id, game_dir)
		if not bool(res.get("ok", false)):
			for err_item: Variant in res.get("errors", []):
				resolve_errors.append(str(err_item))

	# Sort items according to user priority_order first, then manifest priority, then id
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia := priority_order.find(String(a["id"]))
		var ib := priority_order.find(String(b["id"]))
		if ia >= 0 and ib >= 0 and ia != ib:
			return ia < ib
		if ia >= 0 and ib < 0:
			return true
		if ia < 0 and ib >= 0:
			return false
		var pa := int(a["priority"])
		var pb := int(b["priority"])
		if pa != pb:
			return pa < pb
		return String(a["id"]) < String(b["id"])
	)

	return {
		"ok": load_errors.is_empty() and resolve_errors.is_empty(),
		"items": items,
		"load_errors": load_errors,
		"resolve_errors": resolve_errors,
	}


static func validate_patch_dir(dir_path: String) -> Dictionary:
	var paths := _discover_patches_dir_manifests(dir_path)
	if paths.is_empty():
		return {"ok": false, "error": "所选目录中未找到 urgal_patch.toml 补丁清单。", "manifests": []}
	var loaded: Array[UrgalPatchManifest] = []
	for mp: String in paths:
		var res := UrgalPatchManifest.load_from_file(mp)
		if not bool(res.get("ok", false)):
			return {"ok": false, "error": "补丁清单解析失败：%s" % String(res.get("error", "")), "manifests": []}
		loaded.append(res["manifest"])
	return {"ok": true, "error": "", "manifests": loaded}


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


static func _apply_priority_order(manifests: Array, priority_order: PackedStringArray) -> void:
	if priority_order.is_empty():
		return
	var base := 1000
	for i in priority_order.size():
		var pid := priority_order[i]
		for m: UrgalPatchManifest in manifests:
			if m.id == pid:
				var delta := (base + i * 10) - m.priority
				m.priority = base + i * 10
				for ov: Dictionary in m.file_overlays:
					ov["priority"] = int(ov.get("priority", m.priority)) + delta
				for aov: Dictionary in m.archive_overlays:
					aov["priority"] = int(aov.get("priority", m.priority)) + delta


static func _discover_all_manifests(game_dir: String, extra_dirs: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var seen := {}
	for mp: String in _discover_patches_dir_manifests(game_dir):
		if not seen.has(mp):
			seen[mp] = true
			out.append(mp)
	for extra: String in extra_dirs:
		if extra.is_empty():
			continue
		for mp: String in _discover_patches_dir_manifests(extra):
			if not seen.has(mp):
				seen[mp] = true
				out.append(mp)
	return out


static func _is_from_extra_dir(manifest_path: String, extra_dirs: PackedStringArray) -> bool:
	return not _source_root_for(manifest_path, extra_dirs).is_empty()


static func _source_root_for(manifest_path: String, extra_dirs: PackedStringArray) -> String:
	for extra: String in extra_dirs:
		if extra.is_empty():
			continue
		var norm_extra := UrgalResourcePath.canonical(extra)
		if norm_extra.is_empty():
			norm_extra = extra
		if manifest_path == norm_extra or manifest_path.begins_with(norm_extra + "/") or manifest_path.begins_with(norm_extra + "#"):
			return extra
	return ""


static func _to_string_array(raw: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if raw is PackedStringArray or raw is Array:
		for item: Variant in raw:
			var s := str(item).strip_edges()
			if not s.is_empty() and not out.has(s):
				out.append(s)
	return out


static func _to_string_set(raw: Variant) -> Dictionary:
	var out := {}
	for s: String in _to_string_array(raw):
		out[s] = true
	return out


static func _discover_patches_dir_manifests(game_dir: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if game_dir.is_empty():
		return out
	if UrgalResourcePath.is_saf(game_dir):
		# SAF trees cannot be enumerated via desktop DirAccess, so probe well-known manifest locations directly.
		for rel: String in ["urgal_patch.toml", "patches/urgal_patch.toml", "patch/urgal_patch.toml"]:
			var candidate := UrgalResourcePath.child(game_dir, rel)
			if not candidate.is_empty() and FileAccess.file_exists(candidate):
				out.append(candidate)
		out.sort()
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
