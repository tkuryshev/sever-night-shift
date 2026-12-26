shader_type spatial;
render_mode cull_back;
#include "res://shaders/ground_common.gdshaderinc"

uniform sampler2D height_tex : filter_nearest, repeat_disable;
uniform sampler2D density_tex : filter_nearest, repeat_disable;
uniform vec2 grid_origin;
uniform float cell_size = 0.125;
uniform ivec2 grid_size = ivec2(256, 320);

varying vec3 wpos;
varying vec3 wnormal;
varying float thickness;
varying float density;

float H(ivec2 p) {
	return texelFetch(height_tex, clamp(p, ivec2(0), grid_size - ivec2(1)), 0).r;
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ivec2 p = ivec2(floor((w.xz - grid_origin) / cell_size));
	ivec2 q = clamp(p, ivec2(0), grid_size - ivec2(1));
	float h = H(q);
	thickness = h;
	density = texelFetch(density_tex, q, 0).r;
	// Крайние вершины тянутся к границе площадки, чтобы не было щели с внешним снегом
	vec2 pos = grid_origin + (vec2(q) + 0.5) * cell_size;
	if (q.x == 0) pos.x = grid_origin.x;
	if (q.y == 0) pos.y = grid_origin.y;
	if (q.x == grid_size.x - 1) pos.x = grid_origin.x + float(grid_size.x) * cell_size;
	if (q.y == grid_size.y - 1) pos.y = grid_origin.y + float(grid_size.y) * cell_size;
	VERTEX.xz = pos - MODEL_MATRIX[3].xz;
	VERTEX.y = h > 0.004 ? h : -0.035;
	float dx = H(q + ivec2(-1, 0)) - H(q + ivec2(1, 0));
	float dz = H(q + ivec2(0, -1)) - H(q + ivec2(0, 1));
	wnormal = normalize(vec3(dx, 2.0 * cell_size, dz));
	NORMAL = wnormal;
	wpos = vec3(pos.x, VERTEX.y, pos.y);
}

void fragment() {
	vec2 p = wpos.xz;
	float fine = 1.0 - smoothstep(0.015, 0.05, length(fwidth(p)));
	float grain = mix(0.5, vnoise(p * 23.0), fine);
	float lumps = vnoise(p * 5.5);
	float broad = vnoise(p * 0.45);
	float cover = smoothstep(0.006, 0.046, thickness + (vnoise(p * 4.0) - 0.5) * 0.016);
	vec3 snow = mix(vec3(0.80, 0.84, 0.91), vec3(0.88, 0.9, 0.94), broad);
	// Уплотнённый снег (колея, вал) темнее и чуть синее
	snow = mix(snow, vec3(0.55, 0.62, 0.74), smoothstep(215.0, 390.0, density));
	snow *= 0.93 + 0.1 * grain;
	ALBEDO = mix(asphalt_color(p), snow, cover);
	ROUGHNESS = mix(0.55, 0.82, cover);
	SPECULAR = 0.25;
	// Мягкая зернистость в нормали (не влияет на физику)
	float e = 0.035;
	float gx = vnoise((p + vec2(e, 0.0)) * 5.5) - lumps + (vnoise((p + vec2(e, 0.0)) * 23.0) - grain) * 0.25 * fine;
	float gz = vnoise((p + vec2(0.0, e)) * 5.5) - lumps + (vnoise((p + vec2(0.0, e)) * 23.0) - grain) * 0.25 * fine;
	vec3 n = normalize(wnormal + vec3(-gx, 0.0, -gz) * 0.55 * cover);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	// Редкие искры на свежем снегу
	float spark = step(0.985, hash21(floor(p * 60.0))) * cover;
	ROUGHNESS = mix(ROUGHNESS, 0.4, spark * fine);
}
