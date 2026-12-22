class_name UrgalSiglusRdGpuBackend
extends RefCounted

## Real Godot 4.7 Vulkan RenderingDevice GPU execution backend for SiglusEngine
## Draw Plans (2D sprites, Wipe composites, 3D mesh_3d, and E-mote passes).
##
## Compiles GLSL 450 compute shaders to SPIR-V at runtime via
## `RenderingServer.create_local_rendering_device()` and executes all passes on
## the Vulkan device (hardware GPU or Mesa Lavapipe in CI), reading back the
## final RGBA8 framebuffer via `rd.buffer_get_data(...)`.

const _GLSL_COMMON := """
vec4 unpack_rgba8(uint p) {
	return vec4(
		float(p & 0xFFu) / 255.0,
		float((p >> 8u) & 0xFFu) / 255.0,
		float((p >> 16u) & 0xFFu) / 255.0,
		float((p >> 24u) & 0xFFu) / 255.0
	);
}

uint pack_rgba8(vec4 c) {
	uint r = uint(clamp(round(clamp(c.r, 0.0, 1.0) * 255.0), 0.0, 255.0));
	uint g = uint(clamp(round(clamp(c.g, 0.0, 1.0) * 255.0), 0.0, 255.0));
	uint b = uint(clamp(round(clamp(c.b, 0.0, 1.0) * 255.0), 0.0, 255.0));
	uint a = uint(clamp(round(clamp(c.a, 0.0, 1.0) * 255.0), 0.0, 255.0));
	return r | (g << 8u) | (b << 16u) | (a << 24u);
}

float mask_fade_val(int opt0) {
	if (opt0 == 0) return 0.0;
	if (opt0 == 1) return 0.5;
	if (opt0 == 2) return 0.75;
	if (opt0 == 3) return 0.875;
	if (opt0 == 4) return 0.9375;
	if (opt0 == 5) return 0.96875;
	if (opt0 == 6) return 0.984375;
	if (opt0 == 7) return 0.9921875;
	return 1.0;
}

float mask_reveal_val(float progress, float threshold, float fade) {
	float p = clamp(progress, 0.0, 1.0);
	float f = clamp(fade, 0.0, 1.0);
	if (f <= 0.0001) {
		return (p >= threshold) ? 1.0 : 0.0;
	}
	float t = threshold * (1.0 - f);
	return clamp((p - t) / f, 0.0, 1.0);
}

vec4 alpha_over_rgba(vec4 under_c, vec4 over_c) {
	float oa = clamp(over_c.a, 0.0, 1.0);
	float ua = clamp(under_c.a, 0.0, 1.0);
	float out_a = oa + ua * (1.0 - oa);
	if (out_a <= 0.00001) {
		return vec4(0.0);
	}
	vec3 out_rgb = (over_c.rgb * oa + under_c.rgb * ua * (1.0 - oa)) / out_a;
	return vec4(out_rgb, out_a);
}
"""

