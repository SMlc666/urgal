class_name UrgalSiglusEngine
extends UrgalEngine

## Siglus / RealLive / AVG32 / UK2 Engine Family Adapter for Urgal (Pure HAL).
## Integrates UrgalVFS + UrgalPatchManifest + UrgalCoreHost (on-demand dlopen of
## liburgal_siglus_core) + UrgalSiglusGodotRenderer with zero self-implemented game UI.

const InstallationProbe := preload("res://engines/siglus/installation_probe.gd")
const _RenderBackend := preload("res://addons/urgal_core/render/render_backend.gd")
const _TextureCapture := preload("res://addons/urgal_core/render/urgal_render_texture_capture.gd")
const _ResidentSession := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")
const _IdleRetention := preload("res://engines/siglus/render/urgal_siglus_idle_retention.gd")
const _ResidentRetirement := preload("res://addons/urgal_core/render/urgal_resident_retirement.gd")

const DEFAULT_WIDTH: int = 1280
const DEFAULT_HEIGHT: int = 720
const DEFAULT_CORE_BASE_NAME: String = "urgal_siglus_core"

const RENDER_MODE_CPU_FRAMEBUFFER: int = 0
const RENDER_MODE_RENDER_IR: int = 1
const RENDER_MODE_HYBRID: int = 2

# UrgalStepResultV1 flags.
const FRAME_DIRTY := 1 << 0
const IR_DIRTY := 1 << 1
const AUDIO_ACTIVE := 1 << 2
const QUIT_REQUESTED := 1 << 3
const CPU_FRAME_OMITS_EMOTE := 1 << 4

var framebuffer: UrgalFramebuffer = null
var core_host: Object = null
# Explicit local/reference consumers retain this API. Actual hosted IR
# never creates a second device or binds a local renderer.
var _reference_renderer: UrgalSiglusGodotRenderer
var renderer: UrgalSiglusGodotRenderer:
	get:
		if _reference_renderer == null: _reference_renderer = UrgalSiglusGodotRenderer.new()
		return _reference_renderer
	set(value): _reference_renderer = value
var detected_family: String = ""
var detected_markers: PackedStringArray = PackedStringArray()
var active_patches: Array[UrgalPatchManifest] = []
var resolved_launch_patches: Variant = null
var core_library_override: String = ""
var core_search_dirs: PackedStringArray = PackedStringArray()
var logical_width: int = DEFAULT_WIDTH
var logical_height: int = DEFAULT_HEIGHT
var render_mode: int = RENDER_MODE_CPU_FRAMEBUFFER
var auto_select_render_mode: bool = true
var resolved_render_mode: int = RENDER_MODE_CPU_FRAMEBUFFER
var render_backend_reason: String = ""
var virtual_clock_ms: int = 0
var last_step_flags: int = 0
var last_error: String = ""

var _player: Control
var _input_bridge := UrgalSiglusInputBridge.new()
var _audio_host := UrgalSiglusAudioHost.new()
var _audio_player: AudioStreamPlayer
var _sub_ms := 0.0
var _render_mode_explicit := false
var _texture_capture: _TextureCapture
var _resident: _ResidentSession
var _resident_generation := 0
var _resident_pending_generation := 0
var _resident_pending_size := Vector2i.ZERO
var _resident_submission_stats: Dictionary = {}
var _resident_queued_frames := 0
var _resident_presented_frames := 0
var _resident_visual_generation := 0 # latest logical visual receipt
var _resident_retained_frames := 0 # no new GPU work claimed
var _resident_pending_wait: Array = []
var _resident_pending_input := -1
var _resident_pending_commands := 0
var _resident_pending_probe := ""
var _resident_accepted_wait: Array = []
var _resident_accepted_input := -1
var _resident_accepted_commands := 0
var _resident_accepted_probe := ""
var _cpu_presented_frames := 0
var _pending_quit := false
var _capture_requested := false
var _capture_generation := 0
var _capture_size := Vector2i.ZERO
var _capture_accepted := false
var _capture_error := ""


func patch_target_id(detection: Dictionary) -> String:
	var details: Dictionary = detection.get("details", {})
	return String(details.get("family", get_engine_id()))


func supports_hosted_patches() -> bool:
	return true


