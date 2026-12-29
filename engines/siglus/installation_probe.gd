extends RefCounted

## Filesystem layout only; never instantiate the engine or its renderer.

static func probe_game_dir(dir_path: String) -> Dictionary:
	var base := dir_path.rstrip("/")
	var family := ""
	var confidence := 0.0
	var markers := PackedStringArray()
	var root_files := _files_by_lowercase(base)
	for name in ["scene.pck", "gameexe.dat"]:
		var matched := String(root_files.get(name, ""))
		# The native host cannot open SAF yet, but report known layouts to
		# callers that use this probe and show the actual transport error.
		if matched.is_empty() and UrgalResourcePath.is_tree(base):
			var filename := "Scene.pck" if name == "scene.pck" else "Gameexe.dat"
			var uri := UrgalResourcePath.child(base, filename)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				matched = filename
		if not matched.is_empty():
			markers.append(matched)
	if not markers.is_empty():
		family = "siglus"
		confidence = 1.0 if markers.size() == 2 else 0.70
	elif root_files.has("uk2.cfg"):
		family = "uk2"
		confidence = 0.95
		markers.append(String(root_files["uk2.cfg"]))
	else:
		for name: String in root_files:
			var actual := String(root_files[name])
			if name.ends_with(".mes") and _first_bytes(base.path_join(actual), "<< UK2 TEXT Ver1.00 >>".length()).get_string_from_ascii() == "<< UK2 TEXT Ver1.00 >>":
				family = "uk2"
				confidence = 0.90
				markers.append(actual)
				break

	if family.is_empty() and root_files.has("gameexe.ini"):
		var ini := String(root_files["gameexe.ini"])
		var locations := _scenario_locations(base, ini)
		for item: Array in locations:
			var directory := String(item[0])
			var archive_name := String(item[1]).to_lower()
			var contents := _files_by_lowercase(directory)
			var archive := String(contents.get(archive_name, ""))
			if not archive.is_empty():
				family = _classify_seen_archive(directory.path_join(archive))
				if not family.is_empty():
					markers = PackedStringArray([ini, archive])
					break
			for name: String in contents:
				if not name.begins_with("seen") or not name.ends_with(".txt") or name.length() <= 8:
					continue
				var number := name.substr(4, name.length() - 8)
				if not number.is_valid_int() or number.contains("-") or number.contains("+"):
					continue
				var actual := String(contents[name])
				var head := _first_bytes(directory.path_join(actual), 5)
				if head.get_string_from_ascii() == "TPC32":
					family = "avg32"
				elif head.size() >= 4 and head.decode_u32(0) in [0x1d0, 0x1cc]:
					family = "reallive"
				if not family.is_empty():
					markers = PackedStringArray([ini, actual])
					break
			if not family.is_empty():
				break
		if not family.is_empty():
			confidence = 0.95

	var title := String({"siglus": "SiglusEngine Title", "reallive": "RealLive Title", "avg32": "AVG32 Title", "uk2": "UK2 Title"}.get(family, ""))
	return {
		"matched": not family.is_empty(),
		"confidence": confidence,
		"game_id": family + "_title" if not family.is_empty() else "",
		"title": title,
		"details": {"family": family, "markers": markers},
	}


static func _files_by_lowercase(path: String) -> Dictionary:
	var out: Dictionary = {}
	if path.is_empty() or UrgalResourcePath.is_saf(path):
		return out
	for file: String in DirAccess.get_files_at(path):
		var lower := file.to_lower()
		if not out.has(lower):
			out[lower] = file
	return out


static func _first_bytes(path: String, limit: int) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	return file.get_buffer(mini(file.get_length(), limit))


static func _scenario_locations(base: String, ini: String) -> Array:
	# Match the pinned upstream's explicit folder/archive preference, then
	# DAT and the root. Only scan validated relative config paths.
	var out: Array = []
	var dirs := DirAccess.get_directories_at(base)
	for raw in _first_bytes(base.path_join(ini), 65536).get_string_from_ascii().split("\n"):
		var line := raw.strip_edges()
		if not line.to_upper().begins_with("#FOLDNAME.TXT"):
			continue
		var fields := line.split('"', true, 4)
		if fields.size() >= 3:
			var folder := fields[1]
			var archive := fields[3] if fields.size() >= 5 and not fields[3].is_empty() else "SEEN.TXT"
			if UrgalResourcePath.is_safe_relative(archive) and not archive.contains("/") and not archive.contains("\\"):
				if UrgalResourcePath.is_safe_relative(folder):
					var dir := base.path_join(folder)
					if DirAccess.dir_exists_absolute(dir):
						out.append([dir, archive])
				out.append([base, archive])
		break
	for dir in dirs:
		if dir.to_lower() == "dat":
			out.append([base.path_join(dir), "SEEN.TXT"])
			break
	out.append([base, "SEEN.TXT"])
	return out


static func _classify_seen_archive(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 4:
		return ""
	if file.get_buffer(4).get_string_from_ascii() == "PACL":
		return "avg32"
	const REALLIVE_TOC_SIZE := 10000 * 8
	if file.get_length() < REALLIVE_TOC_SIZE:
		return ""
	file.seek(0)
	var toc := file.get_buffer(REALLIVE_TOC_SIZE)
	if toc.size() != REALLIVE_TOC_SIZE:
		return ""
	var valid := 0
	for i in range(0, REALLIVE_TOC_SIZE, 8):
		var offset := toc.decode_u32(i)
		var length := toc.decode_u32(i + 4)
		if offset == 0 or length < 4 or offset + length > file.get_length():
			continue
		file.seek(offset)
		if file.get_32() not in [0x1d0, 0x1cc]:
			return ""
		valid += 1
		if valid == 4:
			break
	return "reallive" if valid > 0 else ""
