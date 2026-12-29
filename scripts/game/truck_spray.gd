extends Node3D
## Снежная струя скоростного отвала. Только картинка: масса переносится моделью снега,
## но по той же баллистике и из той же точки схода, поэтому струя падает туда же.
##
## Три слоя: пелена (сетка по истории выброса), неровные комья и оседающая пыль.

const Truck = preload("res://scripts/vehicle/truck.gd")

const ROWS := 26
const STRANDS := 9
const CHUNKS := 420          # на каждую из трёх форм
const PUFFS := 260
const GRAINS := 700

var sheets: Array[MeshInstance3D] = []
var sheet_mats: Array[ShaderMaterial] = []
var chunk_sets: Array = []       # {mm, p, v, life, size, spin, next}
var puffs: Dictionary
var grains: Dictionary
var puff_mat: ShaderMaterial
var grain_mat: ShaderMaterial
var _rng := RandomNumberGenerator.new()
var _last_time := -1.0
var _acc := [0.0, 0.0, 0.0, 0.0, 0.0]
var density := 1.0              # настройка качества: сколько частиц рождать
var live := 0                    # живых частиц (для тестов)


func _ready() -> void:
	# частицы живут в мировых координатах; сдвиг родителя (высота грунта) им не нужен
	top_level = true
	global_transform = Transform3D.IDENTITY
	_rng.seed = 7
	var noise := FastNoiseLite.new()
	noise.seed = 31
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.035
	noise.fractal_octaves = 4
	var image := noise.get_seamless_image(256, 256)
	image.generate_mipmaps()
	var grain_tex := ImageTexture.create_from_image(image)
	for i in 2:
		var mat := ShaderMaterial.new()
		mat.shader = load("res://shaders/spray_sheet.gdshader")
		mat.set_shader_parameter("grain", grain_tex)
		mat.set_shader_parameter("layer", float(i))
		mat.render_priority = i + 1
		sheet_mats.append(mat)
		var node := MeshInstance3D.new()
		node.mesh = ArrayMesh.new()
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.material_override = mat
		add_child(node)
		sheets.append(node)
	var lump := StandardMaterial3D.new()
	lump.albedo_color = Color(0.7, 0.76, 0.9)
	lump.roughness = 0.95
	lump.emission_enabled = true
	lump.emission = Color(0.1, 0.13, 0.2)
	for shape in 3:
		chunk_sets.append(_system(CHUNKS, _lump_mesh(shape, lump), false))
	puff_mat = _puff_material(_puff_texture(11, 0.05, false))
	grain_mat = _puff_material(_puff_texture(23, 0.2, true))
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = puff_mat
	puffs = _system(PUFFS, quad, true)
	var small := QuadMesh.new()
	small.size = Vector2.ONE
	small.material = grain_mat
	grains = _system(GRAINS, small, true)


