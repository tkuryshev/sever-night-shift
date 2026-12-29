extends "res://scripts/game/shift.gd"
## Смена на большой карте: окно снега, тайлы, уклоны, свои зоны и проезды.

const Geo = preload("res://scripts/fjord/geo.gd")
const SnowWindow = preload("res://scripts/fjord/snow_window.gd")
const SnowTiles = preload("res://scripts/fjord/snow_tiles.gd")
const FjordLevel = preload("res://scripts/fjord/fjord_level.gd")
const TS := 64
const PLOWED := 0.055      # слой на уже почищенных дорогах вне задания

var geo: Geo
var window: SnowWindow
var start_pos := Vector2.ZERO
var start_heading := 0.0
var return_rect := Rect2()
var zone_tiles: Array[Vector2i] = []
var route_paths: Array = []
var _zone_cursor := 0
var _slow_timer := 0.0

static var _plain := {}        # снег вне заданий одинаков для всех смен
static var _domain := {}       # Vector2i -> [значения кромки 9x9, непроходимые ячейки]


func setup(index: int, shadows := true, vehicle_id := "loader") -> void:
	contract_index = index
	geo = Geo.shared()
	contract = (Contracts.LIST[index] as Dictionary).duplicate(true)
	_resolve()
	level = FjordLevel.new()
	add_child(level)
	level.build(contract)
	window = SnowWindow.new()
	sim = window
	window.setup_window()
	_make_tiles()
	window.move_to(start_pos.x, start_pos.y)
	view = SnowTiles.new()
	add_child(view)
	view.focus = start_pos
	view.setup(window, geo, shadows)
	effects = Effects.new()
	add_child(effects)
	effects.setup(contract["snowfall"])
	set_vehicle(vehicle_id)
	rig = CameraRig.new()
	rig.view_boxes = level.view_boxes
	rig.ground_fn = geo.drive_height
	add_child(rig)
	rig.camera.far = 3600.0
	rig.follow(loader)
	level.set_stakes(loader.stakes_down)
	level.follow(start_pos, rig.camera.position, 1.0)
	_previous_blade = loader.blade_pose()
	_init_progress()
	keep_initial.clear()
	for k: Array in contract["keep"]:
		keep_initial.append(_rect_mass(k[1]))
	keep_added.resize(keep_initial.size())
	keep_added.fill(0.0)
	update_routes(true)


func _heading_of(dir: Vector2) -> float:
	return atan2(-dir.x, -dir.y)


## Переводит точки задания в пробеги по дорогам.
func _resolve() -> void:
	var shapes: Array = []
	for z: Array in contract["zones"]:
		shapes.append(z[1])
	shapes.append_array(contract["storage"])
	for shape: Variant in shapes:
		if shape is Dictionary:
			var r: int = shape["road"]
			var a := geo.station(r, shape["from"].x, shape["from"].y)
			var b := geo.station(r, shape["to"].x, shape["to"].y)
			shape["s0"] = minf(a, b)
			shape["s1"] = maxf(a, b)
	var start: Variant = contract["start"]
	if start is Array:
		var r: int = start[0]
		var s := geo.station(r, start[1].x, start[1].y)
		var way: float = start[2]
		start_pos = geo.at(r, s, start[3])
		var d := geo.dir(r, int(s)) * way
		start_heading = _heading_of(d)
		var c := start_pos - d * 3.0
		return_rect = Rect2(c - Vector2(6, 6), Vector2(12, 12))
	else:
		start_pos = start
		start_heading = contract["heading"]
		return_rect = contract["return"]
	contract["return"] = return_rect
	route_paths.clear()
	for route: Array in contract["routes"]:
		var spec: Array = route[1]
		var path := PackedVector2Array()
		if spec[0] < 0:
			for i in range(1, spec.size()):
				path.append(spec[i])
		else:
			var r: int = spec[0]
			var a := geo.station(r, spec[1].x, spec[1].y)
			var b := geo.station(r, spec[2].x, spec[2].y)
			var lat: float = spec[3] if spec.size() > 3 else 0.0
			var s := a
			while s < b:
				path.append(geo.at(r, s, lat))
				s += 2.0
			path.append(geo.at(r, b, lat))
		route_paths.append([path, 1.1 if spec.size() > 3 else 2.2, 0.9 if spec.size() > 3 else 2.2])
		route[1] = Array(path)
	route_open.clear()
	for i in route_paths.size():
		route_open.append(false)


