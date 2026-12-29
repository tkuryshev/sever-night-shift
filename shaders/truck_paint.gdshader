shader_type spatial;
// Крашеный металл зимой: глянцевая эмаль сверху, соляные брызги и наледь по низу.
// Координаты берутся в системе модели, поэтому грязь не "плывёт" при движении.
render_mode blend_mix, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform vec3 paint : source_color = vec3(0.9, 0.33, 0.02);
uniform vec3 glow = vec3(0.0);
uniform float roughness = 0.28;
uniform float metallic = 0.15;
uniform float dirt_low = 0.7;    // высота, где грязь полная
uniform float dirt_high = 1.9;   // выше почти чисто
uniform float dirt_amount = 1.0;

varying vec3 local;
varying vec3 local_normal;

void vertex() {
	local = VERTEX;
	local_normal = NORMAL;
}

float tri(float scale) {
	vec3 w = pow(abs(local_normal), vec3(4.0));
	w /= (w.x + w.y + w.z);
	return texture(grain, local.zy * scale).r * w.x + texture(grain, local.xz * scale).r * w.y + texture(grain, local.xy * scale).r * w.z;
}

void fragment() {
	float big = tri(0.55);
	float mid = tri(1.9);
	float fine = tri(7.3);
	float low = 1.0 - smoothstep(dirt_low, dirt_high, local.y + (big - 0.5) * 0.7);
	// брызги из-под колёс: плотный низ и отдельные капли выше
	float splash = clamp(low * smoothstep(0.3, 0.72, mid * 0.6 + fine * 0.55) * 1.25
		+ low * low * 0.45 + step(0.78, fine) * low * 0.5, 0.0, 1.0) * dirt_amount;
	float ice = smoothstep(0.66, 0.8, fine * 0.6 + mid * 0.4) * low * low * dirt_amount;
	vec3 salt = mix(vec3(0.16, 0.13, 0.11), vec3(0.42, 0.42, 0.43), big);
	vec3 color = paint * (0.9 + 0.16 * big);
	color = mix(color, salt, splash * 0.85);
	color = mix(color, vec3(0.8, 0.85, 0.93), ice);
	ALBEDO = color;
	ROUGHNESS = mix(roughness + mid * 0.07, 0.9, max(splash, ice));
	METALLIC = metallic * (1.0 - splash);
	EMISSION = glow * (1.0 - splash * 0.8);
}
