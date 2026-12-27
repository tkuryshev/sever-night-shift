shader_type spatial;
render_mode cull_disabled;
// Зимний ландшафт: снег на пологом, тёмные скалы с полками на крутом, мокрые камни у воды.

uniform float far_fade = 0.0;
varying vec3 wpos;
varying vec3 wn;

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
	return vnoise(p) * 0.55 + vnoise(p * 2.7 + 11.3) * 0.3 + vnoise(p * 7.1 + 3.7) * 0.15;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = NORMAL;
}

void fragment() {
	vec3 n = normalize(wn);
	float fine = 1.0 - smoothstep(0.05, 0.25, length(fwidth(wpos.xz)));
	// пласты породы и вертикальные кулуары, забитые снегом
	vec2 sp = vec2(wpos.x * 0.045 + wpos.z * 0.03, wpos.y * 0.2 + wpos.x * 0.02);
	float strata = fbm(sp);
	float blotch = fbm(wpos.xz * 0.04 + wpos.y * 0.03);
	float crack = fbm(vec2(wpos.x + wpos.z, wpos.y * 0.25) * 0.55);
	float gully = fbm(vec2((wpos.x - wpos.z) * 0.085 + blotch * 2.0, wpos.y * 0.012));
	float steep = 1.0 - n.y;
	float rockness = smoothstep(0.23, 0.42, steep + (strata - 0.5) * 0.2 + (blotch - 0.5) * 0.3);
	rockness *= 1.0 - smoothstep(0.55, 0.7, gully) * 0.85 * (1.0 - smoothstep(0.55, 0.8, steep));
	float ledge = smoothstep(0.62, 0.76, vnoise(vec2(wpos.x * 0.11 - wpos.z * 0.06, wpos.y * 0.45 + vnoise(wpos.xz * 0.12) * 3.0)));
	rockness *= 1.0 - ledge * 0.6;
	vec3 rock = mix(vec3(0.085, 0.09, 0.105), vec3(0.23, 0.215, 0.205), strata * 0.6 + crack * 0.5);
	rock *= 0.82 + 0.36 * mix(0.5, vnoise(vec2(wpos.x + wpos.z, wpos.y) * 2.3), fine);
	vec3 snow = mix(vec3(0.72, 0.775, 0.87), vec3(0.85, 0.875, 0.92), fbm(wpos.xz * 0.13));
	// сухая трава и кустарничек, торчащие из снега
	float tuft = smoothstep(0.74, 0.88, vnoise(wpos.xz * 0.11)) * smoothstep(0.7, 0.85, vnoise(wpos.xz * 11.0)) * fine;
	tuft *= 1.0 - smoothstep(55.0, 90.0, wpos.y);
	snow = mix(snow, vec3(0.2, 0.15, 0.09), tuft * 0.6);
	// дальние лесистые склоны
	float forest = far_fade * smoothstep(3.0, 14.0, wpos.y) * (1.0 - smoothstep(70.0, 130.0, wpos.y + blotch * 40.0));
	snow = mix(snow, vec3(0.13, 0.14, 0.17), forest * smoothstep(0.42, 0.62, fbm(wpos.xz * 0.03)) * 0.8);
	vec3 col = mix(snow, rock, rockness);
	// приливная полоса: мокрый камень и водоросли
	float tide = 1.0 - smoothstep(0.55, 1.25, wpos.y + (vnoise(wpos.xz * 0.9) - 0.5) * 0.9);
	vec3 wet = mix(vec3(0.018, 0.02, 0.022), vec3(0.075, 0.062, 0.035), vnoise(wpos.xz * 1.7));
	col = mix(col, wet, tide);
	ALBEDO = col;
	ROUGHNESS = mix(mix(0.88, 0.75, rockness), 0.35, tide);
	SPECULAR = 0.2;
	float o = 0.25;
	float b = mix(0.25, 0.9, rockness);
	float c0 = fbm(wpos.xz * 0.9 + wpos.y * 0.7);
	float cx = fbm((wpos.xz + vec2(o, 0.0)) * 0.9 + wpos.y * 0.7);
	float cz = fbm((wpos.xz + vec2(0.0, o)) * 0.9 + wpos.y * 0.7);
	vec3 nn = normalize(n + vec3(c0 - cx, 0.0, c0 - cz) * b * 1.6 * fine);
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}
