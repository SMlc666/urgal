class_name UrgalEthornellEngine
extends UrgalEngine

## Native BGI/Ethornell HostRuntime. Uses the shared Urgal native host
## services and independent VM; no standalone window, extra GPU device,
## game-specific script route or original-side semantic claim.
const CORE_NAME := "urgal_ethornell_core"
const FRAME_DIRTY := 1 << 0
const AUDIO_ACTIVE := 1 << 2
const QUIT_REQUESTED := 1 << 3
const LANGUAGE_TAGS := ["ja", "jp", "jpn", "en", "eng", "cn", "chs", "sc", "zh-cn", "zh-hans",
	"tc", "cht", "tw", "zh-tw", "zh-hant", "ko", "kr", "kor"]

var core_host: Object
var core_search_dirs := PackedStringArray()
var core_library_override := ""
var framebuffer: UrgalFramebuffer
var last_error := ""
var last_step_flags := 0
var virtual_clock_ms := 0
var _fractional_ms := 0.0
var _player: Control
var _audio_player: AudioStreamPlayer
var _input := UrgalNativeInputBridge.new()
var _audio := UrgalNativeAudioHost.new()
var _patches: Array[UrgalPatchManifest] = []
var _patch_plan_supplied := false


func get_engine_id() -> String:
	return "ethornell"


func get_engine_name() -> String:
	return "Ethornell / BGI (ethornell-rs)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray(["BURIKO ARC20 / PackFile bootstrap archives"])


static func _bootstrap_name(name: String) -> bool:
	var lower := name.to_lower()
	if lower == "system.arc":
		return true
	var parts := lower.split(".")
	return parts.size() == 3 and parts[0] == "system" and parts[2] == "arc" and parts[1] in LANGUAGE_TAGS


func probe_game_dir(dir_path: String) -> Dictionary:
	var root := dir_path.rstrip("/")
	var markers := PackedStringArray()
	for name: String in DirAccess.get_files_at(root):
		if not _bootstrap_name(name):
			continue
		var file := FileAccess.open(root.path_join(name), FileAccess.READ)
		if file == null:
			continue
		var magic := file.get_buffer(12).get_string_from_ascii()
		if magic.begins_with("BURIKO ARC20") or magic.begins_with("PackFile"):
			markers.append(name)
	# A direct tree-provider may not enumerate. Only claim a known marker
	# for preflight, while preserving the native descriptor admission gate.
	if markers.is_empty() and UrgalResourcePath.is_tree(root):
		var candidate := UrgalResourcePath.child(root, "system.arc")
		if not candidate.is_empty():
			var file := FileAccess.open(candidate, FileAccess.READ)
			if file != null:
				var magic := file.get_buffer(12).get_string_from_ascii()
				if magic.begins_with("BURIKO ARC20") or magic.begins_with("PackFile"):
					markers.append("system.arc")
	return {"matched": not markers.is_empty(), "confidence": 0.95 if not markers.is_empty() else 0.0,
		"game_id": "ethornell_title" if not markers.is_empty() else "", "title": "Ethornell / BGI",
		"details": {"family": get_engine_id(), "markers": markers}}


func matches_mobile_directory(path: String) -> bool:
	return bool(probe_game_dir(path).get("matched", false))


func validate_mobile_directory(path: String) -> Dictionary:
	if not matches_mobile_directory(path):
		return {"ok": false, "reason": "未找到可识别的 BGI 游戏文件。"}
	return {"ok": false, "reason": "已识别 BGI 布局；Android SAF 原生读取与真机运行尚未完成验收。"}

func supports_hosted_patches() -> bool:
	return true


func configure_hosted_patches(patches: Array[UrgalPatchManifest]) -> Error:
	_patches = patches
	_patch_plan_supplied = true
	return OK


func _mount_patches() -> Dictionary:
	if not _patch_plan_supplied:
		var resolved := UrgalPatchCatalog.resolve(game_dir, get_engine_id(), "ethornell_title")
		if not bool(resolved.get("ok", false)):
			return resolved
		_patches.assign(resolved.get("ordered", []))
		native_base_exclusions = resolved.get("native_base_exclusions", PackedStringArray())
	return UrgalNativeCoreSupport.apply_root_patches(vfs, _patches, get_engine_id(), "BGI")