func configure_hosted_patches(patches: Array[UrgalPatchManifest]) -> Error:
	resolved_launch_patches = patches
	return OK


func attach_hosted_player(parent: Control, _detection: Dictionary, _require_touch: bool) -> Error:
	return attach_player(parent)


func host_tick(delta_sec: float) -> Dictionary:
	tick(delta_sec)
	if last_step_flags < 0:
		return {"error": last_error if not last_error.is_empty() else "Native core step failed"}
	return {"quit": _pending_quit and (_resident == null or not _resident.is_pending())}


func host_input(event: InputEvent) -> bool:
	return forward_viewport_input(event)


func get_engine_id() -> String:
	return "siglus"


func get_engine_name() -> String:
	return "Siglus / RealLive / AVG32 / UK2 Engine (siglus_rs)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray([
		"SiglusEngine Titles (Scene.pck / Gameexe.dat)",
		"RealLive Titles (SEEN.TXT / Gameexe.ini)",
		"AVG32 Titles (SEEN*.TXT / AVG32)",
		"UK2 layout detection (playback not yet supported)",
	])


# Recognition does not admit mobile playback. Keep the product gate closed
# until the real Android provider and normal runtime pass device acceptance.
func matches_mobile_directory(path: String) -> bool:
	return not _mobile_family(path).is_empty()


func validate_mobile_directory(path: String) -> Dictionary:
	var family := _mobile_family(path)
	if family.is_empty():
		return {"ok": false, "reason": "未找到可识别的 Siglus 系游戏文件布局。"}
	if family == "uk2":
		return {"ok": false, "reason": "已识别 UK2 文件布局，但此引擎尚未支持正常游戏运行。"}
	var label := String({"siglus": "SiglusEngine", "reallive": "RealLive", "avg32": "AVG32"}.get(family, family))
	return {"ok": false, "reason": "已识别 %s 文件布局，但 Android SAF 目录读取与游戏运行尚未完成真机验收，暂不支持移动端启动。" % label}


func _mobile_family(path: String) -> String:
	var details: Dictionary = probe_game_dir(path).get("details", {})
	var family := String(details.get("family", ""))
	if family != "siglus":
		return family
	# A lone generic Gameexe.dat is only a weak desktop hint. It must not
	# veto another playable mobile adapter; a Scene.pck marker identifies
	# the layout, but still does not validate the game's contents.
	for marker: String in details.get("markers", PackedStringArray()):
		if marker.to_lower() == "scene.pck":
			return family
	return ""


func bind_framebuffer(p_fb: UrgalFramebuffer) -> void:
	framebuffer = p_fb
	if framebuffer != null:
		if resolved_render_mode == RENDER_MODE_CPU_FRAMEBUFFER:
			framebuffer.configure(logical_width, logical_height)
		else:
			# Do not manufacture a provisional CPU image in hardware mode.
			# The first actually accepted resident scene owns its extent.
			framebuffer.logical_size = Vector2i(logical_width,logical_height)


func probe_game_dir(dir_path: String) -> Dictionary:
	return InstallationProbe.probe_game_dir(dir_path)


func scan_and_apply_patches(p_game_dir: String, engine_family: String) -> Dictionary:
	active_patches.clear()
	var target_engine: String = engine_family if not engine_family.is_empty() else "siglus"
	var ordered: Array = []
	if resolved_launch_patches is Array:
		ordered = resolved_launch_patches
		resolved_launch_patches = null
	else:
		var resolved := UrgalPatchCatalog.resolve(p_game_dir, target_engine, target_engine + "_title")
		if not bool(resolved["ok"]):
			return resolved
		ordered = resolved["ordered"]
		native_base_exclusions = resolved.get("native_base_exclusions", PackedStringArray())

	var result := UrgalNativeCoreSupport.apply_root_patches(vfs, ordered, target_engine, "Siglus")
	if bool(result.get("ok", false)):
		active_patches.assign(ordered)
	return result


