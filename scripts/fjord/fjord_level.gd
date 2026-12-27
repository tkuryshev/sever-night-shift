extends "res://scripts/game/level.gd"
## Карта «Нордвик»: сборка рельефа, посёлка, порта, дорожного оборудования и света.

const Geo = preload("res://scripts/fjord/geo.gd")
const Terrain = preload("res://scripts/fjord/terrain.gd")
const Vegetation = preload("res://scripts/fjord/vegetation.gd")
const Architecture = preload("res://scripts/fjord/architecture.gd")
const FjordSky = preload("res://shaders/fjord_sky.gdshader")
const BUCKET := 32.0
const POOL := 14

var geo: Geo
var arch: Architecture
var stake_points: Array = []
var stake_heights := PackedFloat32Array()
var _stake_mm: MultiMesh
var _buckets := {}
var _bucket := Vector2i(999, 999)
var _local: Array[Vector3] = []
var _pool: Array[OmniLight3D] = []
var _pool_timer := 0.0


func build(contract: Dictionary) -> void:
	_rng.seed = 77
	_noise.seed = 77
	geo = Geo.shared()
	_sky(contract)
	geo.lots.clear()
	arch = Architecture.new()
	arch.parent = self
	arch.geo = geo
	arch.rng.seed = 4711
	_landmarks()
	_village()
	_coast_buildings()
	_road_furniture()
	_parked_cars()
	arch.finish()
	Terrain.build(self, geo)
	_driveways()
	_guardrails()
	_snow_poles()
	_far_roads()
	Vegetation.build(self, geo, _blocked())
	for c: Vector3 in arch.circles:
		var key := Vector2i(floori(c.x / BUCKET), floori(c.y / BUCKET))
		if not _buckets.has(key):
			_buckets[key] = []
		_buckets[key].append(c)
	for i in POOL:
		var lamp := OmniLight3D.new()
		lamp.light_color = Color(1.0, 0.72, 0.42)
		lamp.light_energy = 2.4
		lamp.omni_range = 14.0
		lamp.omni_attenuation = 1.3
		lamp.visible = false
		add_child(lamp)
		_pool.append(lamp)
	_zones(contract)


func circles_near(p: Vector2) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var c := Vector2i(floori(p.x / BUCKET), floori(p.y / BUCKET))
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			for o: Vector3 in _buckets.get(c + Vector2i(dx, dy), []):
				out.append(o)
	return out


## Держит рядом с машиной только близкие препятствия и самые нужные источники света.
func follow(p: Vector2, camera: Vector3, dt: float) -> void:
	var key := Vector2i(floori(p.x / BUCKET), floori(p.y / BUCKET))
	if key != _bucket:
		_bucket = key
		circles.assign(circles_near(p))
		view_boxes.clear()
		for box in arch.view_boxes:
			if Vector2(box.get_center().x, box.get_center().z).distance_to(p) < 45.0:
				view_boxes.append(box)
	_pool_timer -= dt
	if _pool_timer > 0.0:
		return
	_pool_timer = 0.3
	var focus := Vector3(p.x, camera.y * 0.3, p.y).lerp(camera, 0.3)
	var order: Array = []
	for at: Vector3 in arch.lamps:
		var d := at.distance_squared_to(focus)
		if d < 150.0 * 150.0:
			order.append([d, at])
	order.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in POOL:
		_pool[i].visible = i < order.size()
		if i < order.size():
			_pool[i].position = order[i][1]


