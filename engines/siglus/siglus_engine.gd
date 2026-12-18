class_name UrgalSiglusEngine
extends UrgalEngine

## Siglus / RealLive / AVG32 / UK2 Engine Family Adapter for Urgal (Pure HAL).
## Integrates UrgalVFS + UrgalPatchManifest + UrgalCoreHost (on-demand dlopen of
## liburgal_siglus_core) + UrgalSiglusGodotRenderer with zero self-implemented game UI.

const DEFAULT_WIDTH: int = 1280
const DEFAULT_HEIGHT: int = 720
const DEFAULT_CORE_BASE_NAME: String = "urgal_siglus_core"

const RENDER_MODE_CPU_FRAMEBUFFER: int = 0
const RENDER_MODE_RENDER_IR: int = 1
const RENDER_MODE_HYBRID: int = 2

const INPUT_KIND_POINTER_MOVE: int = 0
const INPUT_KIND_POINTER_BUTTON: int = 1
const INPUT_KIND_POINTER_WHEEL: int = 2
const INPUT_KIND_KEY: int = 3

var framebuffer: UrgalFramebuffer = null
var core_host: Object = null
var renderer: UrgalSiglusGodotRenderer = UrgalSiglusGodotRenderer.new()
var detected_family: String = ""
var detected_markers: PackedStringArray = PackedStringArray()
var active_patches: Array[UrgalPatchManifest] = []
var core_library_override: String = ""
var core_search_dirs: PackedStringArray = PackedStringArray()
var logical_width: int = DEFAULT_WIDTH
var logical_height: int = DEFAULT_HEIGHT
var render_mode: int = RENDER_MODE_CPU_FRAMEBUFFER
var virtual_clock_ms: int = 0
var last_step_flags: int = 0
var last_error: String = ""


func get_engine_id() -> String:
	return "siglus"


func get_engine_name() -> String:
	return "Siglus / RealLive / AVG32 / UK2 Engine (siglus_rs)"


func get_supported_titles() -> PackedStringArray:
	return PackedStringArray([
		"SiglusEngine Titles (Scene.pck / Gameexe.dat)",
		"RealLive Titles (SEEN.TXT / Gameexe.ini)",
		"AVG32 Titles (SEEN*.TXT / AVG32)",
		"UK2 Titles",
	])


func bind_framebuffer(p_fb: UrgalFramebuffer) -> void:
	framebuffer = p_fb
	if framebuffer != null:
		framebuffer.configure(logical_width, logical_height)


func probe_game_dir(dir_path: String) -> Dictionary:
	var base: String = dir_path.rstrip("/")
	var siglus_markers: PackedStringArray = PackedStringArray()
	var reallive_markers: PackedStringArray = PackedStringArray()
	var avg32_markers: PackedStringArray = PackedStringArray()
	var uk2_markers: PackedStringArray = PackedStringArray()

	if UrgalResourcePath.is_saf(base):
		for candidate: String in ["Scene.pck", "Gameexe.dat"]:
			var uri: String = UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				siglus_markers.append(candidate)
		for candidate: String in ["SEEN.TXT", "Gameexe.ini"]:
			var uri: String = UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				reallive_markers.append(candidate)
		for candidate: String in ["AVG32", "avg32.exe", "SEEN0001.TXT"]:
			var uri: String = UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				avg32_markers.append(candidate)
		for candidate: String in ["uk2.exe", "script.uk2", "Gameexe.uk2"]:
			var uri: String = UrgalResourcePath.child(base, candidate)
			if not uri.is_empty() and FileAccess.file_exists(uri):
				uk2_markers.append(candidate)
	else:
		_scan_dir(base, siglus_markers, reallive_markers, avg32_markers, uk2_markers)

	var family: String = ""
	var confidence: float = 0.0
	var markers: PackedStringArray = PackedStringArray()

	var siglus_conf: float = _score_siglus(siglus_markers)
	var reallive_conf: float = _score_reallive(reallive_markers)
	var avg32_conf: float = _score_avg32(avg32_markers, reallive_markers)
	var uk2_conf: float = _score_uk2(uk2_markers)

	if siglus_conf > confidence:
		confidence = siglus_conf
		family = "siglus"
		markers = siglus_markers
	if reallive_conf > confidence:
		confidence = reallive_conf
		family = "reallive"
		markers = reallive_markers
	if avg32_conf > confidence:
		confidence = avg32_conf
		family = "avg32"
		markers = avg32_markers
	if uk2_conf > confidence:
		confidence = uk2_conf
		family = "uk2"
		markers = uk2_markers

	var matched: bool = confidence > 0.0 and not family.is_empty()
	var title: String = "Siglus Family Title"
	if family == "siglus":
		title = "SiglusEngine Title"
	elif family == "reallive":
		title = "RealLive Title"
	elif family == "avg32":
		title = "AVG32 Title"
	elif family == "uk2":
		title = "UK2 Title"

	return {
		"matched": matched,
		"confidence": minf(1.0, confidence),
		"game_id": family + "_title" if matched else "",
		"title": title if matched else "",
		"details": {
			"family": family,
			"markers": markers,
			"siglus_markers": siglus_markers,
			"reallive_markers": reallive_markers,
			"avg32_markers": avg32_markers,
			"uk2_markers": uk2_markers,
		},
	}


