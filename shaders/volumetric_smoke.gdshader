shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

uniform vec3 sun_dir = vec3(0.3, 0.8, 0.4);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.88);
uniform float sun_amount : hint_range(0.0, 1.0) = 1.0;

uniform vec3 shadow_tint : source_color = vec3(0.24, 0.30, 0.42);
uniform vec3 base_tint : source_color = vec3(0.94, 0.95, 0.97);

uniform float density_scale : hint_range(0.1, 3.0) = 1.15;
uniform float sss_strength : hint_range(0.0, 2.5) = 0.85;

uniform vec3 taillight_world_pos = vec3(0.0, 0.95, 1.6);
uniform vec3 taillight_color : source_color = vec3(1.0, 0.14, 0.06);
uniform float taillight_glow : hint_range(0.0, 4.0) = 0.0;
uniform float taillight_radius : hint_range(0.5, 15.0) = 5.5;

uniform float fbm_scale : hint_range(0.5, 8.0) = 2.4;
uniform float fbm_speed : hint_range(0.0, 2.0) = 0.32;

varying vec2 v_disk_xy;
varying vec2 v_local_xy;
varying vec2 v_rot_cs;
varying vec3 v_world_pos;
varying float v_age;
varying float v_seed;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// Returns vec3(value, dVal/dx, dVal/dy) for smooth billowy FBM normals
vec3 noise_d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec2 du = 6.0 * f * (1.0 - f);

	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));

	float k1 = b - a;
	float k2 = c - a;
	float k3 = a - b - c + d;

	float val = a + k1 * u.x + k2 * u.y + k3 * u.x * u.y;
	vec2 grad = du * vec2(k1 + k3 * u.y, k2 + k3 * u.x);
	return vec3(val, grad);
}

vec3 fbm_billow(vec2 p) {
	float sum = 0.0;
	vec2 grad_sum = vec2(0.0);
	float amp = 0.52;
	float freq = 1.0;
	mat2 rot_oct = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	mat2 rot_inv = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	mat2 acc_rot = mat2(vec2(1.0, 0.0), vec2(0.0, 1.0));

	for (int i = 0; i < 4; i++) {
		vec3 n = noise_d(p);
		// Soft cauliflower billow fold on upper octaves
		float billow = 1.0 - abs(n.x * 2.0 - 1.0);
		float s_val = mix(n.x, billow, 0.35);
		float sign_fold = (n.x < 0.5) ? 2.0 : -2.0;
		vec2 d_s = mix(n.yz, n.yz * sign_fold, 0.35);

		sum += s_val * amp;
		grad_sum += (acc_rot * d_s) * (amp * freq);

		p = rot_oct * p * 2.03 + vec2(13.7, 7.3);
		acc_rot = acc_rot * rot_inv;
		freq *= 2.03;
		amp *= 0.5;
	}
	return vec3(sum, grad_sum);
}

void vertex() {
	v_age = INSTANCE_CUSTOM.y;
	v_seed = INSTANCE_CUSTOM.z;
	float angle = INSTANCE_CUSTOM.x;

	float c = cos(angle);
	float s = sin(angle);
	v_rot_cs = vec2(c, s);

	vec3 sc = vec3(
		length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz)
	);

	// Camera-facing billboard in view space preserving particle scale and spin rotation
	MODELVIEW_MATRIX = mat4(
		vec4(c * sc.x, s * sc.x, 0.0, 0.0),
		vec4(-s * sc.y, c * sc.y, 0.0, 0.0),
		vec4(0.0, 0.0, sc.z, 0.0),
		MODELVIEW_MATRIX[3]
	);
	MODELVIEW_NORMAL_MATRIX = mat3(
		vec3(c, s, 0.0),
		vec3(-s, c, 0.0),
		vec3(0.0, 0.0, 1.0)
	);

	vec2 q = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	v_local_xy = q;
	v_disk_xy = vec2(c * q.x - s * q.y, s * q.x + c * q.y);

	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	v_world_pos = (INV_VIEW_MATRIX * view_pos).xyz;
}

