extends Node3D
## Визуальная модель сочленённого погрузчика. Начало координат - шарнир на уровне земли,
## вперёд = -Z. Передняя и задняя полурамы - отдельные узлы, их ставит физика.

const Kit = preload("res://scripts/core/mesh_kit.gd")
const Mats = preload("res://scripts/core/materials.gd")

const WHEEL_R := 0.75
const BLADE_Z := -3.45       # середина кромки относительно шарнира
const BLADE_W := 3.1
const BLADE_H := 1.0

var wheel_r := WHEEL_R
var blade_z := BLADE_Z
var blade_w := BLADE_W
var blade_h := BLADE_H
var track := 1.12
var lf := 1.6
var lr := 1.6
var chute: Node3D        # только у ротора
var rotor_spin: Node3D   # только у ротора

var front: Node3D
var rear: Node3D
var blade_lift: Node3D   # высота кромки
var blade_yaw: Node3D    # поворот отвала
var edge_marker: Node3D  # физическая кромка берётся отсюда
var wheel_spin: Array[Node3D] = []
var wheel_hubs: Array[Node3D] = []
var steering_wheel: Node3D
var beacon_rotor: Node3D
var headlights: Array[SpotLight3D] = []
var rear_lights: Array[SpotLight3D] = []
var beacon_lights: Array[SpotLight3D] = []
var cab_glass: Array[MeshInstance3D] = []
var _links: Array = []
var lens_mat: StandardMaterial3D
var beacon_mat: StandardMaterial3D


func _init() -> void:
	front = Node3D.new()
	front.name = "FrontFrame"
	add_child(front)
	rear = Node3D.new()
	rear.name = "RearFrame"
	add_child(rear)
	lens_mat = Mats.glow("headlens", Color(1.0, 0.96, 0.85), 3.0)
	beacon_mat = Mats.glow("beacon_lens", Color(1.0, 0.55, 0.05), 3.5)
	_build()
	_build_guides()
	update_links()


func _build() -> void:
	_build_front()
	_build_rear()
	_build_cab()
	_build_wheels()
	_build_blade()
	_build_links()
	_build_lights()


func _build_guides() -> void:
	## Светящиеся "усы" на краях кромки: видно, где проходит нож, из кабины и снаружи.
	var k := Kit.new()
	var tip := Mats.glow("guide_tip", Color(0.2, 1.0, 0.75), 2.2)
	var stem := Mats.glow("guide_stem", Color(1.0, 0.45, 0.05), 0.8)
	for side: float in [-1.0, 1.0]:
		var x := side * (blade_w * 0.5 - 0.02)
		var top := blade_h + 0.55
		k.rod(stem, Vector3(x, blade_h * 0.8, 0.02), Vector3(x, top, 0.02), 0.014, 5)
		k.cylinder(tip, Transform3D(Basis.IDENTITY, Vector3(x, top + 0.05, 0.02)), 0.035, 0.1, 8)
		k.bx(tip, Vector3(x, 0.09, -0.02), Vector3(0.05, 0.07, 0.03), 0.008)
	k.instance(blade_yaw)


