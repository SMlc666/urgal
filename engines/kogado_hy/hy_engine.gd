class_name UrgalKogadoHyEngine
extends UrgalEngine

## Generic Kogado Studio Hy Engine Plugin for Urgal (Core API v1.0).
## Detects and mounts any HyPack v3 directory generically, parses binary Script/Scene
## index tables via HySceneTable, and delegates title-specific rules to HyTitleProfile
## (e.g., SrTitleProfile for Symphonic Rain).

var codec: Object = null
var profile: HyTitleProfile = null
var scene_table: HySceneTable = HySceneTable.new()
var dfm_forms: Dictionary = {}
var _dfm_rects_cache: Dictionary = {}
var vm: SR01ScriptVM = null
var stage: HyStageController = null
var musicu: HyMusicuController = null
var mounted_paks: PackedStringArray = PackedStringArray()


func get_engine_id() -> String:
	return "kogado_hy"


func get_engine_name() -> String:
	return "Kogado Hy Engine"


func get_supported_titles() -> PackedStringArray:
	var out := PackedStringArray()
	for p in _registered_profiles():
		out.append(p.get_title_name())
	out.append("Generic Kogado HyPack v3 Titles")
	return out


func _registered_profiles() -> Array[HyTitleProfile]:
	return [SrTitleProfile.new()]


static func _is_hypack_file(full_path: String) -> bool:
	var f := FileAccess.open(full_path, FileAccess.READ)
	if f == null:
		return false
	var hdr := f.get_buffer(6)
	f.close()
	return hdr.size() == 6 and hdr.get_string_from_ascii() == "HyPack"


static func _scan_hypack_files(dir_path: String) -> PackedStringArray:
	var found := PackedStringArray()
	if UrgalResourcePath.is_saf(dir_path):
		# SAF providers need not support directory enumeration. Only inspect
		# explicitly declared files, never the parent of a granted tree.
		for pair in SrTitleProfile.new().get_archive_mounts():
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


func _select_profile(dir_path: String, detected_paks: PackedStringArray) -> Dictionary:
	var best_profile: HyTitleProfile = HyTitleProfile.new()
	var best_conf := 0.0
	for candidate in _registered_profiles():
		var c := candidate.matches_game_dir(dir_path, detected_paks)
		if c > best_conf:
			best_conf = c
			best_profile = candidate
	if best_conf <= 0.0 and not detected_paks.is_empty():
		best_conf = 0.75
	return {"profile": best_profile, "confidence": best_conf}


func probe_game_dir(dir_path: String) -> Dictionary:
	var base := dir_path.rstrip("/")
	var detected_paks := _scan_hypack_files(base)
	var sel := _select_profile(base, detected_paks)
	var matched_profile: HyTitleProfile = sel["profile"]
	var conf: float = float(sel["confidence"])
	var matched := not detected_paks.is_empty() and conf > 0.0
	return {
		"matched": matched,
		"confidence": conf,
		"game_id": matched_profile.get_game_id(),
		"title": matched_profile.get_title_name(),
		"details": {
			"hypack_count": detected_paks.size(),
			"hypack_files": detected_paks,
		},
	}


var startup_patches: Array[UrgalPatchManifest] = []
var patch_boot_error := ""


