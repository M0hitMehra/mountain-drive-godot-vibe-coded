shader_type spatial;
render_mode blend_mix, specular_schlick_ggx;

// Animated coastal sea shader for the end of the Town Beach road (+Z)
uniform float daylight = 0.8;
uniform float wetness = 0.4;
uniform float shore_z = 256.0;

varying vec3 v_world_pos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w1 = sin(wp.x * 0.14 + TIME * 1.35) * 0.18;
	float w2 = cos(wp.z * 0.22 - TIME * 1.85) * 0.16;
	float w3 = sin((wp.x + wp.z) * 0.09 + TIME * 0.95) * 0.14;
	VERTEX.y += (w1 + w2 + w3) * clamp((wp.z - shore_z) / 14.0, 0.15, 1.0);
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float dist_shore = max(0.0, v_world_pos.z - shore_z);
	// Crisp rolling shoreline foam bands
	float foam_wave = sin(dist_shore * 1.45 - TIME * 2.1 + sin(v_world_pos.x * 0.24) * 1.8);
	float foam = smoothstep(10.0, 0.0, dist_shore) * (0.45 + 0.55 * smoothstep(0.35, 0.88, foam_wave));
	float surf_edge = smoothstep(3.2, 0.0, dist_shore);

	vec2 g = vec2(
		cos(v_world_pos.x * 0.52 + TIME * 1.6) * 0.08 + sin(v_world_pos.z * 0.72 - TIME * 2.1) * 0.06,
		sin(v_world_pos.x * 0.45 - TIME * 1.4) * 0.07 + cos(v_world_pos.z * 0.65 + TIME * 1.9) * 0.06
	);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(-g.x, 1.0, -g.y)), 0.0)).xyz);

	vec3 shallow_col = mix(vec3(0.02, 0.12, 0.16), vec3(0.08, 0.42, 0.48), daylight);
	vec3 deep_col = mix(vec3(0.01, 0.03, 0.07), vec3(0.03, 0.18, 0.30), daylight);
	vec3 water_col = mix(shallow_col, deep_col, smoothstep(2.0, 48.0, dist_shore));
	vec3 foam_col = mix(vec3(0.28, 0.36, 0.44), vec3(0.92, 0.96, 1.0), daylight);

	ALBEDO = mix(water_col, foam_col, clamp(foam * 0.65 + surf_edge * 0.55, 0.0, 0.92));
	ROUGHNESS = mix(0.08, 0.55, foam * 0.6);
	METALLIC = mix(0.35, 0.0, foam);
	ALPHA = clamp(smoothstep(-1.5, 4.5, dist_shore) * 0.92 + 0.08, 0.0, 0.96);
}
