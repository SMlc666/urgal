shader_type canvas_item;

#include "res://shaders/native_tone_transfer.gdshaderinc"

uniform sampler2D alpha_mask_texture;
uniform bool alpha_mask_ready = false;
uniform float alpha_mask_range = 256.0;
uniform float alpha_mask_blend = 0.0;
uniform bool sprite_tile_image = false;
uniform vec2 sprite_repeat_scale = vec2(1.0, 1.0);
uniform vec2 sprite_scroll_uv = vec2(0.0, 0.0);

varying vec4 canvas_color;

void vertex() {
	canvas_color = COLOR;
}

void fragment() {
	vec2 source_uv = UV;
	if (sprite_tile_image) source_uv = fract(UV * sprite_repeat_scale + sprite_scroll_uv);
	vec4 c = texture(TEXTURE, source_uv);
	c = entis_tone_transfer(c);
	if (alpha_mask_ready && alpha_mask_range > 0.0 && alpha_mask_range < 256.0) {
		float mask_value = texture(alpha_mask_texture, UV).r * 255.0;
		float alpha_base = 256.0 - (alpha_mask_range * 256.0 + 256.0) * clamp(alpha_mask_blend, 0.0, 256.0) / 256.0;
		float mask_factor = clamp(floor(mask_value * alpha_mask_range + 0.5) + alpha_base, 0.0, 255.0) / 255.0;
		c.a *= mask_factor;
	}
	COLOR = c * canvas_color;
}
