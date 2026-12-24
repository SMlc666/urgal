class_name UrgalRenderIR
extends RefCounted

## Strict, versioned Render IR validator and deterministic draw-plan normalizer
## for renderer lockstep verification with a native reference.
##
## Fail-closed contract: unknown schema versions, unknown fields, unknown enum
## names/codes, non-finite floats, and out-of-range values MUST return
## {"ok": false, "error": "..."} and NEVER silently default or ignore.

const SCHEMA_VERSION := 1

const SPRITE_BLENDS := {
	"Normal": 0,
	"Add": 1,
	"Sub": 2,
	"Mul": 3,
	"Screen": 4,
	"Overlay": 5,
}
const SPRITE_BLEND_BY_CODE := {
	0: "Normal",
	1: "Add",
	2: "Sub",
	3: "Mul",
	4: "Screen",
	5: "Overlay",
}

const SPRITE_FITS := {
	"FullScreen": 0,
	"PixelRect": 1,
}
const SPRITE_FIT_BY_CODE := {
	0: "FullScreen",
	1: "PixelRect",
}

const SPRITE_SIZE_MODES := {
	"Intrinsic": 0,
	"Explicit": 1,
}
const SPRITE_SIZE_MODE_BY_CODE := {
	0: "Intrinsic",
	1: "Explicit",
}

const WIPE_FX_MODES := {
	"none": 0,
	"mosaic": 1,
	"raster_h": 2,
	"raster_v": 3,
	"explosion_blur": 4,
	"shimi": 5,
	"shimi_inv": 6,
	"cross_mosaic": 10,
	"cross_raster_h": 11,
	"cross_raster_v": 12,
	"cross_explosion_blur": 13,
}
const WIPE_FX_BY_CODE := {
	0: "none",
	1: "mosaic",
	2: "raster_h",
	3: "raster_v",
	4: "explosion_blur",
	5: "shimi",
	6: "shimi_inv",
	10: "cross_mosaic",
	11: "cross_raster_h",
	12: "cross_raster_v",
	13: "cross_explosion_blur",
}

const MESH_KINDS := {
	"sprite_quad": 0,
	"static_mesh": 1,
	"billboard_mesh": 2,
	"skinned_mesh": 3,
}
const MESH_KIND_BY_CODE := {
	0: "sprite_quad",
	1: "static_mesh",
	2: "billboard_mesh",
	3: "skinned_mesh",
}

const MESH_LIGHTING_TYPES := {
	"None": 0,
	"Lambert": 1,
	"BlinnPhong": 2,
	"PerPixelBlinnPhong": 3,
	"PerPixelHalfLambert": 4,
	"Toon": 5,
	"FixedFunction": 6,
	"PerPixelFixedFunction": 7,
	"Bump": 8,
	"Parallax": 9,
}
const MESH_LIGHTING_BY_CODE := {
	0: "None",
	1: "Lambert",
	2: "BlinnPhong",
	3: "PerPixelBlinnPhong",
	4: "PerPixelHalfLambert",
	5: "Toon",
	6: "FixedFunction",
	7: "PerPixelFixedFunction",
	8: "Bump",
	9: "Parallax",
}

const MESH_SHADING_TYPES := {
	"None": 0,
	"DepthBuffer": 1,
}
const MESH_SHADING_BY_CODE := {
	0: "None",
	1: "DepthBuffer",
}

const MASK_MODES := {
	"off": 0,
	"luminance": 1,
	"alpha": 2,
}
const MASK_MODE_BY_CODE := {
	0: "off",
	1: "luminance",
	2: "alpha",
}

const EMOTE_BLEND_MODES := {
	"Normal": 0,
	"Add": 1,
	"Sub": 2,
	"Multiply": 3,
	"Screen": 4,
	"InvSub": 5,
}
const EMOTE_BLEND_BY_CODE := {
	0: "Normal",
	1: "Add",
	2: "Sub",
	3: "Multiply",
	4: "Screen",
	5: "InvSub",
}

const DRAW_COMMAND_KINDS := {
	"clear": true,
	"sprite_2d": true,
	"mesh_3d": true,
	"shadow_caster": true,
	"emote_stencil": true,
	"emote_sprite": true,
	"wipe_composite": true,
	"page_wipe": true,
}

const ALLOWED_FRAME_KEYS := {
	"schema_version": true,
	"logical_width": true,
	"logical_height": true,
	"clear_color": true,
	"sprites": true,
	"wipe": true,
}

const ALLOWED_CLIP_KEYS := {
	"left": true,
	"top": true,
	"right": true,
	"bottom": true,
}

const ALLOWED_LIGHT_KEYS := {
	"id": true,
	"kind": true,
	"diffuse": true,
	"ambient": true,
	"specular": true,
	"pos": true,
	"dir": true,
	"atten": true,
	"cone": true,
}

const ALLOWED_EMOTE_KEYS := {
	"render_id": true,
	"version": true,
	"width": true,
	"height": true,
	"alpha_readback": true,
	"feedback_valid": true,
	"draws": true,
}

const ALLOWED_EMOTE_DRAW_KEYS := {
	"texture": true,
	"blend_mode": true,
	"clip_rect": true,
	"wipe": true,
	"stencil_phases": true,
	"stencil_sources": true,
	"stencil_initial_reference": true,
	"stencil_final_reference": true,
}

const ALLOWED_SPRITE_KEYS := {
	"layer_id": true,
	"sprite_id": true,
	"sorter_order": true,
	"sorter_layer": true,
	"wipe_sorter_order": true,
	"wipe_sorter_layer": true,
	"stage_form_id": true,
	"visible": true,
	"image_key": true,
	"mask_image_key": true,
	"mask_offset_x": true,
	"mask_offset_y": true,
	"mask_mode": true,
	"tonecurve_image_key": true,
	"tonecurve_row": true,
	"tonecurve_sat": true,
	"normal_image_key": true,
	"toon_lut_image_key": true,
	"fit": true,
	"size_mode": true,
	"explicit_width": true,
	"explicit_height": true,
	"alpha": true,
	"x": true,
	"y": true,
	"z": true,
	"scale_x": true,
	"scale_y": true,
	"scale_z": true,
	"rotate": true,
	"rotate_x": true,
	"rotate_y": true,
	"pivot_x": true,
	"pivot_y": true,
	"pivot_z": true,
	"object_anchor": true,
	"texture_center_x": true,
	"texture_center_y": true,
	"camera_enabled": true,
	"camera_eye": true,
	"camera_target": true,
	"camera_up": true,
	"view_angle_deg": true,
	"culling": true,
	"alpha_test": true,
	"alpha_blend": true,
	"fog_use": true,
	"fog_enabled": true,
	"fog_color": true,
	"fog_near": true,
	"fog_far": true,
	"fog_scroll_x": true,
	"fog_texture_key": true,
	"light_enabled": true,
	"light_factor": true,
	"light_no": true,
	"light_diffuse": true,
	"light_ambient": true,
	"light_specular": true,
	"light_kind": true,
	"light_pos": true,
	"light_dir": true,
	"light_atten": true,
	"light_cone": true,
	"world_no": true,
	"billboard": true,
	"shading_type": true,
	"shader_option": true,
	"mesh_runtime_lights": true,
	"mesh_kind": true,
	"mesh_file_name": true,
	"lighting_type": true,
	"shadow_cast": true,
	"shadow_receive": true,
	"wipe_fx_mode": true,
	"wipe_fx_params": true,
	"wipe_src_image_key": true,
	"tr": true,
	"mono": true,
	"reverse": true,
	"bright": true,
	"dark": true,
	"color_rate": true,
	"color_add_r": true,
	"color_add_g": true,
	"color_add_b": true,
	"color_r": true,
	"color_g": true,
	"color_b": true,
	"blend": true,
	"dst_clip": true,
	"src_clip": true,
	"emote_render": true,
}

