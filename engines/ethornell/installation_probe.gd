extends RefCounted

## Match only supported physical archive signatures and SAF markers.
const ENGINE_ID := "ethornell"
const LANGUAGE_TAGS := ["ja", "jp", "jpn", "en", "eng", "cn", "chs", "sc", "zh-cn", "zh-hans",
	"tc", "cht", "tw", "zh-tw", "zh-hant", "ko", "kr", "kor"]


static func _bootstrap_name(name: String) -> bool:
	var lower := name.to_lower()
	if lower == "system.arc":
		return true
	var parts := lower.split(".")
	return parts.size() == 3 and parts[0] == "system" and parts[2] == "arc" and parts[1] in LANGUAGE_TAGS


static func probe_game_dir(dir_path: String) -> Dictionary:
	var root := dir_path.rstrip("/")
	var markers := PackedStringArray()
	for name: String in DirAccess.get_files_at(root):
		if not _bootstrap_name(name):
			continue
		var file := FileAccess.open(root.path_join(name), FileAccess.READ)
		if file == null:
			continue
		var magic := file.get_buffer(12).get_string_from_ascii()
		if magic.begins_with("BURIKO ARC20") or magic.begins_with("PackFile"):
			markers.append(name)
	# A direct tree-provider may not enumerate. Only claim a known marker
	# for preflight, while preserving the native descriptor admission gate.
	if markers.is_empty() and UrgalResourcePath.is_tree(root):
		var candidate := UrgalResourcePath.child(root, "system.arc")
		if not candidate.is_empty():
			var file := FileAccess.open(candidate, FileAccess.READ)
			if file != null:
				var magic := file.get_buffer(12).get_string_from_ascii()
				if magic.begins_with("BURIKO ARC20") or magic.begins_with("PackFile"):
					markers.append("system.arc")
	return {"matched": not markers.is_empty(), "confidence": 0.95 if not markers.is_empty() else 0.0,
		"game_id": "ethornell_title" if not markers.is_empty() else "", "title": "Ethornell / BGI",
		"details": {"family": ENGINE_ID, "markers": markers}}
