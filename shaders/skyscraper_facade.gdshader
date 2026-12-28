shader_type spatial;
render_mode specular_schlick_ggx;

uniform float daylight = 0.8;
uniform float wetness = 0.3;
uniform vec3 concrete_color : source_color = vec3(0.32, 0.34, 0.37);
uniform vec3 glass_tint : source_color = vec3(0.14, 0.22, 0.32);
uniform vec2 window_grid = vec2(6.0, 12.0);
uniform float lit_density = 0.42;
uniform float building_seed = 1.0;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Roofs stay matte concrete/gravel with zero windows
	if (v_world_nrm.y > 0.65) {
		ALBEDO = concrete_color * mix(0.88, 0.62, wetness);
		ROUGHNESS = mix(0.92, 0.42, wetness);
		METALLIC = 0.05;
		EMISSION = vec3(0.0);
	} else {
		// Crisp architectural window-grid scale (~1.6m wide panes, ~2.8m floor-to-floor)
		float horiz = abs(v_world_nrm.x) > abs(v_world_nrm.z) ? v_world_pos.z : v_world_pos.x;
		vec2 wall_uv = vec2(horiz * 0.62, v_world_pos.y * 0.36);
		vec2 cell_id = floor(wall_uv);
		vec2 f = fract(wall_uv);

		// Dark architectural mullions & floor spandrel bands between glass panes
		float win_x = smoothstep(0.11, 0.16, f.x) * (1.0 - smoothstep(0.84, 0.89, f.x));
		float win_y = smoothstep(0.18, 0.23, f.y) * (1.0 - smoothstep(0.82, 0.87, f.y));
		float is_window = win_x * win_y;

		float rnd = hash21(cell_id + vec2(building_seed * 17.3, building_seed * 5.7));
		float floor_bias = hash21(vec2(cell_id.y, building_seed * 9.1));
		float lit_roll = step(1.0 - lit_density * (0.45 + 0.85 * floor_bias), rnd);
		float night_factor = smoothstep(0.42, 0.08, daylight);

		// Realistic subtle blinds / interior luminance variation (never blown-out white blocks!)
		float blinds = 0.55 + 0.45 * smoothstep(0.25, 0.90, f.y + (rnd - 0.5) * 0.35);
		vec3 warm_office = vec3(0.95, 0.68, 0.34);
		vec3 cool_office = vec3(0.48, 0.68, 0.92);
		vec3 win_emit_col = mix(warm_office, cool_office, step(0.58, hash21(cell_id * 3.1 + building_seed)));

		vec3 glass_col = glass_tint * mix(0.32, 1.12, daylight) + vec3(0.03, 0.05, 0.08) * rnd;
		vec3 frame_col = concrete_color * mix(0.48, 0.92, daylight) * mix(1.0, 0.72, wetness);

		ALBEDO = mix(frame_col, glass_col, is_window);
		METALLIC = mix(0.10, 0.86, is_window);
		ROUGHNESS = mix(mix(0.88, 0.52, wetness), mix(0.12, 0.05, wetness), is_window);
		EMISSION = win_emit_col * is_window * lit_roll * night_factor * blinds * (0.38 + 0.36 * rnd);
	}
}
