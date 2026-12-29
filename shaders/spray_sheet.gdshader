shader_type spatial;
// Непрерывная пелена снега. UV.x - момент вылета (рисунок едет вместе с веществом),
// UV.y - положение по ширине струи. COLOR: r - мощность, g - возраст, b - край.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;

uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform vec3 base_color : source_color = vec3(0.72, 0.78, 0.9);
uniform vec3 lamp_a;
uniform vec3 lamp_b;
uniform float layer = 0.0;
uniform vec3 beacon_pos;
uniform float beacon = 0.0;

varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float age = COLOR.g;
	vec2 uv = vec2(UV.x * 1.35 + layer * 0.37, UV.y * 0.9 + layer * 0.21);
	float big = texture(grain, uv * vec2(1.0, 0.8)).r;
	float fine = texture(grain, uv * vec2(4.3, 3.1) + vec2(age * 0.25, 0.0)).r;
	float dust = texture(grain, uv * vec2(13.0, 9.0) - vec2(0.0, age * 0.4)).r;
	float n = big * 0.5 + fine * 0.34 + dust * 0.16;
	// чем старше снег, тем сильнее пелена рвётся на пряди и крупу
	float threshold = mix(0.13, 0.57, age);
	float alpha = smoothstep(threshold, threshold + 0.16, n) * COLOR.r * COLOR.b;
	// плотный корень струи у самого отвала
	alpha = max(alpha, COLOR.r * COLOR.b * smoothstep(0.3, 0.02, age) * (0.55 + fine));
	alpha *= (1.0 - smoothstep(0.72, 1.0, age)) * smoothstep(0.0, 0.012, age);
	alpha *= smoothstep(0.7, 2.6, length(VERTEX));
	float lamp = exp(-distance(world, lamp_a) * 0.22) + exp(-distance(world, lamp_b) * 0.22);
	// объём: низ и впадины в синей тени, гребни прядей освещены - иначе белое на белом не читается
	float relief = texture(grain, (uv + vec2(0.0, 0.06)) * vec2(1.0, 0.8)).r - big;
	float light = clamp(0.5 + relief * 3.2 + (fine - 0.5) * 1.5 - UV.y * 0.12, 0.0, 1.0);
	vec3 color = mix(base_color * vec3(0.55, 0.62, 0.78), base_color * 1.3, light) + vec3(0.25) * step(0.7, dust);
	// янтарные вспышки маяков на снежной пыли
	ALBEDO = color + vec3(0.3, 0.26, 0.19) * min(lamp, 1.0) * 0.4 + vec3(0.55, 0.26, 0.0) * beacon * exp(-distance(world, beacon_pos) * 0.3);
	ALPHA = clamp(alpha, 0.0, 0.97);
}
