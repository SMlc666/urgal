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
layout(set = 0, binding = 4, std430) readonly buffer OverlayBackdropBuf { uint backdrop_px[]; };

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
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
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
	vec4 sc = has_tex ? sample_tex(tex_w, tex_h, uv_u, uv_v) : vec4(p[9].z, p[9].w, p[10].x, 1.0);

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
layout(set = 0, binding = 4) uniform sampler2D mask_texture;
layout(set = 0, binding = 5, std430) readonly buffer ParamsBuf { vec4 p[]; };

""" + _GLSL_COMMON + """

// Use the native texture sampler and explicit pixel derivatives. The
// external mask is RGBA8 with the mip chain owned by the texture cache.
vec4 sample_mask(vec2 uv, vec2 dx, vec2 dy) {
	return textureGrad(mask_texture, clamp(uv, vec2(0.0), vec2(1.0)), dx, dy);
}

// The same 16 option slots and stable wipe seed used by upstream wipe.wgsl.
// Scene textures are already composed RGBA8 storage targets, so sample
// those directly instead of allocating a second set of sampled images.
float wipe_option(int i) { return p[2 + i / 4][i % 4]; }

vec4 scene_px(bool current, int idx) {
	return unpack_rgba8(current ? curr_px[idx] : next_px[idx]);
}

vec4 sample_scene(bool current, vec2 uv, bool zero_outside) {
	if (zero_outside && (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))))
		return vec4(0.0);
	ivec2 dims = ivec2(p[0].xy);
	vec2 f = clamp(uv, vec2(0.0), vec2(1.0)) * vec2(dims) - 0.5;
	ivec2 base = ivec2(floor(f));
	vec2 t = fract(f);
	ivec2 lo = clamp(base, ivec2(0), dims - 1);
	ivec2 hi = clamp(base + 1, ivec2(0), dims - 1);
	vec4 c00 = scene_px(current, lo.y * dims.x + lo.x);
	vec4 c10 = scene_px(current, lo.y * dims.x + hi.x);
	vec4 c01 = scene_px(current, hi.y * dims.x + lo.x);
	vec4 c11 = scene_px(current, hi.y * dims.x + hi.x);
	return mix(mix(c00, c10, t.x), mix(c01, c11, t.x), t.y);
}

float page_cross(vec2 a, vec2 b) { return a.x * b.y - a.y * b.x; }

// Raster APIs quantize projected coverage at subpixel precision before edge
// ownership. Keep that separate from the unquantized varying/depth solve.
vec2 page_raster_point(vec4 clip) {
	vec2 pixel = (clip.xy / clip.w * vec2(0.5, -0.5) + 0.5) * p[0].xy;
	return roundEven(pixel * 256.0) / 256.0;
}

bool page_raster_edge(float e, vec2 a, vec2 b) {
	if (e != 0.0) return e > 0.0;
	vec2 d = b - a;
	return d.y > 0.0 || (d.y == 0.0 && d.x < 0.0);
}

bool page_raster_covers(vec4 c0, vec4 c1, vec4 c2, vec2 pixel) {
	vec2 s0 = page_raster_point(c0), s1 = page_raster_point(c1), s2 = page_raster_point(c2);
	if (-page_cross(s1 - s0, s2 - s0) <= 0.0) return false;
	return page_raster_edge(-page_cross(s1 - pixel, s2 - pixel), s1, s2)
		&& page_raster_edge(-page_cross(s2 - pixel, s0 - pixel), s2, s0)
		&& page_raster_edge(-page_cross(s0 - pixel, s1 - pixel), s0, s1);
}

vec4 render_page_wipe(vec2 pixel, vec4 under_c) {
	vec2 uv = pixel / p[0].xy;
	vec2 ndc = vec2(2.0 * uv.x - 1.0, 1.0 - 2.0 * uv.y);
	float depth = 1.0;
	vec4 color = under_c;
	// Actual shared planner vertices, two vec4 per vertex. Solve edges in
	// homogeneous coordinates rather than dividing near-plane vertices by
	// their tiny w. This gives perspective-correct UV, depth and clipping.
	for (int t = 0; t < int(p[1].w); t++) {
		int b = 6 + t * 6;
		vec4 c0 = p[b], c1 = p[b + 2], c2 = p[b + 4];
		vec3 q0 = vec3(c0.xy, c0.w), q1 = vec3(c1.xy, c1.w), q2 = vec3(c2.xy, c2.w);
		if (dot(q0, cross(q1, q2)) <= 0.0) continue; // upstream CCW + Back culling
		vec2 a0 = c0.xy - ndc * c0.w;
		vec2 a1 = c1.xy - ndc * c1.w;
		vec2 a2 = c2.xy - ndc * c2.w;
		vec3 e = vec3(page_cross(a1, a2), page_cross(a2, a0), page_cross(a0, a1));
		if (!page_raster_covers(c0, c1, c2, pixel)) continue;
		float sum_e = e.x + e.y + e.z;
		float w = dot(e, vec3(c0.w, c1.w, c2.w));
		if (sum_e <= 0.0 || w <= 0.0) continue;
		float z = dot(e, vec3(c0.z, c1.z, c2.z)) / w;
		if (z < 0.0 || z > depth) continue; // near/far clip, LessEqual depth
		vec2 page_uv = (e.x * p[b + 1].xy + e.y * p[b + 3].xy + e.z * p[b + 5].xy) / sum_e;
		vec4 tex = sample_scene(p[b + 1].z != 0.0, page_uv, false);
		if (tex.a <= 0.0) continue;
		color = alpha_over_rgba(color, tex);
		depth = z;
	}
	return color;
}

