extends Node3D
## Окружение площадки: свет, небо, здания, машины, ограждение, лес и холмы.
## Здесь же формируются препятствия для техники и снега.

const Kit = preload("res://scripts/core/mesh_kit.gd")
const Mats = preload("res://scripts/core/materials.gd")
const Contracts = preload("res://scripts/game/contracts.gd")
const AsphaltShader = preload("res://shaders/asphalt.gdshader")
const SkyShader = preload("res://shaders/sky.gdshader")

var rects: Array[Rect2] = []       # препятствия XZ (стены, машины, бордюры)
var circles: Array[Vector3] = []   # столбы и деревья (x, z, r)
var snow_rects: Array[Rect2] = []  # ячейки, недоступные снегу
var view_boxes: Array[AABB] = []   # для защиты камеры
var sun: DirectionalLight3D
var environment: Environment
var shadow_lights: Array[Light3D] = []
var zone_lines: Node3D
var stake_nodes: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()
var _noise := FastNoiseLite.new()


func build(contract: Dictionary) -> void:
	_rng.seed = contract["seed"]
	_noise.seed = contract["seed"]
	_noise.frequency = 0.045
	var night: bool = contract["light"] == "night"
	_lighting(night, contract.get("aurora", 0.45 if night else 0.2))
	_ground()
	var location: String = contract["location"]
	var lamps: Array[Vector2] = [Vector2(-15.5, -2.0), Vector2(-15.5, 15.0), Vector2(15.5, -11.5), Vector2(15.5, 11.0)]
	match location:
		"courtyard":
			_courtyard()
			lamps = [Vector2(-2.2, -15.9), Vector2(15.4, 17.0), Vector2(-15.4, 17.0), Vector2(14.8, 1.5)]
		"road":
			_road()
			lamps = [Vector2(-8.5, -10.0), Vector2(8.0, 0.0), Vector2(-8.5, 9.0), Vector2(14.0, 15.0)]
		_:
			_workshop()
	for car: Array in contract["cars"]:
		_car(Vector2(car[0], car[1]), deg_to_rad(car[2]), car[3])
	_boundary()
	_streetlights(night, lamps)
	if location == "workshop":
		_yard_props()
	_curbs(contract["curbs"])
	_stakes(contract["stakes"])
	_forest()
	_zones(contract)


func _apartments(rect: Rect2, height: float, facing: Vector3, title: String) -> void:
	## Панельный дом: окна на фасаде, смотрящем во двор (facing: +Z или +X).
	_block(rect, height)
	var k := Kit.new()
	var wall := Mats.worn("panel", Color(0.27, 0.27, 0.3), 0.85, 0.05, 0.2)
	var joint := Mats.paint_dark()
	var warm := Mats.glow("flat_warm", Color(1.0, 0.66, 0.3), 1.4)
	var cold := Mats.glow("flat_cold", Color(0.55, 0.7, 1.0), 0.8)
	var dark := Mats.std("flat_dark", Color(0.03, 0.045, 0.07), 0.25)
	var c := rect.get_center()
	k.bx(wall, Vector3(c.x, height * 0.5, c.y), Vector3(rect.size.x, height, rect.size.y), 0.05)
	k.bx(Mats.snow(), Vector3(c.x, height + 0.1, c.y), Vector3(rect.size.x + 0.15, 0.22, rect.size.y + 0.15), 0.1)
	var along_x := facing.z != 0.0
	var length := rect.size.x if along_x else rect.size.y
	var base := Vector3(rect.position.x, 0, rect.end.y) if along_x else Vector3(rect.end.x, 0, rect.position.y)
	var axis := Vector3(1, 0, 0) if along_x else Vector3(0, 0, 1)
	var flat := func(w: float, h: float) -> Vector3:
		return Vector3(w, h, 0.05) if along_x else Vector3(0.05, h, w)
	var floors := int((height - 0.4) / 2.6)
	var columns := int(length / 1.7)
	for row in floors:
		k.bx(joint, base + axis * length * 0.5 + facing * 0.01 + Vector3(0, 0.35 + row * 2.6, 0), flat.call(length, 0.05))
		for col in columns:
			var at := base + axis * (0.85 + col * 1.7) + Vector3(0, 1.75 + row * 2.6, 0)
			var roll := _rng.randf()
			var mat: Material = warm if roll < 0.3 else (cold if roll < 0.36 else dark)
			k.bx(joint, at + facing * 0.02, flat.call(1.05, 1.25))
			k.bx(mat, at + facing * 0.05, flat.call(0.92, 1.12))
			k.bx(joint, at + facing * 0.08, flat.call(0.05, 1.12))
			k.bx(Mats.snow(), at + facing * 0.11 + Vector3(0, -0.66, 0), flat.call(1.1, 0.07))
	k.instance(self)
	if title != "":
		var count := 3
		for n in count:
			var at := base + axis * length * (n + 0.5) / count + facing * 0.12
			var door := Kit.new()
			door.bx(joint, at + Vector3(0, 1.1, 0), flat.call(1.3, 2.2))
			door.bx(warm, at + facing * 0.04 + Vector3(0, 1.55, 0), flat.call(0.5, 0.45))
			door.bx(Mats.paint_dark(), at + facing * 0.35 + Vector3(0, 2.45, 0), Vector3(1.9, 0.12, 0.75) if along_x else Vector3(0.75, 0.12, 1.9), 0.03)
			door.bx(Mats.snow(), at + facing * 0.35 + Vector3(0, 2.56, 0), Vector3(1.8, 0.1, 0.65) if along_x else Vector3(0.65, 0.1, 1.8), 0.04)
			door.instance(self)
			_label("%s %d" % [title, n + 1], at + facing * 0.76 + Vector3(0, 2.8, 0), 52, Color(0.55, 0.85, 1.0), 0.0 if along_x else PI * 0.5)
			if n != 1:
				_omni(at + facing * 0.7 + Vector3(0, 2.2, 0), Color(1.0, 0.66, 0.34), 1.6, 5.5)


func _label(text: String, at: Vector3, size: int, color: Color, yaw := 0.0) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.0055
	l.modulate = color
	l.position = at
	l.rotation.y = yaw
	add_child(l)


