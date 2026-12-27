extends "res://scripts/vehicle/loader_model.gd"
## Модели мини-трактора, автогрейдера и роторного снегоочистителя из тех же примитивов.

const Specs = preload("res://scripts/vehicle/specs.gd")

static var _pending := "mini"
var kind := ""


static func create(id: String) -> Node3D:
	_pending = id
	return load("res://scripts/vehicle/fleet_models.gd").new()


func _build() -> void:
	kind = _pending
	var s := Specs.get_spec(kind)
	wheel_r = s["wheel_r"]
	blade_z = s["blade_z"]
	blade_w = s["blade_w"]
	blade_h = s["blade_h"]
	track = s["track"]
	lf = s["lf"]
	lr = s["lr"]
	steering_wheel = Node3D.new()
	rear.add_child(steering_wheel)
	beacon_rotor = Node3D.new()
	match kind:
		"mini":
			_mini()
		"grader":
			_grader()
		_:
			_rotor()
	_wheels(s["tire_w"])


func _paint_kind() -> Material:
	match kind:
		"mini":
			return Mats.worn("mini_paint", Color(0.08, 0.34, 0.2), 0.45, 0.2, 0.5)
		"grader":
			return Mats.worn("grader_paint", Color(0.92, 0.55, 0.04), 0.45, 0.25, 0.7)
		_:
			return Mats.worn("rotor_paint", Color(0.62, 0.07, 0.04), 0.45, 0.25, 0.7)


func _wheels(tire_w: float) -> void:
	var tire := _tire_mesh()
	var sc := Vector3(tire_w / 0.27, wheel_r / 0.75, wheel_r / 0.75)
	for spec: Array in [[front, -1.0, -lf], [front, 1.0, -lf], [rear, -1.0, lr], [rear, 1.0, lr]]:
		var hub := Node3D.new()
		hub.position = Vector3(spec[1] * track, wheel_r, spec[2])
		spec[0].add_child(hub)
		var spin := Node3D.new()
		hub.add_child(spin)
		var mesh := MeshInstance3D.new()
		mesh.mesh = tire
		mesh.scale = sc
		if spec[1] < 0.0:
			mesh.rotation.y = PI
		spin.add_child(mesh)
		wheel_hubs.append(hub)
		wheel_spin.append(spin)


func _blade_nodes(parent: Node3D) -> void:
	blade_lift = Node3D.new()
	blade_lift.position = Vector3(0, 0.02, blade_z)
	parent.add_child(blade_lift)
	blade_yaw = Node3D.new()
	blade_lift.add_child(blade_yaw)
	edge_marker = Node3D.new()
	blade_yaw.add_child(edge_marker)


func _moldboard(paint: Material) -> void:
	var k := Kit.new()
	var line: Array[Vector2] = []
	for i in 9:
		var t := i / 8.0
		line.append(Vector2(0.17 * sin(PI * minf(t * 0.9 + 0.08, 1.0)) - 0.03 - 0.1 * t * t * t, lerpf(0.11, blade_h, t)))
	var poly := PackedVector2Array(line)
	for i in range(8, -1, -1):
		poly.append(line[i] + Vector2(0.05, 0.0))
	k.extrude(paint, Transform3D.IDENTITY, poly, blade_w - 0.06)
	k.extrude(Mats.edge_steel(), Transform3D.IDENTITY, PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.03, 0.0),
		Vector2(0.09, 0.16), Vector2(0.045, 0.17)]), blade_w)
	for i in 4:
		var x := lerpf(-blade_w * 0.38, blade_w * 0.38, i / 3.0)
		k.bx(Mats.paint_dark(), Vector3(x, blade_h * 0.45, 0.2), Vector3(0.07, blade_h * 0.65, 0.09), 0.02)
	k.bx(Mats.paint_dark(), Vector3(0, blade_h * 0.38, 0.27), Vector3(blade_w * 0.9, 0.11, 0.11), 0.025)
	k.instance(blade_yaw)