func _build_front() -> void:
	var k := Kit.new()
	var paint := Mats.paint()
	var dark := Mats.paint_dark()
	var steel := Mats.steel()
	# Лонжероны и поперечины
	for x: float in [-0.48, 0.48]:
		k.bx(paint, Vector3(x, 0.98, -1.25), Vector3(0.2, 0.55, 2.05), 0.05)
		k.bx(paint, Vector3(x, 1.5, -0.85), Vector3(0.17, 0.95, 0.45), 0.06, Vector3(0.12, 0, 0))
		k.bx(paint, Vector3(x, 1.25, -1.35), Vector3(0.14, 0.62, 0.75), 0.05, Vector3(-0.75, 0, 0))
	k.bx(dark, Vector3(0, 0.95, -2.2), Vector3(1.0, 0.42, 0.22), 0.05)
	k.bx(dark, Vector3(0, 1.3, -0.75), Vector3(0.92, 0.25, 0.3), 0.05)
	# Мост и редуктор
	k.cylinder(dark, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, WHEEL_R, -1.6)), 0.17, 1.75, 14)
	k.cylinder(dark, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, WHEEL_R, -1.6)), 0.31, 0.5, 18)
	k.cylinder(steel, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, WHEEL_R, -0.75)), 0.07, 1.2, 10)
	# Крылья
	for side: float in [-1.0, 1.0]:
		var arch := PackedVector2Array([Vector2(-2.45, 1.42), Vector2(-2.18, 1.72), Vector2(-1.05, 1.72),
			Vector2(-0.78, 1.42), Vector2(-0.84, 1.38), Vector2(-1.08, 1.65), Vector2(-2.15, 1.65), Vector2(-2.4, 1.38)])
		k.extrude(dark, Transform3D(Basis.IDENTITY, Vector3(side * 1.13, 0, 0)), arch, 0.6)
		k.bx(steel, Vector3(side * 0.8, 1.55, -1.6), Vector3(0.14, 0.3, 0.12), 0.02)
		# Отражатели на крыльях
		k.bx(Mats.glow("refl_amber", Color(1.0, 0.5, 0.05), 0.6), Vector3(side * 1.44, 1.63, -1.6), Vector3(0.025, 0.07, 0.3))
	# Шарнир: две проушины и палец
	for y: float in [0.75, 1.3]:
		k.bx(dark, Vector3(0, y, -0.2), Vector3(0.55, 0.14, 0.55), 0.04)
	k.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0, 1.02, 0)), 0.11, 0.85, 16)
	# Болты
	for x: float in [-0.59, 0.59]:
		for z: float in [-2.05, -1.9, -0.55, -0.4]:
			for y: float in [0.85, 1.12]:
				k.cylinder(steel, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(x, y, z)), 0.026, 0.035, 6)
	# Шланги гидравлики
	for x: float in [-0.16, -0.05, 0.06, 0.17]:
		k.tube(Mats.rubber(), [Vector3(x, 1.35, -0.3), Vector3(x, 1.72, -0.65), Vector3(x * 1.2, 1.62, -1.2),
			Vector3(x * 1.6, 1.3, -1.8), Vector3(x * 2.2, 1.12, -2.3)], 0.028)
	k.instance(front)
	# Передние рабочие фары на кронштейнах
	var lamps := Kit.new()
	for side: float in [-1.0, 1.0]:
		lamps.rod(dark, Vector3(side * 0.55, 1.6, -0.95), Vector3(side * 0.8, 2.15, -1.1), 0.035)
		lamps.bx(dark, Vector3(side * 0.82, 2.2, -1.1), Vector3(0.26, 0.18, 0.16), 0.04)
		lamps.bx(lens_mat, Vector3(side * 0.82, 2.2, -1.19), Vector3(0.19, 0.11, 0.02), 0.008)
	lamps.instance(front)