func boot(p_game_dir: String) -> Error:
	if is_booted:
		return ERR_ALREADY_IN_USE
	last_error = ""
	game_dir = p_game_dir.rstrip("/")
	var probe: Dictionary = probe_game_dir(game_dir)
	if not bool(probe.get("matched", false)):
		last_error = "No matching Siglus-family layout"
		return ERR_FILE_UNRECOGNIZED
	var details: Dictionary = probe["details"]
	detected_family = String(details.get("family", ""))
	detected_markers = details.get("markers", PackedStringArray())
	if detected_family == "uk2":
		last_error = "UK2 layout detected; its input and presentation are not implemented in the launcher"
		return ERR_UNAVAILABLE

	# The current production host uses native filesystem callbacks. Rust's
	# injected memory-VFS test is not an Android SAF provider.
	if UrgalResourcePath.is_saf(game_dir):
		last_error = "Siglus core cannot yet open a folder through Android SAF"
		return ERR_UNAVAILABLE

	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0, "base_game_dir")

	var patch_res: Dictionary = scan_and_apply_patches(game_dir, detected_family)
	if not bool(patch_res.get("ok", false)):
		last_error = String(patch_res.get("error", "patch mount failed"))
		return ERR_INVALID_DATA
	if not ClassDB.class_exists("UrgalCoreHost"):
		last_error = "The Urgal native core host is not installed"
		return ERR_UNAVAILABLE
	core_host = ClassDB.instantiate("UrgalCoreHost")
	if core_host == null:
		last_error = "Could not create UrgalCoreHost"
		return ERR_CANT_CREATE

	if not UrgalNativeCoreSupport.configure_base_projection(core_host, native_base_exclusions):
		last_error = "Native core host could not exclude physical patch origins"
		core_host = null
		return ERR_UNAVAILABLE
	var overlay_dir: String = String(patch_res.get("overlay_dir", ""))
	if not overlay_dir.is_empty():
		core_host.call("set_overlay_dir", overlay_dir)
	var loaded := UrgalNativeCoreSupport.load_core(core_host, DEFAULT_CORE_BASE_NAME, core_library_override, core_search_dirs)
	if not bool(loaded["ok"]):
		last_error = String(loaded["error"])
		core_host = null
		return ERR_CANT_OPEN

	var supported_modes: int = int(core_host.call("get_supported_render_modes")) 		if core_host.has_method("get_supported_render_modes") else ((1 << RENDER_MODE_CPU_FRAMEBUFFER) | (1 << RENDER_MODE_RENDER_IR))
	var mode_decision: Dictionary = resolve_render_mode(true, supported_modes)
	resolved_render_mode = int(mode_decision.get("mode", RENDER_MODE_CPU_FRAMEBUFFER))
	render_backend_reason = String(mode_decision.get("reason", ""))
	if not bool(mode_decision.get("ok",true)):
		last_error = String(mode_decision.get("error","Selected Siglus presentation is unavailable"))
		core_host = null
		return ERR_UNAVAILABLE

	var raw_save_dir: String = save_sandbox.get_game_dir() if save_sandbox != null else ""
	var save_dir: String = ProjectSettings.globalize_path(raw_save_dir).rstrip("/") if not raw_save_dir.is_empty() else ""
	var created: bool = bool(core_host.call("create_instance", game_dir, save_dir, resolved_render_mode, logical_width, logical_height))
	if not created or not bool(core_host.call("is_instance_active")):
		last_error = String(core_host.call("get_last_error"))
		core_host = null
		return ERR_INVALID_DATA

	virtual_clock_ms = 0
	last_step_flags = 0
	_sub_ms = 0.0
	_reset_resident_status()
	if _reference_renderer != null: _reference_renderer.clear_textures()
	if audio_clock != null:
		audio_clock.configure(48000, 48000, 0.0)
	is_booted = true
	return OK


func set_render_mode(mode: int) -> void:
	render_mode = mode
	_render_mode_explicit = true
	auto_select_render_mode = false


func has_native_render_ir_texture_bridge() -> bool:
	return core_host != null \
		and core_host.has_method("get_render_ir_texture_count") \
		and core_host.has_method("get_render_ir_texture_key") \
		and core_host.has_method("get_render_ir_texture_width") \
		and core_host.has_method("get_render_ir_texture_height") \
		and core_host.has_method("get_render_ir_texture_rgba8")


