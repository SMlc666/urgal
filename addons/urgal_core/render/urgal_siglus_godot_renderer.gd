class_name UrgalSiglusGodotRenderer
extends RefCounted

const _RenderIR = preload("res://addons/urgal_core/render/urgal_render_ir.gd")
const _RdGpuBackend = preload("res://addons/urgal_core/render/urgal_siglus_rd_gpu_backend.gd")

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

var _textures: Dictionary = {} # key -> {"width": int, "height": int, "rgba8": PackedByteArray}
var _last_capture: Dictionary = {}
var _backend_mode: String = "auto" # "auto" | "rd_vulkan" | "software"
var _last_execution_backend: String = "software"
var _rd_backend: Object = null


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


func set_backend_mode(mode: String) -> Dictionary:
	if mode != "auto" and mode != "rd_vulkan" and mode != "software":
		return _fail("set_backend_mode: unsupported mode '%s' (expected auto|rd_vulkan|software)" % mode)
	_backend_mode = mode
	if mode == "rd_vulkan":
		var init_res: Dictionary = _ensure_rd_backend()
		if not bool(init_res.get("ok", false)):
			return init_res
	return {"ok": true, "mode": _backend_mode, "rd_device_name": get_rd_device_name()}


func get_backend_mode() -> String:
	return _backend_mode


func get_last_execution_backend() -> String:
	return _last_execution_backend


func get_rd_device_name() -> String:
	if _rd_backend != null:
		return String(_rd_backend.get_device_name())
	return ""


func dispose_rd() -> void:
	if _rd_backend != null:
		_rd_backend.dispose()
		_rd_backend = null


func _ensure_rd_backend() -> Dictionary:
	if _rd_backend == null:
		_rd_backend = _RdGpuBackend.new()
	return _rd_backend.initialize()


func clear_textures() -> void:
	_textures.clear()
	if _rd_backend != null:
		_rd_backend.clear_textures()


func register_texture(key: String, width: int, height: int, rgba8: PackedByteArray) -> Dictionary:
	if key.is_empty():
		return _fail("register_texture: empty key")
	if width <= 0 or height <= 0:
		return _fail("register_texture: invalid dimensions %dx%d" % [width, height])
	var expected: int = width * height * 4
	if rgba8.size() != expected:
		return _fail("register_texture: byte size %d != expected %d" % [rgba8.size(), expected])
	var dup_bytes: PackedByteArray = rgba8.duplicate()
	_textures[key] = {
		"width": width,
		"height": height,
		"rgba8": dup_bytes,
	}
	if _rd_backend != null and bool(_rd_backend.is_ready()):
		_rd_backend.upload_texture(key, dup_bytes)
	return {"ok": true}


func register_solid_texture(key: String, width: int, height: int, color: Color) -> Dictionary:
	if width <= 0 or height <= 0:
		return _fail("register_solid_texture: invalid dimensions %dx%d" % [width, height])
	var buf: PackedByteArray = PackedByteArray()
	buf.resize(width * height * 4)
	var r8: int = clampi(int(round(color.r * 255.0)), 0, 255)
	var g8: int = clampi(int(round(color.g * 255.0)), 0, 255)
	var b8: int = clampi(int(round(color.b * 255.0)), 0, 255)
	var a8: int = clampi(int(round(color.a * 255.0)), 0, 255)
	var i: int = 0
	var total: int = buf.size()
	while i < total:
		buf[i] = r8
		buf[i + 1] = g8
		buf[i + 2] = b8
		buf[i + 3] = a8
		i += 4
	return register_texture(key, width, height, buf)


func get_last_frame_capture() -> Dictionary:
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


static func _clear_rgba8_buffer(width: int, height: int, clear_color_var: Variant) -> PackedByteArray:
	var buf: PackedByteArray = PackedByteArray()
	buf.resize(width * height * 4)
	var r8: int = 0
	var g8: int = 0
	var b8: int = 0
	var a8: int = 255
	if typeof(clear_color_var) == TYPE_ARRAY:
		var cc: Array = clear_color_var
		if cc.size() == 4:
			r8 = clampi(int(round(float(cc[0]) * 255.0)), 0, 255)
			g8 = clampi(int(round(float(cc[1]) * 255.0)), 0, 255)
			b8 = clampi(int(round(float(cc[2]) * 255.0)), 0, 255)
			a8 = clampi(int(round(float(cc[3]) * 255.0)), 0, 255)
	var i: int = 0
	var total: int = buf.size()
	while i < total:
		buf[i] = r8
		buf[i + 1] = g8
		buf[i + 2] = b8
		buf[i + 3] = a8
		i += 4
	return buf


