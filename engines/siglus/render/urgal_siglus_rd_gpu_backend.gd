class_name UrgalSiglusRdGpuBackend
extends RefCounted

## Real Godot 4.7 Vulkan RenderingDevice GPU execution backend for SiglusEngine
## Draw Plans (2D sprites, Wipe composites, 3D mesh_3d, and E-mote passes).
##
## Architecture:
## - All render targets and source textures are native `RDTexture` (`RGBA8_UNORM`).
## - `sprite_2d` (Normal, Add, Sub, Opaque — 99%+ of VN draws) executes via a
##   real Vulkan Graphics Pipeline (`draw_list_begin`/`end`) with hardware
##   `sampler2D` bilinear filtering, hardware scissor, and TBDR on-chip blending
##   in a single render pass with zero inter-sprite barriers.
## - Rare `sprite_2d` blends (Mul, Screen, Overlay) and `wipe_composite`,
##   `mesh_3d`, and `emote_sprite` execute via GLSL 450 compute shaders directly
##   reading/writing the same `RDTexture` via `image2D` + `sampler2D`.
## - Supports both a local `RenderingDevice` (deterministic CPU readback for
##   headless/tests/capture) and the main `RenderingDevice` (zero-copy
##   `Texture2DRD` presentation with zero GPU->CPU readback).

const _GLSL_COMMON := """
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

const _GLSL_SPRITE_2D_VERT := """#version 450
layout(set = 0, binding = 2, std430) readonly buffer ParamsBuf { vec4 p[13]; };

layout(location = 0) out vec2 v_uv;

void main() {
	vec2 corners[6] = vec2[](
		vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(1.0, 1.0),
		vec2(0.0, 0.0), vec2(1.0, 1.0), vec2(0.0, 1.0)
	);
	vec2 c = corners[gl_VertexIndex];
	float lx = p[2].x + c.x * p[2].z;
	float ly = p[2].y + c.y * p[2].w;
	float anchor_x = p[11].x;
	float anchor_y = p[11].y;
	float cos_r = p[11].z;
	float sin_r = p[11].w;
	float sx = anchor_x + lx * cos_r - ly * sin_r;
	float sy = anchor_y + lx * sin_r + ly * cos_r;
	float ndc_x = (sx / p[0].x) * 2.0 - 1.0;
	float ndc_y = (sy / p[0].y) * 2.0 - 1.0;
	gl_Position = vec4(ndc_x, ndc_y, 0.0, 1.0);
	v_uv = vec2(mix(p[3].x, p[3].z, c.x), mix(p[3].y, p[3].w, c.y));
}
"""

const _GLSL_SPRITE_2D_FRAG := """#version 450
layout(set = 0, binding = 0) uniform sampler2D tex_sampler;
layout(set = 0, binding = 1) uniform sampler2D mask_sampler;
layout(set = 0, binding = 2, std430) readonly buffer ParamsBuf { vec4 p[13]; };

layout(location = 0) in vec2 v_uv;
layout(location = 0) out vec4 out_color;

