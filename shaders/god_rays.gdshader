shader_type canvas_item;
render_mode unshaded, blend_add;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform vec2 sun_uv = vec2(0.5, 0.25);
uniform vec3 ray_color = vec3(1.0, 0.92, 0.80);
uniform float intensity = 0.0;
uniform float diffusion = 0.0;
uniform float sky_threshold = 0.28;
uniform float time = 0.0;

const int NUM_SAMPLES = 16;

void fragment() {
	if (intensity <= 0.001) {
		COLOR = vec4(0.0);
	} else {
		float aspect = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 1e-6);
		vec2 aspect_scale = vec2(aspect, 1.0);
		vec2 delta_uv = sun_uv - SCREEN_UV;
		vec2 delta_asp = delta_uv * aspect_scale;
		float dist_asp = length(delta_asp);

		if (dist_asp > 1.85) {
			COLOR = vec4(0.0);
		} else {
			vec2 pixel_pos = SCREEN_UV / max(SCREEN_PIXEL_SIZE, vec2(1e-6));
			float jitter = fract(52.9829189 * fract(dot(pixel_pos, vec2(0.06711056, 0.00583715))));

			float max_march = mix(0.75, 0.95, diffusion);
			float march_asp = min(dist_asp, max_march);
			vec2 march_uv = delta_uv * (march_asp / max(dist_asp, 0.0001));

			float decay = mix(0.92, 0.96, diffusion);
			float accum = 0.0;
			float weight_sum = 0.0;
			float step_weight = 1.0;

			for (int i = 0; i < NUM_SAMPLES; i++) {
				float t = (float(i) + jitter) / float(NUM_SAMPLES);
				vec2 sample_uv = SCREEN_UV + march_uv * t;
				vec2 in_bounds = step(vec2(0.002), sample_uv) * step(sample_uv, vec2(0.998));
				float bounds_mask = in_bounds.x * in_bounds.y;

				vec3 col = texture(screen_tex, clamp(sample_uv, vec2(0.002), vec2(0.998))).rgb;
				float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
				float bright = smoothstep(sky_threshold, sky_threshold + 0.42, lum) * min(lum, 1.35);

				accum += bright * step_weight * bounds_mask;
				weight_sum += step_weight;
				step_weight *= decay;
			}

			float avg_ray = accum / max(weight_sum, 0.0001);

			vec2 from_sun_asp = -delta_asp;
			float angle = atan(from_sun_asp.y, from_sun_asp.x);
			float wave_a = sin(angle * 11.0 + time * 0.20 + sin(angle * 3.0 - time * 0.09) * 0.8);
			float wave_b = sin(angle * 21.0 - time * 0.27);
			float wave_c = sin(angle * 5.0 + time * 0.11);
			float shaft_pattern = 0.5 + 0.5 * (wave_a * 0.55 + wave_b * 0.25 + wave_c * 0.20);
			float shaft_mod = mix(mix(0.62, 1.25, shaft_pattern), 0.92, diffusion * 0.65);

			float radial_env = exp(-dist_asp * mix(1.55, 1.15, diffusion)) * smoothstep(1.85, 0.08, dist_asp);
			float core_glow = exp(-dist_asp * dist_asp * 28.0) * smoothstep(0.05, 0.45, avg_ray);

			float ray_energy = (avg_ray * shaft_mod * radial_env * 0.52 + core_glow * 0.24) * intensity;
			COLOR = vec4(ray_color * ray_energy, 1.0);
		}
	}
}