vec2 wipe_raster_offset(vec2 uv, bool vertical, float fraction, float wave, float power, float progress) {
	float axis = vertical ? uv.y : uv.x;
	float phase = axis * max(fraction, 1.0) * 6.28318530718 + progress * wave * 6.28318530718;
	float amp = sin(phase) * power;
	return vertical ? vec2(0.0, amp) : vec2(amp, 0.0);
}

// Compare an integer cell edge with a half-integer pixel center. Most
// products compare directly; only an equal rounded product can hide a true
// f32-size boundary on either side. Resolve that tie with the exact mantissa
// product (two u32 halves, no shaderInt64 or arbitrary sampling epsilon).
bool mosaic_edge_le(float bin, float cell, float pixel) {
	float edge = bin * cell;
	if (edge != pixel || bin <= 0.0) return edge <= pixel;
	uint raw = floatBitsToUint(cell);
	// cell >= 1 has biased exponent >= 127, so any nonnegative
	// mantissa alignment shift is at most 22 (inside the u32 range).
	int shift = 149 - int((raw >> 23u) & 255u);
	if (shift < 0) return edge <= pixel;
	uint hi, lo;
	umulExtended(uint(bin), (raw & 0x7fffffu) | 0x800000u, hi, lo);
	uint twice_pixel = uint(pixel * 2.0);
	uint rhs_hi = shift == 0 ? 0u : twice_pixel >> (32 - shift);
	uint rhs_lo = twice_pixel << shift;
	return hi < rhs_hi || (hi == rhs_hi && lo <= rhs_lo);
}

float mosaic_bin(float pixel, float cell) {
	float bin = floor(pixel / cell);
	if (!mosaic_edge_le(bin, cell, pixel)) bin -= 1.0;
	if (mosaic_edge_le(bin + 1.0, cell, pixel)) bin += 1.0;
	return bin;
}

vec4 wipe_mosaic(bool current, float size) {
	vec2 dims = p[0].xy;
	float cell = max(1.0, size);
	// Pixel centers are half-integers; do not divide by dimensions then
	// multiply back before flooring at a mosaic cell edge.
	vec2 pix = vec2(gl_GlobalInvocationID.xy) + 0.5;
	vec2 bin = vec2(mosaic_bin(pix.x, cell), mosaic_bin(pix.y, cell));
	vec2 px = bin * cell + 0.5 * cell;
	return sample_scene(current, px / dims, false);
}

vec4 wipe_explosion(bool current, vec2 uv, vec2 center, float power) {
	vec4 sum = vec4(0.0);
	vec2 delta = (center - uv) * power / 16.0;
	for (int i = 0; i < 16; ++i)
		sum += sample_scene(current, uv + delta * float(i), false);
	return sum / 16.0;
}

float wipe_triangular(int kind, bool reverse, float progress) {
	float value;
	if (kind == 0) value = 1.0 - progress;
	else if (kind == 10) value = progress;
	else {
		float threshold = clamp(float(kind) / 10.0, 0.000001, 0.999999);
		value = progress < threshold ? progress / threshold : (1.0 - progress) / (1.0 - threshold);
	}
	return clamp(reverse ? 1.0 - value : value, 0.0, 1.0);
}

vec4 wipe_rect_sample(bool current, vec2 uv, vec4 rect, float alpha) {
	vec2 local = (uv - rect.xy) / max(rect.zw, vec2(0.000001));
	vec4 c = sample_scene(current, local, true);
	c.a *= alpha;
	return c;
}

vec4 wipe_move_rect(int direction, int mode, float progress, bool incoming) {
	if (mode == 0) return vec4(0.0, 0.0, 1.0, 1.0);
	if (mode == 1) {
		vec2 start = vec2(0.0), end = vec2(0.0);
		if (incoming) {
			if (direction == 0) start.y = -1.0;
			else if (direction == 1) start.y = 1.0;
			else if (direction == 2) start.x = -1.0;
			else start.x = 1.0;
		} else {
			if (direction == 0) end.y = 1.0;
			else if (direction == 1) end.y = -1.0;
			else if (direction == 2) end.x = 1.0;
			else end.x = -1.0;
		}
		return vec4(mix(start, end, progress), 1.0, 1.0);
	}
	float scale = max(incoming ? progress : 1.0 - progress, 0.000001);
	vec4 rect = vec4(0.0, 0.0, 1.0, 1.0);
	if (direction <= 1) {
		rect.w = scale;
		if (direction == 1) rect.y = 1.0 - scale;
	} else {
		rect.z = scale;
		if (direction == 3) rect.x = 1.0 - scale;
	}
	return rect;
}

vec4 wipe_scale_rect(int mode, float value) {
	float scale_value = max(value, 0.000001);
	vec2 anchor = vec2(0.5), scale = vec2(scale_value);
	switch (mode) {
		case 1: anchor = vec2(0.0, 0.0); break;
		case 2: anchor = vec2(1.0, 0.0); break;
		case 3: anchor = vec2(0.0, 1.0); break;
		case 4: anchor = vec2(1.0, 1.0); break;
		case 5: scale.x = 1.0; break;
		case 6: scale.y = 1.0; break;
		case 7: anchor = vec2(0.0, 0.0); scale.x = 1.0; break;
		case 8: anchor = vec2(0.0, 1.0); scale.x = 1.0; break;
		case 9: anchor = vec2(0.0, 0.0); scale.y = 1.0; break;
		case 10: anchor = vec2(1.0, 0.0); scale.y = 1.0; break;
		case 11: anchor = vec2(wipe_option(2), wipe_option(3)) / max(p[0].xy, vec2(1.0)); break;
		default: break;
	}
	return vec4(anchor * (vec2(1.0) - scale), scale);
}

