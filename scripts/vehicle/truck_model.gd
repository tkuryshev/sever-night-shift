extends "res://scripts/vehicle/loader_model.gd"
## VARDE VX 560 - трёхосный бескапотный 6×4 норвежской дорожной службы с поворотным
## скоростным отвалом. Марка вымышленная, пропорции - по современной короткой кабине 6×4.
##
## Начало координат - центр задней тележки на уровне дороги, вперёд = -Z.
## front - неподрессоренная часть (колёса, отвал), rear - кузов на подвеске (рама,
## кабина, разбрасыватель): его физика качает при разгоне, торможении и ударах.

const Kit2 = preload("res://scripts/vehicle/truck_kit.gd")

const R := 0.54                    # шина 315/80 R22,5
const AXLE_F := -4.6
const AXLE_R := [-0.675, 0.675]
const HW := 1.8                    # полуширина отвала
const EYE := Vector3(-0.55, 2.9, -4.74)

var interior: Node3D               # видно только из кабины (и через стёкла в гараже)
var glass_cab: MeshInstance3D      # лобовое стекло для вида изнутри
var wipers: Array[Node3D] = []
var needle_speed: Node3D
var needle_rpm: Node3D
var screen_text: Label3D
var dash_text: Label3D
var joystick: Node3D
var beacon_rotors: Array[Node3D] = []
var mirrors: Array = []            # {quad, pos, yaw, fov}
var caked: Array[Node3D] = []      # налипший снег, нарастающий за смену
var steer_hubs: Array[Node3D] = []
var drl_mat: StandardMaterial3D
var tail_mat: StandardMaterial3D
var brake_mat: StandardMaterial3D
var amber_mat: StandardMaterial3D
var led_dash: StandardMaterial3D


func _init() -> void:
	wheel_r = R
	blade_z = -7.75
	blade_w = HW * 2.0
	blade_h = 1.25
	track = 1.04
	lf = 4.6
	lr = 0.0
	super()


# ------------------------------------------------------------ Материалы

static func paint_orange() -> ShaderMaterial:
	# сигнальная краска читается и в полярной ночи, низ забрызган солью
	return _paint("truck_orange", Color(0.93, 0.34, 0.025), Vector3(0.09, 0.028, 0.0), 0.26, 0.2, 0.75, 1.85, 0.95)


static func paint_plow() -> ShaderMaterial:
	return _paint("plow_red", Color(0.82, 0.2, 0.02), Vector3(0.06, 0.013, 0.0), 0.4, 0.22, -0.1, 0.75, 0.7)


static func paint_chassis() -> ShaderMaterial:
	return _paint("chassis", Color(0.04, 0.043, 0.05), Vector3.ZERO, 0.45, 0.4, 0.2, 1.25, 0.6)


static func _paint(key: String, color: Color, glow: Vector3, rough: float, metal: float, low: float, high: float, dirt: float) -> ShaderMaterial:
	if Mats._cache.has(key):
		return Mats._cache[key]
	if not Mats._cache.has("truck_grain"):
		var noise := FastNoiseLite.new()
		noise.seed = 812
		noise.frequency = 0.045
		noise.fractal_octaves = 4
		var image := noise.get_seamless_image(256, 256)
		image.generate_mipmaps()
		Mats._cache["truck_grain"] = ImageTexture.create_from_image(image)
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/truck_paint.gdshader")
	m.set_shader_parameter("grain", Mats._cache["truck_grain"])
	m.set_shader_parameter("paint", color)
	m.set_shader_parameter("glow", glow)
	m.set_shader_parameter("roughness", rough)
	m.set_shader_parameter("metallic", metal)
	m.set_shader_parameter("dirt_low", low)
	m.set_shader_parameter("dirt_high", high)
	m.set_shader_parameter("dirt_amount", dirt)
	Mats._cache[key] = m
	return m


static func plastic() -> StandardMaterial3D:
	return _dirty("plastic", Color(0.05, 0.052, 0.058), 0.78, 0.0, 1.4, 0.82)


static func alu() -> StandardMaterial3D:
	return _dirty("alu", Color(0.55, 0.58, 0.62), 0.34, 0.85, 0.8, 0.75)


static func steel_worn() -> StandardMaterial3D:
	return _dirty("plow_steel", Color(0.52, 0.54, 0.56), 0.26, 0.92, 1.7, 0.6)


static func body_grey() -> ShaderMaterial:
	return _paint("hopper", Color(0.19, 0.21, 0.24), Vector3.ZERO, 0.42, 0.45, 1.1, 2.0, 0.75)


static func trim() -> StandardMaterial3D:
	return _lit(Mats.std("cab_trim", Color(0.15, 0.155, 0.17), 0.7), Color(0.032, 0.038, 0.05))


static func soft() -> StandardMaterial3D:
	return _lit(_dirty("seat_cloth", Color(0.1, 0.115, 0.14), 0.97, 0.0, 9.0, 0.6), Color(0.012, 0.015, 0.022))


## Лёгкое собственное свечение: салон читается даже в тени крыши (рассеянный свет приборов).
static func _lit(m: StandardMaterial3D, glow: Color) -> StandardMaterial3D:
	m.emission_enabled = true
	m.emission = glow
	return m


static func snowcake() -> StandardMaterial3D:
	var m := _dirty("snowcake", Color(0.82, 0.86, 0.93), 0.93, 0.0, 2.6, 0.82)
	m.rim_enabled = true
	m.rim = 0.25
	return m


## Краска с лёгкой грязью и наледью: трипланарный шум без внешних текстур.
static func _dirty(key: String, color: Color, rough: float, metal: float, scale: float, low: float) -> StandardMaterial3D:
	var fresh := not Mats._cache.has(key)
	var m := Mats.std(key, color, rough, metal)
	if fresh:
		var noise := FastNoiseLite.new()
		noise.seed = hash(key) & 0xffff
		noise.frequency = 0.018
		noise.fractal_octaves = 5
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.18, 0.45, 0.8])
		ramp.colors = PackedColorArray([Color(low, low * 0.97, low * 0.95), Color(0.95, 0.95, 0.95), Color(1, 1, 1)])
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


# ------------------------------------------------------------ Сборка

func _build() -> void:
	drl_mat = Mats.glow("truck_drl", Color(0.92, 0.95, 1.0), 2.4)
	tail_mat = Mats.glow("truck_tail", Color(1.0, 0.04, 0.02), 1.3)
	brake_mat = StandardMaterial3D.new()
	brake_mat.albedo_color = Color(0.25, 0.01, 0.01)
	brake_mat.emission_enabled = true
	brake_mat.emission = Color(1.0, 0.05, 0.02)
	brake_mat.emission_energy_multiplier = 0.3
	amber_mat = Mats.glow("truck_amber", Color(1.0, 0.52, 0.03), 1.8)
	led_dash = Mats.glow("truck_led", Color(0.25, 0.9, 0.7), 1.0)
	interior = Node3D.new()
	interior.name = "Interior"
	rear.add_child(interior)
	_build_chassis()
	_build_cab_shell()
	_build_cab_front()
	_build_cab_details()
	_build_glass()
	_build_interior()
	_build_spreader()
	_build_wheels()
	_build_blade()
	_build_links()
	_build_lights()
	_build_caked()


func _build_guides() -> void:
	pass  # маркеры кромки - настоящие вешки на отвале


func _kit() -> Kit2:
	return Kit2.new()


func _z_rot() -> Basis:
	return Basis(Vector3.FORWARD, PI * 0.5)   # ось Y цилиндра -> X


func _x_rot() -> Basis:
	return Basis(Vector3.RIGHT, PI * 0.5)     # ось Y цилиндра -> Z


func _cyl(k: Kit2, mat: Material, pos: Vector3, radius: float, length: float, axis := 1, sides := 16, top := -1.0) -> void:
	var basis := _z_rot() if axis == 0 else (Basis.IDENTITY if axis == 1 else _x_rot())
	k.cylinder(mat, Transform3D(basis, pos), radius, length, sides, top)


func _bolts(k: Kit2, mat: Material, points: Array, axis := 2, radius := 0.018) -> void:
	for p: Vector3 in points:
		_cyl(k, mat, p, radius, 0.025, axis, 6)