const _GLSL_SPRITE_2D := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) buffer TargetBuf { uint target_px[]; };
layout(set = 0, binding = 1, std430) readonly buffer TexBuf { uint tex_px[]; };
layout(set = 0, binding = 2, std430) readonly buffer MaskBuf { uint mask_px[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[13]; };

""" + _GLSL_COMMON + """

vec4 sample_tex(int tw, int th, float u, float v) {
	float fx = clamp(u, 0.0, 1.0) * float(tw) - 0.5;
	float fy = clamp(v, 0.0, 1.0) * float(th) - 0.5;
	int x0 = int(floor(fx));
	int y0 = int(floor(fy));
	float tx = fx - float(x0);
	float ty = fy - float(y0);
	int cx0 = clamp(x0, 0, tw - 1);
	int cy0 = clamp(y0, 0, th - 1);
	int cx1 = clamp(x0 + 1, 0, tw - 1);
	int cy1 = clamp(y0 + 1, 0, th - 1);
	vec4 c00 = unpack_rgba8(tex_px[cy0 * tw + cx0]);
	vec4 c10 = unpack_rgba8(tex_px[cy0 * tw + cx1]);
	vec4 c01 = unpack_rgba8(tex_px[cy1 * tw + cx0]);
	vec4 c11 = unpack_rgba8(tex_px[cy1 * tw + cx1]);
	vec4 top = mix(c00, c10, tx);
	vec4 bot = mix(c01, c11, tx);
	return mix(top, bot, ty);
}

vec4 sample_mask(int mw, int mh, float u, float v) {
	float fx = clamp(u, 0.0, 1.0) * float(mw) - 0.5;
	float fy = clamp(v, 0.0, 1.0) * float(mh) - 0.5;
	int x0 = int(floor(fx));
	int y0 = int(floor(fy));
	float tx = fx - float(x0);
	float ty = fy - float(y0);
	int cx0 = clamp(x0, 0, mw - 1);
	int cy0 = clamp(y0, 0, mh - 1);
	int cx1 = clamp(x0 + 1, 0, mw - 1);
	int cy1 = clamp(y0 + 1, 0, mh - 1);
	vec4 c00 = unpack_rgba8(mask_px[cy0 * mw + cx0]);
	vec4 c10 = unpack_rgba8(mask_px[cy0 * mw + cx1]);
	vec4 c01 = unpack_rgba8(mask_px[cy1 * mw + cx0]);
	vec4 c11 = unpack_rgba8(mask_px[cy1 * mw + cx1]);
	return mix(mix(c00, c10, tx), mix(c01, c11, tx), ty);
}

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
	int bbox_l = int(p[12].x);
	int bbox_t = int(p[12].y);
	int bbox_r = int(p[12].z);
	int bbox_b = int(p[12].w);
	int px = bbox_l + int(gl_GlobalInvocationID.x);
	int py = bbox_t + int(gl_GlobalInvocationID.y);
	if (px >= bbox_r || py >= bbox_b || px >= fb_w || py >= fb_h) return;

	int sc_l = int(p[1].x);
	int sc_t = int(p[1].y);
	int sc_r = int(p[1].z);
	int sc_b = int(p[1].w);
	if (px < sc_l || px >= sc_r || py < sc_t || py >= sc_b) return;

	uint flags = uint(p[10].w + 0.5);
	bool pixel_aligned = (flags & 1u) != 0u;
	bool has_color_fx = (flags & 2u) != 0u;
	bool unrotated = (flags & 4u) != 0u;

	int mask_mode = int(p[7].x);
	bool alpha_test = (p[7].y > 0.5);
	bool has_mask = (p[7].z > 0.5);
	bool alpha_blend = (p[7].w > 0.5);
	int blend_code = int(p[8].x);
	float alpha_mul = p[4].x;
	int didx = py * fb_w + px;

	vec4 sc;
	if (pixel_aligned) {
		int tex_w = int(p[0].z);
		int tex_h = int(p[0].w);
		int origin_x = int(round(p[11].x + p[2].x));
		int origin_y = int(round(p[11].y + p[2].y));
		int tx_i = clamp(int(round(p[3].x * float(tex_w))) + (px - origin_x), 0, tex_w - 1);
		int ty_i = clamp(int(round(p[3].y * float(tex_h))) + (py - origin_y), 0, tex_h - 1);
		uint raw_px = tex_px[ty_i * tex_w + tx_i];
		uint raw_a = raw_px >> 24u;
		if (raw_a == 0u && alpha_blend && mask_mode != 1) {
			return;
		}
		if (!has_color_fx && !has_mask && mask_mode != 1 && alpha_blend && blend_code == 0 && raw_a == 255u && alpha_mul >= 1.0) {
			target_px[didx] = raw_px;
			return;
		}
		sc = unpack_rgba8(raw_px);
	} else {
		float rect_l = p[2].x;
		float rect_t = p[2].y;
		float rect_w = p[2].z;
		float rect_h = p[2].w;
		float fx_center = float(px) + 0.5;
		float fy_center = float(py) + 0.5;
		vec2 rel = vec2(fx_center - p[11].x, fy_center - p[11].y);
		vec2 unrot;
		if (unrotated) {
			unrot = rel;
		} else {
			float cos_r = p[11].z;
			float sin_r = p[11].w;
			unrot = vec2(rel.x * cos_r + rel.y * sin_r, -rel.x * sin_r + rel.y * cos_r);
		}
		if (unrot.x < rect_l || unrot.x >= rect_l + rect_w || unrot.y < rect_t || unrot.y >= rect_t + rect_h) return;

		bool has_tex = (p[8].w > 0.5);
		if (has_tex) {
			float uv_u = p[3].x + ((unrot.x - rect_l) / rect_w) * (p[3].z - p[3].x);
			float uv_v = p[3].y + ((unrot.y - rect_t) / rect_h) * (p[3].w - p[3].y);
			sc = sample_tex(int(p[0].z), int(p[0].w), uv_u, uv_v);
		} else {
			sc = vec4(p[9].z, p[9].w, p[10].x, 1.0);
		}
	}

	vec3 c_xf = sc.rgb;
	float sa = sc.a * alpha_mul;
	if (alpha_blend && mask_mode != 1 && sa <= 0.0) {
		return;
	}

	if (has_color_fx) {
		float mono = p[4].y;
		float rev = p[4].z;
		float bright = p[4].w;
		float dark = p[5].x;
		float color_rate = p[5].y;
		vec3 tint = vec3(p[5].z, p[5].w, p[6].x);
		vec3 c_add = vec3(p[6].y, p[6].z, p[6].w);

		float mono_y = (mono > 0.0) ? dot(c_xf, vec3(0.2989, 0.5886, 0.1145)) : 0.0;
		if (rev > 0.0) {
			c_xf = mix(c_xf, vec3(1.0) - c_xf, rev);
		}
		if (mono > 0.0) {
			c_xf = mix(c_xf, vec3(mono_y), mono);
		}
		if (bright > 0.0) {
			c_xf += vec3(bright);
		}
		if (dark > 0.0) {
			c_xf -= vec3(dark);
		}
		if (color_rate > 0.0) {
			c_xf = mix(c_xf, tint, color_rate);
		}
		c_xf = clamp(c_xf + c_add, vec3(0.0), vec3(1.0));
	}

	float final_gray = (mask_mode == 1) ? dot(c_xf, vec3(0.2989, 0.5886, 0.1145)) : 0.0;
	if (has_mask) {
		int mw = max(1, int(p[8].y));
		int mh = max(1, int(p[8].z));
		float m_u = (float(px) + 0.5 - p[9].x + p[10].y) / float(mw);
		float m_v = (float(py) + 0.5 - p[9].y + p[10].z) / float(mh);
		vec4 mc = sample_mask(mw, mh, m_u, m_v);
		c_xf *= mc.rgb;
		sa *= mc.a;
	}
	if (mask_mode == 1) {
		sa = final_gray;
	}
	if (alpha_test && sa < (1.0 / 255.0)) {
		return;
	}

	if (!alpha_blend) {
		target_px[didx] = pack_rgba8(vec4(c_xf, sa));
		return;
	}
	if (sa <= 0.0) {
		return;
	}
	if (blend_code == 0 && sa >= 1.0) {
		target_px[didx] = pack_rgba8(vec4(c_xf, 1.0));
		return;
	}

	vec4 dc = unpack_rgba8(target_px[didx]);
	vec3 out_rgb;
	if (blend_code == 1) { // Add
		out_rgb = min(vec3(1.0), dc.rgb + c_xf * sa);
	} else if (blend_code == 2) { // Sub
		out_rgb = max(vec3(0.0), dc.rgb - c_xf * sa);
	} else if (blend_code == 3) { // Mul
		out_rgb = dc.rgb * (1.0 - sa) + (dc.rgb * c_xf) * sa;
	} else if (blend_code == 4) { // Screen
		vec3 scr = vec3(1.0) - (vec3(1.0) - dc.rgb) * (vec3(1.0) - c_xf);
		out_rgb = dc.rgb * (1.0 - sa) + scr * sa;
	} else if (blend_code == 5) { // Overlay
		vec3 ov = vec3(
			(dc.r < 0.5) ? (2.0 * dc.r * c_xf.r) : (1.0 - 2.0 * (1.0 - dc.r) * (1.0 - c_xf.r)),
			(dc.g < 0.5) ? (2.0 * dc.g * c_xf.g) : (1.0 - 2.0 * (1.0 - dc.g) * (1.0 - c_xf.g)),
			(dc.b < 0.5) ? (2.0 * dc.b * c_xf.b) : (1.0 - 2.0 * (1.0 - dc.b) * (1.0 - c_xf.b))
		);
		out_rgb = dc.rgb * (1.0 - sa) + ov * sa;
	} else { // Normal
		out_rgb = dc.rgb * (1.0 - sa) + c_xf * sa;
	}
	float out_a = clamp(sa + dc.a * (1.0 - sa), 0.0, 1.0);
	target_px[didx] = pack_rgba8(vec4(out_rgb, out_a));
}
"""

const _GLSL_WIPE_COMPOSITE := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) buffer TargetBuf { uint target_px[]; };
layout(set = 0, binding = 1, std430) readonly buffer UnderBuf { uint under_px[]; };
layout(set = 0, binding = 2, std430) readonly buffer CurrBuf { uint curr_px[]; };
layout(set = 0, binding = 3, std430) readonly buffer NextBuf { uint next_px[]; };
layout(set = 0, binding = 4, std430) readonly buffer MaskBuf { uint mask_px[]; };
layout(set = 0, binding = 5, std430) readonly buffer ParamsBuf { vec4 p[3]; };

""" + _GLSL_COMMON + """

vec4 sample_mask(int mw, int mh, float u, float v) {
	float fx = clamp(u, 0.0, 1.0) * float(mw) - 0.5;
	float fy = clamp(v, 0.0, 1.0) * float(mh) - 0.5;
	int x0 = int(floor(fx));
	int y0 = int(floor(fy));
	float tx = fx - float(x0);
	float ty = fy - float(y0);
	int cx0 = clamp(x0, 0, mw - 1);
	int cy0 = clamp(y0, 0, mh - 1);
	int cx1 = clamp(x0 + 1, 0, mw - 1);
	int cy1 = clamp(y0 + 1, 0, mh - 1);
	vec4 c00 = unpack_rgba8(mask_px[cy0 * mw + cx0]);
	vec4 c10 = unpack_rgba8(mask_px[cy0 * mw + cx1]);
	vec4 c01 = unpack_rgba8(mask_px[cy1 * mw + cx0]);
	vec4 c11 = unpack_rgba8(mask_px[cy1 * mw + cx1]);
	return mix(mix(c00, c10, tx), mix(c01, c11, tx), ty);
}

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
	if (px >= fb_w || py >= fb_h) return;

	int wipe_type = int(p[0].z);
	float progress = clamp(p[0].w, 0.0, 1.0);
	bool has_mask = (p[1].x > 0.5);
	int mw = int(p[1].y);
	int mh = int(p[1].z);
	int opt0 = int(p[1].w);

	int idx = py * fb_w + px;
	if (wipe_type == 300) {
		float norm_x = float(px) / float(max(1, fb_w));
		target_px[idx] = (norm_x < progress) ? next_px[idx] : curr_px[idx];
		return;
	} else if (wipe_type == 301) {
		float norm_y = float(py) / float(max(1, fb_h));
		target_px[idx] = (norm_y < progress) ? next_px[idx] : curr_px[idx];
		return;
	} else if (wipe_type == 1) {
		target_px[idx] = curr_px[idx];
		return;
	} else if (wipe_type == 2) {
		target_px[idx] = next_px[idx];
		return;
	}

	vec4 curr_c = unpack_rgba8(curr_px[idx]);
	vec4 next_c = unpack_rgba8(next_px[idx]);
	vec4 out_c;
	if (wipe_type == 0) {
		out_c = mix(next_c, curr_c, progress);
	} else if (has_mask && (wipe_type == 900 || (wipe_type >= 5 && wipe_type < 200))) {
		vec4 under_c = unpack_rgba8(under_px[idx]);
		float uv_x = (float(px) + 0.5) / float(fb_w);
		float uv_y = (float(py) + 0.5) / float(fb_h);
		vec4 mc = sample_mask(mw, mh, uv_x, uv_y);
		float mask_luma = dot(mc.rgb, vec3(0.299, 0.587, 0.114)) * mc.a;
		float fade = mask_fade_val(opt0);
		float reveal = mask_reveal_val(progress, 1.0 - mask_luma, fade);
		vec4 affected = mix(next_c, curr_c, reveal);
		out_c = alpha_over_rgba(under_c, affected);
	} else {
		vec4 under_c = unpack_rgba8(under_px[idx]);
		vec4 fb_mix = mix(curr_c, next_c, progress);
		out_c = alpha_over_rgba(under_c, fb_mix);
	}
	target_px[idx] = pack_rgba8(out_c);
}
"""