func _omni(at: Vector3, color: Color, energy: float, reach: float) -> void:
	var lamp := OmniLight3D.new()
	lamp.position = at
	lamp.light_color = color
	lamp.light_energy = energy
	lamp.omni_range = reach
	add_child(lamp)


func _courtyard() -> void:
	_apartments(Rect2(-16.0, -20.0, 32.0, 3.2), 11.0, Vector3(0, 0, 1), "Подъезд")
	_apartments(Rect2(-16.0, -16.8, 2.4, 23.0), 8.4, Vector3(1, 0, 0), "")
	var k := Kit.new()
	var steel := Mats.worn("play", Color(0.75, 0.1, 0.08), 0.5, 0.3, 0.5)
	var yellow := Mats.paint()
	var wood := Mats.worn("wood", Color(0.3, 0.2, 0.11), 0.9, 0.0, 1.0)
	# Детская площадка: качели, горка, грибок
	for x: float in [-9.3, -7.2]:
		for dz: float in [-0.6, 0.6]:
			k.rod(steel, Vector3(x, 0, -3.8 + dz), Vector3(x, 2.1, -3.8), 0.055)
		circles.append(Vector3(x, -3.8, 0.4))
	k.rod(steel, Vector3(-9.3, 2.1, -3.8), Vector3(-7.2, 2.1, -3.8), 0.055)
	for x: float in [-8.7, -7.8]:
		for dx: float in [-0.2, 0.2]:
			k.rod(Mats.chrome(), Vector3(x + dx, 2.1, -3.8), Vector3(x + dx, 0.65, -3.8), 0.012, 5)
		k.bx(wood, Vector3(x, 0.62, -3.8), Vector3(0.5, 0.06, 0.22), 0.02)
	k.bx(yellow, Vector3(-6.0, 0.75, -1.3), Vector3(0.6, 0.06, 2.0), 0.02, Vector3(-0.55, 0, 0))
	k.bx(steel, Vector3(-6.0, 1.3, -2.35), Vector3(0.75, 0.1, 0.7), 0.03)
	for dx: float in [-0.32, 0.32]:
		k.rod(steel, Vector3(-6.0 + dx, 0, -2.65), Vector3(-6.0 + dx, 1.3, -2.65), 0.04)
	k.rod(wood, Vector3(-8.6, 0, -0.6), Vector3(-8.6, 1.8, -0.6), 0.09)
	k.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(-8.6, 2.0, -0.6)), 0.95, 0.45, 16, 0.05)
	k.cylinder(Mats.snow(), Transform3D(Basis.IDENTITY, Vector3(-8.6, 2.2, -0.6)), 0.55, 0.2, 16, 0.02)
	circles.append(Vector3(-8.6, -0.6, 0.12))
	_block(Rect2(-6.4, -2.7, 0.8, 0.8), 1.4)
	# Гаражи на востоке
	var gwall := Mats.worn("garage", Color(0.2, 0.16, 0.14), 0.8, 0.3, 0.4)
	_block(Rect2(13.2, 4.0, 2.8, 11.0), 2.8)
	k.bx(gwall, Vector3(14.6, 1.35, 9.5), Vector3(2.8, 2.7, 11.0), 0.05)
	k.bx(Mats.snow(), Vector3(14.6, 2.82, 9.5), Vector3(3.0, 0.22, 11.15), 0.1)
	for i in 3:
		var z := 5.9 + i * 3.6
		k.bx(Mats.worn("gate%d" % i, [Color(0.1, 0.24, 0.2), Color(0.28, 0.1, 0.08), Color(0.12, 0.16, 0.28)][i], 0.6, 0.4, 0.8), Vector3(13.17, 1.1, z), Vector3(0.08, 2.2, 2.9), 0.02)
		for j in 10:
			k.bx(Mats.paint_dark(), Vector3(13.12, 1.1, z - 1.3 + j * 0.29), Vector3(0.02, 2.1, 0.04))
		_label(str(i + 11), Vector3(13.1, 2.45, z), 60, Color(1.0, 0.8, 0.4), -PI * 0.5)
	# Мусорные баки
	for i in 3:
		var x := -12.0 + i * 1.25
		k.bx(Mats.worn("bin", Color(0.08, 0.25, 0.14), 0.6, 0.4, 1.0), Vector3(x, 0.62, 12.0), Vector3(1.05, 1.1, 0.85), 0.08)
		k.bx(Mats.paint_dark(), Vector3(x, 1.22, 12.0), Vector3(1.12, 0.1, 0.92), 0.03)
		k.bx(Mats.snow(), Vector3(x, 1.3, 12.05), Vector3(0.9, 0.08, 0.65), 0.035)
	_block(Rect2(-12.6, 11.55, 3.6, 0.9), 1.3)
	# Скамейки и гирлянда от фонаря к площадке
	for z: float in [-6.0, 2.6]:
		k.bx(wood, Vector3(-12.0, 0.45, z), Vector3(1.5, 0.08, 0.4), 0.02)
		k.bx(wood, Vector3(-12.0, 0.8, z - 0.22), Vector3(1.5, 0.3, 0.06), 0.02)
		_block(Rect2(-12.75, z - 0.25, 1.5, 0.45), 0.9, false)
	for i in 24:
		var t := i / 23.0
		var at := Vector3(-12.4, 3.6, -6.0).lerp(Vector3(-4.0, 4.3, -9.2), t) - Vector3(0, sin(t * PI) * 0.7, 0)
		k.bx(Mats.glow("garland%d" % (i % 3), [Color(1.0, 0.25, 0.2), Color(1.0, 0.75, 0.2), Color(0.2, 0.8, 1.0)][i % 3], 2.5), at, Vector3(0.09, 0.12, 0.09), 0.03)
	k.instance(self)
	_label("ГАРАЖИ", Vector3(13.05, 3.2, 9.5), 80, Color(1.0, 0.7, 0.25), -PI * 0.5)
	_omni(Vector3(12.3, 2.7, 9.5), Color(1.0, 0.6, 0.3), 1.4, 6.0)
	_omni(Vector3(-8.0, 3.0, -2.5), Color(0.6, 0.75, 1.0), 1.0, 7.0)