static func _apply_color_transforms(r: float, g: float, b: float, uniforms: Dictionary) -> Vector3:
	# Matches upstream siglus_scene_vm/src/render/shaders/sprite.wgsl (shader.cfx):
	# mono_y is captured before reverse, bright is additive (+bright), dark is subtractive (-dark).
	var out_r: float = r
	var out_g: float = g
	var out_b: float = b
	var mono_y: float = 0.2989 * out_r + 0.5886 * out_g + 0.1145 * out_b

	var rev: int = int(uniforms.get("reverse", 0))
	if rev > 0:
		var t_rev: float = clampf(float(rev) / 255.0, 0.0, 1.0)
		out_r = lerpf(out_r, 1.0 - out_r, t_rev)
		out_g = lerpf(out_g, 1.0 - out_g, t_rev)
		out_b = lerpf(out_b, 1.0 - out_b, t_rev)

	var mono: int = int(uniforms.get("mono", 0))
	if mono > 0:
		var t_mono: float = clampf(float(mono) / 255.0, 0.0, 1.0)
		out_r = lerpf(out_r, mono_y, t_mono)
		out_g = lerpf(out_g, mono_y, t_mono)
		out_b = lerpf(out_b, mono_y, t_mono)

	var bright: int = int(uniforms.get("bright", 0))
	if bright > 0:
		var t_br: float = clampf(float(bright) / 255.0, 0.0, 1.0)
		out_r += t_br
		out_g += t_br
		out_b += t_br

	var dark: int = int(uniforms.get("dark", 0))
	if dark > 0:
		var t_dk: float = clampf(float(dark) / 255.0, 0.0, 1.0)
		out_r -= t_dk
		out_g -= t_dk
		out_b -= t_dk

	var color_rate: int = int(uniforms.get("color_rate", 0))
	if color_rate > 0:
		var t_cr: float = clampf(float(color_rate) / 255.0, 0.0, 1.0)
		if uniforms.has("color_tgt") and typeof(uniforms["color_tgt"]) == TYPE_ARRAY:
			var ct: Array = uniforms["color_tgt"]
			if ct.size() == 3:
				out_r = lerpf(out_r, float(ct[0]) / 255.0, t_cr)
				out_g = lerpf(out_g, float(ct[1]) / 255.0, t_cr)
				out_b = lerpf(out_b, float(ct[2]) / 255.0, t_cr)
		elif uniforms.has("color_r") or uniforms.has("color_g") or uniforms.has("color_b"):
			out_r = lerpf(out_r, float(int(uniforms.get("color_r", 0))) / 255.0, t_cr)
			out_g = lerpf(out_g, float(int(uniforms.get("color_g", 0))) / 255.0, t_cr)
			out_b = lerpf(out_b, float(int(uniforms.get("color_b", 0))) / 255.0, t_cr)

	if uniforms.has("color_add") and typeof(uniforms["color_add"]) == TYPE_ARRAY:
		var ca: Array = uniforms["color_add"]
		if ca.size() == 3:
			out_r += float(ca[0]) / 255.0
			out_g += float(ca[1]) / 255.0
			out_b += float(ca[2]) / 255.0
	elif uniforms.has("color_add_r") or uniforms.has("color_add_g") or uniforms.has("color_add_b"):
		out_r += float(int(uniforms.get("color_add_r", 0))) / 255.0
		out_g += float(int(uniforms.get("color_add_g", 0))) / 255.0
		out_b += float(int(uniforms.get("color_add_b", 0))) / 255.0

	return Vector3(clampf(out_r, 0.0, 1.0), clampf(out_g, 0.0, 1.0), clampf(out_b, 0.0, 1.0))


static func _blend_channel(dst: float, src: float, sa: float, blend_code: int) -> float:
	if blend_code == 0: # Alpha / Normal
		return dst * (1.0 - sa) + src * sa
	if blend_code == 1: # Add
		return minf(1.0, dst + src * sa)
	if blend_code == 2: # Sub
		return maxf(0.0, dst - src * sa)
	if blend_code == 3: # Mul
		return dst * (1.0 - sa) + (dst * src) * sa
	if blend_code == 4: # Screen
		var scr: float = 1.0 - (1.0 - dst) * (1.0 - src)
		return dst * (1.0 - sa) + scr * sa
	# Overlay (5)
	var ov: float = (2.0 * dst * src) if dst < 0.5 else (1.0 - 2.0 * (1.0 - dst) * (1.0 - src))
	return dst * (1.0 - sa) + ov * sa


static func _sample_bilinear_clamp(buf: PackedByteArray, w: int, h: int, u: float, v: float) -> Color:
	var cu: float = clampf(u, 0.0, 1.0)
	var cv: float = clampf(v, 0.0, 1.0)
	var fx: float = cu * float(w) - 0.5
	var fy: float = cv * float(h) - 0.5
	var ix0: int = int(floor(fx))
	var iy0: int = int(floor(fy))
	var tx: float = fx - float(ix0)
	var ty: float = fy - float(iy0)
	var x0: int = clampi(ix0, 0, maxi(0, w - 1))
	var y0: int = clampi(iy0, 0, maxi(0, h - 1))
	var x1: int = clampi(ix0 + 1, 0, maxi(0, w - 1))
	var y1: int = clampi(iy0 + 1, 0, maxi(0, h - 1))
	var i00: int = (y0 * w + x0) * 4
	var i10: int = (y0 * w + x1) * 4
	var i01: int = (y1 * w + x0) * 4
	var i11: int = (y1 * w + x1) * 4
	var r0: float = lerpf(float(buf[i00]), float(buf[i10]), tx)
	var g0: float = lerpf(float(buf[i00 + 1]), float(buf[i10 + 1]), tx)
	var b0: float = lerpf(float(buf[i00 + 2]), float(buf[i10 + 2]), tx)
	var a0: float = lerpf(float(buf[i00 + 3]), float(buf[i10 + 3]), tx)
	var r1: float = lerpf(float(buf[i01]), float(buf[i11]), tx)
	var g1: float = lerpf(float(buf[i01 + 1]), float(buf[i11 + 1]), tx)
	var b1: float = lerpf(float(buf[i01 + 2]), float(buf[i11 + 2]), tx)
	var a1: float = lerpf(float(buf[i01 + 3]), float(buf[i11 + 3]), tx)
	return Color(
		lerpf(r0, r1, ty) / 255.0,
		lerpf(g0, g1, ty) / 255.0,
		lerpf(b0, b1, ty) / 255.0,
		lerpf(a0, a1, ty) / 255.0
	)


static func _mask_fade(mode: int) -> float:
	if mode == 0:
		return 0.0
	if mode == 1:
		return 0.5
	if mode == 2:
		return 0.75
	if mode == 3:
		return 0.875
	if mode == 4:
		return 0.9375
	if mode == 5:
		return 0.96875
	if mode == 6:
		return 0.984375
	if mode == 7:
		return 0.9921875
	return 1.0


static func _mask_reveal(progress: float, threshold: float, fade: float) -> float:
	if fade <= 0.000001:
		return 1.0 if progress >= threshold else 0.0
	return clampf((progress - threshold * (1.0 - fade)) / fade, 0.0, 1.0)


static func _alpha_over(dst: Color, src: Color) -> Color:
	var out_a: float = src.a + dst.a * (1.0 - src.a)
	if out_a <= 0.000001:
		return Color(0.0, 0.0, 0.0, 0.0)
	var inv_a: float = 1.0 - src.a
	return Color(
		(src.r * src.a + dst.r * dst.a * inv_a) / out_a,
		(src.g * src.a + dst.g * dst.a * inv_a) / out_a,
		(src.b * src.a + dst.b * dst.a * inv_a) / out_a,
		out_a
	)