const _GLSL_MESH_3D := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) buffer TargetBuf { uint target_px[]; };
layout(set = 0, binding = 1, std430) readonly buffer TexBuf { uint tex_px[]; };
layout(set = 0, binding = 2, std430) readonly buffer VertsBuf { float vdata[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[10]; };

""" + _GLSL_COMMON + """

vec4 sample_tex(int tw, int th, float u, float v) {
	float fx = clamp(u, 0.0, 1.0) * float(tw) - 0.5;
	float fy = clamp(v, 0.0, 1.0) * float(th) - 0.5;
	int x0 = int(floor(fx));
	int y0 = int(floor(fy));
	float tx = fx - float(x0);
	float ty = fy - float(y0);
	int cx0 = clamp(x0, 0, tw - 1);
	int cy0 = clamp(y0, 0, th - 1);
	int cx1 = clamp(x0 + 1, 0, tw - 1);
	int cy1 = clamp(y0 + 1, 0, th - 1);
	vec4 c00 = unpack_rgba8(tex_px[cy0 * tw + cx0]);
	vec4 c10 = unpack_rgba8(tex_px[cy0 * tw + cx1]);
	vec4 c01 = unpack_rgba8(tex_px[cy1 * tw + cx0]);
	vec4 c11 = unpack_rgba8(tex_px[cy1 * tw + cx1]);
	return mix(mix(c00, c10, tx), mix(c01, c11, tx), ty);
}

vec4 project_world(vec3 world, vec3 cam_eye, vec3 cam_right, vec3 cam_up, vec3 cam_fwd, vec2 tan_hv) {
	vec3 rel = world - cam_eye;
	float cx = dot(rel, cam_right);
	float cy = dot(rel, cam_up);
	float cz = dot(rel, cam_fwd);
	float near_z = 1.0;
	float far_z = 10000.0;
	float x_clip = cx / max(tan_hv.x, 1e-3);
	float y_clip = cy / max(tan_hv.y, 1e-3);
	float z_clip = far_z / (far_z - near_z) * cz - near_z * far_z / (far_z - near_z);
	return vec4(x_clip, y_clip, z_clip, cz);
}

float edge_fn(vec2 a, vec2 b, vec2 c) {
	return (c.x - a.x) * (b.y - a.y) - (c.y - a.y) * (b.x - a.x);
}

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
	if (px >= fb_w || py >= fb_h) return;

	int tex_w = int(p[0].z);
	int tex_h = int(p[0].w);
	int tri_count = int(p[1].x);
	bool light_enabled = (p[1].y > 0.5);
	float alpha_mul = p[1].z;

	vec3 cam_eye = p[2].xyz;
	vec3 cam_right = p[3].xyz;
	vec3 cam_up = p[4].xyz;
	vec3 cam_fwd = p[5].xyz;
	vec2 tan_hv = p[6].xy;
	vec3 light_dir = p[7].xyz;
	vec3 light_diff = p[8].xyz;
	vec3 light_amb = p[9].xyz;

	vec2 sample_pt = vec2(float(px) + 0.5, float(py) + 0.5);
	float best_z = 1.0e9;
	bool hit = false;
	vec4 best_color = vec4(0.0);

	for (int t = 0; t < tri_count; t++) {
		int b0 = (t * 3 + 0) * 8;
		int b1 = (t * 3 + 1) * 8;
		int b2 = (t * 3 + 2) * 8;

		vec3 pos0 = vec3(vdata[b0 + 0], vdata[b0 + 1], vdata[b0 + 2]);
		vec3 pos1 = vec3(vdata[b1 + 0], vdata[b1 + 1], vdata[b1 + 2]);
		vec3 pos2 = vec3(vdata[b2 + 0], vdata[b2 + 1], vdata[b2 + 2]);

		vec4 c0 = project_world(pos0, cam_eye, cam_right, cam_up, cam_fwd, tan_hv);
		vec4 c1 = project_world(pos1, cam_eye, cam_right, cam_up, cam_fwd, tan_hv);
		vec4 c2 = project_world(pos2, cam_eye, cam_right, cam_up, cam_fwd, tan_hv);
		if (c0.w <= 1e-4 || c1.w <= 1e-4 || c2.w <= 1e-4) continue;

		float inv_w0 = 1.0 / c0.w;
		float inv_w1 = 1.0 / c1.w;
		float inv_w2 = 1.0 / c2.w;

		vec2 s0 = vec2((c0.x * inv_w0 * 0.5 + 0.5) * float(fb_w), (0.5 - c0.y * inv_w0 * 0.5) * float(fb_h));
		vec2 s1 = vec2((c1.x * inv_w1 * 0.5 + 0.5) * float(fb_w), (0.5 - c1.y * inv_w1 * 0.5) * float(fb_h));
		vec2 s2 = vec2((c2.x * inv_w2 * 0.5 + 0.5) * float(fb_w), (0.5 - c2.y * inv_w2 * 0.5) * float(fb_h));

		float area = edge_fn(s0, s1, s2);
		if (abs(area) < 1e-6) continue;
		float w0 = edge_fn(s1, s2, sample_pt);
		float w1 = edge_fn(s2, s0, sample_pt);
		float w2 = edge_fn(s0, s1, sample_pt);

		bool inside = (area > 0.0) ? (w0 >= 0.0 && w1 >= 0.0 && w2 >= 0.0) : (w0 <= 0.0 && w1 <= 0.0 && w2 <= 0.0);
		if (!inside) continue;

		float l0 = w0 / area;
		float l1 = w1 / area;
		float l2 = w2 / area;

		float z_ndc = l0 * (c0.z * inv_w0) + l1 * (c1.z * inv_w1) + l2 * (c2.z * inv_w2);
		if (z_ndc < 0.0 || z_ndc > 1.0 || z_ndc >= best_z) continue;

		float interp_inv_w = l0 * inv_w0 + l1 * inv_w1 + l2 * inv_w2;
		vec2 uv0 = vec2(vdata[b0 + 3], vdata[b0 + 4]);
		vec2 uv1 = vec2(vdata[b1 + 3], vdata[b1 + 4]);
		vec2 uv2 = vec2(vdata[b2 + 3], vdata[b2 + 4]);
		vec2 uv = (l0 * uv0 * inv_w0 + l1 * uv1 * inv_w1 + l2 * uv2 * inv_w2) / interp_inv_w;

		vec4 tex_c = sample_tex(tex_w, tex_h, uv.x, uv.y);
		vec3 rgb = tex_c.rgb;
		if (light_enabled) {
			vec3 n0 = vec3(vdata[b0 + 5], vdata[b0 + 6], vdata[b0 + 7]);
			vec3 n1 = vec3(vdata[b1 + 5], vdata[b1 + 6], vdata[b1 + 7]);
			vec3 n2 = vec3(vdata[b2 + 5], vdata[b2 + 6], vdata[b2 + 7]);
			vec3 N = normalize((l0 * n0 * inv_w0 + l1 * n1 * inv_w1 + l2 * n2 * inv_w2) / interp_inv_w);
			vec3 L = normalize(-light_dir);
			float ndotl = max(dot(N, L), 0.0);
			rgb = clamp(rgb * (light_amb + light_diff * ndotl), 0.0, 1.0);
		}
		best_z = z_ndc;
		best_color = vec4(rgb, clamp(tex_c.a * alpha_mul, 0.0, 1.0));
		hit = true;
	}

	if (hit) {
		target_px[py * fb_w + px] = pack_rgba8(best_color);
	}
}
"""

const _GLSL_EMOTE_SPRITE := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) buffer TargetBuf { uint target_px[]; };
layout(set = 0, binding = 1, std430) readonly buffer TexBuf { uint tex_px[]; };
layout(set = 0, binding = 2, std430) readonly buffer VertsBuf { float vdata[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[2]; };
layout(set = 0, binding = 4, std430) buffer StencilBuf { uint stencil_px[]; };

""" + _GLSL_COMMON + """

vec4 sample_tex(int tw, int th, float u, float v) {
	float fx = clamp(u, 0.0, 1.0) * float(tw) - 0.5;
	float fy = clamp(v, 0.0, 1.0) * float(th) - 0.5;
	int x0 = int(floor(fx));
	int y0 = int(floor(fy));
	float tx = fx - float(x0);
	float ty = fy - float(y0);
	int cx0 = clamp(x0, 0, tw - 1);
	int cy0 = clamp(y0, 0, th - 1);
	int cx1 = clamp(x0 + 1, 0, tw - 1);
	int cy1 = clamp(y0 + 1, 0, th - 1);
	vec4 c00 = unpack_rgba8(tex_px[cy0 * tw + cx0]);
	vec4 c10 = unpack_rgba8(tex_px[cy0 * tw + cx1]);
	vec4 c01 = unpack_rgba8(tex_px[cy1 * tw + cx0]);
	vec4 c11 = unpack_rgba8(tex_px[cy1 * tw + cx1]);
	return mix(mix(c00, c10, tx), mix(c01, c11, tx), ty);
}

float edge_fn(vec2 a, vec2 b, vec2 c) {
	return (c.x - a.x) * (b.y - a.y) - (c.y - a.y) * (b.x - a.x);
}

bool is_top_left_edge(vec2 a, vec2 b) {
	return (b.y > a.y) || (b.y == a.y && b.x < a.x);
}

vec4 native_texture_stage(vec4 input_c, uint blend_mode) {
	vec3 rgb = input_c.rgb;
	float alpha = input_c.a;
	if ((blend_mode & 0xF0u) == 0x10u) {
		rgb = clamp(rgb * 2.0, vec3(0.0), vec3(1.0));
	}
	uint low = blend_mode & 0xFF0Fu;
	if (low == 3u || low == 4u) {
		rgb = rgb * alpha;
	} else if (low == 5u) {
		rgb = vec3(1.0) - rgb;
	}
	return vec4(rgb, alpha);
}

vec4 native_blend_apply(vec4 dst_c, vec4 c, uint blend_mode) {
	uint low = blend_mode & 0xFF0Fu;
	uint mode = (low <= 5u) ? low : 0u;
	vec3 out_rgb;
	float out_a;
	if (mode == 1u) {
		out_rgb = dst_c.rgb + c.rgb * c.a;
		out_a = dst_c.a;
	} else if (mode == 2u || mode == 5u) {
		out_rgb = dst_c.rgb - c.rgb * c.a;
		out_a = dst_c.a;
	} else if (mode == 3u) {
		out_rgb = c.rgb * dst_c.rgb + dst_c.rgb * (1.0 - c.a);
		out_a = dst_c.a;
	} else if (mode == 4u) {
		out_rgb = c.rgb * (1.0 - dst_c.rgb) + dst_c.rgb;
		out_a = dst_c.a;
	} else {
		out_rgb = c.rgb * c.a + dst_c.rgb * (1.0 - c.a);
		out_a = c.a + dst_c.a * (1.0 - c.a);
	}
	return vec4(clamp(out_rgb, 0.0, 1.0), clamp(out_a, 0.0, 1.0));
}

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
	if (px >= fb_w || py >= fb_h) return;

	int tex_w = int(p[0].z);
	int tex_h = int(p[0].w);
	int tri_count = int(p[1].x);
	uint default_bm = uint(p[1].y + 0.5);
	int stencil_mode = int(p[1].z + 0.5); // 0=color, 1=mask_inc, 2=mask_dec, 3=stenciled_color
	uint stencil_ref = uint(p[1].w + 0.5);

	vec2 sample_pt = vec2(float(px) + 0.5, float(py) + 0.5);
	int didx = py * fb_w + px;
	vec4 dst_c = unpack_rgba8(target_px[didx]);
	uint st_val = (stencil_mode != 0) ? stencil_px[didx] : 0u;

	if (stencil_mode == 3 && st_val != stencil_ref) {
		return;
	}

	for (int t = 0; t < tri_count; t++) {
		int b0 = (t * 3 + 0) * 18;
		int b1 = (t * 3 + 1) * 18;
		int b2 = (t * 3 + 2) * 18;

		// Snap screen-space vertices to the 8-bit Vulkan/D3D11 subpixel grid (1/256 px)
		// to match hardware rasterization and prevent float-rounding cracks on shared diagonals/edges.
		vec2 s0 = round(vec2((vdata[b0 + 0] * 0.5 + 0.5) * float(fb_w), (0.5 - vdata[b0 + 1] * 0.5) * float(fb_h)) * 256.0) / 256.0;
		vec2 s1 = round(vec2((vdata[b1 + 0] * 0.5 + 0.5) * float(fb_w), (0.5 - vdata[b1 + 1] * 0.5) * float(fb_h)) * 256.0) / 256.0;
		vec2 s2 = round(vec2((vdata[b2 + 0] * 0.5 + 0.5) * float(fb_w), (0.5 - vdata[b2 + 1] * 0.5) * float(fb_h)) * 256.0) / 256.0;

		float area = edge_fn(s0, s1, s2);
		if (abs(area) < 1e-6) continue;
		if (area < 0.0) {
			vec2 tmp_s = s1; s1 = s2; s2 = tmp_s;
			int tmp_b = b1; b1 = b2; b2 = tmp_b;
			area = -area;
		}
		float w0 = edge_fn(s1, s2, sample_pt);
		float w1 = edge_fn(s2, s0, sample_pt);
		float w2 = edge_fn(s0, s1, sample_pt);
		bool tl0 = is_top_left_edge(s1, s2);
		bool tl1 = is_top_left_edge(s2, s0);
		bool tl2 = is_top_left_edge(s0, s1);
		bool inside = (tl0 ? (w0 >= 0.0) : (w0 > 0.0))
			&& (tl1 ? (w1 >= 0.0) : (w1 > 0.0))
			&& (tl2 ? (w2 >= 0.0) : (w2 > 0.0));
		if (!inside) continue;

		float l0 = w0 / area;
		float l1 = w1 / area;
		float l2 = w2 / area;

		vec2 mod_pos = l0 * vec2(vdata[b0 + 2], vdata[b0 + 3]) + l1 * vec2(vdata[b1 + 2], vdata[b1 + 3]) + l2 * vec2(vdata[b2 + 2], vdata[b2 + 3]);
		vec4 clip_rect = vec4(vdata[b0 + 11], vdata[b0 + 12], vdata[b0 + 13], vdata[b0 + 14]);
		if (mod_pos.x < clip_rect.x - 1e-5 || mod_pos.y < clip_rect.y - 1e-5 || mod_pos.x > clip_rect.z + 1e-5 || mod_pos.y > clip_rect.w + 1e-5) continue;

		vec2 uv = l0 * vec2(vdata[b0 + 4], vdata[b0 + 5]) + l1 * vec2(vdata[b1 + 4], vdata[b1 + 5]) + l2 * vec2(vdata[b2 + 4], vdata[b2 + 5]);
		vec4 vcol = l0 * vec4(vdata[b0 + 6], vdata[b0 + 7], vdata[b0 + 8], vdata[b0 + 9])
			+ l1 * vec4(vdata[b1 + 6], vdata[b1 + 7], vdata[b1 + 8], vdata[b1 + 9])
			+ l2 * vec4(vdata[b2 + 6], vdata[b2 + 7], vdata[b2 + 8], vdata[b2 + 9]);

		uint bm = uint(vdata[b0 + 10] + 0.5);
		if (bm == 0u && default_bm != 0u) {
			bm = default_bm;
		}
		vec4 c = sample_tex(tex_w, tex_h, uv.x, uv.y) * vcol;
		if (vdata[b0 + 17] > 0.5) {
			c.a = clamp(c.a * vdata[b0 + 15] + vdata[b0 + 16], 0.0, 1.0);
		}
		c = native_texture_stage(c, bm);
		if (c.a <= 0.003) continue;

		if (stencil_mode == 1) {
			if (st_val == stencil_ref) {
				st_val = min(st_val + 1u, 255u);
			}
		} else if (stencil_mode == 2) {
			if (st_val == stencil_ref) {
				st_val = (st_val > 0u) ? (st_val - 1u) : 0u;
			}
		} else {
			dst_c = native_blend_apply(dst_c, c, bm);
		}
	}

	if (stencil_mode == 1 || stencil_mode == 2) {
		stencil_px[didx] = st_val;
	} else {
		target_px[didx] = pack_rgba8(dst_c);
	}
}
"""

