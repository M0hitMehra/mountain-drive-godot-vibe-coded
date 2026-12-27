shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec3 base_color : source_color = vec3(0.84, 0.87, 0.92);
uniform vec3 flake_color : source_color = vec3(0.97, 0.99, 1.0);
uniform vec3 iridescence_color_a : source_color = vec3(0.66, 0.88, 1.0);
uniform vec3 iridescence_color_b : source_color = vec3(1.0, 0.84, 0.72);
uniform float iridescence_strength : hint_range(0.0, 1.0) = 0.28;

uniform float metallic_base : hint_range(0.0, 1.0) = 0.42;
uniform float roughness_base : hint_range(0.02, 1.0) = 0.24;
uniform float flake_density : hint_range(20.0, 1200.0) = 240.0;
uniform float flake_strength : hint_range(0.0, 1.0) = 0.45;

uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float damage : hint_range(0.0, 1.0) = 0.0;

varying vec3 obj_pos;

vec3 hash33(vec3 p3) {
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}

// Fast 2x2x2 3D Voronoi cell evaluator: returns vec4(random_cell_rgb, facet_mask)
vec4 voronoi_flake_coarse(vec3 p) {
	vec3 base = floor(p - 0.5);
	vec3 fp = p - base;
	float min_dist = 8.0;
	vec3 best_rnd = vec3(0.5);

	for (int z = 0; z <= 1; z++) {
		for (int y = 0; y <= 1; y++) {
			for (int x = 0; x <= 1; x++) {
				vec3 cell = base + vec3(float(x), float(y), float(z));
				vec3 rnd = hash33(cell);
				vec3 site = vec3(float(x), float(y), float(z)) + vec3(0.18) + 0.64 * rnd;
				vec3 diff = site - fp;
				float d = dot(diff, diff);
				if (d < min_dist) {
					min_dist = d;
					best_rnd = rnd;
				}
			}
		}
	}

	float dist = sqrt(min_dist);
	float active = step(0.46, best_rnd.z);
	float facet = (1.0 - smoothstep(0.12, 0.30, dist)) * active;
	return vec4(best_rnd, facet);
}

// Zero-loop bounded-disc fine micro-flakes inside each 3D cell
vec4 cell_flake_fine(vec3 p) {
	vec3 cell = floor(p);
	vec3 f = fract(p);
	vec3 rnd = hash33(cell);
	vec3 center = vec3(0.24) + 0.52 * rnd;
	float d = length(f - center);
	float active = step(0.40, rnd.z);
	float facet = (1.0 - smoothstep(0.10, 0.22, d)) * active;
	return vec4(rnd, facet);
}

float value_noise_3d(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);

	float n000 = hash33(i + vec3(0.0, 0.0, 0.0)).x;
	float n100 = hash33(i + vec3(1.0, 0.0, 0.0)).x;
	float n010 = hash33(i + vec3(0.0, 1.0, 0.0)).x;
	float n110 = hash33(i + vec3(1.0, 1.0, 0.0)).x;
	float n001 = hash33(i + vec3(0.0, 0.0, 1.0)).x;
	float n101 = hash33(i + vec3(1.0, 0.0, 1.0)).x;
	float n011 = hash33(i + vec3(0.0, 1.0, 1.0)).x;
	float n111 = hash33(i + vec3(1.0, 1.0, 1.0)).x;

	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	float nxy0 = mix(nx00, nx10, f.y);
	float nxy1 = mix(nx01, nx11, f.y);
	return mix(nxy0, nxy1, f.z);
}

void vertex() {
	obj_pos = VERTEX;
}