func resolve_render_mode(_probe_rd := true, supported_modes_mask := -1, require_texture_bridge := true) -> Dictionary:
	var explicit := not auto_select_render_mode or _render_mode_explicit or render_mode != RENDER_MODE_CPU_FRAMEBUFFER
	var bridge := not require_texture_bridge or (has_native_render_ir_texture_bridge() and core_host.has_method("get_frame_index"))
	var ir_supported := supported_modes_mask < 0 or (supported_modes_mask & (1 << RENDER_MODE_RENDER_IR)) != 0
	var cpu_supported := supported_modes_mask < 0 or (supported_modes_mask & (1 << RENDER_MODE_CPU_FRAMEBUFFER)) != 0
	var hardware := bridge and _RenderBackend.supports_compute()
	var selected := render_mode
	if not explicit:
		selected = RENDER_MODE_RENDER_IR if hardware and ir_supported else RENDER_MODE_CPU_FRAMEBUFFER
	var error := ""
	if selected not in [RENDER_MODE_CPU_FRAMEBUFFER,RENDER_MODE_RENDER_IR,RENDER_MODE_HYBRID]:
		error = "Unknown native presentation mode"
	elif supported_modes_mask >= 0 and (supported_modes_mask & (1 << selected)) == 0:
		error = "Selected native presentation mode is unsupported"
	elif selected != RENDER_MODE_CPU_FRAMEBUFFER and not hardware:
		error = "Selected Siglus hardware presentation requires the main RenderingDevice and native texture bridge"
	elif selected == RENDER_MODE_CPU_FRAMEBUFFER and not cpu_supported:
		error = "Native core has no CPU presentation capability"
	resolved_render_mode = selected
	render_backend_reason = "explicit_render_mode" if explicit else (
		"native_texture_bridge_unavailable_fallback_cpu" if not bridge else
		"core_lacks_render_ir_fallback_cpu" if not ir_supported else
		"gles3_or_headless_fallback_cpu" if not hardware else "vulkan_main_graph_selected")
	if not error.is_empty(): render_backend_reason = "selected_render_mode_unavailable"
	# Choosing a real main-device route is not successful shader admission.
	# Actual RGBA8 capabilities and lazy shader creation are checked by the
	# worker owning that device; never open a local RD merely to probe it.
	return {"ok":error.is_empty(),"mode":selected,"reason":render_backend_reason,
		"backend":_RenderBackend.get_active_backend(),"error":error,
		"rd_device_name":_RenderBackend.get_device_name() if hardware else ""}


func attach_player(parent: Control) -> Error:
	if not is_booted or not hosted_mount_ready(parent):
		return ERR_UNCONFIGURED
	if is_instance_valid(_player):
		return ERR_ALREADY_IN_USE
	_player = Control.new()
	_player.name = "SiglusPlayer"
	_player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(_player)
	var display := UrgalFramebuffer.new()
	display.name = "Framebuffer"
	display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player.add_child(display)
	bind_framebuffer(display)
	if resolved_render_mode != RENDER_MODE_CPU_FRAMEBUFFER:
		_texture_capture = _TextureCapture.new(true)
		_resident = _ResidentSession.new(display,func(): return UrgalSiglusGodotRenderer.new(true),_texture_capture.source(),true)

	_audio_host.configure(48000, 0.05)
	_audio_player = AudioStreamPlayer.new()
	_audio_player.stream = _audio_host.stream
	_player.add_child(_audio_player)
	_audio_player.play()
	return OK


func get_player() -> Control:
	return _player


func _reset_resident_status() -> void:
	_resident_generation = 0
	_resident_pending_generation = 0
	_resident_pending_size = Vector2i.ZERO
	_resident_submission_stats = {}
	_resident_queued_frames = 0
	_resident_presented_frames = 0
	_resident_visual_generation = 0
	_resident_retained_frames = 0
	_resident_pending_wait = []
	_resident_pending_input = -1
	_resident_pending_commands = 0
	_resident_pending_probe = ""
	_resident_accepted_wait = []
	_resident_accepted_input = -1
	_resident_accepted_commands = 0
	_resident_accepted_probe = ""
	_cpu_presented_frames = 0
	_pending_quit = false
	_capture_requested = false
	_capture_generation = 0
	_capture_size = Vector2i.ZERO
	_capture_accepted = false
	_capture_error = ""