void main() {
	bool has_tex = (p[8].w > 0.5);
	vec4 sc = has_tex ? texture(tex_sampler, v_uv) : vec4(p[9].z, p[9].w, p[10].x, 1.0);

	uint flags = uint(p[10].w + 0.5);
	bool has_color_fx = (flags & 2u) != 0u;
	int mask_mode = int(p[7].x);
	bool alpha_test = (p[7].y > 0.5);
	bool has_mask = (p[7].z > 0.5);
	bool alpha_blend = (p[7].w > 0.5);

	vec3 c_xf = sc.rgb;
	float sa = sc.a * p[4].x;
	if (alpha_blend && mask_mode != 1 && sa <= 0.0) {
		discard;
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
		float mw = max(1.0, p[8].y);
		float mh = max(1.0, p[8].z);
		float m_u = (gl_FragCoord.x - p[9].x + p[10].y) / mw;
		float m_v = (gl_FragCoord.y - p[9].y + p[10].z) / mh;
		vec4 mc = texture(mask_sampler, vec2(m_u, m_v));
		c_xf *= mc.rgb;
		sa *= mc.a;
	}
	if (mask_mode == 1) {
		sa = final_gray;
	}
	if (alpha_test && sa < (1.0 / 255.0)) {
		discard;
	}
	if (alpha_blend && sa <= 0.0) {
		discard;
	}
	out_color = vec4(clamp(c_xf, 0.0, 1.0), clamp(sa, 0.0, 1.0));
}
"""

const _GLSL_SPRITE_2D_COMPUTE := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba8) uniform image2D target_img;
layout(set = 0, binding = 1) uniform sampler2D tex_sampler;
layout(set = 0, binding = 2) uniform sampler2D mask_sampler;
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[13]; };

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

	float rect_l = p[2].x;
	float rect_t = p[2].y;
	float rect_w = p[2].z;
	float rect_h = p[2].w;
	float fx_center = float(px) + 0.5;
	float fy_center = float(py) + 0.5;
	vec2 rel = vec2(fx_center - p[11].x, fy_center - p[11].y);
	float cos_r = p[11].z;
	float sin_r = p[11].w;
	vec2 unrot = vec2(rel.x * cos_r + rel.y * sin_r, -rel.x * sin_r + rel.y * cos_r);
	if (unrot.x < rect_l || unrot.x >= rect_l + rect_w || unrot.y < rect_t || unrot.y >= rect_t + rect_h) return;

	bool has_tex = (p[8].w > 0.5);
	vec4 sc;
	if (has_tex) {
		float uv_u = p[3].x + ((unrot.x - rect_l) / rect_w) * (p[3].z - p[3].x);
		float uv_v = p[3].y + ((unrot.y - rect_t) / rect_h) * (p[3].w - p[3].y);
		sc = texture(tex_sampler, vec2(uv_u, uv_v));
	} else {
		sc = vec4(p[9].z, p[9].w, p[10].x, 1.0);
	}

	uint flags = uint(p[10].w + 0.5);
	bool has_color_fx = (flags & 2u) != 0u;
	int mask_mode = int(p[7].x);
	bool alpha_test = (p[7].y > 0.5);
	bool has_mask = (p[7].z > 0.5);
	bool alpha_blend = (p[7].w > 0.5);
	int blend_code = int(p[8].x);

	vec3 c_xf = sc.rgb;
	float sa = sc.a * p[4].x;
	if (alpha_blend && mask_mode != 1 && sa <= 0.0) return;

	if (has_color_fx) {
		float mono = p[4].y;
		float rev = p[4].z;
		float bright = p[4].w;
		float dark = p[5].x;
		float color_rate = p[5].y;
		vec3 tint = vec3(p[5].z, p[5].w, p[6].x);
		vec3 c_add = vec3(p[6].y, p[6].z, p[6].w);

		float mono_y = (mono > 0.0) ? dot(c_xf, vec3(0.2989, 0.5886, 0.1145)) : 0.0;
		if (rev > 0.0) c_xf = mix(c_xf, vec3(1.0) - c_xf, rev);
		if (mono > 0.0) c_xf = mix(c_xf, vec3(mono_y), mono);
		if (bright > 0.0) c_xf += vec3(bright);
		if (dark > 0.0) c_xf -= vec3(dark);
		if (color_rate > 0.0) c_xf = mix(c_xf, tint, color_rate);
		c_xf = clamp(c_xf + c_add, vec3(0.0), vec3(1.0));
	}

	float final_gray = (mask_mode == 1) ? dot(c_xf, vec3(0.2989, 0.5886, 0.1145)) : 0.0;
	if (has_mask) {
		float mw = max(1.0, p[8].y);
		float mh = max(1.0, p[8].z);
		float m_u = (fx_center - p[9].x + p[10].y) / mw;
		float m_v = (fy_center - p[9].y + p[10].z) / mh;
		vec4 mc = texture(mask_sampler, vec2(m_u, m_v));
		c_xf *= mc.rgb;
		sa *= mc.a;
	}
	if (mask_mode == 1) sa = final_gray;
	if (alpha_test && sa < (1.0 / 255.0)) return;

	ivec2 coord = ivec2(px, py);
	if (!alpha_blend) {
		imageStore(target_img, coord, vec4(clamp(c_xf, 0.0, 1.0), clamp(sa, 0.0, 1.0)));
		return;
	}
	if (sa <= 0.0) return;

	vec4 dc = imageLoad(target_img, coord);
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
	imageStore(target_img, coord, vec4(clamp(out_rgb, 0.0, 1.0), out_a));
}
"""

const _GLSL_WIPE_COMPOSITE := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba8) uniform writeonly image2D target_img;
layout(set = 0, binding = 1) uniform sampler2D under_sampler;
layout(set = 0, binding = 2) uniform sampler2D curr_sampler;
layout(set = 0, binding = 3) uniform sampler2D next_sampler;
layout(set = 0, binding = 4) uniform sampler2D mask_sampler;
layout(set = 0, binding = 5, std430) readonly buffer ParamsBuf { vec4 p[3]; };

