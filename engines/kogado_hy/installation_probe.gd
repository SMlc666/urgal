extends RefCounted

## Built-in Hy install data. Runtime profiles and the registry use this
## same matcher and SAF archive names without loading the title VM.
const GENERIC_ID := "generic_kogado_hy"
const GENERIC_TITLE := "Generic Kogado Hy Title"
const SR_ID := "symphonic_rain"
const SR_TITLE := "Symphonic Rain (シンフォニック＝レイン)"


static func probe_game_dir(dir_path: String) -> Dictionary:
	var base := dir_path.rstrip("/")
	var paks := scan_hypack_files(base)
	var confidence := sr_confidence(base, paks)
	if confidence > 0.0:
		return describe(paks, SR_ID, SR_TITLE, confidence)
	return describe(paks, GENERIC_ID, GENERIC_TITLE, 0.0 if paks.is_empty() else 0.75)


static func describe(paks: PackedStringArray, game_id: String, title: String, confidence: float) -> Dictionary:
	return {
		"matched": not paks.is_empty() and confidence > 0.0,
		"confidence": confidence,
		"game_id": game_id,
		"title": title,
		"details": {"hypack_count": paks.size(), "hypack_files": paks},
	}


static func sr_confidence(game_dir: String, detected_paks: PackedStringArray) -> float:
	var has_script := false
	var has_sr := false
	for p in detected_paks:
		var pl := p.to_lower()
		if pl == "script.pak":
			has_script = true
		elif pl == "sr.pak":
			has_sr = true
	if has_script and has_sr:
		return 1.0 if UrgalResourcePath.is_tree(game_dir) or DirAccess.dir_exists_absolute(game_dir.rstrip("/") + "/Song") else 0.90
	return 0.0


static func sr_archive_mounts() -> Array:
	return [
		["Script", "Script.pak"],
		["SR", "SR.pak"],
		["EvBG", "EvBG.pak"],
		["EvCG", "EvCG.pak"],
		["EvSE", "EvSE.pak"],
	]


static func _is_hypack_file(full_path: String) -> bool:
	var f := FileAccess.open(full_path, FileAccess.READ)
	if f == null:
		return false
	var hdr := f.get_buffer(6)
	f.close()
	return hdr.size() == 6 and hdr.get_string_from_ascii() == "HyPack"


static func scan_hypack_files(dir_path: String) -> PackedStringArray:
	var found := PackedStringArray()
	if UrgalResourcePath.is_saf(dir_path):
		# SAF providers need not support directory enumeration. Only inspect
		# explicitly declared files, never the parent of a granted tree.
		for pair in sr_archive_mounts():
			if _is_hypack_file(UrgalResourcePath.child(dir_path, pair[1])):
				found.append(pair[1])
		return found
	var da := DirAccess.open(dir_path)
	if da == null:
		return found
	da.list_dir_begin()
	while true:
		var name := da.get_next()
		if name.is_empty():
			break
		if da.current_is_dir():
			continue
		if name.to_lower().ends_with(".pak"):
			if _is_hypack_file(dir_path.rstrip("/") + "/" + name):
				found.append(name)
	da.list_dir_end()
	found.sort()
	return found
