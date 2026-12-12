shader_type canvas_item;
render_mode unshaded;
uniform sampler2D group_buffer : hint_screen_texture, repeat_disable, filter_nearest;
uniform sampler2D alpha_image : repeat_disable, filter_nearest;
uniform vec2 extent = vec2(1.0);
uniform float mask_range = 8.0;
uniform float mask_blend = 0.0;
varying vec2 group_pixel;
void vertex() {
	group_pixel = VERTEX;
}
void fragment() {
	vec4 group_color = textureLod(group_buffer, SCREEN_UV, 0.0);
	if (group_color.a > 0.0001) {
		group_color.rgb /= group_color.a;
	}
	vec2 mask_uv = group_pixel / extent;
	if (any(lessThan(mask_uv, vec2(0.0))) || any(greaterThanEqual(mask_uv, vec2(1.0)))) {
		COLOR = vec4(0.0);
	} else {
		float mask_value = texture(alpha_image, mask_uv).r * 255.0;
		float alpha_base = 256.0 - (mask_range * 256.0 + 256.0) * clamp(mask_blend, 0.0, 256.0) / 256.0;
		float mask_factor = clamp(floor(mask_value * mask_range + 0.5) + alpha_base, 0.0, 255.0) / 255.0;
		COLOR *= vec4(group_color.rgb, group_color.a * mask_factor);
	}
}