func boot(p_game_dir: String) -> Error:
	var patches := startup_patches
	startup_patches = []
	patch_boot_error = ""
	game_dir = p_game_dir.rstrip("/")
	codec = ClassDB.instantiate("UrgalHyCodec")
	if codec == null:
		return ERR_CANT_CREATE

	var detected_paks := _scan_hypack_files(game_dir)
	var sel := _select_profile(game_dir, detected_paks)
	profile = sel["profile"]

	mounted_paks.clear()
	var mounted_lower: Dictionary = {}
	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0)
		# 1. Mount explicit profile archive aliases first
		for pak_pair in profile.get_archive_mounts():
			var mount_prefix := str(pak_pair[0])
			var pak_name := str(pak_pair[1])
			var full_pak := UrgalResourcePath.child(game_dir, pak_name)
			if FileAccess.file_exists(full_pak):
				var prov := HyPackVFSProvider.new()
				if prov.open(full_pak, codec):
					vfs.mount_provider(mount_prefix, prov, 20)
					mounted_paks.append(pak_name)
					mounted_lower[pak_name.to_lower()] = true
		# 2. Auto-mount any remaining HyPack v3 *.pak archives by stem
		for pak_name in detected_paks:
			if mounted_lower.has(pak_name.to_lower()):
				continue
			var stem := pak_name.get_basename()
			var full_pak := UrgalResourcePath.child(game_dir, pak_name)
			var prov := HyPackVFSProvider.new()
			if prov.open(full_pak, codec):
				vfs.mount_provider(stem, prov, 15)
				mounted_paks.append(pak_name)
				mounted_lower[pak_name.to_lower()] = true

	# Overlay paths in the shared VFS must be installed before loading Scene
	# or the entry script and before the player binds/presents title assets.
	for patch in patches:
		if not patch.archive_overlays.is_empty():
			patch_boot_error = "Hy patch '%s' needs archive-entry support; use a loose virtual overlay for now." % patch.id
			return ERR_UNAVAILABLE
		if not patch.font_map.is_empty() or not patch.nls_override.is_empty() or not patch.save_profile.is_empty():
			patch_boot_error = "Hy patch '%s' requests settings not yet consumed by the player." % patch.id
			return ERR_UNAVAILABLE
		var result := patch.apply_to_vfs(vfs, "kogado_hy")
		if not bool(result["ok"]):
			patch_boot_error = "Hy patch '%s': %s" % [patch.id, String(result["error"])]
			return ERR_INVALID_DATA

	scene_table.clear()
	if vfs != null and vfs.exists("Script/Scene"):
		scene_table.parse_bytes(vfs.read_bytes("Script/Scene"))

	# Generic TPF0 DFM form discovery from any *.exe in game_dir (never hardcodes SR.exe)
	dfm_forms.clear()
	_dfm_rects_cache.clear()
	var exe_da := DirAccess.open(game_dir) if not UrgalResourcePath.is_saf(game_dir) else null
	if UrgalResourcePath.is_tree(game_dir) and profile is SrTitleProfile:
		dfm_forms = SrTitleProfile.mobile_forms(game_dir)
		if dfm_forms.is_empty():
			return ERR_FILE_CORRUPT
	if exe_da != null:
		exe_da.list_dir_begin()
		while true:
			var fn := exe_da.get_next()
			if fn.is_empty():
				break
			if not exe_da.current_is_dir() and fn.to_lower().ends_with(".exe"):
				var found_forms := HyDfmLoader.scan_executable(game_dir + "/" + fn)
				for fk in found_forms.keys():
					dfm_forms[fk] = found_forms[fk]
		exe_da.list_dir_end()

	if audio_clock != null:
		audio_clock.configure(44100, HyMusicuController.AUDIO_UNITS_PER_SEC, 0.0)

	stage = HyStageController.new()
	stage.configure(vfs, compositor)

	vm = SR01ScriptVM.new()
	musicu = HyMusicuController.new()

	# Load default entry scene via HyTitleProfile + HySceneTable (never hardcoded)
	var entry_alias := profile.get_default_entry_scene()
	if entry_alias.is_empty() and not scene_table.entries_ordered.is_empty():
		entry_alias = String(scene_table.entries_ordered[0].get("alias", ""))
	if not entry_alias.is_empty():
		load_scene(entry_alias)

	is_booted = true
	return OK


func resolve_scene(alias_or_script: String) -> Dictionary:
	var key := alias_or_script.strip_edges()
	if key.is_empty():
		return {}
	var rec := scene_table.resolve(key)
	if not rec.is_empty():
		return rec
	if vfs != null and vfs.exists("Script/" + key):
		return {
			"alias": key,
			"script_id": 0,
			"script_file": key,
			"start_pc": 0,
			"month": 0,
			"day": 0,
			"hour": -1,
			"minute": -1,
		}
	return {}