vec4 wipe_scale_uv(int mode, float rate) {
	switch (mode) {
		case 0: return vec4(vec2(0.5 - 0.5 * rate), vec2(rate));
		case 1: return vec4(0.0, 0.0, rate, rate);
		case 2: return vec4(1.0 - rate, 0.0, rate, rate);
		case 3: return vec4(0.0, 1.0 - rate, rate, rate);
		case 4: return vec4(1.0 - rate, 1.0 - rate, rate, rate);
		case 5: {
			float r = mix(0.49, 1.0, clamp(rate, 0.0, 1.0));
			return vec4(0.0, 1.0 - r, 1.0, 2.0 * r - 1.0);
		}
		case 6: {
			float r = mix(0.49, 1.0, clamp(rate, 0.0, 1.0));
			return vec4(1.0 - r, 0.0, 2.0 * r - 1.0, 1.0);
		}
		case 7: return vec4(0.0, 0.0, 1.0, rate);
		case 8: return vec4(0.0, 1.0 - rate, 1.0, rate);
		case 9: return vec4(0.0, 0.0, rate, 1.0);
		case 10: return vec4(1.0 - rate, 0.0, rate, 1.0);
		case 11: {
			vec2 anchor = vec2(wipe_option(2), wipe_option(3)) / max(p[0].xy, vec2(1.0));
			return vec4(anchor - anchor * rate, vec2(rate));
		}
		default: return vec4(0.0, 0.0, 1.0, 1.0);
	}
}

vec4 wipe_uv_sample(bool current, vec2 uv, vec4 box, float alpha) {
	vec4 c = sample_scene(current, box.xy + uv * box.zw, false);
	c.a *= alpha;
	return c;
}

vec4 wipe_move_scale(int kind, float progress, vec2 uv, vec4 curr, vec4 next) {
	if (kind == 200) {
		int direction = int(wipe_option(0)) % 4;
		int cmode = int(wipe_option(1)), nmode = int(wipe_option(2));
		vec4 c = wipe_rect_sample(true, uv, wipe_move_rect(direction, cmode, progress, false), 1.0);
		vec4 n = wipe_rect_sample(false, uv, wipe_move_rect(direction, nmode, progress, true), 1.0);
		return cmode == 0 ? alpha_over_rgba(c, n) : alpha_over_rgba(n, c);
	}
	if (kind == 210 || kind == 211) {
		bool incoming = kind == 210;
		vec4 base = incoming ? next : curr;
		float amount = incoming ? progress : 1.0 - progress;
		vec4 rect = wipe_scale_rect(int(wipe_option(0)), amount);
		float alpha = int(wipe_option(1)) == 1 ? amount : 1.0;
		return alpha_over_rgba(base, wipe_rect_sample(!incoming, uv, rect, alpha));
	}
	int mode = int(wipe_option(0));
	if (kind == 212) {
		bool first = progress < 0.5;
		float rate = first ? mix(1.0, 0.001, progress * 2.0)
			: mix(0.001, 1.0, (progress - 0.5) * 2.0);
		return wipe_uv_sample(first, uv, wipe_scale_uv(mode, rate), 1.0);
	}
	if (kind == 213) {
		vec4 n = wipe_uv_sample(false, uv, wipe_scale_uv(mode, mix(0.333, 1.0, progress)), progress);
		return alpha_over_rgba(curr, n);
	}
	if (kind == 214) {
		vec4 c = wipe_uv_sample(true, uv, wipe_scale_uv(mode, mix(1.0, 0.333, progress)), 1.0 - progress);
		return alpha_over_rgba(next, c);
	}
	vec2 dims = max(p[0].xy, vec2(1.0));
	vec2 start = clamp(vec2(wipe_option(2), wipe_option(3)) / dims, vec2(0.0), vec2(1.0));
	vec2 end = clamp(vec2(wipe_option(4), wipe_option(5)) / dims, vec2(0.0), vec2(1.0));
	vec4 rect = vec4(min(start, end), max(abs(end - start), 1.0 / dims));
	float alpha = mode == 1 ? progress : (mode == 2 ? 1.0 - progress : 1.0);
	vec4 full = vec4(0.0, 0.0, 1.0, 1.0);
	if (int(wipe_option(1)) == 0) {
		return alpha_over_rgba(curr, wipe_rect_sample(false, uv, mix(rect, full, progress), alpha));
	}
	return alpha_over_rgba(next, wipe_rect_sample(true, uv, mix(full, rect, progress), alpha));
}

vec2 rotate_mask_uv(vec2 uv, float cs, float sn, float scale) {
	vec2 d = uv - vec2(0.5);
	return vec2(cs*d.x + sn*d.y, -sn*d.x + cs*d.y) / scale + 0.5;
}