""" + _GLSL_COMMON + """

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
	if (px >= fb_w || py >= fb_h) return;

	int wipe_type = int(p[0].z);
	float progress = clamp(p[0].w, 0.0, 1.0);
	bool has_mask = (p[1].x > 0.5);
	int opt0 = int(p[1].w);

	ivec2 coord = ivec2(px, py);
	if (wipe_type == 300) {
		float norm_x = float(px) / float(max(1, fb_w));
		vec4 out_c = (norm_x < progress) ? texelFetch(next_sampler, coord, 0) : texelFetch(curr_sampler, coord, 0);
		imageStore(target_img, coord, out_c);
		return;
	} else if (wipe_type == 301) {
		float norm_y = float(py) / float(max(1, fb_h));
		vec4 out_c = (norm_y < progress) ? texelFetch(next_sampler, coord, 0) : texelFetch(curr_sampler, coord, 0);
		imageStore(target_img, coord, out_c);
		return;
	} else if (wipe_type == 1) {
		imageStore(target_img, coord, texelFetch(curr_sampler, coord, 0));
		return;
	} else if (wipe_type == 2) {
		imageStore(target_img, coord, texelFetch(next_sampler, coord, 0));
		return;
	}

	vec4 curr_c = texelFetch(curr_sampler, coord, 0);
	vec4 next_c = texelFetch(next_sampler, coord, 0);
	vec4 out_c;
	if (wipe_type == 0) {
		out_c = mix(next_c, curr_c, progress);
	} else if (has_mask && (wipe_type == 900 || (wipe_type >= 5 && wipe_type < 200))) {
		vec4 under_c = texelFetch(under_sampler, coord, 0);
		vec2 uv = vec2((float(px) + 0.5) / float(fb_w), (float(py) + 0.5) / float(fb_h));
		vec4 mc = texture(mask_sampler, uv);
		float mask_luma = dot(mc.rgb, vec3(0.299, 0.587, 0.114)) * mc.a;
		float fade = mask_fade_val(opt0);
		float reveal = mask_reveal_val(progress, 1.0 - mask_luma, fade);
		vec4 affected = mix(next_c, curr_c, reveal);
		out_c = alpha_over_rgba(under_c, affected);
	} else {
		vec4 under_c = texelFetch(under_sampler, coord, 0);
		vec4 fb_mix = mix(curr_c, next_c, progress);
		out_c = alpha_over_rgba(under_c, fb_mix);
	}
	imageStore(target_img, coord, clamp(out_c, 0.0, 1.0));
}
"""

const _GLSL_MESH_3D := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba8) uniform image2D target_img;
layout(set = 0, binding = 1) uniform sampler2D tex_sampler;
layout(set = 0, binding = 2, std430) readonly buffer VertsBuf { float vdata[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[10]; };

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

		vec4 tex_c = texture(tex_sampler, uv);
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
		imageStore(target_img, ivec2(px, py), best_color);
	}
}
"""

const _GLSL_EMOTE_SPRITE := """#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba8) uniform image2D target_img;
layout(set = 0, binding = 1) uniform sampler2D tex_sampler;
layout(set = 0, binding = 2, std430) readonly buffer VertsBuf { float vdata[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[2]; };
layout(set = 0, binding = 4, std430) buffer StencilBuf { uint stencil_px[]; };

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

	int tri_count = int(p[1].x);
	uint default_bm = uint(p[1].y + 0.5);
	int stencil_mode = int(p[1].z + 0.5);
	uint stencil_ref = uint(p[1].w + 0.5);

	vec2 sample_pt = vec2(float(px) + 0.5, float(py) + 0.5);
	ivec2 coord = ivec2(px, py);
	int didx = py * fb_w + px;
	uint st_val = (stencil_mode != 0) ? stencil_px[didx] : 0u;
	if (stencil_mode == 3 && st_val != stencil_ref) {
		return;
	}
	vec4 dst_c = (stencil_mode == 1 || stencil_mode == 2) ? vec4(0.0) : imageLoad(target_img, coord);

	for (int t = 0; t < tri_count; t++) {
		int b0 = (t * 3 + 0) * 18;
		int b1 = (t * 3 + 1) * 18;
		int b2 = (t * 3 + 2) * 18;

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
		vec4 c = texture(tex_sampler, uv) * vcol;
		if (vdata[b0 + 17] > 0.5) {
			c.a = clamp(c.a * vdata[b0 + 15] + vdata[b0 + 16], 0.0, 1.0);
		}
		c = native_texture_stage(c, bm);
		if (c.a <= 0.003) continue;

		if (stencil_mode == 1) {
			if (st_val == stencil_ref) st_val = min(st_val + 1u, 255u);
		} else if (stencil_mode == 2) {
			if (st_val == stencil_ref) st_val = (st_val > 0u) ? (st_val - 1u) : 0u;
		} else {
			dst_c = native_blend_apply(dst_c, c, bm);
		}
	}

	if (stencil_mode == 1 || stencil_mode == 2) {
		stencil_px[didx] = st_val;
	} else {
		imageStore(target_img, coord, dst_c);
	}
}
"""

var _rd: RenderingDevice = null
var _is_main_rd: bool = false
var _device_name: String = ""
var _init_error: String = ""

var _sprite_gfx_shader: RID = RID()
var _gfx_pipe_opaque: RID = RID()
var _gfx_pipe_normal: RID = RID()
var _gfx_pipe_add: RID = RID()
var _gfx_pipe_sub: RID = RID()
var _gfx_fb_format: int = -1