void fragment() {
	float r2 = dot(v_disk_xy, v_disk_xy);
	if (r2 >= 1.0) {
		discard;
	}

	float r = sqrt(r2);
	float radial = 1.0 - smoothstep(0.12, 0.98, r);

	vec2 drift_uv = vec2(v_seed * 23.17, v_seed * 41.83) + vec2(0.19, -0.31) * (TIME * fbm_speed + v_age * 1.35);
	vec3 fbm = fbm_billow(v_local_xy * fbm_scale + drift_uv);

	float age_alpha = clamp(COLOR.a, 0.0, 1.0);
	float edge_erode = mix(0.26, 0.05, age_alpha);
	float raw_cloud = (fbm.x * 0.78 + 0.22) * radial;
	float cloud_mask = smoothstep(edge_erode, 0.74, raw_cloud);
	float alpha = clamp(cloud_mask * age_alpha * density_scale, 0.0, 0.94);

	if (alpha < 0.002) {
		discard;
	}

	// Rotate FBM gradient from particle-local disk space into view-aligned billboard space
	vec2 g_view = vec2(
		v_rot_cs.x * fbm.y - v_rot_cs.y * fbm.z,
		v_rot_cs.y * fbm.y + v_rot_cs.x * fbm.z
	) * fbm_scale;

	float z_sphere = sqrt(max(0.02, 1.0 - r2));
	vec3 n_view = normalize(vec3(
		v_disk_xy.x * 0.88 - g_view.x * 0.16,
		v_disk_xy.y * 0.88 - g_view.y * 0.16,
		z_sphere
	));
	NORMAL = n_view;
	vec3 n_world = normalize(mat3(INV_VIEW_MATRIX) * n_view);

	// Directional fake-subsurface scattering: lit top edge from sun_dir, cool shadowed belly
	vec3 L = normalize(sun_dir);
	float ndotl = dot(n_world, L);
	float sun_wrap = clamp((ndotl + 0.55) / 1.55, 0.0, 1.0);
	float crown_lit = smoothstep(-0.22, 0.85, ndotl) * (0.55 + 0.45 * (1.0 - raw_cloud));

	vec3 cam_pos = INV_VIEW_MATRIX[3].xyz;
	vec3 view_dir = normalize(v_world_pos - cam_pos);
	float forward_scatter = pow(max(0.0, dot(view_dir, L)), 3.0) * (1.0 - smoothstep(0.22, 0.88, alpha));

	vec3 day_ambient = mix(vec3(0.62, 0.66, 0.72), vec3(0.95, 0.96, 0.98), sun_wrap);
	vec3 night_ambient = mix(shadow_tint, sun_color * 0.9, sun_wrap);
	vec3 env_lit = mix(night_ambient, day_ambient, sun_amount);

	// Warm taillight / brake-light scatter tint at night
	vec3 to_tail = v_world_pos - taillight_world_pos;
	float dist_tail = length(to_tail);
	float tail_atten = (1.0 / (1.0 + dist_tail * dist_tail * 0.42)) * (1.0 - smoothstep(taillight_radius * 0.4, taillight_radius, dist_tail));
	vec3 L_tail = -to_tail / max(dist_tail, 0.001);
	float tail_wrap = clamp((dot(n_world, L_tail) + 0.65) / 1.65, 0.0, 1.0);
	vec3 tail_scatter = taillight_color * taillight_glow * tail_atten * (0.42 + 0.58 * tail_wrap) * (1.0 - alpha * 0.35);

	vec3 smoke_rgb = COLOR.rgb * base_tint;
	ALBEDO = smoke_rgb * env_lit;
	ROUGHNESS = 0.96;
	METALLIC = 0.0;
	SPECULAR = 0.04;
	EMISSION = smoke_rgb * (sun_color * (0.18 + crown_lit * 0.30 + forward_scatter * 0.55) * sun_amount * sss_strength) + tail_scatter;
	ALPHA = alpha * 0.72;
}
