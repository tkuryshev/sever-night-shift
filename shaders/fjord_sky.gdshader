shader_type sky;
// Полярные сумерки: розово-оранжевая заря на юго-западе, холодный синий зенит, перистые облака.

uniform vec3 sun_side = vec3(-0.55, 0.0, 0.83);

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += vnoise(p) * a;
		p = p * 2.15 + 7.1;
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = EYEDIR;
	float up = max(d.y, 0.0);
	float toward = pow(clamp(dot(normalize(vec3(d.x, 0.0, d.z) + vec3(1e-4)), normalize(sun_side)) * 0.5 + 0.5, 0.0, 1.0), 2.2);
	vec3 low = mix(vec3(0.30, 0.37, 0.56), vec3(1.0, 0.50, 0.27), toward);
	vec3 mid = mix(vec3(0.20, 0.28, 0.48), vec3(0.72, 0.36, 0.50), toward);
	vec3 top = vec3(0.045, 0.085, 0.2);
	vec3 col = mix(low, mid, smoothstep(0.0, 0.14, up));
	col = mix(col, top, smoothstep(0.09, 0.62, up));
	// перистые полосы, подсвеченные снизу
	vec2 cp = d.xz / (up + 0.16);
	float c = fbm(vec2(cp.x * 0.7 + cp.y * 0.35, cp.y * 2.6 - cp.x * 0.5));
	float cloud = smoothstep(0.5, 0.82, c) * smoothstep(0.015, 0.11, up) * (1.0 - smoothstep(0.45, 0.8, up));
	vec3 lit = mix(vec3(0.34, 0.36, 0.52), vec3(1.0, 0.44, 0.36), toward);
	col = mix(col, lit, cloud * 0.8);
	vec2 sp = d.xz / (up + 0.4) * 190.0;
	float star = step(0.9965, hash21(floor(sp))) * smoothstep(0.34, 0.7, up);
	col += vec3(star * 0.45);
	if (d.y < 0.0) {
		col = mix(low * 0.6, vec3(0.05, 0.07, 0.12), smoothstep(0.0, 0.25, -d.y));
	}
	COLOR = col;
}