func _build_rear() -> void:
	var k := Kit.new()
	var paint := Mats.paint()
	var dark := Mats.paint_dark()
	var steel := Mats.steel()
	for x: float in [-0.48, 0.48]:
		k.bx(dark, Vector3(x, 0.98, 1.55), Vector3(0.2, 0.5, 2.6), 0.05)
	for y: float in [0.9, 1.15]:
		k.bx(dark, Vector3(0, y, 0.18), Vector3(0.45, 0.13, 0.55), 0.04)
	k.cylinder(dark, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, WHEEL_R, 1.6)), 0.17, 1.75, 14)
	k.cylinder(dark, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, WHEEL_R, 1.6)), 0.3, 0.45, 18)
	# Палуба кабины и капот двигателя
	k.bx(paint, Vector3(0, 1.62, 1.1), Vector3(1.85, 0.2, 1.85), 0.06)
	var hood := PackedVector2Array([Vector2(1.98, 1.3), Vector2(1.98, 2.48), Vector2(2.2, 2.6),
		Vector2(2.95, 2.45), Vector2(3.05, 2.2), Vector2(3.05, 1.3)])
	k.extrude(paint, Transform3D.IDENTITY, hood, 1.52)
	# Решётки по бокам капота
	for side: float in [-1.0, 1.0]:
		k.bx(Mats.black(), Vector3(side * 0.765, 1.93, 2.5), Vector3(0.015, 0.72, 0.76))
		for i in 8:
			k.bx(dark, Vector3(side * 0.785, 1.62 + i * 0.09, 2.5), Vector3(0.025, 0.028, 0.78), 0.008)
		for z: float in [2.08, 2.92]:
			for y: float in [1.55, 2.3]:
				k.cylinder(steel, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(side * 0.775, y, z)), 0.022, 0.03, 6)
	# Противовес
	var weight := PackedVector2Array([Vector2(3.0, 0.82), Vector2(3.0, 1.82), Vector2(3.32, 1.82),
		Vector2(3.55, 1.55), Vector2(3.55, 1.0), Vector2(3.35, 0.82)])
	k.extrude(dark, Transform3D.IDENTITY, weight, 2.2)
	for x: float in [-0.95, 0.95]:
		k.bx(Mats.glow("tail", Color(1.0, 0.05, 0.02), 1.6), Vector3(x * 0.95, 1.42, 3.56), Vector3(0.2, 0.11, 0.03), 0.01)
	for i in 6:
		k.bx(paint if i % 2 == 0 else Mats.black(), Vector3(-0.625 + i * 0.25, 1.12, 3.558), Vector3(0.24, 0.16, 0.012))
	# Решётка радиатора сзади
	for i in 9:
		k.bx(Mats.black(), Vector3(-0.56 + i * 0.14, 2.13, 3.055), Vector3(0.06, 0.5, 0.02))
	# Выхлоп с теплозащитой и козырьком
	k.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(0.48, 2.82, 2.2)), 0.11, 0.62, 16)
	k.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0.48, 3.33, 2.2)), 0.072, 0.45, 14)
	k.bx(dark, Vector3(0.48, 3.58, 2.24), Vector3(0.19, 0.025, 0.2), 0.008, Vector3(0.35, 0, 0))
	for y: float in [2.6, 2.82, 3.04]:
		k.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0.48, y, 2.2)), 0.122, 0.03, 16)
	k.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(-0.45, 2.66, 2.25)), 0.09, 0.3, 14)
	k.cylinder(Mats.black(), Transform3D(Basis.IDENTITY, Vector3(-0.45, 2.85, 2.25)), 0.14, 0.11, 14)
	# Задние крылья
	for side: float in [-1.0, 1.0]:
		var arch := PackedVector2Array([Vector2(0.72, 1.45), Vector2(1.0, 1.73), Vector2(2.2, 1.73),
			Vector2(2.52, 1.4), Vector2(2.45, 1.36), Vector2(2.17, 1.66), Vector2(1.03, 1.66), Vector2(0.77, 1.4)])
		k.extrude(paint, Transform3D(Basis.IDENTITY, Vector3(side * 1.13, 0, 0)), arch, 0.6)
	# Ступени и поручни слева, топливный бак справа
	for i in 4:
		var y := 0.42 + i * 0.33
		k.bx(steel, Vector3(-1.2 + i * 0.04, y, 0.52), Vector3(0.42, 0.05, 0.38), 0.012)
		for dz: float in [-0.15, 0.0, 0.15]:
			k.bx(dark, Vector3(-1.2 + i * 0.04, y + 0.033, 0.52 + dz), Vector3(0.36, 0.02, 0.035))
	for dz: float in [0.3, 0.74]:
		k.rod(dark, Vector3(-1.02, 0.4, dz), Vector3(-0.9, 1.55, dz), 0.03)
		k.tube(Mats.black(), [Vector3(-1.0, 1.7, dz), Vector3(-1.02, 2.55, dz), Vector3(-0.92, 2.75, dz), Vector3(-0.83, 2.75, dz)], 0.024)
	k.cylinder(dark, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.82, 1.15, 0.72)), 0.32, 0.55, 18)
	for z: float in [0.55, 0.9]:
		k.cylinder(steel, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.82, 1.15, z)), 0.332, 0.05, 18)
	k.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0.95, 1.49, 0.62)), 0.06, 0.07, 10)
	# Поручни капота
	for side: float in [-1.0, 1.0]:
		k.tube(Mats.black(), [Vector3(side * 0.85, 1.72, 2.1), Vector3(side * 0.85, 2.42, 2.14),
			Vector3(side * 0.83, 2.42, 2.9), Vector3(side * 0.83, 1.75, 3.0)], 0.022)
	k.instance(rear)


