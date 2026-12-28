class_name UrgalEntisGlsEngine
extends UrgalEngine

## Cotopha / EntisGLS Engine #2 Adapter for Urgal (Core API v1.0, Pure HAL).
## Bridges SMlc666/entis-gls-godot (NOA archive, CSX VM, ERI/MEI/MIO)
## into Urgal's unified SAF-aware VFS, 1280x800 UrgalFramebuffer/UrgalSurface,
## SampleAudioClock, InputBus, and SaveSandbox — with zero self-implemented game UI.

const Profile = preload("res://engines/entis_gls/profiles/yosuga_profile.gd")
var _player: Control = null
var _pending_mobile_bounds := Rect2()

const DEFAULT_WIDTH := 1280
const DEFAULT_HEIGHT := 800

var framebuffer: UrgalFramebuffer = null
var detected_noa_files: PackedStringArray = PackedStringArray()
var detected_csx_files: PackedStringArray = PackedStringArray()
var has_yzk_codec: bool = false


func installation_root(path: String) -> String:
	return UrgalResourcePath.canonical(Profile.select_root(path))


func attach_hosted_player(parent: Control, _detection: Dictionary, _require_touch: bool) -> Error:
	return attach_player(parent)


func configure_hosted_patches(patches: Array[UrgalPatchManifest]) -> Error:
	if not patches.is_empty():
		_host_error = "Patches are not yet connected to the Entis player"
		return ERR_UNAVAILABLE
	return OK


func matches_mobile_directory(path: String) -> bool:
	return Profile.matches_mobile(path)


func validate_mobile_directory(path: String) -> Dictionary:
	var validator := load("res://engines/entis_gls/generated/scripts/android_game_import.gd") as Script
	if validator == null:
		return {"ok": false, "reason": "此安装包缺少 Entis 目录验证组件。"}
	var reason := String(validator.call("validate_root", path))
	return {"ok": true, "title": Profile.MOBILE_DISPLAY} if reason.is_empty() else {"ok": false, "reason": reason}


func mobile_back() -> void:
	# AdvPlayer already receives the platform's Back notification.
	pass


func layout_mobile_player(bounds: Rect2) -> void:
	_pending_mobile_bounds = bounds
	var player := get_player()
	if player != null and player.has_method("set_host_layout_bounds"):
		player.call("set_host_layout_bounds", bounds)


func get_engine_id() -> String:
	return "entis_gls"


func get_engine_name() -> String:
	return "EntisGLS / Cotopha Engine (entis-gls-godot)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray([Profile.TITLE])


func bind_framebuffer(p_fb: UrgalFramebuffer) -> void:
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(DEFAULT_WIDTH, DEFAULT_HEIGHT)


func probe_game_dir(dir_path: String) -> Dictionary:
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


func boot(p_game_dir: String) -> Error:
	if is_instance_valid(_player):
		return ERR_ALREADY_IN_USE
	game_dir = Profile.select_root(p_game_dir)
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
	if not UrgalSaveSandbox.prepared_file_replacement_available():
		_host_error = "Windows Entis requires the Urgal native save bridge (urgal_native.dll)."
		return ERR_UNAVAILABLE
	# Only the unified picker owns this app's tree. Standalone AdvPlayer
	# still uses its own picker and launch lifecycle.
	if OS.has_feature("android") or UrgalResourcePath.is_saf(game_dir):
		if not OS.has_feature("android") or not UrgalResourcePath.is_tree(game_dir):
			return ERR_UNAVAILABLE
		if not ClassDB.class_exists("YzkCodec"):
			return ERR_UNCONFIGURED
	var entry := Profile.find_script(game_dir)
	if entry.is_empty():
		_host_error = "No supported Entis title profile has an entry script in the selected installation"
		return ERR_UNAVAILABLE
	var player_script := load(Profile.PLAYER) as Script
	if player_script == null or not player_script.can_instantiate():
		return ERR_CANT_CREATE
	_player = player_script.new() as Control
	if _player == null:
		return ERR_CANT_CREATE
	_player.name = "EntisAdvPlayer"
	_player.set("game_dir", game_dir)
	_player.set("resolved_script_path", entry)
	if save_sandbox != null:
		_player.set("save_dir_override", save_sandbox.get_game_dir())
	_player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(_player)
	if not _player.call("initialize_hosted"):
		_host_error = String(_player.get("runtime_error"))
		shutdown()
		return ERR_FILE_CORRUPT
	if _pending_mobile_bounds.has_area() and _player.has_method("set_host_layout_bounds"):
		_player.call("set_host_layout_bounds", _pending_mobile_bounds)
	_player.connect("exit_requested", request_close)
	return OK


func get_player() -> Control:
	return _player if is_instance_valid(_player) else null


func host_tick(_delta_sec: float) -> Dictionary:
	var player := get_player()
	var message := String(player.get("runtime_error")) if player != null else ""
	return {"error": message}


func shutdown() -> void:
	_pending_mobile_bounds = Rect2()
	var player := get_player()
	_player = null
	if player != null:
		retire_hosted_player(player)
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
