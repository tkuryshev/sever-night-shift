shader_type spatial;
#include "res://shaders/ground_common.gdshaderinc"

varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	ALBEDO = asphalt_color(world_xz);
	// Влажный асфальт отражает свет фар мягкими пятнами
	ROUGHNESS = mix(0.6, 0.82, vnoise(world_xz * 0.6));
	SPECULAR = 0.35;
}