func _puff_material(tex: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/spray_puff.gdshader")
	mat.set_shader_parameter("puff", tex)
	mat.render_priority = 3
	return mat


## Рваное пятно (dense=false) или россыпь крупинок (dense=true).
func _puff_texture(seed_value: int, frequency: float, dense: bool) -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = frequency
	noise.fractal_octaves = 4
	var image := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var d := Vector2(x - 31.5, y - 31.5).length() / 31.5
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			var a: float
			if dense:
				a = smoothstep(0.55, 0.72, n) * clampf(1.2 - d * 1.2, 0.0, 1.0)
			else:
				a = clampf((1.0 - d) * 1.5 - 0.1, 0.0, 1.0) * smoothstep(0.25, 0.75, n)
			image.set_pixel(x, y, Color(1, 1, 1, a))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


func _lump_mesh(shape: int, mat: Material) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 100 + shape
	# икосаэдр с неровными вершинами - комок, а не плоский осколок
	var g := 1.618
	var base: Array[Vector3] = [Vector3(-1, g, 0), Vector3(1, g, 0), Vector3(-1, -g, 0), Vector3(1, -g, 0),
		Vector3(0, -1, g), Vector3(0, 1, g), Vector3(0, -1, -g), Vector3(0, 1, -g),
		Vector3(g, 0, -1), Vector3(g, 0, 1), Vector3(-g, 0, -1), Vector3(-g, 0, 1)]
	for i in 12:
		base[i] = base[i].normalized() * rng.randf_range(0.6, 1.45)
	var faces := [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in range(0, faces.size(), 3):
		var a := base[faces[f]]
		var b := base[faces[f + 1]]
		var c := base[faces[f + 2]]
		if (b - a).cross(c - a).dot(a + b + c) > 0.0:
			var t := b
			b = c
			c = t
		for v: Vector3 in [a, b, c]:
			tool.add_vertex(v)
	tool.generate_normals()
	var mesh := tool.commit()
	mesh.surface_set_material(0, mat)
	return mesh


func _system(count: int, mesh: Mesh, colors: bool) -> Dictionary:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors
	mm.use_custom_data = colors
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = AABB(Vector3(-3000, -100, -3000), Vector3(6000, 500, 6000))
	add_child(node)
	var sys := {"mm": mm, "p": PackedVector3Array(), "v": PackedVector3Array(), "age": PackedFloat32Array(),
		"life": PackedFloat32Array(), "size": PackedFloat32Array(), "spin": PackedFloat32Array(), "ground": PackedFloat32Array(),
		"next": 0, "count": count}
	for key: String in ["p", "v", "age", "life", "size", "spin", "ground"]:
		sys[key].resize(count)
	return sys


func _emit(sys: Dictionary, p: Vector3, v: Vector3, life: float, size: float, ground: float) -> void:
	var i: int = sys["next"]
	sys["next"] = (i + 1) % int(sys["count"])
	sys["p"][i] = p
	sys["v"][i] = v
	sys["age"][i] = 0.0
	sys["life"][i] = life
	sys["size"][i] = size
	sys["spin"][i] = _rng.randf() * TAU
	sys["ground"][i] = ground


func _jitter(r: float) -> Vector3:
	return Vector3(_rng.randf_range(-r, r), _rng.randf_range(-r, r), _rng.randf_range(-r, r))


## Начальная точка и скорость пряди: s = 0 у дальнего конца отвала (выше и дальше всего).
func _strand(e: Dictionary, s: float, spread := 1.0) -> Array:
	var v: Vector3 = e["v"]
	var p0: Vector3 = e["end"] + (e["along"] as Vector3) * (s * 1.9) + Vector3.UP * (1.22 - s * 0.82) - (e["fwd"] as Vector3) * 0.1
	var v0: Vector3 = (e["side"] as Vector3) * v.x * (1.14 - s * 0.6) * spread + Vector3.UP * v.y * (1.2 - s * 0.62) * spread \
		+ (e["fwd"] as Vector3) * v.z * (0.8 + s * 0.45)
	return [p0, v0]


func update(_dt: float, truck: Truck) -> void:
	var history: Array = truck.spray_history
	var now: float = truck.spray_time
	var dt := now - _last_time if _last_time >= 0.0 else 0.0
	_last_time = now
	if dt < 0.0 or dt > 1.0:
		dt = 0.0
	var lamps := truck.model.headlights
	if lamps.size() >= 2:
		var a := lamps[0].global_position
		var b := lamps[1].global_position
		for mat: ShaderMaterial in [sheet_mats[0], sheet_mats[1], puff_mat, grain_mat]:
			mat.set_shader_parameter("lamp_a", a)
			mat.set_shader_parameter("lamp_b", b)
			mat.set_shader_parameter("beacon_pos", truck.model.front.global_transform * Vector3(truck.cast_side * -0.9, 3.7, -5.35))
			var phase := fmod(truck.spray_time * 2.4, 1.0)
			mat.set_shader_parameter("beacon", 0.8 if truck.beacon_on and (phase < 0.12 or (phase > 0.22 and phase < 0.34)) else 0.12 if truck.beacon_on else 0.0)
	_build_sheets(history, now)
	if dt > 0.0:
		_spawn(dt, truck, history)
		live = 0
		for sys: Dictionary in chunk_sets:
			live += _advance(sys, dt, 0)
		live += _advance(puffs, dt, 1)
		live += _advance(grains, dt, 2)


func _build_sheets(history: Array, now: float) -> void:
	for layer in 2:
		var mesh: ArrayMesh = sheets[layer].mesh
		mesh.clear_surfaces()
		if history.size() < 3:
			continue
		var verts := PackedVector3Array()
		var uvs := PackedVector2Array()
		var colors := PackedColorArray()
		var spread := 1.0 if layer == 0 else 0.82
		var cursor := history.size() - 1
		var any := false
		for r in ROWS:
			var tau := pow(float(r) / (ROWS - 1), 1.15) * 1.35
			var emit := now - tau
			while cursor > 0 and float(history[cursor]["t"]) > emit + 0.001:
				cursor -= 1
			var e: Dictionary = history[cursor]
			var power: float = e["power"]
			if float(e["t"]) < emit - 0.08:
				power = 0.0
			if power > 0.02:
				any = true
			var life: float = e["flight"]
			for j in STRANDS:
				var s := float(j) / (STRANDS - 1)
				var pv := _strand(e, s, spread)
				var p: Vector3 = Truck.ballistic(pv[0], pv[1], tau)
				# рваный край пелены: пряди колышутся
				var w := float(e["t"]) * 9.0 + j * 1.7 + layer * 2.3
				p += Vector3(sin(w) * 0.16, sin(w * 1.7) * 0.12, cos(w * 1.3) * 0.16) * minf(1.0, tau * 2.0)
				var ground: float = e["ground"]
				var down := p.y < ground + 0.05
				p.y = maxf(p.y, ground + 0.05)
				verts.append(p)
				uvs.append(Vector2(float(e["t"]) * 1.0 + s * 0.11, s * 1.6 + tau * 0.35))
				var edge := 1.0 if j > 0 and j < STRANDS - 1 else 0.0
				colors.append(Color(power * (1.0 - layer * 0.2), clampf(tau / maxf(life, 0.2), 0.0, 1.0), 0.0 if down else edge, 1.0))
		if not any:
			continue
		var indices := PackedInt32Array()
		for r in ROWS - 1:
			for j in STRANDS - 1:
				var a := r * STRANDS + j
				indices.append_array(PackedInt32Array([a, a + 1, a + STRANDS + 1, a, a + STRANDS + 1, a + STRANDS]))
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _spawn(dt: float, truck: Truck, history: Array) -> void:
	if history.is_empty():
		return
	var e: Dictionary = history[-1]
	var power: float = e["power"]
	var ground: float = e["ground"]
	var step := minf(dt, 0.12) * density
	if power > 0.03:
		_acc[0] += power * step * 700.0
		while _acc[0] >= 1.0:
			_acc[0] -= 1.0
			var s := pow(_rng.randf(), 1.4)
			var pv := _strand(e, s, _rng.randf_range(0.68, 1.18))
			var back := _rng.randf() * step
			var v: Vector3 = pv[1] + _jitter(0.9)
			var size := 0.012 + pow(_rng.randf(), 4.0) * 0.078
			_emit(chunk_sets[_rng.randi() % 3], pv[0] + _jitter(0.12) + v * back, v, 2.2, size, ground)
		_acc[1] += power * step * 260.0
		while _acc[1] >= 1.0:
			_acc[1] -= 1.0
			var pv := _strand(e, _rng.randf(), _rng.randf_range(0.6, 1.22))
			var v: Vector3 = pv[1] + _jitter(1.3)
			_emit(grains, pv[0] + _jitter(0.2) + v * _rng.randf() * 0.12, v, _rng.randf_range(0.7, 1.3), _rng.randf_range(0.18, 0.55), ground)
		# пыль рождается вдоль уже летящей струи и остаётся висеть позади
		_acc[2] += power * step * 110.0
		while _acc[2] >= 1.0:
			_acc[2] -= 1.0
			var past: Dictionary = history[maxi(0, history.size() - 1 - _rng.randi_range(8, 55))]
			if float(past["power"]) < 0.05:
				continue
			var tau := float(e["t"]) - float(past["t"])
			var pv := _strand(past, _rng.randf(), _rng.randf_range(0.7, 1.05))
			var p: Vector3 = Truck.ballistic(pv[0], pv[1], tau)
			p.y = maxf(p.y, ground + 0.25)
			var drift: Vector3 = (pv[1] as Vector3) * 0.16
			drift.y = _rng.randf_range(-0.15, 0.35)
			_emit(puffs, p + _jitter(0.45), drift, _rng.randf_range(1.2, 2.6), _rng.randf_range(0.8, 1.8), ground)
	# медленный проход: снег переваливается валом перед ножом
	if truck.plow_contact > 0.3 and absf(truck.speed) > 0.5 and truck.speed > 0.0:
		_acc[3] += step * minf(truck.speed, 4.0) * 22.0 * (1.0 - power)
		while _acc[3] >= 1.0:
			_acc[3] -= 1.0
			var along: Vector3 = e["along"]
			var p: Vector3 = e["end"] + along * _rng.randf_range(0.0, 3.4) + (e["fwd"] as Vector3) * _rng.randf_range(0.2, 0.75)
			var v: Vector3 = (e["fwd"] as Vector3) * truck.speed * 1.1 + (e["side"] as Vector3) * _rng.randf_range(0.0, 1.4) + Vector3.UP * _rng.randf_range(0.2, 1.2)
			_emit(chunk_sets[_rng.randi() % 3], p + Vector3.UP * _rng.randf_range(0.25, 0.65), v, 0.9, 0.015 + pow(_rng.randf(), 3.0) * 0.07, ground)
	# снежная пыль из-под задней тележки на скорости
	if absf(truck.speed) > 5.0:
		_acc[4] += step * (absf(truck.speed) - 4.0) * 1.1
		while _acc[4] >= 1.0:
			_acc[4] -= 1.0
			var body := truck.model.front.global_transform
			var p: Vector3 = body * Vector3(_rng.randf_range(-1.1, 1.1), 0.3, 1.7)
			_emit(puffs, p, -body.basis.z * truck.speed * 0.3 + Vector3(0, 0.5, 0) + _jitter(0.5), _rng.randf_range(0.8, 1.5), _rng.randf_range(0.6, 1.1), ground - 0.5)


## kind: 0 - комья, 1 - пыль, 2 - крупа. Возвращает число живых.
func _advance(sys: Dictionary, dt: float, kind: int) -> int:
	var mm: MultiMesh = sys["mm"]
	var p: PackedVector3Array = sys["p"]
	var v: PackedVector3Array = sys["v"]
	var age: PackedFloat32Array = sys["age"]
	var life: PackedFloat32Array = sys["life"]
	var size: PackedFloat32Array = sys["size"]
	var spin: PackedFloat32Array = sys["spin"]
	var ground: PackedFloat32Array = sys["ground"]
	var drag := Truck.SPRAY_DRAG if kind == 0 else (1.6 if kind == 1 else 0.75)
	var gravity := 9.81 if kind != 1 else 0.35
	var keep := exp(-drag * dt)
	var shown := 0
	for i in p.size():
		if life[i] <= 0.0:
			continue
		var a := age[i] + dt
		var vel := v[i]
		vel.x *= keep
		vel.z *= keep
		vel.y = vel.y * keep - gravity * dt
		var pos := p[i] + vel * dt
		if a >= life[i] or (kind != 1 and pos.y < ground[i]):
			life[i] = 0.0
			continue
		age[i] = a
		v[i] = vel
		p[i] = pos
		var f := a / life[i]
		if kind == 0:
			var speed := vel.length()
			var dir := vel / maxf(speed, 0.01)
			var side := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
			var basis := Basis(side, dir, side.cross(dir)) * Basis(Vector3.UP, spin[i])
			var s := size[i] * (1.0 - f * 0.3)
			basis.x *= s
			basis.y *= s * (1.0 + minf(speed * 0.13, 1.6))
			basis.z *= s
			mm.set_instance_transform(shown, Transform3D(basis, pos))
		else:
			var s := size[i] * (1.0 + f * (2.6 if kind == 1 else 1.4))
			mm.set_instance_transform(shown, Transform3D(Basis.from_scale(Vector3(s, s, s)), pos))
			var alpha := (0.38 * minf(1.0, a * 4.0) if kind == 1 else 0.95) * (1.0 - f) * (1.0 - f * 0.3)
			mm.set_instance_color(shown, Color(1, 1, 1, alpha))
			mm.set_instance_custom_data(shown, Color(spin[i] + a * (0.3 if kind == 1 else 2.0), 0, 0, 0))
		shown += 1
	mm.visible_instance_count = shown
	sys["p"] = p
	sys["v"] = v
	sys["age"] = age
	sys["life"] = life
	return shown


func clear() -> void:
	for sys: Dictionary in chunk_sets + [puffs, grains]:
		(sys["life"] as PackedFloat32Array).fill(0.0)
		sys["life"] = PackedFloat32Array()
		sys["life"].resize(sys["count"])
		(sys["mm"] as MultiMesh).visible_instance_count = 0
	for s in sheets:
		(s.mesh as ArrayMesh).clear_surfaces()
	_last_time = -1.0
