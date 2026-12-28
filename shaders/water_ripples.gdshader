shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform float wetness = 1.0;
uniform float rain_intensity = 0.75;
uniform float daylight = 0.8;
uniform vec3 car_pos = vec3(0.0);
uniform vec2 car_forward = vec2(0.0, -1.0);
uniform float car_speed = 0.0;
uniform vec3 tire_ripples[4];
uniform vec4 ripple_buf[16];
uniform float ripple_time = 0.0;

varying vec3 v_world_pos;
varying vec2 v_puddle_seed;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float value_noise(vec2 p) {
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
	float amp = 0.5;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	for (int i = 0; i < 4; i++) {
		v += amp * value_noise(p);
		p = rot * p * 2.07 + vec2(17.1, 31.7);
		amp *= 0.5;
	}
	return v;
}

// 2x2 neighbor-checked procedural expanding raindrop rings with analytic gradient.
vec2 rain_ripple_layer(vec2 wp, float scale, float speed, float density, float seed_offset) {
	vec2 p = wp * scale;
	vec2 base = floor(p - 0.5);
	vec2 grad = vec2(0.0);

	for (int dy = 0; dy <= 1; dy++) {
		for (int dx = 0; dx <= 1; dx++) {
			vec2 cell = base + vec2(float(dx), float(dy));
			vec2 rnd = hash22(cell + vec2(seed_offset));
			float t_offset = rnd.x * 7.13 + rnd.y * 3.71;
			float cycle = TIME * speed + t_offset;
			float cycle_id = floor(cycle);
			float life = fract(cycle);

			// Vary drop activation per cycle by rain intensity so light rain is sparse.
			float spawn_roll = hash21(cell * 19.3 + vec2(cycle_id * 11.7, seed_offset));
			float active = step(1.0 - clamp(density, 0.0, 1.0), spawn_roll);
			if (active < 0.5) {
				continue;
			}

			vec2 jitter = hash22(cell + vec2(cycle_id * 5.3, seed_offset + 9.1));
			vec2 center = cell + 0.25 + 0.5 * jitter;
			vec2 delta = p - center;
			float dist = length(delta);
			float max_r = 0.62;
			if (dist > max_r) {
				continue;
			}

			float ring_r = life * max_r;
			float dr = dist - ring_r;
			float fade = (1.0 - life) * smoothstep(0.0, 0.07, life) * smoothstep(max_r, max_r * 0.2, dist);
			float env = exp(-abs(dr) * 10.5) * fade;
			// Multi-crest ripple packet (primary crest + trailing capillary waves).
			float wave_slope = (cos(dr * 38.0) + 0.45 * cos(dr * 62.0 - 0.8)) * env;
			grad += (delta / max(dist, 0.008)) * wave_slope;
		}
	}
	return grad;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 center = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_puddle_seed = center.xz * 0.41;
}

