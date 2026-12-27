shader_type spatial;
// Деревянная обшивка: вертикальная «доска с нащельником» или горизонтальная внахлёст.

uniform vec3 color : source_color = vec3(0.4, 0.07, 0.05);
uniform float horizontal = 0.0;
uniform float board = 0.17;
uniform float rough = 0.82;
varying vec3 wpos;
varying vec3 wn;

float hash11(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash11(i.x + i.y * 57.0);
	float b = hash11(i.x + 1.0 + i.y * 57.0);
	float c = hash11(i.x + (i.y + 1.0) * 57.0);
	float d = hash11(i.x + 1.0 + (i.y + 1.0) * 57.0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec3 n = normalize(wn);
	vec3 t = normalize(cross(vec3(0.0, 1.0, 0.0), n) + vec3(1e-5, 0.0, 0.0));
	float u = dot(wpos, t);
	float c = mix(u, wpos.y, horizontal) / board;
	float fine = 1.0 - smoothstep(0.25, 0.6, fwidth(c));
	float f = fract(c);
	float groove = (1.0 - smoothstep(0.02, 0.1, f)) * fine;
	float lip = smoothstep(0.78, 0.86, f) * fine;
	float tone = mix(1.0, 0.87 + 0.26 * hash11(floor(c)), fine);
	float grain = vnoise(vec2(u * 3.0, wpos.y * 3.0));
	float streak = vnoise(vec2(u * 9.0, wpos.y * 0.7));
	vec3 col = color * tone * (0.86 + 0.18 * grain + 0.1 * streak);
	col *= 1.0 - groove * 0.55;
	col *= 1.0 + lip * 0.18;
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.25;
	vec3 bend = horizontal > 0.5 ? vec3(0.0, 1.0, 0.0) : t;
	vec3 nn = normalize(n + bend * (groove * -0.5 + lip * 0.45));
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}