var _rd: RenderingDevice = null
var _device_name: String = ""
var _init_error: String = ""

var _sprite_shader: RID = RID()
var _sprite_pipeline: RID = RID()
var _wipe_shader: RID = RID()
var _wipe_pipeline: RID = RID()
var _mesh3d_shader: RID = RID()
var _mesh3d_pipeline: RID = RID()
var _emote_shader: RID = RID()
var _emote_pipeline: RID = RID()

var _tex_rids: Dictionary = {} # key -> RID (storage buffer)
var _rt_pool: Dictionary = {} # rt_name -> {"rid": RID, "size": int}
var _sprite_params_pool: Array[RID] = [] # reusable per-sprite params buffers
var _sprite_params_sizes: Array[int] = []
var _sprite_uset_cache: Dictionary = {} # "t:tex:mask:slot" -> RID
var _batch_sprite_idx: int = 0
var _dummy_rid: RID = RID()
var _in_batch: bool = false
var _batch_has_work: bool = false
var _pending_free_rids: Array[RID] = []


func is_ready() -> bool:
	return _rd != null and _sprite_pipeline.is_valid()


func get_device_name() -> String:
	return _device_name


func get_init_error() -> String:
	return _init_error


func initialize() -> Dictionary:
	if is_ready():
		return {"ok": true, "device_name": _device_name}
	_rd = RenderingServer.create_local_rendering_device()
	if _rd == null:
		_init_error = "RenderingServer.create_local_rendering_device() returned null (Vulkan driver not active)"
		return {"ok": false, "error": _init_error}

	_device_name = _rd.get_device_name()
	var s1 := _compile_compute(_GLSL_SPRITE_2D, "sprite_2d")
	if not bool(s1.get("ok", false)):
		dispose()
		return s1
	_sprite_shader = s1["shader"]
	_sprite_pipeline = s1["pipeline"]

	var s2 := _compile_compute(_GLSL_WIPE_COMPOSITE, "wipe_composite")
	if not bool(s2.get("ok", false)):
		dispose()
		return s2
	_wipe_shader = s2["shader"]
	_wipe_pipeline = s2["pipeline"]

	var s3 := _compile_compute(_GLSL_MESH_3D, "mesh_3d")
	if not bool(s3.get("ok", false)):
		dispose()
		return s3
	_mesh3d_shader = s3["shader"]
	_mesh3d_pipeline = s3["pipeline"]

	var s4 := _compile_compute(_GLSL_EMOTE_SPRITE, "emote_sprite")
	if not bool(s4.get("ok", false)):
		dispose()
		return s4
	_emote_shader = s4["shader"]
	_emote_pipeline = s4["pipeline"]

	var dummy_bytes: PackedByteArray = PackedByteArray([0, 0, 0, 0])
	_dummy_rid = _rd.storage_buffer_create(4, dummy_bytes)
	return {"ok": true, "device_name": _device_name}