func scan_and_apply_patches(p_game_dir: String, engine_family: String) -> Dictionary:
	active_patches.clear()
	if vfs == null:
		return {"ok": false, "error": "UrgalVFS is null", "applied_count": 0, "overlay_dir": ""}

	var discovered: Array = []
	var manifest_paths: PackedStringArray = _discover_patch_manifests(p_game_dir)
	for mp: String in manifest_paths:
		var load_res: Dictionary = UrgalPatchManifest.load_from_file(mp)
		if bool(load_res.get("ok", false)):
			var manifest: UrgalPatchManifest = load_res["manifest"]
			discovered.append(manifest)

	if discovered.is_empty():
		return {"ok": true, "error": "", "applied_count": 0, "overlay_dir": ""}

	var target_engine: String = engine_family if not engine_family.is_empty() else "siglus"
	var resolved: Dictionary = UrgalPatchManifest.resolve_set(discovered, target_engine)
	if not bool(resolved.get("ok", false)):
		var errs: Array = resolved.get("errors", [])
		return {"ok": false, "error": "; ".join(PackedStringArray(errs)), "applied_count": 0, "overlay_dir": ""}

	var ordered: Array = resolved["ordered"]
	var total_applied: int = 0
	var primary_overlay_dir: String = ""
	for item: Variant in ordered:
		var m: UrgalPatchManifest = item
		var apply_res: Dictionary = m.apply_to_vfs(vfs, target_engine)
		if not bool(apply_res.get("ok", false)):
			return {"ok": false, "error": String(apply_res.get("error", "")), "applied_count": total_applied, "overlay_dir": primary_overlay_dir}
		active_patches.append(m)
		total_applied += int(apply_res.get("applied", 0))
		if not m.file_overlays.is_empty():
			var last_ov: Dictionary = m.file_overlays[m.file_overlays.size() - 1]
			var ov_rel: String = String(last_ov.get("path", ""))
			var ov_full: String = UrgalResourcePath.child(m.patch_root, ov_rel)
			if not ov_full.is_empty():
				primary_overlay_dir = ov_full

	return {
		"ok": true,
		"error": "",
		"applied_count": total_applied,
		"overlay_dir": primary_overlay_dir,
	}