func _build_chassis() -> void:
	var k := _kit()
	var frame := paint_chassis()
	var steel := Mats.steel()
	var black := Mats.black()
	# Лонжероны С-профиля с отверстиями и поперечины
	for x: float in [-0.43, 0.43]:
		k.bx(frame, Vector3(x, 0.99, -1.95), Vector3(0.06, 0.27, 8.1), 0.008)
		for y: float in [0.865, 1.115]:
			k.bx(frame, Vector3(x - signf(x) * 0.045, y, -1.95), Vector3(0.11, 0.025, 8.1))
		for i in 26:
			var z := -3.7 + i * 0.21
			_cyl(k, black, Vector3(x * 1.072, 0.99 + (0.05 if i % 2 == 0 else -0.05), z), 0.022, 0.012, 0, 7)
	for z: float in [-5.9, -4.0, -2.6, -1.35, 0.0, 1.35, 2.0]:
		k.bx(frame, Vector3(0, 0.98, z), Vector3(0.84, 0.16, 0.11), 0.02)
	# Двигатель, картер и коробка передач под кабиной
	k.bx(frame, Vector3(0, 0.98, -5.05), Vector3(0.62, 0.5, 1.05), 0.12)
	k.bx(black, Vector3(0, 0.66, -5.0), Vector3(0.44, 0.22, 0.75), 0.08)
	for i in 6:
		_cyl(k, frame, Vector3(0.34, 1.05, -5.45 + i * 0.16), 0.055, 0.12, 0, 10)
	k.tube(steel, [Vector3(0.38, 1.05, -5.5), Vector3(0.42, 1.0, -4.9), Vector3(0.5, 0.8, -4.3), Vector3(0.7, 0.72, -3.5)], 0.065, 9)
	_cyl(k, frame, Vector3(0, 0.86, -4.15), 0.27, 0.45, 2, 16)
	_cyl(k, frame, Vector3(0, 0.82, -3.65), 0.2, 0.6, 2, 14, 0.16)
	for z: float in [-4.35, -4.0, -3.8, -3.5]:
		_cyl(k, steel, Vector3(0, 0.84, z), 0.23 if z > -3.9 else 0.285, 0.025, 2, 16)
	# Карданные валы с крестовинами
	k.rod(steel, Vector3(0, 0.78, -3.35), Vector3(0, 0.62, -0.95), 0.07, 10)
	k.rod(steel, Vector3(0, 0.6, -0.4), Vector3(0, 0.6, 0.4), 0.06, 10)
	for z: float in [-3.3, -2.1, -0.98]:
		_cyl(k, frame, Vector3(0, lerpf(0.78, 0.62, (z + 3.35) / 2.4), z), 0.1, 0.11, 2, 10)
	# Мосты: балки, редукторы с крышками
	for z: float in AXLE_R:
		_cyl(k, frame, Vector3(0, R, z), 0.11, 1.55, 0, 12)
		_cyl(k, frame, Vector3(0, R, z), 0.27, 0.36, 2, 18)
		_cyl(k, steel, Vector3(0, R, z + 0.19), 0.19, 0.04, 2, 16)
		var ring: Array = []
		for i in 10:
			var a := TAU * i / 10.0
			ring.append(Vector3(cos(a) * 0.15, R + sin(a) * 0.15, z + 0.215))
		_bolts(k, frame, ring)
		# Пневмоподушки и реактивные тяги
		for x: float in [-0.52, 0.52]:
			_cyl(k, Mats.rubber(), Vector3(x, 0.77, z + 0.3 * signf(z)), 0.14, 0.24, 1, 14)
			_cyl(k, steel, Vector3(x, 0.905, z + 0.3 * signf(z)), 0.15, 0.03, 1, 14)
			k.rod(frame, Vector3(x * 0.8, 0.5, z), Vector3(x * 0.8, 0.82, z - signf(z) * 0.62), 0.04)
	# Передняя балка, рессоры, рулевые тяги
	_cyl(k, frame, Vector3(0, R - 0.05, AXLE_F), 0.075, 1.7, 0, 10)
	for x: float in [-0.66, 0.66]:
		for leaf in 3:
			var half := 0.72 - leaf * 0.14
			k.tube(frame, [Vector3(x, 0.88 - leaf * 0.035, AXLE_F - half), Vector3(x, 0.63 - leaf * 0.035, AXLE_F - half * 0.4),
				Vector3(x, 0.63 - leaf * 0.035, AXLE_F + half * 0.4), Vector3(x, 0.88 - leaf * 0.035, AXLE_F + half)], 0.02, 6)
		k.rod(Mats.std("damper", Color(0.6, 0.45, 0.05), 0.4, 0.4), Vector3(x, 0.55, AXLE_F + 0.18), Vector3(x * 0.8, 1.08, AXLE_F + 0.32), 0.045)
	k.rod(steel, Vector3(-0.9, 0.42, AXLE_F + 0.22), Vector3(0.9, 0.42, AXLE_F + 0.22), 0.025)
	# Топливный бак слева: алюминиевый, с хомутами и крышкой
	var tank := PackedVector2Array([Vector2(-3.25, 0.55), Vector2(-3.15, 0.48), Vector2(-2.0, 0.48), Vector2(-1.9, 0.55),
		Vector2(-1.9, 1.1), Vector2(-2.0, 1.18), Vector2(-3.15, 1.18), Vector2(-3.25, 1.1)])
	k.slab(alu(), -0.86, tank, 0.66, 0.09)
	for z: float in [-2.95, -2.2]:
		k.bx(black, Vector3(-0.86, 0.83, z), Vector3(0.69, 0.72, 0.06), 0.09)
		k.bx(frame, Vector3(-0.56, 0.83, z), Vector3(0.1, 0.5, 0.09), 0.01)
	_cyl(k, black, Vector3(-1.2, 1.05, -2.55), 0.065, 0.05, 0, 14)
	# Бак мочевины (синяя крышка) и аккумуляторный ящик
	k.bx(plastic(), Vector3(-0.87, 0.8, -3.6), Vector3(0.55, 0.55, 0.45), 0.09)
	_cyl(k, Mats.std("adblue", Color(0.02, 0.15, 0.7), 0.4), Vector3(-1.12, 1.1, -3.6), 0.055, 0.06)
	k.bx(alu(), Vector3(0.88, 0.78, -2.0), Vector3(0.6, 0.55, 0.62), 0.06)
	for z: float in [-2.18, -1.82]:
		k.bx(black, Vector3(1.19, 0.92, z), Vector3(0.02, 0.05, 0.09), 0.008)
	# Глушитель с нейтрализатором справа и выхлоп за кабиной
	var can := PackedVector2Array([Vector2(-3.45, 0.55), Vector2(-3.32, 0.45), Vector2(-2.6, 0.45), Vector2(-2.48, 0.55),
		Vector2(-2.48, 1.13), Vector2(-2.6, 1.23), Vector2(-3.32, 1.23), Vector2(-3.45, 1.13)])
	k.slab(alu(), 0.87, can, 0.64, 0.11)
	for i in 7:
		k.bx(black, Vector3(1.196, 0.62 + i * 0.075, -2.96), Vector3(0.012, 0.022, 0.6), 0.004)
	k.tube(steel, [Vector3(0.95, 1.2, -3.2), Vector3(1.02, 1.45, -3.45), Vector3(1.05, 1.8, -3.52), Vector3(1.05, 3.5, -3.52)], 0.085, 10)
	for i in 4:
		_cyl(k, black, Vector3(1.05, 2.2 + i * 0.3, -3.52), 0.12, 0.14, 1, 14)
	_cyl(k, black, Vector3(1.05, 3.52, -3.52), 0.092, 0.06, 1, 12)
	# Воздушные баллоны тормозов и шланги
	for i in 2:
		_cyl(k, frame, Vector3(0.82, 0.58 + i * 0.27, -1.62 + 0.0), 0.12, 0.6, 0, 14)
		k.tube(black, [Vector3(0.6, 0.6 + i * 0.27, -1.62), Vector3(0.3, 0.75, -1.3), Vector3(0.2, 0.6, -0.7)], 0.014, 5)
	for x: float in [-0.3, -0.24, 0.24]:
		k.tube(black, [Vector3(x, 1.14, -5.9), Vector3(x, 1.16, -3.9), Vector3(x * 0.8, 1.06, -2.6), Vector3(x, 1.14, -0.2), Vector3(x, 1.1, 1.9)], 0.016, 5)
	# Крылья задней тележки, брызговики с отражателями
	for side: float in [-1.0, 1.0]:
		for z: float in AXLE_R:
			var arc := PackedVector2Array()
			for i in 7:
				var a := lerpf(0.18, 0.82, i / 6.0) * PI
				arc.append(Vector2(z - cos(a) * 0.68, R + sin(a) * 0.68))
			for i in 7:
				var a := lerpf(0.82, 0.18, i / 6.0) * PI
				arc.append(Vector2(z - cos(a) * 0.63, R + sin(a) * 0.63))
			k.extrude(plastic(), Transform3D(Basis.IDENTITY, Vector3(side * 0.98, 0, 0)), arc, 0.5)
		k.bx(Mats.rubber(), Vector3(side * 0.92, 0.62, 1.48), Vector3(0.6, 0.72, 0.035), 0.012)
		k.bx(Mats.glow("refl_red", Color(0.9, 0.05, 0.02), 0.35), Vector3(side * 0.92, 0.36, 1.5), Vector3(0.52, 0.055, 0.012))
		# Боковые габариты на раме
		for z: float in [-3.45, -1.75, 1.6]:
			k.bx(black, Vector3(side * 0.49, 1.13, z), Vector3(0.05, 0.06, 0.12), 0.012)
			k.bx(amber_mat, Vector3(side * 0.52, 1.13, z), Vector3(0.012, 0.035, 0.085), 0.004)
	# Задний брус и фонари
	k.bx(frame, Vector3(0, 0.74, 2.12), Vector3(2.4, 0.16, 0.12), 0.025)
	for x: float in [-0.95, 0.95]:
		k.bx(black, Vector3(x, 0.95, 2.14), Vector3(0.46, 0.17, 0.09), 0.025)
		k.bx(tail_mat, Vector3(x - 0.12, 0.95, 2.19), Vector3(0.13, 0.11, 0.015), 0.005)
		k.bx(brake_mat, Vector3(x + 0.03, 0.95, 2.19), Vector3(0.13, 0.11, 0.015), 0.005)
		k.bx(amber_mat, Vector3(x + 0.165, 0.95, 2.19), Vector3(0.09, 0.11, 0.015), 0.005)
		k.bx(frame, Vector3(x * 0.55, 0.85, 2.02), Vector3(0.08, 0.2, 0.2), 0.012)
	k.instance(rear)


func _door_profile() -> PackedVector2Array:
	var p := PackedVector2Array([Vector2(-6.0, 1.04), Vector2(-5.32, 1.04)])
	# арка переднего колеса
	for i in 9:
		var a := lerpf(0.73, 0.27, i / 8.0) * PI
		p.append(Vector2(AXLE_F + cos(a) * 0.8, 0.54 + sin(a) * 0.8 - 0.0))
	p.append_array(PackedVector2Array([Vector2(-3.88, 1.04), Vector2(-3.72, 1.04), Vector2(-3.72, 2.14), Vector2(-6.0, 2.14)]))
	return p