func _pump_native_audio() -> bool:
	if (last_step_flags & AUDIO_ACTIVE) == 0 or not is_instance_valid(_audio_player): return true
	var playback := _audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if playback == null:
		_fail_step("Native core produced audio but playback could not start")
		return false
	var pump := _audio_host.pump_from_core_host(core_host,playback.get_frames_available(),playback)
	if not bool(pump.get("ok", false)):
		_fail_step(String(pump.get("error", "Unable to deliver native audio")))
		return false
	return true


func _accept_resident(receipt: Dictionary) -> bool:
	if not receipt.get("ok",false):
		_fail_step(String(receipt.get("error","Native Siglus hardware presentation failed")))
		return false
	var stats: Dictionary = receipt.get("submission_stats",{})
	var owner_ok: bool = receipt.get("execution_backend") == "rd_vulkan_resident" \
		and receipt.get("generation") == _resident_pending_generation \
		and receipt.get("size") == _resident_pending_size \
		and framebuffer != null and framebuffer.surface == null \
		and framebuffer.texture is Texture2DRD \
		and framebuffer.texture.texture_rd_rid == receipt.get("rid")
	var work_ok: bool = stats.get("direct_image_presentations") == 1 \
		and stats.get("buffer_resolves") == 0 and stats.get("readbacks") == 0 \
		and stats.get("submits") == 0 and stats.get("syncs") == 0 \
		and stats.get("upstream_reference_fallback") is bool \
		and stats.get("clears") is int and stats.clears >= 1 \
		and stats.get("copies") is int and stats.get("image_copies") is int \
		and stats.get("copies") == stats.get("image_copies")
	if not owner_ok or not work_ok:
		_fail_step("Native Siglus resident presentation lost its exact image owner or direct work receipt")
		return false
	_resident_generation = _resident_pending_generation
	_resident_visual_generation = _resident_generation
	_resident_accepted_wait = _resident_pending_wait
	_resident_accepted_input = _resident_pending_input
	_resident_accepted_commands = _resident_pending_commands
	_resident_accepted_probe = _resident_pending_probe
	_resident_pending_wait = []
	_resident_pending_input = -1
	_resident_pending_commands = 0
	_resident_pending_probe = ""
	_resident_pending_generation = 0
	_resident_pending_size = Vector2i.ZERO
	_resident_submission_stats = stats
	_resident_presented_frames += 1
	if _capture_generation == _resident_generation:
		_capture_accepted = receipt.get("capture_status") == "pending"
		if not _capture_accepted: _capture_error = String(receipt.get("capture_status","unavailable"))
	return true


func _native_retention_wait(generation: int) -> Array:
	# A real, independently offered manual wait is necessary, never
	# guessed from repeated source or elapsed time. Avoid even reading the
	# observation while active audio/quit explicitly requires a render.
	if (last_step_flags & (AUDIO_ACTIVE|QUIT_REQUESTED)) != 0 or not core_host.has_method("observe_input_json"):
		return []
	return _IdleRetention.frame_wait_identity(String(core_host.call("observe_input_json")),generation,last_step_flags)


# No new plan is admitted by this shortcut. Only complete exact compact
# source bytes matching the already physically accepted known schema may
# avoid a second JSON parse. All native texture descriptors still capture
# from the current owner; any changed provenance takes the normal renderer.
func _try_retain_known_source(raw: String, generation: int, wait: Array) -> Dictionary:
	if _resident==null or _texture_capture==null or framebuffer==null or _capture_requested \
			or _capture_generation!=0 or wait.is_empty() or wait!=_resident_accepted_wait \
			or _resident_accepted_commands<=0 or _input_bridge.get_dispatched_count()!=_resident_accepted_input:
		return {}
	var signature := _IdleRetention.candidate_signature(raw,generation,_resident_accepted_commands)
	if not _resident.matches_retained_signature(generation,signature): return {"probe":signature,"probe_commands":_resident_accepted_commands}
	# The exact accepted schema binds only native canonical img_ names.
	var captured := _texture_capture.capture(core_host,{},generation)
	if not captured.ok:
		_fail_step(String(captured.get("error","Native retained texture capture failed")))
		return {"failed":true}
	var retained := _resident.retain_unchanged(framebuffer.logical_size,captured.packet,generation,signature)
	if retained.is_empty(): return {"packet":captured.packet,"probe":signature,"probe_commands":_resident_accepted_commands}
	if retained.get("retained")!=true or retained.get("native_generation")!=generation \
			or retained.get("physical_generation")!=_resident_generation or retained.get("size")!=framebuffer.logical_size:
		_fail_step("Native Siglus retained scene lost its exact accepted physical receipt")
		return {"failed":true}
	_resident_visual_generation=generation
	_resident_retained_frames+=1
	return {"retained":true}


