class_name UrgalSiglusGodotRenderer
extends RefCounted

const _RenderIR = preload("res://addons/urgal_core/render/urgal_render_ir.gd")
const _RdGpuBackend = preload("res://engines/siglus/render/urgal_siglus_rd_gpu_backend.gd")
const _CommandBatch = preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const _TexturePacket = preload("res://addons/urgal_core/render/urgal_render_texture_packet.gd")
const _TextureBindings = preload("res://addons/urgal_core/render/urgal_renderer_texture_bindings.gd")

## Exhaustive fail-closed Siglus / Urgal Render IR executor & Godot RD pass builder.
##
## Consumes normalized Draw Plans produced by _RenderIR.normalize_draw_plan(...)
## and dispatches all 7 pass kinds (shadow_map, emote_stencil, emote_compose,
## main_scene, wipe_composite, page_wipe_300, page_wipe_301) and all 6 SpriteBlend
## modes (Normal/Alpha, Add, Sub, Mul, Screen, Overlay) with zero silent fallbacks.

const SUPPORTED_PASS_KINDS: Dictionary = {
	"shadow_map": true,
	"emote_stencil": true,
	"emote_compose": true,
	"main_scene": true,
	"wipe_composite": true,
	"page_wipe_300": true,
	"page_wipe_301": true,
}

const SUPPORTED_COMMAND_KINDS: Dictionary = {
	"clear": true,
	"sprite_2d": true,
	"mesh_3d": true,
	"shadow_caster": true,
	"emote_stencil": true,
	"emote_sprite": true,
	"wipe_composite": true,
	"page_wipe": true,
}

const BLEND_NAME_TO_CODE: Dictionary = {
	"Normal": 0,
	"Alpha": 0,
	"Add": 1,
	"Sub": 2,
	"Mul": 3,
	"Screen": 4,
	"Overlay": 5,
}

const BLEND_CODE_TO_NAME: Dictionary = {
	0: "Alpha",
	1: "Add",
	2: "Sub",
	3: "Mul",
	4: "Screen",
	5: "Overlay",
}

# Device-local aliases and entry IDs are owned by the shared binding cache.
# Keep only this engine's compositor feedback history here.
var _texture_bindings := _TextureBindings.new()
var _textures: Dictionary = _texture_bindings.render_entries()
var _emote_targets: Dictionary = _texture_bindings.create_auxiliary_table() # Only compositor-owned, successfully presented entries.
# Same TargetFrame version transaction, but device-only immutable image
# tokens are explicitly not entries in the CPU logical texture cache.
var _emote_image_versions: Dictionary = {}
# A renderer-owned history candidate stays separate until the actual scene
# acknowledges its exact resident output; no next native frame may read
# provisional history or mutate its packet binding.
var _resident_history: Dictionary = {}
var _last_capture: Dictionary = {}
var _last_execution_backend: String = ""
var _rd_backend: Object = null
# The oracle may independently replay with the historical per-command fence.
var _aggregate_rd_commands := true
# The product-facing resident route can require the direct image path.
# Historical packed-buffer resolve remains an explicit comparison path.
var _require_direct_resident := false


func _init(require_direct_resident := false) -> void:
	_require_direct_resident = require_direct_resident


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


func set_backend_mode(mode: String) -> Dictionary:
	if mode != "rd_vulkan":
		return _fail("Production Siglus Render IR requires the Godot Vulkan RenderingDevice")
	var init_res: Dictionary = _ensure_rd_backend()
	if not bool(init_res.get("ok", false)):
		return init_res
	return {"ok": true, "mode": "rd_vulkan", "rd_device_name": get_rd_device_name()}


## Explicit resident renderer ownership. Create, register texture leases,
## execute and dispose this instance only on the main render thread. The
## normal local/Vulkan synchronous entrypoint remains separate.
func _owns_resident_backend() -> bool:
	return _rd_backend is _RdGpuBackend and _rd_backend.is_global_graph()


func _resident_thread_allowed() -> bool:
	if _rd_backend is _RdGpuBackend and not _rd_backend.on_device_owner_thread():
		return false
	return not _owns_resident_backend() or RenderingServer.is_on_render_thread()


func initialize_resident_on_render_thread() -> Dictionary:
	if not RenderingServer.is_on_render_thread():
		return _fail("Resident renderer requires the main render thread")
	if _rd_backend == null:
		_rd_backend = _RdGpuBackend.new(_texture_bindings)
	if not _rd_backend is _RdGpuBackend:
		return _fail("Resident renderer requires the real RenderingDevice backend")
	return _rd_backend.initialize_main_graph(_require_direct_resident)


func allocate_resident_target(size: Vector2i) -> RID:
	return _rd_backend.allocate_resident_target(size) if _resident_thread_allowed() and RenderingServer.is_on_render_thread() and _owns_resident_backend() else RID()


func capture_resident_async(target: RID, generation: int, callback: Callable) -> bool:
	return _resident_thread_allowed() and RenderingServer.is_on_render_thread() and _owns_resident_backend() and _rd_backend.capture_resident_async(target, generation, callback)


func release_resident_target(target: RID) -> bool:
	if not _resident_thread_allowed() or not RenderingServer.is_on_render_thread() or not _owns_resident_backend():
		return false
	if not _resident_history.is_empty() and _resident_history.target == target: return false
	return _rd_backend.release_resident_target(target)


func get_last_execution_backend() -> String:
	return _last_execution_backend


func get_rd_device_name() -> String:
	if _rd_backend != null:
		return String(_rd_backend.get_device_name())
	return ""


func dispose_rd() -> void:
	if _rd_backend != null:
		if not _resident_thread_allowed():
			push_error("Renderer must be disposed on its device owner thread")
			return
		if not _resident_history.is_empty():
			_finish_targets(_resident_history.frame,false,true)
			_resident_history = {}
		_rd_backend.dispose()
		_rd_backend = null
		_emote_image_versions.clear()


func _ensure_rd_backend() -> Dictionary:
	if _rd_backend == null:
		_rd_backend = _RdGpuBackend.new(_texture_bindings)
	return _rd_backend.initialize()


func _retire_texture() -> Callable:
	if _rd_backend is _RdGpuBackend:
		return _rd_backend.texture_retirement_callback()
	return Callable(_rd_backend, "invalidate_texture") if _rd_backend != null else Callable()


func clear_textures() -> void:
	if not _resident_thread_allowed():
		push_error("Renderer texture mutation requires its device owner thread")
		return
	if not _resident_history.is_empty():
		push_error("Resident scene history requires finalization before clearing textures")
		return
	_texture_bindings.reset_device_bindings()
	_emote_image_versions.clear()
	if _rd_backend != null:
		_rd_backend.clear_textures()


func _texture_entry(width: int, height: int, rgba8: PackedByteArray) -> Dictionary:
	return _texture_bindings.create_entry(width, height, rgba8)


func _bind(table: Dictionary, name: String, entry: Dictionary) -> void:
	_texture_bindings.bind_owned_entry(table, name, entry, _retire_texture())


func register_texture(key: String, width: int, height: int, rgba8: PackedByteArray, alias := "") -> Dictionary:
	if not _resident_thread_allowed() or not _resident_history.is_empty():
		return _fail("Renderer texture mutation requires its available device owner")
	return _texture_bindings.register_texture(key, width, height, rgba8, alias, _retire_texture())


func bind_native_texture_stream(source: RefCounted) -> bool:
	return _resident_thread_allowed() and _texture_bindings.bind_native_texture_stream(source)


func get_native_texture_packet() -> _TexturePacket:
	return _texture_bindings.current_packet()


func apply_native_texture_packet(packet: _TexturePacket) -> Dictionary:
	if not _resident_thread_allowed() or not _resident_history.is_empty():
		return _fail("Renderer texture mutation requires its available device owner")
	return _texture_bindings.apply_native_texture_packet(packet, _retire_texture())


func replace_native_texture_frame(host: Object, aliases_by_hash: Dictionary, expected_frame_index := -1) -> Dictionary:
	if not _resident_thread_allowed() or not _resident_history.is_empty():
		return _fail("Renderer texture mutation requires its device owner thread")
	return _texture_bindings.replace_native_texture_frame(host, aliases_by_hash, expected_frame_index, _retire_texture())


func register_solid_texture(key: String, width: int, height: int, color: Color) -> Dictionary:
	if width <= 0 or height <= 0:
		return _fail("register_solid_texture: invalid dimensions %dx%d" % [width, height])
	return register_texture(key, width, height, _filled_rgba8(width, height, color.r, color.g, color.b, color.a))


func get_last_frame_capture() -> Dictionary:
	# Ordinary play never pays for an observer digest. Keep the submitted bytes
	# alive (already needed for presentation), and compute it once if requested.
	if not _last_capture.is_empty() and not _last_capture.has("sha256"):
		_last_capture["sha256"] = _compute_sha256(_last_capture.rgba8)
	return _last_capture


static func _resolve_emote_blend_state(blend_state: Dictionary, path: String) -> Dictionary:
	var has_name: bool = blend_state.has("blend")
	var has_code: bool = blend_state.has("blend_code")
	if not has_name and not has_code:
		return _fail("%s: missing emote blend or blend_code" % path)

	var has_mul2: bool = blend_state.has("rgb_mul_2")
	var mul2_explicit: bool = false
	if has_mul2:
		if typeof(blend_state["rgb_mul_2"]) != TYPE_BOOL:
			return _fail("%s.rgb_mul_2: expected bool" % path)
		mul2_explicit = bool(blend_state["rgb_mul_2"])

	var name_base_code: int = -1
	var resolved_name: String = ""
	if has_name:
		var raw_name: Variant = blend_state["blend"]
		if typeof(raw_name) != TYPE_STRING or not _RenderIR.EMOTE_BLEND_MODES.has(String(raw_name)):
			return _fail("%s.blend: unknown EmoteBlend '%s'" % [path, str(raw_name)])
		resolved_name = String(raw_name)
		name_base_code = int(_RenderIR.EMOTE_BLEND_MODES[resolved_name])

	if has_code:
		var raw_code_var: Variant = blend_state["blend_code"]
		if typeof(raw_code_var) != TYPE_INT:
			return _fail("%s.blend_code: expected int" % path)
		var raw_code: int = int(raw_code_var)
		if raw_code < 0 or (raw_code & (~0x1F)) != 0:
			return _fail("%s.blend_code: unknown EmoteBlend code %d" % [path, raw_code])
		var high_nibble: int = raw_code & 0xF0
		if high_nibble != 0 and high_nibble != 0x10:
			return _fail("%s.blend_code: unsupported high flag 0x%x" % [path, high_nibble])
		var low_code: int = raw_code & 0x0F
		if not _RenderIR.EMOTE_BLEND_BY_CODE.has(low_code):
			return _fail("%s.blend_code: unknown EmoteBlend base code %d" % [path, low_code])
		var code_mul2: bool = high_nibble == 0x10
		if has_name and low_code != name_base_code:
			return _fail("%s.blend_code: mismatch between emote blend '%s' and blend_code %d" % [path, resolved_name, raw_code])
		if has_mul2 and mul2_explicit != code_mul2:
			return _fail("%s.rgb_mul_2: mismatch with blend_code 0x%x" % [path, raw_code])
		return {
			"ok": true,
			"code": raw_code,
			"name": String(_RenderIR.EMOTE_BLEND_BY_CODE[low_code]),
			"rgb_mul_2": code_mul2,
		}

	var final_code: int = name_base_code | (0x10 if mul2_explicit else 0)
	return {
		"ok": true,
		"code": final_code,
		"name": resolved_name,
		"rgb_mul_2": mul2_explicit,
	}