func _cab(parent: Node3D, c: Vector3, size: Vector3, paint: Material) -> void:
	## c - центр пола кабины.
	var k := Kit.new()
	var frame := Mats.paint_dark()
	var hw := size.x * 0.5
	var hd := size.z * 0.5
	k.bx(paint, c + Vector3(0, 0.2, 0), Vector3(size.x, 0.42, size.z), 0.06)
	for x: float in [-hw + 0.04, hw - 0.04]:
		for z: float in [-hd + 0.04, hd - 0.04]:
			k.bx(frame, c + Vector3(x, size.y * 0.55, z), Vector3(0.07, size.y * 0.85, 0.07), 0.018)
	k.bx(paint, c + Vector3(0, size.y, 0), Vector3(size.x + 0.14, 0.13, size.z + 0.18), 0.055)
	k.bx(Mats.snow(), c + Vector3(0.05, size.y + 0.08, 0.1), Vector3(size.x * 0.65, 0.04, size.z * 0.6), 0.018)
	for x: float in [-hw * 0.7, hw * 0.7]:
		k.bx(frame, c + Vector3(x, size.y - 0.02, -hd - 0.09), Vector3(0.2, 0.12, 0.1), 0.03)
		k.bx(lens_mat, c + Vector3(x, size.y - 0.02, -hd - 0.15), Vector3(0.15, 0.08, 0.018), 0.006)
		k.bx(Mats.glow("tail", Color(1.0, 0.05, 0.02), 1.6), c + Vector3(x, 0.2, hd + 0.015), Vector3(0.14, 0.09, 0.02), 0.008)
	# Водитель
	k.bx(Mats.rubber(), c + Vector3(0, 0.72, 0.22), Vector3(0.42, 0.55, 0.24), 0.1)
	k.cylinder(Mats.worn("skin", Color(0.55, 0.38, 0.28), 0.8, 0.0, 0.0), Transform3D(Basis.IDENTITY, c + Vector3(0, 1.15, 0.22)), 0.12, 0.2, 10)
	k.bx(Mats.paint(), c + Vector3(0, 1.29, 0.22), Vector3(0.28, 0.1, 0.28), 0.05)
	k.instance(parent)
	var glass := Mats.glass("cab_glass", Color(0.12, 0.2, 0.27, 0.28))
	var panes := Kit.new()
	var y0 := c.y + 0.42
	var y1 := c.y + size.y - 0.07
	for z: float in [c.z - hd + 0.03, c.z + hd - 0.03]:
		panes.flat(glass, [Vector3(c.x - hw + 0.07, y0, z), Vector3(c.x + hw - 0.07, y0, z), Vector3(c.x + hw - 0.07, y1, z), Vector3(c.x - hw + 0.07, y1, z)], Vector3(0, 0, signf(z - c.z)))
	for x: float in [-hw + 0.03, hw - 0.03]:
		panes.flat(glass, [Vector3(c.x + x, y0, c.z - hd + 0.07), Vector3(c.x + x, y0, c.z + hd - 0.07), Vector3(c.x + x, y1, c.z + hd - 0.07), Vector3(c.x + x, y1, c.z - hd + 0.07)], Vector3(x, 0, 0))
	var node := panes.instance(parent)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cab_glass.append(node)
	# Маяк
	var beacon_pos := c + Vector3(-hw * 0.6, size.y + 0.1, hd * 0.5)
	var base := Kit.new()
	base.cylinder(Mats.black(), Transform3D(Basis.IDENTITY, beacon_pos), 0.09, 0.06, 12)
	base.cylinder(beacon_mat, Transform3D(Basis.IDENTITY, beacon_pos + Vector3(0, 0.09, 0)), 0.07, 0.11, 12, 0.05)
	base.instance(parent)
	beacon_rotor.position = beacon_pos + Vector3(0, 0.12, 0)
	parent.add_child(beacon_rotor)