func boot(p_game_dir: String) -> Error:
	last_error = ""
	game_dir = p_game_dir.rstrip("/")
	var probe: Dictionary = probe_game_dir(game_dir)
	var details: Dictionary = probe["details"]
	detected_family = String(details.get("family", ""))
	detected_markers = details.get("markers", PackedStringArray())

	if vfs != null:
		vfs.clear()
		vfs.mount_directory("", game_dir, 0, "base_game_dir")

	var patch_res: Dictionary = scan_and_apply_patches(game_dir, detected_family)
	if not bool(patch_res.get("ok", false)):
		last_error = String(patch_res.get("error", "patch mount failed"))
		return ERR_INVALID_DATA

	var overlay_dir: String = String(patch_res.get("overlay_dir", ""))

	if framebuffer != null:
		framebuffer.configure(logical_width, logical_height)
	if compositor != null:
		compositor.configure_resolution(logical_width, logical_height)
	if audio_clock != null:
		audio_clock.configure(48000, 48000, 0.0)

	# On-demand dynamic loading of liburgal_siglus_core (or override) via UrgalCoreHost.
	if ClassDB.class_exists("UrgalCoreHost"):
		core_host = ClassDB.instantiate("UrgalCoreHost")
		if core_host != null:
			if not overlay_dir.is_empty():
				core_host.call("set_overlay_dir", overlay_dir)
			var loaded: bool = false
			if not core_library_override.is_empty():
				loaded = bool(core_host.call("load_core", core_library_override))
			else:
				var dirs: PackedStringArray = _resolve_core_search_dirs()
				loaded = bool(core_host.call("load_core_from_dirs", DEFAULT_CORE_BASE_NAME, ",".join(dirs)))
			if loaded:
				var raw_save_dir: String = save_sandbox.get_game_dir() if save_sandbox != null else ""
				var save_dir: String = ProjectSettings.globalize_path(raw_save_dir).rstrip("/") if not raw_save_dir.is_empty() else ""
				var created: bool = bool(core_host.call(
					"create_instance",
					game_dir,
					save_dir,
					render_mode,
					logical_width,
					logical_height
				))
				if not created:
					last_error = String(core_host.call("get_last_error"))
			else:
				last_error = String(core_host.call("get_last_error"))

	virtual_clock_ms = 0
	is_booted = true
	return OK


func tick(delta_sec: float) -> void:
	if not is_booted or core_host == null or not bool(core_host.call("is_instance_active")):
		return
	var dt_ms: int = maxi(0, int(round(delta_sec * 1000.0)))
	virtual_clock_ms += dt_ms
	last_step_flags = int(core_host.call("step", dt_ms, virtual_clock_ms))
	if last_step_flags < 0:
		last_error = String(core_host.call("get_last_error"))
		return

	# Check Render IR path first if core produced an IR payload.
	if (last_step_flags & 2) != 0:
		var ir_json: String = String(core_host.call("acquire_render_ir_json"))
		if not ir_json.is_empty():
			var parsed: Variant = JSON.parse_string(ir_json)
			if typeof(parsed) == TYPE_DICTIONARY:
				var norm: Dictionary = UrgalRenderIR.normalize_draw_plan(parsed)
				if bool(norm.get("ok", false)):
					var exec_res: Dictionary = renderer.execute_draw_plan(norm["plan"], framebuffer)
					if not bool(exec_res.get("ok", false)):
						last_error = String(exec_res.get("error", ""))
				else:
					last_error = String(norm.get("error", ""))
			else:
				last_error = "acquire_render_ir_json: malformed Render IR JSON (expected Dictionary)"
			return

	# CPU framebuffer upload path.
	if (last_step_flags & 1) != 0 and framebuffer != null:
		var rgba: PackedByteArray = core_host.call("acquire_framebuffer_rgba8")
		var fbw: int = int(core_host.call("get_framebuffer_width"))
		var fbh: int = int(core_host.call("get_framebuffer_height"))
		if fbw > 0 and fbh > 0 and rgba.size() == fbw * fbh * 4:
			if framebuffer.logical_size.x != fbw or framebuffer.logical_size.y != fbh or framebuffer.surface == null:
				framebuffer.configure(fbw, fbh)
			if framebuffer.surface != null and framebuffer.surface.image != null:
				framebuffer.surface.image.set_data(fbw, fbh, false, Image.FORMAT_RGBA8, rgba)
				framebuffer.present()


func handle_input(event_info: Dictionary) -> void:
	if not is_booted or core_host == null or not bool(core_host.call("is_instance_active")):
		return
	var kind: int = int(event_info.get("kind", INPUT_KIND_POINTER_MOVE))
	var code: int = int(event_info.get("code", 0))
	var x: float = float(event_info.get("x", 0.0))
	var y: float = float(event_info.get("y", 0.0))
	var pressed: int = int(event_info.get("pressed", 0))
	core_host.call("push_input_event", kind, code, x, y, pressed)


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
	return base