func _sky(contract: Dictionary) -> void:
	var night: bool = contract["light"] == "night"
	var world := WorldEnvironment.new()
	environment = Environment.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = FjordSky
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.background_energy_multiplier = 0.55 if night else 1.0
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.3, 0.4, 0.66) if night else Color(0.45, 0.55, 0.8)
	environment.ambient_light_energy = 0.8 if night else 0.72
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 1.35
	environment.glow_enabled = true
	environment.glow_intensity = 0.55
	environment.glow_bloom = 0.04
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.16, 0.2, 0.32) if night else Color(0.36, 0.4, 0.56)
	environment.fog_density = 0.0012 if night else 0.00075
	environment.fog_sky_affect = 0.0
	world.environment = environment
	add_child(world)
	sun = DirectionalLight3D.new()
	# низкий розовый свет от зари на юго-западе
	sun.basis = Basis.looking_at(-Vector3(-0.55, 0.3, 0.78).normalized(), Vector3.UP)
	sun.light_color = Color(0.55, 0.66, 1.0) if night else Color(1.0, 0.74, 0.62)
	sun.light_energy = 0.3 if night else 0.62
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.shadow_bias = 0.08
	sun.shadow_normal_bias = 2.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 70.0
	add_child(sun)


func _y(p: Vector2) -> float:
	return geo.drive_height(p.x, p.y)


func _landmarks() -> void:
	arch.church(Vector2(125.0, -47.0), 0.0, geo.ground(125.0, -40.0) + 0.1)
	arch.hall(Vector2(36.0, 112.0), -PI * 0.5, 16.0, 10.0, "grey", 3.5, "NORDVIK FISKEMOTTAK")
	arch.hall(Vector2(-40.0, 75.0), 0.0, 16.0, 9.0, "sage", _y(Vector2(-40.0, 82.0)), "NÆRBUTIKKEN", true)
	arch.hall(Vector2(-78.0, 27.0), 0.0, 15.0, 9.0, "ochre", geo.ground(-78.0, 27.0) + 0.2, "SAMFUNNSHUSET", true)
	arch.quay()
	arch.quay_props()
	arch.bus_shelter(Vector2(-80.5, 85.0), 3.55)
	# гавань
	arch.rorbu(Vector2(-57.0, 135.0), 0.05, "red")
	arch.rorbu(Vector2(-69.0, 134.0), -0.04, "red")
	arch.rorbu(Vector2(-81.5, 133.0), 0.02, "ochre")
	arch.rorbu(Vector2(-96.0, 132.0), 0.1, "red")
	arch.rorbu(Vector2(63.0, 131.0), 0.28, "white", 2.9)
	arch.boat(Vector2(-24.0, 141.5), PI * 0.5, "white", 10.0)
	arch.boat(Vector2(-6.0, 140.0), -PI * 0.5, "blue", 8.5)
	arch.boat(Vector2(14.0, 142.0), PI * 0.52, "rust", 11.5)
	arch.boat(Vector2(34.0, 148.0), 0.5, "red", 8.0)
	arch.boat(Vector2(-44.0, 156.0), 2.4, "green", 7.5)
	arch.boat(Vector2(52.0, 176.0), 0.2, "white", 9.0)
	arch.street_lamp(Vector2(59.0, 194.0), Vector2(0, -1), 1.6, false)
	arch.fish_rack(Vector2(-176.0, 110.0), 0.12, 4, geo.ground(-176.0, 110.0))
	arch.fish_rack(Vector2(-201.0, 111.0), -0.15, 3, geo.ground(-201.0, 111.0))
	arch.fish_rack(Vector2(120.0, 118.0), 0.05, 3, geo.ground(120.0, 118.0))


func _fits(p: Vector2, r: float) -> bool:
	for i in 8:
		var q := p + Vector2.from_angle(TAU * i / 8.0) * r
		if geo.edge_at(q.x, q.y) < 2.4:
			return false
	for f: Array in arch.footprints:
		if p.distance_to(f[0]) < r + maxf(f[1], f[2]) + 1.6:
			return false
	for pad: Array in Geo.PADS:
		if (pad[0] as Rect2).grow(r + 1.0).has_point(p):
			return false
	if Rect2(108, -58, 36, 30).grow(r).has_point(p) or Rect2(-88, 77, 16, 8).grow(r).has_point(p):
		return false
	return geo.ground(p.x, p.y) > 1.6 and geo.coast_z(p.x) - p.y > 11.0