func _lights(parent: Node3D, c: Vector3, height: float, reach: float) -> void:
	for x: float in [-0.4, 0.4]:
		headlights.append(_spot(parent, c + Vector3(x, height, -0.75), c + Vector3(x * 2.5, -c.y, -7.0), Color(1.0, 0.95, 0.84), 2.8, reach, 38.0))
	rear_lights.append(_spot(parent, c + Vector3(0, height, 0.85), Vector3(0, 0, c.z + 7.0), Color(1.0, 0.93, 0.82), 2.0, 11.0, 45.0))
	for d: float in [-1.0, 1.0]:
		beacon_lights.append(_spot(beacon_rotor, Vector3.ZERO, Vector3(0, -0.4, d), Color(1.0, 0.5, 0.03), 2.2, 8.0, 20.0))


func _axles(dark: Material, y: float) -> void:
	for spec: Array in [[front, -lf], [rear, lr]]:
		var k := Kit.new()
		k.cylinder(dark, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, y, spec[1])), 0.11, track * 1.7, 12)
		k.cylinder(dark, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, y, spec[1])), 0.2, 0.35, 12)
		k.instance(spec[0])


func _mini() -> void:
	var paint := _paint_kind()
	var dark := Mats.paint_dark()
	_axles(dark, wheel_r)
	var f := Kit.new()
	# Капот спереди
	f.extrude(paint, Transform3D.IDENTITY, PackedVector2Array([Vector2(-0.12, 0.62), Vector2(-0.12, 1.34),
		Vector2(-0.95, 1.22), Vector2(-1.14, 1.02), Vector2(-1.14, 0.62)]), 0.72)
	for i in 5:
		f.bx(Mats.black(), Vector3(0, 0.7 + i * 0.09, -1.145), Vector3(0.52, 0.035, 0.02))
	f.bx(dark, Vector3(0, 0.55, -1.2), Vector3(0.6, 0.2, 0.3), 0.04)
	for side: float in [-1.0, 1.0]:
		f.bx(dark, Vector3(side * 0.66, 1.0, -lf), Vector3(0.4, 0.07, 1.0), 0.03)
		f.bx(lens_mat, Vector3(side * 0.25, 1.12, -1.15), Vector3(0.14, 0.09, 0.02), 0.008)
	f.cylinder(Mats.steel(), Transform3D(Basis.IDENTITY, Vector3(0.43, 1.65, -0.2)), 0.045, 0.7, 10)
	f.instance(front)
	var r := Kit.new()
	r.bx(dark, Vector3(0, 0.62, 0.75), Vector3(0.75, 0.24, 1.6), 0.05)
	r.bx(paint, Vector3(0, 0.86, 1.3), Vector3(0.9, 0.3, 0.55), 0.08)
	for side: float in [-1.0, 1.0]:
		r.bx(paint, Vector3(side * 0.66, 1.02, lr), Vector3(0.4, 0.09, 1.02), 0.04)
	r.instance(rear)
	_cab(rear, Vector3(0, 0.8, 0.62), Vector3(1.08, 1.55, 1.1), paint)
	_lights(rear, Vector3(0, 0.8, 0.62), 1.55, 13.0)
	_blade_nodes(front)
	_moldboard(Mats.paint())
	var c := Kit.new()
	for side: float in [-1.0, 1.0]:
		c.bx(dark, Vector3(side * 0.3, 0.36, 0.55), Vector3(0.1, 0.12, 0.75), 0.03)
	c.bx(dark, Vector3(0, 0.36, 0.34), Vector3(0.75, 0.16, 0.14), 0.03)
	c.instance(blade_lift)
	for side: float in [-1.0, 1.0]:
		_hydraulic(_anchor(blade_lift, Vector3(side * 0.3, 0.36, 0.62)), _anchor(blade_yaw, Vector3(side * 0.65, 0.28, 0.27)), 0.04, 0.35)


