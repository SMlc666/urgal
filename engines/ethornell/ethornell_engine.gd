class_name UrgalEthornellEngine
extends UrgalEngine

## Native BGI/Ethornell HostRuntime. Uses the shared Urgal native host
## services and independent VM; no standalone window, extra GPU device,
## game-specific script route or original-side semantic claim.
const CORE_NAME := "urgal_ethornell_core"
const FRAME_DIRTY := 1 << 0
const IR_DIRTY := 1 << 1
const AUDIO_ACTIVE := 1 << 2
const QUIT_REQUESTED := 1 << 3
const _AffinePlan := preload("res://addons/urgal_core/render/urgal_affine_draw_plan.gd")
const _AffineRenderer := preload("res://addons/urgal_core/render/urgal_affine_rd_renderer.gd")
const _TextureCapture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const _ResidentSession := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const _ResidentRetirement := preload("res://addons/urgal_core/render/urgal_resident_retirement.gd")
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
# Ordinary device capability, not a title-specific compatibility setting.
# A caller can explicitly select CPU or hardware plan before boot.
var render_preference := "auto"
var _render_mode := 0
var _texture_capture: _TextureCapture
var _resident: _ResidentSession
var _resident_generation := 0
var _resident_submission_stats: Dictionary = {}
var _pending_quit := false
var _capture_requested := false
var _capture_generation := 0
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
	var modes := int(core_host.call("get_supported_render_modes"))
	var hardware_available := RenderingServer.get_rendering_device() != null and (modes & 2) != 0
	if render_preference not in ["auto","cpu","gpu"] or (render_preference == "gpu" and not hardware_available):
		last_error = "Native BGI hardware presentation is unavailable"
		core_host = null
		return ERR_UNAVAILABLE
	_render_mode = 1 if hardware_available and render_preference != "cpu" else 0
	if _render_mode == 0 and (modes & 1) == 0:
		last_error = "Native BGI core has no CPU presentation capability"
		core_host = null
		return ERR_UNAVAILABLE
	if not bool(core_host.call("create_instance", game_dir, save_dir, _render_mode, 800, 600)):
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
	if _render_mode == 1:
		_texture_capture = _TextureCapture.new()
		_resident = _ResidentSession.new(framebuffer,func(): return _AffineRenderer.new(),_texture_capture.source())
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


func _pump_native_audio() -> Dictionary:
	if not (last_step_flags & AUDIO_ACTIVE) or not is_instance_valid(_audio_player):
		return {"ok":true}
	var playback := _audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null:
		return {"ok":false,"error":"Native BGI audio playback failed"}
	return _audio.pump_from_core_host(core_host,playback.get_frames_available(),playback)


func _queue_native_affine() -> Dictionary:
	var generation := int(core_host.call("get_frame_index"))
	var encoded := String(core_host.call("acquire_render_ir_json"))
	var raw: Variant = JSON.parse_string(encoded) if not encoded.is_empty() else null
	var header := _AffinePlan.prepare_handoff(raw,generation)
	if not header.ok: return header
	# The existing native host snapshot owns all command bytes and textures.
	# Capture on the scene thread before another VM step; never share the
	# mutable GDExtension host with a render worker.
	var captured := _texture_capture.capture(core_host,{},generation)
	if not captured.ok: return captured
	var plan: Dictionary = raw
	# Dot assignment would insert a StringName key into a parsed JSON
	# Dictionary; the resident handoff requires actual String keys.
	plan["logical_size"] = [header.size.x,header.size.y]
	var requested := _capture_requested
	if not _resident.submit_owned(plan,captured.packet,generation,requested):
		return {"ok":false,"error":"Native BGI resident plan was not accepted"}
	_capture_requested = false
	if requested: _capture_generation = generation
	return {"ok":true}


## Optional explicit observer for automatic testing. Ordinary hardware
## rendering never downloads its framebuffer.
func request_native_frame_capture() -> bool:
	if _resident == null or _capture_requested or _capture_generation > 0: return false
	_capture_requested = true
	return true


func take_native_frame_capture(generation: int) -> Dictionary:
	if _resident == null or generation != _capture_generation: return {"ok":false}
	var result := _resident.take_capture(generation)
	if not result.is_empty(): _capture_generation = 0
	return result