func _build_domain() -> void:
	var foot: Array = level.arch.footprints
	var lo := SnowWindow.tile_of(-640, -600)
	var hi := SnowWindow.tile_of(460, 190)
	for ty in range(lo.y, hi.y + 1):
		for tx in range(lo.x, hi.x + 1):
			var ox := tx * 8.0
			var oz := ty * 8.0
			var lattice := PackedFloat32Array()
			var near := 1e9
			for j in 9:
				for i in 9:
					var e := geo.edge_at(ox + i, oz + j)
					lattice.append(e)
					near = minf(near, e)
			if near > Geo.MARGIN - 0.1:
				continue
			var blocked := PackedByteArray()
			blocked.resize(TS * TS)
			var center := Vector2(ox + 4.0, oz + 4.0)
			var local: Array = []
			for f: Array in foot:
				if center.distance_to(f[0]) < maxf(f[1], f[2]) + 7.0:
					local.append(f)
			for j in TS:
				var z := (j + 0.5) * 0.125
				var jj := int(z)
				var fz := z - jj
				for i in TS:
					var x := (i + 0.5) * 0.125
					var ii := int(x)
					var fx := x - ii
					var n := jj * 9 + ii
					var e := lerpf(lerpf(lattice[n], lattice[n + 1], fx), lerpf(lattice[n + 9], lattice[n + 10], fx), fz)
					var solid := e > 3.75
					var wx := ox + x
					var wz := oz + z
					if wz > Geo.QUAY.end.y - 0.45 and wx > Geo.QUAY.position.x - 1.0 and wx < Geo.QUAY.end.x + 1.0:
						solid = true
					if not solid:
						for f: Array in local:
							var rel: Vector2 = Vector2(wx, wz) - f[0]
							var yaw: float = f[3]
							if absf(rel.x * cos(yaw) - rel.y * sin(yaw)) < f[1] and absf(rel.x * sin(yaw) + rel.y * cos(yaw)) < f[2]:
								solid = true
								break
					if solid:
						blocked[j * TS + i] = 1
			_domain[Vector2i(tx, ty)] = [lattice, blocked]


## Для дорожной зоны: пробег и смещение в узлах сетки 9x9 тайла.
func _road_lattice(shape: Dictionary, coord: Vector2i) -> Array:
	var r: int = shape["road"]
	var p: PackedVector3Array = geo.roads[r]["p"]
	var i0 := maxi(int(shape["s0"]) - 4, 0)
	var i1 := mini(int(shape["s1"]) + 5, p.size())
	var center := Vector2(coord.x * 8.0 + 4.0, coord.y * 8.0 + 4.0)
	var near := PackedInt32Array()
	for i in range(i0, i1):
		if Vector2(p[i].x, p[i].z).distance_to(center) < 18.0:
			near.append(i)
	if near.is_empty():
		return []
	var ss := PackedFloat32Array()
	var ls := PackedFloat32Array()
	for j in 9:
		for i in 9:
			var q := Vector2(coord.x * 8.0 + i, coord.y * 8.0 + j)
			var best := near[0]
			var bd := 1e9
			for n in near:
				var d := Vector2(p[n].x, p[n].z).distance_squared_to(q)
				if d < bd:
					bd = d
					best = n
			var d := geo.dir(r, best)
			var rel := q - Vector2(p[best].x, p[best].z)
			ss.append(best + rel.dot(d))
			ls.append(rel.dot(Vector2(-d.y, d.x)))
	return [ss, ls]


static func _lattice_value(v: PackedFloat32Array, x: float, z: float) -> float:
	var i := int(x)
	var j := int(z)
	var n := j * 9 + i
	return lerpf(lerpf(v[n], v[n + 1], x - i), lerpf(v[n + 9], v[n + 10], x - i), z - j)