var _sprite_compute_shader: RID = RID()
var _sprite_compute_pipeline: RID = RID()
var _wipe_shader: RID = RID()
var _wipe_pipeline: RID = RID()
var _mesh3d_shader: RID = RID()
var _mesh3d_pipeline: RID = RID()
var _emote_shader: RID = RID()
var _emote_pipeline: RID = RID()

var _sampler_linear: RID = RID()
var _dummy_tex_rid: RID = RID()
var _dummy_buf_rid: RID = RID()

var _tex_rids: Dictionary = {} # key -> {"rid": RID, "w": int, "h": int}
var _rt_pool: Dictionary = {} # rt_name -> {"rid": RID, "fb": RID, "w": int, "h": int}
var _sprite_params_pool: Array[RID] = []
var _sprite_params_sizes: Array[int] = []
var _gfx_uset_cache: Dictionary = {} # "tex:mask:slot" -> RID
var _compute_uset_cache: Dictionary = {} # "t:tex:mask:slot" -> RID
var _batch_sprite_idx: int = 0
var _in_batch: bool = false
var _batch_has_work: bool = false
var _pending_free_rids: Array[RID] = []


func is_ready() -> bool:
	return _rd != null and _gfx_pipe_normal.is_valid() and _sprite_compute_pipeline.is_valid()


func is_main_rd() -> bool:
	return _is_main_rd


func get_device_name() -> String:
	return _device_name


func get_init_error() -> String:
	return _init_error


func initialize(prefer_main_rd: bool = false) -> Dictionary:
	if is_ready():
		return {"ok": true, "device_name": _device_name}
	if prefer_main_rd:
		var main_rd: RenderingDevice = RenderingServer.get_rendering_device()
		if main_rd != null:
			_rd = main_rd
			_is_main_rd = true
	if _rd == null:
		_rd = RenderingServer.create_local_rendering_device()
		_is_main_rd = false
	if _rd == null:
		_init_error = "RenderingServer.create_local_rendering_device() returned null (Vulkan driver not active)"
		return {"ok": false, "error": _init_error}

	_device_name = _rd.get_device_name()

	# Linear clamp-to-edge sampler for hardware bilinear TMU sampling.
	var ss := RDSamplerState.new()
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	ss.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	ss.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_linear = _rd.sampler_create(ss)

	# 1x1 dummy RGBA8 texture and 4-byte dummy SSBO.
	_dummy_tex_rid = _create_rgba8_texture(1, 1, PackedByteArray([0, 0, 0, 0]), false)
	_dummy_buf_rid = _rd.storage_buffer_create(4, PackedByteArray([0, 0, 0, 0]))

	# Compile graphics shader + 4 hardware blend pipelines for sprite_2d.
	var g_res := _compile_sprite_gfx_pipelines()
	if not bool(g_res.get("ok", false)):
		dispose()
		return g_res

	var s1 := _compile_compute(_GLSL_SPRITE_2D_COMPUTE, "sprite_2d_compute")
	if not bool(s1.get("ok", false)):
		dispose()
		return s1
	_sprite_compute_shader = s1["shader"]
	_sprite_compute_pipeline = s1["pipeline"]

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

	return {"ok": true, "device_name": _device_name}


func _compile_sprite_gfx_pipelines() -> Dictionary:
	var src := RDShaderSource.new()
	src.source_vertex = _GLSL_SPRITE_2D_VERT
	src.source_fragment = _GLSL_SPRITE_2D_FRAG
	var spirv: RDShaderSPIRV = _rd.shader_compile_spirv_from_source(src)
	if spirv == null or not spirv.compile_error_vertex.is_empty() or not spirv.compile_error_fragment.is_empty():
		_init_error = "GLSL sprite_2d gfx compile error: V=%s F=%s" % [
			spirv.compile_error_vertex if spirv != null else "null",
			spirv.compile_error_fragment if spirv != null else "null",
		]
		return {"ok": false, "error": _init_error}
	_sprite_gfx_shader = _rd.shader_create_from_spirv(spirv)
	if not _sprite_gfx_shader.is_valid():
		_init_error = "shader_create_from_spirv(sprite_2d_gfx) returned invalid RID"
		return {"ok": false, "error": _init_error}

	var att_fmt := RDAttachmentFormat.new()
	att_fmt.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	att_fmt.samples = RenderingDevice.TEXTURE_SAMPLES_1
	att_fmt.usage_flags = (
		RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	)
	_gfx_fb_format = _rd.framebuffer_format_create([att_fmt])

	_gfx_pipe_opaque = _create_gfx_pipe(false, 0)
	_gfx_pipe_normal = _create_gfx_pipe(true, 0)
	_gfx_pipe_add = _create_gfx_pipe(true, 1)
	_gfx_pipe_sub = _create_gfx_pipe(true, 2)
	if not _gfx_pipe_opaque.is_valid() or not _gfx_pipe_normal.is_valid() or not _gfx_pipe_add.is_valid() or not _gfx_pipe_sub.is_valid():
		_init_error = "render_pipeline_create(sprite_2d) returned invalid RID"
		return {"ok": false, "error": _init_error}
	return {"ok": true}