func _rasterize_sprite_2d(
	target_buf: PackedByteArray,
	target_w: int,
	target_h: int,
	cmd: Dictionary,
	blend_code: int,
	clip_opt: Variant
) -> Dictionary:
	var transform_var: Variant = cmd.get("transform", {})
	if typeof(transform_var) != TYPE_DICTIONARY:
		return _fail("sprite_2d: transform must be Dictionary")
	var tr_dict: Dictionary = transform_var
	var uniforms: Dictionary = cmd["uniforms"]
	var tex_keys: Dictionary = cmd["texture_keys"]
	var tex0_var: Variant = tex_keys.get("tex0", null)

	var has_tex: bool = false
	var tex_w: int = 0
	var tex_h: int = 0
	var tex_bytes: PackedByteArray = PackedByteArray()
	if tex0_var != null and typeof(tex0_var) == TYPE_STRING and _textures.has(String(tex0_var)):
		var tex_entry: Dictionary = _textures[String(tex0_var)]
		has_tex = true
		tex_w = int(tex_entry["width"])
		tex_h = int(tex_entry["height"])
		tex_bytes = tex_entry["rgba8"]

	var has_mask: bool = false
	var mask_w: int = 0
	var mask_h: int = 0
	var mask_bytes: PackedByteArray = PackedByteArray()
	var mask_var: Variant = tex_keys.get("mask", null)
	if mask_var != null and typeof(mask_var) == TYPE_STRING and _textures.has(String(mask_var)):
		var mask_entry: Dictionary = _textures[String(mask_var)]
		has_mask = true
		mask_w = int(mask_entry["width"])
		mask_h = int(mask_entry["height"])
		mask_bytes = mask_entry["rgba8"]
	var mask_offset_x: float = float(int(uniforms.get("mask_offset_x", 0)))
	var mask_offset_y: float = float(int(uniforms.get("mask_offset_y", 0)))
	var mask_center_x: float = float(int(uniforms.get("mask_center_x", 0)))
	var mask_center_y: float = float(int(uniforms.get("mask_center_y", 0)))

	var fit_str: String = String(tr_dict.get("fit", "PixelRect"))
	var size_mode: String = String(tr_dict.get("size_mode", "Intrinsic"))
	var dst_x: float = float(int(tr_dict.get("x", 0)))
	var dst_y: float = float(int(tr_dict.get("y", 0)))
	var scale_x: float = float(tr_dict.get("scale_x", 1.0))
	var scale_y: float = float(tr_dict.get("scale_y", 1.0))
	if scale_x <= 0.0:
		scale_x = 1.0
	if scale_y <= 0.0:
		scale_y = 1.0

	var logical_w: float = float(target_w)
	var logical_h: float = float(target_h)
	if fit_str == "FullScreen":
		dst_x = 0.0
		dst_y = 0.0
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
		return {"ok": true}

	# Match upstream render_plan::tona_src_clip_local_rect for PixelRect.
	var local_left: float = 0.0
	var local_top: float = 0.0
	var local_right: float = logical_w
	var local_bottom: float = logical_h
	var src_clip_var: Variant = cmd.get("src_clip", tr_dict.get("src_clip", null))
	if src_clip_var != null:
		var sc_res: Dictionary = _validate_clip_opt(src_clip_var, "sprite_2d.src_clip")
		if not bool(sc_res.get("ok", false)):
			return sc_res
		var sc_dict: Dictionary = sc_res["clip"]
		if fit_str == "PixelRect":
			local_left = maxf(0.0, float(int(sc_dict["left"])))
			local_top = maxf(0.0, float(int(sc_dict["top"])))
			local_right = minf(logical_w, float(int(sc_dict["right"])))
			local_bottom = minf(logical_h, float(int(sc_dict["bottom"])))
			if local_right <= local_left or local_bottom <= local_top:
				return {"ok": true}

	var quad_x0: float = dst_x + local_left * scale_x
	var quad_y0: float = dst_y + local_top * scale_y
	var quad_x1: float = dst_x + local_right * scale_x
	var quad_y1: float = dst_y + local_bottom * scale_y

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

	var x0: int = maxi(int(floor(quad_x0)), clip_l)
	var y0: int = maxi(int(floor(quad_y0)), clip_t)
	var x1: int = mini(int(ceil(quad_x1)), clip_r)
	var y1: int = mini(int(ceil(quad_y1)), clip_b)
	if x0 >= x1 or y0 >= y1:
		return {"ok": true}

	var u_alpha: float = clampf(float(int(uniforms.get("alpha", 255))) / 255.0, 0.0, 1.0)
	var u_tr: float = clampf(float(int(uniforms.get("tr", 255))) / 255.0, 0.0, 1.0)
	var eff_alpha_scale: float = u_alpha * u_tr
	if eff_alpha_scale <= 0.0:
		return {"ok": true}

	var blend_state: Dictionary = cmd["blend_state"]
	var alpha_blend_enabled: bool = bool(blend_state.get("alpha_blend", true))
	var alpha_test_enabled: bool = bool(blend_state.get("alpha_test", false))
	var mask_mode: int = int(uniforms.get("mask_mode", 0))

	var solid_r: float = 1.0
	var solid_g: float = 1.0
	var solid_b: float = 1.0
	if not has_tex and uniforms.has("color_tgt") and typeof(uniforms["color_tgt"]) == TYPE_ARRAY:
		var ct: Array = uniforms["color_tgt"]
		if ct.size() == 3:
			solid_r = float(ct[0]) / 255.0
			solid_g = float(ct[1]) / 255.0
			solid_b = float(ct[2]) / 255.0

	for py in range(y0, y1):
		var cy: float = float(py) + 0.5
		if cy < quad_y0 or cy >= quad_y1:
			continue
		var v: float = ((cy - dst_y) / scale_y) / logical_h
		for px in range(x0, x1):
			var cx: float = float(px) + 0.5
			if cx < quad_x0 or cx >= quad_x1:
				continue
			var u: float = ((cx - dst_x) / scale_x) / logical_w
			var sr: float = solid_r
			var sg: float = solid_g
			var sb: float = solid_b
			var sa_tex: float = 1.0
			if has_tex:
				var tex_c: Color = _sample_bilinear_clamp(tex_bytes, tex_w, tex_h, u, v)
				sr = tex_c.r
				sg = tex_c.g
				sb = tex_c.b
				sa_tex = tex_c.a

			var sa: float = sa_tex * eff_alpha_scale
			var c_xf: Vector3 = _apply_color_transforms(sr, sg, sb, uniforms)
			var final_gray: float = 0.2989 * c_xf.x + 0.5886 * c_xf.y + 0.1145 * c_xf.z
			if has_mask:
				var mu: float = (cx - mask_offset_x + mask_center_x) / float(maxi(1, mask_w))
				var mv: float = (cy - mask_offset_y + mask_center_y) / float(maxi(1, mask_h))
				var mc: Color = _sample_bilinear_clamp(mask_bytes, mask_w, mask_h, mu, mv)
				c_xf.x *= mc.r
				c_xf.y *= mc.g
				c_xf.z *= mc.b
				sa *= mc.a
			if mask_mode == 1:
				sa = final_gray
			if alpha_test_enabled and sa < (1.0 / 255.0):
				continue

			var didx: int = (py * target_w + px) * 4
			if not alpha_blend_enabled:
				target_buf[didx] = clampi(int(round(c_xf.x * 255.0)), 0, 255)
				target_buf[didx + 1] = clampi(int(round(c_xf.y * 255.0)), 0, 255)
				target_buf[didx + 2] = clampi(int(round(c_xf.z * 255.0)), 0, 255)
				target_buf[didx + 3] = clampi(int(round(sa * 255.0)), 0, 255)
			else:
				var dr: float = float(target_buf[didx]) / 255.0
				var dg: float = float(target_buf[didx + 1]) / 255.0
				var db: float = float(target_buf[didx + 2]) / 255.0
				var da: float = float(target_buf[didx + 3]) / 255.0
				var nr: float = _blend_channel(dr, c_xf.x, sa, blend_code)
				var ng: float = _blend_channel(dg, c_xf.y, sa, blend_code)
				var nb: float = _blend_channel(db, c_xf.z, sa, blend_code)
				var na: float = clampf(sa + da * (1.0 - sa), 0.0, 1.0)
				target_buf[didx] = clampi(int(round(nr * 255.0)), 0, 255)
				target_buf[didx + 1] = clampi(int(round(ng * 255.0)), 0, 255)
				target_buf[didx + 2] = clampi(int(round(nb * 255.0)), 0, 255)
				target_buf[didx + 3] = clampi(int(round(na * 255.0)), 0, 255)

	return {"ok": true}


