class_name UrgalSiglusEngine
extends UrgalEngine

## Siglus / RealLive / AVG32 / UK2 Engine Family Adapter for Urgal (Pure HAL).
## Integrates UrgalVFS + UrgalPatchManifest + UrgalCoreHost (on-demand dlopen of
## liburgal_siglus_core) + UrgalSiglusGodotRenderer with zero self-implemented game UI.

const _RenderBackend := preload("res://addons/urgal_core/render/render_backend.gd")
const _VfsDelegate := preload("res://addons/urgal_core/vfs/urgal_godot_vfs_delegate.gd")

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

var framebuffer: UrgalFramebuffer = null
var core_host: Object = null
var renderer: UrgalSiglusGodotRenderer = UrgalSiglusGodotRenderer.new()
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
var _vfs_delegate: RefCounted = null
var _audio_player: AudioStreamPlayer
var _sub_ms := 0.0
var _render_mode_explicit := false
var _uploaded_ir_texture_keys: Dictionary = {}
var _last_ir_sig: String = ""
var _ir_frame_idx_re: RegEx = null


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
	return {"quit": (last_step_flags & QUIT_REQUESTED) != 0}


func host_input(event: InputEvent) -> bool:
	return forward_viewport_input(event)


func matches_mobile_directory(path: String) -> bool:
	var probe := probe_game_dir(path)
	if not bool(probe.get("matched", false)):
		return false
	var family := String(probe.get("details", {}).get("family", ""))
	return family in ["siglus", "reallive", "avg32"]


func validate_mobile_directory(path: String) -> Dictionary:
	var probe := probe_game_dir(path)
	if not bool(probe.get("matched", false)):
		return {"ok": false, "reason": "未找到 Siglus/RealLive/AVG32 游戏文件，请选择包含 Scene.pck 与 Gameexe.dat 的数据目录。"}
	var family := String(probe.get("details", {}).get("family", ""))
	if family == "uk2":
		return {"ok": false, "reason": "检测到 UK2 引擎格式，移动端暂不支持播放。"}
	if not ClassDB.class_exists("UrgalCoreHost"):
		return {"ok": false, "reason": "此安装包缺少原生核心宿主组件（UrgalCoreHost）。"}
	if family == "siglus":
		for required_name: String in ["Scene.pck", "Gameexe.dat"]:
			var resolved := _resolve_root_file(path, required_name)
			if resolved.is_empty():
				return {"ok": false, "reason": "缺少 %s。请选择同时包含 Scene.pck 与 Gameexe.dat 的目录（例如 data 文件夹）。" % required_name}
			var f := FileAccess.open(resolved, FileAccess.READ)
			if f == null:
				return {"ok": false, "reason": "无法读取 %s，请重新授权游戏目录。" % required_name}
			var length := f.get_length()
			if length < 16:
				f.close()
				return {"ok": false, "reason": "文件不完整：%s。请确认游戏已完整解压。" % required_name}
			f.seek(length - 1)
			if f.get_position() != length - 1 or f.get_buffer(1).size() != 1:
				f.close()
				return {"ok": false, "reason": "无法随机读取 %s，请先将游戏保存到本机存储。" % required_name}
			f.close()
	var title := String({"siglus": "SiglusEngine", "reallive": "RealLive", "avg32": "AVG32"}.get(family, "SiglusEngine"))
	return {"ok": true, "title": title}


static func _resolve_root_file(dir_path: String, filename: String) -> String:
	var base := dir_path.rstrip("/")
	for candidate: String in [filename, filename.to_lower(), filename.to_upper()]:
		var uri := UrgalResourcePath.child(base, candidate)
		if not uri.is_empty() and FileAccess.file_exists(uri):
			return uri
	var root_files := _files_by_lowercase(base)
	var actual := String(root_files.get(filename.to_lower(), ""))
	if not actual.is_empty():
		return UrgalResourcePath.child(base, actual)
	return ""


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


func bind_framebuffer(p_fb: UrgalFramebuffer) -> void:
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(logical_width, logical_height)