func _build_cab() -> void:
	var k := Kit.new()
	var frame := Mats.paint_dark()
	var paint := Mats.paint()
	var seal := Mats.rubber()
	# Низ кабины
	k.bx(paint, Vector3(0, 1.93, 1.15), Vector3(1.66, 0.45, 1.62), 0.07)
	# Стойки (наклон передних)
	for x: float in [-0.8, 0.8]:
		k.rod(frame, Vector3(x, 2.1, 0.36), Vector3(x * 0.95, 3.42, 0.5), 0.045)
		k.bx(frame, Vector3(x, 2.77, 1.28), Vector3(0.075, 1.32, 0.075), 0.02)
		k.bx(frame, Vector3(x, 2.77, 1.93), Vector3(0.1, 1.32, 0.1), 0.03)
		k.bx(frame, Vector3(x, 2.17, 1.15), Vector3(0.09, 0.08, 1.6), 0.02)
		k.bx(frame, Vector3(x * 0.97, 3.38, 1.2), Vector3(0.09, 0.1, 1.45), 0.02)
		# Дверная ручка
		k.rod(Mats.chrome(), Vector3(x * 1.05, 2.4, 1.36), Vector3(x * 1.05, 2.68, 1.36), 0.018)
	for z: float in [0.37, 1.93]:
		k.bx(frame, Vector3(0, 2.17, z), Vector3(1.62, 0.09, 0.09), 0.025)
		k.bx(frame, Vector3(0, 3.39, z + (0.12 if z < 1.0 else 0.0)), Vector3(1.55, 0.1, 0.1), 0.025)
	# Уплотнители
	for x: float in [-0.72, 0.72]:
		k.rod(seal, Vector3(x, 2.22, 0.37), Vector3(x * 0.95, 3.33, 0.49), 0.022)
	k.rod(seal, Vector3(-0.72, 2.23, 0.37), Vector3(0.72, 2.23, 0.37), 0.022)
	k.rod(seal, Vector3(-0.69, 3.33, 0.49), Vector3(0.69, 3.33, 0.49), 0.022)
	# Крыша
	k.bx(paint, Vector3(0, 3.52, 1.17), Vector3(1.86, 0.17, 1.92), 0.075)
	k.bx(frame, Vector3(0, 3.63, 1.3), Vector3(1.3, 0.07, 1.2), 0.03)
	k.bx(Mats.snow(), Vector3(0.1, 3.685, 1.45), Vector3(1.0, 0.045, 0.75), 0.022)
	for x: float in [-0.68, -0.25, 0.25, 0.68]:
		k.bx(frame, Vector3(x, 3.5, 0.2), Vector3(0.24, 0.13, 0.12), 0.035)
		k.bx(lens_mat, Vector3(x, 3.5, 0.132), Vector3(0.18, 0.085, 0.018), 0.006)
	for x: float in [-0.6, 0.6]:
		k.bx(frame, Vector3(x, 3.5, 2.15), Vector3(0.22, 0.12, 0.11), 0.03)
		k.bx(lens_mat, Vector3(x, 3.5, 2.21), Vector3(0.16, 0.08, 0.018), 0.006)
	# Зеркала
	for side: float in [-1.0, 1.0]:
		k.tube(Mats.black(), [Vector3(side * 0.82, 3.2, 0.48), Vector3(side * 1.22, 3.18, 0.18), Vector3(side * 1.25, 2.85, 0.18)], 0.02)
		k.bx(frame, Vector3(side * 1.26, 2.76, 0.2), Vector3(0.19, 0.4, 0.09), 0.035)
		k.bx(Mats.chrome(), Vector3(side * 1.26, 2.76, 0.249), Vector3(0.14, 0.34, 0.008))
	# Дворник
	k.rod(Mats.black(), Vector3(0.05, 2.27, 0.33), Vector3(0.42, 2.82, 0.38), 0.012, 5)
	# Интерьер: сиденье, панель, рычаги
	var cloth := Mats.std("seat", Color(0.05, 0.07, 0.09), 0.95)
	k.bx(cloth, Vector3(0, 2.37, 1.48), Vector3(0.5, 0.13, 0.48), 0.06)
	k.bx(cloth, Vector3(0, 2.72, 1.73), Vector3(0.5, 0.65, 0.12), 0.055, Vector3(0.12, 0, 0))
	k.bx(cloth, Vector3(0, 3.11, 1.79), Vector3(0.26, 0.17, 0.09), 0.035)
	k.bx(frame, Vector3(0, 2.18, 1.48), Vector3(0.22, 0.28, 0.22), 0.04)
	k.bx(Mats.black(), Vector3(0, 2.27, 0.56), Vector3(1.2, 0.18, 0.28), 0.06)
	k.bx(Mats.glow("dash", Color(0.2, 0.8, 0.55), 0.6), Vector3(0.0, 2.365, 0.6), Vector3(0.12, 0.008, 0.035))
	for x: float in [0.36, 0.46]:
		k.rod(Mats.steel(), Vector3(x, 2.15, 1.1), Vector3(x, 2.55, 1.0), 0.016)
		k.bx(Mats.black(), Vector3(x, 2.57, 1.0), Vector3(0.055, 0.07, 0.055), 0.022)
	k.rod(Mats.black(), Vector3(0, 2.1, 0.7), Vector3(0, 2.5, 0.93), 0.035)
	k.instance(rear)

	steering_wheel = Node3D.new()
	steering_wheel.position = Vector3(0, 2.52, 0.95)
	steering_wheel.rotation = Vector3(0.55, 0, 0)
	rear.add_child(steering_wheel)
	var sw := Kit.new()
	var ring: Array = []
	for i in 19:
		ring.append(Vector3(cos(TAU * i / 18.0), 0, sin(TAU * i / 18.0)) * 0.2)
	sw.tube(Mats.black(), ring, 0.022, 6)
	for a: float in [0.0, TAU / 3.0, TAU * 2.0 / 3.0]:
		sw.rod(Mats.black(), Vector3.ZERO, Vector3(sin(a), 0, cos(a)) * 0.2, 0.012, 5)
	sw.instance(steering_wheel)

	# Тонированные стёкла
	var glass := Mats.glass("cab_glass", Color(0.12, 0.2, 0.27, 0.28))
	var panes := Kit.new()
	panes.flat(glass, [Vector3(-0.77, 2.2, 0.375), Vector3(0.77, 2.2, 0.375), Vector3(0.73, 3.35, 0.495), Vector3(-0.73, 3.35, 0.495)], Vector3.FORWARD)
	panes.flat(glass, [Vector3(-0.77, 2.2, 1.93), Vector3(0.77, 2.2, 1.93), Vector3(0.77, 3.35, 1.93), Vector3(-0.77, 3.35, 1.93)], Vector3.BACK)
	for x: float in [-0.8, 0.8]:
		panes.flat(glass, [Vector3(x, 2.2, 0.39), Vector3(x, 2.2, 1.92), Vector3(x * 0.96, 3.35, 1.92), Vector3(x * 0.96, 3.35, 0.51)], Vector3(x, 0, 0))
	var pane_node := panes.instance(rear)
	pane_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cab_glass.append(pane_node)

	# Маяк с вращающимся отражателем
	var base := Kit.new()
	base.cylinder(Mats.black(), Transform3D(Basis.IDENTITY, Vector3(-0.55, 3.69, 1.55)), 0.11, 0.07, 14)
	base.cylinder(beacon_mat, Transform3D(Basis.IDENTITY, Vector3(-0.55, 3.79, 1.55)), 0.08, 0.13, 14, 0.06)
	base.instance(rear)
	beacon_rotor = Node3D.new()
	beacon_rotor.position = Vector3(-0.55, 3.82, 1.55)
	rear.add_child(beacon_rotor)


