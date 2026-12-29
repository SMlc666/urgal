class_name UrgalResourcePath
extends RefCounted

## Shared read-only path policy. SAF document IDs are provider-scoped opaque
## values. Only the fragment is interpreted as a path below the granted tree.

const SAF_PREFIX := "content://"
const MAX_PATH_LENGTH := 8192


static func is_saf(path: String) -> bool:
	return path.begins_with(SAF_PREFIX)


static func is_tree(path: String) -> bool:
	if not is_saf(path) or path.length() > MAX_PATH_LENGTH or _has_control(path) \
			or path.contains("#") or path.contains("?") or path.contains("\\"):
		return false
	var parts := path.substr(SAF_PREFIX.length()).split("/", true)
	if parts.size() != 3 or parts[0].is_empty() or parts[1] != "tree" or parts[2].is_empty():
		return false
	for i in parts[0].length():
		var code := parts[0].unicode_at(i)
		if not (_ascii_letter(code) or (code >= 48 and code <= 57) or code in [45, 46, 95]):
			return false
	# Do not reconstruct the original granted URI from the parsed document ID.
	var document_id := _decode_uri_segment(parts[2])
	return not document_id.is_empty() and not _has_control(document_id)


static func _ascii_letter(code: int) -> bool:
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122)


static func _has_control(value: String) -> bool:
	for i in value.length():
		var code := value.unicode_at(i)
		if code < 32 or code == 127:
			return true
	return false


static func _hex_value(code: int) -> int:
	if code >= 48 and code <= 57:
		return code - 48
	if code >= 65 and code <= 70:
		return code - 55
	if code >= 97 and code <= 102:
		return code - 87
	return -1


static func _decode_uri_segment(encoded: String) -> String:
	# Android Uri.fragment decodes percent escapes, not form-encoded “+”.
	# Decode bytes explicitly so lowercase escapes and literal plus agree.
	var source := encoded.to_utf8_buffer()
	var decoded := PackedByteArray()
	var i := 0
	while i < source.size():
		var unit := int(source[i])
		if unit == 37: # %
			if i + 2 >= source.size():
				return ""
			var high := _hex_value(source[i + 1])
			var low := _hex_value(source[i + 2])
			if high < 0 or low < 0 or (high == 0 and low == 0):
				return ""
			unit = high * 16 + low
			i += 2
		decoded.append(unit)
		i += 1
	var value := decoded.get_string_from_utf8()
	return value if value.to_utf8_buffer() == decoded else ""


static func _relative_component(component: String) -> bool:
	return not component.is_empty() and component != "." and component != ".." \
		and not _has_control(component) and not component.contains(":") \
		and not component.contains("/") and not component.contains("\\")


static func _saf_component(component: String) -> bool:
	if not _relative_component(component):
		return false
	# Refuse ambiguous nested encoding while allowing a literal percent sign.
	for i in range(component.length() - 2):
		if component.unicode_at(i) == 37 and _hex_value(component.unicode_at(i + 1)) >= 0 \
				and _hex_value(component.unicode_at(i + 2)) >= 0:
			return false
	return true


static func is_safe_relative(relative_path: String) -> bool:
	if relative_path.is_empty() or relative_path.length() > MAX_PATH_LENGTH:
		return false
	for component: String in relative_path.replace("\\", "/").split("/", true):
		if not _relative_component(component):
			return false
	return true


static func _normalized_saf(path: String) -> String:
	if path.length() > MAX_PATH_LENGTH or _has_control(path) or path.contains("?") or path.contains("\\"):
		return ""
	var hash_idx := path.find("#")
	var base := path if hash_idx < 0 else path.substr(0, hash_idx)
	if not is_tree(base):
		return ""
	if hash_idx < 0:
		return base
	var fragment := path.substr(hash_idx + 1)
	if fragment.contains("#"):
		return ""
	var components := PackedStringArray()
	for segment: String in fragment.split("/", true):
		var decoded := _decode_uri_segment(segment)
		if not _saf_component(decoded):
			return ""
		components.append(decoded.uri_encode())
	var result := base + "#" + "/".join(components)
	return result if result.length() <= MAX_PATH_LENGTH else ""


static func _join_child(root: String, relative_path: String) -> String:
	if root.is_empty() or not is_safe_relative(relative_path):
		return ""
	var norm_rel := relative_path.replace("\\", "/")
	if not is_saf(root):
		return root.path_join(norm_rel)
	var base := _normalized_saf(root)
	if base.is_empty():
		return ""
	var encoded := PackedStringArray()
	for component: String in norm_rel.split("/", true):
		if not _saf_component(component):
			return ""
		encoded.append(component.uri_encode())
	var result := base + ("/" if base.contains("#") else "#") + "/".join(encoded)
	return result if result.length() <= MAX_PATH_LENGTH else ""


# Return a logical child only inside the exact normalized selected SAF tree.
# Provider document IDs are never mapped to physical directory paths.
static func saf_relative_child(root: String, candidate: String) -> String:
	var base := _normalized_saf(root)
	var full := _normalized_saf(candidate)
	if base.is_empty() or full.is_empty():
		return ""
	var prefix := base + ("/" if base.contains("#") else "#")
	if not full.begins_with(prefix):
		return ""
	var decoded := PackedStringArray()
	for segment: String in full.substr(prefix.length()).split("/", true):
		var component := _decode_uri_segment(segment)
		if not _saf_component(component):
			return ""
		decoded.append(component)
	var relative := "/".join(decoded)
	return relative if is_safe_relative(relative) and _join_child(base, relative) == full else ""


