shader_type spatial;
render_mode specular_schlick_ggx;

// Interior Parallax Window Shader: every building window reveals a 3D recessed room
// (ceiling, floor, back wall, lit lamp band) that shifts dynamically as you move past!

uniform float daylight = 0.8;
uniform float wetness = 0.3;
uniform vec3 concrete_color : source_color = vec3(0.30, 0.32, 0.36);
uniform vec3 glass_tint : source_color = vec3(0.10, 0.18, 0.28);
uniform float lit_density = 0.52;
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
	if (v_world_nrm.y > 0.65) {
		ALBEDO = concrete_color * mix(0.86, 0.58, wetness);
		ROUGHNESS = mix(0.90, 0.42, wetness);
		METALLIC = 0.06;
		EMISSION = vec3(0.0);
	} else {
		vec3 cam_pos = INV_VIEW_MATRIX[3].xyz;
		vec3 view_dir = normalize(v_world_pos - cam_pos);

		bool x_face = abs(v_world_nrm.x) > abs(v_world_nrm.z);
		float horiz = x_face ? v_world_pos.z : v_world_pos.x;
		vec2 wall_uv = vec2(horiz * 0.52, v_world_pos.y * 0.34);
		vec2 cell_id = floor(wall_uv);
		vec2 f = fract(wall_uv);

		// Crisp architectural mullions & floor slabs
		float win_x = smoothstep(0.09, 0.13, f.x) * (1.0 - smoothstep(0.87, 0.91, f.x));
		float win_y = smoothstep(0.15, 0.20, f.y) * (1.0 - smoothstep(0.84, 0.89, f.y));
		float is_window = win_x * win_y;

		// Compute ray in local room space [0..1] for true interior parallax depth!
		vec3 r_dir = x_face
			? vec3(view_dir.z, view_dir.y, abs(view_dir.x) + 0.001)
			: vec3(view_dir.x, view_dir.y, abs(view_dir.z) + 0.001);
		if (x_face && v_world_nrm.x > 0.0) { r_dir.x = -r_dir.x; }
		if (!x_face && v_world_nrm.z < 0.0) { r_dir.x = -r_dir.x; }

		float room_depth = 0.72;
		vec2 p_uv = clamp((f - 0.5) * 1.15 + 0.5, 0.0, 1.0);
		float t_x = r_dir.x > 0.001 ? (1.0 - p_uv.x) / r_dir.x : (r_dir.x < -0.001 ? -p_uv.x / r_dir.x : 99.0);
		float t_y = r_dir.y > 0.001 ? (1.0 - p_uv.y) / r_dir.y : (r_dir.y < -0.001 ? -p_uv.y / r_dir.y : 99.0);
		float t_z = room_depth / max(r_dir.z, 0.05);
		float t_hit = min(t_z, min(t_x, t_y));
		vec3 hit_p = vec3(p_uv, 0.0) + r_dir * t_hit;

		float rnd = hash21(cell_id + vec2(building_seed * 17.3, building_seed * 5.7));
		float floor_bias = hash21(vec2(cell_id.y, building_seed * 9.1));
		float lit_roll = step(1.0 - lit_density * (0.45 + 0.85 * floor_bias), rnd);

		vec3 warm_room = vec3(0.96, 0.72, 0.42);
		vec3 cool_room = vec3(0.54, 0.74, 0.96);
		vec3 base_room = mix(warm_room, cool_room, step(0.56, hash21(cell_id * 3.7 + building_seed)));

		// Shade room interior based on which interior plane the parallax ray hit
		vec3 interior_col = base_room * 0.24;
		float is_back = step(t_z - 0.005, t_hit);
		float is_ceil = step(t_y - 0.005, t_hit) * step(0.0, r_dir.y);
		float is_floor = step(t_y - 0.005, t_hit) * step(r_dir.y, 0.0);

		// Ceiling fluorescent strip
		float lamp_strip = is_ceil * smoothstep(0.32, 0.44, hit_p.x) * smoothstep(0.68, 0.56, hit_p.x) * smoothstep(0.18, 0.36, hit_p.z);
		// Subtle furniture / desk band along the back wall
		float furniture = is_back * smoothstep(0.30, 0.24, hit_p.y) * step(0.35, fract(hit_p.x * 2.5 + rnd));
		// Floor darker tone, ceiling brighter
		interior_col = mix(interior_col, base_room * (0.48 - 0.22 * furniture), is_back);
		interior_col = mix(interior_col, base_room * 0.16, is_floor);
		interior_col = mix(interior_col, base_room * (0.36 + 0.65 * lamp_strip), is_ceil);

		float night_factor = smoothstep(0.52, 0.08, daylight);
		float interior_vis = mix(0.28, 0.95, night_factor) * lit_roll;

		// Exterior glass Fresnel reflection blended smoothly over the parallax interior!
		float ndotv = clamp(abs(dot(NORMAL, normalize(VIEW))), 0.0, 1.0);
		float fresnel = pow(1.0 - ndotv, 2.8);
		vec3 ext_glass = glass_tint * mix(0.35, 1.25, daylight) + vec3(0.06, 0.09, 0.14) * fresnel;
		vec3 win_col = mix(interior_col * (0.45 + 0.85 * interior_vis), ext_glass, 0.35 + 0.45 * fresnel);

		vec3 frame_col = concrete_color * mix(0.48, 0.92, daylight) * mix(1.0, 0.72, wetness);
		ALBEDO = mix(frame_col, win_col, is_window);
		METALLIC = mix(0.10, 0.78, is_window);
		ROUGHNESS = mix(mix(0.88, 0.50, wetness), mix(0.12, 0.05, wetness), is_window);
		EMISSION = interior_col * is_window * lit_roll * mix(0.12, 0.82, night_factor) * (0.65 + 0.35 * rnd);
	}
}
