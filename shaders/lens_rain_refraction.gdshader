shader_type canvas_item;
// Prompt #11: Refraction — sliding water droplets refracting the scene on the camera lens during rain.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float rain_amount = 0.0;
uniform float speed_norm = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 drop_layer(vec2 uv, float t, float scale) {
	vec2 asp = vec2(16.0 / 9.0, 1.0);
	vec2 st = uv * asp * scale;
	vec2 gv = fract(st) - 0.5;
	vec2 id = floor(st);
	float n = hash21(id);
	if (n > 0.72) {
		return vec2(0.0);
	}
	float y_scroll = fract(t * (0.28 + n * 0.45) + n * 6.28);
	vec2 drop_pos = vec2((n - 0.5) * 0.55, 0.5 - y_scroll);
	vec2 d = gv - drop_pos;
	d.y *= 1.35;
	float r = 0.14 * (0.65 + 0.5 * fract(n * 17.3));
	float mask = smoothstep(r, r * 0.35, length(d));
	// Tiny trailing bead behind moving lens droplet
	vec2 td = gv - vec2(drop_pos.x, drop_pos.y + 0.18);
	float trail = smoothstep(r * 0.52, r * 0.15, length(td)) * 0.55;
	vec2 nrm = d / max(r, 0.01);
	return nrm * (mask + trail);
}

void fragment() {
	if (rain_amount <= 0.05) {
		discard;
	}
	float t = TIME * (0.75 + speed_norm * 1.15);
	vec2 off1 = drop_layer(SCREEN_UV, t, 6.5);
	vec2 off2 = drop_layer(SCREEN_UV + vec2(0.37, 0.19), t * 1.3, 11.0) * 0.65;
	vec2 offset = (off1 + off2) * 0.018 * rain_amount;
	float spec = clamp(length(off1 + off2) * 0.25 * rain_amount, 0.0, 0.22);
	vec3 refracted = texture(screen_tex, clamp(SCREEN_UV - offset, vec2(0.002), vec2(0.998))).rgb;
	COLOR = vec4(refracted + vec3(spec), clamp(length(off1 + off2) * 0.92 * rain_amount, 0.0, 0.85));
}
