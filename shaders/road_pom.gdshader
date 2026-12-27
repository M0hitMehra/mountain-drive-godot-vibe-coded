shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D height_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap_anisotropic, repeat_enable;

uniform float wetness : hint_range(0.0, 1.0) = 0.6;
uniform float sun_amount : hint_range(0.0, 1.0) = 0.8;
uniform float parallax_depth : hint_range(0.0, 0.08) = 0.024;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.15;

void fragment() {
	vec2 tc = vec2(UV.x * 2.0, UV.y);
	vec2 ddx_tc = dFdx(tc);
	vec2 ddy_tc = dFdy(tc);

	vec3 N = normalize(NORMAL);
	vec3 V = normalize(VIEW);

	// Derive UV-aligned tangent frame in view space (safe even without mesh vertex tangents)
	vec3 dp1 = dFdx(VERTEX);
	vec3 dp2 = dFdy(VERTEX);
	vec3 dp1_p = dp1 - N * dot(N, dp1);
	vec3 dp2_p = dp2 - N * dot(N, dp2);

	float det_uv = ddx_tc.x * ddy_tc.y - ddx_tc.y * ddy_tc.x;
	float det_sign = (det_uv >= 0.0) ? 1.0 : -1.0;

	vec3 T_raw = (dp1_p * ddy_tc.y - dp2_p * ddx_tc.y) * det_sign;
	vec3 B_raw = (dp2_p * ddx_tc.x - dp1_p * ddy_tc.x) * det_sign;

	float t_len2 = dot(T_raw, T_raw);
	float b_len2 = dot(B_raw, B_raw);
	vec3 T = (t_len2 > 1e-12) ? (T_raw * inversesqrt(t_len2)) : normalize(TANGENT);
	vec3 B = (b_len2 > 1e-12) ? (B_raw * inversesqrt(b_len2)) : normalize(BINORMAL);

	// Ray-marched Parallax Occlusion Mapping (distance-culled and capped at 8 steps for Iris Xe perf)
	float ndotv = max(dot(N, V), 0.001);
	float dist = length(VERTEX);
	float dist_fade = 1.0 - smoothstep(14.0, 34.0, dist);
	float eff_depth = min(parallax_depth, 0.014) * mix(1.0, 0.55, wetness) * dist_fade;

	vec2 pom_uv = tc;
	if (eff_depth > 0.0008) {
		int num_layers = int(mix(8.0, 5.0, clamp(ndotv, 0.0, 1.0)));
		float layer_depth = 1.0 / float(num_layers);

		vec2 view_ts = vec2(dot(V, T), dot(V, B));
		vec2 max_offset = (view_ts / max(ndotv, 0.30)) * eff_depth * vec2(1.0, 0.775);
		vec2 delta_uv = max_offset * layer_depth;

		vec2 current_uv = tc;
		float current_layer_depth = 0.0;
		float current_depth_map = 1.0 - textureGrad(height_tex, current_uv, ddx_tc, ddy_tc).r;

		for (int i = 0; i < 8; i++) {
			if (i >= num_layers || current_layer_depth >= current_depth_map) {
				break;
			}
			current_uv -= delta_uv;
			current_depth_map = 1.0 - textureGrad(height_tex, current_uv, ddx_tc, ddy_tc).r;
			current_layer_depth += layer_depth;
		}

		if (current_layer_depth > 0.0) {
			vec2 prev_uv = current_uv + delta_uv;
			float after_depth = current_depth_map - current_layer_depth;
			float prev_depth_map = 1.0 - textureGrad(height_tex, prev_uv, ddx_tc, ddy_tc).r;
			float before_depth = prev_depth_map - (current_layer_depth - layer_depth);
			float denom = after_depth - before_depth;
			float weight = (abs(denom) > 1e-5) ? clamp(after_depth / denom, 0.0, 1.0) : 0.0;
			pom_uv = mix(current_uv, prev_uv, weight);
		}
	}

	// Sample displaced surface textures using original screen-space gradients
	vec3 base_color = textureGrad(color_tex, pom_uv, ddx_tc, ddy_tc).rgb;
	float rough_sample = textureGrad(rough_tex, pom_uv, ddx_tc, ddy_tc).r;
	float raw_height = textureGrad(height_tex, pom_uv, ddx_tc, ddy_tc).r;
	vec3 nm = textureGrad(normal_tex, pom_uv, ddx_tc, ddy_tc).xyz * 2.0 - 1.0;

	// Crevice occlusion & crack puddle flooding
	float crack_depth = 1.0 - raw_height;
	float crevice_ao = mix(1.0, 0.42, smoothstep(0.32, 0.90, crack_depth));
	float flood_level = wetness * 0.44;
	float dry_above_water = smoothstep(flood_level - 0.08, flood_level + 0.04, raw_height);
	float puddle_factor = (1.0 - dry_above_water) * smoothstep(0.12, 0.45, wetness);

	// Crisp anti-aliased double-yellow centerline & white edge lines in road UV space
	float road_u = clamp(pom_uv.x * 0.5, 0.0, 1.0);
	float aa = clamp(fwidth(UV.x) * 1.2, 0.0003, 0.015);
	float center_line = 1.0 - smoothstep(0.0035, 0.0035 + aa, abs(abs(road_u - 0.5) - 0.011));
	float edge_line = 1.0 - smoothstep(0.0065, 0.0065 + aa, abs(min(road_u, 1.0 - road_u) - 0.020));
	float paint_intact = smoothstep(0.14, 0.36, raw_height);

	float y_mask = center_line * paint_intact;
	float w_mask = edge_line * paint_intact;

	// Rich dark damp asphalt albedo (dielectric darkening, never washed out)
	vec3 asphalt_col = base_color * mix(0.76, 0.34, wetness) * crevice_ao;
	asphalt_col *= mix(1.0, 0.76, puddle_factor);

	vec3 yellow_col = vec3(0.78, 0.48, 0.055) * mix(1.0, 0.72, wetness);
	vec3 white_col = vec3(0.70, 0.72, 0.70) * mix(1.0, 0.72, wetness);
	vec3 final_albedo = mix(mix(asphalt_col, yellow_col, y_mask), white_col, w_mask);

	// Distance-filtered normals + higher minimum roughness to eliminate salt-and-pepper specular aliasing
	float dry_rough = clamp(rough_sample * 0.98, 0.72, 0.96);
	float damp_rough = mix(dry_rough, 0.48, wetness * 0.85);
	float paint_rough = mix(0.70, 0.46, wetness);
	float final_rough = mix(damp_rough, paint_rough, max(y_mask, w_mask));
	final_rough = mix(final_rough, 0.25, puddle_factor);

	float n_dist_fade = mix(1.0, 0.12, smoothstep(6.0, 36.0, dist));
	float grazing_fade = smoothstep(0.08, 0.42, ndotv);
	float nm_depth = min(normal_strength, 0.46) * mix(0.80, 0.44, wetness) * (1.0 - puddle_factor * 0.88) * n_dist_fade * grazing_fade;
	nm.xy *= nm_depth;
	// OpenGL normal map convention (+Y points up in image = -B in UV space)
	NORMAL = normalize(T * nm.x - B * nm.y + N * max(nm.z, 0.45));

	ALBEDO = final_albedo;
	ROUGHNESS = clamp(final_rough, 0.25, 0.96);
	METALLIC = 0.0;
	SPECULAR = mix(0.28, 0.34, wetness);
	CLEARCOAT = clamp(wetness * mix(0.26, 0.40, sun_amount) + puddle_factor * 0.14, 0.0, 0.48);
	CLEARCOAT_ROUGHNESS = mix(mix(0.55, 0.28, wetness), 0.20, puddle_factor);
	AO = crevice_ao;
	AO_LIGHT_AFFECT = 0.55;
}