func _road() -> void:
	var k := Kit.new()
	var brick := Mats.worn("brick", Color(0.3, 0.11, 0.07), 0.9, 0.05, 0.3)
	var warm := Mats.glow("boiler_window", Color(1.0, 0.5, 0.16), 1.8)
	var dark := Mats.paint_dark()
	# Котельная
	_block(Rect2(-9.0, -20.0, 18.0, 4.2), 5.0)
	k.bx(brick, Vector3(0, 2.4, -17.9), Vector3(18.0, 4.8, 4.2), 0.06)
	k.bx(Mats.snow(), Vector3(0, 4.95, -17.9), Vector3(18.3, 0.3, 4.4), 0.14)
	for x: float in [-7.0, -5.0, -3.0, 3.0, 5.0, 7.0]:
		k.bx(dark, Vector3(x, 2.6, -15.78), Vector3(1.3, 1.8, 0.06))
		k.bx(warm, Vector3(x, 2.6, -15.74), Vector3(1.1, 1.6, 0.04))
		k.bx(dark, Vector3(x, 2.6, -15.71), Vector3(0.06, 1.6, 0.03))
	k.bx(dark, Vector3(0, 1.5, -15.76), Vector3(2.8, 3.0, 0.1), 0.03)
	# Труба с красными огнями
	k.cylinder(brick, Transform3D(Basis.IDENTITY, Vector3(6.5, 9.5, -18.5)), 0.8, 10.0, 18, 0.55)
	for y: float in [9.0, 14.2]:
		k.cylinder(Mats.glow("warn_red", Color(1.0, 0.08, 0.04), 2.5), Transform3D(Basis.IDENTITY, Vector3(6.5, y, -18.5)), 0.72, 0.16, 18)
	# Теплотрасса на опорах вдоль западного края
	for z: float in [-12.0, -6.0, 0.0, 6.0, 12.0]:
		k.bx(dark, Vector3(-15.0, 0.9, z), Vector3(0.3, 1.8, 0.3), 0.04)
		circles.append(Vector3(-15.0, z, 0.25))
		snow_rects.append(Rect2(-15.2, z - 0.2, 0.4, 0.4))
	k.tube(Mats.worn("pipe", Color(0.55, 0.57, 0.6), 0.4, 0.7, 0.6), [Vector3(-15.0, 1.95, -18.0), Vector3(-15.0, 1.95, 15.0)], 0.32, 12)
	# Насосная
	_block(Rect2(12.4, -6.0, 3.0, 4.6), 3.0)
	k.bx(Mats.worn("pump", Color(0.14, 0.24, 0.3), 0.75, 0.3, 0.4), Vector3(13.9, 1.4, -3.7), Vector3(3.0, 2.8, 4.6), 0.05)
	k.bx(Mats.snow(), Vector3(13.9, 2.92, -3.7), Vector3(3.2, 0.22, 4.75), 0.1)
	k.bx(dark, Vector3(12.36, 1.05, -3.7), Vector3(0.06, 2.1, 1.1), 0.02)
	k.bx(warm, Vector3(12.34, 1.9, -5.2), Vector3(0.05, 0.6, 0.7))
	# Остановка
	for dz: float in [-1.2, 1.2]:
		k.rod(dark, Vector3(14.4, 0, 10.0 + dz), Vector3(14.4, 2.3, 10.0 + dz), 0.05)
		circles.append(Vector3(14.4, 10.0 + dz, 0.12))
	k.bx(Mats.glass("stop_glass", Color(0.2, 0.35, 0.45, 0.35)), Vector3(14.5, 1.2, 10.0), Vector3(0.04, 1.7, 2.4))
	k.bx(dark, Vector3(14.0, 2.35, 10.0), Vector3(1.5, 0.1, 2.9), 0.03)
	k.bx(Mats.snow(), Vector3(14.0, 2.46, 10.0), Vector3(1.4, 0.12, 2.8), 0.05)
	k.instance(self)
	_label("КОТЕЛЬНАЯ № 2", Vector3(0, 3.6, -15.68), 90, Color(1.0, 0.72, 0.28))
	_label("НАСОСНАЯ", Vector3(12.3, 2.5, -3.7), 60, Color(0.6, 0.85, 1.0), -PI * 0.5)
	_omni(Vector3(0, 3.6, -14.4), Color(1.0, 0.62, 0.3), 2.2, 9.0)
	_omni(Vector3(13.4, 2.0, 10.0), Color(0.7, 0.85, 1.0), 1.2, 5.0)
	_omni(Vector3(11.6, 2.4, -3.7), Color(1.0, 0.7, 0.4), 1.2, 5.0)


func _curbs(curbs: Array) -> void:
	var k := Kit.new()
	var concrete := Mats.worn("concrete", Color(0.36, 0.37, 0.38), 0.92, 0.0, 0.5)
	for c: Array in curbs:
		var r: Rect2 = c[0]
		var h: float = c[1]
		var along_x := r.size.x >= r.size.y
		var length := r.size.x if along_x else r.size.y
		var count := int(ceil(length / 0.8))
		for i in count:
			var t := (i + 0.5) / count * length
			var at := Vector3(r.position.x + t, h * 0.5, r.get_center().y) if along_x else Vector3(r.get_center().x, h * 0.5, r.position.y + t)
			var size := Vector3(length / count - 0.02, h, r.size.y) if along_x else Vector3(r.size.x, h, length / count - 0.02)
			k.bx(concrete if i % 2 == 0 else Mats.paint(), at, size, 0.04)
	k.instance(self)


func _stakes(list: Array) -> void:
	stake_nodes.clear()
	var red := Mats.glow("stake_red", Color(1.0, 0.16, 0.06), 0.9)
	var white := Mats.glow("stake_white", Color(0.9, 0.95, 1.0), 0.7)
	for p: Vector2 in list:
		var k := Kit.new()
		for i in 5:
			k.rod(red if i % 2 == 0 else white, Vector3(0, i * 0.24, 0), Vector3(0, (i + 1) * 0.24, 0), 0.028, 6)
		var node := Node3D.new()
		node.position = Vector3(p.x, 0, p.y)
		add_child(node)
		k.instance(node)
		stake_nodes.append(node)