func _build_cab_shell() -> void:
	var k := _kit()
	var paint := paint_orange()
	var seal := Mats.rubber()
	var black := Mats.black()
	for side: float in [-1.0, 1.0]:
		# Нижняя часть борта с колёсной аркой
		k.slab(paint, side * 1.215, _door_profile(), 0.075, 0.025)
		# Расширитель арки из чёрного пластика
		var flare := PackedVector2Array()
		for i in 13:
			var a := lerpf(0.13, 0.87, i / 12.0) * PI
			flare.append(Vector2(AXLE_F - cos(a) * 0.82, 0.54 + sin(a) * 0.82))
		for i in 13:
			var a := lerpf(0.87, 0.13, i / 12.0) * PI
			flare.append(Vector2(AXLE_F - cos(a) * 0.68, 0.54 + sin(a) * 0.68))
		k.slab(plastic(), side * 1.245, flare, 0.11, 0.035)
		# Стойки и верхняя балка проёмов
		k.tube(paint, [Vector3(side * 1.19, 2.12, -5.99), Vector3(side * 1.165, 2.6, -5.93), Vector3(side * 1.14, 3.12, -5.84)], 0.062, 9)
		k.bx(paint, Vector3(side * 1.2, 2.58, -4.36), Vector3(0.085, 0.95, 0.17), 0.028)
		k.bx(paint, Vector3(side * 1.2, 2.58, -3.79), Vector3(0.085, 0.95, 0.15), 0.028)
		k.bx(paint, Vector3(side * 1.19, 3.08, -4.8), Vector3(0.09, 0.15, 2.14), 0.035)
		# Уплотнители окон: дверное и заднее боковое
		var x := side * 1.235
		k.loop(seal, [Vector3(x, 2.18, -5.9), Vector3(x, 2.18, -4.47), Vector3(x, 2.98, -4.47), Vector3(x, 2.99, -5.72), Vector3(x, 2.6, -5.86)], 0.022)
		k.loop(seal, [Vector3(x, 2.45, -4.24), Vector3(x, 2.45, -3.9), Vector3(x, 2.95, -3.9), Vector3(x, 2.95, -4.24)], 0.02)
		# Стык двери
		var seam: Array = [Vector3(side * 1.256, 2.13, -5.93), Vector3(side * 1.256, 1.34, -5.93), Vector3(side * 1.256, 1.22, -5.38),
			Vector3(side * 1.256, 1.38, -5.05), Vector3(side * 1.256, 1.47, -4.6), Vector3(side * 1.256, 1.5, -4.42), Vector3(side * 1.256, 2.13, -4.42)]
		k.tube(black, seam, 0.008, 4)
		# Ручка двери, поручни
		k.bx(black, Vector3(side * 1.262, 1.95, -4.62), Vector3(0.035, 0.09, 0.22), 0.018)
		k.bx(alu(), Vector3(side * 1.285, 1.95, -4.62), Vector3(0.02, 0.045, 0.16), 0.008)
		k.tube(black, [Vector3(side * 1.23, 1.7, -4.33), Vector3(side * 1.3, 1.82, -4.33), Vector3(side * 1.3, 2.9, -4.33), Vector3(side * 1.23, 3.0, -4.33)], 0.022, 7)
		# Ступени: две решётчатые, в нише за бампером
		k.bx(black, Vector3(side * 1.11, 0.78, -5.64), Vector3(0.1, 0.62, 0.62), 0.02)
		for s: Array in [[0.48, 1.16], [0.83, 1.19]]:
			var y: float = s[0]
			k.bx(alu(), Vector3(side * float(s[1]), y, -5.64), Vector3(0.24, 0.035, 0.56), 0.008)
			for i in 9:
				k.bx(steel_worn(), Vector3(side * float(s[1]), y + 0.022, -5.88 + i * 0.06), Vector3(0.23, 0.012, 0.018))
			k.bx(plastic(), Vector3(side * (float(s[1]) + 0.125), y - 0.015, -5.64), Vector3(0.02, 0.085, 0.6), 0.008)
		k.bx(plastic(), Vector3(side * 1.14, 0.66, -5.95), Vector3(0.22, 0.75, 0.07), 0.025)
		k.bx(plastic(), Vector3(side * 1.14, 0.66, -5.33), Vector3(0.22, 0.6, 0.06), 0.025)
		# Повторитель поворота и габарит на борту
		k.bx(black, Vector3(side * 1.262, 1.5, -5.86), Vector3(0.03, 0.09, 0.17), 0.012)
		k.bx(amber_mat, Vector3(side * 1.278, 1.5, -5.86), Vector3(0.012, 0.055, 0.13), 0.005)
		# Воздуховод за кабиной (дефлектор)
		k.bx(plastic(), Vector3(side * 1.19, 2.3, -3.64), Vector3(0.1, 1.75, 0.09), 0.03)
	# Крыша: скруглённая, с рёбрами
	var roof := PackedVector2Array([Vector2(-5.9, 3.13), Vector2(-5.86, 3.27), Vector2(-5.66, 3.4), Vector2(-5.2, 3.46),
		Vector2(-4.0, 3.46), Vector2(-3.74, 3.38), Vector2(-3.7, 3.12)])
	k.slab(paint, 0.0, roof, 2.5, 0.13)
	for x: float in [-0.7, -0.35, 0.0, 0.35, 0.7]:
		k.bx(paint, Vector3(x, 3.462, -4.6), Vector3(0.11, 0.025, 1.3), 0.012)
	# Задняя стенка с окном
	k.bx(paint, Vector3(0, 1.88, -3.72), Vector3(2.4, 1.2, 0.07), 0.02)
	k.bx(paint, Vector3(0, 3.06, -3.72), Vector3(2.4, 0.2, 0.07), 0.02)
	for x: float in [-0.95, 0.95]:
		k.bx(paint, Vector3(x, 2.72, -3.72), Vector3(0.5, 0.5, 0.07), 0.02)
	k.loop(seal, [Vector3(-0.69, 2.49, -3.69), Vector3(0.69, 2.49, -3.69), Vector3(0.69, 2.95, -3.69), Vector3(-0.69, 2.95, -3.69)], 0.022)
	for x: float in [-0.35, 0.0, 0.35]:
		k.bx(black, Vector3(x, 2.72, -3.69), Vector3(0.025, 0.46, 0.02))
	for y: float in [1.55, 1.85, 2.15]:
		k.bx(paint, Vector3(0, y, -3.675), Vector3(2.2, 0.06, 0.02), 0.01)
	# Пол и днище кабины с колёсными нишами
	k.bx(paint_chassis(), Vector3(0, 1.42, -4.8), Vector3(1.55, 0.14, 2.2), 0.03)
	for x: float in [-0.98, 0.98]:
		k.bx(paint_chassis(), Vector3(x, 1.45, -4.6), Vector3(0.45, 0.08, 1.3), 0.02)
		k.bx(paint_chassis(), Vector3(x, 1.3, -5.58), Vector3(0.45, 0.3, 0.66), 0.05)
		k.bx(paint_chassis(), Vector3(x, 1.25, -3.86), Vector3(0.45, 0.3, 0.3), 0.05)
	k.instance(rear)


func _build_cab_front() -> void:
	var k := _kit()
	var paint := paint_orange()
	var black := Mats.black()
	var steel := Mats.steel()
	# Лобовая стенка под стеклом: слегка выпуклая
	var face := func(u: float, v: float) -> Vector3:
		var x := lerpf(-1.21, 1.21, u)
		var y := lerpf(1.06, 2.1, v)
		return Vector3(x, y, -6.0 - 0.055 * (1.0 - pow(x / 1.21, 4.0)))
	k.surface(paint, face, 24, 4, Vector3.FORWARD)
	# Козырёк водостока под стеклом
	var cowl: Array = []
	for i in 13:
		var x := lerpf(-1.2, 1.2, i / 12.0)
		cowl.append(Vector3(x, 2.11, -6.015 - 0.055 * (1.0 - pow(x / 1.21, 4.0))))
	k.tube(plastic(), cowl, 0.038, 8)
	# Глубокая решётка радиатора: ниша, рамка и ламели
	k.bx(black, Vector3(0, 1.43, -6.05), Vector3(1.7, 0.6, 0.03), 0.01)
	for i in 21:
		k.bx(Mats.std("mesh_dark", Color(0.08, 0.085, 0.09), 0.5, 0.6), Vector3(-0.8 + i * 0.08, 1.43, -6.07), Vector3(0.008, 0.57, 0.01))
	for i in 5:
		var y := 1.18 + i * 0.125
		var half := 0.86 - absf(i - 2) * 0.02
		var slat: Array = []
		for j in 9:
			var x := lerpf(-half, half, j / 8.0)
			slat.append(Vector3(x, y, -6.115 - 0.04 * (1.0 - pow(x / 0.9, 2.0))))
		k.tube(plastic(), slat, 0.027, 8)
		var shine: Array = []
		for p: Vector3 in slat:
			shine.append(p + Vector3(0, 0.014, -0.022))
		k.tube(alu(), shine, 0.007, 4)
	for side: float in [-1.0, 1.0]:
		k.tube(plastic(), [Vector3(side * 0.86, 1.1, -6.09), Vector3(side * 0.94, 1.22, -6.11), Vector3(side * 0.93, 1.66, -6.11),
			Vector3(side * 0.84, 1.77, -6.09)], 0.045, 8)
		# Угловые дефлекторы воздуха
		k.bx(plastic(), Vector3(side * 1.19, 1.58, -6.0), Vector3(0.11, 0.95, 0.12), 0.04)
		for i in 4:
			k.bx(black, Vector3(side * 1.245, 1.3 + i * 0.16, -6.0), Vector3(0.012, 0.05, 0.085))
	k.tube(plastic(), [Vector3(-0.84, 1.77, -6.09), Vector3(0, 1.8, -6.15), Vector3(0.84, 1.77, -6.09)], 0.04, 8)
	# Эмблема: горная вершина в кольце
	var badge: Array = []
	for i in 17:
		badge.append(Vector3(cos(TAU * i / 16.0) * 0.1, 1.95 + sin(TAU * i / 16.0) * 0.1, -6.07))
	k.tube(Mats.chrome(), badge, 0.011, 5)
	k.tube(Mats.chrome(), [Vector3(-0.08, 1.92, -6.07), Vector3(-0.025, 1.99, -6.07), Vector3(0.01, 1.95, -6.07),
		Vector3(0.03, 1.975, -6.07), Vector3(0.08, 1.92, -6.07)], 0.009, 5)
	# Бампер: стальной, трёхсекционный, с фарами в глубоких нишах
	var bumper := PackedVector2Array([Vector2(-6.23, 0.68), Vector2(-6.2, 0.62), Vector2(-5.98, 0.62), Vector2(-5.98, 1.07),
		Vector2(-6.16, 1.07), Vector2(-6.23, 0.98)])
	k.slab(plastic(), 0.0, bumper, 1.4, 0.03)
	for side: float in [-1.0, 1.0]:
		k.slab(paint, side * 0.98, bumper, 0.54, 0.07)
		k.bx(black, Vector3(side * 0.98, 0.85, -6.225), Vector3(0.42, 0.22, 0.04), 0.03)
		for i in 2:
			var x := side * (0.88 + i * 0.2)
			_cyl(k, Mats.chrome(), Vector3(x, 0.85, -6.245), 0.082, 0.02, 2, 16)
			_cyl(k, black, Vector3(x, 0.85, -6.252), 0.062, 0.02, 2, 16)
			_cyl(k, lens_mat, Vector3(x, 0.85, -6.262), 0.045, 0.015, 2, 14)
		k.bx(drl_mat, Vector3(side * 0.98, 0.995, -6.228), Vector3(0.38, 0.022, 0.015), 0.006)
		_cyl(k, Mats.chrome(), Vector3(side * 0.56, 0.74, -6.245), 0.04, 0.03, 2, 10)
	for i in 7:
		k.bx(black, Vector3(-0.48 + i * 0.16, 0.78, -6.235), Vector3(0.1, 0.12, 0.012), 0.004)
	# Номерной знак
	k.bx(Mats.std("plate_white", Color(0.85, 0.86, 0.84), 0.4), Vector3(0, 0.98, -6.235), Vector3(0.52, 0.11, 0.012), 0.003)
	_bolts(k, steel, [Vector3(-0.66, 0.9, -6.235), Vector3(0.66, 0.9, -6.235), Vector3(-1.2, 1.0, -6.23), Vector3(1.2, 1.0, -6.23)])
	k.instance(rear)
	_label(rear, "VARDE", Vector3(0, 1.82, -6.2), PI, 0.0017, Color(0.9, 0.92, 0.95), 76)
	_label(rear, "VX 560", Vector3(0.82, 1.94, -6.075), PI, 0.0011, Color(0.08, 0.08, 0.09), 64)
	_label(rear, "VX 5601", Vector3(0, 0.98, -6.245), PI, 0.0012, Color(0.03, 0.03, 0.04), 64)
	for side: float in [-1.0, 1.0]:
		_label(rear, "VARDE VEIDRIFT", Vector3(side * 1.259, 1.7, -5.22), side * PI * 0.5, 0.0019, Color(0.04, 0.04, 0.045), 80)
		_label(rear, "NORDVIK · BRØYTING 07", Vector3(side * 1.259, 1.57, -5.22), side * PI * 0.5, 0.0012, Color(0.96, 0.96, 0.96), 64)


func _label(parent: Node3D, text: String, pos: Vector3, yaw: float, pixel: float, color: Color, size := 64) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.rotation.y = yaw
	l.pixel_size = pixel
	l.font_size = size
	l.outline_size = 0
	l.modulate = color
	l.shaded = true
	l.double_sided = false
	l.no_depth_test = false
	parent.add_child(l)
	return l


