shader_type sky;

uniform sampler2D panorama : source_color, filter_linear_mipmap, repeat_enable;
uniform float daylight = 1.0;
uniform float rain = 0.0;
uniform float time_sec = 0.0;
uniform vec3 sun_dir = vec3(0.35, 0.55, -0.75);
uniform vec3 moon_dir = vec3(-0.35, 0.45, -0.82);

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.52;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	for (int i = 0; i < 4; i++) {
		v += a * noise2(p);
		p = rot * p * 2.04 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 sdir = normalize(sun_dir);
	vec3 mdir = normalize(moon_dir);

	float elev = d.y;
	float horizon = 1.0 - smoothstep(0.0, 0.48, max(elev, 0.0));
	float up_mask = smoothstep(-0.04, 0.14, elev);

	// Base day sky blended with subtle sunset/sunrise warmth when sun is near horizon
	vec2 pano_uv = vec2(atan(d.z, d.x) / 6.2831853 + 0.5, acos(clamp(d.y, -1.0, 1.0)) / 3.14159265);
	vec3 pano_day = texture(panorama, pano_uv).rgb;
	vec3 day_zenith = mix(vec3(0.18, 0.36, 0.66), vec3(0.24, 0.28, 0.34), rain * 0.82);
	vec3 day_horiz = mix(vec3(0.60, 0.72, 0.85), vec3(0.36, 0.40, 0.46), rain * 0.82);
	vec3 day_sky = mix(mix(day_zenith, day_horiz, horizon), pano_day * mix(1.0, 0.55, rain), 0.38 * (1.0 - rain * 0.55));

	// Golden hour glow around horizon near sun azimuth
	float sun_low = clamp(1.0 - abs(sdir.y) * 2.4, 0.0, 1.0) * smoothstep(-0.18, 0.08, sdir.y);
	float sun_dot = max(dot(d, sdir), 0.0);
	vec3 sunset_col = mix(vec3(1.0, 0.46, 0.18), vec3(0.45, 0.36, 0.34), rain * 0.8);
	day_sky = mix(day_sky, sunset_col, sun_low * horizon * (0.28 + 0.52 * pow(sun_dot, 3.0)) * (1.0 - rain * 0.7));

	// Deep atmospheric night sky
	vec3 night_zenith = mix(vec3(0.012, 0.022, 0.056), vec3(0.020, 0.026, 0.040), rain * 0.8);
	vec3 night_horiz = mix(vec3(0.042, 0.068, 0.125), vec3(0.036, 0.044, 0.058), rain * 0.8);
	vec3 night_sky = mix(night_zenith, night_horiz, horizon);

	vec3 sky_col = mix(night_sky, day_sky, daylight);

	// Procedural layered drifting clouds (bright in day, amber at sunset, silver-rimmed at night, heavy dark in rain)
	if (elev > -0.02) {
		float proj_y = max(elev + 0.14, 0.14);
		vec2 cloud_uv = (d.xz / proj_y) * 0.48 + vec2(time_sec * 0.014, time_sec * 0.008);
		float n_base = fbm(cloud_uv * 1.45);
		float n_detail = fbm(cloud_uv * 3.1 - vec2(time_sec * 0.012, -time_sec * 0.009));
		float density_raw = n_base * 0.72 + n_detail * 0.28;
		float cover_lo = mix(0.50, 0.26, rain);
		float cover_hi = mix(0.76, 0.58, rain);
		float cloud_alpha = smoothstep(cover_lo, cover_hi, density_raw) * smoothstep(-0.02, 0.18, elev);
		cloud_alpha *= mix(0.72, 0.94, rain);

		// Cloud lighting from Sun (day) and Moon (night)
		vec3 day_cloud_lit = mix(vec3(0.95, 0.96, 0.98), vec3(1.0, 0.74, 0.50), sun_low * 0.72);
		vec3 day_cloud_dark = mix(vec3(0.50, 0.56, 0.65), vec3(0.18, 0.20, 0.25), rain * 0.85);
		vec3 day_cloud = mix(day_cloud_dark, day_cloud_lit, clamp(0.35 + n_detail * 0.45 + pow(sun_dot, 2.0) * 0.45, 0.0, 1.0) * (1.0 - rain * 0.58));

		float moon_dot = max(dot(d, mdir), 0.0);
		vec3 night_cloud_lit = mix(vec3(0.20, 0.28, 0.42), vec3(0.08, 0.10, 0.14), rain * 0.8);
		vec3 night_cloud_dark = vec3(0.032, 0.044, 0.068);
		vec3 night_cloud = mix(night_cloud_dark, night_cloud_lit, clamp(0.25 + n_detail * 0.45 + pow(moon_dot, 3.0) * 0.55, 0.0, 1.0) * (1.0 - rain * 0.62));

		vec3 cloud_col = mix(night_cloud, day_cloud, daylight);
		// Cloud silhouette blocks sky celestial discs behind it
		sky_col = mix(sky_col, cloud_col, cloud_alpha);

		// Sun disc + corona halo (occluded by rain & thick clouds)
		float sun_vis = (1.0 - rain * 0.78) * (1.0 - cloud_alpha * 0.76) * smoothstep(-0.08, 0.04, sdir.y) * up_mask;
		float sun_disc = smoothstep(0.9985, 0.99935, sun_dot);
		float sun_halo = pow(sun_dot, 28.0) * 0.34 + pow(sun_dot, 220.0) * 0.95;
		vec3 sun_tint = mix(vec3(1.0, 0.62, 0.28), vec3(1.0, 0.96, 0.86), clamp(sdir.y * 2.5, 0.0, 1.0));
		sky_col += sun_tint * (sun_halo + sun_disc * 4.2) * sun_vis;

		// Moon disc with subtle procedural craters + cool halo (occluded by rain & thick clouds)
		float moon_vis = (1.0 - rain * 0.75) * (1.0 - cloud_alpha * 0.72) * (1.0 - smoothstep(0.22, 0.75, daylight)) * smoothstep(-0.06, 0.05, mdir.y) * up_mask;
		float moon_disc = smoothstep(0.9987, 0.99925, moon_dot);
		float moon_crater = 0.84 + 0.16 * noise2(d.xy * 110.0 + d.z * 60.0);
		float moon_halo = pow(moon_dot, 22.0) * 0.20 + pow(moon_dot, 160.0) * 0.55;
		vec3 moon_col = vec3(0.86, 0.92, 1.0) * moon_crater;
		sky_col += (vec3(0.50, 0.66, 0.92) * moon_halo + moon_col * moon_disc * 2.4) * moon_vis;

		// Multi-layer twinkling starfield (visible on clear nights, dimmed by rain & clouds)
		float star_fade = (1.0 - smoothstep(0.06, 0.42, daylight)) * (1.0 - rain * 0.86) * (1.0 - cloud_alpha * 0.88) * smoothstep(0.04, 0.26, elev);
		if (star_fade > 0.01) {
			vec2 star_uv = vec2(atan(d.z, d.x) / 6.2831853 + 0.5, asin(clamp(d.y, -1.0, 1.0)) / 1.5707963);
			vec2 cell1 = star_uv * vec2(420.0, 190.0);
			vec2 id1 = floor(cell1);
			vec2 gv1 = fract(cell1) - 0.5;
			float h1 = hash21(id1);
			float twinkle1 = 0.68 + 0.32 * sin(time_sec * (1.8 + h1 * 4.5) + h1 * 42.0);
			float s1 = (1.0 - smoothstep(0.05, 0.18, length(gv1))) * step(0.986, h1) * twinkle1;

			vec2 cell2 = star_uv * vec2(880.0, 390.0);
			vec2 id2 = floor(cell2);
			vec2 gv2 = fract(cell2) - 0.5;
			float h2 = hash21(id2 + 73.1);
			float s2 = (1.0 - smoothstep(0.06, 0.20, length(gv2))) * step(0.991, h2) * 0.65;

			vec3 star_tint = mix(vec3(0.75, 0.86, 1.0), vec3(1.0, 0.94, 0.82), fract(h1 * 17.3));
			sky_col += star_tint * (s1 * 1.4 + s2) * star_fade;
		}
	}

	COLOR = sky_col;
}
