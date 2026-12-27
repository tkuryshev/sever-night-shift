shader_type spatial;
render_mode cull_back, specular_schlick_ggx;
// Тёмная вода фьорда: рябь и отражение неба по Френелю (без экранных отражений).

uniform vec3 deep : source_color = vec3(0.012, 0.035, 0.05);
uniform vec3 sky_top : source_color = vec3(0.13, 0.22, 0.4);
uniform vec3 sky_low : source_color = vec3(0.62, 0.5, 0.56);
varying vec3 wpos;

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
float waves(vec2 p, float t) {
	mat2 r = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	float h = vnoise(p * vec2(0.16, 0.34) + vec2(t * 0.12, t * 0.25)) * 0.55;
	h += vnoise(r * p * 0.75 + vec2(-t * 0.35, t * 0.3)) * 0.2;
	h += vnoise(r * r * p * 2.1 + vec2(t * 0.6, -t * 0.4)) * 0.07;
	return h;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float t = TIME;
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	float o = 0.15;
	float h = waves(p, t);
	float k = 1.0 / (1.0 + dist * 0.006);
	vec3 n = normalize(vec3((h - waves(p + vec2(o, 0.0), t)) * 2.4 * k, 1.0, (h - waves(p + vec2(0.0, o), t)) * 2.4 * k));
	vec3 view = normalize(CAMERA_POSITION_WORLD - wpos);
	vec3 refl = reflect(-view, n);
	float fres = 0.03 + 0.97 * pow(1.0 - clamp(dot(view, n), 0.0, 1.0), 4.0);
	vec3 sky = mix(sky_low, sky_top, smoothstep(0.02, 0.45, refl.y));
	// отражение заснеженных гор на том берегу
	float mount = 1.0 - smoothstep(0.06, 0.16, refl.y + (vnoise(vec2(refl.x * 9.0, 0.0)) - 0.5) * 0.09);
	sky = mix(sky, vec3(0.14, 0.18, 0.27), mount * step(0.0, refl.z) * 0.75);
	ALBEDO = deep * (1.0 - fres);
	EMISSION = sky * fres * 0.75;
	ROUGHNESS = 0.12;
	SPECULAR = 0.5;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