func _build_cab_details() -> void:
	var k := _kit()
	var black := Mats.black()
	var paint := paint_orange()
	var housing := plastic()
	# Солнцезащитный козырёк над стеклом
	var visor := func(u: float, v: float) -> Vector3:
		var x := lerpf(-1.18, 1.18, u)
		return Vector3(x, lerpf(3.18, 3.1, v), lerpf(-5.86, -6.14, v) - 0.04 * (1.0 - pow(x / 1.18, 2.0)))
	k.surface(Mats.std("visor", Color(0.015, 0.02, 0.025), 0.15, 0.4), visor, 12, 2, Vector3.UP)
	var lip: Array = []
	for i in 13:
		lip.append(visor.call(i / 12.0, 1.0))
	k.tube(black, lip, 0.016, 6)
	for i in 5:
		var x := -0.8 + i * 0.4
		k.bx(amber_mat, Vector3(x, 3.27, -5.885), Vector3(0.09, 0.035, 0.03), 0.01)
	# Балка с проблесковыми маячками и рабочими фарами на крыше
	for x: float in [-0.95, 0.95]:
		k.bx(black, Vector3(x, 3.5, -5.35), Vector3(0.14, 0.09, 0.16), 0.02)
		_cyl(k, black, Vector3(x, 3.57, -5.35), 0.125, 0.05, 1, 18)
		_cyl(k, beacon_mat, Vector3(x, 3.645, -5.35), 0.095, 0.11, 1, 18, 0.072)
		_cyl(k, black, Vector3(x, 3.71, -5.35), 0.078, 0.025, 1, 16)
	k.bx(black, Vector3(0, 3.53, -5.35), Vector3(1.66, 0.055, 0.09), 0.018)
	for i in 6:
		k.bx(amber_mat, Vector3(-0.5 + i * 0.2, 3.56, -5.4), Vector3(0.14, 0.05, 0.02), 0.008)
	for x: float in [-0.75, 0.75]:
		k.bx(black, Vector3(x, 3.5, -3.82), Vector3(0.18, 0.11, 0.11), 0.03)
		k.bx(lens_mat, Vector3(x, 3.5, -3.758), Vector3(0.13, 0.075, 0.012), 0.005)
		_cyl(k, beacon_mat, Vector3(x * 1.3, 3.5, -3.86), 0.07, 0.1, 1, 14, 0.055)
	# Антенны и пневмогудки
	k.rod(black, Vector3(0.7, 3.47, -4.1), Vector3(0.74, 4.0, -4.0), 0.007, 4)
	k.rod(black, Vector3(0.45, 3.47, -4.1), Vector3(0.46, 3.72, -4.08), 0.012, 4)
	for x: float in [-0.45, -0.28]:
		_cyl(k, Mats.chrome(), Vector3(x, 3.52, -4.55), 0.025, 0.55, 2, 10)
		_cyl(k, Mats.chrome(), Vector3(x, 3.52, -4.86), 0.065, 0.09, 2, 12, 0.028)
	# Верхние фары для работы с отвалом - на кронштейнах перед стеклом
	for side: float in [-1.0, 1.0]:
		k.tube(black, [Vector3(side * 1.2, 1.9, -6.02), Vector3(side * 1.27, 1.95, -6.2), Vector3(side * 1.27, 2.14, -6.2)], 0.022, 6)
		k.bx(housing, Vector3(side * 1.22, 2.22, -6.2), Vector3(0.3, 0.17, 0.15), 0.045)
		for dx: float in [-0.068, 0.068]:
			_cyl(k, Mats.chrome(), Vector3(side * 1.22 + dx, 2.22, -6.275), 0.059, 0.015, 2, 14)
			_cyl(k, lens_mat, Vector3(side * 1.22 + dx, 2.22, -6.286), 0.043, 0.012, 2, 14)
		k.bx(amber_mat, Vector3(side * 1.385, 2.22, -6.2), Vector3(0.035, 0.11, 0.11), 0.012)
	# Зеркала: основное, широкоугольное и бордюрное
	for side: float in [-1.0, 1.0]:
		k.tube(black, [Vector3(side * 1.21, 3.02, -5.88), Vector3(side * 1.5, 3.04, -6.16), Vector3(side * 1.56, 2.88, -6.16),
			Vector3(side * 1.56, 2.0, -6.16), Vector3(side * 1.5, 1.92, -6.14), Vector3(side * 1.23, 1.98, -5.94)], 0.024, 7)
		k.bx(housing, Vector3(side * 1.57, 2.55, -6.16), Vector3(0.24, 0.52, 0.14), 0.06)
		k.bx(paint, Vector3(side * 1.57, 2.55, -6.215), Vector3(0.2, 0.46, 0.035), 0.016)
		k.bx(housing, Vector3(side * 1.57, 2.1, -6.16), Vector3(0.22, 0.25, 0.13), 0.055)
		mirrors.append({"side": side, "pos": Vector3(side * 1.57, 2.55, -6.083), "size": Vector2(0.18, 0.45)})
	k.tube(black, [Vector3(1.05, 3.08, -5.9), Vector3(1.12, 3.16, -6.2), Vector3(1.12, 3.08, -6.24)], 0.016, 6)
	k.bx(housing, Vector3(1.12, 3.02, -6.25), Vector3(0.19, 0.13, 0.09), 0.04)
	k.instance(rear)
	# Зеркальные поверхности (в кабине получают живое отражение)
	for m: Dictionary in mirrors:
		var quad := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = m["size"]
		quad.mesh = q
		quad.position = (m["pos"] as Vector3) + Vector3(0, 0, 0.02)
		quad.rotation.y = -float(m["side"]) * 0.3
		quad.material_override = Mats.std("mirror_off", Color(0.35, 0.42, 0.52), 0.04, 0.95)
		rear.add_child(quad)
		m["quad"] = quad
		m["node"] = quad
	for x: float in [-0.95, 0.95]:
		var rotor := Node3D.new()
		rotor.position = Vector3(x, 3.645, -5.35)
		rear.add_child(rotor)
		var rk := _kit()
		rk.bx(amber_mat, Vector3(0, 0, 0.098), Vector3(0.055, 0.075, 0.012))
		rk.bx(amber_mat, Vector3(0, 0, -0.098), Vector3(0.055, 0.075, 0.012))
		rk.instance(rotor)
		beacon_rotors.append(rotor)
	beacon_rotor = beacon_rotors[0]


func _build_glass() -> void:
	var k := _kit()
	var glass := Mats.glass("truck_glass", Color(0.05, 0.11, 0.16, 0.36))
	glass.roughness = 0.03
	glass.metallic = 0.75
	var screen := func(u: float, v: float) -> Vector3:
		var x := lerpf(-1.14, 1.14, u) * lerpf(1.0, 0.965, v)
		var y := lerpf(2.14, 3.09, v)
		return Vector3(x, y, lerpf(-6.005, -5.84, v) - 0.075 * (1.0 - pow(u * 2.0 - 1.0, 4.0)))
	k.surface(glass, screen, 16, 6, Vector3.FORWARD)
	for side: float in [-1.0, 1.0]:
		var x := side * 1.215
		k.flat(glass, [Vector3(x, 2.18, -5.9), Vector3(x, 2.18, -4.47), Vector3(x, 2.98, -4.47), Vector3(x, 2.99, -5.72), Vector3(x, 2.6, -5.86)], Vector3(side, 0, 0))
		k.flat(glass, [Vector3(x, 2.45, -4.24), Vector3(x, 2.45, -3.9), Vector3(x, 2.95, -3.9), Vector3(x, 2.95, -4.24)], Vector3(side, 0, 0))
	k.flat(glass, [Vector3(-0.69, 2.49, -3.72), Vector3(0.69, 2.49, -3.72), Vector3(0.69, 2.95, -3.72), Vector3(-0.69, 2.95, -3.72)], Vector3.BACK)
	var panes := k.instance(rear)
	panes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cab_glass.append(panes)
	# Уплотнитель лобового стекла
	var s := _kit()
	var path: Array = []
	for i in 13:
		path.append(screen.call(i / 12.0, 0.0))
	for i in range(1, 7):
		path.append(screen.call(1.0, i / 6.0))
	for i in range(11, -1, -1):
		path.append(screen.call(i / 12.0, 1.0))
	for i in range(5, 0, -1):
		path.append(screen.call(0.0, i / 6.0))
	s.loop(Mats.rubber(), path, 0.033, 7)
	s.instance(rear)
	# Стекло для вида из кабины: наледь по краям и капли вне дуг дворников
	var inner := _kit()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/windscreen.gdshader")
	_uv_surface(inner, mat, screen)
	glass_cab = inner.instance(rear)
	glass_cab.mesh = _uv_mesh(screen, mat)
	glass_cab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glass_cab.visible = false
	# Дворники: два рычага со щётками
	for x: float in [-0.72, 0.22]:
		var pivot := Node3D.new()
		pivot.position = Vector3(x, 2.14, -6.1)
		rear.add_child(pivot)
		var w := _kit()
		w.rod(Mats.black(), Vector3(0, 0, 0), Vector3(0.05, 0.46, 0.055), 0.011, 5)
		w.rod(Mats.black(), Vector3(0.06, 0.16, 0.022), Vector3(0.06, 0.74, 0.115), 0.015, 5)
		w.rod(Mats.rubber(), Vector3(0.075, 0.16, 0.033), Vector3(0.075, 0.74, 0.126), 0.007, 4)
		_cyl(w, Mats.black(), Vector3.ZERO, 0.035, 0.06, 2, 10)
		w.instance(pivot)
		pivot.rotation.z = -1.32
		wipers.append(pivot)


func _uv_surface(_k: Kit2, _mat: Material, _fn: Callable) -> void:
	pass


func _uv_mesh(fn: Callable, mat: Material) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	for j in 6:
		for i in 16:
			for q: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var uv := Vector2(float(i + q.x) / 16.0, float(j + q.y) / 6.0)
				verts.append(fn.call(uv.x, uv.y) + Vector3(0, 0, 0.012))
				uvs.append(uv)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	return mesh


# ------------------------------------------------------------ Интерьер

func _seat(k: Kit2, x: float, driver: bool) -> void:
	var cloth := soft()
	var shell := trim()
	var z := -4.78
	_cyl(k, Mats.black(), Vector3(x, 1.62, z), 0.19, 0.3, 1, 12)
	for i in 4:
		_cyl(k, shell, Vector3(x, 1.57 + i * 0.065, z), 0.21 - (i % 2) * 0.03, 0.03, 1, 12)
	k.bx(shell, Vector3(x, 1.82, z), Vector3(0.56, 0.09, 0.54), 0.03)
	k.bx(cloth, Vector3(x, 1.91, z - 0.01), Vector3(0.38, 0.13, 0.5), 0.055)
	for s: float in [-1.0, 1.0]:
		k.bx(cloth, Vector3(x + s * 0.225, 1.93, z), Vector3(0.11, 0.17, 0.5), 0.05)
		k.bx(cloth, Vector3(x + s * 0.21, 2.3, z + 0.34), Vector3(0.11, 0.62, 0.17), 0.05, Vector3(-0.15, 0, 0))
	k.bx(cloth, Vector3(x, 2.3, z + 0.37), Vector3(0.36, 0.64, 0.12), 0.05, Vector3(-0.15, 0, 0))
	k.bx(cloth, Vector3(x, 2.74, z + 0.45), Vector3(0.27, 0.21, 0.11), 0.055)
	for s: float in [-1.0, 1.0]:
		k.rod(Mats.chrome(), Vector3(x + s * 0.07, 2.58, z + 0.43), Vector3(x + s * 0.07, 2.68, z + 0.45), 0.01, 5)
		if driver:
			k.bx(shell, Vector3(x + s * 0.32, 2.17, z + 0.15), Vector3(0.075, 0.06, 0.36), 0.025)
	# Ремень
	k.rod(Mats.std("belt", Color(0.02, 0.02, 0.022), 0.6), Vector3(x - 0.28, 2.8, z + 0.42), Vector3(x + 0.14, 2.0, z + 0.2), 0.012, 4)


