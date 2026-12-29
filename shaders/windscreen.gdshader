shader_type spatial;
// Лобовое стекло изнутри: лёгкий отсвет, наледь по краям и капли вне дуг дворников.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;

uniform float wet = 0.5;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 m = UV * vec2(2.3, 0.95);
	// зоны щёток: секторы вокруг осей дворников
	float swept = 0.0;
	for (int i = 0; i < 2; i++) {
		vec2 pivot = vec2(i == 0 ? 0.43 : 1.37, -0.02);
		float r = distance(m, pivot);
		swept = max(swept, smoothstep(0.82, 0.74, r) * smoothstep(0.1, 0.2, r));
	}
	float edge = min(min(m.x, 2.3 - m.x), min(m.y * 1.6, (0.95 - m.y) * 1.8));
	float frost = smoothstep(0.2, 0.0, edge + noise(m * 14.0) * 0.12 + noise(m * 51.0) * 0.07 - 0.07) * (1.0 - swept * 0.8);
	vec2 cell = floor(m * 46.0);
	vec2 local = fract(m * 46.0) - 0.5 - (vec2(hash(cell), hash(cell + 3.1)) - 0.5) * 0.5;
	float drop = step(0.93 - wet * 0.05, hash(cell + 7.7)) * smoothstep(0.24, 0.08, length(local)) * (1.0 - swept);
	ALBEDO = mix(vec3(0.45, 0.55, 0.7), vec3(0.78, 0.84, 0.95), frost);
	ALPHA = clamp(0.012 + frost * 0.55 + drop * 0.16, 0.0, 0.7);
}
