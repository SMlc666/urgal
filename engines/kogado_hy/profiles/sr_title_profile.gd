class_name SrTitleProfile
extends HyTitleProfile

const StageHalo := preload("res://engines/kogado_hy/sr_halo_transition.gd")

## Symphonic Rain (2004, Kogado Studio) Title Profile.
## All values below are directly evidenced from SR.exe Ghidra decompilation:
##   - Da Capo entry alias: "a01" (&DAT_00583ead @ FUN_004206e4)
##   - Al Fine entry alias: "t01" (&DAT_00583eb1 @ FUN_00420814)
##   - Title Music visibility: FUN_00442df4 uses global flag 0x3C to set BtnMusic visible
##   - Rhythm 0x7C parameter encoding: song_num = val % 100, mode = val / 100 (gamef_maint.c case 1)

# Al Fine is a choice on SideWin. Its own ending can set the Music
# visibility bit, so requiring Music to start that side is circular.
const FORM_SOURCE := "SR.exe"
const PeForms := preload("res://engines/kogado_hy/hy_pe_forms.gd")
const TitlePanels := preload("res://engines/kogado_hy/profiles/sr_title_panels.gd")
const TITLE_MUSIC_VISIBLE_FLAG := 0x3C
const TITLE_SIDE_SELECTOR_FLAG := 0x3D
const A01_IMAGE_SHA := "ac7b07850037480e80204287116ce5bbb35fd7590479c801149d474ca7f3da09"


# SR.exe 448196..448318 filters before navigation, not just before PLAY.
# The 20 one-based SRSys slots are not positions in the installed pack list.
func free_play_songs(game_dir: String, unlocked: Array[int]) -> PackedStringArray:
	var songs := PackedStringArray()
	for id in range(1, 21):
		if unlocked.has(id):
			var code := "SR%02d" % id
			if _has_song_pack(game_dir, code):
				songs.append(code)
	return songs


func _has_song_pack(game_dir: String, code: String) -> bool:
	return not game_dir.is_empty() and FileAccess.file_exists(UrgalResourcePath.child(game_dir, "Song/%s/Song.pak" % code))


# StageUnit selector 42B448 is distinct from the supervisor's 41F39C.
# Selector 0 commits without an effect; unrecognized nonzero operands,
# including the authored 206, use the ordinary kernel-0 blend.
func stage_transition(selector: int) -> HyStageTransition:
	match selector:
		-1:
			# Host-internal no-effect sentinel; not an authored SR operand.
			return HyStageTransition.new(HyStageTransition.Paint.CUT)
		0:
			return HyStageTransition.new(HyStageTransition.Paint.CUT)
		2:
			return HyStageTransition.new(HyStageTransition.Paint.UNIFORM, 1, 16)
		8, 9, 10, 11:
			return HyStageTransition.new(HyStageTransition.Paint.UNSUPPORTED, selector - 5)
		12:
			return HyStageTransition.new(HyStageTransition.Paint.UNSUPPORTED, 7)
		13:
			return HyStageTransition.new(HyStageTransition.Paint.UNSUPPORTED, 9)
		14:
			# Native 40F814 Water table order in the SR archive.
			return HyStageTransition.new(HyStageTransition.Paint.WATER, 11, HyStageWater.TERMINAL, "",
				PackedStringArray(["SR/WaterDistTbl", "SR/WaterSinTbl", "SR/WaterMultiTbl"]), true)
		15:
			# 410140 binds six exact bitmap names; 412378 owns 37 draw phases.
			return HyStageTransition.new(HyStageTransition.Paint.HALO, 12, StageHalo.END_PHASE, "",
				PackedStringArray(StageHalo.RESOURCE_NAMES), true)
		21:
			# StripesB uses its dedicated saturating 0..511 operator.
			return HyStageTransition.new(HyStageTransition.Paint.RULE, 13, 32,
				HyOriginalLayout.get_fade_mask_path(9))
	var mask_index := -1
	if selector >= 4 and selector <= 7:
		mask_index = selector - 2 if selector < 6 else selector - 6
	elif selector >= 16 and selector <= 28:
		mask_index = selector - 12
	if mask_index >= 0:
		return HyStageTransition.new(HyStageTransition.Paint.RULE, 14, 32,
			HyOriginalLayout.get_fade_mask_path(mask_index))
	return HyStageTransition.new(HyStageTransition.Paint.UNIFORM, 0, 32)


func stage_fade_ticks(selector: int) -> int:
	return stage_transition(selector).ticks


func cold_wait_entry_source(alias: String, pc: int, id: int, digest: PackedByteArray) -> bool:
	# Native 420744 → 43593F → 426770 → 427920 starts this prefix before the Wait departure.
	return (alias == get_default_entry_scene() and pc == 22 and id == 1
		and digest.hex_encode() == A01_IMAGE_SHA)


func cold_wait_entry_calendar(alias: String, entry_pc: int, wait_pc: int, bg: int, selector: int) -> bool:
	# Fresh A01 presteps from the hidden BG999 calendar to BG2360 while
	# the supervisor still owns Wait (420989). Do not infer any other Stage path.
	return alias == get_default_entry_scene() and entry_pc == 22 and wait_pc == 56 and bg == 2360 and selector == 3


func runtime_trace_dialogue_style(vm: SR01ScriptVM, tree: TraceControls, authored: bool) -> String:
	if not authored or not vm.message_visible:
		return ""
	var prefix := "Novel" if vm.novel_mode else "Mes"
	if tree.visible(prefix + "Win") and tree.visible(prefix + "Text") and tree.visible(prefix + "Wait"):
		return "novel" if vm.novel_mode else "message"
	return ""