func _build_interior() -> void:
	var k := _kit()
	var dash := trim()
	var black := Mats.black()
	var dark := _lit(Mats.std("dash_top", Color(0.07, 0.074, 0.085), 0.85), Color(0.009, 0.011, 0.016))
	# Пол, коврики, тоннель двигателя
	k.bx(dark, Vector3(0, 1.5, -4.85), Vector3(2.3, 0.04, 2.15), 0.01)
	k.bx(dash, Vector3(0, 1.62, -5.25), Vector3(0.62, 0.24, 1.3), 0.08)
	for x: float in [-0.66, 0.66]:
		for i in 9:
			k.bx(black, Vector3(x, 1.527, -5.6 + i * 0.09), Vector3(0.55, 0.012, 0.035))
	# Панель приборов: изогнутый верх, передняя стенка
	var top := func(u: float, v: float) -> Vector3:
		var x := lerpf(-1.14, 1.14, u)
		var back := -5.62 + 0.1 * pow(absf(x) / 1.14, 3.0)
		if absf(x + 0.55) < 0.34:
			back += 0.05 * cos((x + 0.55) / 0.34 * PI * 0.5)
		return Vector3(x, lerpf(2.09, 2.02, v) + 0.025 * sin(v * PI), lerpf(-6.0, back, v))
	k.surface(dark, top, 30, 5, Vector3.UP)
	var fascia := func(u: float, v: float) -> Vector3:
		var p: Vector3 = top.call(u, 1.0)
		return Vector3(p.x, p.y - v * 0.33, p.z + 0.04 * sin(v * PI) - 0.05 * v)
	k.surface(dash, fascia, 30, 4, Vector3.BACK)
	var edge: Array = []
	for i in 31:
		edge.append(top.call(i / 30.0, 1.0))
	k.tube(dash, edge, 0.028, 8)
	k.bx(dash, Vector3(0, 1.62, -5.78), Vector3(2.28, 0.26, 0.1), 0.03)
	# Дефлекторы обогрева
	for x: float in [-1.0, -0.08, 0.95]:
		k.bx(black, Vector3(x, 1.93, -5.585), Vector3(0.2, 0.085, 0.03), 0.015)
		for i in 4:
			k.bx(Mats.chrome(), Vector3(x, 1.9 + i * 0.022, -5.567), Vector3(0.17, 0.005, 0.008))
	# Щиток приборов под козырьком: две круглые шкалы
	var hood: Array = []
	for i in 13:
		var a := PI * i / 12.0
		hood.append(Vector3(-0.55 - cos(a) * 0.27, 2.04 + sin(a) * 0.13, -5.57))
	k.tube(dash, hood, 0.028, 8)
	k.bx(black, Vector3(-0.55, 2.055, -5.6), Vector3(0.52, 0.19, 0.03), 0.012)
	for g: float in [-0.68, -0.42]:
		var ring: Array = []
		for i in 21:
			ring.append(Vector3(g + cos(TAU * i / 20.0) * 0.092, 2.065 + sin(TAU * i / 20.0) * 0.092, -5.577))
		k.tube(alu(), ring, 0.006, 4)
		for i in 11:
			var a := deg_to_rad(225.0 - i * 27.0)
			k.bx(led_dash, Vector3(g + cos(a) * 0.072, 2.065 + sin(a) * 0.072, -5.579), Vector3(0.016, 0.004, 0.003), 0.0, Vector3(0, 0, a))
	k.bx(led_dash, Vector3(-0.55, 1.99, -5.578), Vector3(0.05, 0.012, 0.004))
	for i in 5:
		k.bx(amber_mat if i % 2 == 0 else led_dash, Vector3(-0.60 + i * 0.025, 2.13, -5.58), Vector3(0.012, 0.012, 0.003))
	# Центральный дисплей отвала
	k.bx(black, Vector3(-0.03, 2.11, -5.55), Vector3(0.34, 0.2, 0.05), 0.018, Vector3(-0.2, -0.22, 0))
	k.rod(black, Vector3(-0.03, 1.98, -5.57), Vector3(-0.03, 2.06, -5.57), 0.025)
	# Кнопки на панели
	for i in 8:
		k.bx(black, Vector3(0.2 + i * 0.065, 1.83, -5.575), Vector3(0.048, 0.05, 0.025), 0.008)
		k.bx(amber_mat if i < 3 else led_dash, Vector3(0.2 + i * 0.065, 1.847, -5.56), Vector3(0.018, 0.005, 0.004))
	for x: float in [0.28, 0.42]:
		_cyl(k, alu(), Vector3(x, 1.74, -5.57), 0.028, 0.035, 2, 12)
	k.bx(black, Vector3(0.82, 1.82, -5.57), Vector3(0.34, 0.16, 0.02), 0.012)
	# Рулевая колонка, подрулевые рычаги, педали
	k.rod(black, Vector3(-0.55, 1.6, -5.66), Vector3(-0.55, 2.07, -5.36), 0.05, 10)
	k.rod(black, Vector3(-0.55, 1.93, -5.43), Vector3(-0.82, 1.97, -5.38), 0.014, 6)
	k.rod(black, Vector3(-0.55, 1.93, -5.43), Vector3(-0.3, 1.95, -5.38), 0.014, 6)
	for s: Array in [[-0.72, 0.11], [-0.55, 0.08], [-0.4, 0.07]]:
		k.bx(Mats.rubber(), Vector3(s[0], 1.63, -5.62), Vector3(s[1], 0.16, 0.035), 0.012, Vector3(-0.55, 0, 0))
		k.rod(black, Vector3(s[0], 1.63, -5.64), Vector3(s[0], 1.52, -5.7), 0.014)
	_seat(k, -0.55, true)
	_seat(k, 0.66, false)
	# Консоль управления отвалом между сиденьями
	k.bx(dash, Vector3(-0.12, 1.9, -4.9), Vector3(0.22, 0.3, 0.55), 0.05)
	k.bx(black, Vector3(-0.12, 2.06, -4.93), Vector3(0.19, 0.035, 0.45), 0.012)
	for i in 6:
		k.bx(amber_mat if i < 2 else led_dash, Vector3(-0.17 + (i % 2) * 0.09, 2.083, -4.8 + (i / 2) * 0.05), Vector3(0.03, 0.008, 0.022), 0.003)
	_cyl(k, Mats.std("estop", Color(0.75, 0.04, 0.02), 0.35), Vector3(-0.12, 2.095, -4.73), 0.028, 0.035)
	# Термокружка, рация, блокнот на тоннеле
	_cyl(k, alu(), Vector3(0.14, 1.84, -5.3), 0.045, 0.18, 1, 14)
	_cyl(k, black, Vector3(0.14, 1.945, -5.3), 0.048, 0.03, 1, 14)
	k.bx(Mats.std("paper", Color(0.6, 0.6, 0.55), 0.9), Vector3(0.06, 1.752, -4.95), Vector3(0.22, 0.015, 0.3), 0.004, Vector3(0, 0.3, 0))
	# Обшивка дверей, стоек и потолка
	for side: float in [-1.0, 1.0]:
		k.bx(dash, Vector3(side * 1.165, 1.82, -4.95), Vector3(0.05, 0.64, 1.9), 0.02)
		k.bx(dark, Vector3(side * 1.12, 2.02, -4.85), Vector3(0.09, 0.07, 0.85), 0.025)
		k.bx(dark, Vector3(side * 1.165, 2.16, -5.15), Vector3(0.075, 0.05, 1.45), 0.018)
		_cyl(k, black, Vector3(side * 1.135, 1.75, -5.45), 0.12, 0.02, 0, 18)
		k.tube(black, [Vector3(side * 1.12, 1.93, -4.75), Vector3(side * 1.07, 1.93, -4.82), Vector3(side * 1.07, 1.93, -5.02), Vector3(side * 1.12, 1.93, -5.09)], 0.014, 6)
		k.tube(dash, [Vector3(side * 1.135, 2.1, -5.93), Vector3(side * 1.11, 2.6, -5.86), Vector3(side * 1.085, 3.1, -5.77)], 0.075, 10)
		k.tube(black, [Vector3(side * 1.07, 2.5, -5.82), Vector3(side * 1.0, 2.55, -5.78), Vector3(side * 0.99, 2.8, -5.74), Vector3(side * 1.05, 2.86, -5.76)], 0.016, 6)
		k.bx(dash, Vector3(side * 1.16, 2.58, -4.36), Vector3(0.05, 0.95, 0.15), 0.02)
		k.bx(dash, Vector3(side * 1.14, 3.06, -4.8), Vector3(0.09, 0.11, 2.1), 0.03)
	k.bx(dash, Vector3(0, 3.14, -4.75), Vector3(2.28, 0.04, 2.0), 0.01)
	# Потолочная консоль: рация и тахограф, солнцешторка
	k.bx(dark, Vector3(0, 3.07, -5.63), Vector3(2.2, 0.13, 0.26), 0.04)
	for i in 4:
		k.bx(black, Vector3(-0.66 + i * 0.44, 3.035, -5.5), Vector3(0.3, 0.06, 0.02), 0.008)
		k.bx(led_dash, Vector3(-0.72 + i * 0.44, 3.04, -5.488), Vector3(0.025, 0.006, 0.004))
	k.tube(black, [Vector3(0.42, 3.02, -5.5), Vector3(0.4, 2.86, -5.47), Vector3(0.44, 2.74, -5.5)], 0.006, 4)
	k.bx(black, Vector3(0.44, 2.71, -5.5), Vector3(0.055, 0.09, 0.035), 0.012)
	# Спальная полка и задняя стенка
	k.bx(soft(), Vector3(0, 1.98, -3.92), Vector3(2.25, 0.17, 0.32), 0.05)
	k.bx(dash, Vector3(0, 1.72, -3.9), Vector3(2.28, 0.4, 0.3), 0.03)
	for x: float in [-0.95, 0.95]:
		k.bx(dash, Vector3(x, 2.7, -3.78), Vector3(0.48, 0.55, 0.04), 0.015)
	k.instance(interior)

	# Подсветка салона: мягкий отсвет приборов
	var glow := OmniLight3D.new()
	glow.position = Vector3(-0.25, 2.75, -4.85)
	glow.light_color = Color(0.62, 0.74, 0.92)
	glow.light_energy = 0.55
	glow.omni_range = 2.0
	glow.shadow_enabled = false
	interior.add_child(glow)

	steering_wheel = Node3D.new()
	steering_wheel.position = Vector3(-0.55, 2.065, -5.32)
	rear.add_child(steering_wheel)
	var sw := _kit()
	var ring: Array = []
	for i in 29:
		ring.append(Vector3(cos(TAU * i / 28.0), 0, sin(TAU * i / 28.0)) * 0.225)
	sw.tube(_lit(Mats.std("leather", Color(0.07, 0.065, 0.06), 0.4), Color(0.012, 0.012, 0.013)), ring, 0.024, 8)
	for a: float in [PI * 0.5, -PI * 0.5, 0.0]:
		sw.rod(dash, Vector3(0, -0.015, 0), Vector3(sin(a), 0, cos(a)) * 0.22, 0.022, 7)
	sw.cylinder(dash, Transform3D.IDENTITY, 0.075, 0.05, 18, 0.06)
	for x: float in [-0.12, 0.12]:
		sw.bx(led_dash, Vector3(x, 0.012, 0), Vector3(0.025, 0.006, 0.012))
	sw.instance(steering_wheel)

	needle_speed = _needle(Vector3(-0.68, 2.065, -5.572))
	needle_rpm = _needle(Vector3(-0.42, 2.065, -5.572))
	_dial_text("км/ч", Vector3(-0.68, 2.035, -5.574), 0.00048)
	_dial_text("x100", Vector3(-0.42, 2.035, -5.574), 0.00048)
	for i in 5:
		var a := deg_to_rad(225.0 - i * 67.5)
		_dial_text(str(i * 25), Vector3(-0.68 + cos(a) * 0.05, 2.065 + sin(a) * 0.05, -5.574))
		_dial_text(str(i * 6), Vector3(-0.42 + cos(a) * 0.05, 2.065 + sin(a) * 0.05, -5.574))
	screen_text = _label(interior, "", Vector3(-0.0243, 2.117, -5.522), -0.22, 0.00052, Color(0.55, 1.0, 0.85), 56)
	screen_text.rotation.x = -0.2
	screen_text.shaded = false
	dash_text = _label(interior, "", Vector3(-0.55, 2.118, -5.575), 0.0, 0.0007, Color(1.0, 0.8, 0.35), 56)
	dash_text.shaded = false
	joystick = Node3D.new()
	joystick.position = Vector3(-0.12, 2.07, -5.05)
	interior.add_child(joystick)
	var j := _kit()
	j.rod(Mats.chrome(), Vector3.ZERO, Vector3(0, 0.13, 0.015), 0.016, 8)
	_cyl(j, Mats.rubber(), Vector3(0, 0.02, 0), 0.05, 0.04, 1, 14, 0.03)
	j.bx(black, Vector3(0, 0.17, 0.02), Vector3(0.065, 0.09, 0.07), 0.028)
	j.bx(amber_mat, Vector3(0, 0.218, 0.02), Vector3(0.022, 0.008, 0.022), 0.004)
	j.instance(joystick)