const ALLOWED_WIPE_KEYS := {
	"under": true,
	"current": true,
	"next": true,
	"over": true,
	"wipe_type": true,
	"option": true,
	"progress": true,
	"mask_image_key": true,
	"random_seed": true,
	"is_page_wipe": true,
}

const ALLOWED_DRAW_COMMAND_KEYS := {
	"kind": true,
	"pass_name": true,
	"render_target": true,
	"scissor_rect": true,
	"transform": true,
	"blend_state": true,
	"depth_state": true,
	"uniforms": true,
	"texture_keys": true,
}


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


static func _check_allowed_keys(dict: Dictionary, allowed: Dictionary, path: String) -> Dictionary:
	for k in dict.keys():
		if typeof(k) != TYPE_STRING:
			return _fail("%s: non-string key %s" % [path, str(k)])
		if not allowed.has(k):
			return _fail("%s: unknown field '%s'" % [path, k])
	return {"ok": true}


static func _is_int(v: Variant) -> bool:
	return typeof(v) == TYPE_INT


static func _is_num(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		return not is_nan(v) and not is_inf(v)
	return false


static func _is_bool(v: Variant) -> bool:
	return typeof(v) == TYPE_BOOL


static func _resolve_enum(v: Variant, by_name: Dictionary, by_code: Dictionary, label: String, path: String) -> Dictionary:
	var t: int = typeof(v)
	if t == TYPE_STRING:
		if by_name.has(v):
			return {"ok": true, "name": v, "code": by_name[v]}
		return _fail("%s: unknown %s '%s'" % [path, label, v])
	if t == TYPE_INT:
		if by_code.has(v):
			return {"ok": true, "name": by_code[v], "code": v}
		return _fail("%s: unknown %s code %d" % [path, label, v])
	return _fail("%s: invalid %s type" % [path, label])


static func _resolve_emote_blend(v: Variant, path: String) -> Dictionary:
	var t: int = typeof(v)
	if t == TYPE_STRING:
		if EMOTE_BLEND_MODES.has(v):
			return {"ok": true, "name": v, "code": int(EMOTE_BLEND_MODES[v]), "rgb_mul_2": false}
		return _fail("%s: unknown emote blend_mode '%s'" % [path, v])
	if t == TYPE_INT:
		var raw_code: int = int(v)
		if raw_code < 0 or (raw_code & (~0x1F)) != 0:
			return _fail("%s: unknown emote blend_mode code %d" % [path, raw_code])
		var high_nibble: int = raw_code & 0xF0
		if high_nibble != 0 and high_nibble != 0x10:
			return _fail("%s: unsupported emote blend_mode high flag 0x%x" % [path, high_nibble])
		var low_code: int = raw_code & 0x0F
		if not EMOTE_BLEND_BY_CODE.has(low_code):
			return _fail("%s: unknown emote blend_mode base code %d" % [path, low_code])
		return {
			"ok": true,
			"name": EMOTE_BLEND_BY_CODE[low_code],
			"code": raw_code,
			"rgb_mul_2": high_nibble == 0x10,
		}
	return _fail("%s: invalid emote blend_mode type" % path)


static func _validate_u8(v: Variant, path: String) -> Dictionary:
	if not _is_int(v) or int(v) < 0 or int(v) > 255:
		return _fail("%s: expected integer in 0..255, got %s" % [path, str(v)])
	return {"ok": true, "value": int(v)}


static func _validate_vec3(v: Variant, path: String) -> Dictionary:
	if typeof(v) != TYPE_ARRAY or v.size() != 3:
		return _fail("%s: expected 3-element numeric array" % path)
	var out: Array = []
	for i in range(3):
		if not _is_num(v[i]):
			return _fail("%s[%d]: expected finite number" % [path, i])
		out.append(_canon_float(float(v[i])))
	return {"ok": true, "value": out}


static func _validate_vec4(v: Variant, path: String) -> Dictionary:
	if typeof(v) != TYPE_ARRAY or v.size() != 4:
		return _fail("%s: expected 4-element numeric array" % path)
	var out: Array = []
	for i in range(4):
		if not _is_num(v[i]):
			return _fail("%s[%d]: expected finite number" % [path, i])
		out.append(_canon_float(float(v[i])))
	return {"ok": true, "value": out}


static func _canon_float(x: float) -> float:
	var s: float = snappedf(x, 0.000001)
	if s == 0.0:
		return 0.0
	return s


static func validate_clip_rect(clip: Variant, path: String = "clip") -> Dictionary:
	if clip == null:
		return {"ok": true, "value": null}
	if typeof(clip) != TYPE_DICTIONARY:
		return _fail("%s: expected Dictionary or null" % path)
	var clip_dict: Dictionary = clip
	var key_res: Dictionary = _check_allowed_keys(clip_dict, ALLOWED_CLIP_KEYS, path)
	if not key_res.ok:
		return key_res
	for req in ["left", "top", "right", "bottom"]:
		if not clip_dict.has(req) or not _is_int(clip_dict[req]):
			return _fail("%s.%s: expected int" % [path, req])
	var left: int = int(clip_dict["left"])
	var top: int = int(clip_dict["top"])
	var right: int = int(clip_dict["right"])
	var bottom: int = int(clip_dict["bottom"])
	if right < left or bottom < top:
		return _fail("%s: inverted clip rect (%d,%d,%d,%d)" % [path, left, top, right, bottom])
	return {
		"ok": true,
		"value": {
			"bottom": bottom,
			"left": left,
			"right": right,
			"top": top,
		},
	}


static func _validate_runtime_light(light: Variant, path: String) -> Dictionary:
	if typeof(light) != TYPE_DICTIONARY:
		return _fail("%s: expected Dictionary" % path)
	var light_dict: Dictionary = light
	var key_res: Dictionary = _check_allowed_keys(light_dict, ALLOWED_LIGHT_KEYS, path)
	if not key_res.ok:
		return key_res
	var lid: Variant = light_dict.get("id", -1)
	var lkind: Variant = light_dict.get("kind", -1)
	if not _is_int(lid) or not _is_int(lkind):
		return _fail("%s: id and kind must be ints" % path)
	var out: Dictionary = {"id": int(lid), "kind": int(lkind)}
	var defaults: Dictionary = {
		"ambient": [0.0, 0.0, 0.0, 1.0],
		"atten": [1.0, 0.0, 0.0, 5000.0],
		"cone": [0.0, 0.0, 1.0, 0.0],
		"diffuse": [0.0, 0.0, 0.0, 1.0],
		"dir": [0.0, 0.0, -1.0, 0.0],
		"pos": [0.0, 0.0, 0.0, 1.0],
		"specular": [0.0, 0.0, 0.0, 1.0],
	}
	for k in ["ambient", "atten", "cone", "diffuse", "dir", "pos", "specular"]:
		var raw: Variant = light_dict.get(k, defaults[k])
		var vr: Dictionary = _validate_vec4(raw, "%s.%s" % [path, k])
		if not vr.ok:
			return vr
		out[k] = vr.value
	return {"ok": true, "value": out}


static func _validate_emote_render(emote: Variant, path: String) -> Dictionary:
	if emote == null:
		return {"ok": true, "value": null}
	if typeof(emote) != TYPE_DICTIONARY:
		return _fail("%s: expected Dictionary or null" % path)
	var emote_dict: Dictionary = emote
	var key_res: Dictionary = _check_allowed_keys(emote_dict, ALLOWED_EMOTE_KEYS, path)
	if not key_res.ok:
		return key_res
	for req in ["render_id", "version", "width", "height"]:
		if not emote_dict.has(req) or not _is_int(emote_dict[req]):
			return _fail("%s.%s: expected int" % [path, req])
	if int(emote_dict["width"]) <= 0 or int(emote_dict["height"]) <= 0:
		return _fail("%s: width and height must be positive" % path)
	var alpha_rb: Variant = emote_dict.get("alpha_readback", false)
	var fb_valid: Variant = emote_dict.get("feedback_valid", false)
	if not _is_bool(alpha_rb) or not _is_bool(fb_valid):
		return _fail("%s: alpha_readback and feedback_valid must be bool" % path)
	var raw_draws: Variant = emote_dict.get("draws", [])
	if typeof(raw_draws) != TYPE_ARRAY:
		return _fail("%s.draws: expected Array" % path)
	var draws_arr: Array = raw_draws
	var norm_draws: Array = []
	for idx in range(draws_arr.size()):
		var d: Variant = draws_arr[idx]
		var dpath: String = "%s.draws[%d]" % [path, idx]
		if typeof(d) != TYPE_DICTIONARY:
			return _fail("%s: expected Dictionary" % dpath)
		var d_dict: Dictionary = d
		var dk: Dictionary = _check_allowed_keys(d_dict, ALLOWED_EMOTE_DRAW_KEYS, dpath)
		if not dk.ok:
			return dk
		if not d_dict.has("texture") or typeof(d_dict["texture"]) != TYPE_STRING:
			return _fail("%s.texture: expected String" % dpath)
		var bres: Dictionary = _resolve_emote_blend(d_dict.get("blend_mode", "Normal"), "%s.blend_mode" % dpath)
		if not bres.ok:
			return bres

		var clip_val: Variant = null
		if d_dict.has("clip_rect") and d_dict["clip_rect"] != null:
			var cr: Dictionary = _validate_vec4(d_dict["clip_rect"], "%s.clip_rect" % dpath)
			if not cr.ok:
				return cr
			clip_val = cr.value

		var wipe_val: Variant = null
		if d_dict.has("wipe") and d_dict["wipe"] != null:
			var wr: Dictionary = _validate_vec3(d_dict["wipe"], "%s.wipe" % dpath)
			if not wr.ok:
				return wr
			wipe_val = wr.value

		var phases_raw: Variant = d_dict.get("stencil_phases", [])
		if typeof(phases_raw) != TYPE_ARRAY:
			return _fail("%s.stencil_phases: expected Array" % dpath)
		var phases_arr: Array = phases_raw
		var phases: Array = []
		for pi in range(phases_arr.size()):
			var p: Variant = phases_arr[pi]
			if not _is_int(p) or (int(p) != 1 and int(p) != 2):
				return _fail("%s.stencil_phases[%d]: expected 1 or 2" % [dpath, pi])
			phases.append(int(p))

		var sources_raw: Variant = d_dict.get("stencil_sources", [])
		if typeof(sources_raw) != TYPE_ARRAY:
			return _fail("%s.stencil_sources: expected Array of Strings" % dpath)
		var sources_arr: Array = sources_raw
		if sources_arr.size() != phases.size():
			return _fail("%s.stencil_sources: length (%d) must match stencil_phases length (%d)" % [dpath, sources_arr.size(), phases.size()])
		var stencil_sources: Array = []
		for si in range(sources_arr.size()):
			var src_tex: Variant = sources_arr[si]
			if typeof(src_tex) != TYPE_STRING or String(src_tex).is_empty():
				return _fail("%s.stencil_sources[%d]: expected non-empty String" % [dpath, si])
			stencil_sources.append(String(src_tex))

		var s_init: Variant = d_dict.get("stencil_initial_reference", 0)
		var s_final: Variant = d_dict.get("stencil_final_reference", 0)
		if not _is_int(s_init) or not _is_int(s_final) or int(s_init) < 0 or int(s_final) < 0:
			return _fail("%s: stencil references must be non-negative ints" % dpath)
		norm_draws.append({
			"blend_code": int(bres["code"]),
			"blend_mode": bres["name"],
			"clip_rect": clip_val,
			"rgb_mul_2": bool(bres["rgb_mul_2"]),
			"stencil_final_reference": int(s_final),
			"stencil_initial_reference": int(s_init),
			"stencil_phases": phases,
			"stencil_sources": stencil_sources,
			"texture": d_dict["texture"],
			"wipe": wipe_val,
		})
	return {
		"ok": true,
		"value": {
			"alpha_readback": bool(alpha_rb),
			"draws": norm_draws,
			"feedback_valid": bool(fb_valid),
			"height": int(emote_dict["height"]),
			"render_id": int(emote_dict["render_id"]),
			"version": int(emote_dict["version"]),
			"width": int(emote_dict["width"]),
		},
	}


static func validate_render_sprite(sprite: Variant, path: String = "sprite") -> Dictionary:
	if typeof(sprite) != TYPE_DICTIONARY:
		return _fail("%s: expected Dictionary" % path)
	var sp: Dictionary = sprite
	var key_res: Dictionary = _check_allowed_keys(sp, ALLOWED_SPRITE_KEYS, path)
	if not key_res.ok:
		return key_res

	var blend_res: Dictionary = _resolve_enum(sp.get("blend", "Normal"), SPRITE_BLENDS, SPRITE_BLEND_BY_CODE, "SpriteBlend", "%s.blend" % path)
	if not blend_res.ok:
		return blend_res

	var fit_res: Dictionary = _resolve_enum(sp.get("fit", "PixelRect"), SPRITE_FITS, SPRITE_FIT_BY_CODE, "SpriteFit", "%s.fit" % path)
	if not fit_res.ok:
		return fit_res

	var size_res: Dictionary = _resolve_enum(sp.get("size_mode", "Intrinsic"), SPRITE_SIZE_MODES, SPRITE_SIZE_MODE_BY_CODE, "SpriteSizeMode", "%s.size_mode" % path)
	if not size_res.ok:
		return size_res

	var exp_w: Variant = sp.get("explicit_width", 0)
	var exp_h: Variant = sp.get("explicit_height", 0)
	if not _is_int(exp_w) or not _is_int(exp_h) or int(exp_w) < 0 or int(exp_h) < 0:
		return _fail("%s: explicit_width/explicit_height must be non-negative ints" % path)
	if size_res["name"] == "Explicit" and (int(exp_w) <= 0 or int(exp_h) <= 0):
		return _fail("%s: Explicit size_mode requires positive explicit_width and explicit_height" % path)

	var wipe_fx_res: Dictionary = _resolve_enum(sp.get("wipe_fx_mode", 0), WIPE_FX_MODES, WIPE_FX_BY_CODE, "wipe_fx_mode", "%s.wipe_fx_mode" % path)
	if not wipe_fx_res.ok:
		return wipe_fx_res

	var mesh_kind_res: Dictionary = _resolve_enum(sp.get("mesh_kind", 0), MESH_KINDS, MESH_KIND_BY_CODE, "mesh_kind", "%s.mesh_kind" % path)
	if not mesh_kind_res.ok:
		return mesh_kind_res

	var lighting_res: Dictionary = _resolve_enum(sp.get("lighting_type", "None"), MESH_LIGHTING_TYPES, MESH_LIGHTING_BY_CODE, "MeshLightingType", "%s.lighting_type" % path)
	if not lighting_res.ok:
		return lighting_res

	var shading_res: Dictionary = _resolve_enum(sp.get("shading_type", "None"), MESH_SHADING_TYPES, MESH_SHADING_BY_CODE, "MeshShadingType", "%s.shading_type" % path)
	if not shading_res.ok:
		return shading_res

	var mask_mode_res: Dictionary = _resolve_enum(sp.get("mask_mode", 0), MASK_MODES, MASK_MODE_BY_CODE, "mask_mode", "%s.mask_mode" % path)
	if not mask_mode_res.ok:
		return mask_mode_res

	var wipe_params_res: Dictionary = _validate_vec4(sp.get("wipe_fx_params", [0.0, 0.0, 0.0, 0.0]), "%s.wipe_fx_params" % path)
	if not wipe_params_res.ok:
		return wipe_params_res

	var fog_color_res: Dictionary = _validate_vec4(sp.get("fog_color", [0.0, 0.0, 0.0, 1.0]), "%s.fog_color" % path)
	if not fog_color_res.ok:
		return fog_color_res

	var cam_eye_res: Dictionary = _validate_vec3(sp.get("camera_eye", [0.0, 0.0, -1000.0]), "%s.camera_eye" % path)
	if not cam_eye_res.ok:
		return cam_eye_res

	var cam_target_res: Dictionary = _validate_vec3(sp.get("camera_target", [0.0, 0.0, 0.0]), "%s.camera_target" % path)
	if not cam_target_res.ok:
		return cam_target_res

	var cam_up_res: Dictionary = _validate_vec3(sp.get("camera_up", [0.0, 1.0, 0.0]), "%s.camera_up" % path)
	if not cam_up_res.ok:
		return cam_up_res

	var l_diff_res: Dictionary = _validate_vec4(sp.get("light_diffuse", [1.0, 1.0, 1.0, 1.0]), "%s.light_diffuse" % path)
	if not l_diff_res.ok:
		return l_diff_res

	var l_amb_res: Dictionary = _validate_vec4(sp.get("light_ambient", [0.0, 0.0, 0.0, 1.0]), "%s.light_ambient" % path)
	if not l_amb_res.ok:
		return l_amb_res

	var l_spec_res: Dictionary = _validate_vec4(sp.get("light_specular", [0.0, 0.0, 0.0, 1.0]), "%s.light_specular" % path)
	if not l_spec_res.ok:
		return l_spec_res

	var l_pos_res: Dictionary = _validate_vec4(sp.get("light_pos", [0.0, 0.0, 0.0, 0.0]), "%s.light_pos" % path)
	if not l_pos_res.ok:
		return l_pos_res

	var l_dir_res: Dictionary = _validate_vec4(sp.get("light_dir", [0.0, 0.0, -1.0, 0.0]), "%s.light_dir" % path)
	if not l_dir_res.ok:
		return l_dir_res

	var l_atten_res: Dictionary = _validate_vec4(sp.get("light_atten", [1.0, 0.0, 0.0, 5000.0]), "%s.light_atten" % path)
	if not l_atten_res.ok:
		return l_atten_res

	var l_cone_res: Dictionary = _validate_vec4(sp.get("light_cone", [0.0, 0.0, 1.0, 0.0]), "%s.light_cone" % path)
	if not l_cone_res.ok:
		return l_cone_res

	var dst_clip_res: Dictionary = validate_clip_rect(sp.get("dst_clip", null), "%s.dst_clip" % path)
	if not dst_clip_res.ok:
		return dst_clip_res

	var src_clip_res: Dictionary = validate_clip_rect(sp.get("src_clip", null), "%s.src_clip" % path)
	if not src_clip_res.ok:
		return src_clip_res

	var emote_res: Dictionary = _validate_emote_render(sp.get("emote_render", null), "%s.emote_render" % path)
	if not emote_res.ok:
		return emote_res

	for bfield in ["visible", "object_anchor", "camera_enabled", "billboard", "culling", "alpha_test", "alpha_blend", "fog_use", "fog_enabled", "light_enabled", "shadow_cast", "shadow_receive"]:
		if sp.has(bfield) and not _is_bool(sp[bfield]):
			return _fail("%s.%s: expected bool" % [path, bfield])

	for ifield in ["sorter_order", "sorter_layer", "wipe_sorter_order", "wipe_sorter_layer", "x", "y", "mask_offset_x", "mask_offset_y", "light_no", "light_kind", "world_no"]:
		if sp.has(ifield) and not _is_int(sp[ifield]):
			return _fail("%s.%s: expected int" % [path, ifield])

	var shader_opt: Variant = sp.get("shader_option", 0)
	if not _is_int(shader_opt) or int(shader_opt) < 0:
		return _fail("%s.shader_option: expected non-negative int" % path)

	for opt_ifield in ["layer_id", "sprite_id", "stage_form_id"]:
		if sp.has(opt_ifield) and sp[opt_ifield] != null and not _is_int(sp[opt_ifield]):
			return _fail("%s.%s: expected int or null" % [path, opt_ifield])

	for opt_sfield in ["image_key", "mask_image_key", "tonecurve_image_key", "normal_image_key", "toon_lut_image_key", "wipe_src_image_key", "fog_texture_key", "mesh_file_name"]:
		if sp.has(opt_sfield) and sp[opt_sfield] != null and typeof(sp[opt_sfield]) != TYPE_STRING:
			return _fail("%s.%s: expected String or null" % [path, opt_sfield])

	for u8field in ["alpha", "tr", "mono", "reverse", "bright", "dark", "color_rate", "color_add_r", "color_add_g", "color_add_b", "color_r", "color_g", "color_b"]:
		if sp.has(u8field):
			var ur: Dictionary = _validate_u8(sp[u8field], "%s.%s" % [path, u8field])
			if not ur.ok:
				return ur

	for ffield in ["z", "scale_x", "scale_y", "scale_z", "rotate", "rotate_x", "rotate_y", "pivot_x", "pivot_y", "pivot_z", "texture_center_x", "texture_center_y", "view_angle_deg", "tonecurve_row", "tonecurve_sat", "fog_near", "fog_far", "fog_scroll_x", "light_factor"]:
		if sp.has(ffield) and not _is_num(sp[ffield]):
			return _fail("%s.%s: expected finite number" % [path, ffield])

	var lights_raw: Variant = sp.get("mesh_runtime_lights", [])
	if typeof(lights_raw) != TYPE_ARRAY:
		return _fail("%s.mesh_runtime_lights: expected Array" % path)
	var lights_arr: Array = lights_raw
	var norm_lights: Array = []
	for li in range(lights_arr.size()):
		var lr: Dictionary = _validate_runtime_light(lights_arr[li], "%s.mesh_runtime_lights[%d]" % [path, li])
		if not lr.ok:
			return lr
		norm_lights.append(lr["value"])

	return {
		"ok": true,
		"normalized": {
			"alpha": int(sp.get("alpha", 255)),
			"alpha_blend": bool(sp.get("alpha_blend", true)),
			"alpha_test": bool(sp.get("alpha_test", false)),
			"billboard": bool(sp.get("billboard", false)),
			"blend": blend_res["name"],
			"blend_code": blend_res["code"],
			"bright": int(sp.get("bright", 0)),
			"camera_enabled": bool(sp.get("camera_enabled", false)),
			"camera_eye": cam_eye_res["value"],
			"camera_target": cam_target_res["value"],
			"camera_up": cam_up_res["value"],
			"color_add_b": int(sp.get("color_add_b", 0)),
			"color_add_g": int(sp.get("color_add_g", 0)),
			"color_add_r": int(sp.get("color_add_r", 0)),
			"color_b": int(sp.get("color_b", 0)),
			"color_g": int(sp.get("color_g", 0)),
			"color_r": int(sp.get("color_r", 0)),
			"color_rate": int(sp.get("color_rate", 0)),
			"culling": bool(sp.get("culling", false)),
			"dark": int(sp.get("dark", 0)),
			"dst_clip": dst_clip_res["value"],
			"emote_render": emote_res["value"],
			"explicit_height": int(exp_h),
			"explicit_width": int(exp_w),
			"fit": fit_res["name"],
			"fog_color": fog_color_res["value"],
			"fog_enabled": bool(sp.get("fog_enabled", false)),
			"fog_far": _canon_float(float(sp.get("fog_far", 0.0))),
			"fog_near": _canon_float(float(sp.get("fog_near", 0.0))),
			"fog_scroll_x": _canon_float(float(sp.get("fog_scroll_x", 0.0))),
			"fog_texture_key": sp.get("fog_texture_key", null),
			"fog_use": bool(sp.get("fog_use", false)),
			"image_key": sp.get("image_key", null),
			"layer_id": sp.get("layer_id", null),
			"light_ambient": l_amb_res["value"],
			"light_atten": l_atten_res["value"],
			"light_cone": l_cone_res["value"],
			"light_diffuse": l_diff_res["value"],
			"light_dir": l_dir_res["value"],
			"light_enabled": bool(sp.get("light_enabled", false)),
			"light_factor": _canon_float(float(sp.get("light_factor", 0.0))),
			"light_kind": int(sp.get("light_kind", -1)),
			"light_no": int(sp.get("light_no", -1)),
			"light_pos": l_pos_res["value"],
			"light_specular": l_spec_res["value"],
			"lighting_type": lighting_res["name"],
			"lighting_type_code": lighting_res["code"],
			"mask_image_key": sp.get("mask_image_key", null),
			"mask_mode": mask_mode_res["name"],
			"mask_mode_code": mask_mode_res["code"],
			"mask_offset_x": int(sp.get("mask_offset_x", 0)),
			"mask_offset_y": int(sp.get("mask_offset_y", 0)),
			"mesh_file_name": sp.get("mesh_file_name", null),
			"mesh_kind": mesh_kind_res["name"],
			"mesh_kind_code": mesh_kind_res["code"],
			"mesh_runtime_lights": norm_lights,
			"mono": int(sp.get("mono", 0)),
			"normal_image_key": sp.get("normal_image_key", null),
			"object_anchor": bool(sp.get("object_anchor", false)),
			"pivot_x": _canon_float(float(sp.get("pivot_x", 0.0))),
			"pivot_y": _canon_float(float(sp.get("pivot_y", 0.0))),
			"pivot_z": _canon_float(float(sp.get("pivot_z", 0.0))),
			"reverse": int(sp.get("reverse", 0)),
			"rotate": _canon_float(float(sp.get("rotate", 0.0))),
			"rotate_x": _canon_float(float(sp.get("rotate_x", 0.0))),
			"rotate_y": _canon_float(float(sp.get("rotate_y", 0.0))),
			"scale_x": _canon_float(float(sp.get("scale_x", 1.0))),
			"scale_y": _canon_float(float(sp.get("scale_y", 1.0))),
			"scale_z": _canon_float(float(sp.get("scale_z", 1.0))),
			"shader_option": int(shader_opt),
			"shading_type": shading_res["name"],
			"shading_type_code": shading_res["code"],
			"shadow_cast": bool(sp.get("shadow_cast", false)),
			"shadow_receive": bool(sp.get("shadow_receive", false)),
			"size_mode": size_res["name"],
			"sorter_layer": int(sp.get("sorter_layer", 0)),
			"sorter_order": int(sp.get("sorter_order", 0)),
			"sprite_id": sp.get("sprite_id", null),
			"src_clip": src_clip_res["value"],
			"stage_form_id": sp.get("stage_form_id", null),
			"texture_center_x": _canon_float(float(sp.get("texture_center_x", 0.0))),
			"texture_center_y": _canon_float(float(sp.get("texture_center_y", 0.0))),
			"tonecurve_image_key": sp.get("tonecurve_image_key", null),
			"tonecurve_row": _canon_float(float(sp.get("tonecurve_row", 0.0))),
			"tonecurve_sat": _canon_float(float(sp.get("tonecurve_sat", 0.0))),
			"toon_lut_image_key": sp.get("toon_lut_image_key", null),
			"tr": int(sp.get("tr", 255)),
			"view_angle_deg": _canon_float(float(sp.get("view_angle_deg", 45.0))),
			"visible": bool(sp.get("visible", false)),
			"wipe_fx_code": wipe_fx_res["code"],
			"wipe_fx_mode": wipe_fx_res["name"],
			"wipe_fx_params": wipe_params_res["value"],
			"wipe_sorter_layer": int(sp.get("wipe_sorter_layer", sp.get("sorter_layer", 0))),
			"wipe_sorter_order": int(sp.get("wipe_sorter_order", sp.get("sorter_order", 0))),
			"wipe_src_image_key": sp.get("wipe_src_image_key", null),
			"world_no": int(sp.get("world_no", -1)),
			"x": int(sp.get("x", 0)),
			"y": int(sp.get("y", 0)),
			"z": _canon_float(float(sp.get("z", 0.0))),
		},
	}


static func _validate_sprite_list(raw_list: Variant, path: String) -> Dictionary:
	if typeof(raw_list) != TYPE_ARRAY:
		return _fail("%s: expected Array" % path)
	var list_arr: Array = raw_list
	var out: Array = []
	for i in range(list_arr.size()):
		var res: Dictionary = validate_render_sprite(list_arr[i], "%s[%d]" % [path, i])
		if not res.ok:
			return res
		out.append(res["normalized"])
	return {"ok": true, "value": out}


static func validate_wipe_plan(wipe: Variant, path: String = "wipe") -> Dictionary:
	if wipe == null:
		return {"ok": true, "value": null}
	if typeof(wipe) != TYPE_DICTIONARY:
		return _fail("%s: expected Dictionary or null" % path)
	var wipe_dict: Dictionary = wipe
	var key_res: Dictionary = _check_allowed_keys(wipe_dict, ALLOWED_WIPE_KEYS, path)
	if not key_res.ok:
		return key_res

	if not wipe_dict.has("wipe_type") or not _is_int(wipe_dict["wipe_type"]):
		return _fail("%s.wipe_type: expected int" % path)
	var wt: int = int(wipe_dict["wipe_type"])

	if not wipe_dict.has("progress") or not _is_num(wipe_dict["progress"]):
		return _fail("%s.progress: expected finite number" % path)
	var prog: float = float(wipe_dict["progress"])
	if prog < 0.0 or prog > 1.0:
		return _fail("%s.progress: must be in [0.0, 1.0], got %s" % [path, str(prog)])

	var rseed: Variant = wipe_dict.get("random_seed", 0)
	if not _is_int(rseed) or int(rseed) < 0:
		return _fail("%s.random_seed: expected non-negative int" % path)

	var derived_page_wipe: bool = wt == 300 or wt == 301
	if wipe_dict.has("is_page_wipe"):
		var raw_page: Variant = wipe_dict["is_page_wipe"]
		if not _is_bool(raw_page):
			return _fail("%s.is_page_wipe: expected bool" % path)
		if bool(raw_page) != derived_page_wipe:
			return _fail("%s.is_page_wipe: value %s contradicts wipe_type %d (expected %s)" % [path, str(raw_page), wt, str(derived_page_wipe)])

	if wipe_dict.has("mask_image_key") and wipe_dict["mask_image_key"] != null and typeof(wipe_dict["mask_image_key"]) != TYPE_STRING:
		return _fail("%s.mask_image_key: expected String or null" % path)

	var opt_raw: Variant = wipe_dict.get("option", [])
	if typeof(opt_raw) != TYPE_ARRAY or opt_raw.size() > 16:
		return _fail("%s.option: expected Array of at most 16 ints" % path)
	var opt_arr: Array = opt_raw
	var opt_out: Array = []
	for i in range(opt_arr.size()):
		if not _is_int(opt_arr[i]):
			return _fail("%s.option[%d]: expected int" % [path, i])
		opt_out.append(int(opt_arr[i]))

	var under_res: Dictionary = _validate_sprite_list(wipe_dict.get("under", []), "%s.under" % path)
	if not under_res.ok:
		return under_res
	var curr_res: Dictionary = _validate_sprite_list(wipe_dict.get("current", []), "%s.current" % path)
	if not curr_res.ok:
		return curr_res
	var next_res: Dictionary = _validate_sprite_list(wipe_dict.get("next", []), "%s.next" % path)
	if not next_res.ok:
		return next_res
	var over_res: Dictionary = _validate_sprite_list(wipe_dict.get("over", []), "%s.over" % path)
	if not over_res.ok:
		return over_res

	return {
		"ok": true,
		"value": {
			"current": curr_res["value"],
			"is_page_wipe": derived_page_wipe,
			"mask_image_key": wipe_dict.get("mask_image_key", null),
			"next": next_res["value"],
			"option": opt_out,
			"over": over_res["value"],
			"progress": _canon_float(prog),
			"random_seed": int(rseed),
			"under": under_res["value"],
			"wipe_type": wt,
		},
	}


static func validate_draw_command(cmd: Variant, path: String = "command") -> Dictionary:
	if typeof(cmd) != TYPE_DICTIONARY:
		return _fail("%s: expected Dictionary" % path)
	var cmd_dict: Dictionary = cmd
	var key_res: Dictionary = _check_allowed_keys(cmd_dict, ALLOWED_DRAW_COMMAND_KEYS, path)
	if not key_res.ok:
		return key_res
	for req in ["kind", "pass_name", "render_target", "blend_state", "depth_state", "uniforms", "texture_keys"]:
		if not cmd_dict.has(req):
			return _fail("%s.%s: missing required field" % [path, req])
	if typeof(cmd_dict["kind"]) != TYPE_STRING or not DRAW_COMMAND_KINDS.has(cmd_dict["kind"]):
		return _fail("%s.kind: unknown draw command kind '%s'" % [path, str(cmd_dict["kind"])])
	if typeof(cmd_dict["pass_name"]) != TYPE_STRING or String(cmd_dict["pass_name"]).is_empty():
		return _fail("%s.pass_name: expected non-empty String" % path)
	if typeof(cmd_dict["render_target"]) != TYPE_STRING or String(cmd_dict["render_target"]).is_empty():
		return _fail("%s.render_target: expected non-empty String" % path)
	var sc_res: Dictionary = validate_clip_rect(cmd_dict.get("scissor_rect", null), "%s.scissor_rect" % path)
	if not sc_res.ok:
		return sc_res
	for dfield in ["blend_state", "depth_state", "uniforms", "texture_keys"]:
		if typeof(cmd_dict[dfield]) != TYPE_DICTIONARY:
			return _fail("%s.%s: expected Dictionary" % [path, dfield])
	if cmd_dict.has("transform") and cmd_dict["transform"] != null and typeof(cmd_dict["transform"]) != TYPE_DICTIONARY:
		return _fail("%s.transform: expected Dictionary or null" % path)
	return {"ok": true}


static func validate_render_frame(frame: Variant) -> Dictionary:
	if typeof(frame) != TYPE_DICTIONARY:
		return _fail("frame: expected Dictionary")
	var frame_dict: Dictionary = frame
	var key_res: Dictionary = _check_allowed_keys(frame_dict, ALLOWED_FRAME_KEYS, "frame")
	if not key_res.ok:
		return key_res
	if not frame_dict.has("schema_version") or not _is_int(frame_dict["schema_version"]):
		return _fail("frame.schema_version: expected int")
	if int(frame_dict["schema_version"]) != SCHEMA_VERSION:
		return _fail("frame.schema_version: unsupported version %d (expected %d)" % [int(frame_dict["schema_version"]), SCHEMA_VERSION])

	var lw: Variant = frame_dict.get("logical_width", 1280)
	var lh: Variant = frame_dict.get("logical_height", 720)
	if not _is_int(lw) or not _is_int(lh) or int(lw) <= 0 or int(lh) <= 0:
		return _fail("frame: logical_width and logical_height must be positive ints")

	var clear_res: Dictionary = _validate_vec4(frame_dict.get("clear_color", [0.0, 0.0, 0.0, 1.0]), "frame.clear_color")
	if not clear_res.ok:
		return clear_res

	var sprites_res: Dictionary = _validate_sprite_list(frame_dict.get("sprites", []), "frame.sprites")
	if not sprites_res.ok:
		return sprites_res

	var wipe_res: Dictionary = validate_wipe_plan(frame_dict.get("wipe", null), "frame.wipe")
	if not wipe_res.ok:
		return wipe_res

	var sprites_val: Array = sprites_res["value"]
	if wipe_res["value"] != null and not sprites_val.is_empty():
		return _fail("frame: non-empty sprites cannot be combined with active wipe")

	return {
		"ok": true,
		"normalized": {
			"clear_color": clear_res["value"],
			"logical_height": int(lh),
			"logical_width": int(lw),
			"schema_version": SCHEMA_VERSION,
			"sprites": sprites_val,
			"wipe": wipe_res["value"],
		},
	}


static func _sort_sprites(sprites: Array) -> Array:
	var indexed: Array = []
	for i in range(sprites.size()):
		indexed.append({"idx": i, "s": sprites[i]})
	indexed.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa: Dictionary = a["s"]
		var sb: Dictionary = b["s"]
		if int(sa["sorter_order"]) != int(sb["sorter_order"]):
			return int(sa["sorter_order"]) < int(sb["sorter_order"])
		if int(sa["sorter_layer"]) != int(sb["sorter_layer"]):
			return int(sa["sorter_layer"]) < int(sb["sorter_layer"])
		return int(a["idx"]) < int(b["idx"])
	)
	var out: Array = []
	for entry in indexed:
		var entry_dict: Dictionary = entry
		out.append(entry_dict["s"])
	return out