func _make_tiles() -> void:
	if _domain.is_empty():
		_build_domain()
	var noise := FastNoiseLite.new()
	noise.seed = contract["seed"]
	noise.frequency = 0.16
	var depth: float = contract["depth"]
	var zones: Array = contract["zones"]
	# шум в узлах с шагом 0,5 м - быстрее, чем в каждой ячейке
	for coord: Vector2i in _domain:
		var lattice: PackedFloat32Array = _domain[coord][0]
		var blocked: PackedByteArray = _domain[coord][1]
		var ox := coord.x * 8.0
		var oz := coord.y * 8.0
		var rough := PackedFloat32Array()
		for j in 17:
			for i in 17:
				rough.append(noise.get_noise_2d(ox + i * 0.5, oz + j * 0.5) * 0.035)
		var shapes: Array = []
		var rect := Rect2(ox, oz, 8, 8)
		for z: Array in zones:
			if z[1] is Rect2:
				if (z[1] as Rect2).intersects(rect):
					shapes.append([z[1], []])
			else:
				var lat := _road_lattice(z[1], coord)
				if not lat.is_empty():
					shapes.append([z[1], lat])
		if shapes.is_empty() and _plain.has(coord):
			var plain_rho := PackedFloat32Array()
			plain_rho.resize(TS * TS)
			plain_rho.fill(SnowSim.RHO_LOOSE)
			window.add_tile(coord, (_plain[coord] as PackedFloat64Array).duplicate(), plain_rho, blocked, PackedByteArray())
			continue
		var mass := PackedFloat64Array()
		mass.resize(TS * TS)
		var rho := PackedFloat32Array()
		rho.resize(TS * TS)
		rho.fill(SnowSim.RHO_LOOSE)
		var zone := PackedByteArray()
		if not shapes.is_empty():
			zone.resize(TS * TS)
		var area := 0.015625
		for j in TS:
			var z := (j + 0.5) * 0.125
			for i in TS:
				var k := j * TS + i
				if blocked[k] != 0:
					continue
				var x := (i + 0.5) * 0.125
				var e := _lattice_value(lattice, x, z)
				var inside := false
				for s: Array in shapes:
					if s[0] is Rect2:
						inside = (s[0] as Rect2).has_point(Vector2(ox + x, oz + z))
					else:
						var at := _lattice_value(s[1][0], x, z)
						var side := _lattice_value(s[1][1], x, z)
						var d: Dictionary = s[0]
						inside = at >= d["s0"] and at <= d["s1"] and side >= d["lat0"] and side <= d["lat1"]
					if inside:
						break
				var n: float = rough[int(z * 2.0) * 17 + int(x * 2.0)]
				var h: float
				if inside:
					h = depth + n
					zone[k] = 1
				elif e < -0.1:
					h = PLOWED + n * 0.35
				else:
					h = lerpf(PLOWED, 0.21, clampf((e + 0.1) / 0.8, 0.0, 1.0)) + n * 1.6
				mass[k] = maxf(0.0, h) * SnowSim.RHO_LOOSE * area
		if shapes.is_empty():
			_plain[coord] = mass.duplicate()
		window.add_tile(coord, mass, rho, blocked, zone)


# ------------------------------------------------------------ Техника

func set_vehicle(vehicle_id: String) -> void:
	if loader != null:
		remove_child(loader)
		loader.queue_free()
	loader = Loader.create(vehicle_id)
	vehicle = loader.id
	loader.circles = level.circles
	loader.stakes = level.stake_points
	loader.sim = sim
	loader.ground_fn = geo.drive_height
	loader.outside_fn = geo.drive_outside
	add_child(loader)
	_place(start_pos, start_heading)
	_previous_blade = loader.blade_pose()
	if rig != null:
		rig.follow(loader)


func _place(pos: Vector2, yaw: float) -> void:
	level.follow(pos, Vector3(pos.x, 0, pos.y), 1.0)
	window.move_to(pos.x, pos.y)
	loader.place(pos, yaw)


func in_return() -> bool:
	return return_rect.has_point(loader.hinge())


func tick(dt: float, throttle: float, steering: float, blade_turn: float, blade_fine: float) -> void:
	elapsed += dt
	if blade_turn != 0.0:
		if loader.is_rotor():
			loader.chute_angle = clampf(loader.chute_angle + blade_turn * deg_to_rad(60.0) * dt, -deg_to_rad(150.0), deg_to_rad(150.0))
		else:
			loader.blade_angle_target = clampf(loader.blade_angle_target + blade_turn * deg_to_rad(24.0) * dt,
				-loader.max_blade_angle(), loader.max_blade_angle())
	if blade_fine != 0.0:
		loader.blade_target = clampf(loader.blade_target + blade_fine * 0.16 * dt, 0.0, 0.62)
	var t0 := Time.get_ticks_usec()
	var focus := loader.hinge() + Loader.fwd(loader.heading) * 2.0
	if window.needs_move(focus.x, focus.y):
		window.move_to(focus.x, focus.y)
	var wheels := loader.wheel_positions()
	loader.tick(dt, throttle, steering, sim.force_on_blade(), 0.0)
	var blade := loader.blade_pose()
	if _previous_blade == null:
		_previous_blade = blade
	_run_rotor(dt, blade)
	sim.step(dt, _previous_blade, blade)
	loader.after_snow(dt, sim, blade)
	sim.step_flights(dt)
	var now := loader.wheel_positions()
	var tire: float = loader.spec["tire_w"]
	for i in 4:
		var travel := now[i].distance_to(wheels[i])
		var yaw := loader.heading if i < 2 else loader.rear_heading()
		sim.compact_patch(now[i].x, now[i].y, yaw, tire, tire + 0.04, travel)
	last_snow_ms = (Time.get_ticks_usec() - t0) / 1000.0
	snow_ms.append(last_snow_ms)
	if snow_ms.size() > 600:
		snow_ms = snow_ms.slice(snow_ms.size() - 600)
	_previous_blade = blade
	level.follow(loader.hinge(), rig.camera.position, dt)
	scan(1)
	_slow_timer += dt
	if _slow_timer >= 1.0:
		_slow_timer = 0.0
		update_routes()
		for i in keep_added.size():
			keep_added[i] = maxf(0.0, _rect_mass(contract["keep"][i][1]) - keep_initial[i])
	if in_return() and absf(loader.speed) < 0.08 and progress() >= FINISH_PROGRESS:
		stopped_in_return += dt
	else:
		stopped_in_return = 0.0