void fragment() {
	float wet = clamp(wetness, 0.0, 1.0);
	float dmg = clamp(damage, 0.0, 1.0);

	// Smooth macro Fresnel before flake normal perturbation for iridescent clearcoat sheen
	float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 4.0);
	vec3 irid_shift = mix(iridescence_color_a, iridescence_color_b, clamp(fresnel * 1.35, 0.0, 1.0));

	// Multi-scale procedural metallic flakes in stable object space
	float px_footprint = max(length(fwidth(obj_pos)), 0.0001);
	float scale_coarse = flake_density * 0.48;
	float scale_fine = flake_density * 1.25;

	vec4 f_coarse = voronoi_flake_coarse(obj_pos * scale_coarse);
	vec4 f_fine = cell_flake_fine(obj_pos * scale_fine + vec3(13.7, 5.3, 19.1));

	float aa_coarse = 1.0 - smoothstep(0.40, 1.25, px_footprint * scale_coarse);
	float aa_fine = 1.0 - smoothstep(0.32, 1.05, px_footprint * scale_fine);

	float flake_mask = clamp(f_coarse.w * (0.55 + 0.45 * aa_coarse) + f_fine.w * 0.75 * aa_fine, 0.0, 1.0);
	vec2 tilt_coarse = (f_coarse.xy - 0.5) * 2.0 * f_coarse.w * aa_coarse;
	vec2 tilt_fine = (f_fine.xy - 0.5) * 2.0 * f_fine.w * aa_fine;
	vec2 flake_tilt = tilt_coarse * 0.72 + tilt_fine * 0.55;

	// Directional damage scuffs and scratches
	float scuff_macro = value_noise_3d(obj_pos * vec3(4.5, 3.8, 1.25));
	float scuff_scratch = value_noise_3d(obj_pos * vec3(24.0, 16.0, 3.6) + vec3(7.1, 2.3, 5.4));
	float scuff_field = scuff_macro * 0.65 + scuff_scratch * 0.35;
	float scuff_mask = smoothstep(1.02 - dmg * 0.98, 1.05 - dmg * 0.42, scuff_field) * smoothstep(0.0, 0.12, dmg);

	// Base coat + flake sparkle tint + iridescent sheen + wet darkening + damage grime
	vec3 paint_coat = mix(base_color, flake_color, flake_mask * (0.28 + 0.22 * flake_strength));
	paint_coat = mix(paint_coat, paint_coat * 0.45 + irid_shift * 0.55, fresnel * iridescence_strength * (1.0 - dmg * 0.75));
	paint_coat *= mix(1.0, 0.88, wet);

	vec3 scuffed_primer = base_color * 0.22 + vec3(0.075, 0.07, 0.065);
	paint_coat = mix(paint_coat, scuffed_primer, clamp(scuff_mask * 0.88 + dmg * 0.22, 0.0, 1.0));

	// Perturb normal on discrete micro-flakes (reduced on scuffs; wet film slightly softens sharp facets)
	float normal_scale = flake_strength * 0.24 * (1.0 - scuff_mask * 0.85) * mix(1.0, 0.88, wet);
	vec3 flake_nrm_offset = (TANGENT * flake_tilt.x + BINORMAL * flake_tilt.y) * normal_scale;
	vec3 scuff_nrm_offset = (TANGENT * (scuff_scratch - 0.5) + BINORMAL * (scuff_macro - 0.5)) * (scuff_mask * 0.18);
	NORMAL = normalize(NORMAL + flake_nrm_offset + scuff_nrm_offset);

	ALBEDO = paint_coat;
	METALLIC = clamp(mix(metallic_base, 0.92, flake_mask * 0.75) * (1.0 - scuff_mask * 0.85), 0.0, 1.0);
	ROUGHNESS = clamp(mix(mix(roughness_base, 0.10, flake_mask * 0.75), roughness_base * 0.68, wet * 0.6) + scuff_mask * 0.58 + dmg * 0.12, 0.04, 0.95);
	SPECULAR = mix(0.55, 0.78, fresnel * 0.5 + flake_mask * 0.5) * (1.0 - scuff_mask * 0.5);

	CLEARCOAT = clamp(mix(0.88, 1.0, wet) * (1.0 - scuff_mask * 0.88 - dmg * 0.25), 0.0, 1.0);
	CLEARCOAT_ROUGHNESS = clamp(mix(0.055, 0.015, wet) + scuff_mask * 0.42 + dmg * 0.16, 0.01, 0.65);
}
