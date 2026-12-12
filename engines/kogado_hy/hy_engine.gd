class_name UrgalKogadoHyEngine
extends UrgalEngine

## Kogado Studio Hy Engine Plugin for Urgal (Core API v1.0).
## Supports Symphonic Rain (2004) and compatible HyPack v3 / SR01 titles.

var codec: Object = null
var vm: SR01ScriptVM = null
var stage: HyStageController = null
var musicu: HyMusicuController = null
var mounted_paks: PackedStringArray = PackedStringArray()


func get_engine_id() -> String:
	return "kogado_hy"


func get_engine_name() -> String:
	return "Kogado Hy Engine (Symphonic Rain)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray(["Symphonic Rain (シンフォニック＝レイン)"])


func probe_game_dir(dir_path: String) -> Dictionary:
	var base := dir_path.rstrip("/")
	var has_script_pak := FileAccess.file_exists(base + "/Script.pak")
	var has_sr_pak := FileAccess.file_exists(base + "/SR.pak")
	var has_song_dir := DirAccess.dir_exists_absolute(base + "/Song")
	var matched := has_script_pak and has_sr_pak
	var conf := 0.0
	if has_script_pak: conf += 0.45
	if has_sr_pak: conf += 0.45
	if has_song_dir: conf += 0.10
	return {
		"matched": matched,
		"confidence": conf,
		"game_id": "symphonic_rain",
		"title": "Symphonic Rain (Kogado Hy)",
		"details": {
			"Script.pak": has_script_pak,
			"SR.pak": has_sr_pak,
			"Song/": has_song_dir,
		},
	}


func boot(p_game_dir: String) -> Error:
	game_dir = p_game_dir.rstrip("/")
	codec = ClassDB.instantiate("UrgalHyCodec")
	if codec == null:
		return ERR_CANT_CREATE

	mounted_paks.clear()
	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0)
		for pak_pair in [
			["Script", "Script.pak"],
			["SR", "SR.pak"],
			["EvBG", "EvBG.pak"],
			["EvCG", "EvCG.pak"],
			["EvSE", "EvSE.pak"],
		]:
			var full_pak: String = game_dir + "/" + str(pak_pair[1])
			if FileAccess.file_exists(full_pak):
				var prov := HyPackVFSProvider.new()
				if prov.open(full_pak, codec):
					vfs.mount_provider(str(pak_pair[0]), prov, 20)
					mounted_paks.append(str(pak_pair[1]))

	if audio_clock != null:
		audio_clock.configure(44100, HyMusicuController.AUDIO_UNITS_PER_SEC, 0.0)

	stage = HyStageController.new()
	stage.configure(vfs, compositor)

	vm = SR01ScriptVM.new()
	musicu = HyMusicuController.new()

	# Load opening script scr0001 if available
	if vfs != null and vfs.exists("Script/scr0001"):
		var scr1 := vfs.read_bytes("Script/scr0001")
		vm.load_script(scr1)

	is_booted = true
	return OK


func load_song(song_code: String) -> bool:
	if codec == null or musicu == null:
		return false
	var pak_path := game_dir + "/Song/" + song_code + "/Song.pak"
	if not FileAccess.file_exists(pak_path):
		return false
	var meta: PackedByteArray = codec.call("hypack_read_entry", pak_path, "Song")
	var chart: PackedByteArray = codec.call("hypack_read_entry", pak_path, "song")
	return musicu.load_chart_bytes(chart, meta)


func tick(delta_sec: float) -> void:
	if not is_booted:
		return
	if audio_clock != null:
		audio_clock.advance_manual(delta_sec)


func get_runtime_status() -> Dictionary:
	var base := super.get_runtime_status()
	base["mounted_paks"] = mounted_paks
	base["vm_script_id"] = vm.script_id if vm != null else -1
	base["vm_strings"] = vm.strings.size() if vm != null else 0
	return base
