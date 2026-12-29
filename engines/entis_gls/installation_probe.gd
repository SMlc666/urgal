extends RefCounted

const Profile := preload("res://engines/entis_gls/profiles/yosuga_profile.gd")


static func probe_game_dir(dir_path: String) -> Dictionary:
	var base := Profile.select_root(dir_path)
	var noas := PackedStringArray()
	var csxs := PackedStringArray()
	if UrgalResourcePath.is_saf(base):
		for candidate: String in Profile.NOA_MEMBERS:
			var uri := UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				noas.append(candidate)
		var entry := Profile.find_script(base)
		if not entry.is_empty():
			csxs.append(UrgalResourcePath.logical_path(entry))
	else:
		_scan_dir(base, noas, csxs)
		_scan_dir(base + "/system", noas, csxs)

	var matched := (noas.size() > 0) or (csxs.size() > 0)
	var conf := 0.0
	if noas.size() > 0:
		conf += 0.65
	if csxs.size() > 0:
		conf += 0.35
	return {
		"matched": matched,
		"confidence": minf(1.0, conf),
		"game_id": "entis_gls_title",
		"title": "EntisGLS / Cotopha Title",
		"details": {
			"noa_count": noas.size(),
			"csx_count": csxs.size(),
			"noa_files": noas,
			"csx_files": csxs,
		},
	}


static func _scan_dir(dir_path: String, noas: PackedStringArray, csxs: PackedStringArray) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	while true:
		var fn := d.get_next()
		if fn == "":
			break
		if d.current_is_dir():
			continue
		var low := fn.to_lower()
		if low.ends_with(".noa"):
			noas.append(fn)
		elif low.ends_with(".csx"):
			csxs.append(fn)
	d.list_dir_end()