func _grader() -> void:
	var paint := _paint_kind()
	var dark := Mats.paint_dark()
	var steel := Mats.steel()
	_axles(dark, wheel_r)
	var f := Kit.new()
	# Длинная хребтовая балка с "горбом" над отвалом
	f.tube(paint, [Vector3(0, 1.5, 0.0), Vector3(0, 2.05, -0.7), Vector3(0, 2.05, -2.5), Vector3(0, 1.35, -lf - 0.35)], 0.17, 8)
	f.bx(dark, Vector3(0, 1.1, -lf - 0.55), Vector3(1.0, 0.45, 0.35), 0.08)
	f.bx(paint, Vector3(0, 1.45, -lf), Vector3(0.5, 0.35, 0.55), 0.08)
	for side: float in [-1.0, 1.0]:
		f.bx(paint, Vector3(side * 1.15, 1.55, -lf), Vector3(0.55, 0.08, 1.5), 0.03)
		f.bx(lens_mat, Vector3(side * 0.34, 1.12, -lf - 0.74), Vector3(0.18, 0.11, 0.02), 0.008)
		f.bx(Mats.glow("refl_amber", Color(1.0, 0.5, 0.05), 0.6), Vector3(side * 1.44, 1.55, -lf), Vector3(0.03, 0.07, 0.4))
	# Поворотный круг отвала
	var ring: Array = []
	for i in 25:
		ring.append(Vector3(cos(TAU * i / 24.0) * 0.75, 1.22, blade_z + 0.55 + sin(TAU * i / 24.0) * 0.75))
	f.tube(dark, ring, 0.07, 6)
	f.instance(front)
	var r := Kit.new()
	for x: float in [-0.45, 0.45]:
		r.bx(dark, Vector3(x, 1.0, 1.5), Vector3(0.2, 0.45, 2.9), 0.05)
	r.extrude(paint, Transform3D.IDENTITY, PackedVector2Array([Vector2(1.0, 1.25), Vector2(1.0, 2.25), Vector2(2.4, 2.3),
		Vector2(3.0, 1.95), Vector2(3.0, 1.25)]), 1.65)
	for side: float in [-1.0, 1.0]:
		for i in 7:
			r.bx(Mats.black(), Vector3(side * 0.835, 1.45 + i * 0.09, 2.05), Vector3(0.02, 0.035, 0.9))
		r.bx(paint, Vector3(side * 1.15, 1.55, lr), Vector3(0.55, 0.09, 1.7), 0.04)
	r.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0.55, 2.75, 1.7)), 0.085, 1.0, 12)
	r.instance(rear)
	_cab(rear, Vector3(0, 1.75, 0.2), Vector3(1.35, 1.75, 1.3), paint)
	_lights(rear, Vector3(0, 1.75, 0.2), 1.75, 20.0)
	_blade_nodes(front)
	_moldboard(paint)
	var c := Kit.new()
	c.bx(dark, Vector3(0, 0.9, 0.52), Vector3(1.7, 0.14, 0.18), 0.04)
	c.instance(blade_yaw)
	for side: float in [-1.0, 1.0]:
		_hydraulic(_anchor(front, Vector3(side * 0.55, 2.05, blade_z - 0.2)), _anchor(blade_lift, Vector3(side * 0.75, 0.95, 0.55)), 0.08, 0.75)


