// Shared tone transfer on a straight RGBA sample, not surface coverage.
uniform int filter_mode = 0; // fallback filter presets
uniform float intensity : hint_range(0.0, 1.0) = 1.0;
uniform bool use_tone_lut = false;
uniform sampler2D tone_lut : filter_nearest;
uniform int tone_flags = 0;

float tone_coord(float value) {
	return (floor(clamp(value, 0.0, 1.0) * 255.0 + 0.5) + 0.5) / 256.0;
}

vec4 entis_tone_transfer(vec4 c) {
	if (use_tone_lut) {
		if ((tone_flags & 8) != 0) {
			float gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));
			c.rgb = vec3(gray);
		} else if ((tone_flags & 4) != 0) {
				// Match EntisGLS eglRGBtoYUV/eglYUVtoRGB byte coefficients.
				float y = (c.r * 75.0 + c.g * 149.0 + c.b * 32.0) / 256.0;
				float u = (c.r * -43.0 + c.g * -85.0 + c.b * 128.0) / 256.0 + 0.5;
				float v = (c.r * 121.0 + c.g * -100.0 + c.b * -21.0) / 256.0 + 0.5;
				// eglApplyToneTable receives blue, green, red tables. In YUV storage,
				// byte 0 is Y, byte 1 is U and byte 2 is V.
				y = texture(tone_lut, vec2(tone_coord(y), 0.5)).b;
				u = texture(tone_lut, vec2(tone_coord(u), 0.5)).g - 0.5;
				v = texture(tone_lut, vec2(tone_coord(v), 0.5)).r - 0.5;
				c.rgb = clamp(vec3(
					y + 1.5 * v,
					y - 0.375 * u - 0.75 * v,
					y + 1.75 * u), 0.0, 1.0);
		} else {
			c.r = texture(tone_lut, vec2(tone_coord(c.r), 0.5)).r;
			c.g = texture(tone_lut, vec2(tone_coord(c.g), 0.5)).g;
			c.b = texture(tone_lut, vec2(tone_coord(c.b), 0.5)).b;
		}
		c.a = texture(tone_lut, vec2(tone_coord(c.a), 0.5)).a;
		if ((tone_flags & 2) != 0) c.rgb *= c.a;
	} else if (filter_mode == 1) { // SEPIA
		float gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));
		vec3 sepia = vec3(gray * 1.2, gray * 0.95, gray * 0.7);
		c.rgb = mix(c.rgb, clamp(sepia, 0.0, 1.0), intensity);
	} else if (filter_mode == 2) { // MONO
		float gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));
		c.rgb = mix(c.rgb, vec3(gray), intensity);
	} else if (filter_mode == 3) { // NEGATIVE
		vec3 neg = vec3(1.0) - c.rgb;
		c.rgb = mix(c.rgb, neg, intensity);
	}
	return c;
}