static func _build_sprite_command(s: Dictionary, pass_name: String, target: String) -> Dictionary:
	var is_mesh: bool = int(s["mesh_kind_code"]) != 0
	var cmd_kind: String = "mesh_3d" if is_mesh else "sprite_2d"
	var tex0_val: Variant = s["image_key"]
	if s["emote_render"] != null:
		var er: Dictionary = s["emote_render"]
		tex0_val = "emote_rt_%d" % int(er["render_id"])
	var tex_keys: Dictionary = {
		"fog": s["fog_texture_key"],
		"mask": s["mask_image_key"],
		"shadow": "rt_shadow_map" if bool(s["shadow_receive"]) else null,
		"tex0": tex0_val,
		"tex5": s["normal_image_key"],
		"tex6": s["toon_lut_image_key"],
		"tonecurve": s["tonecurve_image_key"],
		"wipe_src": s["wipe_src_image_key"],
	}
	return {
		"blend_state": {
			"alpha_blend": s["alpha_blend"],
			"alpha_test": s["alpha_test"],
			"blend": s["blend"],
			"blend_code": s["blend_code"],
			"culling": s["culling"],
		},
		"depth_state": {
			"depth_test": is_mesh or bool(s["camera_enabled"]),
			"depth_write": is_mesh and int(s["blend_code"]) == 0,
		},
		"kind": cmd_kind,
		"pass_name": pass_name,
		"render_target": target,
		"scissor_rect": s["dst_clip"],
		"texture_keys": tex_keys,
		"transform": {
			"billboard": s["billboard"],
			"camera_enabled": s["camera_enabled"],
			"camera_eye": s["camera_eye"],
			"camera_target": s["camera_target"],
			"camera_up": s["camera_up"],
			"explicit_height": s["explicit_height"],
			"explicit_width": s["explicit_width"],
			"fit": s["fit"],
			"object_anchor": s["object_anchor"],
			"pivot": [s["pivot_x"], s["pivot_y"], s["pivot_z"]],
			"rotate": [s["rotate_x"], s["rotate_y"], s["rotate"]],
			"scale": [s["scale_x"], s["scale_y"], s["scale_z"]],
			"size_mode": s["size_mode"],
			"src_clip": s["src_clip"],
			"texture_center": [s["texture_center_x"], s["texture_center_y"]],
			"view_angle_deg": s["view_angle_deg"],
			"world_no": s["world_no"],
			"x": s["x"],
			"y": s["y"],
			"z": s["z"],
		},
		"uniforms": {
			"alpha": s["alpha"],
			"bright": s["bright"],
			"color_add": [s["color_add_r"], s["color_add_g"], s["color_add_b"]],
			"color_rate": s["color_rate"],
			"color_tgt": [s["color_r"], s["color_g"], s["color_b"]],
			"dark": s["dark"],
			"fog_color": s["fog_color"],
			"fog_enabled": s["fog_enabled"],
			"fog_far": s["fog_far"],
			"fog_near": s["fog_near"],
			"fog_scroll_x": s["fog_scroll_x"],
			"fog_use": s["fog_use"],
			"light_ambient": s["light_ambient"],
			"light_atten": s["light_atten"],
			"light_cone": s["light_cone"],
			"light_diffuse": s["light_diffuse"],
			"light_dir": s["light_dir"],
			"light_enabled": s["light_enabled"],
			"light_factor": s["light_factor"],
			"light_kind": s["light_kind"],
			"light_no": s["light_no"],
			"light_pos": s["light_pos"],
			"light_specular": s["light_specular"],
			"lighting_type": s["lighting_type"],
			"mask_mode": s["mask_mode"],
			"mask_offset": [s["mask_offset_x"], s["mask_offset_y"]],
			"mesh_file_name": s["mesh_file_name"],
			"mesh_kind": s["mesh_kind"],
			"mesh_runtime_lights": s["mesh_runtime_lights"],
			"mono": s["mono"],
			"reverse": s["reverse"],
			"shader_option": s["shader_option"],
			"shading_type": s["shading_type"],
			"shadow_cast": s["shadow_cast"],
			"shadow_receive": s["shadow_receive"],
			"sorter_layer": s["sorter_layer"],
			"sorter_order": s["sorter_order"],
			"tonecurve_row": s["tonecurve_row"],
			"tonecurve_sat": s["tonecurve_sat"],
			"tr": s["tr"],
			"wipe_fx_code": s["wipe_fx_code"],
			"wipe_fx_mode": s["wipe_fx_mode"],
			"wipe_fx_params": s["wipe_fx_params"],
		},
	}