func _build_wheels() -> void:
	var tire := _tire_mesh()
	var spec := [[front, -1.0, -1.6], [front, 1.0, -1.6], [rear, -1.0, 1.6], [rear, 1.0, 1.6]]
	for s: Array in spec:
		var hub := Node3D.new()          # положение колеса
		hub.position = Vector3(s[1] * 1.12, WHEEL_R, s[2])
		s[0].add_child(hub)
		var spin := Node3D.new()         # вращение вокруг оси ступицы (локальная X)
		hub.add_child(spin)
		var mesh := MeshInstance3D.new() # ориентация меша
		mesh.mesh = tire
		if s[1] < 0.0:
			mesh.rotation.y = PI
		spin.add_child(mesh)
		wheel_hubs.append(hub)
		wheel_spin.append(spin)


func _tire_mesh() -> ArrayMesh:
	## Ось колеса - локальная X, внешняя сторона +X.
	var k := Kit.new()
	var rubber := Mats.rubber()
	var axis := Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3.ZERO)  # Y -> +X
	k.revolve(rubber, axis, [Vector2(0.45, -0.22), Vector2(0.55, -0.27), Vector2(0.66, -0.265),
		Vector2(0.695, -0.22), Vector2(0.695, 0.22), Vector2(0.66, 0.265), Vector2(0.55, 0.27), Vector2(0.45, 0.22)], 32)
	# Направленный протектор "ёлочкой"
	for i in 22:
		var a := TAU * i / 22.0
		for side: float in [-1.0, 1.0]:
			var ang := a + (0.07 if side > 0.0 else -0.07)
			var basis := Basis(Vector3.RIGHT, ang)
			var lug := basis * Basis(Vector3.UP, side * 0.5)
			k.box(rubber, Transform3D(lug, basis * Vector3(side * 0.135, 0.715, 0)), Vector3(0.29, 0.075, 0.095), 0.018)
	for r: float in [0.58]:
		var ring: Array = []
		for i in 33:
			ring.append(Vector3(0.268, cos(TAU * i / 32.0) * r, sin(TAU * i / 32.0) * r))
		k.tube(rubber, ring, 0.014, 4)
	var rim := Mats.worn("rim", Color(0.72, 0.68, 0.58), 0.5, 0.5, 1.2)
	k.revolve(rim, axis, [Vector2(0.455, 0.2), Vector2(0.45, 0.255), Vector2(0.41, 0.26), Vector2(0.38, 0.17),
		Vector2(0.24, 0.13), Vector2(0.2, 0.2), Vector2(0.0, 0.2)], 28)
	k.revolve(Mats.paint_dark(), axis, [Vector2(0.0, -0.2), Vector2(0.45, -0.21)], 28)
	k.cylinder(Mats.paint_dark(), axis.translated_local(Vector3(0, 0.25, 0)), 0.14, 0.14, 14, 0.11)
	for i in 10:
		var a := TAU * i / 10.0
		k.cylinder(Mats.steel(), Transform3D(axis.basis, Vector3(0.22, cos(a) * 0.275 * 0.75, sin(a) * 0.275 * 0.75)), 0.025, 0.07, 6)
	return k.commit()


