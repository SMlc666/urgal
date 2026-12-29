class_name UrgalNativeCoreSupport
extends RefCounted

## Shared physical-root host policies. Active file overlays resolve one way;
## the base excludes all verified physical patch origins, including disabled
## ones, through the same PatchCatalog launch plan.
static func configure_base_projection(core_host: Object, paths: PackedStringArray) -> bool:
	for path: String in paths:
		if not core_host.has_method("exclude_base_resource") or not bool(core_host.call("exclude_base_resource", path)):
			return false
	return true


static func apply_root_patches(vfs: UrgalVFS, ordered: Array, target_engine: String, label: String) -> Dictionary:
	var overlay_dir := ""
	for patch: UrgalPatchManifest in ordered:
		if not patch.archive_overlays.is_empty() or not patch.font_map.is_empty() or not patch.nls_override.is_empty() or not patch.save_profile.is_empty() or not patch.key_override_hex.is_empty():
			return {"ok": false, "error": "%s patch '%s' requests a feature its native host cannot apply" % [label, patch.id]}
		for overlay in patch.file_overlays:
			if not overlay_dir.is_empty() or String(overlay["mount_point"]) != "" or int(overlay["priority"]) < 0:
				return {"ok": false, "error": "The %s host supports only one nonnegative-priority root file overlay" % label}
			overlay_dir = UrgalResourcePath.child(patch.patch_root, String(overlay["path"]))
			if overlay_dir.is_empty():
				return {"ok": false, "error": "Invalid %s overlay directory" % label}
			if UrgalResourcePath.is_saf(overlay_dir):
				return {"ok": false, "error": "%s native overlays require an installed private physical patch directory" % label}
	var total := 0
	for patch: UrgalPatchManifest in ordered:
		var applied := patch.apply_to_vfs(vfs, target_engine)
		if not bool(applied.get("ok", false)):
			return applied
		total += int(applied["applied"])
	return {"ok": true, "applied_count": total, "overlay_dir": overlay_dir}


# Exact persisted tree, read-only. Both ordinary VFS callbacks and detached
# native descriptors use this same transport. Never parse a raw URI as a path.
static func document_read_provider(root: String) -> Dictionary:
	if not UrgalResourcePath.is_tree(root):
		return {"ok":false, "code":"invalid_root", "error":"Select the exact native game directory in Android's folder picker"}
	var backend := UrgalAndroidDocuments.new()
	var reason := backend.setup(root)
	if not reason.is_empty():
		return {"ok":false, "code":reason, "error":"Native document-tree read grant unavailable: " + reason}
	var provider := UrgalDocumentReadProvider.new(backend)
	var directory: Variant = provider.vfs_stat("")
	if not directory is Array or directory.size() != 4 or directory[0] != 2:
		return {"ok":false, "code":"EIO", "error":"Native document-tree metadata unavailable"}
	return {"ok":true, "provider":provider}


## One loader for the native engines. An older extension can still accept
## directories whose CSV representation is lossless, but a typed rejection
## must never be retried as a differently interpreted directory list.
static func load_core(core_host: Object, base_name: String, library_override: String, overrides: PackedStringArray) -> Dictionary:
	var loaded := false
	if not library_override.is_empty():
		loaded = bool(core_host.call("load_core", library_override))
	else:
		var paths := core_search_paths(overrides)
		if core_host.has_method("load_core_from_paths"):
			loaded = bool(core_host.call("load_core_from_paths", base_name, paths))
		elif core_host.has_method("load_core_from_dirs"):
			for path in paths:
				if path.contains(",") or path.strip_edges() != path:
					return {"ok": false, "error": "Update the Urgal native extension to use this core search directory"}
			loaded = bool(core_host.call("load_core_from_dirs", base_name, ",".join(paths)))
		else:
			return {"ok": false, "error": "The Urgal native extension does not provide a core search method"}
	return {"ok": loaded, "error": "" if loaded else String(core_host.call("get_last_error"))}


static func core_search_paths(overrides: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for folder: String in overrides:
		if not folder.is_empty():
			out.append(folder)
	var executable_dir := OS.get_executable_path().get_base_dir()
	if not executable_dir.is_empty():
		out.append(executable_dir)
	var root := ProjectSettings.globalize_path("res://").rstrip("/")
	if not root.is_empty():
		match OS.get_name():
			"Linux": out.append(root.path_join("native/bin/linux"))
			"Windows": out.append(root.path_join("native/bin/windows"))
			"macOS": out.append(root.path_join("native/bin/macos"))
		out.append(root.path_join("native/build"))
	return out