func _village() -> void:
	var colors := ["white", "red", "white", "ochre", "red", "blue", "white", "grey", "red", "sage", "green", "ochre"]
	var next := 0
	for street: Array in [[0, -128.0, 182.0], [2, 6.0, 1000.0], [3, 0.0, 1000.0]]:
		var r: int = street[0]
		var s := 0.0
		var end := geo.length(r)
		if r == 0:
			s = geo.station(0, street[1], 92.0)
			end = geo.station(0, street[2], 112.0)
		s += 6.0
		while s < end - 6.0:
			for side: int in [-1, 1]:
				var w := arch.rng.randf_range(7.0, 10.5)
				var d := arch.rng.randf_range(6.0, 7.8)
				var half: float = geo.roads[r]["half"]
				var off := half + d * 0.5 + arch.rng.randf_range(4.6, 8.5) + (2.0 if r == 0 and side < 0 else 0.0)
				var at_s := s + arch.rng.randf_range(-3.0, 3.0)
				var p := geo.at(r, at_s, side * off)
				var rad := maxf(w, d) * 0.55
				if not _fits(p, rad):
					continue
				var road_point := geo.at(r, at_s)
				var face := (road_point - p).normalized()
				var yaw := atan2(face.x, face.y) + arch.rng.randf_range(-0.12, 0.12)
				var kind: int = [0, 0, 1, 1, 0, 2][arch.rng.randi() % 6]
				var y := (geo.ground(p.x, p.y) + geo.ground(p.x + face.x * d, p.y + face.y * d)) * 0.5
				arch.house(p, yaw, w, d, kind, colors[next % colors.size()], y)
				arch.drives.append([p + face * (d * 0.5 + 2.6), geo.at(r, at_s, side * (half - 0.2))])
				next += 1
				# гараж рядом с частью домов
				if arch.rng.randf() < 0.5:
					var along := Vector2(face.y, -face.x) * (1.0 if arch.rng.randf() < 0.5 else -1.0)
					var g := p + along * (w * 0.5 + 4.2)
					if _fits(g, 3.0):
						arch.garage(g, atan2(face.x, face.y), ["red", "grey", "white", "tar"][arch.rng.randi() % 4], geo.ground(g.x, g.y))
						arch.drives.append([g + face * 3.0, geo.at(r, at_s, side * (half - 0.2)) + (g - p)])
			s += arch.rng.randf_range(17.0, 23.0)
	# второй ряд домов выше по склону
	for i in 90:
		var p := Vector2(arch.rng.randf_range(-118.0, 215.0), arch.rng.randf_range(-58.0, 75.0))
		if geo.edge_at(p.x, p.y) > 22.0 or geo.edge_at(p.x, p.y) < 9.0 or not _fits(p, 6.0):
			continue
		var kind := arch.rng.randi() % 2
		arch.house(p, arch.rng.randf_range(-0.35, 0.35), arch.rng.randf_range(6.5, 9.0), arch.rng.randf_range(5.5, 7.0), kind,
			colors[next % colors.size()], geo.ground(p.x, p.y + 2.5))
		next += 1


func _coast_buildings() -> void:
	for n: Array in [[-430.0, "red", 0.1], [-417.0, "tar", -0.05], [-255.0, "red", 0.0], [-243.0, "ochre", 0.12], [-232.0, "red", -0.1],
			[-128.0, "tar", 0.05], [-116.0, "red", 0.0], [96.0, "red", -0.1], [180.0, "tar", 0.4], [350.0, "red", 0.2]]:
		var x: float = n[0]
		var z := geo.coast_z(x) - 5.5
		if geo.edge_at(x, z) > 7.0:
			arch.naust(Vector2(x, z), n[2], n[1])
	# хутора вдоль трассы и дачи под перевалом
	for h: Array in [[-505.0, 70.0, 0.35, "white", 1], [-488.0, 62.0, 0.2, "red", 0], [-250.0, 72.0, 0.1, "red", 1],
			[-226.0, 68.0, -0.2, "white", 0], [315.0, 112.0, -0.25, "ochre", 1], [352.0, 92.0, -0.4, "red", 0],
			[-462.0, -128.0, 1.3, "tar", 0], [-60.0, -470.0, 1.1, "red", 0], [34.0, -520.0, -1.2, "tar", 2]]:
		var p := Vector2(h[0], h[1])
		if geo.edge_at(p.x, p.y) < 7.0:
			continue
		var yaw: float = h[2]
		arch.house(p, yaw, 8.4, 6.4, h[4], h[3], geo.ground(p.x, p.y + 1.5))