func _needle(pos: Vector3) -> Node3D:
	var node := Node3D.new()
	node.position = pos
	interior.add_child(node)
	var k := _kit()
	k.bx(Mats.glow("needle", Color(1.0, 0.25, 0.05), 3.0), Vector3(0.036, 0, 0), Vector3(0.088, 0.009, 0.003), 0.001)
	_cyl(k, Mats.black(), Vector3(0, 0, 0.001), 0.012, 0.008, 2, 10)
	k.instance(node)
	node.rotation.z = deg_to_rad(225.0)
	return node


func _dial_text(text: String, pos: Vector3, pixel := 0.0004) -> void:
	var l := _label(interior, text, pos, 0.0, pixel, Color(0.82, 0.95, 1.0), 48)
	l.shaded = false


# ------------------------------------------------------------ Разбрасыватель

func _build_spreader() -> void:
	var k := _kit()
	var body := body_grey()
	var frame := paint_chassis()
	var black := Mats.black()
	var steel := Mats.steel()
	# Подрамник
	for x: float in [-0.56, 0.56]:
		k.bx(frame, Vector3(x, 1.2, -0.75), Vector3(0.12, 0.14, 5.0), 0.02)
	# V-образный бункер
	for side: float in [-1.0, 1.0]:
		var wall := func(u: float, v: float) -> Vector3:
			var z := lerpf(-3.25, 1.75, u)
			var y := lerpf(1.3, 2.5, v)
			var x := lerpf(0.55, 1.2, smoothstep(0.0, 0.65, v))
			return Vector3(side * x, y, z)
		k.surface(body, wall, 2, 7, Vector3(side, -0.3, 0))
		var inner := func(u: float, v: float) -> Vector3:
			return wall.call(u, v) - Vector3(side * 0.04, 0, 0)
		k.surface(body, inner, 2, 7, Vector3(-side, 0.3, 0))
		# Рёбра жёсткости
		for i in 6:
			var z := -3.2 + i * 0.99
			k.tube(body, [wall.call((z + 3.25) / 5.0, 0.0), wall.call((z + 3.25) / 5.0, 0.3), wall.call((z + 3.25) / 5.0, 0.65), wall.call((z + 3.25) / 5.0, 1.0)], 0.038, 6)
		k.rod(body, Vector3(side * 1.22, 2.52, -3.27), Vector3(side * 1.22, 2.52, 1.77), 0.045, 8)
		# Отражающие полосы
		for i in 16:
			k.bx(Mats.glow("tape_w", Color(0.95, 0.9, 0.8), 0.22) if i % 2 == 0 else Mats.glow("tape_r", Color(0.9, 0.08, 0.02), 0.25),
				Vector3(side * 1.222, 2.34, -3.05 + i * 0.3), Vector3(0.012, 0.07, 0.28))
	for z: float in [-3.25, 1.75]:
		var out := Vector3(0, 0, signf(z))
		k.flat(body, [Vector3(-0.55, 1.3, z), Vector3(0.55, 1.3, z), Vector3(1.0, 1.75, z), Vector3(1.2, 2.1, z), Vector3(1.2, 2.5, z),
			Vector3(-1.2, 2.5, z), Vector3(-1.2, 2.1, z), Vector3(-1.0, 1.75, z)], out)
		for x: float in [-0.5, 0.5]:
			k.bx(body, Vector3(x, 1.9, z + 0.02 * signf(z)), Vector3(0.09, 1.15, 0.05), 0.015)
	# Брезентовый тент со складками
	var tarp := func(u: float, v: float) -> Vector3:
		var x := lerpf(-1.22, 1.22, u)
		var z := lerpf(-3.25, 1.75, v)
		var y := 2.53 + 0.2 * (1.0 - pow(x / 1.22, 2.0)) + 0.022 * sin(v * 31.0) * (1.0 - absf(x) / 1.22) - 0.03 * pow(sin(v * PI * 5.0), 2.0)
		return Vector3(x, y, z)
	k.surface(_dirty("tarp", Color(0.035, 0.07, 0.11), 0.72, 0.0, 0.9, 0.7), tarp, 14, 40, Vector3.UP)
	for i in 6:
		var v := i / 5.0
		var strap: Array = []
		for j in 9:
			strap.append(tarp.call(j / 8.0, v) + Vector3(0, 0.018, 0))
		k.tube(black, strap, 0.012, 4)
	# Лестница сзади слева
	for x: float in [-1.12, -0.74]:
		k.rod(alu(), Vector3(x, 1.0, 1.98), Vector3(x, 2.62, 1.84), 0.022, 7)
	for i in 6:
		k.bx(alu(), Vector3(-0.93, 1.12 + i * 0.27, 1.97 - i * 0.022), Vector3(0.38, 0.028, 0.06), 0.008)
	# Транспортёр и разбрасывающий диск
	k.bx(frame, Vector3(0.05, 1.22, 1.75), Vector3(0.6, 0.3, 0.55), 0.05)
	k.rod(steel, Vector3(0.05, 1.15, 1.95), Vector3(0.05, 0.62, 2.28), 0.11, 12)
	_cyl(k, steel, Vector3(0.05, 0.46, 2.34), 0.27, 0.025, 1, 20)
	for i in 4:
		k.bx(steel, Vector3(0.05, 0.485, 2.34), Vector3(0.5, 0.035, 0.016), 0.0, Vector3(0, PI * i / 4.0, 0))
	k.bx(Mats.rubber(), Vector3(0.05, 0.6, 2.1), Vector3(0.62, 0.35, 0.02), 0.008)
	_cyl(k, frame, Vector3(0.05, 0.37, 2.34), 0.06, 0.14, 1, 10)
	# Задний щит со стрелами и мигалками
	k.bx(black, Vector3(0, 2.0, 1.86), Vector3(1.55, 0.62, 0.07), 0.02)
	for side: float in [-1.0, 1.0]:
		for i in 3:
			var x := side * (0.12 + i * 0.22)
			for s: float in [-1.0, 1.0]:
				k.bx(Mats.glow("chevron", Color(1.0, 0.72, 0.02), 0.45), Vector3(x, 2.0 + s * 0.13, 1.905), Vector3(0.09, 0.3, 0.012), 0.0, Vector3(0, 0, side * s * 0.62))
		_cyl(k, black, Vector3(side * 0.95, 2.42, 1.88), 0.11, 0.05, 2, 16)
		_cyl(k, beacon_mat, Vector3(side * 0.95, 2.42, 1.92), 0.085, 0.04, 2, 16)
		k.bx(frame, Vector3(side * 0.85, 2.3, 1.82), Vector3(0.09, 0.3, 0.09), 0.012)
	k.instance(rear)
	_label(rear, "BRØYTING · HOLD AVSTAND", Vector3(0, 1.61, 1.81), 0.0, 0.0017, Color(1.0, 0.82, 0.25), 64)
	for side: float in [-1.0, 1.0]:
		_label(rear, "VARDE  VEIDRIFT", Vector3(side * 1.245, 2.02, -0.75), side * PI * 0.5, 0.0038, Color(0.86, 0.9, 0.95), 80)


# ------------------------------------------------------------ Колёса

func _build_wheels() -> void:
	var front_tire := _truck_tire(0.37, false, false)
	var dual := _truck_tire(0.3, true, true)
	var positions := [Vector3(-1.04, R, AXLE_F), Vector3(1.04, R, AXLE_F),
		Vector3(-0.93, R, AXLE_R[0]), Vector3(0.93, R, AXLE_R[0]), Vector3(-0.93, R, AXLE_R[1]), Vector3(0.93, R, AXLE_R[1])]
	for i in 6:
		var p: Vector3 = positions[i]
		var hub := Node3D.new()
		hub.position = p
		front.add_child(hub)
		var spin := Node3D.new()
		hub.add_child(spin)
		var mesh := MeshInstance3D.new()
		mesh.mesh = front_tire if i < 2 else dual
		if p.x < 0.0:
			mesh.rotation.y = PI
		spin.add_child(mesh)
		wheel_hubs.append(hub)
		wheel_spin.append(spin)
		if i < 2:
			steer_hubs.append(hub)