func _rotor() -> void:
	var paint := _paint_kind()
	var dark := Mats.paint_dark()
	var steel := Mats.steel()
	_axles(dark, wheel_r)
	var f := Kit.new()
	f.bx(dark, Vector3(0, 0.9, -1.2), Vector3(0.9, 0.4, 2.2), 0.06)
	f.extrude(paint, Transform3D.IDENTITY, PackedVector2Array([Vector2(-0.3, 1.1), Vector2(-0.3, 1.95),
		Vector2(-1.6, 1.85), Vector2(-1.95, 1.55), Vector2(-1.95, 1.1)]), 1.25)
	for side: float in [-1.0, 1.0]:
		f.bx(dark, Vector3(side * 0.98, 1.45, -lf), Vector3(0.52, 0.08, 1.45), 0.03)
		for i in 5:
			f.bx(Mats.black(), Vector3(side * 0.635, 1.3 + i * 0.1, -1.0), Vector3(0.02, 0.035, 0.8))
	f.instance(front)
	var r := Kit.new()
	r.bx(dark, Vector3(0, 0.9, 1.35), Vector3(1.0, 0.4, 2.5), 0.06)
	r.bx(paint, Vector3(0, 1.45, 2.0), Vector3(1.6, 0.75, 1.15), 0.14)
	for i in 8:
		r.bx(paint if i % 2 == 0 else Mats.black(), Vector3(-0.7 + i * 0.2, 1.12, 2.585), Vector3(0.19, 0.15, 0.015))
	for side: float in [-1.0, 1.0]:
		r.bx(dark, Vector3(side * 0.98, 1.45, lr), Vector3(0.52, 0.08, 1.45), 0.03)
	r.cylinder(steel, Transform3D(Basis.IDENTITY, Vector3(0.55, 2.2, 1.7)), 0.08, 0.9, 12)
	r.instance(rear)
	_cab(rear, Vector3(0, 1.3, 0.9), Vector3(1.35, 1.75, 1.2), paint)
	_lights(rear, Vector3(0, 1.3, 0.9), 1.75, 16.0)
	# Шнекороторная голова: кожух, шнек и поворотный желоб
	_blade_nodes(front)
	var head := Kit.new()
	var w := blade_w
	head.bx(paint, Vector3(0, 0.6, 0.55), Vector3(w, 1.05, 0.12), 0.03)
	head.bx(paint, Vector3(0, 1.12, 0.32), Vector3(w, 0.09, 0.55), 0.03)
	for side: float in [-1.0, 1.0]:
		head.extrude(dark, Transform3D(Basis.IDENTITY, Vector3(side * (w * 0.5 - 0.03), 0, 0)), PackedVector2Array([
			Vector2(-0.02, 0.0), Vector2(0.62, 0.0), Vector2(0.62, 1.15), Vector2(0.12, 1.15), Vector2(-0.02, 0.45)]), 0.06)
	head.bx(Mats.edge_steel(), Vector3(0, 0.03, 0.1), Vector3(w, 0.05, 0.22), 0.012)
	head.cylinder(paint, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, 0.8, 0.72)), 0.55, 0.35, 20)
	head.cylinder(dark, Transform3D(Basis.IDENTITY, Vector3(0, 1.36, 0.6)), 0.24, 0.25, 16)
	head.instance(blade_yaw)
	rotor_spin = Node3D.new()
	rotor_spin.position = Vector3(0, 0.46, 0.27)
	blade_yaw.add_child(rotor_spin)
	var auger := Kit.new()
	auger.cylinder(steel, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3.ZERO), 0.07, w - 0.12, 10)
	var helix: Array = []
	for i in 97:
		var x := lerpf(-w * 0.5 + 0.08, w * 0.5 - 0.08, i / 96.0)
		var a := absf(x) * 9.0
		helix.append(Vector3(x, cos(a) * 0.3, sin(a) * 0.3))
	auger.tube(Mats.edge_steel(), helix, 0.045, 5)
	for i in 10:
		var x := lerpf(-w * 0.45, w * 0.45, i / 9.0)
		var a := absf(x) * 9.0
		auger.rod(steel, Vector3(x, 0, 0), Vector3(x, cos(a) * 0.3, sin(a) * 0.3), 0.025, 6)
	auger.instance(rotor_spin)
	chute = Node3D.new()
	chute.position = Vector3(0, 1.45, 0.6)
	blade_yaw.add_child(chute)
	var ch := Kit.new()
	ch.tube(paint, [Vector3(0, 0, 0), Vector3(0, 0.5, 0.0), Vector3(0, 0.82, -0.2), Vector3(0, 0.88, -0.55)], 0.2, 10)
	ch.bx(paint, Vector3(0, 0.82, -0.66), Vector3(0.36, 0.05, 0.24), 0.02, Vector3(-0.35, 0, 0))
	ch.instance(chute)
