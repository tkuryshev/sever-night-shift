// Асфальт и разметка: общий для земли и тонкого слоя снега, чтобы переход был без шва.
uniform float markings = 1.0;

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

float line_mask(float d, float half_width) {
	float aa = max(fwidth(d), 0.005);
	return 1.0 - smoothstep(half_width - aa, half_width + aa, abs(d));
}

vec3 asphalt_color(vec2 p) {
	// Мелкое зерно гасится вдали, чтобы асфальт не мерцал
	float fine = 1.0 - smoothstep(0.012, 0.04, length(fwidth(p)));
	mat2 r = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));  // поворот октав прячет решётку шума
	float n = vnoise(r * p * 0.55) * 0.65 + vnoise(r * r * p * 1.7) * 0.25 + mix(0.5, vnoise(p * 31.0), fine) * 0.1;
	vec3 col = mix(vec3(0.125, 0.14, 0.168), vec3(0.165, 0.178, 0.205), n);
	col += (mix(0.5, vnoise(r * p * 47.0), fine) - 0.5) * 0.03;
	if (markings > 0.5) {
		float paint = 0.0;
		// Парковочные места
		if (p.x > 5.2 && p.x < 9.5 && p.y > -10.2 && p.y < 1.2) {
			float cell = mod(p.y + 10.0, 2.75);
			paint = max(paint, line_mask(min(cell, 2.75 - cell), 0.06));
		}
		// Осевая и стоп-линия у ворот
		if (p.y > -9.0 && p.y < 15.0 && fract(p.y / 2.5) < 0.6) {
			paint = max(paint, line_mask(p.x + 0.5, 0.06));
		}
		if (p.x > -6.6 && p.x < -1.4) {
			paint = max(paint, line_mask(p.y + 14.4, 0.12));
		}
		vec3 paint_col = vec3(0.55, 0.5, 0.33) * (0.75 + 0.35 * vnoise(p * 9.0));
		col = mix(col, paint_col, paint);
	}
	return col;
}