static func _collect_prepasses(all_sprites: Array) -> Array:
	var sorted_sprites: Array = _sort_sprites(all_sprites)
	var prepasses: Array = []
	var shadow_cmds: Array = []
	var seen_emotes: Dictionary = {}
	var emote_entries: Array = []

	for item in sorted_sprites:
		var s: Dictionary = item
		if not bool(s["visible"]):
			continue
		if bool(s["shadow_cast"]) and int(s["mesh_kind_code"]) != 0:
			shadow_cmds.append({
				"blend_state": {"alpha_blend": false, "alpha_test": s["alpha_test"], "blend": "Normal", "blend_code": 0, "culling": s["culling"]},
				"depth_state": {"depth_test": true, "depth_write": true},
				"kind": "shadow_caster",
				"pass_name": "shadow_map",
				"render_target": "rt_shadow_map",
				"scissor_rect": null,
				"texture_keys": {"tex0": s["image_key"]},
				"transform": {
					"pivot": [s["pivot_x"], s["pivot_y"], s["pivot_z"]],
					"rotate": [s["rotate_x"], s["rotate_y"], s["rotate"]],
					"scale": [s["scale_x"], s["scale_y"], s["scale_z"]],
					"x": s["x"],
					"y": s["y"],
					"z": s["z"],
				},
				"uniforms": {"mesh_file_name": s["mesh_file_name"], "mesh_kind": s["mesh_kind"]},
			})
		if s["emote_render"] != null:
			var er: Dictionary = s["emote_render"]
			var rid: int = int(er["render_id"])
			if not seen_emotes.has(rid):
				seen_emotes[rid] = true
				var e_target: String = "emote_rt_%d" % rid
				var e_pass: String = "emote_compose_%d" % rid
				var e_cmds: Array = []
				var er_draws: Array = er["draws"]
				for d_item in er_draws:
					var d: Dictionary = d_item
					var phases: Array = d["stencil_phases"]
					var stencil_sources: Array = d["stencil_sources"]
					for pi in range(phases.size()):
						var phase: int = int(phases[pi])
						e_cmds.append({
							"blend_state": {"alpha_blend": false, "alpha_test": true, "blend": "Normal", "blend_code": 0, "culling": false},
							"depth_state": {"depth_test": false, "depth_write": false, "stencil_phase": phase},
							"kind": "emote_stencil",
							"pass_name": e_pass,
							"render_target": e_target,
							"scissor_rect": null,
							"texture_keys": {"tex0": stencil_sources[pi]},
							"transform": null,
							"uniforms": {"clip_rect": d["clip_rect"], "stencil_phase": phase, "wipe": d["wipe"]},
						})
					e_cmds.append({
						"blend_state": {
							"alpha_blend": true,
							"alpha_test": true,
							"blend": d["blend_mode"],
							"blend_code": d["blend_code"],
							"culling": false,
							"rgb_mul_2": d["rgb_mul_2"],
						},
						"depth_state": {
							"depth_test": false,
							"depth_write": false,
							"stencil_final_reference": d["stencil_final_reference"],
							"stencil_initial_reference": d["stencil_initial_reference"],
						},
						"kind": "emote_sprite",
						"pass_name": e_pass,
						"render_target": e_target,
						"scissor_rect": null,
						"texture_keys": {"tex0": d["texture"]},
						"transform": null,
						"uniforms": {
							"alpha_readback": er["alpha_readback"],
							"clip_rect": d["clip_rect"],
							"feedback_valid": er["feedback_valid"],
							"version": er["version"],
							"wipe": d["wipe"],
						},
					})
				emote_entries.append({
					"pass": {
						"clear_color": [0.0, 0.0, 0.0, 0.0],
						"commands": e_cmds,
						"name": e_pass,
						"render_target": e_target,
					},
					"render_id": rid,
				})

	emote_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["render_id"]) < int(b["render_id"])
	)

	if not shadow_cmds.is_empty():
		prepasses.append({
			"clear_color": [1.0, 1.0, 1.0, 1.0],
			"commands": shadow_cmds,
			"name": "shadow_map",
			"render_target": "rt_shadow_map",
		})
	for ep_entry in emote_entries:
		var ep_dict: Dictionary = ep_entry
		prepasses.append(ep_dict["pass"])
	return prepasses


