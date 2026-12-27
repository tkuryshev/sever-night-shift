shader_type spatial;
// Валуны: мокрый тёмный камень, лишайник и мягкая снежная шапка по нормали.
varying vec3 wpos;
varying vec3 wn;
float hash31(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}
float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), f.x), mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), f.x), mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 n = normalize(wn);
	float a = vnoise(wpos * 2.1);
	float b = vnoise(wpos * 7.0);
	float c = vnoise(wpos * 0.7);
	vec3 rock = mix(vec3(0.085, 0.088, 0.095), vec3(0.21, 0.2, 0.19), a * 0.7 + c * 0.4) * (0.8 + 0.4 * b);
	float cover = smoothstep(0.5, 0.72, n.y + (a - 0.5) * 0.45 + (b - 0.5) * 0.15) * smoothstep(0.35, 0.8, wpos.y);
	float wet = 1.0 - smoothstep(0.35, 1.0, wpos.y + (a - 0.5) * 0.5);
	rock = mix(rock, vec3(0.022, 0.024, 0.022), wet);
	ALBEDO = mix(rock, vec3(0.8, 0.835, 0.9), cover);
	ROUGHNESS = mix(mix(0.9, 0.3, wet), 0.9, cover);
	SPECULAR = 0.25;
	vec3 nn = normalize(n + (vec3(vnoise(wpos * 5.0 + 3.0), vnoise(wpos * 5.0 + 17.0), vnoise(wpos * 5.0 + 29.0)) - 0.5) * (1.0 - cover) * 0.8);
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}
