shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;

uniform bool has_albedo_tex = false;
uniform bool has_normal_tex = false;
uniform bool has_roughness_tex = false;
uniform bool use_vertex_color = true;
uniform int roughness_channel = 1;

uniform vec4 base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float base_roughness : hint_range(0.0, 1.0) = 0.88;
uniform float normal_scale : hint_range(0.0, 2.0) = 1.0;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.35;

uniform vec3 backlight_color : source_color = vec3(0.56, 0.82, 0.16);
uniform float backlight_strength : hint_range(0.0, 3.0) = 0.95;
uniform float sun_amount : hint_range(0.0, 1.0) = 1.0;
uniform float sun_elevation_warmth : hint_range(0.0, 1.0) = 0.0;
uniform vec3 sun_direction = vec3(0.0, 0.7, 0.7);

uniform float wetness : hint_range(0.0, 1.0) = 0.0;

uniform float wind_strength : hint_range(0.0, 1.0) = 0.16;
uniform float wind_speed : hint_range(0.0, 5.0) = 1.45;
uniform vec2 wind_direction = vec2(0.85, 0.52);
uniform float sway_height_start : hint_range(0.0, 10.0) = 1.2;

void vertex() {
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float height_w = smoothstep(sway_height_start, sway_height_start + 8.0, max(VERTEX.y, 0.0));
	float radial_w = smoothstep(0.15, 2.0, length(VERTEX.xz));
	float sway_mask = height_w * mix(0.45, 1.0, radial_w);

	vec2 dir = normalize(wind_direction + vec2(0.0001));
	float phase = dot(world_pos.xz, dir) * 0.28 + world_pos.x * 0.13 + world_pos.z * 0.17;
	float primary_gust = sin(TIME * wind_speed + phase) + 0.45 * sin(TIME * wind_speed * 1.73 + phase * 1.4);
	float needle_flutter = sin(TIME * wind_speed * 3.1 + dot(world_pos, vec3(2.3, 1.7, 2.9))) * 0.22;

	vec3 world_disp = vec3(
		dir.x * (primary_gust + needle_flutter),
		needle_flutter * 0.35,
		dir.y * (primary_gust + needle_flutter)
	) * (wind_strength * sway_mask);

	float scale_sq = max(dot(MODEL_MATRIX[0].xyz, MODEL_MATRIX[0].xyz), 0.0001);
	vec3 local_disp = vec3(
		dot(world_disp, MODEL_MATRIX[0].xyz),
		dot(world_disp, MODEL_MATRIX[1].xyz),
		dot(world_disp, MODEL_MATRIX[2].xyz)
	) / scale_sq;
	VERTEX += local_disp;
}

void fragment() {
	vec4 col = base_color;
	if (use_vertex_color) {
		col *= COLOR;
	}
	if (has_albedo_tex) {
		vec4 tex_col = texture(albedo_tex, UV);
		col.rgb *= tex_col.rgb;
		col.a *= tex_col.a;
	}

	// Wet needles darken slightly and stay naturally matte (never silver-white plastic)
	col.rgb *= mix(1.0, 0.78, wetness);
	ALBEDO = col.rgb;
	ALPHA = col.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;

	float r = base_roughness;
	if (has_roughness_tex) {
		vec4 r_sample = texture(roughness_tex, UV);
		float ch = r_sample.g;
		if (roughness_channel == 0) {
			ch = r_sample.r;
		} else if (roughness_channel == 2) {
			ch = r_sample.b;
		} else if (roughness_channel == 3) {
			ch = r_sample.a;
		}
		r *= ch;
	}
	ROUGHNESS = clamp(mix(r, r * 0.85, wetness), 0.72, 0.98);
	SPECULAR = mix(0.10, 0.16, wetness);

	if (has_normal_tex) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = normal_scale;
	}

	// Restrained natural chlorophyll backlight (no mint-white glowing cone skirts!)
	float raw_luma = dot(col.rgb, vec3(0.299, 0.587, 0.114));
	float thickness_trans = clamp(raw_luma * 1.4, 0.08, 0.42);
	vec3 leaf_tint = mix(vec3(0.55, 0.80, 0.40), normalize(max(col.rgb, vec3(0.01))), 0.45);
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	float forward_scatter = pow(clamp(dot(-VIEW, sun_view), 0.0, 1.0), 3.0);
	vec3 glow_tint = mix(backlight_color * 0.48, vec3(0.52, 0.56, 0.14), sun_elevation_warmth * 0.45);
	BACKLIGHT = glow_tint * leaf_tint * thickness_trans * (0.15 + 0.85 * forward_scatter) * backlight_strength * sun_amount;
}