## Ось колеса - локальная X, наружная сторона +X.
func _truck_tire(width: float, dual: bool, drive: bool) -> ArrayMesh:
	var k := _kit()
	var rubber := Mats.rubber()
	var side_rubber := Mats.std("sidewall", Color(0.042, 0.044, 0.048), 0.86)
	var rim := _dirty("truck_rim", Color(0.5, 0.52, 0.56), 0.34, 0.85, 2.2, 0.6)
	var centers: Array = [-0.17, 0.17] if dual else [0.0]
	var h := width * 0.5
	for n in centers.size():
		var c: float = centers[n]
		var outer: bool = c == centers[centers.size() - 1]
		var axis := Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(c, 0, 0))
		k.revolve(side_rubber, axis, [Vector2(0.3, -h + 0.04), Vector2(0.36, -h - 0.005), Vector2(0.45, -h - 0.01),
			Vector2(0.505, -h + 0.02)], 40)
		k.revolve(side_rubber, axis, [Vector2(0.505, h - 0.02), Vector2(0.45, h + 0.01), Vector2(0.36, h + 0.005), Vector2(0.3, h - 0.04)], 40)
		k.revolve(rubber, axis, [Vector2(0.505, -h + 0.02), Vector2(0.522, -h + 0.035), Vector2(0.522, h - 0.035), Vector2(0.505, h - 0.02)], 40)
		# Зимний протектор: три ряда шашек с ламелями
		var blocks := 36
		for i in blocks:
			var a := TAU * i / blocks
			for row in 3:
				var off := a + (TAU / blocks * 0.5 if row == 1 else 0.0)
				var basis := Basis(Vector3.RIGHT, off)
				var x := c + (row - 1) * (width * 0.31)
				var tilt := Basis(Vector3.UP, (0.32 if drive else 0.12) * (row - 1) + (0.28 if row == 1 else 0.0))
				for half: float in [-1.0, 1.0]:  # шашка разрезана ламелью
					k.box(rubber, Transform3D(basis * tilt, basis * Vector3(x, 0.528, 0) + basis * tilt * Vector3(0, 0, half * 0.018)),
						Vector3(width * 0.27, 0.03, 0.03), 0.006)
		if not outer:
			continue
		# Надписи и рельеф на боковине
		for r: float in [0.385, 0.475]:
			var ring: Array = []
			for i in 41:
				ring.append(Vector3(c + h + 0.008, cos(TAU * i / 40.0) * r, sin(TAU * i / 40.0) * r))
			k.tube(side_rubber, ring, 0.006, 4)
		for i in 28:
			if i % 14 > 8:
				continue
			var basis := Basis(Vector3.RIGHT, TAU * i / 28.0)
			k.box(side_rubber, Transform3D(basis, basis * Vector3(c + h + 0.012, 0.43, 0)), Vector3(0.008, 0.045 if i % 3 else 0.03, 0.035), 0.003)
		# Диск: закраина, тарелка с окнами, ступица, гайки
		var face := h - 0.04 if not dual else h - 0.13
		k.revolve(rim, axis, [Vector2(0.305, h - 0.05), Vector2(0.318, h - 0.005), Vector2(0.292, h - 0.01), Vector2(0.272, h - 0.07),
			Vector2(0.262, face - 0.05), Vector2(0.21, face - 0.02), Vector2(0.15, face + 0.015), Vector2(0.0, face + 0.02)], 36)
		for i in 10:
			var a := TAU * (i + 0.5) / 10.0
			var p := Vector3(c + face - 0.022, cos(a) * 0.213, sin(a) * 0.213)
			k.cylinder(Mats.black(), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), p), 0.038, 0.02, 10)
		var hub_len := 0.11 if not drive else 0.2
		var hub_pos := Vector3(c + face + hub_len * 0.5, 0, 0)
		k.cylinder(plastic() if drive else rim, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), hub_pos), 0.108, hub_len, 18, 0.085)
		k.cylinder(rim, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), hub_pos + Vector3(hub_len * 0.55, 0, 0)), 0.055, 0.035, 14, 0.035)
		for i in 10:
			var a := TAU * i / 10.0
			var p := Vector3(c + face + 0.035, cos(a) * 0.135, sin(a) * 0.135)
			k.cylinder(Mats.chrome(), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), p), 0.019, 0.055, 6)
			k.box(Mats.std("nut_flag", Color(0.95, 0.75, 0.02), 0.5), Transform3D(Basis(Vector3.RIGHT, a), p + Vector3(0.032, 0, 0) + Vector3(0, -sin(a), cos(a)) * 0.012), Vector3(0.006, 0.012, 0.03))
	# Барабан с внутренней стороны
	k.cylinder(plastic(), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(-(0.2 if dual else 0.05), 0, 0)), 0.29, 0.2, 24)
	return k.commit()


# ------------------------------------------------------------ Отвал

## Профиль отвала: нож внизу впереди, полотно вогнуто, верхняя кромка загнута вперёд.
func _mold(x: float, v: float) -> Vector3:
	var u := x / HW
	var height := 1.0 + 0.26 * u * u
	var y := v * height
	var z := 0.46 * sin(PI * minf(v, 1.0) * 0.72) - 0.3 * pow(v, 4.0)
	return Vector3(x, 0.07 + y, 0.02 + z)


func _build_blade() -> void:
	blade_lift = Node3D.new()
	blade_lift.position = Vector3(0, 0.55, blade_z)
	front.add_child(blade_lift)
	blade_yaw = Node3D.new()
	blade_lift.add_child(blade_yaw)
	var k := _kit()
	var paint := paint_plow()
	var steel := steel_worn()
	var dark := paint_chassis()
	var black := Mats.black()
	# Рабочая поверхность: внизу сталь, отполированная снегом, выше краска
	var lower := func(u: float, v: float) -> Vector3:
		return _mold(lerpf(-HW, HW, u), v * 0.26)
	var upper := func(u: float, v: float) -> Vector3:
		return _mold(lerpf(-HW, HW, u), lerpf(0.26, 1.0, v))
	k.surface(steel, lower, 30, 4, Vector3(0, 0.5, -1))
	k.surface(paint, upper, 30, 14, Vector3(0, 0, -1))
	# Задняя сторона полотна
	var back := func(u: float, v: float) -> Vector3:
		return _mold(lerpf(-HW, HW, u), v) + Vector3(0, 0, 0.022)
	k.surface(paint, back, 30, 14, Vector3(0, 0, 1))
	# Продольные сварные швы и полосы износа на лице
	for v: float in [0.265, 0.55]:
		var seam: Array = []
		for i in 25:
			seam.append(_mold(lerpf(-HW, HW, i / 24.0), v) + Vector3(0, 0, -0.006))
		k.tube(steel, seam, 0.006, 4)
	# Верхний кант, торцы
	var rail: Array = []
	for i in 25:
		rail.append(_mold(lerpf(-HW, HW, i / 24.0), 1.0) + Vector3(0, 0, 0.012))
	k.tube(dark, rail, 0.034, 8)
	for side: float in [-1.0, 1.0]:
		var rim: Array = []
		for i in 13:
			rim.append(_mold(side * HW, i / 12.0) + Vector3(0, 0, 0.012))
		k.tube(dark, rim, 0.03, 8)
	# Нижняя балка, ножи секциями на пружинных кронштейнах
	k.rod(dark, Vector3(-HW, 0.11, 0.12), Vector3(HW, 0.11, 0.12), 0.055, 10)
	var seg := 8
	var seg_w := HW * 2.0 / seg
	for i in seg:
		var x := -HW + seg_w * (i + 0.5)
		k.bx(steel, Vector3(x, 0.075, -0.0), Vector3(seg_w - 0.014, 0.15, 0.026), 0.005, Vector3(0.28, 0, 0))
		k.bx(Mats.std("carbide", Color(0.2, 0.2, 0.22), 0.35, 0.85), Vector3(x, 0.016, -0.018), Vector3(seg_w - 0.02, 0.03, 0.032), 0.006)
		for dx: float in [-0.14, 0.0, 0.14]:
			_cyl(k, black, Vector3(x + dx, 0.115, -0.012), 0.016, 0.018, 2, 8)
		# Пружинный блок за ножом
		k.bx(dark, Vector3(x, 0.19, 0.17), Vector3(0.1, 0.13, 0.11), 0.025)
		_cyl(k, Mats.rubber(), Vector3(x, 0.19, 0.11), 0.042, 0.05, 2, 10)
	# Задний силовой пояс и вертикальные рёбра по профилю
	_cyl(k, paint, Vector3(0, 0.55, 0.52), 0.085, HW * 1.85, 0, 14)
	_cyl(k, paint, Vector3(0, 0.89, 0.43), 0.045, HW * 1.85, 0, 10)
	for x: float in [-1.62, -1.08, -0.5, 0.5, 1.08, 1.62]:
		var rib: Array = []
		for i in 9:
			rib.append(_mold(x, i / 8.0 * 0.95) + Vector3(0, 0, 0.055))
		k.tube(paint, rib, 0.035, 6)
		k.bx(paint, Vector3(x, 0.55, 0.49), Vector3(0.05, 0.22, 0.14), 0.015)
	# Проушины гидроцилиндров и центральный шкворень
	for x: float in [-0.95, 0.95]:
		for dx: float in [-0.045, 0.045]:
			k.bx(dark, Vector3(x + dx, 0.45, 0.62), Vector3(0.028, 0.13, 0.17), 0.012)
		_cyl(k, Mats.chrome(), Vector3(x, 0.45, 0.66), 0.028, 0.14, 0, 8)
	k.bx(dark, Vector3(0, 0.45, 0.52), Vector3(0.34, 0.3, 0.18), 0.04)
	_bolts(k, Mats.steel(), [Vector3(-0.12, 0.54, 0.62), Vector3(0.12, 0.54, 0.62), Vector3(-0.12, 0.37, 0.62), Vector3(0.12, 0.37, 0.62)])
	# Резиновый отбойник снега над отвалом: загнут вперёд и вниз
	var flap := func(u: float, v: float) -> Vector3:
		var top: Vector3 = _mold(lerpf(-HW, HW, u), 1.0)
		var sag := 0.014 * sin(u * 58.0) * v
		return top + Vector3(0, 0.13 * sin(v * 2.2) - 0.03 * v + sag, -0.34 * v)
	k.surface(Mats.rubber(), flap, 36, 5, Vector3.UP)
	for i in 19:
		var p := _mold(lerpf(-HW + 0.04, HW - 0.04, i / 18.0), 1.0)
		_cyl(k, Mats.steel(), p + Vector3(0, 0.022, -0.012), 0.014, 0.02, 1, 6)
	# Маркерные вешки с отражателями на обоих концах
	for side: float in [-1.0, 1.0]:
		var x := side * (HW - 0.06)
		var base := _mold(x, 1.0) + Vector3(0, 0, 0.04)
		var tip := Vector3(x, 2.12, base.z)
		k.rod(Mats.glow("pole", Color(1.0, 0.35, 0.02), 0.55), base, tip, 0.017, 7)
		for i in 4:
			_cyl(k, Mats.glow("pole_w", Color(0.95, 0.97, 1.0), 0.6), base.lerp(tip, 0.3 + i * 0.18), 0.022, 0.07, 1, 8)
		_cyl(k, amber_mat, tip + Vector3(0, 0.04, 0), 0.032, 0.075, 1, 10, 0.022)
		k.bx(black, Vector3(x, 0.98, base.z + 0.08), Vector3(0.1, 0.09, 0.06), 0.018)
		k.bx(amber_mat, Vector3(x, 0.98, base.z + 0.118), Vector3(0.07, 0.055, 0.012), 0.004)
		# Опорное колесо/лыжа сзади
		var sx := side * (HW - 0.28)
		k.bx(dark, Vector3(sx, 0.2, 0.55), Vector3(0.09, 0.3, 0.09), 0.02)
		k.rod(dark, Vector3(sx, 0.34, 0.55), Vector3(sx, 0.52, 0.5), 0.035, 8)
		_cyl(k, steel, Vector3(sx, 0.035, 0.55), 0.14, 0.07, 1, 16, 0.11)
	k.instance(blade_yaw)

	edge_marker = Node3D.new()
	edge_marker.name = "CuttingEdge"
	blade_yaw.add_child(edge_marker)

	# Поворотная рама и головка параллелограмма (не поворачиваются вместе с полотном)
	var head := _kit()
	head.bx(dark, Vector3(0, 0.55, 1.12), Vector3(0.95, 0.5, 0.11), 0.03)
	for x: float in [-0.4, 0.4]:
		head.bx(dark, Vector3(x, 0.55, 1.2), Vector3(0.09, 0.62, 0.14), 0.025)
		head.bx(dark, Vector3(x * 0.55, 0.44, 0.92), Vector3(0.12, 0.1, 0.55), 0.025, Vector3(0, x * 0.72, 0))
	_cyl(head, Mats.steel(), Vector3(0, 0.45, 0.68), 0.06, 0.42, 1, 14)
	_cyl(head, dark, Vector3(0, 0.45, 0.68), 0.15, 0.1, 1, 20)
	head.bx(dark, Vector3(0, 0.45, 0.88), Vector3(0.22, 0.2, 0.38), 0.035)
	for x: float in [-0.34, 0.34]:
		_cyl(head, black, Vector3(x, 0.72, 1.08), 0.05, 0.07, 2, 10)
	head.instance(blade_lift)

	# Приёмная плита DIN на раме грузовика: проушины, клинья, отверстия
	var plate := _kit()
	plate.bx(dark, Vector3(0, 0.83, -6.3), Vector3(1.12, 0.6, 0.07), 0.015)
	for x: float in [-0.4, 0.4]:
		plate.bx(dark, Vector3(x, 0.92, -6.11), Vector3(0.11, 0.32, 0.38), 0.025)
		for y: float in [0.62, 1.04]:
			for dx: float in [-0.055, 0.055]:
				plate.bx(dark, Vector3(x + dx, y, -6.38), Vector3(0.028, 0.11, 0.13), 0.012)
			_cyl(plate, Mats.chrome(), Vector3(x, y, -6.4), 0.027, 0.18, 0, 8)
	for i in 4:
		for y: float in [0.72, 0.94]:
			_cyl(plate, black, Vector3(-0.21 + i * 0.14, y, -6.338), 0.026, 0.012, 2, 8)
	_bolts(plate, Mats.steel(), [Vector3(-0.51, 1.07, -6.345), Vector3(0.51, 1.07, -6.345), Vector3(-0.51, 0.59, -6.345), Vector3(0.51, 0.59, -6.345)], 2, 0.028)
	plate.instance(front)