func _create_gfx_pipe(enable_blend: bool, blend_code: int) -> RID:
	var rast := RDPipelineRasterizationState.new()
	rast.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED
	var ms := RDPipelineMultisampleState.new()
	var ds := RDPipelineDepthStencilState.new()
	var cb := RDPipelineColorBlendState.new()
	var att := RDPipelineColorBlendStateAttachment.new()
	att.enable_blend = enable_blend
	if enable_blend:
		att.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_SRC_ALPHA
		att.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
		att.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
		att.alpha_blend_op = RenderingDevice.BLEND_OP_ADD
		if blend_code == 1: # Add
			att.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
			att.color_blend_op = RenderingDevice.BLEND_OP_ADD
		elif blend_code == 2: # Sub
			att.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
			att.color_blend_op = RenderingDevice.BLEND_OP_REVERSE_SUBTRACT
		else: # Normal
			att.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
			att.color_blend_op = RenderingDevice.BLEND_OP_ADD
	cb.attachments = [att]
	return _rd.render_pipeline_create(
		_sprite_gfx_shader,
		_gfx_fb_format,
		-1,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		rast,
		ms,
		ds,
		cb
	)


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


func _create_rgba8_texture(w: int, h: int, rgba8: PackedByteArray, is_rt: bool) -> RID:
	var tf := RDTextureFormat.new()
	tf.width = maxi(1, w)
	tf.height = maxi(1, h)
	tf.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	if is_rt:
		tf.usage_bits = (
			RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT
			| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
			| RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
		)
	else:
		tf.usage_bits = (
			RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
		)
	if rgba8.size() == tf.width * tf.height * 4:
		return _rd.texture_create(tf, RDTextureView.new(), [rgba8])
	return _rd.texture_create(tf, RDTextureView.new())


func _clear_uset_caches() -> void:
	if _rd != null:
		for cache: Dictionary in [_gfx_uset_cache, _compute_uset_cache]:
			for k in cache.keys():
				var urid: RID = cache[k]
				if urid.is_valid():
					if _in_batch:
						_pending_free_rids.append(urid)
					else:
						_rd.free_rid(urid)
	_gfx_uset_cache.clear()
	_compute_uset_cache.clear()


func _evict_usets_for_rid(rid: RID) -> void:
	if not rid.is_valid():
		return
	var needle: String = str(rid.get_id())
	for cache: Dictionary in [_gfx_uset_cache, _compute_uset_cache]:
		if cache.is_empty():
			continue
		var to_erase: Array[String] = []
		for k: String in cache.keys():
			var parts: PackedStringArray = k.split(":")
			for p: String in parts:
				if p == needle:
					to_erase.append(k)
					break
		for k: String in to_erase:
			var urid: RID = cache[k]
			cache.erase(k)
			if _rd != null and urid.is_valid():
				if _in_batch:
					_pending_free_rids.append(urid)
				else:
					_rd.free_rid(urid)


func clear_textures() -> void:
	_clear_uset_caches()
	if _rd == null:
		_tex_rids.clear()
		return
	for k in _tex_rids.keys():
		var entry: Dictionary = _tex_rids[k]
		var rid: RID = entry["rid"]
		if rid.is_valid():
			_rd.free_rid(rid)
	_tex_rids.clear()


func upload_texture(key: String, rgba8: PackedByteArray, w: int = 0, h: int = 0) -> void:
	if not is_ready():
		return
	var tw: int = w
	var th: int = h
	if tw <= 0 or th <= 0:
		tw = maxi(1, rgba8.size() / 4)
		th = 1
	if _tex_rids.has(key):
		var old_entry: Dictionary = _tex_rids[key]
		var old_rid: RID = old_entry["rid"]
		if old_rid.is_valid() and int(old_entry["w"]) == tw and int(old_entry["h"]) == th and rgba8.size() == tw * th * 4:
			_rd.texture_update(old_rid, 0, rgba8)
			return
		_evict_usets_for_rid(old_rid)
		if old_rid.is_valid():
			_rd.free_rid(old_rid)
		_tex_rids.erase(key)
	var rid: RID = _create_rgba8_texture(tw, th, rgba8, false)
	_tex_rids[key] = {"rid": rid, "w": tw, "h": th}


