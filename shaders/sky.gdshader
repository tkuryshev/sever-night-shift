shader_type sky;
// Северная ночь: градиент, звёзды и неподвижные ленты сияния (без TIME - небо не пересчитывается).

uniform vec3 top_color : source_color = vec3(0.012, 0.022, 0.06);
uniform vec3 horizon_color : source_color = vec3(0.06, 0.085, 0.15);
uniform float aurora = 0.6;
uniform float stars = 1.0;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(vec3(i, 1.0)), hash(vec3(i + vec2(1.0, 0.0), 1.0)), f.x),
		mix(hash(vec3(i + vec2(0.0, 1.0), 1.0)), hash(vec3(i + vec2(1.0, 1.0), 1.0)), f.x), f.y);
}

void sky() {
	vec3 d = EYEDIR;
	float up = max(d.y, 0.0);
	vec3 col = mix(horizon_color, top_color, pow(up, 0.45));
	if (d.y > 0.02) {
		vec3 cell = floor(d * 260.0);
		float s = step(0.9965, hash(cell));
		col += vec3(0.75, 0.82, 1.0) * s * hash(cell + 7.0) * stars * smoothstep(0.03, 0.25, up);
		float az = atan(d.x, -d.z);
		for (int k = 0; k < 3; k++) {
			float fk = float(k);
			float base = 0.1 + fk * 0.11 + 0.09 * sin(az * (2.0 + fk) + fk * 2.1) + 0.05 * noise(vec2(az * 5.0, fk * 9.0));
			float h = up - base;
			float ray = 0.45 + 0.75 * noise(vec2(az * 34.0 + fk * 13.0 + h * 3.0, fk));
			float band = smoothstep(-0.015, 0.012, h) * exp(-max(h, 0.0) * 9.0);
			float patch = smoothstep(0.25, 0.75, noise(vec2(az * 1.7 + fk * 4.0, 3.0)));
			vec3 tint = mix(vec3(0.05, 0.85, 0.42), vec3(0.35, 0.12, 0.65), smoothstep(0.0, 0.2, h));
			col += tint * band * ray * patch * aurora * (0.75 - fk * 0.18);
		}
	}
	col = mix(col, horizon_color * 0.55, smoothstep(0.0, -0.25, d.y));
	COLOR = col;
}