func _build_blade() -> void:
	blade_lift = Node3D.new()
	blade_lift.name = "BladeLift"
	blade_lift.position = Vector3(0, 0.02, BLADE_Z)
	front.add_child(blade_lift)
	blade_yaw = Node3D.new()
	blade_yaw.name = "BladeYaw"
	blade_lift.add_child(blade_yaw)
	edge_marker = Node3D.new()
	edge_marker.name = "CuttingEdge"
	blade_yaw.add_child(edge_marker)

	var k := Kit.new()
	var paint := Mats.paint()
	var dark := Mats.paint_dark()
	var steel := Mats.steel()
	# Криволинейный лист: вогнутая сторона смотрит вперёд
	var front_line: Array[Vector2] = []
	for i in 11:
		var t := i / 10.0
		var y := lerpf(0.13, BLADE_H, t)
		var z := 0.2 * sin(PI * minf(t * 0.9 + 0.08, 1.0)) - 0.03 - 0.12 * t * t * t
		front_line.append(Vector2(z, y))
	var poly := PackedVector2Array(front_line)
	for i in range(10, -1, -1):
		poly.append(front_line[i] + Vector2(0.06, 0.0))
	k.extrude(paint, Transform3D.IDENTITY, poly, BLADE_W - 0.08)
	# Сменный нож из потёртой стали
	k.extrude(Mats.edge_steel(), Transform3D.IDENTITY, PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.035, 0.0),
		Vector2(0.1, 0.19), Vector2(0.05, 0.2)]), BLADE_W)
	for i in 17:
		var x := -1.44 + i * 0.18
		k.cylinder(dark, Transform3D(Basis(Vector3.RIGHT, PI * 0.5 - 0.35), Vector3(x, 0.11, 0.035)), 0.022, 0.025, 6)
	# Боковины
	for side: float in [-1.0, 1.0]:
		var cheek := PackedVector2Array([Vector2(-0.04, 0.0), Vector2(0.24, 0.05), Vector2(0.3, 0.6),
			Vector2(0.18, 1.04), Vector2(-0.14, 1.03), Vector2(0.06, 0.62), Vector2(0.08, 0.3)])
		k.extrude(dark, Transform3D(Basis.IDENTITY, Vector3(side * (BLADE_W * 0.5 - 0.025), 0, 0)), cheek, 0.05)
		# Габаритные стойки с флажками
		k.rod(Mats.glow("marker", Color(1.0, 0.35, 0.02), 0.7), Vector3(side * 1.5, 0.95, 0.12), Vector3(side * 1.5, 2.05, 0.12), 0.018, 6)
		k.bx(Mats.glow("flag", Color(0.95, 0.12, 0.04), 0.5), Vector3(side * 1.39, 1.95, 0.12), Vector3(0.2, 0.15, 0.012))
		for y: float in [1.35, 1.6]:
			k.cylinder(Mats.snow(), Transform3D(Basis.IDENTITY, Vector3(side * 1.5, y, 0.12)), 0.022, 0.07, 6)
	# Рёбра жёсткости и балки на тыльной стороне
	for x: float in [-1.2, -0.62, 0.0, 0.62, 1.2]:
		k.extrude(dark, Transform3D(Basis.IDENTITY, Vector3(x, 0, 0)), PackedVector2Array([Vector2(0.11, 0.14),
			Vector2(0.27, 0.22), Vector2(0.3, 0.72), Vector2(0.14, 0.95), Vector2(0.17, 0.6), Vector2(0.21, 0.42)]), 0.07)
	k.bx(dark, Vector3(0, 0.36, 0.29), Vector3(2.85, 0.14, 0.12), 0.03)
	k.bx(dark, Vector3(0, 0.66, 0.3), Vector3(2.5, 0.11, 0.1), 0.025)
	k.bx(dark, Vector3(0, BLADE_H + 0.005, -0.06), Vector3(BLADE_W - 0.1, 0.07, 0.07), 0.022)
	k.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0, 0.51, 0.39)), 0.1, 0.5, 14)
	k.instance(blade_yaw)

	# Рама навески (поднимается, но не поворачивается)
	var c := Kit.new()
	c.bx(dark, Vector3(0, 0.51, 0.58), Vector3(1.35, 0.3, 0.2), 0.05)
	c.bx(dark, Vector3(0, 0.51, 0.46), Vector3(0.3, 0.2, 0.16), 0.04)
	for side: float in [-1.0, 1.0]:
		c.bx(dark, Vector3(side * 0.55, 0.62, 0.66), Vector3(0.14, 0.55, 0.16), 0.04)
		c.cylinder(steel, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(side * 0.55, 0.72, 0.68)), 0.075, 0.24, 12)
	c.instance(blade_lift)


