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
#ifndef URGAL_SPRITE_EFFECT
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#endif

layout(set = 0, binding = 0, std430) buffer TargetBuf { uint target_px[]; };
layout(set = 0, binding = 1, std430) readonly buffer TexBuf { uint tex_px[]; };
layout(set = 0, binding = 2, std430) readonly buffer MaskBuf { uint mask_px[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[16]; };
layout(set = 0, binding = 4, std430) readonly buffer OverlayBackdropBuf { uint backdrop_px[]; };
#ifdef URGAL_SPRITE_EFFECT
layout(set = 0, binding = 5, std430) readonly buffer WipeSourceBuf { uint wipe_px[]; };
layout(set = 0, binding = 6) uniform sampler2D primary_mips;
layout(set = 0, binding = 7) uniform sampler2D secondary_mips;
#endif

""" + _GLSL_COMMON + """

vec4 sprite_texel(int index, bool secondary) {
#ifdef URGAL_SPRITE_EFFECT
	return unpack_rgba8(secondary ? wipe_px[index] : tex_px[index]);
#else
	return unpack_rgba8(tex_px[index]);
#endif
}

vec4 sample_tex(int tw, int th, float u, float v, bool secondary) {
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
	vec4 c00 = sprite_texel(cy0 * tw + cx0, secondary);
	vec4 c10 = sprite_texel(cy0 * tw + cx1, secondary);
	vec4 c01 = sprite_texel(cy1 * tw + cx0, secondary);
	vec4 c11 = sprite_texel(cy1 * tw + cx1, secondary);
	vec4 top = mix(c00, c10, tx);
	vec4 bot = mix(c01, c11, tx);
	return mix(top, bot, ty);
}

// The planner supplies effective parameters (including the single/dual
// p3 and auxiliary values). Both effect sources use the same sampling and
// UV functions; a pixel displaced outside the texture is transparent.
#ifdef URGAL_SPRITE_EFFECT
vec4 sample_effect(vec2 uv, bool secondary) {
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return vec4(0.0);
	if (!secondary && p[8].w <= 0.5) return vec4(p[9].z, p[9].w, p[10].x, 1.0);
	ivec2 size = secondary ? ivec2(p[13].yz) : ivec2(p[0].zw);
	bool mipped = secondary ? p[15].z > 0.5 : p[15].y > 0.5;
	if (!mipped) return sample_tex(size.x, size.y, uv.x, uv.y, secondary);
	// Real implicit derivatives are important when raster/mosaic displace
	// UVs: even at an enlarged base quad the effect can minify a texture.
	return secondary ? texture(secondary_mips, uv) : texture(primary_mips, uv);
}

vec2 mosaic_uv(vec2 uv, vec4 fx) {
	vec2 cut = vec2(max(fx.x, 1e-5), max(fx.x * max(fx.y, 1e-5), 1e-5));
	return floor(uv / cut) * cut;
}

vec2 raster_uv(vec2 uv, vec4 fx, bool vertical) {
	float fraction_num = max(fx.x, 1.0);
	float coord = (fract((vertical ? uv.x : uv.y) * fraction_num) - fraction_num * 0.1) / fraction_num;
	float rp = clamp(1.0 - fx.w, 1e-4, 1.0);
	float lv = max((1.0 - rp) * 100.0, 1e-4);
	float amp = 1.0 - ((log(lv) / log(10.0)) + 1.0) / 3.0;
	float shift = sin(3.14159265 * fx.w * fx.z + coord * 3.14159265 * fx.y) * amp;
	return uv + (vertical ? vec2(0.0, shift) : vec2(shift, 0.0));
}

vec4 explosion_sample(vec2 uv, vec4 fx, bool secondary) {
	vec2 size = secondary ? p[13].yz : p[0].zw;
	float texel = 1.0 / max(max(size.x, size.y), 1.0);
	vec2 dir = fx.xy - uv;
	float len = length(dir);
	if (len <= 1e-5 || fx.z <= 1e-5) return sample_effect(uv, secondary);
	dir = normalize(dir) * texel * fx.z * len * max(fx.w, 0.0);
	const float weights[10] = float[10](0.19, 0.17, 0.15, 0.13, 0.11, 0.09, 0.07, 0.05, 0.03, 0.01);
	vec4 color = sample_effect(uv, secondary) * weights[0];
	for (int tap = 1; tap < 10; ++tap) color += sample_effect(uv + dir*float(tap), secondary) * weights[tap];
	return color;
}

vec4 sample_sprite_wipe(vec2 uv) {
	vec4 color;
	int mode = int(p[13].x);
	vec4 fx = p[14];
	if (mode == 1 || mode == 10) {
		vec2 sample_uv = mosaic_uv(uv, fx);
		color = sample_effect(sample_uv, false);
		if (mode == 1) {
			color.a = 1.0;
		} else {
			vec4 previous = sample_effect(sample_uv, true);
			if (fx.w < 230.5) color = fx.z >= 0.5 ? color : previous;
			else color = p[15].x < 0.5 ? mix(previous, color, clamp(fx.z, 0.0, 1.0)) : mix(color, previous, clamp(fx.z, 0.0, 1.0));
		}
	} else if (mode == 2 || mode == 3 || mode == 11 || mode == 12) {
		bool vertical = mode == 3 || mode == 12;
		vec2 sample_uv = raster_uv(uv, fx, vertical);
		color = sample_effect(sample_uv, false);
		if (mode >= 10) color = mix(sample_effect(sample_uv, true), color, clamp(fx.w, 0.0, 1.0));
	} else if (mode == 4 || mode == 13) {
		color = explosion_sample(uv, fx, false);
		if (mode == 13) color = mix(explosion_sample(uv, fx, true), color, clamp(p[13].w, 0.0, 1.0));
		color.a = 1.0;
	} else if (mode == 5 || mode == 6) {
		color = sample_effect(uv, false);
		float y = dot(vec3(0.2989, 0.5886, 0.1145), color.rgb);
		if ((mode == 5 && y <= fx.y) || (mode == 6 && y >= fx.y)) color.a *= fx.x;
	} else {
		color = vec4(0.0);
	}
	return color;
}

#endif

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

// Affine quad rasterization on the same subpixel grid as the E-mote
// triangles. The top-left rule owns a shared diagonal exactly once.
float affine_edge(vec2 a,vec2 b,vec2 q) {
	return (q.x-a.x)*(b.y-a.y)-(q.y-a.y)*(b.x-a.x);
}
bool affine_top_left(vec2 a,vec2 b) {
	return (b.y>a.y)||(b.y==a.y&&b.x<a.x);
}
bool affine_in_triangle(vec2 q,vec2 a,vec2 b,vec2 c,vec2 ta,vec2 tb,vec2 tc,out vec2 uv) {
	float area=affine_edge(a,b,c);
	if (area==0.0) return false;
	if (area<0.0) {
		vec2 swap=b;b=c;c=swap;
		swap=tb;tb=tc;tc=swap;area=-area;
	}
	vec3 e=vec3(affine_edge(b,c,q),affine_edge(c,a,q),affine_edge(a,b,q));
	if (!(affine_top_left(b,c)?e.x>=0.0:e.x>0.0) ||
		!(affine_top_left(c,a)?e.y>=0.0:e.y>0.0) ||
		!(affine_top_left(a,b)?e.z>=0.0:e.z>0.0)) return false;
	vec3 weights=e/area;
	uv=ta*weights.x+tb*weights.y+tc*weights.z;
	return true;
}

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
#ifdef URGAL_SPRITE_EFFECT
	int px = int(gl_FragCoord.x);
	int py = int(gl_FragCoord.y);
#else
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
#endif
	if (px >= fb_w || py >= fb_h) return;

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
	float uv_u; float uv_v;
	if (p[10].w > 0.5) {
		vec2 q=vec2(fx_center,fy_center);
		vec2 tl=round(p[11].xy*256.0)/256.0;
		vec2 tr=round(p[11].zw*256.0)/256.0;
		vec2 br=round(p[12].xy*256.0)/256.0;
		vec2 bl=round(p[12].zw*256.0)/256.0;
		vec2 uv;
		if (!affine_in_triangle(q,tl,tr,br,p[3].xy,p[3].zy,p[3].zw,uv) &&
			!affine_in_triangle(q,tl,br,bl,p[3].xy,p[3].zw,p[3].xw,uv)) return;
		uv_u=uv.x;uv_v=uv.y;
	} else {
		if (fx_center < rect_l || fx_center >= rect_l + rect_w || fy_center < rect_t || fy_center >= rect_t + rect_h) return;
		uv_u = p[3].x + ((fx_center - rect_l) / rect_w) * (p[3].z - p[3].x);
		uv_v = p[3].y + ((fy_center - rect_t) / rect_h) * (p[3].w - p[3].y);
	}

	int tex_w = int(p[0].z);
	int tex_h = int(p[0].w);
	bool has_tex = (p[8].w > 0.5);
#ifdef URGAL_SPRITE_EFFECT
	vec4 sc = sample_sprite_wipe(vec2(uv_u, uv_v));
#else
	vec4 sc = has_tex ? sample_tex(tex_w, tex_h, uv_u, uv_v, false) : vec4(p[9].z, p[9].w, p[10].x, 1.0);
#endif

	vec3 c_xf = sc.rgb;
	float sa = sc.a * p[4].x; // alpha_mul

	float mono = p[4].y;
	float rev = p[4].z;
	float bright = p[4].w;
	float dark = p[5].x;
	float color_rate = p[5].y;
	vec3 tint = vec3(p[5].z, p[5].w, p[6].x);
	vec3 c_add = vec3(p[6].y, p[6].z, p[6].w);

	float mono_y = dot(c_xf, vec3(0.2989, 0.5886, 0.1145));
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
	c_xf += c_add;

	int mask_mode = int(p[7].x);
	bool alpha_test = (p[7].y > 0.5);
	bool has_mask = (p[7].z > 0.5);
	bool alpha_blend = (p[7].w > 0.5);
	int blend_code = int(p[8].x);

	// Upstream masked Mul and Screen premix with their neutral color using
	// the original source alpha, BEFORE masking and luminance override.
	// The resulting RGB is the fixed-function blend factor; mask alpha
	// affects the alpha test, not that RGB. Preserve unmasked paths.
	bool masked_mul = has_mask && blend_code == 3;
	bool masked_screen = has_mask && blend_code == 4;
	c_xf = (masked_mul || masked_screen) ? mix(vec3(masked_mul ? 1.0 : 0.0), c_xf, sa) : clamp(c_xf, vec3(0.0), vec3(1.0));
	float final_gray = dot(c_xf, vec3(0.2989, 0.5886, 0.1145));
	if (has_mask) {
		int mw = max(1, int(p[8].y));
		int mh = max(1, int(p[8].z));
		float m_u = (fx_center - p[9].x + p[10].y) / float(mw);
		float m_v = (fy_center - p[9].y + p[10].z) / float(mh);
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

	int didx = py * fb_w + px;
	// Overlay has its own source shader: read the fixed pre-group backdrop
	// and write an opaque result, independent of the raw alpha-blend switch.
	if (blend_code == 5) {
		vec3 backdrop = unpack_rgba8(backdrop_px[didx]).rgb;
		vec3 low = 2.0 * backdrop * c_xf;
		vec3 high = 1.0 - 2.0 * (1.0 - backdrop) * (1.0 - c_xf);
		vec3 ov = mix(high, low, lessThan(backdrop, vec3(0.5)));
		target_px[didx] = pack_rgba8(vec4(mix(backdrop, ov, sa), 1.0));
		return;
	}
	if (!alpha_blend) {
		target_px[didx] = pack_rgba8(vec4(c_xf, sa));
		return;
	}

	vec4 dc = unpack_rgba8(target_px[didx]);
	vec3 out_rgb;
	if (blend_code == 1) { // Add
		out_rgb = min(vec3(1.0), dc.rgb + c_xf * sa);
	} else if (blend_code == 2) { // Sub
		out_rgb = max(vec3(0.0), dc.rgb - c_xf * sa);
	} else if (blend_code == 3) { // Mul
		out_rgb = masked_mul ? dc.rgb * clamp(c_xf, vec3(0.0), vec3(1.0)) : dc.rgb * (1.0 - sa) + (dc.rgb * c_xf) * sa;
	} else if (blend_code == 4) { // Screen
		if (masked_screen) {
			vec3 factor = clamp(c_xf, vec3(0.0), vec3(1.0));
			out_rgb = factor + dc.rgb * (1.0 - factor);
		} else {
			vec3 scr = vec3(1.0) - (vec3(1.0) - dc.rgb) * (vec3(1.0) - c_xf);
			out_rgb = dc.rgb * (1.0 - sa) + scr * sa;
		}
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
	vec4 under_c = unpack_rgba8(under_px[idx]);
	vec4 curr_c = unpack_rgba8(curr_px[idx]);
	vec4 next_c = unpack_rgba8(next_px[idx]);

	vec4 out_c;
	if (wipe_type == 300) {
		float norm_x = float(px) / float(max(1, fb_w));
		out_c = (norm_x < progress) ? next_c : curr_c;
	} else if (wipe_type == 301) {
		float norm_y = float(py) / float(max(1, fb_h));
		out_c = (norm_y < progress) ? next_c : curr_c;
	} else if (wipe_type == 0 || wipe_type == 1 || wipe_type == 2) {
		float t = (wipe_type == 1) ? 1.0 : ((wipe_type == 2) ? 0.0 : progress);
		out_c = mix(next_c, curr_c, t);
	} else if (has_mask && (wipe_type == 900 || (wipe_type >= 5 && wipe_type < 200))) {
		float uv_x = (float(px) + 0.5) / float(fb_w);
		float uv_y = (float(py) + 0.5) / float(fb_h);
		vec4 mc = sample_mask(mw, mh, uv_x, uv_y);
		float mask_luma = dot(mc.rgb, vec3(0.299, 0.587, 0.114)) * mc.a;
		float fade = mask_fade_val(opt0);
		float reveal = mask_reveal_val(progress, 1.0 - mask_luma, fade);
		vec4 affected = mix(next_c, curr_c, reveal);
		out_c = alpha_over_rgba(under_c, affected);
	} else {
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
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[4]; };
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

	// Native projected scissor uses exclusive target pixel bounds. A manual
	// or older IR without this flag still uses its original model clipping.
	bool projected_clip = p[3].x > 0.5;
	if (projected_clip && (px < int(p[2].x) || py < int(p[2].y) || px >= int(p[2].z) || py >= int(p[2].w))) return;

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

		if (!projected_clip) {
			vec2 mod_pos = l0 * vec2(vdata[b0 + 2], vdata[b0 + 3]) + l1 * vec2(vdata[b1 + 2], vdata[b1 + 3]) + l2 * vec2(vdata[b2 + 2], vdata[b2 + 3]);
			vec4 clip_rect = vec4(vdata[b0 + 11], vdata[b0 + 12], vdata[b0 + 13], vdata[b0 + 14]);
			if (mod_pos.x < clip_rect.x - 1e-5 || mod_pos.y < clip_rect.y - 1e-5 || mod_pos.x > clip_rect.z + 1e-5 || mod_pos.y > clip_rect.w + 1e-5) continue;
		}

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

var _tex_rids: Dictionary[int, RID] = {} # backing entry id -> storage buffer
var _effect_tex_rids: Dictionary[int, RID] = {} # optional sampled image on the same backing id
var _effect_shader := RID()
var _effect_pipeline := RID()
var _effect_sampler := RID()
var _effect_dummy_texture := RID()
var _effect_framebuffer := RID()
var _effect_framebuffer_size := Vector2i.ZERO
var _effect_framebuffer_format := -1
var _dummy_rid: RID = RID()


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
	if not _dummy_rid.is_valid():
		_init_error = "Failed to create the Siglus default storage buffer"
		dispose()
		return {"ok": false, "error": _init_error}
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


func clear_textures() -> void:
	if _rd != null:
		for table: Dictionary in [_tex_rids, _effect_tex_rids]:
			for rid: RID in table.values():
				if rid.is_valid(): _rd.free_rid(rid)
	_tex_rids.clear()
	_effect_tex_rids.clear()


func _ensure_tex_rid(key: String, textures: Dictionary) -> RID:
	if key.is_empty() or not textures.has(key):
		return _dummy_rid
	var entry: Dictionary = textures[key]
	var id := int(entry["id"])
	if not _tex_rids.has(id):
		var bytes: PackedByteArray = entry["rgba8"]
		var rid := _rd.storage_buffer_create(bytes.size(), bytes)
		if not rid.is_valid():
			return RID()
		_tex_rids[id] = rid
	return _tex_rids[id]


func _create_effect_texture(width: int, height: int, rgba: PackedByteArray) -> RID:
	# Godot's native RGBA8 mip generator matches the upstream byte-space
	# rounded box filter. Upload once for this immutable source entry.
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, rgba)
	if image == null or image.generate_mipmaps() != OK:
		return RID()
	var fmt := RDTextureFormat.new()
	fmt.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	fmt.width = width
	fmt.height = height
	fmt.mipmaps = image.get_mipmap_count() + 1
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _rd.texture_create(fmt, RDTextureView.new(), [image.get_data()])


func _ensure_effect_texture(key: String, textures: Dictionary) -> RID:
	if key.is_empty() or not textures.has(key):
		return RID()
	var entry: Dictionary = textures[key]
	var id := int(entry.id)
	if not _effect_tex_rids.has(id):
		var rid := _create_effect_texture(int(entry.width), int(entry.height), entry.rgba8)
		if not rid.is_valid(): return RID()
		_effect_tex_rids[id] = rid
	return _effect_tex_rids[id]


func _ensure_effect_pipeline(width: int, height: int) -> Dictionary:
	var size := Vector2i(width, height)
	if width <= 0 or height <= 0:
		return {"ok": false, "error": "Invalid sprite effect grid"}
	if _effect_framebuffer_size != size or not _effect_framebuffer.is_valid():
		var framebuffer := _rd.framebuffer_create_empty(size, RenderingDevice.TEXTURE_SAMPLES_1, _effect_framebuffer_format)
		if not framebuffer.is_valid():
			return {"ok": false, "error": "Sprite effect empty framebuffer unavailable"}
		if _effect_framebuffer.is_valid(): _rd.free_rid(_effect_framebuffer)
		_effect_framebuffer = framebuffer
		_effect_framebuffer_size = size
		_effect_framebuffer_format = _rd.framebuffer_get_format(framebuffer)
	if _effect_pipeline.is_valid(): return {"ok": true}
	# A fragment dispatch over an attachment-less framebuffer uses the very
	# same target storage buffer and shader body. Vulkan's implicit texture
	# derivatives then match the upstream rather than approximating its LOD.
	var src := RDShaderSource.new()
	src.source_vertex = """#version 450
void main() {
	vec2 pos = vec2((gl_VertexIndex == 1) ? 3.0 : -1.0, (gl_VertexIndex == 2) ? 3.0 : -1.0);
	gl_Position=vec4(pos,0.0,1.0);
}
"""
	src.source_fragment = _GLSL_SPRITE_2D.replace("#version 450", "#version 450\n#define URGAL_SPRITE_EFFECT")
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv == null or not spirv.compile_error_vertex.is_empty() or not spirv.compile_error_fragment.is_empty():
		return {"ok": false, "error": "Sprite effect fragment compilation failed: " + (spirv.compile_error_vertex + spirv.compile_error_fragment if spirv != null else "null shader")}
	var shader := _rd.shader_create_from_spirv(spirv)
	if not shader.is_valid(): return {"ok": false, "error": "Sprite effect fragment shader unavailable"}
	var pipeline := _rd.render_pipeline_create(shader, _rd.framebuffer_get_format(_effect_framebuffer), -1,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), RDPipelineDepthStencilState.new(), RDPipelineColorBlendState.new())
	if not pipeline.is_valid():
		_rd.free_rid(shader)
		return {"ok": false, "error": "Sprite effect fragment pipeline unavailable"}
	var sampler_state := RDSamplerState.new()
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.max_lod = 32.0
	sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler_state.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	var sampler := _rd.sampler_create(sampler_state)
	var dummy := _create_effect_texture(1, 1, PackedByteArray([255, 255, 255, 255]))
	if not sampler.is_valid() or not dummy.is_valid():
		for rid: RID in [pipeline, shader, sampler, dummy]:
			if rid.is_valid(): _rd.free_rid(rid)
		return {"ok": false, "error": "Sprite effect sampler initialization failed"}
	_effect_pipeline = pipeline
	_effect_shader = shader
	_effect_sampler = sampler
	_effect_dummy_texture = dummy
	return {"ok": true}

func _sampled_uniform(binding: int, texture: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding = binding
	uniform.add_id(_effect_sampler)
	uniform.add_id(texture)
	return uniform


static func _make_storage_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func create_rt_buffer(rgba8: PackedByteArray) -> RID:
	return _rd.storage_buffer_create(rgba8.size(), rgba8)


## Copy a writable target on the GPU before an Overlay group. The caller
## owns the returned buffer and may reuse it at the next group on this pass.
func snapshot_overlay_backdrop(source_rid: RID, width: int, height: int, reuse: RID = RID()) -> Dictionary:
	if not is_ready() or not source_rid.is_valid() or source_rid == reuse or width <= 0 or height <= 0 or width > 16384 or height > 16384:
		return {"ok": false, "error": "Invalid Overlay backdrop copy"}
	var byte_count := width * height * 4
	var snapshot := reuse if reuse.is_valid() else _rd.storage_buffer_create(byte_count)
	if not snapshot.is_valid():
		return {"ok": false, "error": "Overlay backdrop allocation failed"}
	if _rd.buffer_copy(source_rid, snapshot, 0, 0, byte_count) != OK:
		if not reuse.is_valid(): free_rt_buffer(snapshot)
		return {"ok": false, "error": "Overlay backdrop copy failed"}
	# Complete the copy before borrowing the buffer or freeing it on a later
	# dispatch setup failure. No CPU framebuffer transfer is involved.
	_rd.submit()
	_rd.sync()
	return {"ok": true, "rid": snapshot}


func readback_rt_buffer(rt_rid: RID) -> PackedByteArray:
	return _rd.buffer_get_data(rt_rid)


func free_rt_buffer(rt_rid: RID) -> void:
	if _rd != null and rt_rid.is_valid():
		_rd.free_rid(rt_rid)


## Storage bindings stay in shader order. A RID is borrowed; a byte array is
## one dispatch-owned upload. Submit and synchronize before releasing uploads
## and their uniform set, including when setup fails partway through.
func _dispatch_gpu(shader: RID, pipeline: RID, fb_w: int, fb_h: int, bindings: Array, framebuffer: RID = RID()) -> Dictionary:
	if fb_w <= 0 or fb_h <= 0 or not shader.is_valid() or not pipeline.is_valid():
		return {"ok": false, "error": "Invalid compute grid or pipeline"}
	for i in bindings.size():
		var binding: Variant = bindings[i]
		if binding is RID:
			if not binding.is_valid():
				return {"ok": false, "error": "Missing compute storage buffer"}
		elif binding is RDUniform:
			var ids: Array[RID] = binding.get_ids()
			if binding.binding != i or binding.uniform_type != RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE \
					or ids.size() != 2 or not ids[0].is_valid() or not ids[1].is_valid():
				return {"ok": false, "error": "Invalid sampled texture binding"}
		elif not binding is PackedByteArray or binding.is_empty():
			return {"ok": false, "error": "Missing compute upload"}

	var uploads: Array[RID] = []
	var uniforms: Array[RDUniform] = []
	var result := {"ok": true}
	for i in bindings.size():
		if bindings[i] is RDUniform:
			uniforms.append(bindings[i])
			continue
		var rid: RID
		if bindings[i] is RID:
			rid = bindings[i]
		else:
			var bytes: PackedByteArray = bindings[i]
			rid = _rd.storage_buffer_create(bytes.size(), bytes)
			if not rid.is_valid():
				result = {"ok": false, "error": "Compute storage upload failed"}
				break
			uploads.append(rid)
		uniforms.append(_make_storage_uniform(i, rid))
	if result.ok:
		var uniform_set := _rd.uniform_set_create(uniforms, shader, 0)
		if not uniform_set.is_valid():
			result = {"ok": false, "error": "Compute uniform set creation failed"}
		else:
			if framebuffer.is_valid():
				var draw := _rd.draw_list_begin(framebuffer)
				_rd.draw_list_bind_render_pipeline(draw, pipeline)
				_rd.draw_list_bind_uniform_set(draw, uniform_set, 0)
				_rd.draw_list_draw(draw, false, 1, 3)
				_rd.draw_list_end()
			else:
				var list := _rd.compute_list_begin()
				_rd.compute_list_bind_compute_pipeline(list, pipeline)
				_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
				_rd.compute_list_dispatch(list, int(ceil(float(fb_w) / 8.0)), int(ceil(float(fb_h) / 8.0)), 1)
				_rd.compute_list_end()
			_rd.submit()
			_rd.sync()
			_rd.free_rid(uniform_set)
	for rid: RID in uploads:
		_rd.free_rid(rid)
	return result


func dispatch_sprite_2d(
	target_rid: RID,
	fb_w: int,
	fb_h: int,
	tex_key: String,
	mask_key: String,
	textures: Dictionary,
	params_f32: PackedFloat32Array,
	overlay_backdrop: RID = RID(),
	wipe_key: String = ""
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	if params_f32.size() != 64:
		return {"ok": false, "error": "Invalid sprite_2d parameter length"}
	var overlay := int(params_f32[32]) == 5
	if overlay and (not overlay_backdrop.is_valid() or overlay_backdrop == target_rid):
		return {"ok": false, "error": "Overlay requires a separate pre-group backdrop"}
	var mode := int(params_f32[52])
	if mode == 0:
		return _dispatch_gpu(_sprite_shader, _sprite_pipeline, fb_w, fb_h, [
			target_rid, _ensure_tex_rid(tex_key, textures), _ensure_tex_rid(mask_key, textures), params_f32.to_byte_array(),
			overlay_backdrop if overlay else _dummy_rid,
		])
	var init := _ensure_effect_pipeline(fb_w, fb_h)
	if not init.ok: return init
	var primary := _effect_dummy_texture
	var secondary := _effect_dummy_texture
	var tex_rid := _dummy_rid
	var wipe_source := _dummy_rid
	if params_f32[61] > 0.5:
		primary = _ensure_effect_texture(tex_key, textures)
	else:
		tex_rid = _ensure_tex_rid(tex_key, textures)
	if mode >= 10:
		if wipe_key.is_empty() or not textures.has(wipe_key):
			return {"ok": false, "error": "Dual-source wipe requires a leased secondary texture"}
		# Upstream binds tex3 to the group's backdrop for Overlay, even if
		# a per-sprite wipe source is present. Reuse that exact snapshot.
		if overlay:
			wipe_source = overlay_backdrop
		elif params_f32[62] > 0.5:
			secondary = _ensure_effect_texture(wipe_key, textures)
		else:
			wipe_source = _ensure_tex_rid(wipe_key, textures)
	if not primary.is_valid() or not secondary.is_valid() or not wipe_source.is_valid() or not tex_rid.is_valid():
		return {"ok": false, "error": "Sprite effect source upload failed"}
	return _dispatch_gpu(_effect_shader, _effect_pipeline, fb_w, fb_h, [
		target_rid, tex_rid, _ensure_tex_rid(mask_key, textures), params_f32.to_byte_array(),
		overlay_backdrop if overlay else _dummy_rid, wipe_source,
		_sampled_uniform(6, primary), _sampled_uniform(7, secondary),
	], _effect_framebuffer)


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
	return _dispatch_gpu(_wipe_shader, _wipe_pipeline, fb_w, fb_h, [
		target_rid, under_rid, curr_rid, next_rid, _ensure_tex_rid(mask_key, textures), params_f32.to_byte_array(),
	])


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
	if verts_f32.is_empty():
		return {"ok": true}
	return _dispatch_gpu(_mesh3d_shader, _mesh3d_pipeline, fb_w, fb_h, [
		target_rid, _ensure_tex_rid(tex_key, textures), verts_f32.to_byte_array(), params_f32.to_byte_array(),
	])


func invalidate_texture(id: int) -> void:
	for table: Dictionary in [_tex_rids, _effect_tex_rids]:
		if table.has(id):
			free_rt_buffer(table[id])
			table.erase(id)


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
	if verts_f32.is_empty():
		return {"ok": true}
	# The older direct dispatch interface used 8 floats. Extend it locally
	# with the legacy model-clip flag clear; do not reinterpret old callers.
	if params_f32.size() == 8:
		params_f32 = params_f32.duplicate()
		params_f32.resize(16)
	elif params_f32.size() != 16:
		return {"ok": false, "error": "Invalid E-mote parameter block"}
	var stencil := stencil_rid if stencil_rid.is_valid() else _dummy_rid
	return _dispatch_gpu(_emote_shader, _emote_pipeline, fb_w, fb_h, [
		target_rid, _ensure_tex_rid(tex_key, textures), verts_f32.to_byte_array(), params_f32.to_byte_array(), stencil,
	])


func dispose() -> void:
	if _rd == null:
		return
	clear_textures()
	for rid in [_effect_pipeline, _effect_shader, _effect_sampler, _effect_dummy_texture, _effect_framebuffer, _dummy_rid, _sprite_pipeline, _sprite_shader, _wipe_pipeline, _wipe_shader, _mesh3d_pipeline, _mesh3d_shader, _emote_pipeline, _emote_shader]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_dummy_rid = RID()
	_effect_framebuffer = RID()
	_effect_framebuffer_size = Vector2i.ZERO
	_effect_framebuffer_format = -1
	_effect_pipeline = RID()
	_effect_shader = RID()
	_effect_sampler = RID()
	_effect_dummy_texture = RID()
	_sprite_pipeline = RID()
	_sprite_shader = RID()
	_wipe_pipeline = RID()
	_wipe_shader = RID()
	_mesh3d_pipeline = RID()
	_mesh3d_shader = RID()
	_emote_pipeline = RID()
	_emote_shader = RID()
	# Local RenderingDevices are created and used on the scene thread;
	# their destructor must run here, not on the global rendering thread.
	var rd_to_free := _rd
	_rd = null
	rd_to_free.free()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		# Normal owners dispose explicitly. A failed headless init must not
		# call another instance method while this script is being destroyed.
		_rd.free()