func _road_furniture() -> void:
	# уличные фонари в посёлке
	for street: Array in [[0, -150.0, 190.0, 1.0, 29.0], [2, 0.0, 0.0, -1.0, 31.0], [3, 0.0, 0.0, 1.0, 33.0]]:
		var r: int = street[0]
		var s := 9.0
		var end := geo.length(r) - 6.0
		if r == 0:
			s = geo.station(0, street[1], 91.0)
			end = geo.station(0, street[2], 112.0)
		var side: float = street[3]
		while s < end:
			var half: float = geo.roads[r]["half"]
			var p := geo.at(r, s, side * (half + 1.3))
			if not Geo.QUAY.grow(1.0).has_point(p):
				arch.street_lamp(p, (geo.at(r, s) - p).normalized(), _y(p))
			s += street[4]
	for p: Vector2 in [Vector2(-308.0, 134.0), Vector2(-14.0, -540.0), Vector2(14.0, -566.0), Vector2(110.0, -30.0), Vector2(-86.0, 83.0)]:
		arch.street_lamp(p, Vector2(0.3, -1).normalized(), _y(p))
	for x: float in [-420.0, -230.0, 300.0]:
		var s := geo.station(0, x, 110.0)
		arch.street_lamp(geo.at(0, s, -5.0), geo.right(0, int(s)), _y(geo.at(0, s, -5.0)))
	# шевроны и фонари на серпантине
	var s := 40.0
	var lamp_wait := 0.0
	while s < geo.length(1) - 20.0:
		var i := int(s)
		var a := geo.dir(1, i - 6)
		var b := geo.dir(1, i + 6)
		var turn := a.angle_to(b)
		if absf(turn) > 0.28:
			var side := -signf(turn)
			var half: float = geo.roads[1]["half_at"][i]
			var p := geo.at(1, s, side * (half + 1.3))
			arch.chevron(p, -geo.dir(1, i), side > 0.0, _y(p))
			lamp_wait -= 5.0
			if lamp_wait <= 0.0:
				var q := geo.at(1, s, -side * (half + 1.6))
				arch.street_lamp(q, (geo.at(1, s) - q).normalized(), _y(q))
				lamp_wait = 45.0
		s += 5.0
	# указатели
	var signs := [[0, -168.0, 92.0, "Nordvik", 1, 1], [0, 205.0, 128.0, "Nordvik", -1, 1], [0, -292.0, 118.0, "Skarvskardet 1,2 km  ↑", 1, 0],
		[0, -52.0, 93.0, "Fiskehavna →", 1, 0], [0, 62.0, 93.0, "Kirke  Skole ↑", 1, 0], [1, -8.0, -498.0, "Skarvskardet 94 moh.", 1, 0],
		[1, -400.0, -122.0, "Svingete vei 1 km", 1, 2], [0, -345.0, 125.0, "Nordvik 0,2", 1, 0]]
	for g: Array in signs:
		var r: int = g[0]
		var st := geo.station(r, g[1], g[2])
		var half: float = geo.roads[r]["half_at"][int(st)]
		var way: float = g[4]
		var p := geo.at(r, st, way * (half + 2.9 if r == 0 and way < 0 else half + 1.9))
		arch.road_sign(p, -geo.dir(r, int(st)) * way, g[3], _y(p), g[5])
	# линия электропередачи вдоль дороги за посёлком
	for run: Array in [[0, -560.0, 80.0, -160.0, 92.0], [0, 200.0, 125.0, 420.0, 104.0]]:
		var pts: Array = []
		var from := geo.station(0, run[1], run[2])
		var to := geo.station(0, run[3], run[4])
		var st := from
		while st < to:
			var p := geo.at(0, st, -8.5)
			pts.append(Vector3(p.x, geo.ground(p.x, p.y), p.y))
			st += 34.0
		arch.power_line(pts)