func _anchor(parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	parent.add_child(n)
	return n


func _unit_cylinder(mat: Material, radius: float) -> MeshInstance3D:
	var k := Kit.new()
	k.cylinder(mat, Transform3D.IDENTITY, radius, 1.0, 12)
	return k.instance(self)


func _hydraulic(a: Node3D, b: Node3D, radius: float, length: float) -> void:
	var barrel := _unit_cylinder(Mats.paint_dark(), radius)
	var piston := _unit_cylinder(Mats.chrome(), radius * 0.56)
	var eyes: Array = []
	for i in 2:
		var k := Kit.new()
		k.cylinder(Mats.steel(), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3.ZERO), radius * 1.15, radius * 2.3, 10)
		eyes.append(k.instance(self))
	_links.append({"type": "hyd", "a": a, "b": b, "barrel": barrel, "rod": piston, "len": length, "eyes": eyes})


func _build_links() -> void:
	for side: float in [-1.0, 1.0]:
		# Стрелы
		var k := Kit.new()
		k.bx(Mats.paint(), Vector3.ZERO, Vector3(0.14, 1.0, 0.24), 0.035)
		var arm := k.instance(self)
		var a := _anchor(front, Vector3(side * 0.62, 1.72, -0.95))
		var b := _anchor(blade_lift, Vector3(side * 0.55, 0.72, 0.68))
		_links.append({"type": "arm", "a": a, "b": b, "node": arm})
		# Цилиндры подъёма
		_hydraulic(_anchor(front, Vector3(side * 0.34, 0.95, -0.9)), _anchor(blade_lift, Vector3(side * 0.42, 0.55, 0.66)), 0.085, 0.95)
		# Цилиндры поворота отвала
		_hydraulic(_anchor(blade_lift, Vector3(side * 0.68, 0.45, 0.62)), _anchor(blade_yaw, Vector3(side * 1.15, 0.42, 0.34)), 0.065, 0.45)
		# Цилиндры рулевого управления между полурамами
		_hydraulic(_anchor(rear, Vector3(side * 0.68, 0.95, 0.75)), _anchor(front, Vector3(side * 0.62, 0.95, -0.65)), 0.065, 0.8)