func probe_game_dir(dir_path: String) -> Dictionary:
	var base := dir_path.rstrip("/")
	var family := ""
	var confidence := 0.0
	var markers := PackedStringArray()
	var root_files := _files_by_lowercase(base)
	for name in ["scene.pck", "gameexe.dat"]:
		var matched := String(root_files.get(name, ""))
		# Resolve SAF tree roots via UrgalResourcePath so probe_game_dir
		# detects layouts before the native VFS delegate is mounted.
		if matched.is_empty() and UrgalResourcePath.is_tree(base):
			var canonical_name := "Scene.pck" if name == "scene.pck" else "Gameexe.dat"
			for candidate: String in [canonical_name, name, canonical_name.to_upper()]:
				var uri := UrgalResourcePath.child(base, candidate)
				if not uri.is_empty() and FileAccess.file_exists(uri):
					matched = candidate
					break
		if not matched.is_empty():
			markers.append(matched)
	if not markers.is_empty():
		family = "siglus"
		confidence = 1.0 if markers.size() == 2 else 0.70
	elif root_files.has("uk2.cfg"):
		family = "uk2"
		confidence = 0.95
		markers.append(String(root_files["uk2.cfg"]))
	else:
		for name: String in root_files:
			var actual := String(root_files[name])
			if name.ends_with(".mes") and _first_bytes(base.path_join(actual), "<< UK2 TEXT Ver1.00 >>".length()).get_string_from_ascii() == "<< UK2 TEXT Ver1.00 >>":
				family = "uk2"
				confidence = 0.90
				markers.append(actual)
				break

	if family.is_empty() and root_files.has("gameexe.ini"):
		var ini := String(root_files["gameexe.ini"])
		var locations := _scenario_locations(base, ini)
		for item: Array in locations:
			var directory := String(item[0])
			var archive_name := String(item[1]).to_lower()
			var contents := _files_by_lowercase(directory)
			var archive := String(contents.get(archive_name, ""))
			if not archive.is_empty():
				family = _classify_seen_archive(directory.path_join(archive))
				if not family.is_empty():
					markers = PackedStringArray([ini, archive])
					break
			for name: String in contents:
				if not name.begins_with("seen") or not name.ends_with(".txt") or name.length() <= 8:
					continue
				var number := name.substr(4, name.length() - 8)
				if not number.is_valid_int() or number.contains("-") or number.contains("+"):
					continue
				var actual := String(contents[name])
				var head := _first_bytes(directory.path_join(actual), 5)
				if head.get_string_from_ascii() == "TPC32":
					family = "avg32"
				elif head.size() >= 4 and head.decode_u32(0) in [0x1d0, 0x1cc]:
					family = "reallive"
				if not family.is_empty():
					markers = PackedStringArray([ini, actual])
					break
			if not family.is_empty():
				break
		if not family.is_empty():
			confidence = 0.95

	var title := String({"siglus": "SiglusEngine Title", "reallive": "RealLive Title", "avg32": "AVG32 Title", "uk2": "UK2 Title"}.get(family, ""))
	return {
		"matched": not family.is_empty(),
		"confidence": confidence,
		"game_id": family + "_title" if not family.is_empty() else "",
		"title": title,
		"details": {"family": family, "markers": markers},
	}


static func _files_by_lowercase(path: String) -> Dictionary:
	var out: Dictionary = {}
	if path.is_empty() or UrgalResourcePath.is_saf(path):
		return out
	for file: String in DirAccess.get_files_at(path):
		var lower := file.to_lower()
		if not out.has(lower):
			out[lower] = file
	return out


static func _first_bytes(path: String, limit: int) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	return file.get_buffer(mini(file.get_length(), limit))


static func _scenario_locations(base: String, ini: String) -> Array:
	# Match the pinned upstream's explicit folder/archive preference, then
	# DAT and the root. Only scan validated relative config paths.
	var out: Array = []
	var dirs := DirAccess.get_directories_at(base)
	for raw in _first_bytes(base.path_join(ini), 65536).get_string_from_ascii().split("\n"):
		var line := raw.strip_edges()
		if not line.to_upper().begins_with("#FOLDNAME.TXT"):
			continue
		var fields := line.split('"', true, 4)
		if fields.size() >= 3:
			var folder := fields[1]
			var archive := fields[3] if fields.size() >= 5 and not fields[3].is_empty() else "SEEN.TXT"
			if UrgalResourcePath.is_safe_relative(archive) and not archive.contains("/") and not archive.contains("\\"):
				if UrgalResourcePath.is_safe_relative(folder):
					var dir := base.path_join(folder)
					if DirAccess.dir_exists_absolute(dir):
						out.append([dir, archive])
				out.append([base, archive])
		break
	for dir in dirs:
		if dir.to_lower() == "dat":
			out.append([base.path_join(dir), "SEEN.TXT"])
			break
	out.append([base, "SEEN.TXT"])
	return out