static func _resolve_blend_code(blend_state: Dictionary, path: String) -> Dictionary:
	if blend_state.has("blend"):
		var raw_name: Variant = blend_state["blend"]
		if typeof(raw_name) != TYPE_STRING or not BLEND_NAME_TO_CODE.has(String(raw_name)):
			return _fail("%s.blend: unknown SpriteBlend '%s'" % [path, str(raw_name)])
		var code_from_name: int = int(BLEND_NAME_TO_CODE[String(raw_name)])
		if blend_state.has("blend_code"):
			var raw_code: Variant = blend_state["blend_code"]
			if typeof(raw_code) != TYPE_INT or int(raw_code) != code_from_name:
				return _fail("%s.blend_code: mismatch between blend '%s' and blend_code %s" % [path, String(raw_name), str(raw_code)])
		return {"ok": true, "code": code_from_name, "name": String(BLEND_CODE_TO_NAME[code_from_name])}
	if blend_state.has("blend_code"):
		var raw_code_only: Variant = blend_state["blend_code"]
		if typeof(raw_code_only) != TYPE_INT or not BLEND_CODE_TO_NAME.has(int(raw_code_only)):
			return _fail("%s.blend_code: unknown SpriteBlend code %s" % [path, str(raw_code_only)])
		var c: int = int(raw_code_only)
		return {"ok": true, "code": c, "name": String(BLEND_CODE_TO_NAME[c])}
	return _fail("%s: missing blend or blend_code" % path)


static func _classify_pass(pass_dict: Dictionary, path: String) -> Dictionary:
	if not pass_dict.has("name") or typeof(pass_dict["name"]) != TYPE_STRING:
		return _fail("%s.name: expected String" % path)
	var pname: String = String(pass_dict["name"])
	if pname == "shadow_map":
		return {"ok": true, "pass_kind": "shadow_map"}
	if pname == "emote_stencil":
		return {"ok": true, "pass_kind": "emote_stencil"}
	if pname == "emote_compose" or pname.begins_with("emote_compose_"):
		return {"ok": true, "pass_kind": "emote_compose"}
	if pname == "main" or pname == "main_scene" or pname == "wipe_under" or pname == "wipe_current" or pname == "wipe_next" or pname == "wipe_over":
		return {"ok": true, "pass_kind": "main_scene"}
	if pname == "page_wipe_300":
		return {"ok": true, "pass_kind": "page_wipe_300"}
	if pname == "page_wipe_301":
		return {"ok": true, "pass_kind": "page_wipe_301"}
	if pname == "wipe_composite":
		if not pass_dict.has("commands") or typeof(pass_dict["commands"]) != TYPE_ARRAY:
			return _fail("%s.commands: expected Array" % path)
		var raw_cmds: Variant = pass_dict["commands"]
		var cmds: Array = raw_cmds
		for ci in range(cmds.size()):
			var c_var: Variant = cmds[ci]
			if typeof(c_var) != TYPE_DICTIONARY:
				return _fail("%s.commands[%d]: expected Dictionary" % [path, ci])
			var c_dict: Dictionary = c_var
			var ckind: String = String(c_dict.get("kind", ""))
			if ckind == "page_wipe":
				var u_var: Variant = c_dict.get("uniforms", {})
				if typeof(u_var) != TYPE_DICTIONARY:
					return _fail("%s.commands[%d].uniforms: expected Dictionary" % [path, ci])
				var u_dict: Dictionary = u_var
				var wt: int = int(u_dict.get("wipe_type", -1))
				if wt == 300:
					return {"ok": true, "pass_kind": "page_wipe_300"}
				if wt == 301:
					return {"ok": true, "pass_kind": "page_wipe_301"}
				return _fail("%s.commands[%d]: unsupported page_wipe type %d" % [path, ci, wt])
		return {"ok": true, "pass_kind": "wipe_composite"}
	return _fail("%s: unknown pass kind '%s'" % [path, pname])


static func _validate_plan_structure(plan: Variant) -> Dictionary:
	if typeof(plan) != TYPE_DICTIONARY:
		return _fail("plan: expected Dictionary")
	var plan_dict: Dictionary = plan
	if not plan_dict.has("schema_version") or typeof(plan_dict["schema_version"]) != TYPE_INT or int(plan_dict["schema_version"]) != _RenderIR.SCHEMA_VERSION:
		return _fail("plan.schema_version: unsupported or missing schema_version")
	if not plan_dict.has("logical_size") or typeof(plan_dict["logical_size"]) != TYPE_ARRAY:
		return _fail("plan.logical_size: expected [width, height]")
	var lsize: Array = plan_dict["logical_size"]
	if lsize.size() != 2 or typeof(lsize[0]) != TYPE_INT or typeof(lsize[1]) != TYPE_INT:
		return _fail("plan.logical_size: expected two ints")
	var lw: int = int(lsize[0])
	var lh: int = int(lsize[1])
	if lw <= 0 or lh <= 0 or lw > 16384 or lh > 16384:
		return _fail("plan.logical_size: out of range %dx%d" % [lw, lh])
	if not plan_dict.has("passes") or typeof(plan_dict["passes"]) != TYPE_ARRAY:
		return _fail("plan.passes: expected Array")
	return {"ok": true, "width": lw, "height": lh, "passes": plan_dict["passes"]}


static func _validate_clip_opt(clip_var: Variant, path: String) -> Dictionary:
	if clip_var == null:
		return {"ok": true, "clip": null}
	var vr: Dictionary = _RenderIR.validate_clip_rect(clip_var, path)
	if not bool(vr.get("ok", false)):
		return vr
	return {"ok": true, "clip": vr["value"]}


## Quantize before Image.fill: clear colors come from JSON doubles while Color
## channels are float32. Do not move the byte rounding across that conversion.
static func _filled_rgba8(w: int, h: int, r: float=0.0, g: float=0.0, b: float=0.0, a: float=1.0) -> PackedByteArray:
	if w <= 0 or h <= 0: return PackedByteArray()
	var image := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	image.fill(_quantized_clear_color([r, g, b, a]))
	return image.get_data()


static func _quantized_clear_color(clear: Array) -> Color:
	return Color8(clampi(roundi(float(clear[0]) * 255.0), 0, 255), clampi(roundi(float(clear[1]) * 255.0), 0, 255),
		clampi(roundi(float(clear[2]) * 255.0), 0, 255), clampi(roundi(float(clear[3]) * 255.0), 0, 255))


static func _clear_rgba8_buffer(width: int, height: int, clear: Variant) -> PackedByteArray:
	if clear is Array and clear.size() == 4:
		return _filled_rgba8(width, height, float(clear[0]), float(clear[1]), float(clear[2]), float(clear[3]))
	return _filled_rgba8(width, height) # the old invalid/missing-color default is opaque black


static func _compute_sha256(bytes: PackedByteArray) -> String:
	var hc: HashingContext = HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(bytes)
	return hc.finish().hex_encode()


## JSON numbers cannot represent every u64. Target versions are wire-format
## decimal strings, kept opaque after a single canonical check.
static func _valid_target_version(raw: Variant) -> bool:
	if not raw is String: return false
	var version: String = raw
	var n := version.length()
	if n == 0 or n > 20 or (n > 1 and version[0] == "0"): return false
	for i in n:
		var digit := version.unicode_at(i)
		if digit < 48 or digit > 57: return false
	return n < 20 or version <= "18446744073709551615"


func build_rd_pass_descriptors(plan: Variant) -> Dictionary:
	return _prepare_plan(plan, true)


## Both paths validate the same commands. The game only needs their resolved
## blend codes; the inspector keeps a detached snapshot of uniforms/geometry.
func _prepare_plan(plan: Variant, detailed: bool) -> Dictionary:
	var st: Dictionary = _validate_plan_structure(plan)
	if not bool(st.get("ok", false)):
		return st
	var lw: int = int(st["width"])
	var lh: int = int(st["height"])
	var passes: Array = st["passes"]
	var rd_passes: Array = []

	for pi in range(passes.size()):
		var p_var: Variant = passes[pi]
		var ppath: String = "plan.passes[%d]" % pi
		if typeof(p_var) != TYPE_DICTIONARY:
			return _fail("%s: expected Dictionary" % ppath)
		var p_dict: Dictionary = p_var
		var cls: Dictionary = _classify_pass(p_dict, ppath)
		if not bool(cls.get("ok", false)):
			return cls
		var pass_kind: String = String(cls["pass_kind"])
		if p_dict.has("target_version") and (pass_kind != "emote_compose" or not _valid_target_version(p_dict.target_version)):
			return _fail("%s.target_version: expected canonical u64 decimal string on an E-mote target" % ppath)
		if not SUPPORTED_PASS_KINDS.has(pass_kind):
			return _fail("%s: unsupported pass kind '%s'" % [ppath, pass_kind])

		if not p_dict.has("commands") or typeof(p_dict["commands"]) != TYPE_ARRAY:
			return _fail("%s.commands: missing or non-Array commands" % ppath)
		var cmds: Array = p_dict["commands"]
		var draws: Array = []

		for ci in range(cmds.size()):
			var c_var: Variant = cmds[ci]
			var cpath: String = "%s.commands[%d]" % [ppath, ci]
			var vcmd: Dictionary = _RenderIR.validate_draw_command(c_var, cpath)
			if not bool(vcmd.get("ok", false)):
				return vcmd
			var c_dict: Dictionary = c_var
			var ckind: String = String(c_dict["kind"])
			if not SUPPORTED_COMMAND_KINDS.has(ckind):
				return _fail("%s: unknown command kind '%s'" % [cpath, ckind])

			var blend_state: Dictionary = c_dict["blend_state"]
			var b_res: Dictionary = {}
			var emote_rgb_mul_2: bool = false
			if ckind == "emote_sprite":
				b_res = _resolve_emote_blend_state(blend_state, "%s.blend_state" % cpath)
				if not bool(b_res.get("ok", false)):
					return b_res
				emote_rgb_mul_2 = bool(b_res["rgb_mul_2"])
			else:
				b_res = _resolve_blend_code(blend_state, "%s.blend_state" % cpath)
				if not bool(b_res.get("ok", false)):
					return b_res

			if not detailed:
				draws.append({"blend_code": int(b_res.code)})
				continue
			var uniforms: Dictionary = c_dict["uniforms"]
			var tex_keys: Dictionary = c_dict["texture_keys"]
			var depth_state: Dictionary = c_dict["depth_state"]
			var tr_var: Variant = c_dict.get("transform", null)

			var pipeline_key: String = "%s::%s::%s%s" % [
				pass_kind,
				ckind,
				String(b_res["name"]),
				"::rgb_mul_2" if (ckind == "emote_sprite" and emote_rgb_mul_2) else "",
			]
			var draw_desc: Dictionary = {
				"command_kind": ckind,
				"pipeline_key": pipeline_key,
				"blend_mode": String(b_res["name"]),
				"blend_code": int(b_res["code"]),
				"depth_state": depth_state.duplicate(true),
				"scissor_rect": c_dict.get("scissor_rect", null),
				"bindings": {
					"tex0": tex_keys.get("tex0", null),
					"tex5_normal": tex_keys.get("tex5", null),
					"tex6_toon_lut": tex_keys.get("tex6", null),
					"shadow": tex_keys.get("shadow", null),
					"mask": tex_keys.get("mask", null),
					"tonecurve": tex_keys.get("tonecurve", null),
					"fog": tex_keys.get("fog", null),
					"wipe_current": tex_keys.get("current", null),
					"wipe_next": tex_keys.get("next", null),
					"wipe_under": tex_keys.get("under", null),
				},
				"uniforms": uniforms.duplicate(true),
			}
			if ckind == "mesh_3d" and typeof(tr_var) == TYPE_DICTIONARY:
				var tr_dict: Dictionary = tr_var
				draw_desc["camera"] = {
					"enabled": bool(tr_dict.get("camera_enabled", false)),
					"eye": tr_dict.get("camera_eye", [0.0, 0.0, -1000.0]),
					"target": tr_dict.get("camera_target", [0.0, 0.0, 0.0]),
					"up": tr_dict.get("camera_up", [0.0, 1.0, 0.0]),
					"view_angle_deg": float(tr_dict.get("view_angle_deg", 45.0)),
				}
				draw_desc["lights"] = {
					"enabled": bool(uniforms.get("light_enabled", false)),
					"lighting_type": String(uniforms.get("lighting_type", "None")),
					"shading_type": String(uniforms.get("shading_type", "None")),
					"runtime_lights": uniforms.get("mesh_runtime_lights", []),
				}
			elif ckind == "emote_stencil" or ckind == "emote_sprite":
				if ckind == "emote_sprite":
					draw_desc["rgb_mul_2"] = emote_rgb_mul_2
				draw_desc["stencil"] = {
					"phase": int(depth_state.get("stencil_phase", 0)),
					"initial_ref": int(depth_state.get("stencil_initial_reference", 0)),
					"final_ref": int(depth_state.get("stencil_final_reference", 0)),
				}
			draws.append(draw_desc)

		if not detailed:
			rd_passes.append({"pass_kind": pass_kind, "render_target": p_dict.get("render_target", "swapchain"), "draws": draws})
			continue
		var ds_format: String = "D32_SFLOAT" if pass_kind == "shadow_map" else (
			"D24_UNORM_S8_UINT" if (pass_kind == "emote_stencil" or pass_kind == "emote_compose") else "D24_UNORM_S8_UINT"
		)
		rd_passes.append({
			"pass_kind": pass_kind,
			"pass_name": String(p_dict["name"]),
			"render_target": String(p_dict.get("render_target", "swapchain")),
			"logical_size": [lw, lh],
			"clear_color": p_dict.get("clear_color", null),
			"depth_stencil_format": ds_format,
			"draws": draws,
		})

	return {
		"ok": true,
		"logical_size": [lw, lh],
		"rd_passes": rd_passes,
	}



