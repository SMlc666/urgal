extends "res://engines/siglus/render/urgal_siglus_godot_renderer.gd"

## Asset-free scalar reference for comparison tests only. No runtime falls
## back to this implementation when RenderingDevice is absent or refuses IR.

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
				return _fail("Software reference has no implementation for wipe %d or its mask is absent" % wipe_type)

			target_buf[idx] = clampi(int(round(out_c.r * 255.0)), 0, 255)
			target_buf[idx + 1] = clampi(int(round(out_c.g * 255.0)), 0, 255)
			target_buf[idx + 2] = clampi(int(round(out_c.b * 255.0)), 0, 255)
			target_buf[idx + 3] = clampi(int(round(out_c.a * 255.0)), 0, 255)

	return {"ok": true}


func execute_draw_plan(plan: Variant, target_fb: Variant = null, _detailed: bool = true) -> Dictionary:
	_last_execution_backend = ""
	_last_capture = {}
	var rd_res: Dictionary = build_rd_pass_descriptors(plan)
	if not bool(rd_res.get("ok", false)):
		return rd_res
	var st: Dictionary = _validate_plan_structure(plan)
	var lw: int = int(st["width"])
	var lh: int = int(st["height"])
	var passes: Array = st["passes"]

	var targets: Dictionary = {}
	var executed_passes: PackedStringArray = PackedStringArray()
	var page_geometry_approximate := false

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
				if pass_kind == "page_wipe_300" or pass_kind == "page_wipe_301" or int(c_dict.uniforms.get("wipe_type", 0)) in [300, 301]:
					if c_dict.uniforms.has("page_draws"):
						return _fail("Software reference does not implement actual native page geometry")
					page_geometry_approximate = true
				var w_res: Dictionary = _rasterize_wipe_composite(rt_buf, lw, lh, targets, c_dict, pass_kind)
				if not bool(w_res.get("ok", false)):
					return w_res
			elif ckind == "mesh_3d" or ckind == "shadow_caster" or ckind == "emote_stencil" or ckind == "emote_sprite":
				return _fail("%s: software reference does not implement %s" % [cpath, ckind])
			else:
				return _fail("%s: unhandled command kind '%s'" % [cpath, ckind])

		targets[rt_name] = rt_buf
		executed_passes.append(pass_kind)

	if not targets.has("swapchain"):
		return _fail("Render IR provided no presentable swapchain")
	var final_rgba: PackedByteArray = targets["swapchain"]
	if target_fb != null:
		if target_fb.logical_size.x != lw or target_fb.logical_size.y != lh or target_fb.surface == null:
			target_fb.configure(lw, lh)
		if target_fb.surface != null and target_fb.surface.image != null:
			target_fb.surface.image.set_data(lw, lh, false, Image.FORMAT_RGBA8, final_rgba)
			target_fb.present()

	_last_execution_backend = "software"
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
		"page_geometry_approximate": page_geometry_approximate,
		"width": lw,
		"height": lh,
		"rgba8": final_rgba,
		"frame_capture": _last_capture,
		"executed_passes": executed_passes,
		"rd_passes": rd_res["rd_passes"],
		"execution_backend": "software",
		"rd_device_name": "",
	}
