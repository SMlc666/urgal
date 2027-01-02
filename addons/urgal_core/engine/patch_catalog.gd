class_name UrgalPatchCatalog
extends RefCounted

const PATCH_LAYER_STRIDE := 100000

static func resolve(
	game_dir: String,
	engine_id: String,
	game_id: String = "",
	options: Dictionary = {}
) -> Dictionary:
	var extra_dirs := _to_string_array(options.get("extra_dirs", []))
	var disabled_ids := _to_string_set(options.get("disabled_ids", []))
	var ranks := _priority_ranks(options)

	var manifest_paths := _discover_all_manifests(game_dir, extra_dirs)
	if manifest_paths.is_empty():
		return {"ok": true, "error": "", "ordered": []}

	var manifests: Array = []
	var native_exclusions := PackedStringArray()
	for mp: String in manifest_paths:
		var load_res: Dictionary = UrgalPatchManifest.load_from_file(mp)
		if not bool(load_res.get("ok", false)):
			return {
				"ok": false,
				"error": "Failed to load %s: %s" % [mp, String(load_res.get("error", "invalid manifest"))],
				"ordered": [],
			}
		var manifest: UrgalPatchManifest = load_res["manifest"]
		for exclusion: String in _native_base_exclusions(game_dir, mp, manifest):
			if not native_exclusions.has(exclusion):
				native_exclusions.append(exclusion)
		if disabled_ids.has(manifest.id):
			continue
		manifests.append(manifest)

	var resolved := _plan_for_game(manifests, engine_id, game_id, game_dir, ranks)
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
		# Physical patch origins are management data, not ordinary base
		# resources. Active overlays reappear only at their declared mount.
		"native_base_exclusions": native_exclusions,
	}


static func _native_base_exclusions(root_path: String, manifest_path: String, manifest: UrgalPatchManifest) -> PackedStringArray:
	var out := PackedStringArray()
	if UrgalResourcePath.is_saf(root_path):
		var tree := UrgalResourcePath.canonical(root_path)
		var origin := UrgalResourcePath.canonical(manifest.patch_root)
		if tree.is_empty() or origin.is_empty():
			return out
		var nested := UrgalResourcePath.saf_relative_child(tree, origin)
		if not nested.is_empty():
			out.append(nested)
			return out
		if origin != tree:
			return out # Separately installed private patch is not in the base.
		for item: Dictionary in manifest.file_overlays + manifest.archive_overlays:
			var path := String(item.get("path", "")).replace("\\", "/")
			if UrgalResourcePath.is_safe_relative(path) and not out.has(path):
				out.append(path)
		var relative := UrgalResourcePath.saf_relative_child(tree, manifest_path)
		if not relative.is_empty() and not out.has(relative):
			out.append(relative)
		return out
	var root := UrgalResourcePath.canonical(root_path).rstrip("/")
	if root.is_empty():
		return out
	var patch_root := UrgalResourcePath.canonical(manifest.patch_root).rstrip("/")
	var prefix := root + "/"
	if patch_root.begins_with(prefix):
		# A nested, verified manifest directory is a named Urgal patch
		# origin. Do not classify unmanifested game directories as patches.
		var relative := patch_root.substr(prefix.length())
		if UrgalResourcePath.is_safe_relative(relative):
			out.append(relative)
		return out
	if patch_root != root:
		return out # External origin is not present in the base inventory.
	# A root-level manifest cannot hide the game root itself. Hide only
	# the explicitly declared physical overlay sources.
	for item: Dictionary in manifest.file_overlays + manifest.archive_overlays:
		var path := String(item.get("path", "")).replace("\\", "/")
		if UrgalResourcePath.is_safe_relative(path) and not out.has(path):
			out.append(path)
	var manifest_file := UrgalResourcePath.canonical(manifest_path)
	if manifest_file.begins_with(prefix):
		var relative := manifest_file.substr(prefix.length())
		if UrgalResourcePath.is_safe_relative(relative) and not out.has(relative):
			out.append(relative)
	return out