func host_tick(delta: float) -> Dictionary:
	if not is_booted or core_host == null or not bool(core_host.call("is_instance_active")):
		return {"error": "Native BGI core stopped unexpectedly"}
	_fractional_ms += maxf(0.0, delta) * 1000.0
	if _resident != null:
		var was_pending := _resident.is_pending()
		var receipt := _resident.poll()
		if not receipt.is_empty():
			if not receipt.ok:
				last_error = String(receipt.get("error","Native BGI hardware presentation failed"))
				return {"error":last_error}
			_resident_generation = int(receipt.generation)
			_resident_submission_stats = receipt.get("submission_stats",{})
			# Leave this actually accepted texture attached for the current
			# scene callback. A following frame may execute another VM step.
			var ready_audio := _pump_native_audio()
			if not ready_audio.ok: return {"error":ready_audio.get("error","Native audio output failed")}
			return {"quit":_pending_quit}
		elif was_pending:
			# Preserve elapsed time while an exact render owner is in flight.
			# Do not step the mutable native graph behind its packet or invent
			# a CPU submission. Previously mixed audio can still be drained.
			if _fractional_ms > 1000.0:
				last_error = "Native BGI presentation exceeded the native clock bound"
				return {"error":last_error}
			var pending_audio := _pump_native_audio()
			if not pending_audio.ok: return {"error":pending_audio.get("error","Native audio output failed")}
			return {"quit":false}
	if _fractional_ms > 1000.0:
		last_error = "Native BGI presentation was not retired within one second"
		return {"error":last_error}
	var dt := floori(_fractional_ms + 0.000001)
	_fractional_ms = maxf(0.0, _fractional_ms - float(dt))
	virtual_clock_ms += dt
	last_step_flags = int(core_host.call("step", dt, virtual_clock_ms))
	if last_step_flags < 0:
		last_error = String(core_host.call("get_last_error"))
		return {"error": last_error}
	if last_step_flags & FRAME_DIRTY:
		if _render_mode != 0:
			return {"error":"Native BGI hardware mode unexpectedly produced a CPU frame"}
		var result := UrgalNativeCpuPresenter.present(core_host, framebuffer)
		if not bool(result.get("ok", false)):
			last_error = String(result.get("error", "Native CPU presentation failed"))
			return {"error": last_error}
	if last_step_flags & IR_DIRTY:
		if _resident == null:
			return {"error":"Native BGI returned IR to a CPU-only session"}
		var result := _queue_native_affine()
		if not result.ok:
			last_error = String(result.get("error","Native BGI hardware plan rejected"))
			return {"error":last_error}
	var audio_result := _pump_native_audio()
	if not audio_result.ok:
		last_error = String(audio_result.get("error","Native audio output failed"))
		return {"error":last_error}
	_pending_quit = bool(last_step_flags & QUIT_REQUESTED)
	return {"quit":_pending_quit and (_resident == null or not _resident.is_pending())}

func host_input(event: InputEvent) -> bool:
	if not is_booted or core_host == null or framebuffer == null \
			or (_render_mode == 0 and framebuffer.surface == null) \
			or (_render_mode == 1 and _resident_generation <= 0):
		return false
	if _resident != null and _resident.is_pending() and event is InputEventMouseButton and event.pressed:
		# A new coordinate action belongs to the displayed native scene,
		# not the VM's newer in-flight frame. The common bridge still
		# forwards a real release of an already accepted held button.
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
	status["presentation_mode"] = "render_ir" if _render_mode == 1 else "cpu"
	status["resident_generation"] = _resident_generation
	status["resident_submission_stats"] = _resident_submission_stats.duplicate()
	status["software_audio_frames"] = _audio.get_total_frames_pushed()
	status["software_audio_peak"] = _audio.get_last_peak()
	status["running"] = is_booted and is_instance_valid(_player) and last_step_flags >= 0
	return status


func shutdown() -> void:
	_audio.detach_player(_audio_player)
	_audio_player = null
	if _resident != null:
		if _ResidentRetirement.retire(_resident): _resident = null
		else: push_error("Native BGI resident retirement could not be transferred")
	_texture_capture = null
	_capture_requested = false
	_capture_generation = 0
	framebuffer = null
	retire_hosted_player(_player)
	_player = null
	if core_host != null:
		core_host.call("destroy_instance")
		core_host = null
	_patches.clear()
	_patch_plan_supplied = false
	super.shutdown()
