class_name UrgalEntisGlsEngine
extends UrgalEngine

## Cotopha / EntisGLS Engine #2 Adapter for Urgal (Core API v1.0, Pure HAL).
## Bridges SMlc666/entis-gls-godot (NOA archive, CSX VM, ERI/MEI/MIO)
## into Urgal's unified SAF-aware VFS, 1280x800 UrgalFramebuffer/UrgalSurface,
## SampleAudioClock, InputBus, and SaveSandbox — with zero self-implemented game UI.

const PLAYER_PATH := "res://engines/entis_gls/generated/hosted_player.gd"
var _player: Control = null

const DEFAULT_WIDTH := 1280
const DEFAULT_HEIGHT := 800

var framebuffer: UrgalFramebuffer = null
var detected_noa_files: PackedStringArray = PackedStringArray()
var detected_csx_files: PackedStringArray = PackedStringArray()
var has_yzk_codec: bool = false


func get_engine_id() -> String:
	return "entis_gls"


func get_engine_name() -> String:
	return "EntisGLS / Cotopha Engine (entis-gls-godot)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray(["Yosuga no Sora (ヨスガノソラ)", "Haruka na Sora (ハルカナソラ)"])


func bind_framebuffer(p_fb: UrgalFramebuffer) -> void:
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(DEFAULT_WIDTH, DEFAULT_HEIGHT)


static func _game_root(dir_path: String) -> String:
	var base := dir_path.rstrip("/")
	# Mirror standalone AdvPlayer for an explicitly selected system/yosuga.csx
	# folder. Never move above a SAF grant or an unrelated directory.
	if not UrgalResourcePath.is_saf(base) and base.get_file() == "system" \
			and FileAccess.file_exists(base.path_join("yosuga.csx")) \
			and not FileAccess.file_exists(base.path_join("system/yosuga.csx")):
		var parent := base.get_base_dir()
		return "." if parent.is_empty() else parent
	return base


func probe_game_dir(dir_path: String) -> Dictionary:
	var base := _game_root(dir_path)
	var noas := PackedStringArray()
	var csxs := PackedStringArray()
	if UrgalResourcePath.is_saf(base):
		for candidate in ["data1.noa", "data2.noa", "sound.noa", "voice.noa",
				"system/frame.noa", "system/option.noa", "system/title.noa", "system/system.noa", "system.noa"]:
			var uri := UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				noas.append(candidate)
		for candidate in ["system/yosuga.csx", "yosuga.csx"]:
			var uri := UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				csxs.append(candidate)
				break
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


func boot(p_game_dir: String) -> Error:
	if is_instance_valid(_player):
		return ERR_ALREADY_IN_USE
	game_dir = _game_root(p_game_dir)
	var probe := probe_game_dir(game_dir)
	detected_noa_files = probe["details"].get("noa_files", PackedStringArray())
	detected_csx_files = probe["details"].get("csx_files", PackedStringArray())
	has_yzk_codec = ClassDB.class_exists("YzkCodec")

	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0)
	if framebuffer != null:
		framebuffer.configure(DEFAULT_WIDTH, DEFAULT_HEIGHT)
	if compositor != null:
		compositor.configure_resolution(DEFAULT_WIDTH, DEFAULT_HEIGHT)
	if audio_clock != null:
		audio_clock.configure(44100, 44100, 0.0)

	is_booted = true
	return OK


func attach_player(parent: Control) -> Error:
	if not is_booted or not is_instance_valid(parent) or not parent.is_inside_tree():
		return ERR_UNCONFIGURED
	if is_instance_valid(_player):
		return ERR_ALREADY_IN_USE
	# Only the unified picker owns this app's tree. Standalone AdvPlayer
	# still uses its own picker and launch lifecycle.
	if OS.has_feature("android") or UrgalResourcePath.is_saf(game_dir):
		if not OS.has_feature("android") or not UrgalResourcePath.is_tree(game_dir):
			return ERR_UNAVAILABLE
		if not ClassDB.class_exists("YzkCodec"):
			return ERR_UNCONFIGURED
	if not ResourceLoader.exists(PLAYER_PATH):
		return ERR_UNAVAILABLE
	var script_found := false
	for relative in ["system/yosuga.csx", "yosuga.csx"]:
		var path := UrgalResourcePath.child(game_dir, relative)
		if not path.is_empty() and FileAccess.file_exists(path):
			script_found = true
			break
	if not script_found:
		return ERR_UNAVAILABLE
	var player_script := load(PLAYER_PATH) as Script
	if player_script == null or not player_script.can_instantiate():
		return ERR_CANT_CREATE
	_player = player_script.new() as Control
	if _player == null:
		return ERR_CANT_CREATE
	_player.name = "EntisAdvPlayer"
	_player.set("game_dir", game_dir)
	if save_sandbox != null:
		_player.set("save_dir_override", save_sandbox.get_game_dir())
	_player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(_player)
	if not _player.call("initialize_hosted"):
		shutdown()
		return ERR_FILE_CORRUPT
	return OK


func get_player() -> Control:
	return _player if is_instance_valid(_player) else null


func shutdown() -> void:
	var player := get_player()
	_player = null
	if player != null:
		if player.get_parent() != null:
			player.get_parent().remove_child(player)
		player.queue_free()
	super.shutdown()


func get_runtime_status() -> Dictionary:
	var base := super.get_runtime_status()
	var player := get_player()
	var attached := player != null and player.is_inside_tree()
	var steps := int(player.call("executed_entry_instructions")) if attached else 0
	base["player_attached"] = attached
	base["vm_executed"] = steps
	base["running"] = steps > 0 and bool(player.get("is_running"))
	base["noa_count"] = detected_noa_files.size()
	base["csx_count"] = detected_csx_files.size()
	base["has_yzk_codec"] = has_yzk_codec
	base["resolution"] = Vector2i(DEFAULT_WIDTH, DEFAULT_HEIGHT)
	base["has_framebuffer"] = framebuffer != null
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