func _parked_cars() -> void:
	var list := [[Vector2(112.0, -35.5), PI * 0.5, Color(0.3, 0.05, 0.05)], [Vector2(139.0, -35.5), PI * 0.52, Color(0.45, 0.47, 0.5)],
		[Vector2(-47.0, 83.0), PI * 0.5, Color(0.06, 0.12, 0.25)], [Vector2(-33.0, 83.2), PI * 0.52, Color(0.35, 0.37, 0.4)],
		[Vector2(-24.0, 129.0), PI * 0.5, Color(0.4, 0.22, 0.04)]]
	for i in arch.drives.size():
		if i % 4 == 1:
			var d: Array = arch.drives[i]
			var p: Vector2 = (d[0] as Vector2).lerp(d[1], 0.3)
			var dir: Vector2 = ((d[1] as Vector2) - (d[0] as Vector2)).normalized()
			if geo.edge_at(p.x, p.y) > 3.0:
				list.append([p, atan2(dir.x, dir.y), Color.from_hsv(_rng.randf(), 0.55, _rng.randf_range(0.12, 0.45))])
	for c: Array in list:
		var p: Vector2 = c[0]
		var before := rects.size()
		var boxes := view_boxes.size()
		var shade := snow_rects.size()
		var count := get_child_count()
		_car(p, c[1], c[2])
		(get_child(count) as Node3D).position.y = geo.ground(p.x, p.y) if geo.edge_at(p.x, p.y) > 0.5 else _y(p)
		rects.resize(before)
		view_boxes.resize(boxes)
		snow_rects.resize(shade)
		var axis := Vector2(sin(c[1]), cos(c[1]))
		for k: float in [-1.3, 0.0, 1.3]:
			var q := p + axis * k
			arch.circles.append(Vector3(q.x, q.y, 1.0))
		arch.footprints.append([p, 1.0, 2.2, c[1]])


## Расчищенные подъезды от домов к улице.
func _driveways() -> void:
	var k := Kit.new()
	var packed := Mats.std("fj_drive", Color(0.42, 0.46, 0.55), 0.9)
	var rut := Mats.std("fj_drive_rut", Color(0.22, 0.24, 0.29), 0.85)
	for d: Array in arch.drives:
		var a: Vector2 = d[0]
		var b: Vector2 = d[1]
		if a.distance_to(b) > 24.0:
			continue
		var side := (b - a).normalized().orthogonal()
		var n := int(a.distance_to(b)) + 1
		for i in n:
			var p := a.lerp(b, float(i) / n)
			var q := a.lerp(b, float(i + 1) / n)
			if geo.edge_at(q.x, q.y) < 3.7:
				break
			for strip: Array in [[-1.3, 1.3, packed, 0.05], [-0.85, -0.55, rut, 0.07], [0.55, 0.85, rut, 0.07]]:
				var pts: Array = []
				for v: Vector2 in [p + side * strip[0], p + side * strip[1], q + side * strip[1], q + side * strip[0]]:
					pts.append(Vector3(v.x, geo.ground(v.x, v.y) + strip[3], v.y))
				k.flat(strip[2], pts, Vector3.UP)
	k.instance(self)