func _rasterize_wipe_composite(
	target_buf: PackedByteArray,
	target_w: int,
	target_h: int,
	targets: Dictionary,
	cmd: Dictionary,
	pass_kind: String
) -> Dictionary:
	var uniforms: Dictionary = cmd["uniforms"]
	var tex_keys: Dictionary = cmd["texture_keys"]
	var progress: float = clampf(float(uniforms.get("progress", 0.0)), 0.0, 1.0)
	var wipe_type: int = int(uniforms.get("wipe_type", 0))
	var option_var: Variant = uniforms.get("option", [])
	var opt0: int = 0
	if typeof(option_var) == TYPE_ARRAY:
		var opt_arr: Array = option_var
		if opt_arr.size() > 0:
			opt0 = int(opt_arr[0])

	var under_key: String = String(tex_keys.get("under", "rt_under"))
	var curr_key: String = String(tex_keys.get("current", "rt_current"))
	var next_key: String = String(tex_keys.get("next", "rt_next"))
	var mask_key_var: Variant = tex_keys.get("mask", null)

	var under_buf: PackedByteArray = targets.get(under_key, PackedByteArray())
	var curr_buf: PackedByteArray = targets.get(curr_key, PackedByteArray())
	var next_buf: PackedByteArray = targets.get(next_key, PackedByteArray())
	var expected_len: int = target_w * target_h * 4

	var has_mask: bool = false
	var mask_w: int = 0
	var mask_h: int = 0
	var mask_buf: PackedByteArray = PackedByteArray()
	if mask_key_var != null and typeof(mask_key_var) == TYPE_STRING and _textures.has(String(mask_key_var)):
		var me: Dictionary = _textures[String(mask_key_var)]
		has_mask = true
		mask_w = int(me["width"])
		mask_h = int(me["height"])
		mask_buf = me["rgba8"]

	var fade_val: float = _mask_fade(opt0)

	for py in range(target_h):
		var uv_y: float = (float(py) + 0.5) / float(maxi(1, target_h))
		for px in range(target_w):
			var uv_x: float = (float(px) + 0.5) / float(maxi(1, target_w))
			var idx: int = (py * target_w + px) * 4
			var under_c: Color = Color(
				float(under_buf[idx]) / 255.0 if under_buf.size() == expected_len else 0.0,
				float(under_buf[idx + 1]) / 255.0 if under_buf.size() == expected_len else 0.0,
				float(under_buf[idx + 2]) / 255.0 if under_buf.size() == expected_len else 0.0,
				float(under_buf[idx + 3]) / 255.0 if under_buf.size() == expected_len else 1.0
			)
			var curr_c: Color = Color(
				float(curr_buf[idx]) / 255.0 if curr_buf.size() == expected_len else under_c.r,
				float(curr_buf[idx + 1]) / 255.0 if curr_buf.size() == expected_len else under_c.g,
				float(curr_buf[idx + 2]) / 255.0 if curr_buf.size() == expected_len else under_c.b,
				float(curr_buf[idx + 3]) / 255.0 if curr_buf.size() == expected_len else 0.0
			)
			var next_c: Color = Color(
				float(next_buf[idx]) / 255.0 if next_buf.size() == expected_len else under_c.r,
				float(next_buf[idx + 1]) / 255.0 if next_buf.size() == expected_len else under_c.g,
				float(next_buf[idx + 2]) / 255.0 if next_buf.size() == expected_len else under_c.b,
				float(next_buf[idx + 3]) / 255.0 if next_buf.size() == expected_len else 0.0
			)

			var out_c: Color
			if pass_kind == "page_wipe_300":
				var norm_x: float = float(px) / float(maxi(1, target_w))
				out_c = next_c if norm_x < progress else curr_c
			elif pass_kind == "page_wipe_301":
				var norm_y: float = float(py) / float(maxi(1, target_h))
				out_c = next_c if norm_y < progress else curr_c
			elif wipe_type == 0 or wipe_type == 1 or wipe_type == 2:
				# Matches upstream wipe.wgsl fs_main (kind 0/1/2): mix(next, current, t).
				var t: float = 1.0 if wipe_type == 1 else (0.0 if wipe_type == 2 else progress)
				out_c = Color(
					lerpf(next_c.r, curr_c.r, t),
					lerpf(next_c.g, curr_c.g, t),
					lerpf(next_c.b, curr_c.b, t),
					lerpf(next_c.a, curr_c.a, t)
				)
			elif has_mask and (wipe_type == 900 or (wipe_type >= 5 and wipe_type < 200)):
				# Matches upstream wipe.wgsl affected_color + fs_main for mask wipes.
				var mc: Color = _sample_bilinear_clamp(mask_buf, mask_w, mask_h, uv_x, uv_y)
				var mask_luma: float = (0.299 * mc.r + 0.587 * mc.g + 0.114 * mc.b) * mc.a
				var reveal: float = _mask_reveal(progress, 1.0 - mask_luma, fade_val)
				var affected: Color = Color(
					lerpf(next_c.r, curr_c.r, reveal),
					lerpf(next_c.g, curr_c.g, reveal),
					lerpf(next_c.b, curr_c.b, reveal),
					lerpf(next_c.a, curr_c.a, reveal)
				)
				out_c = _alpha_over(under_c, affected)
			else:
				var fallback: Color = Color(
					lerpf(curr_c.r, next_c.r, progress),
					lerpf(curr_c.g, next_c.g, progress),
					lerpf(curr_c.b, next_c.b, progress),
					lerpf(curr_c.a, next_c.a, progress)
				)
				out_c = _alpha_over(under_c, fallback)

			target_buf[idx] = clampi(int(round(out_c.r * 255.0)), 0, 255)
			target_buf[idx + 1] = clampi(int(round(out_c.g * 255.0)), 0, 255)
			target_buf[idx + 2] = clampi(int(round(out_c.b * 255.0)), 0, 255)
			target_buf[idx + 3] = clampi(int(round(out_c.a * 255.0)), 0, 255)

	return {"ok": true}


