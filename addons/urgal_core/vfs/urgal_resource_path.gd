class_name UrgalResourcePath
extends RefCounted

## Cross-platform read-only path helper (Desktop + Android SAF tree URIs).
## Extracted & generalized from entis-gls-godot's battle-tested GameResourcePath.
## Android FileAccess interprets the fragment of a SAF tree URI as a path beneath that tree.

const SAF_PREFIX := "content://"


static func is_saf(path: String) -> bool:
	return path.begins_with(SAF_PREFIX)


static func is_tree(path: String) -> bool:
	if not is_saf(path) or path.length() > 8192 or path.contains("#") or path.contains("?") or path.contains("\\"):
		return false
	var parts := path.substr(SAF_PREFIX.length()).split("/", true)
	return parts.size() == 3 and not parts[0].is_empty() and parts[1] == "tree" and not parts[2].is_empty()


static func is_safe_relative(relative_path: String) -> bool:
	if relative_path.is_empty() or relative_path.to_utf8_buffer().has(0):
		return false
	var norm := relative_path.replace("\\", "/")
	if norm.begins_with("/") or norm.ends_with("/"):
		return false
	for component: String in norm.split("/", true):
		if component.is_empty() or component == "." or component == ".." or component.contains(":"):
			return false
	return true


static func child(root: String, relative_path: String) -> String:
	if root.is_empty() or not is_safe_relative(relative_path):
		return ""
	var norm_rel := relative_path.replace("\\", "/")
	if not is_saf(root):
		return root.path_join(norm_rel)

	var base := root
	var existing_fragment := ""
	var hash_idx := root.find("#")
	if hash_idx >= 0:
		base = root.substr(0, hash_idx)
		existing_fragment = root.substr(hash_idx + 1)
		if existing_fragment.is_empty() or existing_fragment.contains("#"):
			return ""
	if not is_tree(base):
		return ""

	var encoded := PackedStringArray()
	if not existing_fragment.is_empty():
		for seg: String in existing_fragment.split("/", true):
			if seg.is_empty() or seg == "." or seg == "..":
				return ""
			encoded.append(seg)
	for component: String in norm_rel.split("/", true):
		encoded.append(component.uri_encode())
	return base + "#" + "/".join(encoded)


static func parent_dir(path: String) -> String:
	if path.is_empty():
		return ""
	if not is_saf(path):
		return path.get_base_dir()
	var hash_idx := path.find("#")
	if hash_idx < 0:
		return path
	var base := path.substr(0, hash_idx)
	var frag := path.substr(hash_idx + 1)
	var slash_idx := frag.rfind("/")
	if slash_idx <= 0:
		return base
	return base + "#" + frag.substr(0, slash_idx)


static func canonical(path: String) -> String:
	return path if is_saf(path) else ProjectSettings.globalize_path(path).simplify_path()


static func logical_path(path: String) -> String:
	if is_saf(path):
		return path.get_slice("#", 1).uri_decode() if path.contains("#") else ""
	return path