func _guardrails() -> void:
	var metal := Mats.std("fj_rail", Color(0.42, 0.45, 0.48), 0.42, 0.75)
	for r in [0, 1]:
		var rail: PackedInt32Array = geo.roads[r]["rail"]
		var p: PackedVector3Array = geo.roads[r]["p"]
		var k := Kit.new()
		var count := 0
		var i := 0
		while i < p.size() - 3:
			if rail[i] != 0 and rail[i + 3] == rail[i]:
				var a := geo.at(r, i, rail[i] * (float(geo.roads[r]["half_at"][i]) + 1.55))
				var b := geo.at(r, i + 3, rail[i] * (float(geo.roads[r]["half_at"][i + 3]) + 1.55))
				var av := Vector3(a.x, p[i].y, a.y)
				var bv := Vector3(b.x, p[i + 3].y, b.y)
				for h: float in [0.62, 0.8]:
					k.box(metal, Kit.along(av + Vector3(0, h, 0), bv + Vector3(0, h, 0)), Vector3(0.07, av.distance_to(bv) + 0.05, 0.07))
				k.bx(metal, av + Vector3(0, 0.3, 0), Vector3(0.1, 1.1, 0.1))
				count += 1
			i += 3
			if count >= 24 or i >= p.size() - 3:
				if count > 0:
					k.instance(self).visibility_range_end = 500.0
				k = Kit.new()
				count = 0


func _snow_poles() -> void:
	stake_points.clear()
	stake_heights.clear()
	for r in [0, 1]:
		var s := 6.0
		while s < geo.length(r):
			for side: int in [-1, 1]:
				var half: float = geo.roads[r]["half_at"][int(s)]
				var p := geo.at(r, s, side * (half + 0.85))
				var village: bool = r == 0 and p.x > -145.0 and p.x < 192.0
				if village or geo.edge_at(p.x, p.y) < 0.5:
					continue
				stake_points.append(p)
				stake_heights.append(_y(p))
			s += 13.0
	var k := Kit.new()
	var orange := Mats.glow("fj_pole_orange", Color(1.0, 0.25, 0.03), 0.55)
	var dark_band := Mats.std("fj_pole_band", Color(0.05, 0.05, 0.05), 0.7)
	var shine := Mats.glow("fj_pole_reflex", Color(0.9, 0.95, 1.0), 0.9)
	k.cylinder(orange, Transform3D(Basis.IDENTITY, Vector3(0, 0.75, 0)), 0.03, 1.7, 6)
	k.cylinder(dark_band, Transform3D(Basis.IDENTITY, Vector3(0, 1.36, 0)), 0.034, 0.16, 6)
	k.cylinder(shine, Transform3D(Basis.IDENTITY, Vector3(0, 1.51, 0)), 0.035, 0.11, 6)
	_stake_mm = MultiMesh.new()
	_stake_mm.transform_format = MultiMesh.TRANSFORM_3D
	_stake_mm.mesh = k.commit()
	_stake_mm.instance_count = stake_points.size()
	var node := MultiMeshInstance3D.new()
	node.multimesh = _stake_mm
	add_child(node)
	set_stakes({})


func set_stakes(down: Dictionary) -> void:
	for i in stake_points.size():
		var p: Vector2 = stake_points[i]
		var b := Basis.from_euler(Vector3(1.45, i * 1.7, 0)) if down.has(i) else Basis.IDENTITY
		_stake_mm.set_instance_transform(i, Transform3D(b, Vector3(p.x, stake_heights[i], p.y)))


func _blocked() -> Array:
	var out := arch.footprints.duplicate()
	for d: Array in arch.drives:
		var a: Vector2 = d[0]
		var b: Vector2 = d[1]
		for i in 6:
			out.append([a.lerp(b, i / 5.0), 1.6, 1.6, 0.0])
	return out


