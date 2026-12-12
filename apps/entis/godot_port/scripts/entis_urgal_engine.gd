class_name UrgalEntisGlsEngine
extends UrgalEngine

## Cotopha / EntisGLS Engine Plugin (Urgal Core API v1.0) inside entis-gls-godot.
## Unifies NOA VFS, CSX VM, 1280x800 LayerCompositor, SampleAudioClock, and SaveSandbox
## while preserving 100% compatibility with existing adv_player.tscn & yzk_codec.

const CsxVmScript = preload("res://scripts/csx_vm.gd")
const DEFAULT_WIDTH := 1280
const DEFAULT_HEIGHT := 800

var noa_provider: NoaVFSProvider = null
var csx_vm: RefCounted = null
var detected_noa_files: PackedStringArray = PackedStringArray()
var detected_csx_files: PackedStringArray = PackedStringArray()
var has_yzk_codec: bool = false


func get_engine_id() -> String:
	return "entis_gls"


func get_engine_name() -> String:
	return "EntisGLS / Cotopha Engine (entis-gls-godot)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray([
		"Yosuga no Sora (ヨスガノソラ)",
		"Haruka na Sora (ハルカナソラ)",
	])


func probe_game_dir(dir_path: String) -> Dictionary:
	var base := dir_path.rstrip("/")
	var noas := PackedStringArray()
	var csxs := PackedStringArray()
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


func boot(p_game_dir: String) -> Error:
	game_dir = p_game_dir.rstrip("/")
	var probe := probe_game_dir(game_dir)
	detected_noa_files = probe["details"].get("noa_files", PackedStringArray())
	detected_csx_files = probe["details"].get("csx_files", PackedStringArray())
	has_yzk_codec = ClassDB.class_exists("YzkCodec") or ClassDB.class_exists("EntisCodec")

	noa_provider = NoaVFSProvider.new()
	noa_provider.mount_game_dir(game_dir)

	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0)
		vfs.mount_provider("noa", noa_provider, 20)

	if compositor != null:
		compositor.configure_resolution(DEFAULT_WIDTH, DEFAULT_HEIGHT)
	if audio_clock != null:
		audio_clock.configure(44100, 44100, 0.0)

	csx_vm = CsxVmScript.new()
	is_booted = true
	return OK


func get_runtime_status() -> Dictionary:
	var base := super.get_runtime_status()
	base["noa_count"] = detected_noa_files.size()
	base["csx_count"] = detected_csx_files.size()
	base["mounted_noas"] = noa_provider.mounted_archives if noa_provider != null else PackedStringArray()
	base["has_yzk_codec"] = has_yzk_codec
	base["resolution"] = Vector2i(DEFAULT_WIDTH, DEFAULT_HEIGHT)
	return base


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