func set_stakes(down: Dictionary) -> void:
	for i in stake_nodes.size():
		stake_nodes[i].rotation = Vector3(1.45, i * 1.7, 0) if down.has(i) else Vector3.ZERO


func _block(rect: Rect2, height: float, snow_solid := true) -> void:
	rects.append(rect)
	if snow_solid:
		snow_rects.append(rect)
	view_boxes.append(AABB(Vector3(rect.position.x, 0, rect.position.y), Vector3(rect.size.x, height, rect.size.y)))


func _lighting(night: bool, aurora := 0.3) -> void:
	var world := WorldEnvironment.new()
	environment = Environment.new()
	var horizon := Color(0.055, 0.095, 0.15) if night else Color(0.34, 0.4, 0.56)
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = SkyShader
	sky_mat.set_shader_parameter("top_color", Color(0.008, 0.016, 0.048) if night else Color(0.07, 0.13, 0.27))
	sky_mat.set_shader_parameter("horizon_color", horizon)
	sky_mat.set_shader_parameter("aurora", aurora)
	sky_mat.set_shader_parameter("stars", 1.0 if night else 0.45)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.2, 0.28, 0.48) if night else Color(0.34, 0.45, 0.68)
	environment.ambient_light_energy = 0.78 if night else 0.68
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 1.3
	environment.glow_enabled = true
	environment.glow_intensity = 0.5
	environment.glow_bloom = 0.05
	environment.fog_enabled = true
	environment.fog_light_color = horizon * 0.8
	environment.fog_density = 0.007 if night else 0.0045
	environment.fog_sky_affect = 0.08
	world.environment = environment
	add_child(world)
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-19.0, -58.0, 0.0)  # низкий скользящий свет
	sun.light_color = Color(0.5, 0.62, 1.0) if night else Color(0.66, 0.72, 1.0)
	sun.light_energy = 0.32 if night else 0.55
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.shadow_bias = 0.06
	sun.shadow_normal_bias = 2.2
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 55.0
	add_child(sun)


func _ground() -> void:
	var plane := PlaneMesh.new()
	plane.size = Contracts.SITE.size
	var mat := ShaderMaterial.new()
	mat.shader = AsphaltShader
	plane.material = mat
	var node := MeshInstance3D.new()
	node.mesh = plane
	node.position = Vector3(Contracts.SITE.get_center().x, -0.008, Contracts.SITE.get_center().y)
	add_child(node)
	_outer_snow()


func _outer_height(x: float, z: float) -> float:
	var site := Contracts.SITE
	var dx := maxf(maxf(site.position.x - x, x - site.end.x), 0.0)
	var dz := maxf(maxf(site.position.y - z, z - site.end.y), 0.0)
	var d := sqrt(dx * dx + dz * dz)
	var bumps := (_noise.get_noise_2d(x * 3.0, z * 3.0) * 0.5 + 0.35) * smoothstep(0.0, 3.0, d)
	var hills := smoothstep(30.0, 85.0, d) * maxf(0.0, _noise.get_noise_2d(x * 0.45, z * 0.45) + 0.45) * 17.0
	return 0.2 + bumps + hills


func _outer_snow() -> void:
	## Снежное поле вокруг площадки до горизонта: у границы мелкая сетка, дальше крупная.
	var site := Contracts.SITE
	var xs: Array[float] = []
	var zs: Array[float] = []
	for axis in 2:
		var line: Array[float] = []
		var lo: float = site.position[axis]
		var hi: float = site.end[axis]
		for d: float in [120.0, 92.0, 70.0, 54.0, 41.0, 31.0, 23.0, 16.0, 11.0, 7.0, 4.0, 2.0, 0.8]:
			line.append(lo - d)
		var n := int((hi - lo) / 2.0)
		for i in n + 1:
			line.append(lo + i * (hi - lo) / n)
		for d: float in [0.8, 2.0, 4.0, 7.0, 11.0, 16.0, 23.0, 31.0, 41.0, 54.0, 70.0, 92.0, 120.0]:
			line.append(hi + d)
		if axis == 0:
			xs = line
		else:
			zs = line
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	for j in zs.size() - 1:
		for i in xs.size() - 1:
			var cx := (xs[i] + xs[i + 1]) * 0.5
			var cz := (zs[j] + zs[j + 1]) * 0.5
			if site.has_point(Vector2(cx, cz)):
				continue
			var p: Array[Vector3] = []
			for c: Array in [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				p.append(Vector3(xs[c[0]], _outer_height(xs[c[0]], zs[c[1]]), zs[c[1]]))
			for k: int in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(p[k])
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, Mats.std("field", Color(0.72, 0.77, 0.86), 0.92))
	var node := MeshInstance3D.new()
	node.mesh = mesh
	add_child(node)