static func parent_dir(path: String) -> String:
	if path.is_empty():
		return ""
	if not is_saf(path):
		return path.get_base_dir()
	var normalized := _normalized_saf(path)
	var hash_idx := normalized.find("#")
	if hash_idx < 0:
		return normalized
	var slash_idx := normalized.rfind("/")
	return normalized.substr(0, slash_idx if slash_idx > hash_idx else hash_idx)


static func canonical(path: String) -> String:
	if path.is_empty() or path.length() > MAX_PATH_LENGTH or _has_control(path):
		return ""
	if is_saf(path):
		return _normalized_saf(path)
	var absolute := ProjectSettings.globalize_path(path).replace("\\", "/")
	if absolute.contains("://") or absolute.begins_with("//?/") or absolute.begins_with("//./"):
		return ""
	if absolute.is_relative_path():
		var cwd := DirAccess.open(".")
		if cwd == null:
			return ""
		absolute = cwd.get_current_dir().path_join(absolute)
	return absolute.simplify_path()


static func _desktop_component(component: String) -> bool:
	if not _relative_component(component):
		return false
	if OS.get_name() != "Windows":
		return true
	if component.ends_with(".") or component.ends_with(" "):
		return false
	for character in ["<", ">", '"', "|", "?", "*"]:
		if component.contains(character):
			return false
	var base := component.get_slice(".", 0).strip_edges().to_upper()
	if base in ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]:
		return false
	return not ((base.begins_with("COM") or base.begins_with("LPT")) \
		and base.length() == 4 and "123456789¹²³".contains(base.substr(3)))


static func _android_local_checked(root: String, relative: String) -> bool:
	# Godot's Android DirAccess cannot certify local symlinks. Use the
	# native filesystem implementation there instead of accepting false OK.
	if not ClassDB.class_has_method("UrgalCoreHost", "validate_local_child"):
		return false
	return ClassDB.class_call_static("UrgalCoreHost", "validate_local_child", root, relative) == true


static func checked_directory(path: String) -> String:
	var resolved := canonical(path)
	if resolved.is_empty() or is_saf(resolved):
		return resolved

	var prefix := "/"
	var components := PackedStringArray()
	if OS.get_name() == "Windows" and resolved.begins_with("//"):
		var unc := resolved.substr(2).split("/", false)
		if unc.size() < 2 or not _desktop_component(unc[0]) or not _desktop_component(unc[1]):
			return ""
		prefix = "//" + unc[0] + "/" + unc[1]
		components = unc.slice(2)
	elif OS.get_name() == "Windows" and resolved.length() >= 3 and resolved.substr(1, 2) == ":/" \
			and _ascii_letter(resolved.unicode_at(0)):
		prefix = resolved.substr(0, 3)
		components = resolved.substr(3).split("/", false)
	elif resolved.begins_with("/"):
		components = resolved.substr(1).split("/", false)
	else:
		return ""
	if OS.has_feature("android"):
		return resolved if _android_local_checked(resolved, "") else ""

	var directory := DirAccess.open(prefix)
	if directory == null:
		return ""
	for component in components:
		if not _desktop_component(component) or directory.is_link(component) \
				or directory.change_dir(component) != OK:
			return ""
	return resolved


static func checked_child(root: String, relative_path: String) -> String:
	var resolved := checked_directory(root)
	if resolved.is_empty():
		return ""
	var full := _join_child(resolved, relative_path)
	if full.is_empty() or is_saf(resolved):
		return full

	full = full.simplify_path()
	var norm_rel := relative_path.replace("\\", "/")
	var prefix := resolved.rstrip("/") + "/"
	if not full.begins_with(prefix) or full.substr(prefix.length()) != norm_rel:
		return ""
	if OS.has_feature("android"):
		return full if _android_local_checked(resolved, norm_rel) else ""

	var directory := DirAccess.open(resolved)
	if directory == null:
		return ""
	var parts := norm_rel.split("/", true)
	for i in parts.size():
		var segment := parts[i]
		if not _desktop_component(segment) or directory.is_link(segment):
			return ""
		if i < parts.size() - 1 and directory.change_dir(segment) != OK:
			return ""
	return full


# The default route is checked since engine callers normally read the result.
static func child(root: String, relative_path: String) -> String:
	return checked_child(root, relative_path)


static func checked_file(path: String) -> String:
	if is_saf(path):
		var normalized := _normalized_saf(path)
		return normalized if normalized.contains("#") else ""
	var normalized := canonical(path)
	if normalized.is_empty():
		return ""
	return checked_child(normalized.get_base_dir(), normalized.get_file())


static func logical_path(path: String) -> String:
	if not is_saf(path):
		return path
	var normalized := _normalized_saf(path)
	if not normalized.contains("#"):
		return ""
	var parts := PackedStringArray()
	for component: String in normalized.get_slice("#", 1).split("/", true):
		parts.append(_decode_uri_segment(component))
	return "/".join(parts)