func _queue_resident_ir(plan: Dictionary, generation: int, raw: String, wait: Array, prior: Dictionary) -> bool:
	if _resident == null or _texture_capture == null or generation <= _resident_visual_generation:
		_fail_step("Native Siglus has no current owned resident presentation")
		return false
	var aliases := _render_ir_aliases(plan)
	if not aliases.ok:
		_fail_step(aliases.error)
		return false
	# Capture exact immutable native plan/packet before any next VM step.
	# A declined fast retention already captured the same canonical packet
	# for this native generation; do not recapture or skip actual validation.
	var packet: Dictionary
	var prior_packet: Variant=prior.get("packet")
	if prior_packet!=null:
		if not aliases.aliases.is_empty():
			_fail_step("Native retained canonical signature changed its source aliases")
			return false
		packet={"ok":true,"packet":prior_packet}
	else:
		packet=_texture_capture.capture(core_host,aliases.aliases,generation)
	if not packet.ok:
		_fail_step(String(packet.get("error","Native Render IR texture capture failed")))
		return false
	var requested := _capture_requested
	var input_count := _input_bridge.get_dispatched_count()
	# Continuously changing visuals in the same observed wait must not
	# repeatedly pay full source qualification. At a new wait/input/observer
	# boundary qualify once. Otherwise only a repeated *physically accepted*
	# raw candidate earns qualification. An unqualified probe cannot retain.
	var probe := ""
	var signature := ""
	var commands := 0
	if not wait.is_empty() and plan.passes.size()==1 and plan.passes[0] is Dictionary \
			and plan.passes[0].get("commands") is Array:
		commands=plan.passes[0].commands.size()
		probe=String(prior.get("probe","")) if prior.get("probe_commands")==commands else _IdleRetention.candidate_signature(raw,generation,commands)
		if not probe.is_empty() and (requested or wait!=_resident_accepted_wait or input_count!=_resident_accepted_input \
				or probe==_resident_accepted_probe):
			signature=_IdleRetention.qualified_signature(raw,plan,generation,packet.packet)
	if not _resident.submit_owned(plan,packet.packet,generation,requested,signature):
		_fail_step("Native Siglus resident plan was not accepted")
		return false
	_resident_pending_generation = generation
	_resident_pending_wait = wait
	_resident_pending_commands = commands if not signature.is_empty() else 0
	_resident_pending_probe = probe
	_resident_pending_input = input_count
	_resident_pending_size = Vector2i(plan.logical_size[0],plan.logical_size[1])
	_resident_queued_frames += 1
	_capture_requested = false
	if requested:
		_capture_generation = generation
		_capture_size = _resident_pending_size
		_capture_accepted = false
		_capture_error = ""
	return true


## The explicit observer is not part of ordinary hardware presentation.
func request_native_frame_capture() -> bool:
	if _resident == null or _capture_requested or _capture_generation > 0: return false
	_capture_requested = true
	return true


func take_native_frame_capture(generation: int) -> Dictionary:
	if _resident == null or generation != _capture_generation or generation <= 0:
		return {"ok":false,"error":"No matching native resident capture"}
	if not _capture_error.is_empty():
		var error := _capture_error
		_capture_generation = 0
		_capture_error = ""
		return {"ok":false,"error":"Native resident capture "+error}
	if not _capture_accepted: return {} # exact scene acceptance still pending
	var result := _resident.take_capture(generation)
	if not result.is_empty():
		if result.get("ok",false): result["size"] = _capture_size
		_capture_generation = 0
		_capture_size = Vector2i.ZERO
		_capture_accepted = false
	return result