func _workshop() -> void:
	var w := Contracts.WORKSHOP
	_block(w, 5.5)
	var front_z := w.end.y
	var cx := w.get_center().x
	var k := Kit.new()
	var wall := Mats.worn("siding", Color(0.17, 0.24, 0.3), 0.72, 0.35, 0.3)
	var trim := Mats.worn("trim", Color(0.45, 0.47, 0.48), 0.6, 0.4, 0.6)
	var dark := Mats.paint_dark()
	var warm := Mats.glow("window", Color(1.0, 0.62, 0.24), 1.7)
	var concrete := Mats.worn("concrete", Color(0.36, 0.37, 0.38), 0.92, 0.0, 0.5)
	k.bx(concrete, Vector3(cx, 0.35, w.get_center().y - 0.05), Vector3(w.size.x + 0.1, 0.7, w.size.y - 0.1), 0.04)
	k.bx(wall, Vector3(cx, 2.55, w.get_center().y - 0.15), Vector3(w.size.x, 3.9, w.size.y - 0.3), 0.05)
	# Профлист: вертикальные рёбра
	var x := w.position.x + 0.3
	while x < w.end.x - 0.2:
		if x < -6.3 or x > -1.7:
			k.bx(wall, Vector3(x, 2.6, front_z - 0.29), Vector3(0.09, 3.8, 0.07), 0.02)
		x += 0.42
	# Двускатная крыша со снегом
	var z0 := w.position.y - 0.4
	var z1 := front_z + 0.15
	var mid := (z0 + z1) * 0.5
	for layer: Array in [[dark, 0.0, 0.16], [Mats.snow(), 0.17, 0.2]]:
		var y: float = 4.45 + layer[1]
		var t: float = layer[2]
		var inset: float = 0.0 if layer[1] == 0.0 else 0.18
		k.extrude(layer[0], Transform3D(Basis.IDENTITY, Vector3(cx, 0, 0)), PackedVector2Array([
			Vector2(z0 + inset, y), Vector2(mid, y + 1.15), Vector2(z1 - inset, y),
			Vector2(z1 - inset, y + t), Vector2(mid, y + 1.15 + t + 0.05), Vector2(z0 + inset, y + t)]), w.size.x + 0.5 - inset)
	k.extrude(wall, Transform3D(Basis.IDENTITY, Vector3(cx, 0, 0)), PackedVector2Array([Vector2(z0 + 0.3, 4.4),
		Vector2(z1 - 0.3, 4.4), Vector2(mid, 5.5)]), w.size.x - 0.1)
	# Секционные ворота
	k.bx(dark, Vector3(-4.0, 1.9, front_z - 0.32), Vector3(4.5, 3.75, 0.1), 0.02)
	for i in 6:
		var y := 0.33 + i * 0.56
		k.bx(trim, Vector3(-4.0, y, front_z - 0.24), Vector3(4.1, 0.53, 0.09), 0.025)
		for sx: float in [-6.0, -4.0, -2.0]:
			k.bx(dark, Vector3(sx, y, front_z - 0.185), Vector3(0.05, 0.42, 0.02))
		if i == 4:
			for j in 5:
				k.bx(warm, Vector3(-5.6 + j * 0.8, y, front_z - 0.185), Vector3(0.55, 0.27, 0.02), 0.01)
	for sx: float in [-6.33, -1.67]:
		k.bx(Mats.paint(), Vector3(sx, 1.85, front_z - 0.16), Vector3(0.16, 3.7, 0.16), 0.03)
		k.cylinder(Mats.paint(), Transform3D(Basis.IDENTITY, Vector3(sx, 0.55, front_z + 0.02)), 0.09, 1.1, 10)
		for j in 3:
			k.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(sx, 0.35 + j * 0.3, front_z + 0.02)), 0.094, 0.13, 10)
	# Окна с переплётами
	for wx: float in [-10.4, -8.3, 0.9, 2.8]:
		k.bx(dark, Vector3(wx, 2.25, front_z - 0.26), Vector3(1.55, 1.3, 0.1), 0.02)
		k.bx(warm, Vector3(wx, 2.25, front_z - 0.2), Vector3(1.37, 1.12, 0.03))
		k.bx(dark, Vector3(wx, 2.25, front_z - 0.175), Vector3(0.055, 1.12, 0.02))
		k.bx(dark, Vector3(wx, 2.45, front_z - 0.175), Vector3(1.37, 0.055, 0.02))
		k.bx(trim, Vector3(wx, 1.57, front_z - 0.17), Vector3(1.66, 0.08, 0.22), 0.02)
		k.bx(Mats.snow(), Vector3(wx, 1.635, front_z - 0.15), Vector3(1.55, 0.07, 0.18), 0.03)
	# Дверь, козырёк, трубы, водостоки
	k.bx(dark, Vector3(-0.6, 1.1, front_z - 0.24), Vector3(1.05, 2.2, 0.08), 0.02)
	k.bx(Mats.chrome(), Vector3(-0.25, 1.1, front_z - 0.17), Vector3(0.05, 0.22, 0.06), 0.012)
	k.bx(dark, Vector3(-0.6, 2.45, front_z - 0.08), Vector3(1.5, 0.07, 0.55), 0.02)
	for px: float in [w.position.x + 0.15, w.end.x - 0.15]:
		k.rod(trim, Vector3(px, 0.2, front_z - 0.17), Vector3(px, 4.4, front_z - 0.17), 0.065, 10)
	k.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(1.6, 6.0, mid - 0.5)), 0.22, 1.5, 14)
	k.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(1.6, 6.82, mid - 0.5)), 0.32, 0.09, 14)
	# Вывеска и фонари над воротами
	k.bx(dark, Vector3(-4.0, 4.1, front_z - 0.18), Vector3(4.9, 0.55, 0.1), 0.03)
	for lx: float in [-6.9, -1.1]:
		k.rod(dark, Vector3(lx, 3.5, front_z - 0.3), Vector3(lx, 3.65, front_z + 0.15), 0.035)
		k.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(lx, 3.62, front_z + 0.18)), 0.2, 0.14, 14, 0.07)
		k.cylinder(warm, Transform3D(Basis.IDENTITY, Vector3(lx, 3.53, front_z + 0.18)), 0.11, 0.04, 12)
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(lx, 3.2, front_z + 0.55)
		lamp.light_color = Color(1.0, 0.62, 0.28)
		lamp.light_energy = 2.2
		lamp.omni_range = 7.5
		add_child(lamp)
	k.instance(self)
	var sign_text := Label3D.new()
	sign_text.text = "СЕВЕР · МАСТЕРСКАЯ"
	sign_text.font_size = 72
	sign_text.pixel_size = 0.0054
	sign_text.modulate = Color(1.0, 0.7, 0.25)
	sign_text.position = Vector3(-4.0, 4.1, front_z - 0.11)
	add_child(sign_text)


