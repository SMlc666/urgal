shader_type canvas_item;

// Kogado Sreffect Halo Shader (5-ring atmospheric bloom matching 240,84,366,160,292 / alpha 0,32,43,64,128)
uniform float strength : hint_range(0.0, 1.0) = 0.5;
uniform float pulse : hint_range(0.0, 6.28318) = 0.0;

void fragment() {
	vec2 p = (UV - vec2(0.5, 0.45)) * vec2(640.0 / 480.0, 1.0);
	float r = length(p);
	float ring1 = exp(-pow((r - 0.175) * 14.0, 2.0)) * (32.0 / 255.0);
	float ring2 = exp(-pow((r - 0.333) * 12.0, 2.0)) * (43.0 / 255.0);
	float ring3 = exp(-pow((r - 0.500) * 10.0, 2.0)) * (64.0 / 255.0);
	float ring4 = exp(-pow((r - 0.608) * 9.0, 2.0)) * (128.0 / 255.0);
	float glow = (ring1 + ring2 + ring3 + ring4) * strength * (0.85 + 0.15 * sin(pulse));
	COLOR = vec4(1.0, 0.96, 0.88, clamp(glow, 0.0, 0.85));
}
