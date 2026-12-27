extends RefCounted
## Горные берёзы, ели, кустарник и валуны. Несколько вариантов каждого, размещение по условиям рельефа.

const Geo = preload("res://scripts/fjord/geo.gd")
const Kit = preload("res://scripts/core/mesh_kit.gd")
const Mats = preload("res://scripts/core/materials.gd")
const CELL := 96.0

static var _meshes: Dictionary = {}
static var _placed: Dictionary = {}


static func _birch(seed_value: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var k := Kit.new()
	var bark := Mats.worn("fj_birch", Color(0.52, 0.5, 0.47), 0.95, 0.0, 2.2)
	var twig := Mats.std("fj_twig", Color(0.12, 0.075, 0.065), 1.0)
	var stems := 1 + rng.randi() % 3
	for s in stems:
		var base := Vector3(rng.randf_range(-0.25, 0.25), -0.4, rng.randf_range(-0.25, 0.25)) if s > 0 else Vector3(0, -0.4, 0)
		var height := rng.randf_range(3.6, 6.4) * (1.0 if s == 0 else 0.75)
		var p := base
		var trunk: Array = [p]
		for i in 4:
			p += Vector3(rng.randf_range(-0.3, 0.3), height / 4.0, rng.randf_range(-0.3, 0.3))
			trunk.append(p)
		for i in 4:
			var a: Vector3 = trunk[i]
			var b: Vector3 = trunk[i + 1]
			k.cylinder(bark, Kit.along(a, b), 0.11 * (1.0 - i * 0.2), a.distance_to(b) * 1.04, 6, 0.11 * (0.8 - i * 0.2), false)
		for i in range(1, 5):
			for n in 4:
				var from: Vector3 = (trunk[i] as Vector3).lerp(trunk[i - 1], rng.randf())
				var ang := rng.randf() * TAU
				var len := rng.randf_range(0.6, 1.6) * (1.0 - i * 0.08)
				var to := from + Vector3(cos(ang), rng.randf_range(0.45, 1.3), sin(ang)).normalized() * len
				k.cylinder(twig, Kit.along(from, to), 0.035, len, 4, 0.012, false)
				for t in 6:
					var q := from.lerp(to, rng.randf_range(0.3, 1.0))
					var a2 := rng.randf() * TAU
					var e := q + Vector3(cos(a2), rng.randf_range(0.2, 1.2), sin(a2)).normalized() * rng.randf_range(0.25, 0.7)
					k.cylinder(twig, Kit.along(q, e), 0.011, q.distance_to(e), 3, 0.004, false)
	return k.commit()


static func _spruce(seed_value: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var k := Kit.new()
	var needle := Mats.std("fj_needle", Color(0.022, 0.06, 0.045), 1.0)
	var needle2 := Mats.std("fj_needle2", Color(0.04, 0.085, 0.06), 1.0)
	var frost := Mats.std("fj_frost", Color(0.7, 0.75, 0.84), 0.95)
	var height := rng.randf_range(5.5, 9.0)
	k.cylinder(Mats.std("fj_trunk", Color(0.09, 0.055, 0.035), 1.0), Transform3D(Basis.IDENTITY, Vector3(0, height * 0.4, 0)), 0.17, height * 0.85 + 0.8, 7, 0.05, false)
	var tiers := int(height * 2.1)
	for t in tiers:
		var f := float(t) / tiers
		var y := 0.75 + f * (height - 1.0)
		var reach := (1.0 - f * 0.9) * height * 0.25 + 0.18
		var count := 7
		var turn := rng.randf() * TAU
		for i in count:
			var a := turn + TAU * i / count + rng.randf_range(-0.25, 0.25)
			var r := reach * rng.randf_range(0.7, 1.15)
			var out := Vector3(cos(a), 0, sin(a))
			var side := Vector3(-out.z, 0, out.x)
			var root := Vector3(0, y + 0.28, 0)
			var mid := out * r * 0.62 + Vector3(0, y - r * 0.12, 0)
			var tip := out * r + Vector3(0, y - r * 0.34 + rng.randf_range(0.0, 0.14), 0)
			var l := mid + side * r * 0.3 - Vector3(0, 0.1, 0)
			var rr := mid - side * r * 0.3 - Vector3(0, 0.1, 0)
			var mat := needle if (i + t) % 2 == 0 else needle2
			for tri: Array in [[root, l, mid], [root, mid, rr], [l, tip, mid], [mid, tip, rr]]:
				k.flat(mat, tri, Vector3.UP + out * 0.3)
				k.flat(needle, tri, Vector3.DOWN)
			if rng.randf() < 0.72:
				var up := Vector3(0, 0.055, 0)
				k.flat(frost, [root.lerp(mid, 0.45) + up, l.lerp(mid, 0.45) + up, tip.lerp(mid, 0.3) + up], Vector3.UP + out * 0.3)
				k.flat(frost, [root.lerp(mid, 0.45) + up, tip.lerp(mid, 0.3) + up, rr.lerp(mid, 0.45) + up], Vector3.UP + out * 0.3)
	k.cylinder(needle, Transform3D(Basis.IDENTITY, Vector3(0, height + 0.05, 0)), 0.16, 0.8, 6, 0.0, false)
	return k.commit()


static func _shrub(seed_value: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var k := Kit.new()
	var twig := Mats.std("fj_shrub", Color(0.11, 0.06, 0.038), 1.0)
	for i in 26:
		var a := rng.randf() * TAU
		var base := Vector3(rng.randf_range(-0.3, 0.3), -0.2, rng.randf_range(-0.3, 0.3))
		var tip := base + Vector3(cos(a) * 0.5, rng.randf_range(0.45, 1.25), sin(a) * 0.5)
		k.cylinder(twig, Kit.along(base, tip), 0.018, base.distance_to(tip), 3, 0.004, false)
		var mid := base.lerp(tip, 0.55)
		var e := mid + Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0.1, 0.4), rng.randf_range(-0.4, 0.4))
		k.cylinder(twig, Kit.along(mid, e), 0.008, mid.distance_to(e), 3, 0.002, false)
	return k.commit()


## Валун: икосаэдр с разбиением и шумом, сверху снежная шапка.
static func _boulder(seed_value: int) -> ArrayMesh:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = 0.9
	var t := (1.0 + sqrt(5.0)) / 2.0
	var v: Array[Vector3] = []
	for p: Vector3 in [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
			Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]:
		v.append(p.normalized())
	var faces: Array = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	var tris: Array = []
	for f: Array in faces:
		tris.append([v[f[0]], v[f[1]], v[f[2]]])
	for pass_i in 2:
		var next: Array = []
		for tri: Array in tris:
			var a: Vector3 = tri[0]
			var b: Vector3 = tri[1]
			var c: Vector3 = tri[2]
			var ab := (a + b).normalized()
			var bc := (b + c).normalized()
			var ca := (c + a).normalized()
			next.append_array([[a, ab, ca], [ab, b, bc], [ca, bc, c], [ab, bc, ca]])
		tris = next
	var shape := func(p: Vector3) -> Vector3:
		var r := 1.0 + noise.get_noise_3dv(p * 1.1) * 0.55 + noise.get_noise_3dv(p * 3.0) * 0.18
		return Vector3(p.x, p.y * 0.62, p.z) * r
	var k := Kit.new()
	var smooth_n := {}
	for tri: Array in tris:
		var a: Vector3 = shape.call(tri[0])
		var b: Vector3 = shape.call(tri[1])
		var c: Vector3 = shape.call(tri[2])
		var n := (b - a).cross(c - a).normalized()
		if n.dot(a + b + c) < 0.0:
			n = -n
		for corner: Vector3 in tri:
			smooth_n[corner.snapped(Vector3.ONE * 0.001)] = smooth_n.get(corner.snapped(Vector3.ONE * 0.001), Vector3.ZERO) + n
	var rock := ShaderMaterial.new()
	rock.shader = load("res://shaders/rock.gdshader")
	for tri: Array in tris:
		var normals: Array = []
		for corner: Vector3 in tri:
			normals.append((smooth_n[corner.snapped(Vector3.ONE * 0.001)] as Vector3).normalized())
		k.tri(rock, shape.call(tri[0]), shape.call(tri[1]), shape.call(tri[2]), normals[0], normals[1], normals[2])
	return k.commit()


static func build(parent: Node3D, geo: Geo, blocked: Array) -> void:
	if _meshes.is_empty():
		_meshes = {"birch": [_birch(1), _birch(2), _birch(3), _birch(4), _birch(5)],
			"spruce": [_spruce(11), _spruce(12), _spruce(13), _spruce(14)],
			"shrub": [_shrub(21), _shrub(22)],
			"rock": [_boulder(31), _boulder(32), _boulder(33), _boulder(34)]}
	if _placed.is_empty():
		_scatter(geo, blocked)
	for key: Array in _placed:
		var list: Array = _placed[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _meshes[key[0]][key[1]]
		mm.instance_count = list.size()
		var origin := Vector3((key[2] + 0.5) * CELL, 0, (key[3] + 0.5) * CELL)
		for i in list.size():
			var xf: Transform3D = list[i]
			xf.origin -= origin
			mm.set_instance_transform(i, xf)
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.position = origin
		node.visibility_range_end = {"birch": 430.0, "spruce": 650.0, "shrub": 150.0, "rock": 520.0}[key[0]]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if key[0] == "shrub" else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		parent.add_child(node)


static func _add(kind: String, variant: int, at: Vector3, scale: Vector3, yaw: float, tilt := 0.0) -> void:
	var key := [kind, variant, floori(at.x / CELL), floori(at.z / CELL)]
	if not _placed.has(key):
		_placed[key] = []
	_placed[key].append(Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt) * Basis.from_scale(scale), at))


