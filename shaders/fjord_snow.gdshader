shader_type spatial;
render_mode cull_back;
// Тайл снега на рельефе: основание берётся из static_tex (R высота, G поперечное смещение,
// B пробег, A расстояние до кромки), снег - из height_tex / density_tex с каймой в 1 ячейку.

uniform sampler2D static_tex : filter_linear, repeat_disable;
uniform sampler2D height_tex : filter_nearest, repeat_disable;
uniform sampler2D density_tex : filter_nearest, repeat_disable;
uniform float marks = 0.0;
uniform float cells = 64.0;

varying vec3 wpos;
varying vec3 wnormal;
varying float thickness;
varying float density;
varying vec4 info;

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
float H(ivec2 p) {
	return texelFetch(height_tex, p + ivec2(1), 0).r;
}
vec4 S(vec2 local) {
	// static_tex: 33x33 отсчётов на 8 м
	return textureLod(static_tex, (local * 4.0 + 0.5) / 33.0, 0.0);
}

void vertex() {
	// VERTEX.xz - локальные метры 0..8
	vec2 local = VERTEX.xz;
	ivec2 q = ivec2(floor(local / 0.125 - 0.5 + 0.001));
	q = clamp(q, ivec2(-1), ivec2(63));
	// вершина между четырьмя ячейками: непрерывно на стыке тайлов
	ivec2 a = ivec2(floor(local / 0.125 + 0.001)) - ivec2(1);
	a = clamp(a, ivec2(-1), ivec2(63));
	float h = 0.25 * (H(a) + H(a + ivec2(1, 0)) + H(a + ivec2(0, 1)) + H(a + ivec2(1, 1)));
	float rho = texelFetch(density_tex, a + ivec2(1), 0).r;
	if (cells < 32.0) {
		h = H(clamp(ivec2(local / 0.125), ivec2(0), ivec2(63)));
	}
	info = S(local);
	thickness = h;
	density = rho;
	float base = info.r;
	float dx = H(a) + H(a + ivec2(0, 1)) - H(a + ivec2(1, 0)) - H(a + ivec2(1, 1));
	float dz = H(a) + H(a + ivec2(1, 0)) - H(a + ivec2(0, 1)) - H(a + ivec2(1, 1));
	float bx = S(local + vec2(-0.25, 0.0)).r - S(local + vec2(0.25, 0.0)).r;
	float bz = S(local + vec2(0.0, -0.25)).r - S(local + vec2(0.0, 0.25)).r;
	wnormal = normalize(vec3(dx * 0.5 / 0.125 + bx * 2.0, 1.0, dz * 0.5 / 0.125 + bz * 2.0));
	NORMAL = wnormal;
	VERTEX.y = base + (h > 0.004 ? h : 0.012);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float lat = info.g;
	float s = info.b;
	float e = info.a;
	if (e > 3.75) discard;
	if (e > 0.15 && thickness < 0.02) discard;
	float fine = 1.0 - smoothstep(0.015, 0.06, length(fwidth(p)));
	float grain = mix(0.5, vnoise(p * 23.0), fine);
	float lumps = vnoise(p * 5.5);
	float broad = vnoise(p * 0.35);
	float cover = smoothstep(0.006, 0.05, thickness + (vnoise(p * 4.0) - 0.5) * 0.02);
	// асфальт, норвежская жёлтая осевая и белые боковые
	mat2 r = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	float n = vnoise(r * p * 0.55) * 0.65 + vnoise(r * r * p * 1.7) * 0.25 + mix(0.5, vnoise(p * 31.0), fine) * 0.1;
	vec3 road = mix(vec3(0.145, 0.158, 0.182), vec3(0.205, 0.22, 0.25), n);
	if (marks > 0.5 && e < 0.0) {
		float dash = step(fract(s / 12.0), 0.33);
		float center = (1.0 - smoothstep(0.05, 0.09, abs(lat))) * dash;
		float side = (1.0 - smoothstep(0.05, 0.09, abs(e + 0.3))) * step(fract(s / 2.0), 0.5);
		road = mix(road, vec3(0.62, 0.45, 0.07), center * 0.9);
		road = mix(road, vec3(0.6, 0.63, 0.66), side * 0.8);
	}
	vec3 snow = mix(vec3(0.74, 0.79, 0.87), vec3(0.85, 0.875, 0.92), broad);
	snow = mix(snow, vec3(0.50, 0.57, 0.69), smoothstep(215.0, 390.0, density));
	// накатанные колеи на проезжей части
	if (e < -0.2 && abs(lat) < 3.6) {
		float w = (vnoise(vec2(s * 0.07, lat * 0.6)) - 0.5) * 0.35;
		float rut = 1.0 - smoothstep(0.14, 0.42, abs(abs(abs(lat + w) - 1.7) - 0.75));
		float thin = 1.0 - smoothstep(0.05, 0.14, thickness);
		snow = mix(snow, vec3(0.42, 0.47, 0.56), rut * thin * (0.3 + 0.4 * vnoise(vec2(s * 1.3, lat * 9.0))));
		// едва заметные следы прошлых машин и на свежем снегу
		snow *= 1.0 - rut * (1.0 - thin) * 0.07;
		cover *= 1.0 - rut * thin * smoothstep(0.6, 0.9, vnoise(p * 0.8)) * 0.65;
	}
	snow *= 0.93 + 0.11 * grain;
	// на расчищенном остаются белёсые прожилки укатанного снега
	float residue = smoothstep(0.52, 0.82, vnoise(vec2(s * 0.35, lat * 5.0)) * 0.7 + vnoise(p * 2.3) * 0.4);
	road = mix(road, vec3(0.5, 0.55, 0.64), residue * 0.55);
	ALBEDO = mix(road, snow, cover);
	ROUGHNESS = mix(0.45, 0.84, cover);
	SPECULAR = 0.22;
	float o = 0.035;
	float gx = vnoise((p + vec2(o, 0.0)) * 5.5) - lumps + (vnoise((p + vec2(o, 0.0)) * 23.0) - grain) * 0.25 * fine;
	float gz = vnoise((p + vec2(0.0, o)) * 5.5) - lumps + (vnoise((p + vec2(0.0, o)) * 23.0) - grain) * 0.25 * fine;
	vec3 nn = normalize(wnormal + vec3(-gx, 0.0, -gz) * 0.55 * cover * (0.3 + 0.7 * fine));
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
	float spark = step(0.987, hash21(floor(p * 60.0))) * cover;
	ROUGHNESS = mix(ROUGHNESS, 0.35, spark * fine);
}