static func inspect(
	game_dir: String,
	engine_id: String,
	game_id: String = "",
	options: Dictionary = {}
) -> Dictionary:
	var extra_dirs := _to_string_array(options.get("extra_dirs", []))
	var disabled_ids := _to_string_set(options.get("disabled_ids", []))
	var ranks := _priority_ranks(options)

	var manifest_paths := _discover_all_manifests(game_dir, extra_dirs)
	var items: Array[Dictionary] = []
	var enabled_manifests: Array = []
	var load_errors: PackedStringArray = PackedStringArray()
	var matched_extra_dirs := {}

	for mp: String in manifest_paths:
		var src_root := _source_root_for(mp, extra_dirs)
		var is_external := not src_root.is_empty()
		if is_external:
			matched_extra_dirs[src_root] = true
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
				"source_root": src_root,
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
			"source_root": src_root,
			"external": is_external,
			"overlay_count": manifest.file_overlays.size() + manifest.archive_overlays.size(),
			"requires": Array(manifest.requires),
			"conflicts_with": Array(manifest.conflicts_with),
		})

	# Keep missing/revoked external patch directories visible so the user can remove them from UI.
	for extra: String in extra_dirs:
		if extra.is_empty() or matched_extra_dirs.has(extra):
			continue
		var missing_msg := "外部补丁目录失效或缺少 urgal_patch.toml（可移除后重新添加）。"
		load_errors.append(missing_msg)
		items.append({
			"id": "missing:" + extra.get_file(),
			"name": extra.get_file() if not extra.get_file().is_empty() else "已失效的外部补丁目录",
			"version": "",
			"priority": -1,
			"enabled": false,
			"valid": false,
			"error": missing_msg,
			"manifest_path": "",
			"source_root": extra,
			"external": true,
			"overlay_count": 0,
		})

	var plan := _plan_for_game(enabled_manifests, engine_id, game_id, game_dir, ranks)
	var resolve_errors := PackedStringArray(plan.get("errors", []))
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _comes_before(a.id, a.priority, b.id, b.priority, ranks)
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


static func _priority_ranks(options: Dictionary) -> Dictionary:
	var ranks := {}
	for id: String in _to_string_array(options.get("priority_order", [])):
		ranks[id] = ranks.size()
	return ranks


static func _comes_before(a_id: String, a_priority: int, b_id: String, b_priority: int, ranks: Dictionary) -> bool:
	var a_rank := int(ranks.get(a_id, ranks.size()))
	var b_rank := int(ranks.get(b_id, ranks.size()))
	if a_rank != b_rank:
		return a_rank < b_rank
	return a_id < b_id if a_priority == b_priority else a_priority < b_priority


static func _plan_for_game(manifests: Array, engine_id: String, game_id: String, game_dir: String, ranks: Dictionary) -> Dictionary:
	var active: Array[UrgalPatchManifest] = []
	for m: UrgalPatchManifest in manifests:
		if m.matches_engine(engine_id):
			active.append(m)
	if not ranks.is_empty():
		# Only this family's patches can consume its layers. Display and
		# runtime use the same order; dependency/hash validation stays final.
		active.sort_custom(func(a: UrgalPatchManifest, b: UrgalPatchManifest) -> bool:
			return _comes_before(a.id, a.priority, b.id, b.priority, ranks)
		)
		for i in active.size():
			var m := active[i]
			m.priority = (i + 1) * PATCH_LAYER_STRIDE
			_reband_overlays(m.file_overlays, m.priority)
			_reband_overlays(m.archive_overlays, m.priority)
	return UrgalPatchManifest.resolve_for_game(active, engine_id, game_id, game_dir)


static func _reband_overlays(overlays: Array[Dictionary], band_base: int) -> void:
	if overlays.is_empty():
		return
	var indexed: Array[Dictionary] = []
	for i in overlays.size():
		indexed.append({"idx": i, "prio": int(overlays[i].get("priority", 0))})
	indexed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["prio"]) == int(b["prio"]):
			return int(a["idx"]) < int(b["idx"])
		return int(a["prio"]) < int(b["prio"])
	)
	var rank := 0
	var prev_prio := int(indexed[0]["prio"])
	for item: Dictionary in indexed:
		var p := int(item["prio"])
		if p != prev_prio:
			rank = mini(rank + 1, PATCH_LAYER_STRIDE - 1)
			prev_prio = p
		overlays[int(item["idx"])]["priority"] = band_base + rank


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
