shader_type canvas_item;

// Kogado Sreffect Ripple Shader (center 320x240, radial sine displacement)
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float phase : hint_range(0.0, 628.0) = 0.0;
uniform float amplitude : hint_range(0.0, 0.05) = 0.012;
uniform float frequency : hint_range(4.0, 80.0) = 28.0;

void fragment() {
	vec2 center = vec2(0.5, 0.5);
	vec2 d = SCREEN_UV - center;
	float r = length(d * vec2(640.0 / 480.0, 1.0));
	float wave = sin(r * frequency - phase) * amplitude * exp(-r * 2.2);
	vec2 dir = r > 0.0001 ? normalize(d) : vec2(0.0);
	COLOR = texture(screen_tex, SCREEN_UV + dir * wave);
}