func _ensure_tex_rid(key: String, textures: Dictionary) -> RID:
	if key.is_empty() or not textures.has(key):
		return _dummy_tex_rid
	if not _tex_rids.has(key):
		var tex: Dictionary = textures[key]
		upload_texture(key, tex["rgba8"] as PackedByteArray, int(tex["width"]), int(tex["height"]))
	var entry: Dictionary = _tex_rids[key]
	return entry["rid"]


static func _make_storage_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


static func _make_image_uniform(binding: int, tex_rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex_rid)
	return u


func _make_sampler_uniform(binding: int, tex_rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(_sampler_linear)
	u.add_id(tex_rid)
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
		if not _is_main_rd:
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
		if not _is_main_rd:
			_rd.submit()
			_rd.sync()
		for rid: RID in temp_rids:
			if rid.is_valid():
				_rd.free_rid(rid)


func _ensure_rt_entry(rt_name: String, w: int, h: int) -> Dictionary:
	if _rt_pool.has(rt_name):
		var entry: Dictionary = _rt_pool[rt_name]
		var existing: RID = entry["rid"]
		if existing.is_valid() and int(entry["w"]) == w and int(entry["h"]) == h:
			return entry
		_evict_usets_for_rid(existing)
		var old_fb: RID = entry["fb"]
		if old_fb.is_valid():
			_rd.free_rid(old_fb)
		if existing.is_valid():
			_rd.free_rid(existing)
		_rt_pool.erase(rt_name)
	var tex_rid: RID = _create_rgba8_texture(w, h, PackedByteArray(), true)
	var fb_rid: RID = _rd.framebuffer_create([tex_rid])
	var created: Dictionary = {"rid": tex_rid, "fb": fb_rid, "w": w, "h": h}
	_rt_pool[rt_name] = created
	return created


func acquire_rt_clear(rt_name: String, w: int, h: int, clear_color: Color) -> RID:
	if _batch_has_work and not _is_main_rd:
		flush_batch()
	var entry: Dictionary = _ensure_rt_entry(rt_name, w, h)
	var tex_rid: RID = entry["rid"]
	_rd.texture_clear(tex_rid, clear_color, 0, 1, 0, 1)
	return tex_rid


func get_rt_fb(rt_name: String) -> RID:
	if _rt_pool.has(rt_name):
		return (_rt_pool[rt_name] as Dictionary)["fb"]
	return RID()


func readback_rt_texture(rt_rid: RID) -> PackedByteArray:
	if _batch_has_work:
		flush_batch()
	return _rd.texture_get_data(rt_rid, 0)


func free_rt_buffer(rt_rid: RID) -> void:
	if _batch_has_work and not _is_main_rd:
		flush_batch()
	if _rd != null and rt_rid.is_valid():
		_rd.free_rid(rt_rid)


func _alloc_params_slot(params_f32: PackedFloat32Array) -> Dictionary:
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
				_clear_uset_caches()
				if _in_batch:
					_pending_free_rids.append(old_prid)
				else:
					_rd.free_rid(old_prid)
			_sprite_params_pool[slot] = p_rid
			_sprite_params_sizes[slot] = p_size
		else:
			_sprite_params_pool.append(p_rid)
			_sprite_params_sizes.append(p_size)
	return {"slot": slot, "rid": p_rid}


func dispatch_sprite_2d_batch(
	rt_name: String,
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

	# Split into runs of graphics-eligible sprites (Opaque/Normal/Add/Sub) vs
	# compute-fallback sprites (Mul=3, Screen=4, Overlay=5).
	var gfx_run: Array = []
	for sp_var in sprites:
		var sp: Dictionary = sp_var
		var pf: PackedFloat32Array = sp["params"]
		var alpha_blend: bool = pf[31] > 0.5
		var blend_code: int = int(pf[32])
		var can_gfx: bool = (not alpha_blend) or (blend_code >= 0 and blend_code <= 2)
		if can_gfx:
			gfx_run.append(sp)
		else:
			if not gfx_run.is_empty():
				var gr: Dictionary = _dispatch_sprite_gfx_run(rt_name, fb_w, fb_h, textures, gfx_run)
				gfx_run.clear()
				if not bool(gr.get("ok", false)):
					return gr
			var cr: Dictionary = _dispatch_sprite_compute_one(target_rid, fb_w, fb_h, textures, sp)
			if not bool(cr.get("ok", false)):
				return cr
	if not gfx_run.is_empty():
		return _dispatch_sprite_gfx_run(rt_name, fb_w, fb_h, textures, gfx_run)
	return {"ok": true}


func _dispatch_sprite_gfx_run(
	rt_name: String,
	fb_w: int,
	fb_h: int,
	textures: Dictionary,
	sprites: Array
) -> Dictionary:
	var fb_rid: RID = get_rt_fb(rt_name)
	if not fb_rid.is_valid():
		return {"ok": false, "error": "Missing framebuffer for RT '%s'" % rt_name}

	var pipes: Array[RID] = []
	var usets: Array[RID] = []
	var scissors: Array[Rect2] = []
	var has_scissors: Array[bool] = []

	# Phase 1: upload params & resolve uniform sets BEFORE draw_list_begin().
	for sp_var in sprites:
		var sp: Dictionary = sp_var
		var pf: PackedFloat32Array = sp["params"]
		var tex_rid: RID = _ensure_tex_rid(String(sp["tex_key"]), textures)
		var mask_rid: RID = _ensure_tex_rid(String(sp["mask_key"]), textures)
		var ps: Dictionary = _alloc_params_slot(pf)
		var slot: int = int(ps["slot"])
		var p_rid: RID = ps["rid"]

		var ukey: String = "%d:%d:%d" % [tex_rid.get_id(), mask_rid.get_id(), slot]
		var uset: RID
		if _gfx_uset_cache.has(ukey):
			uset = _gfx_uset_cache[ukey]
		else:
			var uniforms: Array[RDUniform] = [
				_make_sampler_uniform(0, tex_rid),
				_make_sampler_uniform(1, mask_rid),
				_make_storage_uniform(2, p_rid),
			]
			uset = _rd.uniform_set_create(uniforms, _sprite_gfx_shader, 0)
			_gfx_uset_cache[ukey] = uset

		var alpha_blend: bool = pf[31] > 0.5
		var blend_code: int = int(pf[32])
		var pipe: RID = _gfx_pipe_opaque
		if alpha_blend:
			if blend_code == 1:
				pipe = _gfx_pipe_add
			elif blend_code == 2:
				pipe = _gfx_pipe_sub
			else:
				pipe = _gfx_pipe_normal

		var sc_l: float = pf[4]
		var sc_t: float = pf[5]
		var sc_r: float = pf[6]
		var sc_b: float = pf[7]
		var need_sc: bool = (sc_l > 0.0 or sc_t > 0.0 or sc_r < float(fb_w) or sc_b < float(fb_h))

		pipes.append(pipe)
		usets.append(uset)
		has_scissors.append(need_sc)
		scissors.append(Rect2(sc_l, sc_t, maxf(0.0, sc_r - sc_l), maxf(0.0, sc_b - sc_t)))

	if pipes.is_empty():
		return {"ok": true}

	# Phase 2: single Vulkan Render Pass for all sprites (zero barriers, TBDR tile blending).
	var dl: int = _rd.draw_list_begin(fb_rid, RenderingDevice.DRAW_DEFAULT_ALL)
	var cur_pipe: RID = RID()
	var sc_enabled: bool = false
	for i in range(pipes.size()):
		if pipes[i] != cur_pipe:
			cur_pipe = pipes[i]
			_rd.draw_list_bind_render_pipeline(dl, cur_pipe)
		if has_scissors[i]:
			_rd.draw_list_enable_scissor(dl, scissors[i])
			sc_enabled = true
		elif sc_enabled:
			_rd.draw_list_disable_scissor(dl)
			sc_enabled = false
		_rd.draw_list_bind_uniform_set(dl, usets[i], 0)
		_rd.draw_list_draw(dl, false, 1, 6)
	_rd.draw_list_end()
	_finish_dispatch([])
	return {"ok": true}


func _dispatch_sprite_compute_one(
	target_rid: RID,
	fb_w: int,
	fb_h: int,
	textures: Dictionary,
	sp: Dictionary
) -> Dictionary:
	var pf: PackedFloat32Array = sp["params"]
	var disp_w: int = maxi(0, int(pf[50]) - int(pf[48])) if pf.size() >= 52 else fb_w
	var disp_h: int = maxi(0, int(pf[51]) - int(pf[49])) if pf.size() >= 52 else fb_h
	if disp_w <= 0 or disp_h <= 0:
		return {"ok": true}
	var tex_rid: RID = _ensure_tex_rid(String(sp["tex_key"]), textures)
	var mask_rid: RID = _ensure_tex_rid(String(sp["mask_key"]), textures)
	var ps: Dictionary = _alloc_params_slot(pf)
	var slot: int = int(ps["slot"])
	var p_rid: RID = ps["rid"]

	var ukey: String = "%d:%d:%d:%d" % [target_rid.get_id(), tex_rid.get_id(), mask_rid.get_id(), slot]
	var uset: RID
	if _compute_uset_cache.has(ukey):
		uset = _compute_uset_cache[ukey]
	else:
		var uniforms: Array[RDUniform] = [
			_make_image_uniform(0, target_rid),
			_make_sampler_uniform(1, tex_rid),
			_make_sampler_uniform(2, mask_rid),
			_make_storage_uniform(3, p_rid),
		]
		uset = _rd.uniform_set_create(uniforms, _sprite_compute_shader, 0)
		_compute_uset_cache[ukey] = uset
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _sprite_compute_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, (disp_w + 7) >> 3, (disp_h + 7) >> 3, 1)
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
		_make_image_uniform(0, target_rid),
		_make_sampler_uniform(1, under_rid),
		_make_sampler_uniform(2, curr_rid),
		_make_sampler_uniform(3, next_rid),
		_make_sampler_uniform(4, mask_rid),
		_make_storage_uniform(5, p_rid),
	]
	var uset: RID = _rd.uniform_set_create(uniforms, _wipe_shader, 0)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _wipe_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, (fb_w + 7) >> 3, (fb_h + 7) >> 3, 1)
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
		_make_image_uniform(0, target_rid),
		_make_sampler_uniform(1, tex_rid),
		_make_storage_uniform(2, v_rid),
		_make_storage_uniform(3, p_rid),
	]
	var uset: RID = _rd.uniform_set_create(uniforms, _mesh3d_shader, 0)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _mesh3d_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, (fb_w + 7) >> 3, (fb_h + 7) >> 3, 1)
	_rd.compute_list_end()
	_finish_dispatch([uset, v_rid, p_rid])
	return {"ok": true}