static func _classify_seen_archive(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 4:
		return ""
	if file.get_buffer(4).get_string_from_ascii() == "PACL":
		return "avg32"
	const REALLIVE_TOC_SIZE := 10000 * 8
	if file.get_length() < REALLIVE_TOC_SIZE:
		return ""
	file.seek(0)
	var toc := file.get_buffer(REALLIVE_TOC_SIZE)
	if toc.size() != REALLIVE_TOC_SIZE:
		return ""
	var valid := 0
	for i in range(0, REALLIVE_TOC_SIZE, 8):
		var offset := toc.decode_u32(i)
		var length := toc.decode_u32(i + 4)
		if offset == 0 or length < 4 or offset + length > file.get_length():
			continue
		file.seek(offset)
		if file.get_32() not in [0x1d0, 0x1cc]:
			return ""
		valid += 1
		if valid == 4:
			break
	return "reallive" if valid > 0 else ""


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

	# The native host only receives one root overlay. Never mark an overlay
	# stack, archive entry, or other unapplied metadata active.
	var primary_overlay_dir := ""
	for item: Variant in ordered:
		var patch: UrgalPatchManifest = item
		if not patch.archive_overlays.is_empty() or not patch.font_map.is_empty() or not patch.nls_override.is_empty() or not patch.save_profile.is_empty():
			return {"ok": false, "error": "Siglus patch '%s' requests a feature its native host cannot apply" % patch.id}
		for overlay in patch.file_overlays:
			if not primary_overlay_dir.is_empty() or String(overlay["mount_point"]) != "" or int(overlay["priority"]) < 0:
				return {"ok": false, "error": "The Siglus host supports only one nonnegative-priority root file overlay"}
			primary_overlay_dir = UrgalResourcePath.child(patch.patch_root, String(overlay["path"]))
			if primary_overlay_dir.is_empty():
				return {"ok": false, "error": "Invalid Siglus overlay directory"}

	var total_applied := 0
	for item: Variant in ordered:
		var patch: UrgalPatchManifest = item
		var applied := patch.apply_to_vfs(vfs, target_engine)
		if not bool(applied["ok"]):
			return {"ok": false, "error": String(applied["error"])}
		active_patches.append(patch)
		total_applied += int(applied["applied"])
	return {"ok": true, "applied_count": total_applied, "overlay_dir": primary_overlay_dir}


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

	var needs_vfs_delegate := UrgalResourcePath.is_saf(game_dir)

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

	var overlay_dir: String = String(patch_res.get("overlay_dir", ""))
	if UrgalResourcePath.is_saf(overlay_dir):
		needs_vfs_delegate = true
	if needs_vfs_delegate:
		if not core_host.has_method("set_vfs_delegate"):
			last_error = "UrgalCoreHost is missing set_vfs_delegate required for Android SAF"
			core_host = null
			return ERR_UNAVAILABLE
		_vfs_delegate = _VfsDelegate.new(game_dir, overlay_dir)
		if not bool(core_host.call("set_vfs_delegate", _vfs_delegate)):
			last_error = String(core_host.call("get_last_error"))
			_vfs_delegate.call("close_all")
			_vfs_delegate = null
			core_host = null
			return ERR_CANT_OPEN
	elif not overlay_dir.is_empty():
		core_host.call("set_overlay_dir", overlay_dir)
	var loaded: bool
	if not core_library_override.is_empty():
		loaded = bool(core_host.call("load_core", core_library_override))
	else:
		var dirs: PackedStringArray = _resolve_core_search_dirs()
		loaded = bool(core_host.call("load_core_from_dirs", DEFAULT_CORE_BASE_NAME, ",".join(dirs)))
	if not loaded:
		last_error = String(core_host.call("get_last_error"))
		core_host = null
		return ERR_CANT_OPEN

	var supported_modes: int = int(core_host.call("get_supported_render_modes")) 		if core_host.has_method("get_supported_render_modes") else ((1 << RENDER_MODE_CPU_FRAMEBUFFER) | (1 << RENDER_MODE_RENDER_IR))
	renderer.prefer_main_rd_zero_copy = (DisplayServer.get_name() != "headless" and RenderingServer.get_rendering_device() != null)
	var mode_decision: Dictionary = resolve_render_mode(true, supported_modes)
	resolved_render_mode = int(mode_decision.get("mode", RENDER_MODE_CPU_FRAMEBUFFER))
	render_backend_reason = String(mode_decision.get("reason", ""))

	var raw_save_dir: String = save_sandbox.get_game_dir() if save_sandbox != null else ""
	var save_dir: String = ProjectSettings.globalize_path(raw_save_dir).rstrip("/") if not raw_save_dir.is_empty() else ""
	var created: bool = bool(core_host.call("create_instance", game_dir, save_dir, resolved_render_mode, logical_width, logical_height))
	if not created or not bool(core_host.call("is_instance_active")):
		last_error = String(core_host.call("get_last_error"))
		if _vfs_delegate != null and _vfs_delegate.has_method("get_last_saf_error"):
			var saf_err := String(_vfs_delegate.call("get_last_saf_error"))
			if not saf_err.is_empty():
				last_error += " [saf: %s]" % saf_err
		core_host = null
		return ERR_INVALID_DATA

	virtual_clock_ms = 0
	last_step_flags = 0
	_sub_ms = 0.0
	_uploaded_ir_texture_keys.clear()
	_last_ir_sig = ""
	renderer.clear_textures()
	renderer.compute_capture_sha256 = false
	renderer.build_rd_descriptors_on_execute = false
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


func resolve_render_mode(probe_rd := true, supported_modes_mask := -1, require_texture_bridge := true) -> Dictionary:
	if not auto_select_render_mode or _render_mode_explicit or render_mode != RENDER_MODE_CPU_FRAMEBUFFER:
		resolved_render_mode = render_mode
		render_backend_reason = "explicit_render_mode" if (_render_mode_explicit or render_mode != RENDER_MODE_CPU_FRAMEBUFFER) else "default_cpu_framebuffer_until_texture_bridge"
		return {
			"mode": resolved_render_mode,
			"reason": render_backend_reason,
			"backend": _RenderBackend.get_active_backend(),
		}
	if require_texture_bridge and not has_native_render_ir_texture_bridge():
		resolved_render_mode = RENDER_MODE_CPU_FRAMEBUFFER
		render_backend_reason = "native_texture_bridge_unavailable_fallback_cpu"
		return {
			"mode": resolved_render_mode,
			"reason": render_backend_reason,
			"backend": _RenderBackend.get_active_backend(),
		}
	var core_supports_ir: bool = supported_modes_mask < 0 		or (supported_modes_mask & (1 << RENDER_MODE_RENDER_IR)) != 0
	if not core_supports_ir:
		resolved_render_mode = RENDER_MODE_CPU_FRAMEBUFFER
		render_backend_reason = "core_lacks_render_ir_fallback_cpu"
		return {
			"mode": resolved_render_mode,
			"reason": render_backend_reason,
			"backend": _RenderBackend.get_active_backend(),
		}
	if not _RenderBackend.supports_compute():
		resolved_render_mode = RENDER_MODE_CPU_FRAMEBUFFER
		render_backend_reason = "gles3_or_headless_fallback_cpu"
		return {
			"mode": resolved_render_mode,
			"reason": render_backend_reason,
			"backend": _RenderBackend.get_active_backend(),
		}
	if probe_rd:
		var rd_res: Dictionary = renderer.set_backend_mode("rd_vulkan")
		if not bool(rd_res.get("ok", false)):
			resolved_render_mode = RENDER_MODE_CPU_FRAMEBUFFER
			render_backend_reason = "rd_init_failed_fallback_cpu: %s" % String(rd_res.get("error", ""))
			return {
				"mode": resolved_render_mode,
				"reason": render_backend_reason,
				"backend": _RenderBackend.get_active_backend(),
			}
	resolved_render_mode = RENDER_MODE_RENDER_IR
	render_backend_reason = "vulkan_rd_compute_ready"
	return {
		"mode": resolved_render_mode,
		"reason": render_backend_reason,
		"backend": _RenderBackend.get_active_backend(),
		"rd_device_name": renderer.get_rd_device_name(),
	}


func attach_player(parent: Control) -> Error:
	if not is_booted or not is_instance_valid(parent) or not parent.is_inside_tree():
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

	_audio_host.configure(48000, 0.15)
	_audio_player = AudioStreamPlayer.new()
	_audio_player.stream = _audio_host.stream
	_player.add_child(_audio_player)
	_audio_player.play()
	return OK


func get_player() -> Control:
	return _player


func tick(delta_sec: float) -> void:
	if not is_booted:
		return
	if core_host == null or not bool(core_host.call("is_instance_active")):
		_fail_step("Native core stopped without a quit receipt")
		return
	# Carry fractional ms between callbacks instead of turning 60 Hz into
	# 60 * 17 ms on the original game's integer-ms clock.
	_sub_ms += maxf(0.0, delta_sec) * 1000.0
	var dt_ms: int = floori(_sub_ms + 0.000001)
	_sub_ms = maxf(0.0, _sub_ms - float(dt_ms))
	virtual_clock_ms += dt_ms
	last_step_flags = int(core_host.call("step", dt_ms, virtual_clock_ms))
	if last_step_flags < 0:
		last_error = String(core_host.call("get_last_error"))
		return


	last_error = ""
	# The producer explicitly chose IR for this frame. A refusal is not a
	# successful frame and must not fall through to an older CPU readback.
	if (last_step_flags & IR_DIRTY) != 0:
		var ir_json: String = String(core_host.call("acquire_render_ir_json"))
		if ir_json.is_empty():
			_fail_step("Native core marked Render IR dirty without providing a frame")
			return
		var ir_sig: String = ir_json
		var fi_pos: int = ir_json.find("\"frame_index\":")
		if fi_pos >= 0:
			var fi_end: int = fi_pos + 14
			var json_len: int = ir_json.length()
			while fi_end < json_len:
				var ch: int = ir_json.unicode_at(fi_end)
				if ch >= 48 and ch <= 57:
					fi_end += 1
				else:
					break
			ir_sig = ir_json.substr(0, fi_pos) + ir_json.substr(fi_end)
		var can_skip_ir: bool = (
			not _last_ir_sig.is_empty()
			and ir_sig == _last_ir_sig
			and ir_json.find("\"wipe\"") == -1
			and framebuffer != null
			and framebuffer.surface != null
			and framebuffer.surface.image != null
		)
		if not can_skip_ir:
			var norm := UrgalRenderIR.normalize_json_draw_plan(ir_json)
			if not bool(norm.get("ok", false)):
				_fail_step(String(norm.get("error", "Invalid Render IR frame")))
				return
			var sync_res := _sync_render_ir_textures(norm["plan"])
			if not bool(sync_res.get("ok", false)):
				_fail_step(String(sync_res.get("error", "Failed to transfer native Render IR textures")))
				return
			var exec_res: Dictionary = renderer.execute_draw_plan(norm["plan"], framebuffer)
			if not bool(exec_res.get("ok", false)):
				_fail_step(String(exec_res.get("error", "RenderingDevice refused Render IR")))
				return
			var plan_w: int = int(exec_res.get("width", 0))
			var plan_h: int = int(exec_res.get("height", 0))
			if plan_w > 0 and plan_h > 0:
				logical_width = plan_w
				logical_height = plan_h
			_last_ir_sig = ir_sig
	elif (last_step_flags & FRAME_DIRTY) != 0:
		var rgba: PackedByteArray = core_host.call("acquire_framebuffer_rgba8")
		var fbw: int = int(core_host.call("get_framebuffer_width"))
		var fbh: int = int(core_host.call("get_framebuffer_height"))
		if fbw < 1 or fbh < 1 or fbw > 16384 or fbh > 16384 or rgba.size() != fbw * fbh * 4:
			_fail_step("Native core produced an invalid RGBA framebuffer")
			return
		logical_width = fbw
		logical_height = fbh
		if framebuffer != null:
			if framebuffer.logical_size.x != fbw or framebuffer.logical_size.y != fbh or framebuffer.surface == null:
				framebuffer.configure(fbw, fbh)
			if framebuffer.surface == null or framebuffer.surface.image == null:
				_fail_step("Unable to bind the native frame to its presentation surface")
				return
			framebuffer.surface.image.set_data(fbw, fbh, false, Image.FORMAT_RGBA8, rgba)
			framebuffer.present()

	if (last_step_flags & AUDIO_ACTIVE) != 0 and is_instance_valid(_audio_player):
		var playback := _audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
		if playback == null:
			_fail_step("Native core produced audio but playback could not start")
			return
		var pump := _audio_host.pump_from_core_host(core_host, playback.get_frames_available(), playback)
		if not bool(pump.get("ok", false)):
			_fail_step(String(pump.get("error", "Unable to deliver native audio")))


func _sync_render_ir_textures(plan: Dictionary) -> Dictionary:
	if not has_native_render_ir_texture_bridge():
		return {"ok": true, "uploaded": 0}
	var tex_count: int = int(core_host.call("get_render_ir_texture_count"))
	if tex_count <= 0:
		return {"ok": true, "uploaded": 0}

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
			var ih: String = String((tkeys as Dictionary).get("image_hash", ""))
			var t0: String = String((tkeys as Dictionary).get("tex0", ""))
			if not ih.is_empty() and not t0.is_empty() and t0 != ("img_" + ih):
				var arr: PackedStringArray = hash_aliases.get(ih, PackedStringArray())
				if not arr.has(t0):
					arr.append(t0)
					hash_aliases[ih] = arr

	var uploaded := 0
	var has_hash_fn := core_host.has_method("get_render_ir_texture_hash")
	for i in tex_count:
		var key: String = String(core_host.call("get_render_ir_texture_key", i))
		var hash_hex: String = String(core_host.call("get_render_ir_texture_hash", i)) if has_hash_fn else ""
		var tw: int = int(core_host.call("get_render_ir_texture_width", i))
		var th: int = int(core_host.call("get_render_ir_texture_height", i))
		if key.is_empty() or tw <= 0 or th <= 0:
			continue

		var targets := PackedStringArray()
		if not _uploaded_ir_texture_keys.has(key):
			targets.append(key)
		if not hash_hex.is_empty() and hash_aliases.has(hash_hex):
			for alias_key: String in (hash_aliases[hash_hex] as PackedStringArray):
				if not _uploaded_ir_texture_keys.has(alias_key) and not targets.has(alias_key):
					targets.append(alias_key)
		if targets.is_empty():
			continue

		var rgba8: PackedByteArray = core_host.call("get_render_ir_texture_rgba8", i)
		if rgba8.size() != tw * th * 4:
			return {"ok": false, "error": "Native Render IR texture '%s' size mismatch (%d != %d)" % [key, rgba8.size(), tw * th * 4]}
		for tkey: String in targets:
			var reg := renderer.register_texture(tkey, tw, th, rgba8, true)
			if not bool(reg.get("ok", false)):
				return reg
			_uploaded_ir_texture_keys[tkey] = true
			uploaded += 1
	return {"ok": true, "uploaded": uploaded}


func _fail_step(message: String) -> void:
	last_step_flags = -1
	last_error = message


func forward_viewport_input(event: InputEvent) -> bool:
	if not is_booted or core_host == null or framebuffer == null:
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
	base["resolution"] = Vector2i(logical_width, logical_height)
	base["virtual_clock_ms"] = virtual_clock_ms
	base["last_step_flags"] = last_step_flags
	base["last_error"] = last_error
	base["render_mode"] = render_mode
	base["resolved_render_mode"] = resolved_render_mode
	base["render_backend_reason"] = render_backend_reason
	base["render_backend"] = _RenderBackend.get_adapter_info()
	base["software_audio_frames"] = _audio_host.get_total_frames_pushed()
	base["software_audio_consumed_frames"] = _audio_host.get_sample_position()
	base["software_audio_peak"] = _audio_host.get_last_peak()
	base["running"] = is_booted and active and last_step_flags >= 0 and is_instance_valid(_player)
	return base


func shutdown() -> void:
	if is_instance_valid(_audio_player):
		_audio_player.stop()
	_audio_player = null
	if framebuffer != null and framebuffer.has_method("clear_rd_texture"):
		framebuffer.clear_rd_texture()
	framebuffer = null
	retire_hosted_player(_player)
	_player = null
	_uploaded_ir_texture_keys.clear()
	_last_ir_sig = ""
	renderer.clear_textures()
	renderer.dispose_rd()
	_input_bridge = UrgalSiglusInputBridge.new()
	if core_host != null:
		core_host.call("destroy_instance")
		if core_host.has_method("clear_vfs_delegate"):
			core_host.call("clear_vfs_delegate")
		core_host = null
	if _vfs_delegate != null:
		if _vfs_delegate.has_method("close_all"):
			_vfs_delegate.call("close_all")
		_vfs_delegate = null
	active_patches.clear()
	super.shutdown()


func _resolve_core_search_dirs() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for d: String in core_search_dirs:
		if not d.is_empty():
			out.append(d)
	var exe_dir: String = OS.get_executable_path().get_base_dir()
	if not exe_dir.is_empty():
		out.append(exe_dir)
	var proj_root: String = ProjectSettings.globalize_path("res://").rstrip("/")
	if not proj_root.is_empty():
		match OS.get_name():
			"Linux": out.append(proj_root.path_join("native/bin/linux"))
			"Windows": out.append(proj_root.path_join("native/bin/windows"))
			"macOS": out.append(proj_root.path_join("native/bin/macos"))
		out.append(proj_root.path_join("native/build"))
	return out
