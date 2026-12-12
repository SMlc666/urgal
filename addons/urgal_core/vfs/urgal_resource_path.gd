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


static func child(root: String, relative_path: String) -> String:
	if not is_saf(root):
		return root.path_join(relative_path)
	if not is_tree(root):
		return ""
	var encoded := PackedStringArray()
	for component: String in relative_path.replace("\\", "/").split("/", true):
		if component.is_empty() or component == "." or component == ".." or component.contains(":"):
			return ""
		encoded.append(component.uri_encode())
	return root + "#" + "/".join(encoded)


static func canonical(path: String) -> String:
	return path if is_saf(path) else ProjectSettings.globalize_path(path).simplify_path()


static func logical_path(path: String) -> String:
	if is_saf(path):
		return path.get_slice("#", 1).uri_decode() if path.contains("#") else ""
	return path