func invalidate_texture(tex_key: String) -> void:
	if _rd == null or tex_key.is_empty():
		return
	if _tex_rids.has(tex_key):
		var entry: Dictionary = _tex_rids[tex_key]
		var old_rid: RID = entry["rid"]
		_evict_usets_for_rid(old_rid)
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
	var st_rid: RID = stencil_rid if stencil_rid.is_valid() else _dummy_buf_rid
	var v_bytes: PackedByteArray = verts_f32.to_byte_array()
	if v_bytes.is_empty():
		return {"ok": true}
	var v_rid: RID = _rd.storage_buffer_create(v_bytes.size(), v_bytes)
	var p_bytes: PackedByteArray = params_f32.to_byte_array()
	var p_rid: RID = _rd.storage_buffer_create(p_bytes.size(), p_bytes)
	var uniforms: Array[RDUniform] = [
		_make_image_uniform(0, target_rid),
		_make_sampler_uniform(1, tex_rid),
		_make_storage_uniform(2, v_rid),
		_make_storage_uniform(3, p_rid),
		_make_storage_uniform(4, st_rid),
	]
	var uset: RID = _rd.uniform_set_create(uniforms, _emote_shader, 0)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _emote_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, (fb_w + 7) >> 3, (fb_h + 7) >> 3, 1)
	_rd.compute_list_end()
	_finish_dispatch([uset, v_rid, p_rid])
	return {"ok": true}