func update_visuals(dt: float, time: float) -> void:
	var tiles: SnowTiles = view
	tiles.focus = loader.hinge()
	tiles.hot.clear()
	var blade := loader.blade_pose()
	tiles.hot.append(Vector2(blade.x, blade.z))
	for p in loader.wheel_positions():
		tiles.hot.append(p)
	if loader.rotor_load > 0.0:
		tiles.hot.append(chute_target())
	view.refresh()
	loader.animate_lights(time)
	effects.position.y = geo.drive_height(blade.x, blade.z)
	effects.update(dt, sim, loader)


# ------------------------------------------------------------ Прогресс

func _init_progress() -> void:
	zone_tiles.clear()
	var total := 0
	initial_zone_mass = 0.0
	for coord: Vector2i in window.tiles:
		var t: Dictionary = window.tiles[coord]
		if t["zcells"] > 0:
			zone_tiles.append(coord)
			total += t["zcells"]
			initial_zone_mass += t["zcells"] * sim.area * float(contract["depth"]) * SnowSim.RHO_LOOSE
	zone_cells.resize(total)   # нужен только размер (отчёт)
	_zone_cursor = 0
	scan(zone_cells.size())


func _scan_tile(coord: Vector2i) -> void:
	var t: Dictionary = window.tiles[coord]
	var zone: PackedByteArray = t["zone"]
	var live := window.in_window(coord)
	var off := (coord - window.base) * TS
	var tm: PackedFloat64Array = t["m"]
	var tr: PackedFloat32Array = t["rho"]
	var limit := CLEAN_KG_M2 * sim.area
	var clean := 0
	var mass := 0.0
	for j in TS:
		for i in TS:
			var k := j * TS + i
			if zone[k] == 0:
				continue
			var m: float
			var rho: float
			if live:
				var w := (off.y + j) * sim.nx + off.x + i
				m = sim.m[w]
				rho = sim.rho[w]
			else:
				m = tm[k]
				rho = tr[k]
			mass += m
			if m <= limit and m <= rho * sim.area * 0.056:
				clean += 1
	clean_count += clean - int(t["clean"])
	zone_mass += mass - float(t.get("scanned", 0.0))
	t["clean"] = clean
	t["scanned"] = mass


## Здесь count - число тайлов; count >= всех ячеек означает полный пересчёт.
func scan(count: int) -> void:
	if zone_tiles.is_empty():
		return
	for n in mini(count, zone_tiles.size()):
		_scan_tile(zone_tiles[_zone_cursor])
		_zone_cursor = (_zone_cursor + 1) % zone_tiles.size()


func progress() -> float:
	return float(clean_count) / maxi(1, zone_cells.size())


## Тайлы зоны, где ещё остался снег, - для карты и подсказки.
func dirty_spots() -> PackedVector2Array:
	var out := PackedVector2Array()
	for coord in zone_tiles:
		var t: Dictionary = window.tiles[coord]
		if int(t["zcells"]) - int(t["clean"]) > maxi(60, int(t["zcells"]) / 8):
			out.append(Vector2(coord.x * 8.0 + 4.0, coord.y * 8.0 + 4.0))
	return out


func _rect_mass(r: Rect2) -> float:
	var total := 0.0
	var y := r.position.y + CELL * 0.5
	while y < r.end.y:
		var x := r.position.x + CELL * 0.5
		while x < r.end.x:
			var k := sim.index_at(x, y)
			if k >= 0:
				total += sim.m[k]
			else:
				var coord := SnowWindow.tile_of(x, y)
				if window.tiles.has(coord):
					var i := clampi(int((x - coord.x * 8.0) * 8.0), 0, TS - 1)
					var j := clampi(int((y - coord.y * 8.0) * 8.0), 0, TS - 1)
					total += window.tiles[coord]["m"][j * TS + i]
			x += CELL
		y += CELL
	return total


