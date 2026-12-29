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


static func _bootstrap_magic(file: FileAccess) -> bool:
	if file == null:
		return false
	var magic := file.get_buffer(12).get_string_from_ascii()
	file.close()
	return magic.begins_with("BURIKO ARC20") or magic.begins_with("PackFile")


static func provider_markers(provider: RefCounted) -> PackedStringArray:
	var markers := PackedStringArray()
	var entries: Variant = provider.vfs_read_dir("")
	if not entries is Array or entries.size() % 2 != 0:
		return markers
	for index in range(0, entries.size(), 2):
		if entries[index] != 1 or not entries[index + 1] is String or not _bootstrap_name(entries[index + 1]):
			continue
		var file: Variant = provider.vfs_open(entries[index + 1])
		if file is FileAccess and _bootstrap_magic(file):
			markers.append(entries[index + 1])
	return markers


static func _detection(markers: PackedStringArray) -> Dictionary:
	return {"matched": not markers.is_empty(), "confidence": 0.95 if not markers.is_empty() else 0.0,
		"game_id": "ethornell_title" if not markers.is_empty() else "", "title": "Ethornell / BGI",
		"details": {"family": ENGINE_ID, "markers": markers}}


static func probe_game_dir(dir_path: String) -> Dictionary:
	var root := dir_path if UrgalResourcePath.is_saf(dir_path) else dir_path.rstrip("/")
	if UrgalResourcePath.is_tree(root) and OS.has_feature("android") and OS.get_thread_caller_id() == OS.get_main_thread_id():
		var delegated := UrgalNativeCoreSupport.document_read_provider(root)
		if delegated.ok:
			return _detection(provider_markers(delegated.provider))
		if delegated.code != "EACCES":
			return _detection(PackedStringArray())
	var markers := PackedStringArray()
	for name: String in DirAccess.get_files_at(root):
		if _bootstrap_name(name) and _bootstrap_magic(FileAccess.open(UrgalResourcePath.child(root, name), FileAccess.READ)):
			markers.append(name)
	# The mobile shelf may recognize a selected tree before its grant has
	# been persisted. Only known bootstrap names, never a native boot fallback.
	if markers.is_empty() and UrgalResourcePath.is_tree(root):
		var candidates: Array[String] = ["system.arc"]
		for tag: String in LANGUAGE_TAGS:
			candidates.append("system.%s.arc" % tag)
		for name: String in candidates:
			var candidate := UrgalResourcePath.child(root, name)
			if not candidate.is_empty() and _bootstrap_magic(FileAccess.open(candidate, FileAccess.READ)):
				markers.append(name)
	return _detection(markers)
