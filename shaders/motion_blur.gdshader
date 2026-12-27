shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec2 center_uv = vec2(0.5, 0.62);
uniform vec2 car_radius = vec2(0.14, 0.13);
uniform float steer_bias : hint_range(-1.0, 1.0) = 0.0;
uniform int samples : hint_range(2, 16) = 10;

void fragment() {
	vec4 base_col = texture(screen_tex, SCREEN_UV);

	if (blur_strength <= 0.001) {
		COLOR = base_col;
	} else {
		vec2 safe_radius = max(car_radius, vec2(0.02));
		vec2 rel = SCREEN_UV - center_uv;
		float ellipse_dist = length(rel / safe_radius);

		// Keep the entire car silhouette inside car_radius 100% razor-sharp
		float outer_mask = smoothstep(1.0, 1.85, ellipse_dist);

		if (outer_mask <= 0.001) {
			COLOR = base_col;
		} else {
			// Radial flow from slightly above car center (horizon vanishing point) + steering curve bias
			vec2 vanish_uv = center_uv + vec2(steer_bias * 0.035, -0.08);
			vec2 rad = SCREEN_UV - vanish_uv;
			vec2 curve_tan = vec2(-rel.y, rel.x) * steer_bias;
			vec2 lateral_pan = vec2(-steer_bias * 0.45, 0.0);

			vec2 blur_vec = (rad * 0.036 + (curve_tan * 0.40 + lateral_pan) * 0.022) * blur_strength * outer_mask;

			// Fast screen-space interleaved gradient dither to avoid banding across taps
			float dither = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))) - 0.5;

			int count = clamp(samples, 2, 10);
			vec3 accum = vec3(0.0);
			float weight_sum = 0.0;
			float base_luma = dot(base_col.rgb, vec3(0.2126, 0.7152, 0.0722));

			for (int i = 0; i < 10; i++) {
				if (i >= count) {
					break;
				}
				float frac = (float(i) + 0.5 + dither * 0.45) / float(count);
				float t = mix(-0.35, 0.65, frac);
				vec2 tap_uv = clamp(SCREEN_UV + blur_vec * t, vec2(0.001), vec2(0.999));

				// Reject taps that land inside the car oval so the car never ghosts onto surrounding asphalt
				float tap_ellipse = length((tap_uv - center_uv) / safe_radius);
				float tap_protect = smoothstep(0.96, 1.24, tap_ellipse);
				vec3 tap_col = texture(screen_tex, tap_uv).rgb;
				// Reject isolated bright specular flecks so puddles/wet asphalt never smear into white streaks
				float tap_luma = dot(tap_col, vec3(0.2126, 0.7152, 0.0722));
				float firefly_reject = 1.0 / (1.0 + max(0.0, tap_luma - base_luma - 0.14) * 14.0);
				float kernel_w = 1.0 - abs(frac - 0.5) * 0.55;
				float w = kernel_w * tap_protect * firefly_reject;

				accum += tap_col * w;
				weight_sum += w;
			}

			vec3 blurred = (weight_sum > 0.001) ? (accum / weight_sum) : base_col.rgb;
			float final_mix = outer_mask * clamp(blur_strength * 0.90, 0.0, 0.85);
			COLOR = vec4(mix(base_col.rgb, blurred, final_mix), base_col.a);
		}
	}
}