func _to_model(n: Node3D) -> Vector3:
	var p := n.position
	var parent := n.get_parent() as Node3D
	while parent != self:
		p = parent.transform * p
		parent = parent.get_parent() as Node3D
	return p


func update_links() -> void:
	for l: Dictionary in _links:
		var a := _to_model(l["a"])
		var b := _to_model(l["b"])
		var dir := (b - a).normalized()
		var length := a.distance_to(b)
		if l["type"] == "arm":
			_stretch(l["node"], a, b)
		else:
			var barrel_len := minf(float(l["len"]), length * 0.92)
			_stretch(l["barrel"], a, a + dir * barrel_len)
			_stretch(l["rod"], a + dir * barrel_len * 0.85, b)
			l["eyes"][0].position = a
			l["eyes"][1].position = b


func _stretch(node: Node3D, a: Vector3, b: Vector3) -> void:
	var t := Kit.along(a, b)
	t.basis.y *= maxf(0.01, a.distance_to(b))
	node.transform = t


func _spot(parent: Node3D, pos: Vector3, target: Vector3, color: Color, energy: float, reach: float, angle: float) -> SpotLight3D:
	var light := SpotLight3D.new()
	light.position = pos
	light.light_color = color
	light.light_energy = energy
	light.spot_range = reach
	light.spot_angle = angle
	light.spot_attenuation = 0.7
	parent.add_child(light)
	light.transform = Transform3D(Basis.looking_at(target - pos), pos)
	return light


func _build_lights() -> void:
	# Экономно: два широких прожектора на крыше, один задний, два луча маяка без теней
	for x: float in [-0.55, 0.55]:
		headlights.append(_spot(rear, Vector3(x, 3.5, 0.05), Vector3(x * 2.0, 0.0, -7.5), Color(1.0, 0.95, 0.84), 3.4, 18.0, 36.0))
	rear_lights.append(_spot(rear, Vector3(0, 3.5, 2.3), Vector3(0, 0, 7.0), Color(1.0, 0.93, 0.82), 2.5, 12.0, 45.0))
	for d: float in [-1.0, 1.0]:
		beacon_lights.append(_spot(beacon_rotor, Vector3.ZERO, Vector3(0, -0.4, d), Color(1.0, 0.5, 0.03), 2.4, 8.0, 20.0))


func set_lights(on: bool) -> void:
	for l in headlights + rear_lights:
		l.visible = on
	lens_mat.emission_energy_multiplier = 3.0 if on else 0.15


func set_beacon(on: bool) -> void:
	for l in beacon_lights:
		l.visible = on
	beacon_mat.emission_energy_multiplier = 3.5 if on else 0.2