func _compile_compute(glsl_code: String, label: String) -> Dictionary:
	var src := RDShaderSource.new()
	src.source_compute = glsl_code
	var spirv: RDShaderSPIRV = _rd.shader_compile_spirv_from_source(src)
	if spirv == null or not spirv.compile_error_compute.is_empty():
		_init_error = "GLSL %s compile error: %s" % [label, spirv.compile_error_compute if spirv != null else "null spirv"]
		return {"ok": false, "error": _init_error}
	var shader_rid: RID = _rd.shader_create_from_spirv(spirv)
	if not shader_rid.is_valid():
		_init_error = "shader_create_from_spirv(%s) returned invalid RID" % label
		return {"ok": false, "error": _init_error}
	var pipe_rid: RID = _rd.compute_pipeline_create(shader_rid)
	if not pipe_rid.is_valid():
		_rd.free_rid(shader_rid)
		_init_error = "compute_pipeline_create(%s) returned invalid RID" % label
		return {"ok": false, "error": _init_error}
	return {"ok": true, "shader": shader_rid, "pipeline": pipe_rid}


func _clear_sprite_uset_cache() -> void:
	if _rd != null:
		for k in _sprite_uset_cache.keys():
			var urid: RID = _sprite_uset_cache[k]
			if urid.is_valid():
				if _in_batch:
					_pending_free_rids.append(urid)
				else:
					_rd.free_rid(urid)
	_sprite_uset_cache.clear()