void fragment() {
	float wet_vis = smoothstep(0.015, 0.22, wetness);
	if (wet_vis <= 0.001) {
		discard;
	}

	// Organic multi-lobed FBM puddle silhouette in normalized quad space.
	vec2 centered = UV - vec2(0.5);
	vec2 warp = vec2(
		fbm(v_world_pos.xz * 1.15 + v_puddle_seed),
		fbm(v_world_pos.xz * 1.15 + v_puddle_seed + vec2(5.2, 1.3))
	) - 0.5;
	vec2 warped_uv = centered + warp * 0.21;

	float angle = atan(warped_uv.y, warped_uv.x);
	float p_seed = hash21(floor(v_puddle_seed * 12.0));
	float lobes = 0.062 * sin(angle * 2.0 + p_seed * 6.28318)
		+ 0.044 * cos(angle * 3.0 - p_seed * 11.3)
		+ 0.024 * sin(angle * 5.0 + p_seed * 17.9);

	float detail_noise = fbm(v_world_pos.xz * 2.9 + v_puddle_seed * 2.3) - 0.5;
	float micro_crack = fbm(v_world_pos.xz * 7.5 + v_puddle_seed) - 0.5;
	float r = length(warped_uv) + lobes + detail_noise * 0.14 + micro_crack * 0.045;

	float dry_shrink = (1.0 - smoothstep(0.04, 0.72, wetness)) * 0.26;
	float quad_guard = 1.0 - smoothstep(0.38, 0.495, max(abs(centered.x), abs(centered.y)));
	float puddle_mask = (1.0 - smoothstep(0.28, 0.45, r + dry_shrink)) * quad_guard;

	if (puddle_mask <= 0.004) {
		discard;
	}

	// Procedural raindrop ripples (2 layers, crisp expanding rings when raining).
	float dist_cam = length(v_world_pos - INV_VIEW_MATRIX[3].xyz);
	float ripple_dist_fade = 1.0 - smoothstep(18.0, 56.0, dist_cam);
	float rain_drive = clamp(rain_intensity * 0.95 + wetness * 0.08, 0.0, 1.0) * ripple_dist_fade;
	vec2 wp = v_world_pos.xz;
	mat2 rot1 = mat2(vec2(0.7986, -0.6018), vec2(0.6018, 0.7986));

	vec2 g0 = rain_drive > 0.03 ? rain_ripple_layer(wp, 1.65, 0.92, clamp(rain_drive * 0.85, 0.0, 1.0), 1.7) : vec2(0.0);
	vec2 g1 = rain_drive > 0.06 ? transpose(rot1) * rain_ripple_layer(rot1 * wp, 2.65, 1.24, clamp(rain_drive * 0.90, 0.0, 1.0), 13.4) : vec2(0.0);

	// Subtle ambient wind micro-capillary shimmer across puddle surface.
	float wind_w1 = cos(wp.x * 4.3 + wp.y * 1.9 - TIME * 2.1);
	float wind_w2 = sin(wp.x * 2.5 - wp.y * 4.8 + TIME * 1.7);
	vec2 wind_grad = vec2(wind_w1, wind_w2) * (0.006 + 0.009 * rain_drive);

	vec2 total_grad = (g0 * 0.145 + g1 * 0.115) * (0.18 + 0.90 * rain_drive) + wind_grad;

	// Tire V-wake shockwave + contact ripples driven by tire_ripples[4].
	vec2 fwd = normalize(car_forward + vec2(1e-5, 0.0));
	vec2 right_dir = vec2(-fwd.y, fwd.x);
	float speed_norm = clamp(abs(car_speed) / 28.0, 0.0, 1.0);
	float wake_tan = mix(0.58, 0.34, speed_norm);
	float wake_crest = 0.0;

	for (int i = 0; i < 4; i++) {
		float strength = tire_ripples[i].z;
		if (strength <= 0.004) {
			continue;
		}
		vec2 rel = (wp - car_pos.xz) - tire_ripples[i].xy;
		float dist = length(rel);
		if (dist > 6.0) {
			continue;
		}

		// Expanding concentric tire splash ring around the wheel contact point.
		float pulse_wave = cos(dist * 24.0 - TIME * (12.0 + abs(car_speed) * 0.45))
			* exp(-dist * 2.2) * smoothstep(2.4, 0.12, dist);
		vec2 pulse_grad = (rel / max(dist, 0.02)) * pulse_wave * 0.34;

		// Trailing V-wake chevron shockwaves behind each tire.
		float dot_back = dot(rel, -fwd);
		float lat = dot(rel, right_dir);
		float v_dist = abs(lat) - max(dot_back, 0.0) * wake_tan;
		float behind_mask = smoothstep(-0.20, 0.22, dot_back) * exp(-max(dot_back, 0.0) * 0.40);
		float v_env = exp(-abs(v_dist) * 3.8) * behind_mask;
		float v_phase = v_dist * 26.0 - TIME * 14.5;
		float v_wave = (cos(v_phase) + 0.35 * cos(v_phase * 1.8)) * v_env;
		vec2 v_dir = normalize(right_dir * (lat >= 0.0 ? 1.0 : -1.0) - fwd * wake_tan);
		vec2 v_grad = v_dir * v_wave * 0.42;

		total_grad += (pulse_grad + v_grad) * strength;
		wake_crest += clamp(abs(v_wave) + abs(pulse_wave) * 0.5, 0.0, 1.0) * strength;
	}

	// Shared 16-slot ring buffer ripples driven by add_ripple(world_pos, amplitude)
	// Used by both vehicle wheels AND player footsteps on puddles and river ford crossings.
	for (int j = 0; j < 16; j++) {
		vec4 rp = ripple_buf[j];
		float amp = rp.w;
		if (amp <= 0.005) {
			continue;
		}
		float age = ripple_time - rp.z;
		if (age < 0.0 || age > 2.4) {
			continue;
		}
		vec2 d_vec = wp - rp.xy;
		float d_len = length(d_vec);
		float ring_rad = age * 2.35;
		float max_rad = 4.2;
		if (d_len > max_rad) {
			continue;
		}
		float dr = d_len - ring_rad;
		float fade = exp(-age * 1.45) * smoothstep(max_rad, 0.25, d_len) * smoothstep(0.0, 0.04, age);
		float env = exp(-abs(dr) * 6.5) * fade * amp;
		float w_slope = (cos(dr * 22.0) + 0.4 * cos(dr * 36.0)) * env;
		total_grad += (d_vec / max(d_len, 0.02)) * w_slope * 0.36;
		wake_crest += abs(w_slope) * 0.45;
	}

	// Dampen ripples near ultra-shallow feathered edge & clamp gradient to stop white fleck aliasing.
	float edge_damp = smoothstep(0.0, 0.38, puddle_mask);
	total_grad = clamp(total_grad * edge_damp, vec2(-0.18), vec2(0.18));

	vec3 world_n = normalize(vec3(-total_grad.x, 1.0, -total_grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Mirror-glossy standing rain puddle Fresnel reflecting sky, trees, mountains, and car lights.
	float ndotv = clamp(dot(NORMAL, normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 3.2);

	vec3 deep_water = mix(vec3(0.010, 0.016, 0.026), vec3(0.028, 0.040, 0.056), daylight);
	vec3 crest_foam = mix(vec3(0.14, 0.20, 0.28), vec3(0.42, 0.48, 0.56), daylight);
	float froth = clamp(wake_crest * 0.26 + length(g0 + g1) * 0.42, 0.0, 0.36) * edge_damp;

	ALBEDO = mix(deep_water, crest_foam, froth);
	METALLIC = mix(0.24, 0.08, froth);
	ROUGHNESS = mix(0.035, 0.16, froth);
	SPECULAR = mix(0.75, 0.98, fresnel);
	ALPHA = puddle_mask * wet_vis * mix(0.56, 0.88, fresnel);
}