func tick(delta_sec: float) -> void:
	if not is_booted:
		return
	if core_host == null or not bool(core_host.call("is_instance_active")):
		_fail_step("Native core stopped without a quit receipt")
		return
	# Continue real audio drain while a frame owns an immutable in-flight
	# packet. Carry wall time; do not step the VM or invent a CPU response.
	_sub_ms += maxf(0.0,delta_sec)*1000.0
	if _resident != null:
		var was_pending := _resident.is_pending()
		var receipt := _resident.poll()
		if not receipt.is_empty():
			if not _accept_resident(receipt) or not _pump_native_audio(): return
			if _pending_quit or floori(_sub_ms + 0.000001) == 0: return
			# A zero-time callback may retire a receipt without inventing a
			# second native tick. A same-size warm scene already owns both wrappers. Its accepted
			# old display stays attached while the next spare is queued.
			# No artificial extra process-frame wait on the steady path.
		elif was_pending:
			if _sub_ms > 1000.0:
				_fail_step("Native Siglus presentation exceeded the native clock bound")
				return
			_pump_native_audio()
			return
	if _pending_quit: return
	var dt_ms: int = floori(_sub_ms + 0.000001)
	_sub_ms = maxf(0.0, _sub_ms - float(dt_ms))
	virtual_clock_ms += dt_ms
	last_step_flags = int(core_host.call("step", dt_ms, virtual_clock_ms))
	if last_step_flags < 0:
		last_error = String(core_host.call("get_last_error"))
		return
	last_error = ""
	if resolved_render_mode == RENDER_MODE_RENDER_IR and (last_step_flags & FRAME_DIRTY) != 0:
		_fail_step("Native Siglus IR-only mode unexpectedly produced a CPU frame")
		return
	# Never treat a missing/invalid/refused IR frame as CPU success.
	if (last_step_flags & IR_DIRTY) != 0:
		var native_frame_index := int(core_host.call("get_frame_index")) if core_host.has_method("get_frame_index") else -1
		var ir_json: String = String(core_host.call("acquire_render_ir_json"))
		if ir_json.is_empty():
			_fail_step("Native core marked Render IR dirty without providing a frame")
			return
		var wait := _native_retention_wait(native_frame_index) if _resident!=null else []
		var retained := _try_retain_known_source(ir_json,native_frame_index,wait)
		if retained.get("failed",false): return
		if not retained.get("retained",false):
			var norm := UrgalRenderIR.normalize_json_draw_plan(ir_json)
			if not bool(norm.get("ok", false)):
				_fail_step(String(norm.get("error", "Invalid Render IR frame")))
				return
			if resolved_render_mode == RENDER_MODE_CPU_FRAMEBUFFER:
				_fail_step("Native Siglus returned IR to a CPU-only session")
				return
			if not _queue_resident_ir(norm.plan,native_frame_index,ir_json,wait,retained): return
	elif (last_step_flags & FRAME_DIRTY) != 0:
		if resolved_render_mode != RENDER_MODE_CPU_FRAMEBUFFER:
			_fail_step("Native Siglus hardware mode returned no IR for its dirty frame")
			return
		var result := UrgalNativeCpuPresenter.present(core_host,framebuffer)
		if not bool(result.get("ok",false)):
			_fail_step(String(result.get("error","Native CPU presentation failed")))
			return
		_cpu_presented_frames += 1
	_pending_quit = bool(last_step_flags & QUIT_REQUESTED)
	_pump_native_audio()


static func _render_ir_aliases(plan: Dictionary) -> Dictionary:
	# Collect non-img_ aliases (e.g. reallive_<hash>, avg32_<hash>) referenced by commands.
	var hash_aliases: Dictionary = {}
	for pass_item: Variant in plan.get("passes", []):
		if not (pass_item is Dictionary):
			continue
		for cmd_item: Variant in (pass_item as Dictionary).get("commands", []):
			if not (cmd_item is Dictionary):
				continue
			var tkeys: Variant = (cmd_item as Dictionary).get("texture_keys", {})
			if not (tkeys is Dictionary):
				continue
			# E-mote's previous render target intentionally has tex0:null in native IR.
			var raw_hash: Variant = (tkeys as Dictionary).get("image_hash")
			var raw_name: Variant = (tkeys as Dictionary).get("tex0")
			if raw_hash == null or raw_name == null:
				continue
			if not raw_hash is String or not raw_name is String:
				return {"ok": false, "error": "Invalid native Render IR alias: expected a string name and hash"}
			var ih: String = raw_hash
			var t0: String = raw_name
			if not ih.is_empty() and not t0.is_empty() and t0 != ("img_" + ih):
				var arr: PackedStringArray = hash_aliases.get(ih, PackedStringArray())
				if not arr.has(t0):
					arr.append(t0)
					hash_aliases[ih] = arr

	return {"ok":true,"aliases":hash_aliases}


