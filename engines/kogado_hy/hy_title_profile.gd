class_name HyTitleProfile
extends RefCounted

## Abstract Title Profile contract separating Title-Specific rules/resources
## from the generic Kogado Hy Engine Core.
## Subclasses (e.g., SrTitleProfile) supply title-specific archive aliases,
## entry scene aliases, unlock flag rules, voice/SE archive templates, and song mapping.


const InstallationProbe := preload("res://engines/kogado_hy/installation_probe.gd")
const WaitPage := preload("res://engines/kogado_hy/hy_wait_page.gd")
const TraceControls := preload("res://engines/kogado_hy/hy_component_tree.gd")

# Default profiles preserve the legacy stage path. A concrete profile can
# opt in to a blocking uniform blend or resolve the whole stage descriptor.
func stage_fade_ticks(_selector: int) -> int:
	return 0


func stage_transition(selector: int) -> HyStageTransition:
	var ticks := stage_fade_ticks(selector)
	if ticks > 0:
		return HyStageTransition.new(HyStageTransition.Paint.UNIFORM, -1, ticks)
	return HyStageTransition.legacy(selector)


# Only a profile with an exact authored identity may advance a prefix under Wait.
func cold_wait_entry_source(_alias: String, _pc: int, _id: int, _digest: PackedByteArray) -> bool:
	return false


func cold_wait_entry_calendar(_alias: String, _entry_pc: int, _wait_pc: int, _bg: int, _selector: int) -> bool:
	return false


# Optional authored meaning for a settled, already submitted AVG checkpoint.
func runtime_trace_dialogue_style(_vm: SR01ScriptVM, _tree: TraceControls, _authored: bool) -> String:
	return ""


func title_wait_page() -> WaitPage:
	return null


# An empty path keeps titles without a profile-assigned menu soundtrack silent.
func title_bgm_path(_game_dir: String) -> String:
	return ""


# An empty rule keeps the existing direct title return. A concrete
# profile may opt in to the supervisor Wait0 -> authored rule lifecycle.
func title_return_rule() -> String:
	return ""


# Local Ranking may have a distinct supervisor entry wipe.
func ranking_entry_rule() -> String:
	return ""


# Only authored Title Free Play entry may opt in, not restore/retry callers.
func free_play_entry_rule() -> String:
	return ""


func get_game_id() -> String:
	return InstallationProbe.GENERIC_ID


func get_title_name() -> String:
	return InstallationProbe.GENERIC_TITLE


func matches_game_dir(_game_dir: String, _detected_paks: PackedStringArray) -> float:
	return 0.0


func get_archive_mounts() -> Array:
	## Optional explicit [mount_prefix, filename] pairs. Empty = auto-mount all *.pak by stem.
	return []


func get_default_entry_scene() -> String:
	return ""


func get_side_entry_scene(_side_id: String) -> String:
	return get_default_entry_scene()


func is_side_unlocked(_side_id: String, _sys_global_flags: Dictionary) -> bool:
	return true


func should_show_title_side_selector(_sys_global_flags: Dictionary) -> bool:
	return true


func is_title_music_visible(_sys_global_flags: Dictionary) -> bool:
	return true


func resolve_rain_pair(_id: int) -> PackedStringArray:
	return PackedStringArray()


## Optional authored UI cue, independent of script numeric sound IDs.
func ui_se_path(_event: String, _control: String) -> String:
	return ""


func resolve_se_vfs_paths(se_id: int) -> PackedStringArray:
	return PackedStringArray([
		"EvSE/%03d" % se_id,
		"EvSE/%04d" % se_id,
	])


func resolve_bgm_file_path(game_dir: String, bgm_id: int) -> String:
	return UrgalResourcePath.child(game_dir, "BGM/Track%02d.bgm" % bgm_id)


func resolve_voice_pak_path(_game_dir: String, _voice_id: int, _script_id: int) -> String:
	return ""


func free_play_songs(_game_dir: String, _unlocked: Array[int]) -> PackedStringArray:
	return PackedStringArray()


func decode_rhythm_trigger(raw_song_param: int) -> Dictionary:
	## Decodes VM rhythm opcode parameter into {song_code, mode}.
	return {"song_code": "", "mode": 0, "raw": raw_song_param}


func rhythm_archive_name(mode: int) -> String:
	return "Song.pak" if mode == 0 else ""


func get_save_magic() -> String:
	return ""