func _evict_sprite_usets_for_rid(rid: RID) -> void:
	if _sprite_uset_cache.is_empty() or not rid.is_valid():
		return
	var needle: String = str(rid.get_id())
	var to_erase: Array[String] = []
	for k: String in _sprite_uset_cache.keys():
		var parts: PackedStringArray = k.split(":")
		if parts.size() >= 3 and (parts[0] == needle or parts[1] == needle or parts[2] == needle):
			to_erase.append(k)
	for k: String in to_erase:
		var urid: RID = _sprite_uset_cache[k]
		_sprite_uset_cache.erase(k)
		if _rd != null and urid.is_valid():
			if _in_batch:
				_pending_free_rids.append(urid)
			else:
				_rd.free_rid(urid)


func clear_textures() -> void:
	_clear_sprite_uset_cache()
	if _rd == null:
		_tex_rids.clear()
		return
	for k in _tex_rids.keys():
		var rid: RID = _tex_rids[k]
		if rid.is_valid():
			_rd.free_rid(rid)
	_tex_rids.clear()


func upload_texture(key: String, rgba8: PackedByteArray) -> void:
	if not is_ready():
		return
	if _tex_rids.has(key):
		var old_rid: RID = _tex_rids[key]
		_evict_sprite_usets_for_rid(old_rid)
		if old_rid.is_valid():
			_rd.free_rid(old_rid)
		_tex_rids.erase(key)
	var data: PackedByteArray = rgba8 if rgba8.size() >= 4 else PackedByteArray([0, 0, 0, 0])
	_tex_rids[key] = _rd.storage_buffer_create(data.size(), data)


func _ensure_tex_rid(key: String, textures: Dictionary) -> RID:
	if key.is_empty() or not textures.has(key):
		return _dummy_rid
	if not _tex_rids.has(key):
		var tex: Dictionary = textures[key]
		upload_texture(key, tex["rgba8"] as PackedByteArray)
	return _tex_rids[key]


static func _make_storage_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func begin_batch() -> void:
	_in_batch = true
	_batch_sprite_idx = 0


func flush_batch() -> void:
	_batch_sprite_idx = 0
	if _rd == null:
		_batch_has_work = false
		_pending_free_rids.clear()
		return
	if _batch_has_work:
		_rd.submit()
		_rd.sync()
		_batch_has_work = false
	if not _pending_free_rids.is_empty():
		for rid: RID in _pending_free_rids:
			if rid.is_valid():
				_rd.free_rid(rid)
		_pending_free_rids.clear()


func end_batch() -> void:
	flush_batch()
	_in_batch = false


func _finish_dispatch(temp_rids: Array[RID]) -> void:
	if _in_batch:
		_batch_has_work = true
		for rid: RID in temp_rids:
			_pending_free_rids.append(rid)
	else:
		_rd.submit()
		_rd.sync()
		for rid: RID in temp_rids:
			if rid.is_valid():
				_rd.free_rid(rid)


func acquire_rt_buffer_zero(rt_name: String, byte_size: int) -> RID:
	if _batch_has_work:
		flush_batch()
	if _rt_pool.has(rt_name):
		var entry: Dictionary = _rt_pool[rt_name]
		var existing: RID = entry["rid"]
		if existing.is_valid() and int(entry["size"]) == byte_size:
			_rd.buffer_clear(existing, 0, byte_size)
			return existing
		_evict_sprite_usets_for_rid(existing)
		if existing.is_valid():
			_rd.free_rid(existing)
	var zeroes := PackedByteArray()
	zeroes.resize(byte_size)
	var created: RID = _rd.storage_buffer_create(byte_size, zeroes)
	_rt_pool[rt_name] = {"rid": created, "size": byte_size}
	return created


func acquire_rt_buffer(rt_name: String, rgba8: PackedByteArray) -> RID:
	if _batch_has_work:
		flush_batch()
	var byte_size: int = rgba8.size()
	if _rt_pool.has(rt_name):
		var entry: Dictionary = _rt_pool[rt_name]
		var existing: RID = entry["rid"]
		if existing.is_valid() and int(entry["size"]) == byte_size:
			_rd.buffer_update(existing, 0, byte_size, rgba8)
			return existing
		_evict_sprite_usets_for_rid(existing)
		if existing.is_valid():
			_rd.free_rid(existing)
	var created: RID = _rd.storage_buffer_create(byte_size, rgba8)
	_rt_pool[rt_name] = {"rid": created, "size": byte_size}
	return created


func create_rt_buffer(rgba8: PackedByteArray) -> RID:
	return _rd.storage_buffer_create(rgba8.size(), rgba8)