func boot(path: String) -> Error:
	if is_booted:
		return ERR_ALREADY_IN_USE
	game_dir = path.rstrip("/")
	if not bool(probe_game_dir(game_dir).matched):
		last_error = "No matching native BGI archive layout"
		return ERR_FILE_UNRECOGNIZED
	if UrgalResourcePath.is_saf(game_dir):
		last_error = "The current native BGI core requires an owner-issued seekable resource descriptor"
		return ERR_UNAVAILABLE
	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0, "base_game_dir")
	var patches := _mount_patches()
	if not bool(patches.get("ok", false)):
		last_error = String(patches.get("error", "Native BGI patch failed"))
		return ERR_INVALID_DATA
	if not ClassDB.class_exists("UrgalCoreHost"):
		last_error = "The Urgal native core host is not installed"
		return ERR_UNAVAILABLE
	core_host = ClassDB.instantiate("UrgalCoreHost")
	if core_host == null:
		last_error = "Could not create UrgalCoreHost"
		return ERR_CANT_CREATE
	var loaded := bool(core_host.call("load_core", core_library_override)) if not core_library_override.is_empty() else \
		bool(core_host.call("load_core_from_dirs", CORE_NAME, ",".join(UrgalNativeCoreSupport.core_search_paths(core_search_dirs))))
	if not loaded or String(core_host.call("get_core_name")) != CORE_NAME:
		last_error = String(core_host.call("get_last_error"))
		if last_error.is_empty():
			last_error = "Unexpected native core identity"
		core_host = null
		return ERR_CANT_OPEN
	if not UrgalNativeCoreSupport.configure_base_projection(core_host, native_base_exclusions):
		last_error = "Native core host could not exclude physical patch origins"
		core_host = null
		return ERR_UNAVAILABLE
	var overlay := String(patches.get("overlay_dir", ""))
	if not overlay.is_empty():
		core_host.call("set_overlay_dir", overlay)
	var raw_save := save_sandbox.get_game_dir() if save_sandbox != null else ""
	var save_dir := ProjectSettings.globalize_path(raw_save).rstrip("/") if not raw_save.is_empty() else ""
	if (int(core_host.call("get_supported_render_modes")) & 1) == 0:
		last_error = "Native BGI core has no CPU presentation capability"
		core_host = null
		return ERR_UNAVAILABLE
	if not bool(core_host.call("create_instance", game_dir, save_dir, 0, 800, 600)):
		last_error = String(core_host.call("get_last_error"))
		core_host = null
		return ERR_INVALID_DATA
	if audio_clock != null:
		audio_clock.configure(48000, 48000, 0.0)
	is_booted = true
	last_error = ""
	return OK


func attach_hosted_player(parent: Control, _detection: Dictionary, require_touch: bool) -> Error:
	if require_touch:
		return ERR_UNAVAILABLE
	if not is_booted or not is_instance_valid(parent) or not parent.is_inside_tree():
		return ERR_UNCONFIGURED
	if is_instance_valid(_player):
		return ERR_ALREADY_IN_USE
	_player = Control.new()
	_player.name = "EthornellPlayer"
	_player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(_player)
	framebuffer = UrgalFramebuffer.new()
	framebuffer.name = "Framebuffer"
	framebuffer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player.add_child(framebuffer)
	# First real native frame determines the actual game canvas; no guessed
	# native size is exposed as a submitted frame.
	_audio.configure(48000, 0.05)
	_audio_player = AudioStreamPlayer.new()
	_audio_player.stream = _audio.stream
	_player.add_child(_audio_player)
	_audio_player.play()
	return OK


func get_player() -> Control:
	return _player


func host_tick(delta: float) -> Dictionary:
	if not is_booted or core_host == null or not bool(core_host.call("is_instance_active")):
		return {"error": "Native BGI core stopped unexpectedly"}
	_fractional_ms += maxf(0.0, delta) * 1000.0
	var dt := floori(_fractional_ms + 0.000001)
	_fractional_ms = maxf(0.0, _fractional_ms - float(dt))
	virtual_clock_ms += dt
	last_step_flags = int(core_host.call("step", dt, virtual_clock_ms))
	if last_step_flags < 0:
		last_error = String(core_host.call("get_last_error"))
		return {"error": last_error}
	if last_step_flags & FRAME_DIRTY:
		var result := UrgalNativeCpuPresenter.present(core_host, framebuffer)
		if not bool(result.get("ok", false)):
			last_error = String(result.get("error", "Native CPU presentation failed"))
			return {"error": last_error}
	if last_step_flags & AUDIO_ACTIVE and is_instance_valid(_audio_player):
		var playback := _audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
		if playback == null:
			return {"error": "Native BGI audio playback failed"}
		var result := _audio.pump_from_core_host(core_host, playback.get_frames_available(), playback)
		if not bool(result.get("ok", false)):
			last_error = String(result.get("error", "Native audio output failed"))
			return {"error": last_error}
	return {"quit": bool(last_step_flags & QUIT_REQUESTED)}


func host_input(event: InputEvent) -> bool:
	if not is_booted or core_host == null or framebuffer == null or framebuffer.surface == null:
		return false
	var result := _input.forward_event(event, core_host, framebuffer.screen_to_logical)
	if not bool(result.get("ok", false)):
		last_error = String(result.get("error", "Native input rejected"))
	return bool(result.get("forwarded", false))


func get_runtime_status() -> Dictionary:
	var status := super.get_runtime_status()
	status["last_error"] = last_error
	status["core_name"] = String(core_host.call("get_core_name")) if core_host != null else ""
	status["core_active"] = core_host != null and bool(core_host.call("is_instance_active"))
	status["software_audio_frames"] = _audio.get_total_frames_pushed()
	status["software_audio_peak"] = _audio.get_last_peak()
	status["running"] = is_booted and is_instance_valid(_player) and last_step_flags >= 0
	return status


func shutdown() -> void:
	_audio.detach_player(_audio_player)
	_audio_player = null
	framebuffer = null
	retire_hosted_player(_player)
	_player = null
	if core_host != null:
		core_host.call("destroy_instance")
		core_host = null
	_patches.clear()
	_patch_plan_supplied = false
	super.shutdown()
