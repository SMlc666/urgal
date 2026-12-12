class_name SrTitleProfile
extends HyTitleProfile

## Symphonic Rain (2004, Kogado Studio) Title Profile.
## All values below are directly evidenced from SR.exe Ghidra decompilation:
##   - Da Capo entry alias: "a01" (&DAT_00583ead @ FUN_004206e4)
##   - Al Fine entry alias: "t01" (&DAT_00583eb1 @ FUN_00420814)
##   - Al Fine unlock global flag bit: 0x3C (60) (FUN_00442df4 -> FUN_00403bec(&DAT_005dcb84, 0x3c))
##   - Rhythm 0x7C parameter encoding: song_num = val % 100, mode = val / 100 (gamef_maint.c case 1)

const AL_FINE_UNLOCK_FLAG := 0x3C # 60


func get_game_id() -> String:
	return "symphonic_rain"


func get_title_name() -> String:
	return "Symphonic Rain (シンフォニック＝レイン)"


func matches_game_dir(game_dir: String, detected_paks: PackedStringArray) -> float:
	var has_script := false
	var has_sr := false
	for p in detected_paks:
		var pl := p.to_lower()
		if pl == "script.pak":
			has_script = true
		elif pl == "sr.pak":
			has_sr = true
	if has_script and has_sr:
		return 1.0 if DirAccess.dir_exists_absolute(game_dir.rstrip("/") + "/Song") else 0.90
	return 0.0


func get_archive_mounts() -> Array:
	return [
		["Script", "Script.pak"],
		["SR", "SR.pak"],
		["EvBG", "EvBG.pak"],
		["EvCG", "EvCG.pak"],
		["EvSE", "EvSE.pak"],
	]


func get_default_entry_scene() -> String:
	return "a01"


func get_side_entry_scene(side_id: String) -> String:
	match side_id.to_lower():
		"dacapo":
			return "a01"
		"alfine":
			return "t01"
	return ""


func is_side_unlocked(side_id: String, sys_global_flags: Dictionary) -> bool:
	if side_id.to_lower() == "alfine":
		return bool(sys_global_flags.get(AL_FINE_UNLOCK_FLAG, false))
	return true


func resolve_se_vfs_paths(se_id: int) -> PackedStringArray:
	return PackedStringArray([
		"EvSE/srse%03d" % se_id,
		"EvSE/srse%04d" % se_id,
	])


func resolve_bgm_file_path(game_dir: String, bgm_id: int) -> String:
	return game_dir.rstrip("/") + ("/BGM/Track%02d.bgm" % bgm_id)


func resolve_voice_pak_path(game_dir: String, voice_id: int, script_id: int) -> String:
	var pak_num := int(voice_id / 1000) if voice_id >= 1000 else maxi(1, script_id)
	return game_dir.rstrip("/") + ("/Voice/srev%03d.PAK" % pak_num)


func decode_rhythm_trigger(raw_song_param: int) -> Dictionary:
	## Exact SR.exe gamef_maint.c case 1: song_num = DAT_005ee874 % 100; mode = DAT_005ee874 / 100
	var song_num := raw_song_param % 100
	var mode := int(raw_song_param / 100)
	if song_num <= 0:
		return {"song_code": "", "mode": mode, "raw": raw_song_param}
	return {
		"song_code": "SR%02d" % song_num,
		"mode": mode,
		"raw": raw_song_param,
	}


func get_save_magic() -> String:
	return "SR10"