func readback_rt_buffer(rt_rid: RID) -> PackedByteArray:
	if _batch_has_work:
		flush_batch()
	return _rd.buffer_get_data(rt_rid)


func free_rt_buffer(rt_rid: RID) -> void:
	if _batch_has_work:
		flush_batch()
	if _rd != null and rt_rid.is_valid():
		_rd.free_rid(rt_rid)


func dispatch_sprite_2d(
	target_rid: RID,
	fb_w: int,
	fb_h: int,
	tex_key: String,
	mask_key: String,
	textures: Dictionary,
	params_f32: PackedFloat32Array
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	var tex_rid: RID = _ensure_tex_rid(tex_key, textures)
	var mask_rid: RID = _ensure_tex_rid(mask_key, textures)
	var disp_w: int = fb_w
	var disp_h: int = fb_h
	if params_f32.size() >= 52:
		disp_w = maxi(0, int(params_f32[50]) - int(params_f32[48]))
		disp_h = maxi(0, int(params_f32[51]) - int(params_f32[49]))
	if disp_w <= 0 or disp_h <= 0:
		return {"ok": true}
	var p_bytes: PackedByteArray = params_f32.to_byte_array()
	var p_size: int = p_bytes.size()
	var slot: int = _batch_sprite_idx
	_batch_sprite_idx += 1
	var p_rid: RID
	if slot < _sprite_params_pool.size() and _sprite_params_pool[slot].is_valid() and _sprite_params_sizes[slot] == p_size:
		p_rid = _sprite_params_pool[slot]
		_rd.buffer_update(p_rid, 0, p_size, p_bytes)
	else:
		_clear_sprite_uset_cache()
		p_rid = _rd.storage_buffer_create(p_size, p_bytes)
		if slot < _sprite_params_pool.size():
			if _sprite_params_pool[slot].is_valid():
				if _in_batch:
					_pending_free_rids.append(_sprite_params_pool[slot])
				else:
					_rd.free_rid(_sprite_params_pool[slot])
			_sprite_params_pool[slot] = p_rid
			_sprite_params_sizes[slot] = p_size
		else:
			_sprite_params_pool.append(p_rid)
			_sprite_params_sizes.append(p_size)
	var ukey: String = "%d:%d:%d:%d" % [target_rid.get_id(), tex_rid.get_id(), mask_rid.get_id(), slot]
	var uset: RID
	if _sprite_uset_cache.has(ukey):
		uset = _sprite_uset_cache[ukey]
	else:
		var uniforms: Array[RDUniform] = [
			_make_storage_uniform(0, target_rid),
			_make_storage_uniform(1, tex_rid),
			_make_storage_uniform(2, mask_rid),
			_make_storage_uniform(3, p_rid),
		]
		uset = _rd.uniform_set_create(uniforms, _sprite_shader, 0)
		_sprite_uset_cache[ukey] = uset
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _sprite_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, (disp_w + 7) >> 3, (disp_h + 7) >> 3, 1)
	_rd.compute_list_end()
	_finish_dispatch([])
	return {"ok": true}


func dispatch_sprite_2d_batch(
	target_rid: RID,
	fb_w: int,
	fb_h: int,
	textures: Dictionary,
	sprites: Array
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	if sprites.is_empty():
		return {"ok": true}
	var prepared_usets: Array[RID] = []
	var prepared_gx: PackedInt32Array = PackedInt32Array()
	var prepared_gy: PackedInt32Array = PackedInt32Array()
	var prepared_bboxes: PackedInt32Array = PackedInt32Array()
	var target_id: int = target_rid.get_id()

	# Phase 1: Upload params & resolve uniform sets BEFORE compute_list_begin().
	for sp_var in sprites:
		var sp: Dictionary = sp_var
		var params_f32: PackedFloat32Array = sp["params"]
		var bl: int = 0
		var bt: int = 0
		var br: int = fb_w
		var bb: int = fb_h
		if params_f32.size() >= 52:
			bl = int(params_f32[48])
			bt = int(params_f32[49])
			br = int(params_f32[50])
			bb = int(params_f32[51])
		var disp_w: int = maxi(0, br - bl)
		var disp_h: int = maxi(0, bb - bt)
		if disp_w <= 0 or disp_h <= 0:
			continue
		var tex_rid: RID = _ensure_tex_rid(String(sp["tex_key"]), textures)
		var mask_rid: RID = _ensure_tex_rid(String(sp["mask_key"]), textures)
		var p_bytes: PackedByteArray = params_f32.to_byte_array()
		var p_size: int = p_bytes.size()
		var slot: int = _batch_sprite_idx
		_batch_sprite_idx += 1
		var p_rid: RID
		if slot < _sprite_params_pool.size() and _sprite_params_pool[slot].is_valid() and _sprite_params_sizes[slot] == p_size:
			p_rid = _sprite_params_pool[slot]
			_rd.buffer_update(p_rid, 0, p_size, p_bytes)
		else:
			p_rid = _rd.storage_buffer_create(p_size, p_bytes)
			if slot < _sprite_params_pool.size():
				var old_prid: RID = _sprite_params_pool[slot]
				if old_prid.is_valid():
					_clear_sprite_uset_cache()
					if _in_batch:
						_pending_free_rids.append(old_prid)
					else:
						_rd.free_rid(old_prid)
				_sprite_params_pool[slot] = p_rid
				_sprite_params_sizes[slot] = p_size
			else:
				_sprite_params_pool.append(p_rid)
				_sprite_params_sizes.append(p_size)
		var ukey: String = "%d:%d:%d:%d" % [target_id, tex_rid.get_id(), mask_rid.get_id(), slot]
		var uset: RID
		if _sprite_uset_cache.has(ukey):
			uset = _sprite_uset_cache[ukey]
		else:
			var uniforms: Array[RDUniform] = [
				_make_storage_uniform(0, target_rid),
				_make_storage_uniform(1, tex_rid),
				_make_storage_uniform(2, mask_rid),
				_make_storage_uniform(3, p_rid),
			]
			uset = _rd.uniform_set_create(uniforms, _sprite_shader, 0)
			_sprite_uset_cache[ukey] = uset
		prepared_usets.append(uset)
		prepared_gx.append((disp_w + 7) >> 3)
		prepared_gy.append((disp_h + 7) >> 3)
		prepared_bboxes.append(bl)
		prepared_bboxes.append(bt)
		prepared_bboxes.append(br)
		prepared_bboxes.append(bb)

	if prepared_usets.is_empty():
		return {"ok": true}

	# Phase 2: Record all sprites in ONE compute list, inserting barriers only on bbox overlap.
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _sprite_pipeline)
	var dirty_l: int = 0
	var dirty_t: int = 0
	var dirty_r: int = 0
	var dirty_b: int = 0
	var has_dirty: bool = false
	for i in range(prepared_usets.size()):
		var bi: int = i * 4
		var bl: int = prepared_bboxes[bi]
		var bt: int = prepared_bboxes[bi + 1]
		var br: int = prepared_bboxes[bi + 2]
		var bb: int = prepared_bboxes[bi + 3]
		if has_dirty and bl < dirty_r and br > dirty_l and bt < dirty_b and bb > dirty_t:
			_rd.compute_list_add_barrier(cl)
			dirty_l = bl
			dirty_t = bt
			dirty_r = br
			dirty_b = bb
		elif has_dirty:
			dirty_l = mini(dirty_l, bl)
			dirty_t = mini(dirty_t, bt)
			dirty_r = maxi(dirty_r, br)
			dirty_b = maxi(dirty_b, bb)
		else:
			dirty_l = bl
			dirty_t = bt
			dirty_r = br
			dirty_b = bb
			has_dirty = true
		_rd.compute_list_bind_uniform_set(cl, prepared_usets[i], 0)
		_rd.compute_list_dispatch(cl, prepared_gx[i], prepared_gy[i], 1)
	_rd.compute_list_end()
	_finish_dispatch([])
	return {"ok": true}