static func _sprites_to_pass(sprites: Array, pass_name: String, target: String, clear_color: Variant) -> Dictionary:
	var sorted: Array = _sort_sprites(sprites)
	var cmds: Array = []
	for item in sorted:
		var s: Dictionary = item
		if not bool(s["visible"]):
			continue
		cmds.append(_build_sprite_command(s, pass_name, target))
	return {
		"clear_color": clear_color,
		"commands": cmds,
		"name": pass_name,
		"render_target": target,
	}


## JSON uses a float for all numbers in Godot; normalize exact integers
## before validating the same schema as an in-process dictionary.
static func normalize_json_draw_plan(json: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(json) != OK:
		return _fail("Native core supplied malformed Render IR JSON")
	var data: Variant = _exact_json_numbers(parser.data)
	if data is Dictionary:
		var d: Dictionary = data
		if d.has("passes") and d.has("logical_size") and not d.has("sprites"):
			for k in d.keys():
				if String(k) not in ["schema_version", "logical_size", "passes"]:
					return _fail("plan: unknown top-level field '%s'" % String(k))
			if not d.has("schema_version") or not _is_int(d["schema_version"]) or int(d["schema_version"]) != SCHEMA_VERSION:
				return _fail("plan.schema_version: unsupported or missing schema_version")
			var ls: Variant = d["logical_size"]
			if not (ls is Array) or (ls as Array).size() != 2 or not _is_int(ls[0]) or not _is_int(ls[1]) or int(ls[0]) <= 0 or int(ls[1]) <= 0:
				return _fail("plan.logical_size: expected [positive_int, positive_int]")
			if not (d["passes"] is Array):
				return _fail("plan.passes: expected Array")
			return {"ok": true, "plan": d}
	return normalize_draw_plan(data)


# Only walk the private, freshly parsed JSON tree; never mutate a caller's DrawPlan.
static func _exact_json_numbers(value: Variant) -> Variant:
	if value is float and absf(value) < 9007199254740992.0 and value == floorf(value):
		return int(value)
	if value is Array:
		var arr: Array = value
		for i in range(arr.size()):
			var item: Variant = arr[i]
			if item is float or item is Array or item is Dictionary:
				arr[i] = _exact_json_numbers(item)
		return arr
	if value is Dictionary:
		var dict: Dictionary = value
		for key: Variant in dict:
			var item: Variant = dict[key]
			if item is float or item is Array or item is Dictionary:
				dict[key] = _exact_json_numbers(item)
		return dict
	return value


static func normalize_draw_plan(frame: Variant) -> Dictionary:
	var vres: Dictionary = validate_render_frame(frame)
	if not vres.ok:
		return vres
	var nf: Dictionary = vres["normalized"]
	var passes: Array = []

	if nf["wipe"] == null:
		var nf_sprites: Array = nf["sprites"]
		for pp in _collect_prepasses(nf_sprites):
			passes.append(pp)
		passes.append(_sprites_to_pass(nf_sprites, "main", "swapchain", nf["clear_color"]))
	else:
		var w: Dictionary = nf["wipe"]
		var all_wipe_sprites: Array = []
		all_wipe_sprites.append_array(w["under"])
		all_wipe_sprites.append_array(w["current"])
		all_wipe_sprites.append_array(w["next"])
		all_wipe_sprites.append_array(w["over"])
		for pp in _collect_prepasses(all_wipe_sprites):
			passes.append(pp)
		passes.append(_sprites_to_pass(w["under"], "wipe_under", "rt_under", nf["clear_color"]))
		passes.append(_sprites_to_pass(w["current"], "wipe_current", "rt_current", [0.0, 0.0, 0.0, 0.0]))
		passes.append(_sprites_to_pass(w["next"], "wipe_next", "rt_next", [0.0, 0.0, 0.0, 0.0]))
		var is_pw: bool = bool(w["is_page_wipe"])
		var comp_kind: String = "page_wipe" if is_pw else "wipe_composite"
		passes.append({
			"clear_color": nf["clear_color"],
			"commands": [
				{
					"blend_state": {"alpha_blend": false, "alpha_test": false, "blend": "Normal", "blend_code": 0, "culling": false},
					"depth_state": {"depth_test": is_pw, "depth_write": is_pw},
					"kind": comp_kind,
					"pass_name": "wipe_composite",
					"render_target": "swapchain",
					"scissor_rect": null,
					"texture_keys": {
						"current": "rt_current",
						"mask": w["mask_image_key"],
						"next": "rt_next",
						"under": "rt_under",
					},
					"transform": null,
					"uniforms": {
						"is_page_wipe": is_pw,
						"option": w["option"],
						"progress": w["progress"],
						"random_seed": w["random_seed"],
						"wipe_type": w["wipe_type"],
					},
				},
			],
			"name": "wipe_composite",
			"render_target": "swapchain",
		})
		var over_list: Array = w["over"]
		if not over_list.is_empty():
			passes.append(_sprites_to_pass(over_list, "wipe_over", "swapchain", null))

	var plan: Dictionary = {
		"logical_size": [nf["logical_width"], nf["logical_height"]],
		"passes": passes,
		"schema_version": SCHEMA_VERSION,
	}
	return {"ok": true, "plan": plan}


static func _canonicalize(v: Variant) -> Variant:
	var t: int = typeof(v)
	if t == TYPE_DICTIONARY:
		var d: Dictionary = v
		var keys: Array = d.keys()
		keys.sort()
		var out: Dictionary = {}
		for k in keys:
			out[k] = _canonicalize(d[k])
		return out
	if t == TYPE_ARRAY:
		var arr: Array = v
		var out_arr: Array = []
		for item in arr:
			out_arr.append(_canonicalize(item))
		return out_arr
	if t == TYPE_FLOAT:
		return _canon_float(float(v))
	return v


static func dump_normalized_json(frame: Variant) -> Dictionary:
	var res: Dictionary = normalize_draw_plan(frame)
	if not res.ok:
		return res
	var canon: Variant = _canonicalize(res["plan"])
	return {"ok": true, "json": JSON.stringify(canon, "", true)}