## Проезд открыт, если на каждом метре пути есть свободная полоса нужной ширины.
func update_routes(_full := false) -> void:
	for r in route_paths.size():
		var path: PackedVector2Array = route_paths[r][0]
		var half: float = route_paths[r][1]
		var need: float = route_paths[r][2]
		var open := true
		for i in path.size() - 1:
			var a := path[i]
			var b := path[i + 1]
			var side := (b - a).normalized().orthogonal()
			var steps := int(a.distance_to(b)) + 1
			for s in steps:
				var c := a.lerp(b, float(s) / steps)
				var run := 0.0
				var best := 0.0
				var u := -half
				while u <= half + 0.01:
					var p := c + side * u
					run = run + 0.25 if window.height_world(p.x, p.y) <= 0.125 else 0.0
					best = maxf(best, run)
					u += 0.25
				if best < need - 0.01:
					open = false
					break
			if not open:
				break
		route_open[r] = open


func _hint() -> String:
	if loader.blocked_contact:
		return "Упор: сдайте назад (R - переставить технику)"
	return super._hint()


func objective() -> String:
	var hint := _hint()
	if hint != "":
		return hint
	if progress() >= FINISH_PROGRESS:
		if in_return():
			return "Остановитесь, чтобы сдать смену"
		return "Заказ выполнен: вернитесь в зелёную зону"
	if loader.blade_target > 0.2 and elapsed < 40.0:
		return "Опустите отвал (Пробел) и начните расчистку"
	var left := (zone_cells.size() - clean_count) * sim.area
	var spots := dirty_spots()
	var where := ""
	var best := 1e9
	for p in spots:
		if p.distance_to(loader.hinge()) < best:
			best = p.distance_to(loader.hinge())
	if best < 1e8:
		where = " · ближайший участок %d м" % int(best)
	return "%s: осталось %d м²%s" % [contract["zones"][0][0] if contract["zones"].size() == 1 else "Жёлтые контуры", int(left), where]


func safe_return() -> bool:
	var from := loader.front_pos
	var heading := loader.heading
	loader.blade_target = Loader.BLADE_UP
	loader.blade_height = Loader.BLADE_UP
	loader.blade_angle = 0.0
	loader.blade_angle_target = 0.0
	loader.events.clear()
	var found := false
	# сначала ближайшая точка дороги по оси, затем окрестности
	var code := geo.near_road[geo._index(from.x, from.y)]
	var candidates: Array = []
	if code >= 0:
		var r := code / 100000
		var d := geo.dir(r, code % 100000)
		if d.dot(Loader.fwd(heading)) < 0.0:
			d = -d
		for off: float in [0.0, -3.0, 3.0, -6.0, 6.0]:
			candidates.append([geo.at(r, code % 100000 + off), _heading_of(d)])
	for radius: float in [2.0, 4.0]:
		for a in 12:
			candidates.append([from + Vector2.from_angle(TAU * a / 12.0) * radius, heading])
	for c: Array in candidates:
		_place(c[0], c[1])
		if loader.penetration() < 0.0001:
			found = true
			break
	if not found:
		_place(start_pos, start_heading)
	_previous_blade = loader.blade_pose()
	rig.snap()
	return found


func save_state() -> Dictionary:
	return {"version": 1, "contract": contract_index, "elapsed": elapsed, "sim": window.get_world_state(),
		"loader": loader.get_state(), "keep_initial": keep_initial.duplicate()}


func load_state(state: Dictionary) -> bool:
	var at: Vector2 = state["loader"]["pos"]
	if not window.set_world_state(state["sim"]):
		return false
	elapsed = state["elapsed"]
	var wanted: String = state["loader"].get("vehicle", "loader")
	if wanted != loader.id:
		set_vehicle(wanted)
	level.follow(at, Vector3(at.x, 0, at.y), 1.0)
	window.move_to(at.x, at.y)
	loader.set_state(state["loader"])
	if state.has("keep_initial"):
		keep_initial.assign(state["keep_initial"])
	level.set_stakes(loader.stakes_down)
	_previous_blade = loader.blade_pose()
	scan(zone_cells.size())
	update_routes(true)
	view.focus = at
	view.refresh(true)
	rig.snap()
	return true