# The native draw-plan carries scalar scale/rotate fields, whereas the
# normalized script plan carries arrays. Validate and use the same 2-D
# affine inputs rather than silently normalizing a negative scale to +1.
static func _finite_transform_vector(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for component: Variant in value:
		if not (component is int or component is float) or not is_finite(float(component)):
			return false
	return true


static func _pack_sprite_2d_rd_params(
	target_w: int,
	target_h: int,
	cmd: Dictionary,
	blend_code: int,
	clip_opt: Variant,
	textures: Dictionary
) -> Dictionary:
	var transform_var: Variant = cmd.get("transform", {})
	if typeof(transform_var) != TYPE_DICTIONARY:
		return _fail("sprite_2d: transform must be Dictionary")
	var tr_dict: Dictionary = transform_var
	var uniforms: Dictionary = cmd["uniforms"]
	var tex_keys: Dictionary = cmd["texture_keys"]
	var tex0_var: Variant = tex_keys.get("tex0", null)

	var has_tex: bool = false
	var tex_key: String = ""
	var tex_w: int = 1
	var tex_h: int = 1
	if tex0_var != null and typeof(tex0_var) == TYPE_STRING and textures.has(String(tex0_var)):
		tex_key = String(tex0_var)
		var te: Dictionary = textures[tex_key]
		has_tex = true
		tex_w = maxi(1, int(te["width"]))
		tex_h = maxi(1, int(te["height"]))

	var has_mask: bool = false
	var mask_key: String = ""
	var mask_w: int = 1
	var mask_h: int = 1
	var mask_var: Variant = tex_keys.get("mask", null)
	if mask_var != null and typeof(mask_var) == TYPE_STRING and textures.has(String(mask_var)):
		mask_key = String(mask_var)
		var me: Dictionary = textures[mask_key]
		has_mask = true
		mask_w = maxi(1, int(me["width"]))
		mask_h = maxi(1, int(me["height"]))

	var fit_str: String = String(tr_dict.get("fit", "PixelRect"))
	var size_mode: String = String(tr_dict.get("size_mode", "Intrinsic"))
	var dst_x: float = float(int(tr_dict.get("x", 0)))
	var dst_y: float = float(int(tr_dict.get("y", 0)))
	var scale: Variant = tr_dict.get("scale", [tr_dict.get("scale_x", 1.0), tr_dict.get("scale_y", 1.0), 1.0])
	var rotation: Variant = tr_dict.get("rotate", 0.0)
	if not rotation is Array:
		rotation = [0.0, 0.0, rotation]
	var pivot: Variant = tr_dict.get("pivot", [0.0, 0.0, 0.0])
	var texture_center: Variant = tr_dict.get("texture_center", [0.0, 0.0])
	var object_anchor: Variant = tr_dict.get("object_anchor", false)
	if not _finite_transform_vector(scale, 3) or not _finite_transform_vector(rotation, 3) \
			or not _finite_transform_vector(pivot, 3) or not _finite_transform_vector(texture_center, 2) \
			or not object_anchor is bool:
		return _fail("sprite_2d: invalid affine transform")
	# The 3-D/camera path is not addressed by this affine correction. Preserve
	# the old 2-D fallback for those already-unmodeled projections.
	var plane_2d := not bool(tr_dict.get("camera_enabled", false)) and not bool(tr_dict.get("billboard", false)) \
		and float(scale[2]) == 1.0 and float(rotation[0]) == 0.0 and float(rotation[1]) == 0.0 and float(pivot[2]) == 0.0
	var scale_x: float = float(scale[0]) if plane_2d else maxf(float(tr_dict.get("scale_x", 1.0)), 0.0)
	var scale_y: float = float(scale[1]) if plane_2d else maxf(float(tr_dict.get("scale_y", 1.0)), 0.0)
	var angle: float = float(rotation[2]) if plane_2d else 0.0
	var pivot_xy := Vector2(float(pivot[0]), float(pivot[1])) if plane_2d else Vector2.ZERO
	var center_xy := Vector2(float(texture_center[0]), float(texture_center[1])) if plane_2d and object_anchor else Vector2.ZERO
	var anchored := plane_2d and bool(object_anchor)
	if not plane_2d:
		if scale_x <= 0.0: scale_x = 1.0
		if scale_y <= 0.0: scale_y = 1.0

	var logical_w: float = float(target_w)
	var logical_h: float = float(target_h)
	if fit_str == "FullScreen":
		dst_x = 0.0
		dst_y = 0.0
		if not plane_2d:
			scale_x = 1.0
			scale_y = 1.0
		logical_w = float(target_w)
		logical_h = float(target_h)
	elif size_mode == "Explicit":
		logical_w = float(int(tr_dict.get("explicit_width", 0)))
		logical_h = float(int(tr_dict.get("explicit_height", 0)))
	elif has_tex:
		logical_w = float(tex_w)
		logical_h = float(tex_h)
	else:
		logical_w = float(int(tr_dict.get("explicit_width", target_w)))
		logical_h = float(int(tr_dict.get("explicit_height", target_h)))

	if logical_w <= 0.0 or logical_h <= 0.0:
		return {"ok": true, "skip": true}

	var local_left: float = 0.0
	var local_top: float = 0.0
	var local_right: float = logical_w
	var local_bottom: float = logical_h
	var uv_u0: float = 0.0
	var uv_v0: float = 0.0
	var uv_u1: float = 1.0
	var uv_v1: float = 1.0
	var src_clip_var: Variant = cmd.get("src_clip", tr_dict.get("src_clip", null))
	if src_clip_var != null:
		var sc_res: Dictionary = _validate_clip_opt(src_clip_var, "sprite_2d.src_clip")
		if not bool(sc_res.get("ok", false)):
			return sc_res
		var sc_dict: Dictionary = sc_res["clip"]
		if fit_str == "PixelRect":
			# Native Tona3 source clips are center-relative. Translate the
			# intersection back to texture-local coordinates for both UV
			# and geometry, matching render_plan::tona_src_clip_local_rect.
			var source_center := pivot_xy + center_xy
			local_left = maxf(0.0, float(int(sc_dict["left"])) + source_center.x)
			local_top = maxf(0.0, float(int(sc_dict["top"])) + source_center.y)
			local_right = minf(logical_w, float(int(sc_dict["right"])) + source_center.x)
			local_bottom = minf(logical_h, float(int(sc_dict["bottom"])) + source_center.y)
			if local_right <= local_left or local_bottom <= local_top:
				return {"ok": true, "skip": true, "omitted_draw": true}
		elif plane_2d and has_tex:
			# Fullscreen source clips refer to texture pixels, not logical
			# screen pixels; stretch the cropped UV range to the screen.
			var src_l: float = clampf(float(int(sc_dict["left"])), 0.0, float(tex_w))
			var src_t: float = clampf(float(int(sc_dict["top"])), 0.0, float(tex_h))
			var src_r: float = clampf(float(int(sc_dict["right"])), 0.0, float(tex_w))
			var src_b: float = clampf(float(int(sc_dict["bottom"])), 0.0, float(tex_h))
			if src_l < src_r and src_t < src_b:
				uv_u0 = src_l / float(tex_w)
				uv_v0 = src_t / float(tex_h)
				uv_u1 = src_r / float(tex_w)
				uv_v1 = src_b / float(tex_h)
	if fit_str == "PixelRect":
		uv_u0 = local_left / logical_w
		uv_v0 = local_top / logical_h
		uv_u1 = local_right / logical_w
		uv_v1 = local_bottom / logical_h

	# Omitted source/scissor clips take priority over degenerate geometry:
	# upstream plans no command for an empty clip, even at zero scale.
	var clip_l: int = 0
	var clip_t: int = 0
	var clip_r: int = target_w
	var clip_b: int = target_h
	if clip_opt != null:
		var c_dict: Dictionary = clip_opt
		clip_l = maxi(clip_l, int(c_dict["left"]))
		clip_t = maxi(clip_t, int(c_dict["top"]))
		clip_r = mini(clip_r, int(c_dict["right"]))
		clip_b = mini(clip_b, int(c_dict["bottom"]))
	if clip_l >= clip_r or clip_t >= clip_b:
		return {"ok": true, "skip": true, "omitted_draw": true}

	if scale_x == 0.0 or scale_y == 0.0:
		return {"ok": true, "skip": true}

	var quad_x0: float = dst_x + local_left * scale_x
	var quad_y0: float = dst_y + local_top * scale_y
	var quad_w: float = (local_right - local_left) * scale_x
	var quad_h: float = (local_bottom - local_top) * scale_y
	# Keep the established axis-aligned arithmetic unchanged for the common
	# case; use a quad only when the actual affine transform requires one.
	var affine := plane_2d and (scale_x < 0.0 or scale_y < 0.0 or angle != 0.0 or pivot_xy != Vector2.ZERO or center_xy != Vector2.ZERO)
	var corners := PackedFloat32Array()
	corners.resize(8)
	if affine:
		var anchor := Vector2(dst_x, dst_y) + (Vector2.ZERO if anchored else pivot_xy)
		var local_origin := pivot_xy + center_xy
		var local_points := [Vector2(local_left, local_top), Vector2(local_right, local_top), Vector2(local_right, local_bottom), Vector2(local_left, local_bottom)]
		for i in range(4):
			var pt: Vector2 = ((local_points[i] - local_origin) * Vector2(scale_x, scale_y)).rotated(angle) + anchor
			if not pt.is_finite() or absf(pt.x) > 1000000.0 or absf(pt.y) > 1000000.0:
				return _fail("sprite_2d: affine corner outside finite raster domain")
			corners[i * 2] = pt.x
			corners[i * 2 + 1] = pt.y
	elif quad_w <= 0.0 or quad_h <= 0.0:
		return {"ok": true, "skip": true}

	var u_alpha: float = clampf(float(int(uniforms.get("alpha", 255))) / 255.0, 0.0, 1.0)
	var u_tr: float = clampf(float(int(uniforms.get("tr", 255))) / 255.0, 0.0, 1.0)
	var eff_alpha: float = u_alpha * u_tr
	# Zero-opacity Overlay still writes the group's original backdrop
	# unless alpha_test discards it; it is not a no-op over earlier members.
	if eff_alpha <= 0.0 and blend_code != 5:
		return {"ok": true, "skip": true}

	var tint_r: float = 0.0
	var tint_g: float = 0.0
	var tint_b: float = 0.0
	if uniforms.has("color_tgt") and typeof(uniforms["color_tgt"]) == TYPE_ARRAY:
		var ct: Array = uniforms["color_tgt"]
		if ct.size() == 3:
			tint_r = float(ct[0]) / 255.0
			tint_g = float(ct[1]) / 255.0
			tint_b = float(ct[2]) / 255.0
	elif uniforms.has("color_r") or uniforms.has("color_g") or uniforms.has("color_b"):
		tint_r = float(int(uniforms.get("color_r", 0))) / 255.0
		tint_g = float(int(uniforms.get("color_g", 0))) / 255.0
		tint_b = float(int(uniforms.get("color_b", 0))) / 255.0

	var add_r: float = 0.0
	var add_g: float = 0.0
	var add_b: float = 0.0
	if uniforms.has("color_add") and typeof(uniforms["color_add"]) == TYPE_ARRAY:
		var ca: Array = uniforms["color_add"]
		if ca.size() == 3:
			add_r = float(ca[0]) / 255.0
			add_g = float(ca[1]) / 255.0
			add_b = float(ca[2]) / 255.0
	elif uniforms.has("color_add_r") or uniforms.has("color_add_g") or uniforms.has("color_add_b"):
		add_r = float(int(uniforms.get("color_add_r", 0))) / 255.0
		add_g = float(int(uniforms.get("color_add_g", 0))) / 255.0
		add_b = float(int(uniforms.get("color_add_b", 0))) / 255.0

	var solid_r: float = 1.0
	var solid_g: float = 1.0
	var solid_b: float = 1.0
	if not has_tex and uniforms.has("color_tgt") and typeof(uniforms["color_tgt"]) == TYPE_ARRAY:
		var sct: Array = uniforms["color_tgt"]
		if sct.size() == 3:
			solid_r = float(sct[0]) / 255.0
			solid_g = float(sct[1]) / 255.0
			solid_b = float(sct[2]) / 255.0

	var blend_state: Dictionary = cmd["blend_state"]
	var alpha_blend: float = 1.0 if bool(blend_state.get("alpha_blend", true)) else 0.0
	var alpha_test: float = 1.0 if bool(blend_state.get("alpha_test", false)) else 0.0

	var params := PackedFloat32Array([
		# p[0]
		float(target_w), float(target_h), float(tex_w), float(tex_h),
		# p[1]
		float(clip_l), float(clip_t), float(clip_r), float(clip_b),
		# p[2]
		quad_x0, quad_y0, quad_w, quad_h,
		# p[3]
		uv_u0, uv_v0, uv_u1, uv_v1,
		# p[4]
		eff_alpha,
		clampf(float(int(uniforms.get("mono", 0))) / 255.0, 0.0, 1.0),
		clampf(float(int(uniforms.get("reverse", 0))) / 255.0, 0.0, 1.0),
		clampf(float(int(uniforms.get("bright", 0))) / 255.0, 0.0, 1.0),
		# p[5]
		clampf(float(int(uniforms.get("dark", 0))) / 255.0, 0.0, 1.0),
		clampf(float(int(uniforms.get("color_rate", 0))) / 255.0, 0.0, 1.0),
		tint_r, tint_g,
		# p[6]
		tint_b, add_r, add_g, add_b,
		# p[7]
		float(int(uniforms.get("mask_mode", 0))), alpha_test, 1.0 if has_mask else 0.0, alpha_blend,
		# p[8]
		float(blend_code), float(mask_w), float(mask_h), 1.0 if has_tex else 0.0,
		# p[9]
		float(int(uniforms.get("mask_offset_x", 0))), float(int(uniforms.get("mask_offset_y", 0))), solid_r, solid_g,
		# p[10]
		solid_b, float(int(uniforms.get("mask_center_x", 0))), float(int(uniforms.get("mask_center_y", 0))), 1.0 if affine else 0.0,
	])
	params.append_array(corners) # p[11..12]: transformed TL, TR, BR, BL
	return {"ok": true, "skip": false, "tex_key": tex_key, "mask_key": mask_key, "params": params}


static func _pack_mesh_3d_rd_params(
	target_w: int,
	target_h: int,
	cmd: Dictionary,
	textures: Dictionary
) -> Dictionary:
	var uniforms: Dictionary = cmd["uniforms"]
	var raw_tris: Variant = uniforms.get("mesh_triangles", [])
	if typeof(raw_tris) != TYPE_ARRAY:
		return {"ok": true, "skip": true}
	var tris_arr: Array = raw_tris
	var tri_count: int = tris_arr.size() / 3
	if tri_count <= 0:
		return {"ok": true, "skip": true}

	var verts := PackedFloat32Array()
	verts.resize(tri_count * 3 * 8)
	for vi in range(tri_count * 3):
		var v: Array = tris_arr[vi]
		var base: int = vi * 8
		for k in range(8):
			verts[base + k] = float(v[k])

	var tex_keys: Dictionary = cmd["texture_keys"]
	var tex0_var: Variant = tex_keys.get("tex0", null)
	var tex_key: String = ""
	var tex_w: int = 1
	var tex_h: int = 1
	if tex0_var != null and typeof(tex0_var) == TYPE_STRING and not String(tex0_var).is_empty():
		tex_key = String(tex0_var)
		if not textures.has(tex_key):
			return _fail("Mesh diffuse texture is not registered: %s" % tex_key)
		var te: Dictionary = textures[tex_key]
		tex_w = maxi(1, int(te["width"]))
		tex_h = maxi(1, int(te["height"]))

	var tr_dict: Dictionary = cmd.get("transform", {})
	var eye_arr: Array = tr_dict.get("camera_eye", [0.0, 0.0, -1000.0])
	var tgt_arr: Array = tr_dict.get("camera_target", [0.0, 0.0, 0.0])
	var up_arr: Array = tr_dict.get("camera_up", [0.0, 1.0, 0.0])
	var cam_eye := Vector3(float(eye_arr[0]), float(eye_arr[1]), float(eye_arr[2]))
	var cam_tgt := Vector3(float(tgt_arr[0]), float(tgt_arr[1]), float(tgt_arr[2]))
	var cam_up_in := Vector3(float(up_arr[0]), float(up_arr[1]), float(up_arr[2]))

	# D3D9 left-handed camera basis matching upstream siglus_scene_vm sprite_camera_basis
	var fwd: Vector3 = (cam_tgt - cam_eye).normalized()
	if fwd.length_squared() < 1e-8:
		fwd = Vector3(0.0, 0.0, 1.0)
	var right: Vector3 = cam_up_in.cross(fwd).normalized()
	if right.length_squared() < 1e-8:
		right = Vector3(1.0, 0.0, 0.0)
	var up2: Vector3 = fwd.cross(right).normalized()

	var fov_deg: float = clampf(float(tr_dict.get("view_angle_deg", 45.0)), 1.0, 179.0)
	var tan_half_v: float = tan(deg_to_rad(fov_deg * 0.5))
	var aspect: float = float(target_w) / float(maxi(1, target_h))
	var tan_half_h: float = tan_half_v * aspect

	var ldir_arr: Array = uniforms.get("light_dir", [0.0, 0.0, 1.0])
	var ldiff_arr: Array = uniforms.get("light_diffuse", [1.0, 1.0, 1.0, 1.0])
	var lamb_arr: Array = uniforms.get("light_ambient", [0.2, 0.2, 0.2, 1.0])
	var u_alpha: float = clampf(float(int(uniforms.get("alpha", 255))) / 255.0, 0.0, 1.0)
	var u_tr: float = clampf(float(int(uniforms.get("tr", 255))) / 255.0, 0.0, 1.0)

	var params := PackedFloat32Array([
		# p[0]
		float(target_w), float(target_h), float(tex_w), float(tex_h),
		# p[1]
		float(tri_count), 1.0 if bool(uniforms.get("light_enabled", false)) else 0.0, u_alpha * u_tr, 0.0,
		# p[2]
		cam_eye.x, cam_eye.y, cam_eye.z, 0.0,
		# p[3]
		right.x, right.y, right.z, 0.0,
		# p[4]
		up2.x, up2.y, up2.z, 0.0,
		# p[5]
		fwd.x, fwd.y, fwd.z, 0.0,
		# p[6]
		tan_half_h, tan_half_v, 0.0, 0.0,
		# p[7]
		float(ldir_arr[0]), float(ldir_arr[1]), float(ldir_arr[2]), 0.0,
		# p[8]
		float(ldiff_arr[0]), float(ldiff_arr[1]), float(ldiff_arr[2]), 0.0,
		# p[9]
		float(lamb_arr[0]), float(lamb_arr[1]), float(lamb_arr[2]), 0.0,
	])
	return {"ok": true, "skip": false, "tex_key": tex_key, "verts": verts, "params": params}


static func _pack_emote_verts_array(raw_verts: Variant, default_blend_code: int) -> Dictionary:
	if typeof(raw_verts) != TYPE_ARRAY:
		return {"tri_count": 0, "verts": PackedFloat32Array()}
	var varr: Array = raw_verts
	if varr.is_empty():
		return {"tri_count": 0, "verts": PackedFloat32Array()}
	# New flat 18-float-per-vertex format from render_backend.rs
	if typeof(varr[0]) != TYPE_ARRAY:
		var vcount: int = varr.size() / 18
		var tri_count: int = vcount / 3
		if tri_count <= 0:
			return {"tri_count": 0, "verts": PackedFloat32Array()}
		var verts := PackedFloat32Array()
		verts.resize(tri_count * 3 * 18)
		for i in range(tri_count * 3 * 18):
			verts[i] = float(varr[i])
		return {"tri_count": tri_count, "verts": verts}
	# Legacy nested 16-float-per-vertex format (--verify-emote-gpu)
	var tri_count: int = varr.size() / 3
	if tri_count <= 0:
		return {"tri_count": 0, "verts": PackedFloat32Array()}
	var verts := PackedFloat32Array()
	verts.resize(tri_count * 3 * 18)
	for vi in range(tri_count * 3):
		var v: Array = varr[vi]
		var base: int = vi * 18
		for k in range(10):
			verts[base + k] = float(v[k])
		verts[base + 10] = float(default_blend_code)
		verts[base + 11] = float(v[10])
		verts[base + 12] = float(v[11])
		verts[base + 13] = float(v[12])
		verts[base + 14] = float(v[13])
		verts[base + 15] = float(v[14])
		verts[base + 16] = 0.0
		verts[base + 17] = float(v[15])
	return {"tri_count": tri_count, "verts": verts}


## Both color and nested stencil sources reference the same frame's texture table.
## Only previous-frame feedback may legitimately be absent (new render target).
static func _pack_emote_layer(size: Vector2i, raw_vertices: Variant, material: Variant, feedback: bool,
		textures: Dictionary, target: String, blend: int, phase := 0, reference := 0,
		projected_clip := false, scissor: Variant = null) -> Dictionary:
	var bounds := Vector4i(0, 0, size.x, size.y)
	if projected_clip:
		var validated := _validate_clip_opt(scissor, "E-mote projected target clip")
		if not validated.ok:
			return validated
		if validated.clip == null:
			return _fail("Projected E-mote clip missing target scissor")
		var c: Dictionary = validated.clip
		if c.left < 0 or c.top < 0 or c.right > size.x or c.bottom > size.y:
			return _fail("Projected E-mote clip outside target bounds")
		bounds = Vector4i(c.left, c.top, c.right, c.bottom)
	var vp := _pack_emote_verts_array(raw_vertices, blend)
	if int(vp.tri_count) == 0:
		return {"ok": true, "skip": true}
	var key: String
	if feedback:
		key = "__emote_feedback_%s" % target
		if not textures.has(key):
			return {"ok": true, "skip": true}
	elif material is String and not (material as String).is_empty():
		key = material
	else:
		return _fail("E-mote layer has no material or feedback reference")
	if not textures.has(key):
		return _fail("E-mote layer references unavailable texture '%s'" % key)
	var entry: Dictionary = textures[key]
	if projected_clip and (bounds.x == bounds.z or bounds.y == bounds.w):
		return {"ok": true, "skip": true}
	return {"ok": true, "skip": false, "tex_key": key, "verts": vp.verts,
		"params": PackedFloat32Array([size.x, size.y, entry.width, entry.height, vp.tri_count, blend, phase, reference,
			bounds.x, bounds.y, bounds.z, bounds.w, 1.0 if projected_clip else 0.0, 0.0, 0.0, 0.0])}


static func _pack_emote_sprite_rd_params(target_w: int, target_h: int, cmd: Dictionary,
		blend: int, textures: Dictionary, rt_name: String = "") -> Dictionary:
	var u: Dictionary = cmd.uniforms
	var projected: Variant = u.get("target_clip_projected", false)
	if not projected is bool:
		return _fail("Invalid E-mote target clip space flag")
	return _pack_emote_layer(Vector2i(target_w, target_h), u.get("vertices", u.get("emote_vertices", [])),
		cmd.texture_keys.get("tex0"), bool(u.get("is_feedback", false)), textures, rt_name, blend, 0, 0,
		projected, cmd.get("scissor_rect", null))


func _dispatch_emote_layer(target: RID, size: Vector2i, packed: Dictionary, stencil: RID, sources: Dictionary) -> Dictionary:
	if not packed.ok or packed.get("skip", false):
		return packed
	return _rd_backend.dispatch_emote_sprite(target, size.x, size.y, packed.tex_key, sources,
		packed.verts, packed.params, stencil)


func _dispatch_emote_stencils(target: RID, size: Vector2i, rt_name: String, stencil: RID,
		groups: Array, initial_ref: int, final_ref: int, sources: Dictionary, projected_clip := false) -> Dictionary:
	var current_ref := initial_ref
	for phase: int in [1, 2]:
		for group: Dictionary in groups:
			if int(group.get("phase", 0)) != phase:
				continue
			for source: Dictionary in group.get("sources", []):
				var layer := _pack_emote_layer(size, source.get("vertices", []), source.get("tex0"),
					bool(source.get("is_feedback", false)), sources, rt_name, 0, phase,
					current_ref if phase == 1 else final_ref, projected_clip, source.get("scissor_rect", null))
				var result := _dispatch_emote_layer(target, size, layer, stencil, sources)
				if not result.ok:
					return result
			if phase == 1:
				current_ref = mini(current_ref + 1, 255)
	return {"ok": true}


func _draw_emote(target: RID, size: Vector2i, rt_name: String, cmd: Dictionary, blend: int, sources: Dictionary) -> Dictionary:
	var color := _pack_emote_sprite_rd_params(size.x, size.y, cmd, blend, sources, rt_name)
	if not color.ok or color.get("skip", false):
		return color
	var groups: Variant = cmd.uniforms.get("stencil_groups", [])
	if not groups is Array:
		return _fail("Invalid E-mote stencil groups")
	if groups.is_empty():
		return _dispatch_emote_layer(target, size, color, RID(), sources)
	var initial_ref := int(cmd.depth_state.get("stencil_initial_reference", 0))
	var final_ref := int(cmd.depth_state.get("stencil_final_reference", 0))
	var stencil: RID = _rd_backend.create_stencil_buffer(size.x, size.y, initial_ref)
	if not stencil.is_valid():
		return _fail("Unable to create E-mote stencil buffer")
	var result := _dispatch_emote_stencils(target, size, rt_name, stencil, groups, initial_ref, final_ref, sources,
		bool(cmd.uniforms.get("target_clip_projected", false)))
	if result.ok:
		color.params[6] = 3.0
		color.params[7] = float(final_ref)
		result = _dispatch_emote_layer(target, size, color, stencil, sources)
	_rd_backend.free_rt_buffer(stencil)
	return result


## Frame-local view: draws may sample a new target immediately. History is
## committed only after a complete frame, so failures never poison the next draw.
class TargetFrame:
	var active := {}
	var staged := {}
	var cached_outputs := {}
	var sources: Dictionary
	var prior: Dictionary

	func _init(passes: Array, textures: Dictionary, previous: Dictionary) -> void:
		prior = previous
		for p: Dictionary in passes:
			if p.pass_kind == "emote_compose":
				active[p.render_target] = true
		if active.is_empty() and prior.is_empty():
			sources = textures
			return
		sources = textures.duplicate() # entries and their RGBA remain shared
		for target: String in prior:
			if not active.has(target):
				for name: String in [target, "__emote_feedback_" + target]:
					if is_same(sources.get(name), prior[target]):
						sources.erase(name)

	func previous(target: String, w: int, h: int) -> Dictionary:
		var owned: Dictionary = staged.get(target, prior.get(target, {}))
		var history := "__emote_feedback_" + target
		if not owned.is_empty() and owned.width == w and owned.height == h:
			sources[target] = owned
			if owned.get("feedback_ready", true): sources[history] = owned
			else: sources.erase(history)
			return owned
		sources.erase(history) # new ID/resize: never use another owner's pixels
		if is_same(sources.get(target), owned):
			sources.erase(target)
		return {}

	func stage(target: String, entry: Dictionary) -> Dictionary:
		var replaced: Dictionary = staged.get(target, {})
		staged[target] = entry
		sources[target] = entry
		if entry.get("feedback_ready", true): sources["__emote_feedback_" + target] = entry
		else: sources.erase("__emote_feedback_" + target)
		return replaced


## A cached immutable target remains a logical buffer without another upload.
## Allocate a writable copy only if a later pass actually writes/reads it as an RT.
static func _seed_target(frame: TargetFrame, target: String, w: int, h: int, clear: Variant, fallback: Variant = null) -> PackedByteArray:
	if clear == null and frame.cached_outputs.has(target):
		return frame.cached_outputs[target].rgba8
	return _clear_rgba8_buffer(w, h, clear if clear != null else fallback)


func _seal_emote_image(target: RID, size: Vector2i, version: String, feedback_ready := true) -> Dictionary:
	var lease: RefCounted = _rd_backend.seal_image_version(target)
	if lease == null: return {}
	return {"width": size.x, "height": size.y, "version": version, "image_lease": lease, "feedback_ready": feedback_ready}


func _retire_staged_target(entry: Dictionary) -> void:
	if entry.has("image_lease"):
		_rd_backend.retire_image_version(entry.image_lease)
	else:
		_rd_backend.invalidate_texture(entry.id)


func _can_stage_image_frame(frame: TargetFrame) -> bool:
	for entry: Dictionary in frame.staged.values():
		if not entry.has("image_lease") or not _rd_backend.can_stage_image_version(entry.image_lease):
			return false
	for entry: Dictionary in _emote_image_versions.values():
		if not _rd_backend.owns_image_version(entry.image_lease): return false
	return true


func _can_publish_image_frame(frame: TargetFrame) -> bool:
	for entry: Dictionary in frame.staged.values():
		if not entry.has("image_lease") or not _rd_backend.can_publish_image_version(entry.image_lease):
			return false
	for entry: Dictionary in _emote_image_versions.values():
		if not _rd_backend.owns_image_version(entry.image_lease): return false
	return true


func _finish_targets(frame: TargetFrame, accepted: bool, typed := false) -> bool:
	if not accepted:
		for entry: Dictionary in frame.staged.values():
			_retire_staged_target(entry)
		return true
	if typed:
		# Publish all valid new sealed leases before disturbing any old
		# accepted version. An unexpected refusal retires only the candidate.
		if not _can_publish_image_frame(frame):
			_finish_targets(frame,false,true)
			return false
		for entry: Dictionary in frame.staged.values():
			if not _rd_backend.publish_image_version(entry.image_lease):
				_finish_targets(frame,false,true)
				return false
		for target: String in _emote_image_versions.keys():
			if not frame.active.has(target) or frame.staged.has(target):
				_retire_staged_target(_emote_image_versions[target])
				_emote_image_versions.erase(target)
		for target: String in frame.staged:
			_emote_image_versions[target] = frame.staged[target]
		return true
	for target: String in _emote_targets.keys():
		if not frame.active.has(target):
			for name: String in [target, "__emote_feedback_" + target]:
				if is_same(_textures.get(name), _emote_targets[target]):
					_bind(_textures, name, {})
			_bind(_emote_targets, target, {})
	for target: String in frame.active:
		var entry: Dictionary = frame.staged.get(target, _emote_targets.get(target, {}))
		if not entry.is_empty():
			_bind(_emote_targets, target, entry)
			_bind(_textures, target, entry)
			_bind(_textures, "__emote_feedback_" + target, entry if entry.get("feedback_ready", true) else {})
	return true


static func _page_clip_distance(v: Array, plane: int) -> float:
	match plane:
		0: return float(v[3]) + float(v[0]) # left
		1: return float(v[3]) - float(v[0]) # right
		2: return float(v[3]) + float(v[1]) # bottom
		3: return float(v[3]) - float(v[1]) # top
		4: return float(v[2]) # near, Vulkan clip z
		_: return float(v[3]) - float(v[2]) # far


## Clip an actual planner triangle in homogeneous coordinates before the
## raster coverage quantization, just like the upstream fixed-function path.
static func _clip_page_polygon(poly: Array) -> Array:
	for plane in 6:
		if poly.is_empty(): return poly
		var clipped: Array = []
		var a: Array = poly.back()
		var da := _page_clip_distance(a, plane)
		for b: Array in poly:
			var db := _page_clip_distance(b, plane)
			# An on-plane endpoint is already emitted by its own iteration.
			if (da >= 0.0) != (db >= 0.0) and da != 0.0 and db != 0.0:
				var t := da / (da - db)
				var cut: Array = []
				for k in 6: cut.append(lerpf(float(a[k]), float(b[k]), t))
				clipped.append(cut)
			if db >= 0.0: clipped.append(b)
			a = b
			da = db
		poly = clipped
	return poly


static func _pack_wipe_option_vectors(wipe_type: int, uniforms: Dictionary) -> Dictionary:
	var options_var: Variant = uniforms.get("option", [])
	if not options_var is Array:
		return _fail("Invalid global WIPE options")
	var options: Array = options_var
	var packed := PackedFloat32Array()
	packed.resize(16)
	for i in mini(16, options.size()):
		var value: Variant = options[i]
		if not value is int and not value is float:
			return _fail("Invalid global WIPE option %d" % i)
		packed[i] = float(value)
		if not is_finite(packed[i]):
			return _fail("Non-finite global WIPE option %d" % i)
	var needs_effect := wipe_type in [220, 221, 230, 231, 240, 241, 242, 243, 901]
	if not needs_effect:
		if uniforms.has("effect_option3"):
			return _fail("Unexpected native WIPE effect constants for type %d" % wipe_type)
		return {"ok": true, "values": packed}
	var effect_var: Variant = uniforms.get("effect_option3", null)
	if not effect_var is Array or effect_var.size() != 4:
		return _fail("Missing native WIPE effect constants for type %d" % wipe_type)
	for i in 4:
		var value: Variant = effect_var[i]
		if not value is int and not value is float:
			return _fail("Invalid native WIPE effect constant %d" % i)
		packed[12 + i] = float(value)
		if not is_finite(packed[12 + i]):
			return _fail("Non-finite native WIPE effect constant %d" % i)
	if (wipe_type == 230 or wipe_type == 231) and packed[12] <= 0.0:
		return _fail("Invalid native mosaic cell size")
	return {"ok": true, "values": packed}


static func _pack_page_wipe_geometry(raw: Variant, wipe_type: int) -> Dictionary:
	if not raw is Array or raw.size() != (2 if wipe_type == 300 else 4):
		return _fail("Invalid native page wipe draw count")
	var packed := PackedFloat32Array()
	for draw: Variant in raw:
		if not draw is Dictionary or not draw.get("use_current", null) is bool:
			return _fail("Invalid native page wipe draw")
		var vertices: Variant = draw.get("vertices", null)
		if not vertices is Array or vertices.size() != 6:
			return _fail("Invalid native page wipe vertex count")
		for vertex: Variant in vertices:
			if not vertex is Array or vertex.size() != 6:
				return _fail("Invalid native page wipe vertex")
			for value: Variant in vertex:
				if not (value is int or value is float) or not is_finite(float(value)) or absf(float(value)) > 3.402823466e38:
					return _fail("Non-finite native page wipe vertex")
			if PackedFloat32Array([float(vertex[3])])[0] <= 0.0:
				return _fail("Invalid native page wipe clip w")
		for tri in 2:
			var poly := _clip_page_polygon(vertices.slice(tri * 3, tri * 3 + 3))
			# A triangle clipped against six planes has at most nine vertices.
			if poly.size() > 9: return _fail("Invalid clipped page polygon")
			for i in range(1, poly.size() - 1):
				for v: Array in [poly[0], poly[i], poly[i + 1]]:
					for value: Variant in v: packed.append(float(value))
					packed.append(1.0 if draw.use_current else 0.0)
					packed.append(0.0)
	return {"ok": true, "vertices": packed}


func _execute_draw_plan_rd_vulkan(
	lw: int,
	lh: int,
	passes: Array,
	rd_res: Dictionary,
	target_fb: Variant,
	detailed: bool,
	resident_target := RID(),
	resident_generation := 0,
	sampled_targets: Dictionary = {},
	direct_output := false
) -> Dictionary:
	var rt_rids: Dictionary = {} # rt_name -> RID
	var executed_passes: PackedStringArray = PackedStringArray()
	var retained_targets := PackedStringArray()
	var err_out: String = ""
	var page_geometry_approximate := false
	var typed := direct_output or not sampled_targets.is_empty()
	var resident := resident_target.is_valid()
	# Even an ordinary stateless pass after an accepted versioned frame
	# retires that history only when the next scene is actually accepted.
	var typed_history := typed or (resident and not _emote_image_versions.is_empty())
	var frame := TargetFrame.new(rd_res.rd_passes, _textures, _emote_image_versions if typed_history else _emote_targets)
	if not _rd_backend.begin_frame_batch(_aggregate_rd_commands):
		return _fail("RenderingDevice frame batch already active or unavailable")

	var direct := direct_output and resident
	var direct_token: RefCounted
	if direct:
		direct_token = _rd_backend.begin_direct_resident(resident_target,Vector2i(lw,lh),resident_generation)
		if direct_token == null:
			_rd_backend.finish_frame_batch()
			return _fail("Direct resident storage target unavailable")
		rt_rids["swapchain"] = resident_target

	for pi in range(passes.size()):
		var p_dict: Dictionary = passes[pi]
		var ppath: String = "plan.passes[%d]" % pi
		var pass_kind: String = rd_res.rd_passes[pi].pass_kind
		var rt_name: String = String(p_dict.get("render_target", "swapchain"))
		var clear_var: Variant = p_dict.get("clear_color", null)
		var rt_w: int = lw
		var rt_h: int = lh
		var tsize_var: Variant = p_dict.get("target_size", null)
		if typeof(tsize_var) == TYPE_ARRAY and (tsize_var as Array).size() == 2:
			rt_w = maxi(1, int((tsize_var as Array)[0]))
			rt_h = maxi(1, int((tsize_var as Array)[1]))

		var version: String = p_dict.get("target_version", "") if pass_kind == "emote_compose" else ""
		if pass_kind == "emote_compose":
			var previous := frame.previous(rt_name, rt_w, rt_h)
			if previous.is_empty() and version == "0":
				# Upstream creates a transparent version-zero target without usable history.
				if typed:
					var blank: RID = _rd_backend.create_rt_image(Vector2i(rt_w,rt_h),Color(0,0,0,0))
					previous = _seal_emote_image(blank,Vector2i(rt_w,rt_h),version,false)
					if previous.is_empty():
						_rd_backend.free_rt_buffer(blank)
						err_out = "Unable to create typed transparent version-zero target"
						break
				else:
					previous = _texture_entry(rt_w, rt_h, _clear_rgba8_buffer(rt_w, rt_h, [0.,0.,0.,0.]))
					previous.version = version
					previous.feedback_ready = false
				var unused := frame.stage(rt_name, previous)
				if not unused.is_empty(): _retire_staged_target(unused)
			if not version.is_empty() and previous.get("version") == version:
				if rt_rids.has(rt_name):
					_rd_backend.free_rt_buffer(rt_rids[rt_name])
					rt_rids.erase(rt_name)
				frame.cached_outputs[rt_name] = previous
				if detailed: retained_targets.append(rt_name)
				continue

		if direct and rt_name == "swapchain":
			# Full-screen WIPE writes every output pixel; ordinary main has
			# its own authored clear and draws directly into this same image.
			# A continuation with no clear preserves the completed backing.
			if not _is_wipe_pass(pass_kind) and clear_var != null:
				if not _rd_backend.clear_rt_image(resident_target,Vector2i(lw,lh),_quantized_clear_color(clear_var)):
					err_out = "Direct resident ordinary clear refused"
					break
		elif not rt_rids.has(rt_name) or clear_var != null:
			if rt_rids.has(rt_name):
				_rd_backend.free_rt_buffer(rt_rids[rt_name])
			if sampled_targets.has(rt_name):
				rt_rids[rt_name] = _rd_backend.create_rt_image(Vector2i(rt_w, rt_h), _quantized_clear_color(clear_var), sampled_targets[rt_name])
			else:
				var init_bytes: PackedByteArray = _seed_target(frame, rt_name, rt_w, rt_h, clear_var)
				rt_rids[rt_name] = _rd_backend.create_rt_buffer(init_bytes)
			if not (rt_rids[rt_name] as RID).is_valid():
				err_out = "Failed to allocate qualified frame target '%s'" % rt_name
				break
		var target_rid: RID = rt_rids[rt_name]
		# One GPU snapshot allocation per pass, refreshed only at the start of
		# each actual consecutive Overlay group. Every member borrows it.
		var overlay_snapshot := RID()
		var overlay_group := false

		var cmds: Array = p_dict["commands"]
		for ci in range(cmds.size()):
			var c_dict: Dictionary = cmds[ci]
			var cpath: String = "%s.commands[%d]" % [ppath, ci]
			var ckind: String = String(c_dict["kind"])
			if ckind != "sprite_2d": overlay_group = false

			if ckind == "clear":
				var u_clear: Dictionary = c_dict["uniforms"]
				_rd_backend.free_rt_buffer(target_rid)
				target_rid = _rd_backend.create_rt_buffer(_clear_rgba8_buffer(lw, lh, u_clear.get("clear_color", clear_var)))
				rt_rids[rt_name] = target_rid
			elif ckind == "sprite_2d":
				var prepared: Dictionary = rd_res.rd_passes[pi].draws[ci]
				var packed: Dictionary = _pack_sprite_2d_rd_params(lw, lh, c_dict, prepared.blend_code, c_dict.get("scissor_rect", null), frame.sources)
				if not bool(packed.get("ok", false)):
					err_out = String(packed.get("error", "pack sprite_2d failed"))
					break
				var overlay := int(prepared.blend_code) == 5
				# Upstream omits empty source/scissor clips from its draw list;
				# degenerate geometry still occupies a group boundary.
				if not overlay and not bool(packed.get("omitted_draw", false)):
					overlay_group = false
				if not bool(packed.get("skip", false)):
					if overlay and not overlay_group:
						var snapshot: Dictionary = _rd_backend.snapshot_overlay_backdrop(target_rid, lw, lh, overlay_snapshot)
						if not snapshot.ok:
							err_out = String(snapshot.error)
							break
						overlay_snapshot = snapshot.rid
						overlay_group = true
					var d_res: Dictionary = _rd_backend.dispatch_sprite_2d(
						target_rid, lw, lh,
						String(packed["tex_key"]), String(packed["mask_key"]),
						frame.sources, packed["params"], overlay_snapshot if overlay else RID()
					)
					if not bool(d_res.get("ok", false)):
						err_out = String(d_res.get("error", "dispatch_sprite_2d failed"))
						break
			elif ckind == "wipe_composite" or ckind == "page_wipe":
				var uniforms: Dictionary = c_dict["uniforms"]
				var tex_keys: Dictionary = c_dict["texture_keys"]
				var under_key: String = String(tex_keys.get("under", "rt_under"))
				var curr_key: String = String(tex_keys.get("current", "rt_current"))
				var next_key: String = String(tex_keys.get("next", "rt_next"))
				if not sampled_targets.is_empty() and (not rt_rids.has(curr_key) or not rt_rids.has(next_key) \
						or not _rd_backend._is_rt_image(rt_rids[curr_key]) or not _rd_backend._is_rt_image(rt_rids[next_key])):
					err_out = "Qualified current/next attachments missing"
					break
				if direct and (not rt_rids.has(under_key) or not _rd_backend._is_rt_image(rt_rids[under_key])):
					err_out = "Direct resident UNDER image attachment missing"
					break
				if not rt_rids.has(under_key):
					rt_rids[under_key] = _rd_backend.create_rt_buffer(_seed_target(frame, under_key, lw, lh, null, [0., 0., 0., 1.]))
				if not rt_rids.has(curr_key):
					rt_rids[curr_key] = _rd_backend.create_rt_buffer(_seed_target(frame, curr_key, lw, lh, null, [0., 0., 0., 0.]))
				if not rt_rids.has(next_key):
					rt_rids[next_key] = _rd_backend.create_rt_buffer(_seed_target(frame, next_key, lw, lh, null, [0., 0., 0., 0.]))
				var mask_key: String = ""
				var mask_w: int = 1
				var mask_h: int = 1
				var has_mask: float = 0.0
				var mv: Variant = tex_keys.get("mask", null)
				if mv != null and typeof(mv) == TYPE_STRING and not String(mv).is_empty():
					mask_key = String(mv)
					if not frame.sources.has(mask_key):
						err_out = "Declared wipe mask texture is not registered: %s" % mask_key
						break
					var me: Dictionary = frame.sources[mask_key]
					mask_w = maxi(1, int(me["width"]))
					mask_h = maxi(1, int(me["height"]))
					has_mask = 1.0
				var wt: int = int(uniforms.get("wipe_type", 0))
				if pass_kind == "page_wipe_300":
					wt = 300
				elif pass_kind == "page_wipe_301":
					wt = 301
				var w_params := PackedFloat32Array([
					float(lw), float(lh), float(wt), clampf(float(uniforms.get("progress", 0.0)), 0.0, 1.0),
					has_mask, float(mask_w), float(mask_h), 0.0,
				])
				var options := _pack_wipe_option_vectors(wt, uniforms)
				if not options.ok:
					err_out = String(options.error)
					break
				w_params.append_array(options.values)
				if wt == 300 or wt == 301:
					if uniforms.has("page_draws"):
						var page := _pack_page_wipe_geometry(uniforms.page_draws, wt)
						if not page.ok:
							err_out = String(page.error)
							break
						w_params[7] = float(page.vertices.size() / 24)
						w_params.append_array(page.vertices)
					else:
						# Keep historical authored DrawPlan compatibility, but do
						# not qualify the old straight split as native page geometry.
						page_geometry_approximate = true
						w_params[7] = -1.0
				var wd_res: Dictionary = _rd_backend.dispatch_wipe_composite(
					target_rid, rt_rids[under_key], rt_rids[curr_key], rt_rids[next_key],
					lw, lh, mask_key, frame.sources, w_params
				)
				if not bool(wd_res.get("ok", false)):
					err_out = String(wd_res.get("error", "dispatch_wipe_composite failed"))
					break
			elif ckind == "mesh_3d":
				var mp: Dictionary = _pack_mesh_3d_rd_params(lw, lh, c_dict, frame.sources)
				if not bool(mp.get("ok", false)):
					err_out = String(mp.get("error", "pack mesh_3d failed"))
					break
				if not bool(mp.get("skip", false)):
					var md_res: Dictionary = _rd_backend.dispatch_mesh_3d(
						target_rid, lw, lh, String(mp["tex_key"]), frame.sources, mp["verts"], mp["params"]
					)
					if not bool(md_res.get("ok", false)):
						err_out = String(md_res.get("error", "dispatch_mesh_3d failed"))
						break
			elif ckind == "emote_sprite":
				var prepared: Dictionary = rd_res.rd_passes[pi].draws[ci]
				var draw := _draw_emote(target_rid, Vector2i(rt_w, rt_h), rt_name, c_dict, prepared.blend_code, frame.sources)
				if not draw.ok:
					err_out = "%s: %s" % [cpath, draw.get("error", "E-mote draw failed")]
					break
			elif ckind == "shadow_caster" or ckind == "emote_stencil":
				pass
			else:
				err_out = "%s: unhandled command kind '%s'" % [cpath, ckind]
				break

		# Retire the backdrop after its last logical borrower. Recorded GPU
		# commands may still own it until the shared batch fence.
		if overlay_snapshot.is_valid(): _rd_backend.free_rt_buffer(overlay_snapshot)
		if not err_out.is_empty():
			break
		if pass_kind == "emote_compose":
			var entry: Dictionary
			if typed:
				entry = _seal_emote_image(rt_rids[rt_name],Vector2i(rt_w,rt_h),version)
				if entry.is_empty():
					err_out = "Incomplete typed E-mote image '%s'" % rt_name
					break
				rt_rids.erase(rt_name) # Staged immutable lease owns the same physical image.
			else:
				var rgba: PackedByteArray = _rd_backend.readback_rt_buffer(rt_rids[rt_name])
				if rgba.size() != rt_w * rt_h * 4:
					err_out = "Incomplete E-mote target '%s'" % rt_name
					break
				entry = _texture_entry(rt_w, rt_h, rgba)
				entry.version = version
			var replaced := frame.stage(rt_name, entry)
			if not replaced.is_empty(): _retire_staged_target(replaced)
		if detailed: executed_passes.append(pass_kind)

	var final_rgba: PackedByteArray = PackedByteArray()
	if err_out.is_empty():
		if direct:
			if rt_rids.get("swapchain") != resident_target:
				err_out = "Direct resident output backing changed"
		elif resident:
			if not rt_rids.has("swapchain") or not _rd_backend.resolve_resident_target(
					rt_rids["swapchain"], resident_target, Vector2i(lw, lh), resident_generation):
				err_out = "Failed to resolve actual main-graph frame to resident texture"
		elif rt_rids.has("swapchain"):
			final_rgba = _rd_backend.readback_rt_buffer(rt_rids["swapchain"])
		elif frame.cached_outputs.has("swapchain"):
			final_rgba = frame.cached_outputs["swapchain"].rgba8
		else:
			err_out = "Render IR provided no presentable swapchain"

	if direct:
		# Required provisional seals must exist before the final image-write
		# proof becomes a staged output. No history is published here.
		if err_out.is_empty() and not _can_stage_image_frame(frame):
			err_out = "Incomplete direct resident image version candidate"
		if not _rd_backend.finish_direct_resident(direct_token,resident_target,Vector2i(lw,lh),resident_generation,err_out.is_empty()) and err_out.is_empty():
			err_out = "Direct resident image-write receipt refused"
		rt_rids.erase("swapchain") # loan only; physical target stays with ping-pong owner

	# On failure this also fences any earlier queued work before releasing
	# frame targets; it cannot publish a provisional E-mote history.
	_rd_backend.finish_frame_batch()
	for k in rt_rids.keys():
		_rd_backend.free_rt_buffer(rt_rids[k])

	if typed_history and err_out.is_empty() and not _can_publish_image_frame(frame):
		err_out = "Staged image version publication invalid"
		if resident: _rd_backend.invalidate_resident_generation(resident_target,Vector2i(lw,lh),resident_generation)
	if not err_out.is_empty():
		_finish_targets(frame, false, typed_history)
		return _fail(err_out)
	if resident:
		# This is a recorded GPU submission, not a scanout or a history
		# acknowledgment. Put provisional versions behind the exact scene
		# acceptance receipt; the next frame cannot consume them early.
		var reused := 0
		var retiring := 0
		if typed_history:
			for name: String in frame.active:
				if not frame.staged.has(name) and frame.prior.has(name): reused += 1
			for name: String in frame.prior:
				if not frame.active.has(name) or frame.staged.has(name): retiring += 1
		# Exact same-version reuse changes no owned history. It needs only
		# the existing physical scene handoff, not a new commit round trip.
		var needs_scene_commit := typed_history and (not frame.staged.is_empty() or retiring > 0)
		var stats: Dictionary = _rd_backend.get_batch_stats()
		if direct:
			stats["upstream_reference_fallback"] = rd_res.get("upstream_reference_fallback",false)
		if typed_history:
			stats["history_candidate_versions"] = frame.staged.size()
			stats["history_reused_versions"] = reused
			stats["history_retiring_versions"] = retiring
			stats["history_prior_versions"] = frame.prior.size()
		if needs_scene_commit:
			_resident_history = {"target":resident_target,"size":Vector2i(lw,lh),
				"generation":resident_generation,"frame":frame,"reused":reused,"retiring":retiring}
		elif not _finish_targets(frame,true,typed_history):
			_rd_backend.invalidate_resident_generation(resident_target,Vector2i(lw,lh),resident_generation)
			return _fail("Frame target version commit failed")
		_last_execution_backend = "rd_vulkan_resident"
		return {"ok": true, "width": lw, "height": lh, "generation": resident_generation,
			"texture_rid": resident_target, "execution_backend": _last_execution_backend,
			"needs_scene_commit":needs_scene_commit,"batch_stats": stats}
	if final_rgba.size() != lw * lh * 4:
		_finish_targets(frame, false, typed)
		return _fail("RenderingDevice did not produce a complete RGBA8 frame")

	if target_fb != null and not target_fb.present_rgba8(Vector2i(lw, lh), final_rgba):
		_finish_targets(frame, false, typed)
		return _fail("Unable to bind the Render IR frame to its presentation surface")

	if not _finish_targets(frame, true, typed): return _fail("Frame target version commit failed")
	_last_execution_backend = "rd_vulkan"
	_last_capture = {
		"width": lw,
		"height": lh,
		"format": "RGBA8",
		"byte_len": final_rgba.size(),
		"rgba8": final_rgba,
	}
	if not detailed:
		return {"ok": true, "page_geometry_approximate": true} if page_geometry_approximate else {"ok": true}
	var response := {
		"ok": true,
		"width": lw,
		"height": lh,
		"rgba8": final_rgba,
		"frame_capture": get_last_frame_capture(),
		"executed_passes": executed_passes,
		"retained_targets": retained_targets,
		"rd_passes": rd_res["rd_passes"],
		"execution_backend": "rd_vulkan",
		"rd_device_name": get_rd_device_name(),
		"batch_stats": _rd_backend.get_batch_stats(),
	}
	if page_geometry_approximate: response["page_geometry_approximate"] = true
	if typed:
		response["sampled_wipe_targets"] = 2
		response["typed_emote_targets"] = frame.active.size()
		response["retained_image_versions"] = _rd_backend.image_version_count()
	return response


# First resident scope: one independent ordinary main pass, using the same
# renderer validator/packer and source pixels. Persistent history, mesh/wipe
# and unsupported scopes still belong to the existing qualified local path.
func _resident_scope(plan: Dictionary, rd_res: Dictionary) -> Dictionary:
	if not rd_res.ok:
		return rd_res
	var size := Vector2i(int(rd_res.logical_size[0]), int(rd_res.logical_size[1]))
	var passes: Array = plan.passes
	if size.x > 8192 or size.y > 8192 or passes.size() != 1 			or rd_res.rd_passes[0].pass_kind != "main_scene" 			or passes[0].get("render_target", "swapchain") != "swapchain" 			or passes[0].has("target_size") or passes[0].has("target_version"):
		return _fail("Plan is not an independent ordinary resident main pass")
	var commands: Array = passes[0].commands
	var target_count := 1
	var overlay := false
	var gpu_commands := 1 # final resolve
	for i in commands.size():
		var cmd: Dictionary = commands[i]
		match cmd.kind:
			"clear":
				target_count += 1
			"sprite_2d":
				gpu_commands += 1
				if int(rd_res.rd_passes[0].draws[i].blend_code) == 5:
					overlay = true
					gpu_commands += 1 # conservative one copy per Overlay draw
				for key: Variant in cmd.texture_keys.values():
					if key is String and (key.begins_with("rt_") 							or key.begins_with("__emote_") or key == "swapchain"):
						return _fail("Resident ordinary pass cannot borrow a historical target")
			_:
				return _fail("Unsupported resident command kind")
	if overlay: target_count += 1 # one reused backdrop buffer
	if gpu_commands > _CommandBatch.MAX_COMMANDS 			or target_count * size.x * size.y * 4 > _CommandBatch.MAX_RETIRED_BYTES:
		return _fail("Resident ordinary pass exceeds the bounded frame resources")
	return {"ok": true, "size": size}


func _resident_direct_scope(plan: Dictionary, rd_res: Dictionary) -> Dictionary:
	if not rd_res.ok: return rd_res
	var has_wipe := false
	for row: Dictionary in rd_res.rd_passes:
		if _is_wipe_pass(row.pass_kind):
			has_wipe = true
			break
	var qualified := _sampled_wipe_scope(plan,rd_res) if has_wipe else _typed_ordinary_scope(plan,rd_res)
	if not qualified.ok: return qualified
	var size := Vector2i(rd_res.logical_size[0],rd_res.logical_size[1])
	var surface_count := 4 if has_wipe else 1 # exact borrowed final image included
	var commands := 3 if has_wipe else 1 # actual scene or authored ordinary clear
	var bytes := size.x * size.y * 4 * surface_count
	var under := ""
	if has_wipe:
		for i in plan.passes.size():
			if _is_wipe_pass(rd_res.rd_passes[i].pass_kind):
				under = String(plan.passes[i].commands[0].texture_keys.under)
				break
		if under.is_empty() or qualified.targets.has(under): return _fail("Direct resident UNDER source is not distinct")
		qualified.targets[under] = false
	for entry: Dictionary in _emote_image_versions.values():
		bytes += entry.width * entry.height * 4
	for i in plan.passes.size():
		var p: Dictionary = plan.passes[i]
		var extent := size
		if rd_res.rd_passes[i].pass_kind == "emote_compose":
			extent = Vector2i(int(p.target_size[0]),int(p.target_size[1]))
			# Conservative version-zero and new-version backing allowance.
			bytes += extent.x * extent.y * 4 * 2
			commands += 2
		var overlay := false
		for j in p.commands.size():
			var cmd: Dictionary = p.commands[j]
			if cmd.kind not in ["sprite_2d","mesh_3d","wipe_composite","page_wipe","emote_sprite"]:
				return _fail("Unqualified direct resident producer")
			commands += 1
			if cmd.kind == "sprite_2d" and int(rd_res.rd_passes[i].draws[j].blend_code) == 5:
				overlay = true
				commands += 1
			if cmd.kind == "emote_sprite":
				var groups: Array = cmd.uniforms.get("stencil_groups",[])
				if not groups.is_empty():
					bytes += extent.x * extent.y * 4
					for group: Dictionary in groups: commands += group.get("sources",[]).size()
		if overlay:
			bytes += extent.x * extent.y * 4
			if p.render_target == under: qualified.targets[under] = true
	if commands > _CommandBatch.MAX_COMMANDS or bytes > _CommandBatch.MAX_RETIRED_BYTES:
		return _fail("Direct resident frame exceeds shared resource budget")
	return {"ok":true,"size":size,"targets":qualified.targets,"has_wipe":has_wipe,
		"upstream_reference_fallback":qualified.get("upstream_reference_fallback",false)}

func resident_direct_plan_supported(plan: Variant) -> bool:
	var rd_res := _prepare_plan(plan,false)
	return rd_res.ok and _resident_direct_scope(plan,rd_res).ok


func resident_plan_supported(plan: Variant) -> bool:
	var rd_res := _prepare_plan(plan, false)
	return rd_res.ok and _resident_scope(plan, rd_res).ok


## Called by the shared scene presentation owner only after accepted scene
## binding (or its explicit rejection), without a GPU fence or readback.
func finalize_resident_frame(target: RID, generation: int, accepted: bool) -> Dictionary:
	if not _resident_thread_allowed() or not _owns_resident_backend() or _resident_history.is_empty() 			or _resident_history.target != target or _resident_history.generation != generation:
		return _fail("Resident history finalization lost its exact generation/target")
	var pending := _resident_history
	var frame: TargetFrame = pending.frame
	var produced := frame.staged.size()
	var ok := _finish_targets(frame,accepted,true)
	_resident_history = {}
	if not accepted or not ok:
		if not _rd_backend.invalidate_resident_generation(target,pending.size,generation): ok = false
	return {"ok":ok,"finalized":true,"published_versions":produced if accepted and ok else 0,
		"discarded_versions":produced if not accepted or not ok else 0,
		"reused_versions":int(pending.reused) if accepted and ok else 0,
		"retired_versions":int(pending.retiring) if accepted and ok else 0,
		"retained_versions":_emote_image_versions.size()}


func execute_resident_draw_plan(plan: Variant, target: RID, generation: int) -> Dictionary:
	if not _resident_thread_allowed() or not RenderingServer.is_on_render_thread() or not _owns_resident_backend() or not _resident_history.is_empty():
		return _fail("Resident draw requires an available owned main-graph renderer")
	_last_execution_backend = ""
	_last_capture = {}
	var rd_res := _prepare_plan(plan, false)
	if not rd_res.ok: return rd_res
	var eligible := _resident_scope(plan, rd_res)
	var sampled := {}
	var direct: bool = _require_direct_resident or not eligible.ok
	if direct:
		eligible = _resident_direct_scope(plan,rd_res)
		if not eligible.ok: return eligible
		var enabled: Dictionary = _rd_backend.enable_typed_targets(eligible.has_wipe)
		if not enabled.ok: return enabled
		sampled = eligible.targets
		rd_res["upstream_reference_fallback"] = eligible.upstream_reference_fallback
	var size: Vector2i = eligible.size
	if not _rd_backend.accepts_resident_target(target, size, generation):
		return _fail("Wrong resident output owner, dimensions or generation")
	return _execute_draw_plan_rd_vulkan(size.x, size.y, plan.passes, rd_res,
		null, false, target, generation, sampled,direct)



## Initial strict qualification: independently cleared full-size scenes, one
## composite with optional output draws and existing nonhistory producers.
## Overlay uses only its necessary pre-group snapshot; other unsupported
## effects/history and missing-input synthesis remain refused.
## Names come from the already validated command's explicit target bindings.
static func _sampled_source_allowed(key: Variant, auxiliary: Dictionary, names: Dictionary, allow_aux := true) -> bool:
	if not key is String: return true
	if auxiliary.has(key): return allow_aux
	return not (names.has(key) or key.begins_with("rt_") or key.begins_with("__emote_") or key == "swapchain")


static func _valid_sampled_clear(value: Variant) -> bool:
	if not value is Array or value.size() != 4: return false
	for color: Variant in value:
		if not (color is float or color is int) or not is_finite(float(color)): return false
	return true


static func _sampled_stencil_sources(cmd: Dictionary, auxiliary: Dictionary, names: Dictionary, feedback_allowed: bool) -> bool:
	var groups: Variant = cmd.uniforms.get("stencil_groups",[])
	if not groups is Array: return false
	for group: Variant in groups:
		if not group is Dictionary or not group.get("sources",[]) is Array: return false
		for source: Variant in group.get("sources",[]):
			if not source is Dictionary: return false
			if (source.get("is_feedback",false) and not feedback_allowed) or not _sampled_source_allowed(source.get("tex0"),auxiliary,names):
				return false
	return true


static func _typed_auxiliary_scope(plan: Dictionary, rd_res: Dictionary) -> Dictionary:
	var passes: Array = plan.passes
	var first := 0
	var auxiliary := {}
	var aux_bytes := 0
	# Existing versioned E-mote compose plans remain their ordinary ordered
	# producer passes, but their completed targets become immutable GPU
	# texture sources. No unproduced target name or other engine history.
	while first < passes.size() and rd_res.rd_passes[first].pass_kind == "emote_compose":
		var aux: Dictionary = passes[first]
		var name := String(aux.get("render_target", ""))
		var dimensions: Variant = aux.get("target_size")
		if name.is_empty() or name == "swapchain" or auxiliary.has(name) or not _valid_target_version(aux.get("target_version")) \
				or not dimensions is Array or dimensions.size() != 2 or not _valid_sampled_clear(aux.get("clear_color")):
			return _fail("Typed E-mote prepass lacks exact target version/extent/clear")
		var asize := Vector2i(int(dimensions[0]),int(dimensions[1]))
		if asize.x <= 0 or asize.y <= 0 or asize.x > 8192 or asize.y > 8192:
			return _fail("Typed E-mote prepass extent invalid")
		aux_bytes += asize.x * asize.y * 4
		for cmd: Dictionary in aux.commands:
			if cmd.kind != "emote_sprite" or not _sampled_source_allowed(cmd.texture_keys.get("tex0"),auxiliary,{}):
				return _fail("Typed E-mote source/prepass not qualified")
			if not _sampled_stencil_sources(cmd,auxiliary,{},true): return _fail("Typed E-mote stencil source not qualified")
		auxiliary[name] = false
		first += 1
	return {"ok":true,"first":first,"targets":auxiliary,"bytes":aux_bytes}


static func _typed_ordinary_scope(plan: Dictionary, rd_res: Dictionary) -> Dictionary:
	var size := Vector2i(int(rd_res.logical_size[0]),int(rd_res.logical_size[1]))
	if size.x > 8192 or size.y > 8192: return _fail("Ordinary direct extent exceeds bounded resources")
	var aux := _typed_auxiliary_scope(plan,rd_res)
	if not aux.ok: return aux
	var first: int = aux.first
	var passes: Array = plan.passes
	if passes.size() != first+1 or rd_res.rd_passes[first].pass_kind != "main_scene":
		return _fail("Ordinary direct requires one independent authored main pass")
	var main: Dictionary = passes[first]
	if main.get("render_target") != "swapchain" or main.has("target_size") or main.has("target_version") 			or not _valid_sampled_clear(main.get("clear_color")):
		return _fail("Ordinary direct requires exact final extent and authored clear")
	# Same typed source restrictions as the ordinary scenes inside WIPE.
	var checked := _typed_scene_commands(main,aux.targets,{})
	if not checked.ok: return checked
	return {"ok":true,"targets":aux.targets}


static func _typed_scene_commands(p: Dictionary, auxiliary: Dictionary, names: Dictionary) -> Dictionary:
	for j in p.commands.size():
		var cmd: Dictionary = p.commands[j]
		if cmd.kind not in ["sprite_2d","mesh_3d","emote_sprite"]: return _fail("Typed scene contains unqualified draw")
		for field: Variant in cmd.texture_keys:
			if not _sampled_source_allowed(cmd.texture_keys[field],auxiliary,names,field == "tex0" and cmd.kind != "mesh_3d"):
				return _fail("Typed scene unqualified source/history binding")
		if cmd.kind == "emote_sprite":
			if bool(cmd.uniforms.get("is_feedback",false)): return _fail("E-mote feedback requires explicit retained prepass version")
			if not _sampled_stencil_sources(cmd,auxiliary,names,false): return _fail("Unqualified E-mote stencil history")
	return {"ok":true}


static func _is_wipe_pass(kind: String) -> bool:
	return kind in ["wipe_composite","page_wipe_300","page_wipe_301"]


# Match the upstream built-in mask generator's finite type set, actual
# authored movement/raster/mosaic/blur/rotate/page families and its three
# explicitly authored reference fallback selectors. Never silently admit
# an arbitrary unknown effect or missing page geometry.
static func _typed_wipe_effect_supported(kind: int) -> bool:
	return kind in [0,1,2,3,5,6,10,11,20,21,22,30,31,32,40,41,42,43,44,50,
		60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,
		80,81,82,83,90,91,92,93,100,101,102,110,111,120,121,122,
		130,131,132,140,141,142,150,151,152,199,200,210,211,212,213,214,215,
		220,221,230,231,240,241,242,243,300,301,900,901]


static func _sampled_wipe_scope(plan: Dictionary, rd_res: Dictionary) -> Dictionary:
	var size := Vector2i(int(rd_res.logical_size[0]),int(rd_res.logical_size[1]))
	var passes: Array = plan.passes
	if size.x > 8192 or size.y > 8192: return _fail("Sampled WIPE extent exceeds bounded resources")
	var aux := _typed_auxiliary_scope(plan,rd_res)
	if not aux.ok: return aux
	var first: int = aux.first
	var auxiliary: Dictionary = aux.targets
	var aux_bytes: int = aux.bytes
	if passes.size() - first not in [4,5]: return _fail("Sampled WIPE requires three independent scenes and one composite")
	var composite: Dictionary = passes[first+3]
	if composite.get("render_target") != "swapchain" or composite.commands.size() != 1 or composite.commands[0].kind not in ["wipe_composite","page_wipe"]:
		return _fail("Sampled WIPE proof requires one composite")
	var command: Dictionary = composite.commands[0]
	var wt := int(command.uniforms.get("wipe_type", -1))
	if not _typed_wipe_effect_supported(wt): return _fail("Sampled WIPE effect not yet qualified")
	var composite_kind: String = rd_res.rd_passes[first+3].pass_kind
	if not _is_wipe_pass(composite_kind) or (wt in [300,301]) != (command.kind == "page_wipe"):
		return _fail("Sampled WIPE pass and effect disagree")
	if wt in [300,301]:
		var page := _pack_page_wipe_geometry(command.uniforms.get("page_draws"),wt)
		if not page.ok: return _fail("Direct page requires complete native geometry")
	var options := _pack_wipe_option_vectors(wt,command.uniforms)
	if not options.ok: return options
	var mask: Variant = command.texture_keys.get("mask")
	var scenes := [command.texture_keys.get("under"), command.texture_keys.get("current"), command.texture_keys.get("next")]
	var names := {}
	for name: Variant in scenes:
		if not name is String or name.is_empty() or name == "swapchain" or names.has(name) or auxiliary.has(name):
			return _fail("Sampled WIPE requires three distinct explicit input targets")
		names[name] = true
	if mask != null and (not mask is String or mask.is_empty() or not _sampled_source_allowed(mask,auxiliary,names,false)):
		return _fail("Sampled WIPE mask must be an immutable native texture")
	var sampled := {scenes[1]: false, scenes[2]: false}
	var seen := {}
	for i in range(first, passes.size()):
		var p: Dictionary = passes[i]
		var name: String = String(p.get("render_target", ""))
		if p.has("target_size") or p.has("target_version"): return _fail("Sampled WIPE requires full-size independent targets")
		if i == first+4:
			if name != "swapchain" or p.get("clear_color") != null: return _fail("WIPE continuation must draw onto the completed output")
		else:
			if seen.has(name) or (i < first+3 and not names.has(name)) or not _valid_sampled_clear(p.get("clear_color")):
				return _fail("Sampled WIPE requires one explicit clear per independent target")
			seen[name] = true
		if i == first+3: continue
		if rd_res.rd_passes[i].pass_kind != "main_scene": return _fail("Sampled WIPE scene is not ordinary draw commands")
		var checked := _typed_scene_commands(p,auxiliary,names)
		if not checked.ok: return checked
		for j in p.commands.size():
			if p.commands[j].kind == "sprite_2d" and sampled.has(name) and int(rd_res.rd_passes[i].draws[j].blend_code) == 5:
				sampled[name] = true
	var image_count := 2
	for copied: bool in sampled.values():
		if copied: image_count += 1
	if aux_bytes + size.x * size.y * image_count * 4 > _CommandBatch.MAX_RETIRED_BYTES:
		return _fail("Sampled WIPE attachments exceed bounded frame resources")
	sampled.merge(auxiliary)
	# These are upstream-defined reference results only, not recovered
	# original effect semantics. Preserve the fact in the actual resident
	# work receipt instead of labelling them complete native parity.
	var reference_fallback: bool = wt in [3,6,199] or (mask == null and (
		(wt >= 5 and wt < 200 and wt != 50) or wt in [900,901]))
	return {"ok": true, "targets": sampled,"upstream_reference_fallback":reference_fallback}


## Direct/diagnostic callers retain full descriptors, capture, and digest by default.
## Normal gameplay only needs success; get_last_frame_capture() remains available.
func execute_draw_plan(plan: Variant, target_fb: Variant = null, detailed: bool = true) -> Dictionary:
	if not _emote_image_versions.is_empty(): return _fail("Typed image history must be explicitly cleared before ordinary execution")
	return _execute_local_plan(plan, target_fb, detailed, false)


func execute_sampled_wipe_validation(plan: Variant) -> Dictionary:
	if not _emote_targets.is_empty(): return _fail("Existing CPU E-mote history is not a typed image version")
	return _execute_local_plan(plan, null, true, true)


func _execute_local_plan(plan: Variant, target_fb: Variant, detailed: bool, require_sampled_wipe: bool) -> Dictionary:
	if not _resident_thread_allowed():
		return _fail("Renderer draw requires its device owner thread")
	if _owns_resident_backend():
		return _fail("A main-graph renderer requires explicit resident output ownership")
	_last_execution_backend = ""
	_last_capture = {}
	var rd_res := _prepare_plan(plan, detailed)
	if not rd_res.ok: return rd_res
	var lw: int = rd_res.logical_size[0]
	var lh: int = rd_res.logical_size[1]
	var passes: Array = plan.passes

	var sampled_targets := {}
	if require_sampled_wipe:
		var eligible := _sampled_wipe_scope(plan, rd_res)
		if not eligible.ok: return eligible
		sampled_targets = eligible.targets
	var rd_init: Dictionary = _ensure_rd_backend()
	if not bool(rd_init.get("ok", false)):
		return rd_init
	if require_sampled_wipe:
		var enabled: Dictionary = _rd_backend.enable_sampled_wipe_targets()
		if not enabled.ok: return enabled
	return _execute_draw_plan_rd_vulkan(lw, lh, passes, rd_res, target_fb, detailed, RID(), 0, sampled_targets)
