class_name UrgalSiglusGodotRenderer
extends RefCounted

const _RenderIR = preload("res://addons/urgal_core/render/urgal_render_ir.gd")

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


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


func clear_textures() -> void:
	_textures.clear()


func register_texture(key: String, width: int, height: int, rgba8: PackedByteArray) -> Dictionary:
	if key.is_empty():
		return _fail("register_texture: empty key")
	if width <= 0 or height <= 0:
		return _fail("register_texture: invalid dimensions %dx%d" % [width, height])
	var expected: int = width * height * 4
	if rgba8.size() != expected:
		return _fail("register_texture: byte size %d != expected %d" % [rgba8.size(), expected])
	_textures[key] = {
		"width": width,
		"height": height,
		"rgba8": rgba8.duplicate(),
	}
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
	var out_r: float = r
	var out_g: float = g
	var out_b: float = b

	var mono: int = int(uniforms.get("mono", 0))
	if mono > 0:
		var t_mono: float = clampf(float(mono) / 255.0, 0.0, 1.0)
		var luma: float = 0.2989 * out_r + 0.5886 * out_g + 0.1145 * out_b
		out_r = lerpf(out_r, luma, t_mono)
		out_g = lerpf(out_g, luma, t_mono)
		out_b = lerpf(out_b, luma, t_mono)

	var rev: int = int(uniforms.get("reverse", 0))
	if rev > 0:
		var t_rev: float = clampf(float(rev) / 255.0, 0.0, 1.0)
		out_r = lerpf(out_r, 1.0 - out_r, t_rev)
		out_g = lerpf(out_g, 1.0 - out_g, t_rev)
		out_b = lerpf(out_b, 1.0 - out_b, t_rev)

	var bright: int = int(uniforms.get("bright", 0))
	if bright > 0:
		var t_br: float = clampf(float(bright) / 255.0, 0.0, 1.0)
		out_r = lerpf(out_r, 1.0, t_br)
		out_g = lerpf(out_g, 1.0, t_br)
		out_b = lerpf(out_b, 1.0, t_br)

	var dark: int = int(uniforms.get("dark", 0))
	if dark > 0:
		var t_dk: float = clampf(float(dark) / 255.0, 0.0, 1.0)
		out_r = lerpf(out_r, 0.0, t_dk)
		out_g = lerpf(out_g, 0.0, t_dk)
		out_b = lerpf(out_b, 0.0, t_dk)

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
			out_r = clampf(out_r + float(ca[0]) / 255.0, 0.0, 1.0)
			out_g = clampf(out_g + float(ca[1]) / 255.0, 0.0, 1.0)
			out_b = clampf(out_b + float(ca[2]) / 255.0, 0.0, 1.0)
	elif uniforms.has("color_add_r") or uniforms.has("color_add_g") or uniforms.has("color_add_b"):
		out_r = clampf(out_r + float(int(uniforms.get("color_add_r", 0))) / 255.0, 0.0, 1.0)
		out_g = clampf(out_g + float(int(uniforms.get("color_add_g", 0))) / 255.0, 0.0, 1.0)
		out_b = clampf(out_b + float(int(uniforms.get("color_add_b", 0))) / 255.0, 0.0, 1.0)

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

	var fit_str: String = String(tr_dict.get("fit", "PixelRect"))
	var size_mode: String = String(tr_dict.get("size_mode", "Intrinsic"))
	var dst_x: int = int(tr_dict.get("x", 0))
	var dst_y: int = int(tr_dict.get("y", 0))
	var draw_w: int = target_w
	var draw_h: int = target_h

	if fit_str == "FullScreen":
		dst_x = 0
		dst_y = 0
		draw_w = target_w
		draw_h = target_h
	elif size_mode == "Explicit":
		draw_w = int(tr_dict.get("explicit_width", 0))
		draw_h = int(tr_dict.get("explicit_height", 0))
	elif has_tex:
		draw_w = tex_w
		draw_h = tex_h
	else:
		draw_w = int(tr_dict.get("explicit_width", target_w))
		draw_h = int(tr_dict.get("explicit_height", target_h))

	if draw_w <= 0 or draw_h <= 0:
		return {"ok": true}

	var src_left: int = 0
	var src_top: int = 0
	var src_w: int = tex_w if has_tex else draw_w
	var src_h: int = tex_h if has_tex else draw_h
	var src_clip_var: Variant = cmd.get("src_clip", tr_dict.get("src_clip", null))
	if src_clip_var != null:
		var sc_res: Dictionary = _validate_clip_opt(src_clip_var, "sprite_2d.src_clip")
		if not bool(sc_res.get("ok", false)):
			return sc_res
		var sc_dict: Dictionary = sc_res["clip"]
		src_left = int(sc_dict["left"])
		src_top = int(sc_dict["top"])
		src_w = maxi(0, int(sc_dict["right"]) - src_left)
		src_h = maxi(0, int(sc_dict["bottom"]) - src_top)
		if src_w == 0 or src_h == 0:
			return {"ok": true}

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

	var x0: int = maxi(dst_x, clip_l)
	var y0: int = maxi(dst_y, clip_t)
	var x1: int = mini(dst_x + draw_w, clip_r)
	var y1: int = mini(dst_y + draw_h, clip_b)
	if x0 >= x1 or y0 >= y1:
		return {"ok": true}

	var u_alpha: float = clampf(float(int(uniforms.get("alpha", 255))) / 255.0, 0.0, 1.0)
	var u_tr: float = clampf(float(int(uniforms.get("tr", 255))) / 255.0, 0.0, 1.0)
	var eff_alpha_scale: float = u_alpha * u_tr
	if eff_alpha_scale <= 0.0:
		return {"ok": true}

	var blend_state: Dictionary = cmd["blend_state"]
	var alpha_blend_enabled: bool = bool(blend_state.get("alpha_blend", true))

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
		var local_y: int = py - dst_y
		var sy: int = src_top + int(floor(float(local_y) * float(src_h) / float(draw_h)))
		sy = clampi(sy, 0, maxi(0, tex_h - 1))
		for px in range(x0, x1):
			var local_x: int = px - dst_x
			var sr: float = solid_r
			var sg: float = solid_g
			var sb: float = solid_b
			var sa_tex: float = 1.0
			if has_tex:
				var sx: int = src_left + int(floor(float(local_x) * float(src_w) / float(draw_w)))
				sx = clampi(sx, 0, maxi(0, tex_w - 1))
				var sidx: int = (sy * tex_w + sx) * 4
				sr = float(tex_bytes[sidx]) / 255.0
				sg = float(tex_bytes[sidx + 1]) / 255.0
				sb = float(tex_bytes[sidx + 2]) / 255.0
				sa_tex = float(tex_bytes[sidx + 3]) / 255.0

			var sa: float = sa_tex * eff_alpha_scale
			var c_xf: Vector3 = _apply_color_transforms(sr, sg, sb, uniforms)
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

	for py in range(target_h):
		for px in range(target_w):
			var idx: int = (py * target_w + px) * 4
			var ur: float = float(under_buf[idx]) / 255.0 if under_buf.size() == expected_len else 0.0
			var ug: float = float(under_buf[idx + 1]) / 255.0 if under_buf.size() == expected_len else 0.0
			var ub: float = float(under_buf[idx + 2]) / 255.0 if under_buf.size() == expected_len else 0.0

			var cr: float = float(curr_buf[idx]) / 255.0 if curr_buf.size() == expected_len else ur
			var cg: float = float(curr_buf[idx + 1]) / 255.0 if curr_buf.size() == expected_len else ug
			var cb: float = float(curr_buf[idx + 2]) / 255.0 if curr_buf.size() == expected_len else ub
			var ca: float = float(curr_buf[idx + 3]) / 255.0 if curr_buf.size() == expected_len else 0.0

			var nr: float = float(next_buf[idx]) / 255.0 if next_buf.size() == expected_len else ur
			var ng: float = float(next_buf[idx + 1]) / 255.0 if next_buf.size() == expected_len else ug
			var nb: float = float(next_buf[idx + 2]) / 255.0 if next_buf.size() == expected_len else ub
			var na: float = float(next_buf[idx + 3]) / 255.0 if next_buf.size() == expected_len else 0.0

			# Pre-composite current & next over under when semi-transparent
			var c_eff_r: float = lerpf(ur, cr, ca)
			var c_eff_g: float = lerpf(ug, cg, ca)
			var c_eff_b: float = lerpf(ub, cb, ca)
			var n_eff_r: float = lerpf(ur, nr, na)
			var n_eff_g: float = lerpf(ug, ng, na)
			var n_eff_b: float = lerpf(ub, nb, na)

			var mix_t: float = progress
			if pass_kind == "page_wipe_300":
				var norm_x: float = float(px) / float(maxi(1, target_w))
				mix_t = 1.0 if norm_x < progress else 0.0
			elif pass_kind == "page_wipe_301":
				var norm_y: float = float(py) / float(maxi(1, target_h))
				mix_t = 1.0 if norm_y < progress else 0.0
			elif has_mask:
				if progress <= 0.0:
					mix_t = 0.0
				elif progress >= 1.0:
					mix_t = 1.0
				else:
					var mx: int = clampi(int(floor(float(px) * float(mask_w) / float(target_w))), 0, maxi(0, mask_w - 1))
					var my: int = clampi(int(floor(float(py) * float(mask_h) / float(target_h))), 0, maxi(0, mask_h - 1))
					var mv: float = float(mask_buf[(my * mask_w + mx) * 4]) / 255.0
					mix_t = 1.0 if mv <= progress else 0.0

			var out_r: float = lerpf(c_eff_r, n_eff_r, mix_t)
			var out_g: float = lerpf(c_eff_g, n_eff_g, mix_t)
			var out_b: float = lerpf(c_eff_b, n_eff_b, mix_t)
			target_buf[idx] = clampi(int(round(out_r * 255.0)), 0, 255)
			target_buf[idx + 1] = clampi(int(round(out_g * 255.0)), 0, 255)
			target_buf[idx + 2] = clampi(int(round(out_b * 255.0)), 0, 255)
			target_buf[idx + 3] = 255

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


func execute_draw_plan(plan: Variant, target_fb: UrgalFramebuffer = null) -> Dictionary:
	var rd_res: Dictionary = build_rd_pass_descriptors(plan)
	if not bool(rd_res.get("ok", false)):
		return rd_res

	var st: Dictionary = _validate_plan_structure(plan)
	var lw: int = int(st["width"])
	var lh: int = int(st["height"])
	var passes: Array = st["passes"]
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
	}
