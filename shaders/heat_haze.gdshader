shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

uniform vec2 exhaust_uv = vec2(0.5, 0.65);
uniform vec2 hood_uv = vec2(0.5, 0.52);
uniform float exhaust_strength = 0.0;
uniform float hood_strength = 0.0;
uniform float time_val = 0.0;
uniform float aspect = 1.7778;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.55;
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	for (int i = 0; i < 3; i++) {
		v += amp * (vnoise(p) - 0.5);
		p = rot * p * 2.05 + vec2(1.7, 9.2);
		amp *= 0.5;
	}
	return v;
}

float plume_cone_mask(
	vec2 uv,
	vec2 origin,
	float height,
	float base_radius,
	float top_radius,
	float sway_amp,
	float scroll_phase
) {
	vec2 d = uv - origin;
	float rise = -d.y;
	if (rise < 0.0 || rise > height) {
		return 0.0;
	}

	float h = clamp(rise / height, 0.0, 1.0);
	float sway = sin(rise * 28.0 + scroll_phase) * sway_amp * h;
	float dx = d.x * aspect - sway;
	float radius = mix(base_radius, top_radius, pow(h, 0.78));

	if (abs(dx) >= radius) {
		return 0.0;
	}

	float vert_in = smoothstep(0.0, 0.016, rise);
	float vert_out = 1.0 - smoothstep(height * 0.30, height, rise);
	float radial = 1.0 - smoothstep(radius * 0.18, radius, abs(dx));
	return vert_in * vert_out * radial * radial;
}

vec2 compute_plume_offset(
	vec2 uv,
	vec2 origin,
	float strength,
	float height,
	float base_radius,
	float top_radius,
	float sway_amp,
	float rise_speed,
	float freq_scale,
	vec2 seed_offset
) {
	if (strength <= 0.0005) {
		return vec2(0.0);
	}

	float mask = plume_cone_mask(
		uv,
		origin,
		height,
		base_radius,
		top_radius,
		sway_amp,
		time_val * rise_speed * 2.2 + seed_offset.x
	);
	if (mask <= 0.0001) {
		return vec2(0.0);
	}

	vec2 rel = uv - origin;
	vec2 noise_p = vec2(rel.x * aspect, rel.y) * freq_scale + seed_offset;
	noise_p.y += time_val * rise_speed;

	float n1 = fbm(noise_p);
	float n2 = fbm(noise_p * 1.45 + vec2(4.3, time_val * rise_speed * 0.65));

	float wave_x = sin(rel.y * 92.0 + time_val * 13.5 + n1 * 7.0) * 0.42 + n1 * 1.25;
	float wave_y = cos(rel.x * aspect * 76.0 + rel.y * 58.0 + time_val * 10.5 + n2 * 6.0) * 0.22 + n2 * 0.70;

	vec2 amp = vec2(0.0085 / max(aspect, 0.5), 0.0095) * strength * mask;
	return vec2(wave_x, wave_y) * amp;
}

void fragment() {
	vec2 offset = vec2(0.0);

	offset += compute_plume_offset(
		SCREEN_UV,
		exhaust_uv,
		exhaust_strength,
		0.042,
		0.018,
		0.048,
		0.003,
		4.8,
		26.0,
		vec2(1.3, 2.7)
	);

	offset += compute_plume_offset(
		SCREEN_UV,
		hood_uv,
		hood_strength,
		0.23,
		0.038,
		0.130,
		0.009,
		6.2,
		22.0,
		vec2(8.1, 5.4)
	);

	if (dot(offset, offset) <= 1e-10) {
		COLOR = vec4(textureLod(screen_tex, SCREEN_UV, 0.0).rgb, 1.0);
	} else {
		vec2 sample_uv = clamp(SCREEN_UV + offset, vec2(0.001), vec2(0.999));
		COLOR = vec4(textureLod(screen_tex, sample_uv, 0.0).rgb, 1.0);
	}
}