func _car(pos: Vector2, yaw: float, color: Color) -> void:
	var holder := Node3D.new()
	holder.position = Vector3(pos.x, 0, pos.y)
	holder.rotation.y = yaw
	add_child(holder)
	var k := Kit.new()
	var body := Mats.worn("car" + color.to_html(), color, 0.35, 0.45, 0.4)
	var glass := Mats.std("car_glass", Color(0.03, 0.06, 0.09), 0.07, 0.5)
	var side := PackedVector2Array([Vector2(-2.2, 0.42), Vector2(-2.18, 0.86), Vector2(-1.95, 0.98),
		Vector2(-1.0, 1.08), Vector2(1.75, 1.14), Vector2(2.18, 1.02), Vector2(2.2, 0.45), Vector2(1.9, 0.33), Vector2(-1.9, 0.33)])
	k.extrude(body, Transform3D.IDENTITY, side, 1.82)
	k.extrude(glass, Transform3D.IDENTITY, PackedVector2Array([Vector2(-1.02, 1.07), Vector2(-0.35, 1.63),
		Vector2(1.25, 1.65), Vector2(1.78, 1.13)]), 1.66)
	k.extrude(body, Transform3D.IDENTITY, PackedVector2Array([Vector2(-0.4, 1.6), Vector2(-0.25, 1.73),
		Vector2(1.18, 1.75), Vector2(1.34, 1.62)]), 1.7)
	for x: float in [-0.84, 0.84]:
		for seg: Array in [[Vector3(x, 1.08, -1.0), Vector3(x, 1.65, -0.33)], [Vector3(x, 1.1, 0.4), Vector3(x, 1.66, 0.4)], [Vector3(x, 1.13, 1.74), Vector3(x, 1.65, 1.23)]]:
			k.rod(body, seg[0], seg[1], 0.045, 6)
	k.bx(Mats.snow(), Vector3(0, 1.82, 0.48), Vector3(1.55, 0.14, 1.35), 0.069)
	k.bx(Mats.snow(), Vector3(0, 1.1, -1.55), Vector3(1.5, 0.09, 0.75), 0.043, Vector3(-0.1, 0, 0))
	for x: float in [-0.86, 0.86]:
		for z: float in [-1.42, 1.42]:
			var axis := Basis(Vector3.FORWARD, PI * 0.5)
			k.cylinder(Mats.rubber(), Transform3D(axis, Vector3(x, 0.36, z)), 0.36, 0.25, 18)
			k.cylinder(Mats.steel(), Transform3D(axis, Vector3(x * 1.135, 0.36, z)), 0.2, 0.05, 14)
			k.cylinder(Mats.black(), Transform3D(axis, Vector3(x * 1.17, 0.36, z)), 0.07, 0.03, 10)
	for x: float in [-0.62, 0.62]:
		k.bx(Mats.std("car_lamp", Color(0.7, 0.75, 0.8), 0.15, 0.6), Vector3(x, 0.8, -2.2), Vector3(0.36, 0.14, 0.05), 0.02)
		k.bx(Mats.glow("car_tail", Color(0.8, 0.02, 0.01), 0.5), Vector3(x * 1.1, 0.86, 2.2), Vector3(0.28, 0.16, 0.04), 0.015)
	for z: float in [-2.2, 2.21]:
		k.bx(Mats.black(), Vector3(0, 0.52, z), Vector3(1.8, 0.2, 0.1), 0.04)
	k.instance(holder)
	var ex := absf(cos(yaw)) * 0.95 + absf(sin(yaw)) * 2.25
	var ez := absf(sin(yaw)) * 0.95 + absf(cos(yaw)) * 2.25
	_block(Rect2(pos.x - ex, pos.y - ez, ex * 2.0, ez * 2.0), 1.8)


func _boundary() -> void:
	var s := Contracts.SITE
	# Невидимый запас препятствий за краем + видимые бордюр и забор
	rects.append(Rect2(s.position.x - 2.0, s.position.y - 2.0, 2.0, s.size.y + 4.0))
	rects.append(Rect2(s.end.x, s.position.y - 2.0, 2.0, s.size.y + 4.0))
	rects.append(Rect2(s.position.x, s.position.y - 2.0, s.size.x, 2.0))
	rects.append(Rect2(s.position.x, s.end.y, s.size.x, 2.0))
	var k := Kit.new()
	var concrete := Mats.worn("concrete", Color(0.36, 0.37, 0.38), 0.92, 0.0, 0.5)
	for x: float in [s.position.x - 0.14, s.end.x + 0.14]:
		for i in 20:
			k.bx(concrete, Vector3(x, 0.17, s.position.y + 1.0 + i * 2.0), Vector3(0.28, 0.36, 1.96), 0.05)
	for z: float in [s.position.y - 0.14, s.end.y + 0.14]:
		for i in 16:
			k.bx(concrete, Vector3(s.position.x + 1.0 + i * 2.0, 0.17, z), Vector3(1.96, 0.36, 0.28), 0.05)
	k.instance(self)
	var fence := Kit.new()
	var metal := Mats.worn("fence", Color(0.13, 0.16, 0.19), 0.6, 0.6, 0.8)
	fence.bx(metal, Vector3(0, 0.95, 0), Vector3(0.09, 1.9, 0.09), 0.015)
	fence.bx(metal, Vector3(1.25, 1.55, 0), Vector3(2.45, 0.06, 0.04))
	fence.bx(metal, Vector3(1.25, 0.72, 0), Vector3(2.45, 0.06, 0.04))
	for i in range(1, 10):
		fence.bx(metal, Vector3(i * 0.25, 1.13, 0), Vector3(0.028, 1.18, 0.028))
	fence.bx(Mats.snow(), Vector3(0, 1.95, 0), Vector3(0.14, 0.1, 0.14), 0.045)
	var spots: Array[Transform3D] = []
	var x := s.position.x - 0.45
	while x < s.end.x:
		spots.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.15, s.position.y - 0.45)))
		if x < -5.5 or x > 3.0:
			spots.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.15, s.end.y + 0.45)))
		x += 2.5
	var z := s.position.y - 0.45
	while z < s.end.y - 1.0:
		for px: float in [s.position.x - 0.45, s.end.x + 0.45]:
			spots.append(Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(px, 0.15, z)))
		z += 2.5
	_multi(fence.commit(), spots, true)
	# Откатные ворота на въезде (закрыты)
	var gate := Kit.new()
	var yellow := Mats.paint()
	for gx: float in [-5.4, 3.4]:
		gate.bx(metal, Vector3(gx, 1.2, s.end.y + 0.45), Vector3(0.3, 2.4, 0.3), 0.05)
		gate.bx(Mats.glow("gate_lamp", Color(1.0, 0.55, 0.1), 1.8), Vector3(gx, 2.5, s.end.y + 0.45), Vector3(0.18, 0.18, 0.18), 0.05)
	for y: float in [0.45, 1.65]:
		gate.bx(yellow, Vector3(-1.0, y, s.end.y + 0.45), Vector3(8.5, 0.12, 0.09), 0.02)
	for i in 29:
		gate.bx(yellow, Vector3(-5.2 + i * 0.3, 1.05, s.end.y + 0.45), Vector3(0.045, 1.25, 0.045), 0.008)
	gate.instance(self)