static func _free(blocked: Array, p: Vector2, margin: float) -> bool:
	for b: Array in blocked:
		if p.distance_to(b[0]) < maxf(b[1], b[2]) + margin:
			return false
	return true


static func _scatter(geo: Geo, blocked: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2024
	var forest := FastNoiseLite.new()
	forest.seed = 9
	forest.frequency = 0.011
	# лес: шаг 5 м с разбросом
	var z := -630.0
	while z < 180.0:
		var x := -690.0
		while x < 690.0:
			var p := Vector2(x + rng.randf_range(-2.4, 2.4), z + rng.randf_range(-2.4, 2.4))
			x += 5.2
			var e := geo.edge_at(p.x, p.y)
			if e < 6.0:
				continue
			var y := geo.ground(p.x, p.y)
			if y < 1.6 or y > 125.0:
				continue
			var n := forest.get_noise_2d(p.x, p.y)
			var village := Vector2(p.x - 25.0, (p.y - 45.0) * 1.5).length() < 190.0
			var chance := smoothstep(-0.12, 0.3, n) * 0.85
			if village:
				chance = 0.05
			chance *= 1.0 - smoothstep(75.0, 125.0, y)
			# вдали от дорог лес реже: его всё равно видно только силуэтом
			if e > 70.0:
				chance *= 0.45
			if rng.randf() > chance or not _free(blocked, p, 2.5):
				continue
			var slope := absf(geo.ground(p.x + 1.5, p.y) - y) + absf(geo.ground(p.x, p.y + 1.5) - y)
			if slope > 2.2:
				continue
			var at := Vector3(p.x, y, p.y)
			var spruce := y < 45.0 and forest.get_noise_2d(p.x * 1.7 + 300.0, p.y * 1.7) > 0.12
			var s := rng.randf_range(0.65, 1.2) * (1.0 - smoothstep(50.0, 120.0, y) * 0.45)
			if spruce and not village:
				_add("spruce", rng.randi() % 4, at, Vector3.ONE * s, rng.randf() * TAU)
			else:
				_add("birch", rng.randi() % 5, at, Vector3(s, s * rng.randf_range(0.85, 1.15), s), rng.randf() * TAU)
		z += 5.2
	# кустарник и камни у дорог
	for r in geo.roads.size():
		var s := 0.0
		while s < geo.length(r):
			s += rng.randf_range(1.4, 4.5)
			var side := -1.0 if rng.randf() < 0.5 else 1.0
			var p := geo.at(r, s, side * rng.randf_range(8.0, 19.0))
			if geo.edge_at(p.x, p.y) < 4.6 or not _free(blocked, p, 1.0):
				continue
			var y := geo.ground(p.x, p.y)
			if y < 1.2:
				continue
			var steep := absf(geo.ground(p.x + 1.0, p.y) - y) + absf(geo.ground(p.x, p.y + 1.0) - y)
			if steep > 0.8:
				var rs := rng.randf_range(0.5, 1.7)
				_add("rock", rng.randi() % 4, Vector3(p.x, y, p.y), Vector3(rs, rs * rng.randf_range(0.6, 1.3), rs), rng.randf() * TAU, rng.randf_range(-0.3, 0.3))
			elif rng.randf() < 0.6:
				_add("shrub", rng.randi() % 2, Vector3(p.x, y, p.y), Vector3.ONE * rng.randf_range(0.6, 1.2), rng.randf() * TAU)
	# скалистый берег: валуны разных размеров у уреза воды
	var bx := -640.0
	while bx < 640.0:
		bx += rng.randf_range(0.55, 1.5)
		var cz := geo.coast_z(bx)
		if bx > Geo.QUAY.position.x - 2.0 and bx < Geo.QUAY.end.x + 2.0:
			continue
		for i in 3:
			var p := Vector2(bx + rng.randf_range(-1.0, 1.0), cz - rng.randf_range(-6.0, 8.0) + rng.randf_range(-3.0, 3.0))
			if geo.edge_at(p.x, p.y) < 5.0 or not _free(blocked, p, 0.8):
				continue
			var y := geo.ground(p.x, p.y)
			if y < -1.2 or y > 4.0:
				continue
			var s := pow(rng.randf(), 2.2) * 1.8 + 0.35
			_add("rock", rng.randi() % 4, Vector3(p.x, maxf(y, -0.3) + s * 0.1, p.y), Vector3(s, s * rng.randf_range(0.6, 1.1), s), rng.randf() * TAU, rng.randf_range(-0.25, 0.25))
	# волнорез у гавани
	for i in 260:
		var t := rng.randf()
		var a := Vector2(74.0, 127.0)
		var b := Vector2(88.0, 176.0)
		var c := Vector2(58.0, 196.0)
		var p := a.lerp(b, t * 2.0) if t < 0.5 else b.lerp(c, t * 2.0 - 1.0)
		p += Vector2(rng.randf_range(-2.6, 2.6), rng.randf_range(-2.0, 2.0))
		var s := rng.randf_range(0.8, 1.7)
		_add("rock", rng.randi() % 4, Vector3(p.x, rng.randf_range(-0.2, 1.0), p.y), Vector3.ONE * s, rng.randf() * TAU, rng.randf_range(-0.4, 0.4))