vec4 wipe_mask_rotate(float progress, vec2 uv, vec4 curr, vec4 next) {
	// The reference binds an opaque white auxiliary texture if there is no
	// active external mask; generated mask leasing is a separate path.
	if (p[1].x <= 0.5) return next;
	float max_root = sqrt(max(wipe_option(1) / 1000.0, 0.000001));
	float root_now = max_root * (int(wipe_option(0)) != 0 ? 1.0 - progress : progress);
	float scale = max(root_now * root_now, 0.000001);
	float angle = radians(360.0 * wipe_option(2) * progress);
	float cs = cos(angle), sn = sin(angle);
	vec2 muv = rotate_mask_uv(uv, cs, sn, scale);
	vec2 dx = vec2(cs, -sn) / (p[0].x * scale);
	vec2 dy = vec2(sn, cs) / (p[0].y * scale);
	float cells = clamp(wipe_option(3), 0.0, 64.0);
	float mask_value = 1.0;
	bool sample_it = false;
	if (cells > 0.0) {
		// Implicit derivatives are measured after fract in the source
		// shader, including the discontinuity when a 2x2 pixel quad crosses
		// a tile seam. Reconstruct that quad for the compute sampler.
		vec2 quad_uv = (vec2((gl_GlobalInvocationID.xy / 2u) * 2u) + 0.5) / p[0].xy;
		// The upstream fragment clamps its varying before applying the
		// effect. Helper lanes beyond an odd viewport therefore use 1.0,
		// not the offscreen pixel center, when forming the gradient.
		vec2 right_uv = min(quad_uv + vec2(1.0 / p[0].x, 0.0), vec2(1.0));
		vec2 down_uv = min(quad_uv + vec2(0.0, 1.0 / p[0].y), vec2(1.0));
		vec2 base = fract(rotate_mask_uv(quad_uv, cs, sn, scale) * cells);
		dx = fract(rotate_mask_uv(right_uv, cs, sn, scale) * cells) - base;
		dy = fract(rotate_mask_uv(down_uv, cs, sn, scale) * cells) - base;
		muv = fract(muv * cells);
		bool border = int(wipe_option(4)) != 0
			&& (any(lessThan(muv, vec2(0.03))) || any(greaterThan(muv, vec2(0.97))));
		sample_it = !border;
	} else {
		sample_it = all(greaterThanEqual(muv, vec2(0.0))) && all(lessThanEqual(muv, vec2(1.0)));
	}
	if (sample_it) {
		vec4 m = sample_mask(muv, dx, dy);
		mask_value = dot(m.rgb, vec3(0.299, 0.587, 0.114)) * m.a;
	}
	return mask_value >= 0.5 ? next : curr;
}

vec4 affected_wipe_effect(int kind, float progress, vec2 uv, vec4 curr, vec4 next) {
	// Upstream WipeRenderPlan's audited mask/raster endpoint direction differs
	// from its legacy mosaic/explosion families. Preserve its real renderer
	// result rather than guessing commercial-original timing.
	bool old_to_new = kind == 50 || kind == 220 || kind == 221 || kind == 901;
	if (progress <= 0.0) return old_to_new ? next : curr;
	if (progress >= 1.0) return old_to_new ? curr : next;
	if (kind == 200 || (kind >= 210 && kind <= 215)) return wipe_move_scale(kind, progress, uv, curr, next);
	if (kind == 901) return wipe_mask_rotate(progress, uv, curr, next);
	if (kind == 50) {
		float brightness = dot(vec3(0.299, 0.587, 0.114), curr.rgb);
		bool hide = int(wipe_option(1)) != 0 ? brightness < 1.0 - progress : brightness > progress;
		if (hide) curr.a *= max(mask_fade_val(int(wipe_option(0))) * progress, 0.0);
		return alpha_over_rgba(next, curr);
	}
	if (kind == 220 || kind == 221) {
		bool vertical = int(wipe_option(0)) == 0;
		float dim = vertical ? p[0].y : p[0].x;
		float fraction = dim / max(wipe_option(1), 1.0);
		float power = wipe_option(3) / max(dim, 1.0);
		if (kind == 220) {
			vec2 offset = wipe_raster_offset(uv, vertical, fraction, wipe_option(2), power, progress);
			vec4 old_scene = sample_scene(false, uv - offset * progress, true);
			vec4 new_scene = sample_scene(true, uv + offset * (1.0 - progress), true);
			return mix(old_scene, new_scene, progress);
		}
		bool reverse = int(wipe_option(4)) != 0;
		float t = reverse ? 1.0 - progress : progress;
		vec2 offset = wipe_raster_offset(uv, vertical, fraction, wipe_option(2), power, t);
		vec4 warped = sample_scene(!reverse, uv + offset * (1.0 - t), true);
		warped.a *= t;
		return alpha_over_rgba(reverse ? curr : next, warped);
	}
	if (kind == 230) {
		bool first = progress < 0.5;
		float local = first ? progress * 2.0 : (progress - 0.5) * 2.0;
		precise float phase = first ? local : 1.0 - local;
		precise float size = (1.0 - phase) + max(wipe_option(0), 1.0) * phase;
		return wipe_mosaic(first, size);
	}
	if (kind == 231) {
		bool use_next = int(wipe_option(1)) != 0;
		float limit = max(wipe_option(0), 1.0);
		// Match upstream WGSL mix's two products/add, without algebraic
		// reassociation perturbing the discrete cell size.
		precise float size = limit * (1.0 - progress) + progress;
		vec4 src = wipe_mosaic(!use_next, size);
		src.a *= use_next ? progress : 1.0 - progress;
		return src;
	}
	// 240..243: retain the underlying stage; sample the other scene with
	// upstream's 16-tap radial blur and independent triangular alpha/power.
	bool base_is_current = (kind == 241 && int(wipe_option(7)) == 0)
		|| (kind == 243 && int(wipe_option(5)) == 0);
	vec4 base = base_is_current ? curr : next;
	vec4 processed = base_is_current ? next : curr;
	bool explicit_center = kind <= 241;
	int alpha_type = int(wipe_option(explicit_center ? 2 : 0));
	bool alpha_reverse = int(wipe_option(explicit_center ? 3 : 1)) != 0;
	int power_type = int(wipe_option(explicit_center ? 4 : 2));
	bool power_reverse = int(wipe_option(explicit_center ? 5 : 3)) != 0;
	float power = wipe_triangular(power_type, power_reverse, progress);
	float coefficient = max(wipe_option(explicit_center ? 6 : 4), 0.0);
	vec2 center;
	if (explicit_center) {
		center = vec2(wipe_option(0), wipe_option(1)) / max(p[0].xy, vec2(1.0));
	} else {
		float seed = wipe_option(15);
		center = fract(vec2(sin(seed * 12.9898), sin(seed * 78.233)) * 43758.5453);
	}
	vec4 blurred = wipe_explosion(!base_is_current, uv, center, power * coefficient);
	float visible_alpha = 1.0 - wipe_triangular(alpha_type, alpha_reverse, progress);
	return alpha_over_rgba(base, vec4(blurred.rgb, processed.a * visible_alpha));
}