func _streetlights(night: bool, spots: Array[Vector2]) -> void:
	for p: Vector2 in spots:
		var toward := -signf(p.x)
		var k := Kit.new()
		var pole := Mats.worn("pole", Color(0.2, 0.23, 0.26), 0.55, 0.7, 1.0)
		k.cylinder(pole, Transform3D(Basis.IDENTITY, Vector3(0, 2.7, 0)), 0.11, 5.4, 12, 0.07)
		k.cylinder(Mats.paint(), Transform3D(Basis.IDENTITY, Vector3(0, 0.45, 0)), 0.15, 0.9, 12)
		k.tube(pole, [Vector3(0, 5.35, 0), Vector3(toward * 0.4, 5.6, 0), Vector3(toward * 1.1, 5.62, 0)], 0.055)
		k.bx(pole, Vector3(toward * 1.3, 5.6, 0), Vector3(0.62, 0.16, 0.3), 0.06)
		k.bx(Mats.glow("street_lens", Color(1.0, 0.78, 0.48), 3.0), Vector3(toward * 1.32, 5.5, 0), Vector3(0.44, 0.04, 0.2), 0.015)
		k.instance(self, Vector3(p.x, 0, p.y))
		circles.append(Vector3(p.x, p.y, 0.18))
		snow_rects.append(Rect2(p.x - 0.19, p.y - 0.19, 0.38, 0.38))
		var light := SpotLight3D.new()
		light.position = Vector3(p.x + toward * 1.3, 5.4, p.y)
		light.rotation_degrees = Vector3(-90, 0, 0)
		light.light_color = Color(1.0, 0.76, 0.46)
		light.light_energy = 5.0 if night else 3.0
		light.spot_range = 10.0
		light.spot_angle = 58.0
		add_child(light)


func _yard_props() -> void:
	# Парковочные упоры
	var k := Kit.new()
	var concrete := Mats.worn("concrete", Color(0.36, 0.37, 0.38), 0.92, 0.0, 0.5)
	for z: float in [-8.6, -5.9, -3.2, -0.45]:
		k.bx(concrete, Vector3(9.55, 0.11, z), Vector3(0.24, 0.22, 1.5), 0.06)
		for dz: float in [-0.45, 0.0, 0.45]:
			k.bx(Mats.paint(), Vector3(9.55, 0.222, z + dz), Vector3(0.245, 0.012, 0.2))
		_block(Rect2(9.43, z - 0.75, 0.24, 1.5), 0.25)
	# Контейнер у северо-западного угла
	var blue := Mats.worn("container", Color(0.09, 0.2, 0.22), 0.6, 0.45, 0.35)
	k.bx(blue, Vector3(-14.4, 1.3, -16.3), Vector3(2.4, 2.6, 5.6), 0.06)
	for i in 14:
		k.bx(blue, Vector3(-13.18, 1.3, -18.85 + i * 0.39), Vector3(0.07, 2.35, 0.16), 0.02)
	k.bx(Mats.snow(), Vector3(-14.4, 2.67, -16.3), Vector3(2.3, 0.16, 5.5), 0.075)
	_block(Rect2(-15.65, -19.15, 2.5, 5.7), 2.8)
	# Бочки и штабель поддонов у стены
	for p: Vector2 in [Vector2(4.6, -19.3), Vector2(5.35, -19.35), Vector2(4.9, -18.6)]:
		k.cylinder(Mats.worn("barrel", Color(0.35, 0.09, 0.05), 0.6, 0.5, 1.0), Transform3D(Basis.IDENTITY, Vector3(p.x, 0.48, p.y)), 0.32, 0.96, 18)
		for y: float in [0.3, 0.68, 0.95]:
			k.cylinder(Mats.steel(), Transform3D(Basis.IDENTITY, Vector3(p.x, y, p.y)), 0.335, 0.035, 18)
	_block(Rect2(4.25, -19.7, 1.45, 1.45), 1.0)
	var wood := Mats.worn("wood", Color(0.3, 0.2, 0.11), 0.9, 0.0, 1.0)
	for i in 6:
		for dz: float in [-0.45, -0.22, 0.0, 0.22, 0.45]:
			k.bx(wood, Vector3(-12.7, 0.14 + i * 0.16, -14.7 + dz), Vector3(1.15, 0.035, 0.17), 0.006)
		for dx: float in [-0.5, 0.0, 0.5]:
			k.bx(wood, Vector3(-12.7 + dx, 0.07 + i * 0.16, -14.7), Vector3(0.13, 0.11, 1.05), 0.01)
	_block(Rect2(-13.3, -15.25, 1.2, 1.1), 1.0)
	k.instance(self)


func tree_mesh(detail: int) -> ArrayMesh:
	var k := Kit.new()
	var bark := Mats.std("bark", Color(0.09, 0.055, 0.035), 0.95)
	var needle := Mats.std("needle", Color(0.035, 0.095, 0.085), 0.95)
	var frost := Mats.std("frost", Color(0.5, 0.6, 0.7), 0.9)
	k.cylinder(bark, Transform3D(Basis.IDENTITY, Vector3(0, 0.6, 0)), 0.16, 1.2, 7, 0.11, false)
	var tiers := 7 if detail > 1 else 4
	for i in tiers:
		var t := float(i) / tiers
		var r := lerpf(1.55, 0.38, t)
		var y := 0.95 + t * 3.7
		var h := 4.6 / tiers * 1.55
		var sides := 11 if detail > 1 else 7
		k.cylinder(needle, Transform3D(Basis(Vector3.UP, i * 0.9), Vector3(0, y + h * 0.5, 0)), r, h, sides, 0.04, detail > 1)
		k.cylinder(frost, Transform3D(Basis(Vector3.UP, i * 0.9), Vector3(0, y + h * 0.68, 0)), r * 0.66, h * 0.66, sides, 0.02, false)
		if detail > 1:
			for b in 7:
				var a := TAU * b / 7.0 + i * 0.7
				var dir := Vector3(cos(a), 0, sin(a))
				k.cylinder(needle, Kit.along(dir * r * 0.35 + Vector3(0, y + 0.3, 0), dir * r * 1.2 + Vector3(0, y - 0.02, 0)), 0.19, r * 0.9, 5, 0.01, false)
	return k.commit()


