shader_type spatial;
uniform sampler2D forest_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wetness = 0.4;

varying vec3 wp;
varying vec3 wn;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.53);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.52;
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.06 + vec2(11.3, 7.1);
		a *= 0.5;
	}
	return v;
}

vec3 tri(sampler2D tex, vec3 p, vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	w /= max(dot(w, vec3(1.0)), 0.0001);
	return texture(tex, p.zy).rgb * w.x + texture(tex, p.xz).rgb * w.y + texture(tex, p.xy).rgb * w.z;
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	float macro_n = fbm(wp.xz * 0.018);
	float mid_n = fbm(wp.xz * 0.065 + vec2(4.2, 9.7));
	float detail_n = fbm(wp.xz * 0.24 - vec2(1.7, 5.3));

	float flat_mask = clamp(abs(wn.y), 0.0, 1.0);
	float slope_rock = 1.0 - smoothstep(0.60, 0.84, flat_mask);
	float height_rock = smoothstep(28.0 + macro_n * 12.0, 58.0 + macro_n * 14.0, wp.y);
	float rock = clamp(max(height_rock * 0.88, slope_rock), 0.0, 1.0);

	// Rich multi-tone alpine forest floor & emerald meadow variation
	vec3 forest_raw = tri(forest_tex, wp / 10.5, wn);
	vec3 pine_floor = vec3(0.14, 0.22, 0.11);
	vec3 emerald_moss = vec3(0.24, 0.44, 0.17);
	vec3 meadow_gold = vec3(0.38, 0.46, 0.20);
	vec3 grass_tint = mix(mix(pine_floor, emerald_moss, smoothstep(0.22, 0.72, mid_n)), meadow_gold, smoothstep(0.55, 0.90, macro_n) * 0.55);
	vec3 lush_floor = forest_raw * mix(0.75, 1.38, detail_n) * grass_tint * 1.65;

	// Layered granite cliff rock with sedimentary horizontal strata bands
	vec3 rock_raw = tri(rock_tex, wp / 9.2, wn);
	float strata = 0.82 + 0.18 * sin(wp.y * 0.42 + macro_n * 4.5);
	vec3 dark_slate = vec3(0.24, 0.27, 0.30);
	vec3 alpine_granite = vec3(0.48, 0.50, 0.49);
	vec3 granite = rock_raw * mix(dark_slate, alpine_granite, mid_n) * strata;

	// High-altitude snow caps clinging naturally to ledges and mountain ridges
	float snow_elev = smoothstep(42.0 + macro_n * 16.0, 68.0 + macro_n * 14.0, wp.y);
	float snow_slope = smoothstep(0.44, 0.76, flat_mask + detail_n * 0.12);
	float snow = clamp(snow_elev * snow_slope * (1.0 - wetness * 0.12), 0.0, 1.0);
	vec3 snow_col = mix(vec3(0.72, 0.80, 0.90), vec3(0.92, 0.95, 0.98), detail_n);

	vec3 c = mix(lush_floor, granite, rock);
	c = mix(c, snow_col, snow);

	float wet_dark = mix(1.0, 0.68, wetness);
	float variation = 0.86 + 0.24 * macro_n;
	ALBEDO = c * variation * wet_dark;
	ROUGHNESS = mix(mix(0.94, 0.66, wetness), mix(0.84, 0.46, wetness), rock * 0.75);
	ROUGHNESS = mix(ROUGHNESS, 0.62, snow);
	NORMAL_MAP = texture(normal_tex, wp.xz / 10.5).rgb;
	NORMAL_MAP_DEPTH = mix(mix(0.95, 0.68, rock), 0.35, snow);
}
