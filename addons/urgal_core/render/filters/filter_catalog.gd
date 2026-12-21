class_name UrgalFilterCatalog
extends RefCounted

## Built-in catalog of 23 GPU post-processing filter nodes (VN-SR MIT 2X SR,
## Anime4K MIT CNN + auxiliary filters, CAS/Lanczos/Bicubic/Bilinear/Sharp Bilinear/
## Deband/Warm Night) and 5 one-click presets. Zero external downloads required.

const PERF_LIGHT := "light"
const PERF_MEDIUM := "medium"
const PERF_HEAVY := "heavy"

const CAT_SR := "sr"
const CAT_CNN := "cnn"
const CAT_AUX := "aux"
const CAT_SCALE := "scale"

const PRESET_PASSTHROUGH := "passthrough"
const PRESET_PIXEL_SHARP := "pixel_sharp"
const PRESET_CAS_CLEAR := "cas_clear"
const PRESET_ANIME_SR := "anime_sr"
const PRESET_NIGHT_CARE := "night_care"
const PRESET_CUSTOM := "custom"

const SHADER_ROOT := "res://addons/urgal_core/render/filters/shaders/"


static func perf_label(tier: String) -> String:
	match tier:
		PERF_LIGHT:
			return "轻"
		PERF_MEDIUM:
			return "中"
		PERF_HEAVY:
			return "重"
	return "轻"


static func category_label(cat: String) -> String:
	match cat:
		CAT_SR:
			return "2X AI 超分 (VN-SR)"
		CAT_CNN:
			return "Anime4K CNN 线条重建"
		CAT_AUX:
			return "Anime4K 辅助增强"
		CAT_SCALE:
			return "锐化、缩放与护眼"
	return cat


static func all_presets() -> Array[Dictionary]:
	return [
		{
			"id": PRESET_PASSTHROUGH,
			"name": "原版直通",
			"desc": "零开销直通，不额外分配后处理缓冲",
			"perf": PERF_LIGHT,
			"chain": [],
		},
		{
			"id": PRESET_PIXEL_SHARP,
			"name": "像素锐利",
			"desc": "像素艺术与低分辨率文字边缘保护",
			"perf": PERF_LIGHT,
			"chain": [
				{"id": "sharp_bilinear", "enabled": true, "params": {"scale": 2.0, "sharpness": 3.0}},
			],
		},
		{
			"id": PRESET_CAS_CLEAR,
			"name": "CAS 清晰",
			"desc": "对比度自适应锐化，提升画面清晰度",
			"perf": PERF_LIGHT,
			"chain": [
				{"id": "cas", "enabled": true, "params": {"sharpness": 0.55}},
			],
		},
		{
			"id": PRESET_ANIME_SR,
			"name": "二次元超分",
			"desc": "VN-SR C08 2X 超分 + 轻度 CAS",
			"perf": PERF_MEDIUM,
			"chain": [
				{"id": "vnsr_c08", "enabled": true, "params": {}},
				{"id": "cas", "enabled": true, "params": {"sharpness": 0.25}},
			],
		},
		{
			"id": PRESET_NIGHT_CARE,
			"name": "夜间护眼",
			"desc": "暗部去色带 + 暖色低刺激夜间阅读调色",
			"perf": PERF_LIGHT,
			"chain": [
				{"id": "deband", "enabled": true, "params": {"threshold": 0.025, "range": 2.0}},
				{"id": "warm_night", "enabled": true, "params": {"warmth": 0.38, "dim": 0.14}},
			],
		},
	]


static func get_preset(preset_id: String) -> Dictionary:
	for p: Dictionary in all_presets():
		if String(p.get("id", "")) == preset_id:
			return p.duplicate(true)
	return all_presets()[0].duplicate(true)


static func preset_chain(preset_id: String) -> Array[Dictionary]:
	var p := get_preset(preset_id)
	var out: Array[Dictionary] = []
	var raw: Variant = p.get("chain", [])
	if raw is Array:
		for item: Variant in raw:
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