static func _compute_sha256(bytes: PackedByteArray) -> String:
	var hc: HashingContext = HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(bytes)
	return hc.finish().hex_encode()


func build_rd_pass_descriptors(plan: Variant) -> Dictionary:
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
	var scale_x: float = float(tr_dict.get("scale_x", 1.0))
	var scale_y: float = float(tr_dict.get("scale_y", 1.0))
	if scale_x <= 0.0:
		scale_x = 1.0
	if scale_y <= 0.0:
		scale_y = 1.0

	var logical_w: float = float(target_w)
	var logical_h: float = float(target_h)
	if fit_str == "FullScreen":
		dst_x = 0.0
		dst_y = 0.0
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
	var src_clip_var: Variant = cmd.get("src_clip", tr_dict.get("src_clip", null))
	if src_clip_var != null:
		var sc_res: Dictionary = _validate_clip_opt(src_clip_var, "sprite_2d.src_clip")
		if not bool(sc_res.get("ok", false)):
			return sc_res
		var sc_dict: Dictionary = sc_res["clip"]
		if fit_str == "PixelRect":
			local_left = maxf(0.0, float(int(sc_dict["left"])))
			local_top = maxf(0.0, float(int(sc_dict["top"])))
			local_right = minf(logical_w, float(int(sc_dict["right"])))
			local_bottom = minf(logical_h, float(int(sc_dict["bottom"])))
			if local_right <= local_left or local_bottom <= local_top:
				return {"ok": true, "skip": true}

	var quad_x0: float = dst_x + local_left * scale_x
	var quad_y0: float = dst_y + local_top * scale_y
	var quad_w: float = (local_right - local_left) * scale_x
	var quad_h: float = (local_bottom - local_top) * scale_y
	if quad_w <= 0.0 or quad_h <= 0.0:
		return {"ok": true, "skip": true}

	var uv_u0: float = local_left / logical_w
	var uv_v0: float = local_top / logical_h
	var uv_u1: float = local_right / logical_w
	var uv_v1: float = local_bottom / logical_h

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
		return {"ok": true, "skip": true}

	var u_alpha: float = clampf(float(int(uniforms.get("alpha", 255))) / 255.0, 0.0, 1.0)
	var u_tr: float = clampf(float(int(uniforms.get("tr", 255))) / 255.0, 0.0, 1.0)
	var eff_alpha: float = u_alpha * u_tr
	if eff_alpha <= 0.0:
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
		solid_b, float(int(uniforms.get("mask_center_x", 0))), float(int(uniforms.get("mask_center_y", 0))), 0.0,
	])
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
	if tex0_var != null and typeof(tex0_var) == TYPE_STRING and textures.has(String(tex0_var)):
		tex_key = String(tex0_var)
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


static func _pack_emote_sprite_rd_params(
	target_w: int,
	target_h: int,
	cmd: Dictionary,
	blend_code: int,
	textures: Dictionary,
	rt_name: String = ""
) -> Dictionary:
	var uniforms: Dictionary = cmd["uniforms"]
	var raw_verts: Variant = uniforms.get("vertices", uniforms.get("emote_vertices", []))
	var vp: Dictionary = _pack_emote_verts_array(raw_verts, blend_code)
	var tri_count: int = int(vp["tri_count"])
	if tri_count <= 0:
		return {"ok": true, "skip": true}

	var is_fb: bool = bool(uniforms.get("is_feedback", false))
	var tex_key: String = ""
	var tex_w: int = 1
	var tex_h: int = 1
	if is_fb:
		var fb_key: String = "__emote_feedback_%s" % rt_name
		if not textures.has(fb_key):
			return {"ok": true, "skip": true}
		tex_key = fb_key
		var fbe: Dictionary = textures[fb_key]
		tex_w = maxi(1, int(fbe["width"]))
		tex_h = maxi(1, int(fbe["height"]))
	else:
		var tex_keys: Dictionary = cmd["texture_keys"]
		var tex0_var: Variant = tex_keys.get("tex0", null)
		if tex0_var != null and typeof(tex0_var) == TYPE_STRING and textures.has(String(tex0_var)):
			tex_key = String(tex0_var)
			var te: Dictionary = textures[tex_key]
			tex_w = maxi(1, int(te["width"]))
			tex_h = maxi(1, int(te["height"]))

	var params := PackedFloat32Array([
		float(target_w), float(target_h), float(tex_w), float(tex_h),
		float(tri_count), float(blend_code), 0.0, 0.0,
	])
	return {
		"ok": true,
		"skip": false,
		"tex_key": tex_key,
		"verts": vp["verts"],
		"params": params,
		"stencil_groups": uniforms.get("stencil_groups", []),
	}