## Контуры заданий: жёлтый - убрать, синий - складывать, зелёный - вернуться, бирюзовый - проезд.
func _zones(contract: Dictionary) -> void:
	zone_lines = Node3D.new()
	add_child(zone_lines)
	var k := Kit.new()
	var amber := Mats.glow("zone_amber", Color(1.0, 0.62, 0.05), 1.0)
	var blue := Mats.glow("zone_blue", Color(0.1, 0.55, 1.0), 0.8)
	var green := Mats.glow("zone_green", Color(0.15, 1.0, 0.4), 0.8)
	for z: Array in contract["zones"]:
		_shape_outline(k, z[1], amber, 0.34)
	for shape: Variant in contract["storage"]:
		_shape_outline(k, shape, blue, 0.36)
	_shape_outline(k, contract["return"], green, 0.42)
	k.instance(zone_lines).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mark := Mats.glow("route_mark", Color(0.3, 1.0, 0.8), 1.3)
	for route: Array in contract["routes"]:
		var last: Vector2 = (route[1] as Array)[-1]
		var m := Kit.new()
		m.cylinder(mark, Transform3D(Basis.IDENTITY, Vector3(last.x, _y(last) + 2.4, last.y)), 0.16, 0.3, 4, 0.0)
		m.cylinder(mark, Transform3D(Basis(Vector3.RIGHT, PI), Vector3(last.x, _y(last) + 1.9, last.y)), 0.16, 0.3, 4, 0.0)
		m.instance(zone_lines)


func _dash(k: Kit, mat: Material, a: Vector2, b: Vector2, lift: float) -> void:
	var length := a.distance_to(b)
	var n := maxi(1, int(length / 1.6))
	for i in n:
		var p := a.lerp(b, (i + 0.1) / n)
		var q := a.lerp(b, (i + 0.6) / n)
		var av := Vector3(p.x, _y(p) + lift, p.y)
		var bv := Vector3(q.x, _y(q) + lift, q.y)
		k.box(mat, Kit.along(av, bv), Vector3(0.05, av.distance_to(bv), 0.05))


func _shape_outline(k: Kit, shape: Variant, mat: Material, lift: float) -> void:
	if shape is Rect2:
		var r: Rect2 = shape
		var c := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
		for i in 4:
			_dash(k, mat, c[i], c[(i + 1) % 4], lift)
		return
	var road: int = shape["road"]
	var s0: float = shape["s0"]
	var s1: float = shape["s1"]
	for lat: float in [shape["lat0"], shape["lat1"]]:
		var s := s0
		while s < s1 - 0.5:
			_dash(k, mat, geo.at(road, s, lat), geo.at(road, minf(s + 4.0, s1), lat), lift)
			s += 4.0
	_dash(k, mat, geo.at(road, s0, shape["lat0"]), geo.at(road, s0, shape["lat1"]), lift)
	_dash(k, mat, geo.at(road, s1, shape["lat0"]), geo.at(road, s1, shape["lat1"]), lift)


## Дальний вид дорог: лёгкие ленты под тайлами снега (вблизи тайлы их закрывают).
func _far_roads() -> void:
	var packed := Mats.std("fj_far_road", Color(0.66, 0.7, 0.8), 0.9)
	var rut := Mats.std("fj_far_rut", Color(0.34, 0.38, 0.47), 0.85)
	for r in geo.roads.size():
		var p: PackedVector3Array = geo.roads[r]["p"]
		var start := 0
		while start < p.size() - 1:
			var k := Kit.new()
			var i := start
			while i < mini(start + 64, p.size() - 1):
				var j := mini(i + 4, p.size() - 1)
				var half: float = geo.roads[r]["half_at"][i]
				for strip: Array in [[-half, half, packed, 0.0], [-2.6, -2.25, rut, 0.006], [-1.15, -0.8, rut, 0.006], [0.8, 1.15, rut, 0.006], [2.25, 2.6, rut, 0.006]]:
					var pts: Array = []
					for c: Array in [[i, strip[0]], [i, strip[1]], [j, strip[1]], [j, strip[0]]]:
						var q := geo.at(r, c[0], c[1])
						pts.append(Vector3(q.x, _y(q) + strip[3], q.y))
					k.flat(strip[2], pts, Vector3.UP)
				i = j
			k.instance(self).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			start += 64