static func all_nodes() -> Array[Dictionary]:
	return [
		# --- 1. True 2X AI Super-Resolution (VN-SR, MIT) ---
		_mpv_node("vnsr_c08", "VN-SR C08 (2X)", CAT_SR, PERF_MEDIUM, 2.0,
			SHADER_ROOT + "vnsr/vnsr-c08-x2.mpv.txt", "轻量级二次元 2X 超分神经网络",
			SHADER_ROOT + "vnsr-mrt/vnsr-c08-x2.mpv.txt", true),
		_mpv_node("vnsr_c12", "VN-SR C12 (2X)", CAT_SR, PERF_HEAVY, 2.0,
			SHADER_ROOT + "vnsr/vnsr-c12-x2.mpv.txt", "均衡质量二次元 2X 超分神经网络",
			SHADER_ROOT + "vnsr-mrt/vnsr-c12-x2.mpv.txt", true),
		_mpv_node("vnsr_c16", "VN-SR C16 (2X)", CAT_SR, PERF_HEAVY, 2.0,
			SHADER_ROOT + "vnsr/vnsr-c16-x2.mpv.txt", "高质量二次元 2X 超分神经网络",
			SHADER_ROOT + "vnsr-mrt/vnsr-c16-x2.mpv.txt", true),

		# --- 2. Anime4K CNN Line Reconstruction (1X, MIT) ---
		_mpv_node("a4k_cnn_s", "Anime4K CNN Fast (S)", CAT_CNN, PERF_LIGHT, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Restore_CNN_S.mpv.txt", "快速 CNN 线条重建与压缩伪影修复"),
		_mpv_node("a4k_cnn_m", "Anime4K CNN Balanced (M)", CAT_CNN, PERF_MEDIUM, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Restore_CNN_M.mpv.txt", "均衡 CNN 线条重建", "", true),
		_mpv_node("a4k_cnn_l", "Anime4K CNN High Quality (L)", CAT_CNN, PERF_HEAVY, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Restore_CNN_L.mpv.txt", "高质量 CNN 线条重建", "", true),
		_mpv_node("a4k_cnn_soft_s", "Anime4K CNN Soft Fast (S)", CAT_CNN, PERF_LIGHT, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Restore_CNN_Soft_S.mpv.txt", "柔和快速 CNN 线条重建，减少过锐"),
		_mpv_node("a4k_cnn_soft_m", "Anime4K CNN Soft Balanced (M)", CAT_CNN, PERF_MEDIUM, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Restore_CNN_Soft_M.mpv.txt", "柔和均衡 CNN 线条重建", "", true),
		_mpv_node("a4k_cnn_soft_l", "Anime4K CNN Soft High Quality (L)", CAT_CNN, PERF_HEAVY, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Restore_CNN_Soft_L.mpv.txt", "柔和高质量 CNN 线条重建", "", true),

		# --- 3. Anime4K Auxiliary Enhancement (1X, MIT) ---
		_mpv_node("a4k_clamp_highlights", "Clamp Highlights", CAT_AUX, PERF_LIGHT, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Clamp_Highlights.mpv.txt", "前置高光钳位，抑制振铃与黑边"),
		_mpv_node("a4k_deblur_dog", "Deblur DoG", CAT_AUX, PERF_LIGHT, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Deblur_DoG.mpv.txt", "高斯差分去模糊"),
		_mpv_node("a4k_denoise_mean", "Bilateral Mean 降噪", CAT_AUX, PERF_LIGHT, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Denoise_Bilateral_Mean.mpv.txt", "双边均值保边降噪"),
		_mpv_node("a4k_denoise_median", "Bilateral Median 降噪", CAT_AUX, PERF_MEDIUM, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Denoise_Bilateral_Median.mpv.txt", "双边中值降噪，去除颗粒噪点"),
		_mpv_node("a4k_denoise_mode", "Bilateral Mode 降噪", CAT_AUX, PERF_MEDIUM, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Denoise_Bilateral_Mode.mpv.txt", "双边众数降噪，平滑大面积色块"),
		_mpv_node("a4k_thin_hq", "Thin Lines HQ", CAT_AUX, PERF_MEDIUM, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Thin_HQ.mpv.txt", "高质量线条细化"),
		_mpv_node("a4k_darken_hq", "Darken Lines HQ", CAT_AUX, PERF_MEDIUM, 1.0,
			SHADER_ROOT + "anime4k/Anime4K_Darken_HQ.mpv.txt", "高质量线条加深"),

		# --- 4. Sharpening, Traditional Scaling & Night Care ---
		_builtin_node("cas", "CAS 对比度锐化", CAT_SCALE, PERF_LIGHT, 1.0,
			"Contrast Adaptive Sharpening 锐化", [
				{"id": "sharpness", "label": "锐化强度", "min": 0.0, "max": 1.0, "default": 0.5, "step": 0.05},
			]),
		_builtin_node("lanczos", "Lanczos 缩放", CAT_SCALE, PERF_MEDIUM, 2.0,
			"Lanczos2 卷积核重采样缩放与防振铃钳位", [
				{"id": "scale", "label": "缩放倍率", "min": 1.0, "max": 2.0, "default": 2.0, "step": 0.25},
				{"id": "anti_ringing", "label": "防振铃强度", "min": 0.0, "max": 1.0, "default": 0.65, "step": 0.05},
			], true),
		_builtin_node("bicubic", "Bicubic 双三次", CAT_SCALE, PERF_LIGHT, 2.0,
			"Mitchell-Netravali 可调 B/C 参数双三次缩放", [
				{"id": "scale", "label": "缩放倍率", "min": 1.0, "max": 2.0, "default": 2.0, "step": 0.25},
				{"id": "param_b", "label": "参数 B", "min": 0.0, "max": 1.0, "default": 0.33, "step": 0.05},
				{"id": "param_c", "label": "参数 C", "min": 0.0, "max": 1.0, "default": 0.33, "step": 0.05},
			], true),
		_builtin_node("bilinear", "Bilinear 双线性", CAT_SCALE, PERF_LIGHT, 2.0,
			"标准双线性平滑缩放", [
				{"id": "scale", "label": "缩放倍率", "min": 1.0, "max": 2.0, "default": 2.0, "step": 0.25},
			], true),
		_builtin_node("sharp_bilinear", "Sharp Bilinear", CAT_SCALE, PERF_LIGHT, 2.0,
			"像素艺术与清晰边缘保护缩放", [
				{"id": "scale", "label": "缩放倍率", "min": 1.0, "max": 2.0, "default": 2.0, "step": 0.25},
				{"id": "sharpness", "label": "锐利度", "min": 1.0, "max": 8.0, "default": 3.0, "step": 0.5},
			], true),
		_builtin_node("deband", "Deband 去色带", CAT_SCALE, PERF_LIGHT, 1.0,
			"平滑渐变色阶断层，消除暗部色带", [
				{"id": "threshold", "label": "去色带阈值", "min": 0.005, "max": 0.08, "default": 0.025, "step": 0.005},
				{"id": "range", "label": "采样半径", "min": 1.0, "max": 4.0, "default": 2.0, "step": 0.5},
			]),
		_builtin_node("warm_night", "Warm Night 夜间护眼", CAT_SCALE, PERF_LIGHT, 1.0,
			"暖色低蓝光与柔和降亮，适合夜间阅读", [
				{"id": "warmth", "label": "暖色强度", "min": 0.0, "max": 1.0, "default": 0.35, "step": 0.05},
				{"id": "dim", "label": "柔光降亮", "min": 0.0, "max": 0.45, "default": 0.12, "step": 0.03},
			]),
	]


static func get_node(node_id: String) -> Dictionary:
	for n: Dictionary in all_nodes():
		if String(n.get("id", "")) == node_id:
			return n.duplicate(true)
	return {}


static func default_params_for(node_id: String) -> Dictionary:
	var n := get_node(node_id)
	var out: Dictionary = {}
	var params: Variant = n.get("params", [])
	if params is Array:
		for p: Variant in params:
			if p is Dictionary:
				out[String(p.get("id", ""))] = float(p.get("default", 0.0))
	return out


static func normalize_chain(raw_chain: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (raw_chain is Array):
		return out
	for item: Variant in raw_chain:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var nid := String(d.get("id", "")).strip_edges()
		if nid.is_empty():
			continue
		var meta := get_node(nid)
		if meta.is_empty():
			continue
		var merged_params := default_params_for(nid)
		var raw_params: Variant = d.get("params", {})
		if raw_params is Dictionary:
			var param_defs: Variant = meta.get("params", [])
			for pdef_var: Variant in (param_defs if param_defs is Array else []):
				if not (pdef_var is Dictionary):
					continue
				var pdef: Dictionary = pdef_var
				var pid := String(pdef.get("id", ""))
				if (raw_params as Dictionary).has(pid):
					var v := float((raw_params as Dictionary)[pid])
					merged_params[pid] = clampf(v, float(pdef.get("min", 0.0)), float(pdef.get("max", 1.0)))
		out.append({
			"id": nid,
			"enabled": bool(d.get("enabled", true)),
			"params": merged_params,
		})
	return out


static func builtin_shader_code(node_id: String) -> String:
	match node_id:
		"cas":
			return _SHADER_CAS
		"lanczos":
			return _SHADER_LANCZOS
		"bicubic":
			return _SHADER_BICUBIC
		"bilinear":
			return _SHADER_BILINEAR
		"sharp_bilinear":
			return _SHADER_SHARP_BILINEAR
		"deband":
			return _SHADER_DEBAND
		"warm_night":
			return _SHADER_WARM_NIGHT
	return ""


static func _mpv_node(
	id: String,
	display_name: String,
	category: String,
	perf: String,
	scale: float,
	shader_path: String,
	desc: String,
	mrt_shader_path := "",
	compute_eligible := false
) -> Dictionary:
	return {
		"id": id,
		"name": display_name,
		"category": category,
		"perf": perf,
		"scale": scale,
		"kind": "mpv_hook",
		"shader_path": shader_path,
		"mrt_shader_path": mrt_shader_path,
		"compute_eligible": compute_eligible,
		"desc": desc,
		"params": [],
	}


static func _builtin_node(
	id: String,
	display_name: String,
	category: String,
	perf: String,
	scale: float,
	desc: String,
	params: Array,
	scale_to_display := false
) -> Dictionary:
	return {
		"id": id,
		"name": display_name,
		"category": category,
		"perf": perf,
		"scale": scale,
		"scale_to_display": scale_to_display,
		"kind": "builtin",
		"shader_path": "",
		"desc": desc,
		"params": params,
	}


const _SHADER_CAS := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_linear, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);
uniform float sharpness = 0.5;

void fragment() {
	vec3 a = texture(u_tex_MAIN, UV + vec2(-1.0, -1.0) * u_pt_MAIN).rgb;
	vec3 b = texture(u_tex_MAIN, UV + vec2( 0.0, -1.0) * u_pt_MAIN).rgb;
	vec3 c = texture(u_tex_MAIN, UV + vec2( 1.0, -1.0) * u_pt_MAIN).rgb;
	vec3 d = texture(u_tex_MAIN, UV + vec2(-1.0,  0.0) * u_pt_MAIN).rgb;
	vec3 e = texture(u_tex_MAIN, UV).rgb;
	vec3 f = texture(u_tex_MAIN, UV + vec2( 1.0,  0.0) * u_pt_MAIN).rgb;
	vec3 g = texture(u_tex_MAIN, UV + vec2(-1.0,  1.0) * u_pt_MAIN).rgb;
	vec3 h = texture(u_tex_MAIN, UV + vec2( 0.0,  1.0) * u_pt_MAIN).rgb;
	vec3 i = texture(u_tex_MAIN, UV + vec2( 1.0,  1.0) * u_pt_MAIN).rgb;

	vec3 mn = min(min(min(d, e), min(f, b)), h);
	vec3 mn2 = min(mn, min(min(a, c), min(g, i)));
	mn += mn2;
	vec3 mx = max(max(max(d, e), max(f, b)), h);
	vec3 mx2 = max(mx, max(max(a, c), max(g, i)));
	mx += mx2;

	vec3 rcp_m = 1.0 / max(mx, vec3(1e-5));
	vec3 amp = clamp(min(mn, 2.0 - mx) * rcp_m, vec3(0.0), vec3(1.0));
	amp = sqrt(amp);
	float peak = -1.0 / mix(8.0, 5.0, clamp(sharpness, 0.0, 1.0));
	vec3 w = amp * peak;
	vec3 rcp_w = 1.0 / (1.0 + 4.0 * w);
	vec3 out_rgb = clamp(((b + d + f + h) * w + e) * rcp_w, vec3(0.0), vec3(1.0));
	COLOR = vec4(out_rgb, 1.0);
}
"""

const _SHADER_LANCZOS := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_nearest, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);
uniform float anti_ringing = 0.65;

const float PI_VAL = 3.14159265359;

float lanczos2(float x) {
	float ax = abs(x);
	if (ax < 1e-4) {
		return 1.0;
	}
	if (ax >= 2.0) {
		return 0.0;
	}
	float px = PI_VAL * ax;
	return (sin(px) / px) * (sin(px * 0.5) / (px * 0.5));
}

void fragment() {
	vec2 pos = UV * u_size_MAIN - vec2(0.5);
	vec2 base = floor(pos);
	vec2 f = pos - base;
	vec3 sum = vec3(0.0);
	float wsum = 0.0;
	vec3 min_c = vec3(1.0);
	vec3 max_c = vec3(0.0);

	for (int y = -1; y <= 2; y++) {
		float wy = lanczos2(float(y) - f.y);
		for (int x = -1; x <= 2; x++) {
			float wx = lanczos2(float(x) - f.x);
			float w = wx * wy;
			vec2 sp = (base + vec2(float(x), float(y)) + vec2(0.5)) * u_pt_MAIN;
			vec3 c = texture(u_tex_MAIN, clamp(sp, vec2(0.0), vec2(1.0))).rgb;
			sum += c * w;
			wsum += w;
			if (x >= 0 && x <= 1 && y >= 0 && y <= 1) {
				min_c = min(min_c, c);
				max_c = max(max_c, c);
			}
		}
	}
	vec3 res = sum / max(wsum, 1e-5);
	vec3 clamped = clamp(res, min_c, max_c);
	COLOR = vec4(clamp(mix(res, clamped, clamp(anti_ringing, 0.0, 1.0)), vec3(0.0), vec3(1.0)), 1.0);
}
"""

const _SHADER_BICUBIC := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_nearest, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);
uniform float param_b = 0.33;
uniform float param_c = 0.33;

float mitchell(float x, float b, float c) {
	float ax = abs(x);
	float ax2 = ax * ax;
	float ax3 = ax2 * ax;
	if (ax < 1.0) {
		return ((12.0 - 9.0 * b - 6.0 * c) * ax3 + (-18.0 + 12.0 * b + 6.0 * c) * ax2 + (6.0 - 2.0 * b)) / 6.0;
	}
	if (ax < 2.0) {
		return ((-b - 6.0 * c) * ax3 + (6.0 * b + 30.0 * c) * ax2 + (-12.0 * b - 48.0 * c) * ax + (8.0 * b + 24.0 * c)) / 6.0;
	}
	return 0.0;
}

void fragment() {
	vec2 pos = UV * u_size_MAIN - vec2(0.5);
	vec2 base = floor(pos);
	vec2 f = pos - base;
	vec3 sum = vec3(0.0);
	float wsum = 0.0;
	for (int y = -1; y <= 2; y++) {
		float wy = mitchell(float(y) - f.y, param_b, param_c);
		for (int x = -1; x <= 2; x++) {
			float wx = mitchell(float(x) - f.x, param_b, param_c);
			float w = wx * wy;
			vec2 sp = (base + vec2(float(x), float(y)) + vec2(0.5)) * u_pt_MAIN;
			sum += texture(u_tex_MAIN, clamp(sp, vec2(0.0), vec2(1.0))).rgb * w;
			wsum += w;
		}
	}
	COLOR = vec4(clamp(sum / max(wsum, 1e-5), vec3(0.0), vec3(1.0)), 1.0);
}
"""

const _SHADER_BILINEAR := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_linear, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);

void fragment() {
	COLOR = vec4(texture(u_tex_MAIN, UV).rgb, 1.0);
}
"""

const _SHADER_SHARP_BILINEAR := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_linear, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);
uniform float sharpness = 3.0;

void fragment() {
	vec2 texel = UV * u_size_MAIN - vec2(0.5);
	vec2 fl = floor(texel);
	vec2 fr = fract(texel);
	float s = clamp(sharpness, 1.0, 8.0);
	vec2 region = clamp((fr - vec2(0.5)) * s + vec2(0.5), vec2(0.0), vec2(1.0));
	vec2 uv_sharp = (fl + region + vec2(0.5)) * u_pt_MAIN;
	COLOR = vec4(texture(u_tex_MAIN, clamp(uv_sharp, vec2(0.0), vec2(1.0))).rgb, 1.0);
}
"""

const _SHADER_DEBAND := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_linear, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);
uniform float threshold = 0.025;
uniform float range = 2.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec3 orig = texture(u_tex_MAIN, UV).rgb;
	float h = hash12(UV * u_size_MAIN);
	float angle = h * 6.2831853;
	float rad = (0.5 + 0.5 * hash12(UV * u_size_MAIN + vec2(17.3, 9.1))) * range;
	vec2 dir = vec2(cos(angle), sin(angle)) * rad * u_pt_MAIN;
	vec2 ortho = vec2(-dir.y, dir.x);

	vec3 s1 = texture(u_tex_MAIN, clamp(UV + dir, vec2(0.0), vec2(1.0))).rgb;
	vec3 s2 = texture(u_tex_MAIN, clamp(UV - dir, vec2(0.0), vec2(1.0))).rgb;
	vec3 s3 = texture(u_tex_MAIN, clamp(UV + ortho, vec2(0.0), vec2(1.0))).rgb;
	vec3 s4 = texture(u_tex_MAIN, clamp(UV - ortho, vec2(0.0), vec2(1.0))).rgb;

	vec3 avg = 0.25 * (s1 + s2 + s3 + s4);
	vec3 diff = abs(orig - avg);
	float mx = max(diff.r, max(diff.g, diff.b));
	float w = 1.0 - smoothstep(threshold * 0.5, threshold, mx);
	vec3 out_rgb = mix(orig, avg, w);
	// Subtle triangular dither to prevent 8-bit quantization banding.
	float dither = (h - 0.5) / 255.0;
	COLOR = vec4(clamp(out_rgb + vec3(dither), vec3(0.0), vec3(1.0)), 1.0);
}
"""

const _SHADER_WARM_NIGHT := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D u_tex_MAIN : filter_linear, repeat_disable;
uniform vec2 u_size_MAIN = vec2(1280.0, 720.0);
uniform vec2 u_pt_MAIN = vec2(0.00078125, 0.00138889);
uniform float warmth = 0.35;
uniform float dim = 0.12;

void fragment() {
	vec3 c = texture(u_tex_MAIN, UV).rgb;
	float w = clamp(warmth, 0.0, 1.0);
	vec3 tint = mix(vec3(1.0, 1.0, 1.0), vec3(1.0, 0.87, 0.68), w);
	float gain = 1.0 - clamp(dim, 0.0, 0.5);
	vec3 res = c * tint * gain;
	COLOR = vec4(clamp(res, vec3(0.0), vec3(1.0)), 1.0);
}
"""
