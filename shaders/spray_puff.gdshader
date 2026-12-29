shader_type spatial;
// Клочья и снежная пыль: повёрнутые к камере рваные пятна. INSTANCE_CUSTOM.x - поворот.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;

uniform sampler2D puff : filter_linear_mipmap;
uniform vec3 base_color : source_color = vec3(0.74, 0.8, 0.92);
uniform vec3 lamp_a;
uniform vec3 lamp_b;
uniform vec3 beacon_pos;
uniform float beacon = 0.0;
varying float amber;

varying float lamp;

void vertex() {
	float a = INSTANCE_CUSTOM.x;
	vec2 p = VERTEX.xy;
	p = vec2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a));
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 world = MODEL_MATRIX[3].xyz;
	lamp = min(exp(-distance(world, lamp_a) * 0.22) + exp(-distance(world, lamp_b) * 0.22), 1.0);
	amber = beacon * exp(-distance(world, beacon_pos) * 0.3);
	vec4 view = VIEW_MATRIX * vec4(world, 1.0);
	view.xy += p * size;
	POSITION = PROJECTION_MATRIX * view;
	VERTEX = view.xyz;
}

void fragment() {
	float t = texture(puff, UV).a;
	// верх клочка светлее, низ в тени
	ALBEDO = base_color * mix(vec3(1.18), vec3(0.72, 0.78, 0.92), UV.y) + vec3(0.3, 0.26, 0.19) * lamp * 0.4 + vec3(0.55, 0.26, 0.0) * amber;
	ALPHA = t * COLOR.a * smoothstep(0.9, 4.0, -VERTEX.z);
}