func _sync_render_ir_textures(plan: Dictionary, expected_frame_index := -1) -> Dictionary:
	# Explicit local reference API; ordinary hardware uses immutable packets.
	if not has_native_render_ir_texture_bridge(): return {"ok":true,"uploaded":0}
	var aliases := _render_ir_aliases(plan)
	if not aliases.ok: return aliases
	return renderer.replace_native_texture_frame(core_host,aliases.aliases,expected_frame_index)


func _fail_step(message: String) -> void:
	last_step_flags = -1
	last_error = message


func forward_viewport_input(event: InputEvent) -> bool:
	if not is_booted or core_host == null or framebuffer == null:
		return false
	if _resident != null and event is InputEventMouseButton and event.pressed:
		if _resident_generation <= 0 or (_resident.is_pending() and _resident_pending_size != framebuffer.logical_size):
			# Do not send a new positional action with unestablished canvas
			# coordinates. Previously accepted held releases still pass.
			return false
	var result := _input_bridge.forward_event(event, core_host, framebuffer.screen_to_logical)
	if not bool(result.get("ok", false)):
		last_error = String(result.get("error", "Input was not accepted by the native core"))
	return bool(result.get("forwarded", false))


func get_runtime_status() -> Dictionary:
	var base: Dictionary = super.get_runtime_status()
	var active: bool = core_host != null and bool(core_host.call("is_instance_active"))
	base["family"] = detected_family
	base["markers"] = detected_markers
	base["patch_count"] = active_patches.size()
	base["core_active"] = active
	base["core_name"] = String(core_host.call("get_core_name")) if core_host != null else ""
	base["resolution"] = framebuffer.logical_size if framebuffer != null else Vector2i(logical_width, logical_height)
	base["virtual_clock_ms"] = virtual_clock_ms
	base["last_step_flags"] = last_step_flags
	base["cpu_frame_omits_emote"] = last_step_flags >= 0 and (last_step_flags & CPU_FRAME_OMITS_EMOTE) != 0
	base["last_error"] = last_error
	base["render_mode"] = render_mode
	base["resolved_render_mode"] = resolved_render_mode
	base["render_backend_reason"] = render_backend_reason
	base["render_backend"] = _RenderBackend.get_adapter_info()
	base["resident_generation"] = _resident_generation # actual physical presentation only
	base["resident_visual_generation"] = _resident_visual_generation
	base["resident_retained_frames"] = _resident_retained_frames
	base["resident_pending_generation"] = _resident_pending_generation
	base["resident_submission_stats"] = _resident_submission_stats.duplicate()
	# Native upstream fallback is not a CPU render fallback and must not be
	# sold as recovered original transition semantics.
	base["upstream_reference_fallback"] = _resident_submission_stats.get("upstream_reference_fallback",false)
	base["resident_queued_frames"] = _resident_queued_frames
	base["resident_presented_frames"] = _resident_presented_frames
	base["cpu_presented_frames"] = _cpu_presented_frames
	base["resident_pending"] = _resident != null and _resident.is_pending()
	base["pending_clock_ms"] = _sub_ms
	base["software_audio_frames"] = _audio_host.get_total_frames_pushed()
	base["software_audio_consumed_frames"] = _audio_host.get_sample_position()
	base["software_audio_peak"] = _audio_host.get_last_peak()
	base["running"] = is_booted and active and last_step_flags >= 0 and is_instance_valid(_player)
	return base


func shutdown() -> void:
	_audio_host.detach_player(_audio_player)
	_audio_player = null
	if _resident != null:
		if _ResidentRetirement.retire(_resident): _resident = null
		else: push_error("Native Siglus resident retirement could not be transferred")
	_texture_capture = null
	_reset_resident_status()
	framebuffer = null
	retire_hosted_player(_player)
	_player = null
	if _reference_renderer != null:
		_reference_renderer.clear_textures()
		_reference_renderer.dispose_rd()
		_reference_renderer = null
	_input_bridge = UrgalSiglusInputBridge.new()
	if core_host != null:
		core_host.call("destroy_instance")
		core_host = null
	active_patches.clear()
	super.shutdown()