func title_wait_page() -> WaitPage:
	return preload("res://engines/kogado_hy/profiles/sr_wait_page.gd").new()


func ranking_entry_rule() -> String:
	# 422852 supervisor selector 23 -> 41F6B5 / kernel 14.
	return "SR/FadeMask10_StripesN.bmp"


func free_play_entry_rule() -> String:
	# 422560 -> 41F908, supervisor selector 27 -> 41F7A1 / kernel 14.
	# StageUnit's Windmill selector and PLAY's Swirl use different routes.
	return "SR/FadeMask14_Windmill.bmp"


func title_return_rule() -> String:
	# 41FE9E selector 29 -> 41F811 / literal 583AC3.
	return "SR/FadeMask16_Noise.bmp"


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
		return 1.0 if UrgalResourcePath.is_tree(game_dir) or DirAccess.dir_exists_absolute(game_dir.rstrip("/") + "/Song") else 0.90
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
		return should_show_title_side_selector(sys_global_flags)
	return true


func should_show_title_side_selector(sys_global_flags: Dictionary) -> bool:
	# SR.exe BtnStartClick at 0x00442EA8 posts event 0 (direct a01)
	# when this flag is clear, otherwise event 3 (show SideWin).
	return bool(sys_global_flags.get(TITLE_SIDE_SELECTOR_FLAG, false))


func is_title_music_visible(sys_global_flags: Dictionary) -> bool:
	return bool(sys_global_flags.get(TITLE_MUSIC_VISIBLE_FLAG, false))


func resolve_rain_pair(_id: int) -> PackedStringArray:
	if _id < 0 or _id > 9:
		return PackedStringArray()
	return PackedStringArray(["SR/rain%02dL" % (_id + 1), "SR/rain%02dR" % (_id + 1)])


## SR.exe named system sounds. The semantic hooks resolve only observed
## controls; an unbound/hypothetical action cannot inherit a default click.
func ui_se_path(event: String, control: String) -> String:
	var sample := ""
	match event:
		"title_enter":
			if control in ["BtnMouseEnter", "SideBtnMouseEnter"]:
				sample = "SysSERain02"
		"title_activate":
			if control in ["start", "load", "album", "music", "free_play", "config", "ranking"]:
				sample = "SysSERain03"
			elif control == "exit":
				sample = "SysSEPage"
		"title_side_activate":
			if control in ["dacapo", "alfine"]:
				sample = "SysSERain03"
		"title_cancel":
			if control in ["side", "exit"]:
				sample = "SysSEPage"
		"menu_enter":
			sample = "SysSERain02"
		"menu_activate":
			sample = "SysSERain01"
		"slot_press":
			sample = "SysSEClick04"
		"slot_activate":
			if control in ["action", "close"]:
				sample = "SysSEClick05"
		"config_activate":
			if control in ["sys_default", "adv_default", "music_default", "cfg_exit"]:
				sample = "SysSEClick06"
			elif control in ["fps_nosync", "fps_normal", "fps_30", "fx_normal", "fx_simple",
					"place_on", "place_off", "auto_adv_on", "auto_adv_off", "auto_free_on",
					"auto_free_off", "rank_easy", "rank_normal", "rank_hard", "word_normal",
					"word_hiqual", "word_off", "anime_on", "anime_off", "timing_sound", "timing_timer"]:
				sample = "SysSEClick03"
		"song_select_activate":
			if control in ["back", "next"]:
				sample = "SysSEPage"
			elif control == "play":
				sample = "SysSERain03"
			elif control == "exit":
				sample = "SysSERain04"
		"ranking_activate":
			if control in ["easy", "normal", "hard", "back", "next"]:
				sample = "SysSEPage"
			elif control == "exit":
				sample = "SysSEClick05"
		"gallery_activate":
			if control == "exit":
				sample = "SysSERain04"
	return "" if sample.is_empty() else "SR/" + sample + ".adp"


func resolve_se_vfs_paths(se_id: int) -> PackedStringArray:
	return PackedStringArray([
		"EvSE/srse%03d" % se_id,
		"EvSE/srse%04d" % se_id,
	])


func title_bgm_path(game_dir: String) -> String:
	# 41FE84..41FE8F: track 14, loop=true, fade previous=true.
	return resolve_bgm_file_path(game_dir, 14)


func resolve_bgm_file_path(game_dir: String, bgm_id: int) -> String:
	return UrgalResourcePath.child(game_dir, "BGM/Track%02d.bgm" % bgm_id)


func resolve_voice_pak_path(game_dir: String, voice_id: int, script_id: int) -> String:
	var pak_num := int(voice_id / 1000) if voice_id >= 1000 else maxi(1, script_id)
	return UrgalResourcePath.child(game_dir, "Voice/srev%03d.PAK" % pak_num)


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


func rhythm_archive_name(mode: int) -> String:
	# 420BF4 splits the script operand; 421D36 passes mode+1.
	# 43A9F4..43AC11 selects the pack used for the chart and Anime/BGPIC.
	match mode:
		0: return "Song.pak"
		1: return "Event.pak"
		2: return "Event2.pak"
		3: return "Event3.pak"
		4: return "Event4.pak"
		_: return ""


func get_save_magic() -> String:
	return "SR10"

# The mobile import must not accept an unrelated PE or fall back to the
# default title when its embedded form is missing/incomplete. Use the same
# runtime callback vocabulary without loading game art on the probe worker.
static func mobile_forms(root: String) -> Dictionary:
	var forms := PeForms.read_forms(UrgalResourcePath.child(root, FORM_SOURCE))
	var no_art := func(_path: String) -> UrgalSurface: return null
	if not forms.has("TTitleMenu") or not TitlePanels.new().bind(forms.TTitleMenu, "", no_art, Callable()):
		return {}
	return forms
