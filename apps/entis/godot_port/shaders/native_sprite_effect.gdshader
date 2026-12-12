shader_type canvas_item;

#include "res://shaders/native_tone_transfer.gdshaderinc"

uniform vec2 repeat_scale = vec2(1.0, 1.0);
uniform vec2 scroll_uv = vec2(0.0, 0.0);
uniform int effect_mode = 0;
uniform int blend_degree = 0;
uniform int raster_degree = 0;
uniform float raster_shaking_width = 0.0;
uniform float raster_mesh_size = 1.0;
uniform float raster_frequency = 0.0;
uniform bool raster_transition = false;
uniform sampler2D alpha_mask_texture;
uniform bool alpha_mask_ready = false;
uniform float alpha_mask_range = 256.0;
uniform float alpha_mask_blend = 0.0;
uniform sampler2D shading_level_0;
uniform sampler2D shading_level_1;
uniform sampler2D shading_level_2;
uniform sampler2D shading_level_3;
uniform sampler2D shading_level_4;
uniform bool shading_levels_ready = false;
varying vec4 canvas_modulation;
void vertex() {
	canvas_modulation = COLOR;
}
void fragment() {
	vec2 uv = UV;
	if (effect_mode == 1) uv = fract(UV * repeat_scale + scroll_uv);
	if (effect_mode == 6) {
		float degree = float(raster_degree);
		float amplitude = raster_shaking_width;
		if (degree < 256.0) amplitude *= degree / 256.0;
		float source_y = UV.y / TEXTURE_PIXEL_SIZE.y;
		float phase = 3.14159265 * raster_frequency * degree / 256.0;
		float wavelength = 3.14159265 / max(1.0, raster_mesh_size);
		float shift = round(amplitude * sin(source_y * wavelength + phase));
		float source_width = 1.0 / TEXTURE_PIXEL_SIZE.x;
		uv.x = UV.x * (1.0 + 2.0 * raster_shaking_width / source_width)
			- raster_shaking_width / source_width - shift / source_width;
	}
	if (effect_mode == 7) {
		vec2 source_size = 1.0 / TEXTURE_PIXEL_SIZE;
		vec2 grid_count = ceil(source_size / max(vec2(raster_mesh_size), vec2(1.0)));
		vec2 grid_pos = UV * grid_count;
		vec2 radial = grid_pos - grid_count * 0.5;
		float distance_to_center = length(radial);
		float wave_front = float(raster_degree) / 256.0 * raster_frequency;
		if (distance_to_center > 0.0 && distance_to_center <= wave_front) {
			float displacement = sin((wave_front - distance_to_center) * 0.78539816339) * raster_shaking_width;
			if (displacement < 0.0 && (UV.x <= 0.0 || UV.y <= 0.0 || UV.x >= 1.0 || UV.y >= 1.0)) displacement = 0.0;
			uv -= normalize(radial) * displacement / max(grid_count, vec2(1.0));
		}
	}
	vec4 sampled = texture(TEXTURE, uv);
	float transition_opacity = 1.0;
	if ((effect_mode == 8 || effect_mode == 9) && shading_levels_ready) {
		int shade_degree = clamp(blend_degree, 0, 256);
		int shade_index = min(shade_degree >> 6, 3);
		float shade_mix = float(shade_degree & 63) / 63.0;
		if (shade_degree >= 256) shade_mix = 1.0;
		vec4 shade_a = texture(shading_level_0, UV);
		vec4 shade_b = texture(shading_level_1, UV);
		if (shade_index == 1) { shade_a = texture(shading_level_1, UV); shade_b = texture(shading_level_2, UV); }
		else if (shade_index == 2) { shade_a = texture(shading_level_2, UV); shade_b = texture(shading_level_3, UV); }
		else if (shade_index == 3) { shade_a = texture(shading_level_3, UV); shade_b = texture(shading_level_4, UV); }
		sampled = mix(shade_a, shade_b, shade_mix);
		if (effect_mode == 9) sampled.rgb = mix(sampled.rgb, vec3(1.0), pow(float(shade_degree) / 256.0, 2.0));
		if (raster_transition) transition_opacity = 1.0 - pow(float(shade_degree) / 256.0, 2.0);
	}
	if ((effect_mode == 6 || effect_mode == 7) && raster_transition) {
		float transition_alpha = clamp(float(raster_degree) / 256.0, 0.0, 1.0);
		transition_opacity = 1.0 - transition_alpha * transition_alpha;
	}
	vec3 channels = floor(sampled.rgb * 255.0 + vec3(0.5));
	int degree = clamp(blend_degree, 0, 256);
	if (effect_mode == 2 && degree > 0) {
		channels = vec3(float(degree - 1)) + floor(channels * float(256 - degree) / 256.0);
	} else if (effect_mode == 3) {
		channels = min(channels + vec3(float(degree)), vec3(255.0));
	} else if (effect_mode == 4) {
		channels = floor(channels * float(256 - degree) / 256.0);
	} else if (effect_mode == 5) {
		channels = max(channels - vec3(float(degree)), vec3(0.0));
	}
	// Tone operates on the selected/effected color. Reveal alpha is coverage,
	// not a LUT input: a non-identity tone alpha table must not re-opaque a fade.
	vec4 output_color = entis_tone_transfer(vec4(clamp(channels / 255.0, vec3(0.0), vec3(1.0)), sampled.a));
	output_color.a *= transition_opacity;
	if (alpha_mask_ready && alpha_mask_range < 256.0) {
		float mask_value = texture(alpha_mask_texture, UV).r * 255.0;
		float alpha_base = 256.0 - (alpha_mask_range * 256.0 + 256.0) * clamp(alpha_mask_blend, 0.0, 256.0) / 256.0;
		float mask_factor = clamp(floor(mask_value * alpha_mask_range + 0.5) + alpha_base, 0.0, 255.0) / 255.0;
		output_color.a *= mask_factor;
	}
	COLOR = output_color * canvas_modulation;
}
