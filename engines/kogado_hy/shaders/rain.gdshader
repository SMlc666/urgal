shader_type canvas_item;

// Kogado Sreffect Rain Shader (640x480, 240px additive streaks +0x20, density=(intensity*64+64)/5)
uniform float time_sec : hint_range(0.0, 10000.0) = 0.0;
uniform float intensity : hint_range(0.0, 255.0) = 128.0;
uniform float slant : hint_range(-0.4, 0.4) = -0.08;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = UV;
	float density = (intensity * 64.0 + 64.0) / 5.0;
	float cols = clamp(density * 0.18, 12.0, 160.0);
	vec2 g = vec2(uv.x + uv.y * slant, uv.y);
	float col_id = floor(g.x * cols);
	float speed = 1.6 + hash12(vec2(col_id, 3.1)) * 1.4;
	float y_scroll = fract(g.y * 2.0 - time_sec * speed + hash12(vec2(col_id, 7.7)));
	float x_local = fract(g.x * cols);
	float streak = smoothstep(0.50, 0.45, abs(x_local - 0.5)) * smoothstep(0.0, 0.15, y_scroll) * smoothstep(0.65, 0.15, y_scroll);
	float add_val = (32.0 / 255.0) * streak * clamp(intensity / 128.0, 0.0, 1.5);
	COLOR = vec4(vec3(0.85, 0.92, 1.0), add_val);
}