func can_enter_scene(alias: String) -> bool:
	# Probe only the script selected by the same scene table as load_scene.
	# The live VM already holds the default route; never replace it or step
	# instructions merely to check that the other route can be loaded.
	var rec := resolve_scene(alias)
	var script := String(rec.get("script_file", ""))
	if script.is_empty() or vfs == null or vm == null:
		return false
	var candidate := vm
	if alias != vm.current_scene_alias:
		var raw := vfs.read_bytes("Script/" + script, 4 * 1024 * 1024)
		if raw.size() < 52 or raw.decode_u32(28) + raw.decode_u32(32) > raw.size() \
				or raw.decode_u32(36) > 65536 or raw.decode_u32(48) > 65536:
			return false
		candidate = SR01ScriptVM.new()
		if not candidate.load_script(raw):
			return false
	var start := int(rec.get("start_pc", 0))
	if start == 0 and not candidate.functions.is_empty():
		start = int(candidate.functions[0].entry_pc)
	return not candidate.functions.is_empty() and start >= 0 and start + 2 <= candidate.code.size()


func load_scene(alias_or_script: String) -> Dictionary:
	if vfs == null or vm == null:
		return {}
	var rec := resolve_scene(alias_or_script)
	if rec.is_empty():
		return {}
	var script_file := String(rec.get("script_file", ""))
	if script_file.is_empty() or not vfs.exists("Script/" + script_file):
		return {}
	var raw := vfs.read_bytes("Script/" + script_file)
	if not vm.load_script(raw):
		return {}
	vm.script_source = vfs
	vm.current_scene_alias = String(rec.get("alias", script_file))
	var start_pc := int(rec.get("start_pc", 0))
	if start_pc > 0 and start_pc < vm.code.size():
		vm.pc = start_pc
	var m := int(rec.get("month", 0))
	var d := int(rec.get("day", 0))
	if m > 0 and d > 0:
		vm.date_month = m
		vm.date_day = d
	var h := int(rec.get("hour", -1))
	var mn := int(rec.get("minute", -1))
	if m > 0 and d > 0 and h >= 0 and mn >= 0:
		vm.set_calendar_time(h,mn)
	vm.calendar_limit = rec.get("calendar_limit",Vector4i.ZERO)
	return rec


func song_archive_path(song_code: String, mode: int = 0) -> String:
	var name := profile.rhythm_archive_name(mode) if profile != null else ("Song.pak" if mode == 0 else "")
	if song_code.is_empty() or name.is_empty():
		return ""
	return UrgalResourcePath.child(game_dir, "Song/%s/%s" % [song_code, name])


func load_song(song_code: String) -> bool:
	return load_song_archive(song_archive_path(song_code))


func load_song_archive(pak_path: String) -> bool:
	if codec == null or musicu == null or pak_path.is_empty() or not FileAccess.file_exists(pak_path):
		return false
	var meta: PackedByteArray = codec.call("hypack_read_entry", pak_path, "Song")
	var chart: PackedByteArray = codec.call("hypack_read_entry", pak_path, "song")
	return musicu.load_chart_bytes(chart, meta)


func tick(delta_sec: float) -> void:
	if not is_booted:
		return
	if audio_clock != null:
		audio_clock.advance_manual(delta_sec)


func get_dfm_form(form_class: String) -> Dictionary:
	return dfm_forms.get(form_class, {})


func get_dfm_component_rects(form_class: String) -> Dictionary:
	if not _dfm_rects_cache.has(form_class):
		var form := get_dfm_form(form_class)
		_dfm_rects_cache[form_class] = HyDfmLoader.extract_component_rects(form) if not form.is_empty() else {}
	return _dfm_rects_cache[form_class]


func get_dfm_component_rect(form_class: String, comp_name: String) -> Rect2i:
	var rects := get_dfm_component_rects(form_class)
	if rects.has(comp_name):
		return rects[comp_name].get("rect", Rect2i())
	return Rect2i()


func get_runtime_status() -> Dictionary:
	var base := super.get_runtime_status()
	base["game_id"] = profile.get_game_id() if profile != null else "generic_kogado_hy"
	base["mounted_paks"] = mounted_paks
	base["scene_table_entries"] = scene_table.size()
	base["dfm_forms_loaded"] = dfm_forms.size()
	base["vm_script_id"] = vm.script_id if vm != null else -1
	base["vm_strings"] = vm.strings.size() if vm != null else 0
	return base