func _multi(mesh: Mesh, transforms: Array[Transform3D], shadows: bool) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


func _forest() -> void:
	var near: Array[Transform3D] = []
	var far: Array[Transform3D] = []
	var site := Contracts.SITE
	var keep := site.grow(3.0)
	var tries := 0
	while (near.size() < 90 or far.size() < 850) and tries < 9000:
		tries += 1
		var p := Vector2(_rng.randf_range(-80, 80), _rng.randf_range(-90, 85))
		if keep.has_point(p) or (p.y < -15.0 and p.y > -30.0 and p.x > -15.0 and p.x < 8.0) or (p.y > 0 and absf(p.x + 1.0) < 6.0):
			continue
		var close := site.grow(13.0).has_point(p)
		if not close and _noise.get_noise_2d(p.x * 1.6, p.y * 1.6) < -0.06:
			continue
		var scale := _rng.randf_range(0.75, 1.45)
		var t := Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(scale, scale * _rng.randf_range(0.9, 1.25), scale)),
			Vector3(p.x, _outer_height(p.x, p.y) - 0.15, p.y))
		if close:
			if near.size() < 90:
				near.append(t)
		elif far.size() < 850:
			far.append(t)
	_multi(tree_mesh(2), near, true)
	_multi(tree_mesh(1), far, false)
	# Посёлок вдали: домики с тёплыми окнами
	var k := Kit.new()
	var warm := Mats.glow("far_window", Color(1.0, 0.65, 0.25), 2.0)
	for i in 9:
		var p := Vector3(-48.0 + i * 11.0 + _rng.randf_range(-3, 3), 0, -44.0 - _rng.randf_range(0, 14))
		p.y = _outer_height(p.x, p.z) - 0.2
		var width := _rng.randf_range(3.5, 6.0)
		k.bx(Mats.std("house", Color(0.09, 0.1, 0.13), 0.9), p + Vector3(0, 1.4, 0), Vector3(width, 2.8, 3.5))
		k.extrude(Mats.snow(), Transform3D(Basis.IDENTITY, p), PackedVector2Array([Vector2(-2.0, 2.75), Vector2(2.0, 2.75), Vector2(0, 4.3)]), width + 0.4)
		for w in 3:
			if _rng.randf() < 0.75:
				k.bx(warm, p + Vector3((w - 1) * width * 0.28, 1.4, 1.76), Vector3(0.6, 0.7, 0.03))
	k.instance(self)


func _zones(contract: Dictionary) -> void:
	zone_lines = Node3D.new()
	add_child(zone_lines)
	var amber := Mats.glow("zone_amber", Color(1.0, 0.62, 0.05), 1.0)
	var blue := Mats.glow("zone_blue", Color(0.1, 0.55, 1.0), 0.8)
	var green := Mats.glow("zone_green", Color(0.15, 1.0, 0.4), 0.8)
	for z: Array in contract["zones"]:
		_outline(z[1], amber, z[0], 0.4)
	for r: Rect2 in contract["storage"]:
		_outline(r, blue, "Складирование снега", 0.38)
	_outline(Contracts.RETURN_ZONE, green, "Возврат техники", 0.44)
	_fade_near(zone_lines)
	# Цели маршрутов: куда должен быть открыт проезд к концу смены
	var mark := Mats.glow("route_mark", Color(0.3, 1.0, 0.8), 1.3)
	for route: Array in contract["routes"]:
		var at: Vector2 = route[1]
		var k := Kit.new()
		k.cylinder(mark, Transform3D(Basis(Vector3.RIGHT, PI), Vector3(0, 2.55, 0)), 0.2, 0.34, 4, 0.0)
		var node := Node3D.new()
		node.position = Vector3(at.x, 0, at.y)
		zone_lines.add_child(node)
		k.instance(node)
		var l := Label3D.new()
		l.text = route[0]
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.font_size = 40
		l.pixel_size = 0.006
		l.outline_size = 10
		l.modulate = Color(0.55, 1.0, 0.85)
		l.position = Vector3(0, 2.95, 0)
		l.visibility_range_begin = 5.0
		node.add_child(l)


func _fade_near(node: Node3D) -> void:
	# Подписи зон не должны заслонять обзор из кабины
	for child in node.get_children():
		if child is Label3D:
			child.visibility_range_begin = 9.0
		else:
			_fade_near(child)


func _outline(r: Rect2, mat: Material, caption: String, y: float) -> void:
	var k := Kit.new()
	var corners := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i + 1) % 4]
		var count := maxi(1, int(a.distance_to(b) / 0.9))
		for j in count:
			var p := a.lerp(b, (j + 0.15) / count)
			var q := a.lerp(b, (j + 0.65) / count)
			k.rod(mat, Vector3(p.x, y, p.y), Vector3(q.x, y, q.y), 0.025, 4)
		k.rod(mat, Vector3(a.x, 0, a.y), Vector3(a.x, y + 0.35, a.y), 0.03, 5)
	var node := k.instance(zone_lines)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var label := Label3D.new()
	label.text = caption
	label.font_size = 48
	label.pixel_size = 0.0045
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = mat.emission
	label.outline_size = 10
	label.position = Vector3(r.get_center().x, y + 0.7, r.get_center().y)
	zone_lines.add_child(label)


func set_shadows(on: bool, distance: float) -> void:
	sun.shadow_enabled = on
	sun.directional_shadow_max_distance = distance