func dispatch_wipe_composite(
	target_rid: RID,
	under_rid: RID,
	curr_rid: RID,
	next_rid: RID,
	fb_w: int,
	fb_h: int,
	mask_key: String,
	textures: Dictionary,
	params_f32: PackedFloat32Array
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	var mask_rid: RID = _ensure_tex_rid(mask_key, textures)
	var p_bytes: PackedByteArray = params_f32.to_byte_array()
	var p_rid: RID = _rd.storage_buffer_create(p_bytes.size(), p_bytes)
	var uniforms: Array[RDUniform] = [
		_make_storage_uniform(0, target_rid),
		_make_storage_uniform(1, under_rid),
		_make_storage_uniform(2, curr_rid),
		_make_storage_uniform(3, next_rid),
		_make_storage_uniform(4, mask_rid),
		_make_storage_uniform(5, p_rid),
	]
	var uset: RID = _rd.uniform_set_create(uniforms, _wipe_shader, 0)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _wipe_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, int(ceil(float(fb_w) / 8.0)), int(ceil(float(fb_h) / 8.0)), 1)
	_rd.compute_list_end()
	_finish_dispatch([uset, p_rid])
	return {"ok": true}


func dispatch_mesh_3d(
	target_rid: RID,
	fb_w: int,
	fb_h: int,
	tex_key: String,
	textures: Dictionary,
	verts_f32: PackedFloat32Array,
	params_f32: PackedFloat32Array
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	var tex_rid: RID = _ensure_tex_rid(tex_key, textures)
	var v_bytes: PackedByteArray = verts_f32.to_byte_array()
	if v_bytes.is_empty():
		return {"ok": true}
	var v_rid: RID = _rd.storage_buffer_create(v_bytes.size(), v_bytes)
	var p_bytes: PackedByteArray = params_f32.to_byte_array()
	var p_rid: RID = _rd.storage_buffer_create(p_bytes.size(), p_bytes)
	var uniforms: Array[RDUniform] = [
		_make_storage_uniform(0, target_rid),
		_make_storage_uniform(1, tex_rid),
		_make_storage_uniform(2, v_rid),
		_make_storage_uniform(3, p_rid),
	]
	var uset: RID = _rd.uniform_set_create(uniforms, _mesh3d_shader, 0)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _mesh3d_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, int(ceil(float(fb_w) / 8.0)), int(ceil(float(fb_h) / 8.0)), 1)
	_rd.compute_list_end()
	_finish_dispatch([uset, v_rid, p_rid])
	return {"ok": true}


func invalidate_texture(tex_key: String) -> void:
	if _rd == null or tex_key.is_empty():
		return
	if _tex_rids.has(tex_key):
		var old_rid: RID = _tex_rids[tex_key]
		if old_rid.is_valid():
			_rd.free_rid(old_rid)
		_tex_rids.erase(tex_key)


func create_stencil_buffer(fb_w: int, fb_h: int, initial_ref: int) -> RID:
	var count: int = maxi(1, fb_w * fb_h)
	var arr := PackedInt32Array()
	arr.resize(count)
	arr.fill(initial_ref)
	var bytes: PackedByteArray = arr.to_byte_array()
	return _rd.storage_buffer_create(bytes.size(), bytes)


func dispatch_emote_sprite(
	target_rid: RID,
	fb_w: int,
	fb_h: int,
	tex_key: String,
	textures: Dictionary,
	verts_f32: PackedFloat32Array,
	params_f32: PackedFloat32Array,
	stencil_rid: RID = RID()
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	var tex_rid: RID = _ensure_tex_rid(tex_key, textures)
	var st_rid: RID = stencil_rid if stencil_rid.is_valid() else _dummy_rid
	var v_bytes: PackedByteArray = verts_f32.to_byte_array()
	if v_bytes.is_empty():
		return {"ok": true}
	var v_rid: RID = _rd.storage_buffer_create(v_bytes.size(), v_bytes)
	var p_bytes: PackedByteArray = params_f32.to_byte_array()
	var p_rid: RID = _rd.storage_buffer_create(p_bytes.size(), p_bytes)
	var uniforms: Array[RDUniform] = [
		_make_storage_uniform(0, target_rid),
		_make_storage_uniform(1, tex_rid),
		_make_storage_uniform(2, v_rid),
		_make_storage_uniform(3, p_rid),
		_make_storage_uniform(4, st_rid),
	]
	var uset: RID = _rd.uniform_set_create(uniforms, _emote_shader, 0)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _emote_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, int(ceil(float(fb_w) / 8.0)), int(ceil(float(fb_h) / 8.0)), 1)
	_rd.compute_list_end()
	_finish_dispatch([uset, v_rid, p_rid])
	return {"ok": true}


func dispose() -> void:
	if _rd == null:
		return
	end_batch()
	_clear_sprite_uset_cache()
	for prid: RID in _sprite_params_pool:
		if prid.is_valid():
			_rd.free_rid(prid)
	_sprite_params_pool.clear()
	_sprite_params_sizes.clear()
	for k in _rt_pool.keys():
		var entry: Dictionary = _rt_pool[k]
		var rid: RID = entry["rid"]
		if rid.is_valid():
			_rd.free_rid(rid)
	_rt_pool.clear()
	for k in _tex_rids.keys():
		var rid: RID = _tex_rids[k]
		if rid.is_valid():
			_rd.free_rid(rid)
	_tex_rids.clear()
	for rid in [_dummy_rid, _sprite_pipeline, _sprite_shader, _wipe_pipeline, _wipe_shader, _mesh3d_pipeline, _mesh3d_shader, _emote_pipeline, _emote_shader]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_dummy_rid = RID()
	_sprite_pipeline = RID()
	_sprite_shader = RID()
	_wipe_pipeline = RID()
	_wipe_shader = RID()
	_mesh3d_pipeline = RID()
	_mesh3d_shader = RID()
	_emote_pipeline = RID()
	_emote_shader = RID()
	var rd_to_free := _rd
	_rd = null
	RenderingServer.call_on_render_thread(rd_to_free.free)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		# Normal owners dispose explicitly. A failed headless init must not
		# call another instance method while this script is being destroyed.
		var rd_to_free := _rd
		RenderingServer.call_on_render_thread(rd_to_free.free)
