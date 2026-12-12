shader_type canvas_item;

// Unified cross-engine blend shader for UrgalLayerCompositor
// blend_mode: 0=Normal, 1=Additive, 2=Multiply, 3=Screen
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform int blend_mode : hint_range(0, 3) = 0;
uniform float opacity : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	vec4 src = texture(TEXTURE, UV);
	vec4 dst = texture(screen_tex, SCREEN_UV);
	vec3 rgb = src.rgb;
	if (blend_mode == 1) {
		rgb = clamp(dst.rgb + src.rgb * src.a, vec3(0.0), vec3(1.0));
		COLOR = vec4(rgb, opacity);
	} else if (blend_mode == 2) {
		rgb = mix(dst.rgb, dst.rgb * src.rgb, src.a * opacity);
		COLOR = vec4(rgb, 1.0);
	} else if (blend_mode == 3) {
		vec3 scr = vec3(1.0) - (vec3(1.0) - dst.rgb) * (vec3(1.0) - src.rgb);
		rgb = mix(dst.rgb, scr, src.a * opacity);
		COLOR = vec4(rgb, 1.0);
	} else {
		COLOR = vec4(src.rgb, src.a * opacity);
	}
}