func shutdown() -> void:
	if core_host != null:
		core_host.call("destroy_instance")
		core_host = null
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
		out.append(proj_root.path_join("native/bin/linux"))
		out.append(proj_root.path_join("native/build"))
	return out


static func _discover_patch_manifests(p_game_dir: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if p_game_dir.is_empty() or UrgalResourcePath.is_saf(p_game_dir):
		return out
	var root_manifest: String = p_game_dir.path_join("urgal_patch.toml")
	if FileAccess.file_exists(root_manifest):
		out.append(root_manifest)
	for sub: String in ["patches", "patch"]:
		var patches_dir: String = p_game_dir.path_join(sub)
		var da: DirAccess = DirAccess.open(patches_dir)
		if da == null:
			continue
		da.list_dir_begin()
		while true:
			var name: String = da.get_next()
			if name.is_empty():
				break
			if name == "." or name == "..":
				continue
			var full: String = patches_dir.path_join(name)
			if da.current_is_dir():
				var nested: String = full.path_join("urgal_patch.toml")
				if FileAccess.file_exists(nested):
					out.append(nested)
			elif name.to_lower().ends_with(".toml"):
				out.append(full)
		da.list_dir_end()
	out.sort()
	return out


static func _scan_dir(
	dir_path: String,
	siglus_markers: PackedStringArray,
	reallive_markers: PackedStringArray,
	avg32_markers: PackedStringArray,
	uk2_markers: PackedStringArray
) -> void:
	var d: DirAccess = DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	while true:
		var fn: String = d.get_next()
		if fn.is_empty():
			break
		if d.current_is_dir():
			continue
		var low: String = fn.to_lower()
		if low == "scene.pck" or low == "gameexe.dat":
			siglus_markers.append(fn)
		if low == "seen.txt" or low == "gameexe.ini":
			reallive_markers.append(fn)
		if (low.begins_with("seen") and low.ends_with(".txt") and low != "seen.txt") or low == "avg32" or low == "avg32.exe":
			avg32_markers.append(fn)
		if low == "uk2.exe" or low.ends_with(".uk2"):
			uk2_markers.append(fn)
	d.list_dir_end()


static func _score_siglus(markers: PackedStringArray) -> float:
	if markers.is_empty():
		return 0.0
	var has_pck: bool = false
	var has_dat: bool = false
	for m: String in markers:
		var low: String = m.to_lower()
		if low == "scene.pck":
			has_pck = true
		elif low == "gameexe.dat":
			has_dat = true
	if has_pck and has_dat:
		return 1.0
	return 0.70


static func _score_reallive(markers: PackedStringArray) -> float:
	if markers.is_empty():
		return 0.0
	var has_seen: bool = false
	var has_ini: bool = false
	for m: String in markers:
		var low: String = m.to_lower()
		if low == "seen.txt":
			has_seen = true
		elif low == "gameexe.ini":
			has_ini = true
	if has_seen and has_ini:
		return 0.95
	if has_seen:
		return 0.70
	return 0.40


static func _score_avg32(markers: PackedStringArray, reallive_markers: PackedStringArray) -> float:
	if markers.is_empty():
		return 0.0
	var has_seen_num: bool = false
	var has_avg32: bool = false
	for m: String in markers:
		var low: String = m.to_lower()
		if low.begins_with("seen") and low.ends_with(".txt"):
			has_seen_num = true
		elif low == "avg32" or low == "avg32.exe":
			has_avg32 = true
	var has_ini: bool = false
	for rm: String in reallive_markers:
		if rm.to_lower() == "gameexe.ini":
			has_ini = true
	if has_seen_num and (has_avg32 or has_ini):
		return 0.96
	if has_seen_num or has_avg32:
		return 0.75
	return 0.0


static func _score_uk2(markers: PackedStringArray) -> float:
	if markers.is_empty():
		return 0.0
	return 0.90 if markers.size() >= 2 else 0.75