func _build_links() -> void:
	var steel := paint_chassis()
	for x: float in [-0.4, 0.4]:
		for y: float in [0.62, 1.04]:
			var a := _anchor(front, Vector3(x, y, -6.4))
			var b := _anchor(blade_lift, Vector3(x, y - 0.28, 1.2))
			var tube := _unit_cylinder(steel, 0.045)
			_links.append({"type": "arm", "a": a, "b": b, "node": tube})
	# Цилиндр подъёма и цилиндры поворота
	_hydraulic(_anchor(front, Vector3(0, 1.22, -6.33)), _anchor(blade_lift, Vector3(0, 0.55, 1.2)), 0.07, 0.34)
	for side: float in [-1.0, 1.0]:
		_hydraulic(_anchor(blade_lift, Vector3(side * 0.38, 0.45, 1.04)), _anchor(blade_yaw, Vector3(side * 0.95, 0.45, 0.66)), 0.058, 0.5)
	# Шланги гидравлики с провисом
	for x: float in [-0.14, -0.05, 0.05, 0.14]:
		var a := _anchor(front, Vector3(x, 1.12, -6.33))
		var mid := _anchor(blade_lift, Vector3(x * 1.8, 1.02, 1.3))
		var b := _anchor(blade_lift, Vector3(x * 2.4, 0.72, 1.14))
		for pair: Array in [[a, mid], [mid, b]]:
			var hose := _unit_cylinder(Mats.rubber(), 0.019)
			_links.append({"type": "arm", "a": pair[0], "b": pair[1], "node": hose})


func _spot_truck(parent: Node3D, pos: Vector3, target: Vector3, color: Color, energy: float, reach: float, angle: float) -> SpotLight3D:
	var l := _spot(parent, pos, target, color, energy, reach, angle)
	return l


func _build_lights() -> void:
	for side: float in [-1.0, 1.0]:
		headlights.append(_spot(rear, Vector3(side * 1.22, 2.24, -6.34), Vector3(side * 2.2, -0.3, -20.0), Color(1.0, 0.93, 0.82), 6.5, 42.0, 34.0))
	headlights.append(_spot(rear, Vector3(0.2, 3.45, -5.75), Vector3(0.0, 0.0, -10.5), Color(0.86, 0.9, 1.0), 1.6, 16.0, 42.0))
	rear_lights.append(_spot(rear, Vector3(0, 3.5, -3.7), Vector3(0, 0, 6.0), Color(0.85, 0.9, 1.0), 2.6, 16.0, 46.0))
	for i in 2:
		var light := _spot(rear, Vector3(-0.95 + 1.9 * i, 3.78, -5.35), Vector3(-0.95 + 1.9 * i, 0.6, -13.0), Color(1.0, 0.5, 0.05), 2.4, 17.0, 26.0)
		light.shadow_enabled = false
		beacon_lights.append(light)


## Мягкий выставочный свет в гараже, чтобы детали читались с любой стороны.
func set_showroom() -> void:
	for spot: Array in [[Vector3(-6.0, 4.5, -8.0), Color(1.0, 0.9, 0.78), 1.5], [Vector3(-6.0, 3.5, 1.5), Color(0.7, 0.8, 1.0), 0.8],
			[Vector3(6.0, 4.5, -7.0), Color(0.8, 0.86, 1.0), 1.0]]:
		var light := OmniLight3D.new()
		light.position = spot[0]
		light.light_color = spot[1]
		light.light_energy = spot[2]
		light.omni_range = 13.0
		light.shadow_enabled = false
		front.add_child(light)


var mirrors_enabled := true
var _cab_view := false
var _mirror_live: Array = []   # [SubViewport, Camera3D, зеркало]
var _mirror_turn := 0


## Вид из кабины: другое стекло и живые зеркала (два небольших вьюпорта по очереди).
func set_cab_view(on: bool) -> void:
	glass_cab.visible = on
	if on and is_inside_tree() and mirrors_enabled:
		if _mirror_live.is_empty():
			_make_mirrors()
		_mirror_turn += 1
		for i in _mirror_live.size():
			var entry: Array = _mirror_live[i]
			var vp: SubViewport = entry[0]
			var m: Dictionary = entry[2]
			var side: float = m["side"]
			var body := rear.global_transform
			var from: Vector3 = body * ((m["pos"] as Vector3) + Vector3(side * 0.03, 0, 0.03))
			var to: Vector3 = body * ((m["pos"] as Vector3) + Vector3(side * 1.9, -1.0, 8.0))
			(entry[1] as Camera3D).global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
			if _mirror_turn % 4 == i * 2:
				vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if on != _cab_view:
		_cab_view = on
		for entry: Array in _mirror_live:
			var quad: MeshInstance3D = entry[2]["node"]
			quad.material_override = entry[3] if on else Mats.std("mirror_off", Color.WHITE)


func _make_mirrors() -> void:
	for m: Dictionary in mirrors:
		var vp := SubViewport.new()
		vp.size = Vector2i(128, 320)
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		add_child(vp)
		var cam := Camera3D.new()
		cam.fov = 48.0
		cam.near = 0.3
		cam.far = 160.0
		vp.add_child(cam)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_texture = vp.get_texture()
		mat.albedo_color = Color(0.85, 0.9, 0.95)
		mat.uv1_scale = Vector3(-1, 1, 1)
		mat.uv1_offset = Vector3(1, 0, 0)
		_mirror_live.append([vp, cam, m, mat])
		(m["node"] as MeshInstance3D).material_override = mat
	_cab_view = true


func set_beacon(on: bool) -> void:
	super.set_beacon(on)
	beacon_mat.emission_energy_multiplier = 3.5 if on else 0.15
	amber_mat.emission_energy_multiplier = 1.8 if on else 0.5


# ------------------------------------------------------------ Налипший снег

func _build_caked() -> void:
	var snow := snowcake()
	# Постоянные наносы на крыше, кузове и выступах
	var k := _kit()
	k.drift(snow, Vector3(-0.85, 3.47, -4.05), Vector3(0.85, 3.47, -4.05), 0.045, 0.42, 3)
	k.drift(snow, Vector3(-0.8, 3.47, -4.7), Vector3(-0.2, 3.47, -4.75), 0.028, 0.5, 4)
	k.drift(snow, Vector3(-1.0, 2.15, -6.075), Vector3(-0.5, 2.15, -6.095), 0.03, 0.09, 8)
	k.drift(snow, Vector3(0.45, 2.15, -6.095), Vector3(1.05, 2.15, -6.07), 0.035, 0.09, 9)
	for z: float in [-2.6, -0.9, 0.7]:
		k.drift(snow, Vector3(-0.75, 2.71, z), Vector3(0.55, 2.72, z + 0.25), 0.04, 0.5, int(z * 10.0) + 40)
	k.drift(snow, Vector3(-1.2, 1.09, -6.1), Vector3(-0.72, 1.09, -6.13), 0.04, 0.14, 12)
	k.drift(snow, Vector3(0.72, 1.09, -6.13), Vector3(1.2, 1.09, -6.1), 0.045, 0.14, 13)
	for side: float in [-1.0, 1.0]:
		for z: float in AXLE_R:
			k.drift(snow, Vector3(side * 0.98, R + 0.69, z - 0.22), Vector3(side * 0.98, R + 0.69, z + 0.22), 0.035, 0.2, int(z * 13.0 + side * 5.0) + 70)
		k.drift(snow, Vector3(side * 0.92, 0.34, 1.53), Vector3(side * 0.92 + 0.02, 0.6, 1.515), 0.09, 0.14, 90)
	k.instance(rear)
	# Снег, набивающийся на отвал, передок и ступени за смену (три слоя)
	for stage in 3:
		var node := Node3D.new()
		blade_yaw.add_child(node)
		var p := _kit()
		var rng := RandomNumberGenerator.new()
		rng.seed = 500 + stage
		for i in 34 + stage * 14:
			var x := rng.randf_range(-HW + 0.05, HW - 0.05)
			var where := rng.randf()
			if where < 0.45:
				var v := rng.randf_range(0.02, 0.3)     # низ задней стороны
				var q := _mold(x, v) + Vector3(0, 0, 0.05)
				p.clump(snow, q, Vector3(rng.randf_range(0.04, 0.11), rng.randf_range(0.03, 0.08), 0.035), stage * 100 + i)
			elif where < 0.72:
				var q := _mold(x, 1.0) + Vector3(0, 0.07, -0.1 - rng.randf() * 0.12)
				p.clump(snow, q, Vector3(rng.randf_range(0.05, 0.16), rng.randf_range(0.015, 0.04), rng.randf_range(0.03, 0.08)), stage * 100 + i)
			else:
				var side := 1.0 if rng.randf() > 0.5 else -1.0
				var v := rng.randf_range(0.0, 0.85)
				var q := _mold(side * (HW - rng.randf() * 0.14), v) + Vector3(0, 0, -0.012)
				p.clump(snow, q, Vector3(rng.randf_range(0.025, 0.07), rng.randf_range(0.025, 0.08), 0.016), stage * 100 + i)
		p.instance(node)
		var cab := Node3D.new()
		rear.add_child(cab)
		var c := _kit()
		for i in 60:
			var x := rng.randf_range(-1.18, 1.18)
			var y := rng.randf_range(0.66, 1.0 + stage * 0.35)
			var z := -6.25 if y < 1.06 else -6.085
			c.clump(snow, Vector3(x, y, z), Vector3(rng.randf_range(0.015, 0.06), rng.randf_range(0.01, 0.035), 0.012), 900 + stage * 100 + i)
		c.instance(cab)
		node.visible = false
		cab.visible = false
		caked.append(node)
		caked.append(cab)


func set_caked(amount: float) -> void:
	for i in caked.size():
		caked[i].visible = amount > 0.12 + (i / 2) * 0.3
