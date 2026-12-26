extends RefCounted
## Кэш материалов. Износ краски - триплanarный процедурный шум, без внешних текстур.

static var _cache := {}


static func std(key: String, color: Color, roughness := 0.8, metallic := 0.0) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	_cache[key] = m
	return m


static func worn(key: String, color: Color, roughness: float, metallic: float, scale := 0.45) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := std(key, color, roughness, metallic)
	var noise := FastNoiseLite.new()
	noise.seed = hash(key) & 0xffff
	noise.frequency = 0.02
	noise.fractal_octaves = 5
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.3, 0.42, 1.0])
	ramp.colors = PackedColorArray([Color(0.62, 0.56, 0.5), Color(0.8, 0.77, 0.72), Color(0.95, 0.95, 0.95), Color(1, 1, 1)])
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.noise = noise
	tex.color_ramp = ramp
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * scale
	return m


static func glow(key: String, color: Color, energy := 2.0) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := std(key, color * 0.5, 0.4, 0.0)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


static func glass(key: String, color: Color) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var m := std(key, color, 0.08, 0.35)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


# Палитра игры
static func paint() -> StandardMaterial3D:
	return worn("paint", Color(0.78, 0.47, 0.08), 0.48, 0.25)


static func paint_dark() -> StandardMaterial3D:
	return worn("paint_dark", Color(0.11, 0.12, 0.13), 0.6, 0.3)


static func rubber() -> StandardMaterial3D:
	return std("rubber", Color(0.028, 0.03, 0.033), 0.94)


static func steel() -> StandardMaterial3D:
	return worn("steel", Color(0.42, 0.44, 0.46), 0.42, 0.85, 1.1)


static func edge_steel() -> StandardMaterial3D:
	return worn("edge_steel", Color(0.62, 0.63, 0.65), 0.3, 0.9, 1.6)


static func chrome() -> StandardMaterial3D:
	return std("chrome", Color(0.82, 0.85, 0.9), 0.12, 1.0)


static func black() -> StandardMaterial3D:
	return std("black", Color(0.015, 0.017, 0.02), 0.7)


static func snow() -> StandardMaterial3D:
	return std("snow", Color(0.78, 0.83, 0.9), 0.9)