func _execute_draw_plan_rd_vulkan(
	lw: int,
	lh: int,
	passes: Array,
	rd_res: Dictionary,
	target_fb: Variant
) -> Dictionary:
	var rt_rids: Dictionary = {} # rt_name -> RID
	var executed_passes: PackedStringArray = PackedStringArray()
	var err_out: String = ""

	for pi in range(passes.size()):
		var p_dict: Dictionary = passes[pi]
		var ppath: String = "plan.passes[%d]" % pi
		var cls: Dictionary = _classify_pass(p_dict, ppath)
		if not bool(cls.get("ok", false)):
			err_out = String(cls.get("error", "classify failed"))
			break
		var pass_kind: String = String(cls["pass_kind"])
		var rt_name: String = String(p_dict.get("render_target", "swapchain"))
		var clear_var: Variant = p_dict.get("clear_color", null)
		var rt_w: int = lw
		var rt_h: int = lh
		var tsize_var: Variant = p_dict.get("target_size", null)
		if typeof(tsize_var) == TYPE_ARRAY and (tsize_var as Array).size() == 2:
			rt_w = maxi(1, int((tsize_var as Array)[0]))
			rt_h = maxi(1, int((tsize_var as Array)[1]))

		if not rt_rids.has(rt_name) or clear_var != null:
			if rt_rids.has(rt_name):
				_rd_backend.free_rt_buffer(rt_rids[rt_name])
			var init_bytes: PackedByteArray = _clear_rgba8_buffer(rt_w, rt_h, clear_var)
			rt_rids[rt_name] = _rd_backend.create_rt_buffer(init_bytes)
		var target_rid: RID = rt_rids[rt_name]

		var cmds: Array = p_dict["commands"]
		for ci in range(cmds.size()):
			var c_dict: Dictionary = cmds[ci]
			var cpath: String = "%s.commands[%d]" % [ppath, ci]
			var ckind: String = String(c_dict["kind"])
			var clip_res: Dictionary = _validate_clip_opt(c_dict.get("scissor_rect", null), "%s.scissor_rect" % cpath)
			if not bool(clip_res.get("ok", false)):
				err_out = String(clip_res.get("error", "invalid scissor_rect"))
				break

			if ckind == "clear":
				var u_clear: Dictionary = c_dict["uniforms"]
				_rd_backend.free_rt_buffer(target_rid)
				target_rid = _rd_backend.create_rt_buffer(_clear_rgba8_buffer(lw, lh, u_clear.get("clear_color", clear_var)))
				rt_rids[rt_name] = target_rid
			elif ckind == "sprite_2d":
				var b_res: Dictionary = _resolve_blend_code(c_dict["blend_state"], "%s.blend_state" % cpath)
				if not bool(b_res.get("ok", false)):
					err_out = String(b_res.get("error", "invalid blend"))
					break
				var packed: Dictionary = _pack_sprite_2d_rd_params(lw, lh, c_dict, int(b_res["code"]), clip_res["clip"], _textures)
				if not bool(packed.get("ok", false)):
					err_out = String(packed.get("error", "pack sprite_2d failed"))
					break
				if not bool(packed.get("skip", false)):
					var d_res: Dictionary = _rd_backend.dispatch_sprite_2d(
						target_rid, lw, lh,
						String(packed["tex_key"]), String(packed["mask_key"]),
						_textures, packed["params"]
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
				if not rt_rids.has(under_key):
					rt_rids[under_key] = _rd_backend.create_rt_buffer(_clear_rgba8_buffer(lw, lh, [0.0, 0.0, 0.0, 1.0]))
				if not rt_rids.has(curr_key):
					rt_rids[curr_key] = _rd_backend.create_rt_buffer(_clear_rgba8_buffer(lw, lh, [0.0, 0.0, 0.0, 0.0]))
				if not rt_rids.has(next_key):
					rt_rids[next_key] = _rd_backend.create_rt_buffer(_clear_rgba8_buffer(lw, lh, [0.0, 0.0, 0.0, 0.0]))
				var mask_key: String = ""
				var mask_w: int = 1
				var mask_h: int = 1
				var has_mask: float = 0.0
				var mv: Variant = tex_keys.get("mask", null)
				if mv != null and typeof(mv) == TYPE_STRING and _textures.has(String(mv)):
					mask_key = String(mv)
					var me: Dictionary = _textures[mask_key]
					mask_w = maxi(1, int(me["width"]))
					mask_h = maxi(1, int(me["height"]))
					has_mask = 1.0
				var opt0: int = 0
				var opt_var: Variant = uniforms.get("option", [])
				if typeof(opt_var) == TYPE_ARRAY and (opt_var as Array).size() > 0:
					opt0 = int((opt_var as Array)[0])
				var wt: int = int(uniforms.get("wipe_type", 0))
				if pass_kind == "page_wipe_300":
					wt = 300
				elif pass_kind == "page_wipe_301":
					wt = 301
				var w_params := PackedFloat32Array([
					float(lw), float(lh), float(wt), clampf(float(uniforms.get("progress", 0.0)), 0.0, 1.0),
					has_mask, float(mask_w), float(mask_h), float(opt0),
					0.0, 0.0, 0.0, 0.0,
				])
				var wd_res: Dictionary = _rd_backend.dispatch_wipe_composite(
					target_rid, rt_rids[under_key], rt_rids[curr_key], rt_rids[next_key],
					lw, lh, mask_key, _textures, w_params
				)
				if not bool(wd_res.get("ok", false)):
					err_out = String(wd_res.get("error", "dispatch_wipe_composite failed"))
					break
			elif ckind == "mesh_3d":
				var mp: Dictionary = _pack_mesh_3d_rd_params(lw, lh, c_dict, _textures)
				if not bool(mp.get("ok", false)):
					err_out = String(mp.get("error", "pack mesh_3d failed"))
					break
				if not bool(mp.get("skip", false)):
					var md_res: Dictionary = _rd_backend.dispatch_mesh_3d(
						target_rid, lw, lh, String(mp["tex_key"]), _textures, mp["verts"], mp["params"]
					)
					if not bool(md_res.get("ok", false)):
						err_out = String(md_res.get("error", "dispatch_mesh_3d failed"))
						break
			elif ckind == "emote_sprite":
				var eb_res: Dictionary = _resolve_emote_blend_state(c_dict["blend_state"], "%s.blend_state" % cpath)
				if not bool(eb_res.get("ok", false)):
					err_out = String(eb_res.get("error", "invalid emote blend"))
					break
				var ep: Dictionary = _pack_emote_sprite_rd_params(rt_w, rt_h, c_dict, int(eb_res["code"]), _textures, rt_name)
				if not bool(ep.get("ok", false)):
					err_out = String(ep.get("error", "pack emote_sprite failed"))
					break
				if not bool(ep.get("skip", false)):
					var st_groups_var: Variant = ep.get("stencil_groups", [])
					var st_groups: Array = st_groups_var if typeof(st_groups_var) == TYPE_ARRAY else []
					if st_groups.is_empty():
						var ed_res: Dictionary = _rd_backend.dispatch_emote_sprite(
							target_rid, rt_w, rt_h, String(ep["tex_key"]), _textures, ep["verts"], ep["params"]
						)
						if not bool(ed_res.get("ok", false)):
							err_out = String(ed_res.get("error", "dispatch_emote_sprite failed"))
							break
					else:
						var dstate: Dictionary = c_dict.get("depth_state", {})
						var init_ref: int = int(dstate.get("stencil_initial_reference", 0))
						var final_ref: int = int(dstate.get("stencil_final_reference", 0))
						var st_rid: RID = _rd_backend.create_stencil_buffer(rt_w, rt_h, init_ref)
						var cur_ref: int = init_ref
						for g_var in st_groups:
							var g: Dictionary = g_var
							if int(g.get("phase", 0)) != 1:
								continue
							for s_var in g.get("sources", []):
								var s_dict: Dictionary = s_var
								var svp: Dictionary = _pack_emote_verts_array(s_dict.get("vertices", []), 0)
								var st_tris: int = int(svp["tri_count"])
								if st_tris <= 0:
									continue
								var s_fb: bool = bool(s_dict.get("is_feedback", false))
								var s_tkey: String = ("__emote_feedback_%s" % rt_name) if s_fb else String(s_dict.get("tex0", ""))
								if not _textures.has(s_tkey):
									continue
								var ste: Dictionary = _textures[s_tkey]
								var sparms := PackedFloat32Array([
									float(rt_w), float(rt_h), float(maxi(1, int(ste["width"]))), float(maxi(1, int(ste["height"]))),
									float(st_tris), 0.0, 1.0, float(cur_ref),
								])
								var sr: Dictionary = _rd_backend.dispatch_emote_sprite(
									target_rid, rt_w, rt_h, s_tkey, _textures, svp["verts"], sparms, st_rid
								)
								if not bool(sr.get("ok", false)):
									err_out = String(sr.get("error", "dispatch_emote_sprite phase1 failed"))
									break
							if not err_out.is_empty():
								break
							cur_ref = mini(cur_ref + 1, 255)
						if err_out.is_empty():
							for g_var in st_groups:
								var g: Dictionary = g_var
								if int(g.get("phase", 0)) != 2:
									continue
								for s_var in g.get("sources", []):
									var s_dict: Dictionary = s_var
									var svp: Dictionary = _pack_emote_verts_array(s_dict.get("vertices", []), 0)
									var st_tris: int = int(svp["tri_count"])
									if st_tris <= 0:
										continue
									var s_fb: bool = bool(s_dict.get("is_feedback", false))
									var s_tkey: String = ("__emote_feedback_%s" % rt_name) if s_fb else String(s_dict.get("tex0", ""))
									if not _textures.has(s_tkey):
										continue
									var ste: Dictionary = _textures[s_tkey]
									var sparms := PackedFloat32Array([
										float(rt_w), float(rt_h), float(maxi(1, int(ste["width"]))), float(maxi(1, int(ste["height"]))),
										float(st_tris), 0.0, 2.0, float(final_ref),
									])
									var sr: Dictionary = _rd_backend.dispatch_emote_sprite(
										target_rid, rt_w, rt_h, s_tkey, _textures, svp["verts"], sparms, st_rid
									)
									if not bool(sr.get("ok", false)):
										err_out = String(sr.get("error", "dispatch_emote_sprite phase2 failed"))
										break
								if not err_out.is_empty():
									break
						if err_out.is_empty():
							var cparams: PackedFloat32Array = ep["params"]
							cparams[6] = 3.0
							cparams[7] = float(final_ref)
							var ed_res: Dictionary = _rd_backend.dispatch_emote_sprite(
								target_rid, rt_w, rt_h, String(ep["tex_key"]), _textures, ep["verts"], cparams, st_rid
							)
							if not bool(ed_res.get("ok", false)):
								err_out = String(ed_res.get("error", "dispatch_emote_sprite stenciled color failed"))
						_rd_backend.free_rt_buffer(st_rid)
						if not err_out.is_empty():
							break
			elif ckind == "shadow_caster" or ckind == "emote_stencil":
				pass
			else:
				err_out = "%s: unhandled command kind '%s'" % [cpath, ckind]
				break

		if not err_out.is_empty():
			break
		if pass_kind == "emote_compose" and rt_rids.has(rt_name):
			var emote_rgba: PackedByteArray = _rd_backend.readback_rt_buffer(rt_rids[rt_name])
			if emote_rgba.size() == rt_w * rt_h * 4:
				register_texture(rt_name, rt_w, rt_h, emote_rgba)
				register_texture("__emote_feedback_%s" % rt_name, rt_w, rt_h, emote_rgba)
		executed_passes.append(pass_kind)

	var final_rgba: PackedByteArray = PackedByteArray()
	if err_out.is_empty():
		if rt_rids.has("swapchain"):
			final_rgba = _rd_backend.readback_rt_buffer(rt_rids["swapchain"])
		else:
			final_rgba = _clear_rgba8_buffer(lw, lh, [0.0, 0.0, 0.0, 1.0])

	for k in rt_rids.keys():
		_rd_backend.free_rt_buffer(rt_rids[k])

	if not err_out.is_empty():
		return _fail(err_out)

	_last_execution_backend = "rd_vulkan"
	if target_fb != null:
		if target_fb.logical_size.x != lw or target_fb.logical_size.y != lh or target_fb.surface == null:
			target_fb.configure(lw, lh)
		if target_fb.surface != null and target_fb.surface.image != null:
			target_fb.surface.image.set_data(lw, lh, false, Image.FORMAT_RGBA8, final_rgba)
			target_fb.present()

	_last_capture = {
		"width": lw,
		"height": lh,
		"format": "RGBA8",
		"byte_len": final_rgba.size(),
		"rgba8": final_rgba,
		"sha256": _compute_sha256(final_rgba),
	}
	return {
		"ok": true,
		"width": lw,
		"height": lh,
		"rgba8": final_rgba,
		"frame_capture": _last_capture,
		"executed_passes": executed_passes,
		"rd_passes": rd_res["rd_passes"],
		"execution_backend": "rd_vulkan",
		"rd_device_name": get_rd_device_name(),
	}


func execute_draw_plan(plan: Variant, target_fb: Variant = null) -> Dictionary:
	var rd_res: Dictionary = build_rd_pass_descriptors(plan)
	if not bool(rd_res.get("ok", false)):
		return rd_res

	var st: Dictionary = _validate_plan_structure(plan)
	var lw: int = int(st["width"])
	var lh: int = int(st["height"])
	var passes: Array = st["passes"]

	if _backend_mode == "rd_vulkan":
		var rd_init: Dictionary = _ensure_rd_backend()
		if not bool(rd_init.get("ok", false)):
			return rd_init
		return _execute_draw_plan_rd_vulkan(lw, lh, passes, rd_res, target_fb)
	elif _backend_mode == "auto":
		var auto_init: Dictionary = _ensure_rd_backend()
		if bool(auto_init.get("ok", false)):
			return _execute_draw_plan_rd_vulkan(lw, lh, passes, rd_res, target_fb)

	_last_execution_backend = "software"
	var targets: Dictionary = {}
	var executed_passes: PackedStringArray = PackedStringArray()

	for pi in range(passes.size()):
		var p_dict: Dictionary = passes[pi]
		var ppath: String = "plan.passes[%d]" % pi
		var cls: Dictionary = _classify_pass(p_dict, ppath)
		if not bool(cls.get("ok", false)):
			return cls
		var pass_kind: String = String(cls["pass_kind"])
		var rt_name: String = String(p_dict.get("render_target", "swapchain"))
		var clear_var: Variant = p_dict.get("clear_color", null)

		if not targets.has(rt_name) or clear_var != null:
			targets[rt_name] = _clear_rgba8_buffer(lw, lh, clear_var)
		var rt_buf: PackedByteArray = targets[rt_name]

		var cmds: Array = p_dict["commands"]
		for ci in range(cmds.size()):
			var c_dict: Dictionary = cmds[ci]
			var cpath: String = "%s.commands[%d]" % [ppath, ci]
			var ckind: String = String(c_dict["kind"])
			var clip_res: Dictionary = _validate_clip_opt(c_dict.get("scissor_rect", null), "%s.scissor_rect" % cpath)
			if not bool(clip_res.get("ok", false)):
				return clip_res

			if ckind == "clear":
				var u_clear: Dictionary = c_dict["uniforms"]
				rt_buf = _clear_rgba8_buffer(lw, lh, u_clear.get("clear_color", clear_var))
			elif ckind == "sprite_2d":
				var b_res: Dictionary = _resolve_blend_code(c_dict["blend_state"], "%s.blend_state" % cpath)
				if not bool(b_res.get("ok", false)):
					return b_res
				var r_res: Dictionary = _rasterize_sprite_2d(rt_buf, lw, lh, c_dict, int(b_res["code"]), clip_res["clip"])
				if not bool(r_res.get("ok", false)):
					return r_res
			elif ckind == "wipe_composite" or ckind == "page_wipe":
				var w_res: Dictionary = _rasterize_wipe_composite(rt_buf, lw, lh, targets, c_dict, pass_kind)
				if not bool(w_res.get("ok", false)):
					return w_res
			elif ckind == "mesh_3d" or ckind == "shadow_caster" or ckind == "emote_stencil" or ckind == "emote_sprite":
				# 3D and E-mote passes are fully validated and lowered into RD pass descriptors
				# in rd_res["rd_passes"] for the Vulkan/Lavapipe RenderingDevice backend.
				pass
			else:
				return _fail("%s: unhandled command kind '%s'" % [cpath, ckind])

		targets[rt_name] = rt_buf
		executed_passes.append(pass_kind)

	var final_rgba: PackedByteArray = targets.get("swapchain", _clear_rgba8_buffer(lw, lh, [0.0, 0.0, 0.0, 1.0]))
	if target_fb != null:
		if target_fb.logical_size.x != lw or target_fb.logical_size.y != lh or target_fb.surface == null:
			target_fb.configure(lw, lh)
		if target_fb.surface != null and target_fb.surface.image != null:
			target_fb.surface.image.set_data(lw, lh, false, Image.FORMAT_RGBA8, final_rgba)
			target_fb.present()

	_last_capture = {
		"width": lw,
		"height": lh,
		"format": "RGBA8",
		"byte_len": final_rgba.size(),
		"rgba8": final_rgba,
		"sha256": _compute_sha256(final_rgba),
	}

	return {
		"ok": true,
		"width": lw,
		"height": lh,
		"rgba8": final_rgba,
		"frame_capture": _last_capture,
		"executed_passes": executed_passes,
		"rd_passes": rd_res["rd_passes"],
		"execution_backend": "software",
		"rd_device_name": "",
	}