func dispose() -> void:
	if _rd == null:
		return
	end_batch()
	_clear_uset_caches()
	for prid: RID in _sprite_params_pool:
		if prid.is_valid():
			_rd.free_rid(prid)
	_sprite_params_pool.clear()
	_sprite_params_sizes.clear()
	for k in _rt_pool.keys():
		var entry: Dictionary = _rt_pool[k]
		var fb_rid: RID = entry["fb"]
		var tex_rid: RID = entry["rid"]
		if fb_rid.is_valid():
			_rd.free_rid(fb_rid)
		if tex_rid.is_valid():
			_rd.free_rid(tex_rid)
	_rt_pool.clear()
	for k in _tex_rids.keys():
		var entry: Dictionary = _tex_rids[k]
		var rid: RID = entry["rid"]
		if rid.is_valid():
			_rd.free_rid(rid)
	_tex_rids.clear()
	for rid in [
		_sampler_linear, _dummy_tex_rid, _dummy_buf_rid,
		_gfx_pipe_opaque, _gfx_pipe_normal, _gfx_pipe_add, _gfx_pipe_sub, _sprite_gfx_shader,
		_sprite_compute_pipeline, _sprite_compute_shader,
		_wipe_pipeline, _wipe_shader,
		_mesh3d_pipeline, _mesh3d_shader,
		_emote_pipeline, _emote_shader,
	]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_sampler_linear = RID()
	_dummy_tex_rid = RID()
	_dummy_buf_rid = RID()
	_gfx_pipe_opaque = RID()
	_gfx_pipe_normal = RID()
	_gfx_pipe_add = RID()
	_gfx_pipe_sub = RID()
	_sprite_gfx_shader = RID()
	_sprite_compute_pipeline = RID()
	_sprite_compute_shader = RID()
	_wipe_pipeline = RID()
	_wipe_shader = RID()
	_mesh3d_pipeline = RID()
	_mesh3d_shader = RID()
	_emote_pipeline = RID()
	_emote_shader = RID()
	var rd_to_free := _rd
	var was_main := _is_main_rd
	_rd = null
	_is_main_rd = false
	if not was_main:
		RenderingServer.call_on_render_thread(rd_to_free.free)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null and not _is_main_rd:
		var rd_to_free := _rd
		_rd = null
		RenderingServer.call_on_render_thread(rd_to_free.free)