void main() {
	int fb_w = int(p[0].x);
	int fb_h = int(p[0].y);
	int px = int(gl_GlobalInvocationID.x);
	int py = int(gl_GlobalInvocationID.y);
	if (px >= fb_w || py >= fb_h) return;

	int wipe_type = int(p[0].z);
	float progress = clamp(p[0].w, 0.0, 1.0);
	int opt0 = int(wipe_option(0));

	int idx = py * fb_w + px;
	vec4 under_c = unpack_rgba8(under_px[idx]);
	vec4 curr_c = unpack_rgba8(curr_px[idx]);
	vec4 next_c = unpack_rgba8(next_px[idx]);

	vec4 out_c;
	if ((wipe_type == 300 || wipe_type == 301) && p[1].w >= 0.0) {
		out_c = render_page_wipe(vec2(px, py) + 0.5, under_c);
	} else if (wipe_type == 300) {
		// Historical no-geometry input only: explicitly unqualified by strict comparison.
		float norm_x = float(px) / float(max(1, fb_w));
		out_c = (norm_x < progress) ? next_c : curr_c;
	} else if (wipe_type == 301) {
		float norm_y = float(py) / float(max(1, fb_h));
		out_c = (norm_y < progress) ? next_c : curr_c;
	} else if (wipe_type == 0 || wipe_type == 1 || wipe_type == 2) {
		float t = (wipe_type == 1) ? 1.0 : ((wipe_type == 2) ? 0.0 : progress);
		out_c = mix(next_c, curr_c, t);
	} else if (wipe_type == 50 || wipe_type == 220 || wipe_type == 221
			|| wipe_type == 230 || wipe_type == 231 || (wipe_type >= 240 && wipe_type <= 243)
			|| wipe_type == 200 || (wipe_type >= 210 && wipe_type <= 215) || wipe_type == 901) {
		vec2 uv = (vec2(px, py) + 0.5) / vec2(fb_w, fb_h);
		out_c = alpha_over_rgba(under_c, affected_wipe_effect(wipe_type, progress, uv, curr_c, next_c));
	} else if (wipe_type == 900 || (wipe_type >= 5 && wipe_type < 200)) {
		// Upstream chooses the mask family by type, even when its mask
		// generator/file returns no image. The existing sampled white
		// default then supplies luminance one (not a reversed crossfade).
		// This preserves the reference fallback, not an unknown original
		// effect. The real VM emits progress zero before advancing the mask.
		vec4 affected;
		if (progress <= 0.0) {
			affected = next_c;
		} else if (progress >= 1.0) {
			affected = curr_c;
		} else {
			float uv_x = (float(px) + 0.5) / float(fb_w);
			float uv_y = (float(py) + 0.5) / float(fb_h);
			vec4 mc = sample_mask(vec2(uv_x, uv_y), vec2(1.0 / fb_w, 0.0), vec2(0.0, 1.0 / fb_h));
			float mask_luma = dot(mc.rgb, vec3(0.299, 0.587, 0.114)) * mc.a;
			float fade = mask_fade_val(opt0);
			float reveal = mask_reveal_val(progress, 1.0 - mask_luma, fade);
			affected = mix(next_c, curr_c, reveal);
		}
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
layout(set = 0, binding = 1) uniform sampler2D mesh_texture;
layout(set = 0, binding = 2, std430) readonly buffer VertsBuf { float vdata[]; };
layout(set = 0, binding = 3, std430) readonly buffer ParamsBuf { vec4 p[10]; };

""" + _GLSL_COMMON + """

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

// Reconstruct the perspective varyings at the helper lanes of the same
// primitive's 2x2 fragment quad. Coverage/depth still use the real pixel.
vec2 mesh_uv_at(vec2 pixel, vec2 s0, vec2 s1, vec2 s2, float area,
		vec3 inv_w, vec2 uv0, vec2 uv1, vec2 uv2, vec2 fallback) {
	vec3 l = vec3(edge_fn(s1, s2, pixel), edge_fn(s2, s0, pixel), edge_fn(s0, s1, pixel)) / area;
	vec3 q = l * inv_w;
	float weight = q.x + q.y + q.z;
	if (weight == 0.0 || isnan(weight) || isinf(weight)) return fallback;
	vec2 uv = (q.x * uv0 + q.y * uv1 + q.z * uv2) / weight;
	return any(isnan(uv)) || any(isinf(uv)) ? fallback : uv;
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

		// GPU fragment textureSample uses perspective derivatives and the
		// complete texture mip chain. Sample the same source in compute;
		// extrapolate helper lanes even outside this triangle's coverage.
		vec2 quad = vec2((gl_GlobalInvocationID.xy / 2u) * 2u) + 0.5;
		vec3 iw = vec3(inv_w0, inv_w1, inv_w2);
		vec2 base = mesh_uv_at(quad, s0, s1, s2, area, iw, uv0, uv1, uv2, uv);
		vec2 dx = mesh_uv_at(quad + vec2(1.0, 0.0), s0, s1, s2, area, iw, uv0, uv1, uv2, uv) - base;
		vec2 dy = mesh_uv_at(quad + vec2(0.0, 1.0), s0, s1, s2, area, iw, uv0, uv1, uv2, uv) - base;
		vec4 tex_c = textureGrad(mesh_texture, uv, dx, dy);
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

const _CommandBatch := preload("res://addons/urgal_core/render/urgal_rd_command_batch.gd")
const _ResidentTargets := preload("res://addons/urgal_core/render/urgal_rd_resident_targets.gd")

var _rd: RenderingDevice = null
var _global_graph := false
var _resident: _ResidentTargets
var _batch: _CommandBatch
var _rt_bytes: Dictionary = {}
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
var _sampled_tex_rids: Dictionary[int, RID] = {} # same backing entry id -> optional mipmapped sampled image
var _sampled_sampler: RID = RID()
var _sampled_dummy: RID = RID()

var _dummy_rid: RID = RID()


func is_ready() -> bool:
	return _rd != null and _sprite_pipeline.is_valid()


func get_device_name() -> String:
	return _device_name


func get_init_error() -> String:
	return _init_error


func is_global_graph() -> bool:
	return _global_graph and is_ready()


func initialize() -> Dictionary:
	if is_ready():
		return {"ok": not _global_graph, "device_name": _device_name}
	var local := RenderingServer.create_local_rendering_device()
	if local == null:
		_init_error = "RenderingServer.create_local_rendering_device() returned null (Vulkan driver not active)"
		return {"ok": false, "error": _init_error}
	return _initialize_device(local, false)


func initialize_main_graph() -> Dictionary:
	if not RenderingServer.is_on_render_thread():
		return {"ok": false, "error": "Resident renderer requires the main render thread"}
	if is_ready():
		return {"ok": _global_graph, "device_name": _device_name}
	var global := RenderingServer.get_rendering_device()
	if global == null:
		return {"ok": false, "error": "Main RenderingDevice unavailable"}
	return _initialize_device(global, true)


func _initialize_device(device: RenderingDevice, global_graph: bool) -> Dictionary:
	_rd = device
	_global_graph = global_graph
	_batch = _CommandBatch.new(_rd, _global_graph)
	_device_name = _rd.get_device_name()
	var s1 := _compile_compute(_GLSL_SPRITE_2D, "sprite_2d")
	if not bool(s1.get("ok", false)):
		dispose()
		return s1
	_sprite_shader = s1["shader"]
	_sprite_pipeline = s1["pipeline"]

	# This first resident contract admits ordinary 2D only. Do not compile
	# unused local-history/wipe/mesh pipelines into the main graph yet.
	if _global_graph:
		_resident = _ResidentTargets.new()
		var initialized := _resident.initialize(_rd)
		if not initialized.ok:
			dispose()
			return initialized
	else:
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
	if _batch != null: _batch.flush()
	for cache: Dictionary in [_tex_rids, _sampled_tex_rids]:
		if _rd != null:
			for rid: RID in cache.values():
				if rid.is_valid():
					_rd.free_rid(rid)
		cache.clear()


func _create_sampled_texture(width: int, height: int, bytes: PackedByteArray) -> RID:
	if width <= 0 or height <= 0 or bytes.size() != width * height * 4:
		return RID()
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
	if image == null or image.is_empty():
		return RID()
	if maxi(width, height) > 1 and image.generate_mipmaps() != OK:
		return RID()
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	format.width = width
	format.height = height
	format.mipmaps = image.get_mipmap_count() + 1
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _rd.texture_create(format, RDTextureView.new(), [image.get_data()])


func _ensure_sampled_sampler() -> bool:
	if _sampled_sampler.is_valid() and _sampled_dummy.is_valid():
		return true
	var state := RDSamplerState.new()
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.max_lod = 32.0
	var sampler := _rd.sampler_create(state)
	var dummy := _create_sampled_texture(1, 1, PackedByteArray([255, 255, 255, 255]))
	if not sampler.is_valid() or not dummy.is_valid():
		for rid: RID in [sampler, dummy]:
			if rid.is_valid():
				_rd.free_rid(rid)
		return false
	_sampled_sampler = sampler
	_sampled_dummy = dummy
	return true


func _ensure_sampled_rid(key: String, textures: Dictionary) -> RID:
	if key.is_empty() or not textures.has(key):
		return _sampled_dummy
	var entry: Dictionary = textures[key]
	var id := int(entry["id"])
	if not _sampled_tex_rids.has(id):
		var rid := _create_sampled_texture(int(entry["width"]), int(entry["height"]), entry["rgba8"])
		if not rid.is_valid():
			return RID()
		_sampled_tex_rids[id] = rid
	return _sampled_tex_rids[id]


func _sampled_uniform(binding: int, key: String, textures: Dictionary) -> RDUniform:
	if not _ensure_sampled_sampler():
		return null
	var texture := _ensure_sampled_rid(key, textures)
	if not texture.is_valid():
		return null
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.binding = binding
	uniform.add_id(_sampled_sampler)
	uniform.add_id(texture)
	return uniform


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


static func _make_storage_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func begin_frame_batch(aggregate: bool) -> bool:
	return is_ready() and _batch.begin(aggregate)


func finish_frame_batch() -> void:
	if _batch != null: _batch.finish()


func get_batch_stats() -> Dictionary:
	return _batch.snapshot() if _batch != null else {}


func _track_rt(rid: RID, bytes: int) -> RID:
	if rid.is_valid(): _rt_bytes[rid] = bytes
	return rid


func create_rt_buffer(rgba8: PackedByteArray) -> RID:
	return _track_rt(_rd.storage_buffer_create(rgba8.size(), rgba8), rgba8.size())


## Copy a writable target on the GPU before an Overlay group. The caller
## owns the returned buffer and may reuse it at the next group on this pass.
func snapshot_overlay_backdrop(source_rid: RID, width: int, height: int, reuse: RID = RID()) -> Dictionary:
	if not is_ready() or not source_rid.is_valid() or source_rid == reuse or _batch.is_retired(source_rid) or _batch.is_retired(reuse) or width <= 0 or height <= 0 or width > 16384 or height > 16384:
		return {"ok": false, "error": "Invalid Overlay backdrop copy"}
	if not _batch.reserve_upload(0):
		return {"ok": false, "error": "Resident frame command budget exhausted"}
	var byte_count := width * height * 4
	var snapshot := reuse if reuse.is_valid() else _track_rt(_rd.storage_buffer_create(byte_count), byte_count)
	if not snapshot.is_valid():
		return {"ok": false, "error": "Overlay backdrop allocation failed"}
	if _rd.buffer_copy(source_rid, snapshot, 0, 0, byte_count) != OK:
		if not reuse.is_valid(): free_rt_buffer(snapshot)
		return {"ok": false, "error": "Overlay backdrop copy failed"}
	# The RenderingDevice graph relates this copy to previous and following
	# compute lists through the exact source/destination storage RIDs.
	_batch.recorded_copy()
	return {"ok": true, "rid": snapshot}


func readback_rt_buffer(rt_rid: RID) -> PackedByteArray:
	if not rt_rid.is_valid() or _batch.is_retired(rt_rid):
		return PackedByteArray()
	# This is a real CPU observation (including E-mote target materialization).
	if not _batch.readback_boundary(): return PackedByteArray()
	return _rd.buffer_get_data(rt_rid)


func free_rt_buffer(rt_rid: RID) -> void:
	if _rd != null and rt_rid.is_valid():
		var size := int(_rt_bytes.get(rt_rid, -1))
		_rt_bytes.erase(rt_rid)
		_batch.retire(rt_rid, size)


## Storage bindings stay in shader order. A RID is borrowed; a byte array is
## one dispatch-owned upload. The shared command batch retains all successful
## dispatch resources through the next fence; an unrecorded setup failure frees
## only its own temporary uploads.
func _dispatch_compute(shader: RID, pipeline: RID, fb_w: int, fb_h: int, bindings: Array) -> Dictionary:
	if fb_w <= 0 or fb_h <= 0 or not shader.is_valid() or not pipeline.is_valid():
		return {"ok": false, "error": "Invalid compute grid or pipeline"}
	var upload_bytes := 0
	for i in bindings.size():
		var binding: Variant = bindings[i]
		if binding is RID:
			if not binding.is_valid() or _batch.is_retired(binding):
				return {"ok": false, "error": "Missing compute storage buffer"}
		elif binding is RDUniform:
			var ids: Array[RID] = binding.get_ids()
			if binding.binding != i or binding.uniform_type != RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE \
					or ids.size() != 2 or not ids[0].is_valid() or not ids[1].is_valid() \
					or _batch.is_retired(ids[0]) or _batch.is_retired(ids[1]):
				return {"ok": false, "error": "Invalid sampled texture binding"}
		elif not binding is PackedByteArray or binding.is_empty():
			return {"ok": false, "error": "Missing compute upload"}
		else:
			upload_bytes += binding.size()
	if not _batch.reserve_upload(upload_bytes):
		return {"ok": false, "error": "Resident frame command/upload budget exhausted"}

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
			var list := _rd.compute_list_begin()
			_rd.compute_list_bind_compute_pipeline(list, pipeline)
			_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
			_rd.compute_list_dispatch(list, int(ceil(float(fb_w) / 8.0)), int(ceil(float(fb_h) / 8.0)), 1)
			_rd.compute_list_end()
			_batch.recorded_dispatch(uniform_set, uploads, upload_bytes)
			return result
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
	overlay_backdrop: RID = RID()
) -> Dictionary:
	if not is_ready():
		return {"ok": false, "error": "RD backend not initialized"}
	if params_f32.size() != 52:
		return {"ok": false, "error": "Invalid sprite_2d parameter length"}
	var overlay := int(params_f32[32]) == 5
	if overlay and (not overlay_backdrop.is_valid() or overlay_backdrop == target_rid):
		return {"ok": false, "error": "Overlay requires a separate pre-group backdrop"}
	return _dispatch_compute(_sprite_shader, _sprite_pipeline, fb_w, fb_h, [
		target_rid, _ensure_tex_rid(tex_key, textures), _ensure_tex_rid(mask_key, textures), params_f32.to_byte_array(),
		overlay_backdrop if overlay else _dummy_rid,
	])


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
	if params_f32.size() < 24:
		return {"ok": false, "error": "Invalid global wipe parameter length"}
	var page_triangles := int(params_f32[7])
	var wipe_type := int(params_f32[2])
	var is_page := wipe_type == 300 or wipe_type == 301
	if (not is_page and page_triangles != 0) or (is_page and (page_triangles < -1 or page_triangles > (28 if wipe_type == 300 else 56))):
		return {"ok": false, "error": "Invalid page wipe geometry count"}
	if params_f32.size() != 24 + maxi(page_triangles, 0) * 24:
		return {"ok": false, "error": "Invalid global wipe parameter length"}
	if not mask_key.is_empty() and not textures.has(mask_key):
		return {"ok": false, "error": "Declared wipe mask texture is not registered"}
	var uniform := _sampled_uniform(4, mask_key, textures)
	if uniform == null:
		return {"ok": false, "error": "Wipe mask sampled texture creation failed"}
	return _dispatch_compute(_wipe_shader, _wipe_pipeline, fb_w, fb_h, [
		target_rid, under_rid, curr_rid, next_rid, uniform, params_f32.to_byte_array(),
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
	if not tex_key.is_empty() and not textures.has(tex_key):
		return {"ok": false, "error": "Mesh diffuse texture is not registered"}
	var uniform := _sampled_uniform(1, tex_key, textures)
	if uniform == null:
		return {"ok": false, "error": "Mesh sampled texture creation failed"}
	return _dispatch_compute(_mesh3d_shader, _mesh3d_pipeline, fb_w, fb_h, [
		target_rid, uniform, verts_f32.to_byte_array(), params_f32.to_byte_array(),
	])


func invalidate_texture(id: int) -> void:
	for cache: Dictionary in [_tex_rids, _sampled_tex_rids]:
		if cache.has(id):
			free_rt_buffer(cache[id])
			cache.erase(id)


func create_stencil_buffer(fb_w: int, fb_h: int, initial_ref: int) -> RID:
	var count: int = maxi(1, fb_w * fb_h)
	var arr := PackedInt32Array()
	arr.resize(count)
	arr.fill(initial_ref)
	var bytes: PackedByteArray = arr.to_byte_array()
	return create_rt_buffer(bytes)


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
	return _dispatch_compute(_emote_shader, _emote_pipeline, fb_w, fb_h, [
		target_rid, _ensure_tex_rid(tex_key, textures), verts_f32.to_byte_array(), params_f32.to_byte_array(), stencil,
	])


func allocate_resident_target(size: Vector2i) -> RID:
	return _resident.allocate(size) if is_global_graph() else RID()


func accepts_resident_target(target: RID, size: Vector2i, generation: int) -> bool:
	return is_global_graph() and _resident != null and _resident.accepts(target, size, generation)


func resolve_resident_target(source: RID, target: RID, size: Vector2i, generation: int) -> bool:
	return is_global_graph() and not _batch.is_retired(source) and _resident.resolve(
		source, int(_rt_bytes.get(source, -1)), target, size, generation, _batch)


func capture_resident_async(target: RID, generation: int, callback: Callable) -> bool:
	return is_global_graph() and _resident.capture_async(target, generation, callback)


func release_resident_target(target: RID) -> bool:
	return is_global_graph() and _resident.release(target)


func dispose() -> void:
	if _rd == null:
		return
	if _global_graph and not RenderingServer.is_on_render_thread():
		push_error("Resident renderer disposal must run on its render thread")
		return
	finish_frame_batch()
	clear_textures()
	# All normal frame temporaries have already been retired. A global
	# owner also closes any exceptional remaining tracked target here.
	if _global_graph:
		for rid: RID in _rt_bytes.keys(): free_rt_buffer(rid)
	_rt_bytes.clear()
	_batch = null
	if _resident != null:
		_resident.dispose()
		_resident = null
	for rid in [_sampled_dummy, _sampled_sampler, _dummy_rid, _sprite_pipeline, _sprite_shader, _wipe_pipeline, _wipe_shader, _mesh3d_pipeline, _mesh3d_shader, _emote_pipeline, _emote_shader]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_sampled_dummy = RID()
	_sampled_sampler = RID()
	_dummy_rid = RID()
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
	var local := not _global_graph
	_rd = null
	_global_graph = false
	if local: rd_to_free.free()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		# The global device is borrowed, never destroyed by this renderer.
		# Its owning render-thread session must explicitly dispose its RIDs.
		if _global_graph:
			push_error("Resident renderer released without render-thread disposal")
		else:
			# A failed headless init must not call another instance method
			# while this script is being destroyed.
			_rd.free()
