extends Node3D
## Игровая смена: площадка, снег, техника, прогресс и отчёт.

const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const SnowView = preload("res://scripts/game/snow_view.gd")
const Level = preload("res://scripts/game/level.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const Effects = preload("res://scripts/game/effects.gd")
const CameraRig = preload("res://scripts/game/camera_rig.gd")
const Contracts = preload("res://scripts/game/contracts.gd")
const Routes = preload("res://scripts/sim/routes.gd")
const Specs = preload("res://scripts/vehicle/specs.gd")

const CELL := 0.125
const CLEAN_KG_M2 := 10.5     # не более ~5 см рыхлого снега
const FINISH_PROGRESS := 0.88
const ROUTE_PENALTY := 0.15   # доля оплаты за каждый закрытый маршрут
const STAKE_FINE := 300
const ROUTE_START := Vector2(-0.5, 9.5)   # северный край въезда

var contract_index := 0
var contract: Dictionary
var sim: SnowSim
var view: Node3D    # snow_view или тайлы большой карты
var level: Level
var loader: Loader
var effects: Effects
var rig: CameraRig
var vehicle := "loader"
var routes: Routes
var route_open: Array[bool] = []
var keep_initial: Array[float] = []
var keep_added: Array[float] = []
var _route_timer := 0.0

var elapsed := 0.0
var snow_ms := PackedFloat64Array()
var last_snow_ms := 0.0
var _previous_blade: SnowSim.Blade

var zone_cells := PackedInt32Array()
var _zone_clean := PackedByteArray()
var _zone_mass := PackedFloat64Array()
var _cursor := 0
var clean_count := 0
var zone_mass := 0.0
var initial_zone_mass := 0.0
var stopped_in_return := 0.0


func setup(index: int, shadows := true, vehicle_id := "loader") -> void:
	contract_index = index
	contract = Contracts.LIST[index]
	level = Level.new()
	add_child(level)
	level.build(contract)
	var site := Contracts.SITE
	sim = SnowSim.new()
	sim.setup(site.position.x, site.position.y, site.size.x, site.size.y, CELL)
	for r in level.snow_rects:
		sim.add_solid_rect(r.position.x, r.position.y, r.end.x, r.end.y)
	sim.reset(0.0)
	_fill_snow()
	view = SnowView.new()
	add_child(view)
	view.setup(sim, true, shadows)
	set_vehicle(vehicle_id)
	routes = Routes.new()
	routes.setup(sim, level.rects)
	update_routes(true)
	keep_initial.clear()
	for k: Array in contract["keep"]:
		keep_initial.append(_rect_mass(k[1]))
	keep_added.resize(keep_initial.size())
	keep_added.fill(0.0)
	effects = Effects.new()
	add_child(effects)
	effects.setup(contract["snowfall"])
	rig = CameraRig.new()
	rig.view_boxes = level.view_boxes
	add_child(rig)
	rig.follow(loader)
	level.set_stakes(loader.stakes_down)
	_previous_blade = loader.blade_pose()
	_init_progress()


func set_vehicle(vehicle_id: String) -> void:
	if loader != null:
		remove_child(loader)
		loader.queue_free()
	loader = Loader.create(vehicle_id)
	vehicle = loader.id
	loader.rects = level.rects
	loader.circles = level.circles
	loader.curbs = contract["curbs"]
	loader.stakes = contract["stakes"]
	loader.sim = sim
	add_child(loader)
	loader.place(Contracts.START_POS, Contracts.START_HEADING)
	_previous_blade = loader.blade_pose()
	if rig != null:
		rig.follow(loader)


func update_routes(full := false) -> void:
	if full:
		routes.scan(routes.cx * routes.cz)
	routes.solve(ROUTE_START)
	_read_routes()


func _read_routes() -> void:
	route_open.clear()
	for r: Array in contract["routes"]:
		route_open.append(routes.is_open(r[1]))


func _rect_mass(r: Rect2) -> float:
	var total := 0.0
	var i0 := clampi(int((r.position.x - sim.origin_x) / CELL), 0, sim.nx)
	var i1 := clampi(int((r.end.x - sim.origin_x) / CELL), 0, sim.nx)
	for j in range(clampi(int((r.position.y - sim.origin_z) / CELL), 0, sim.nz), clampi(int((r.end.y - sim.origin_z) / CELL), 0, sim.nz)):
		for i in range(i0, i1):
			total += sim.m[j * sim.nx + i]
	return total


func keep_penalty_fraction(index: int) -> float:
	# 0 пока добавлено меньше 120 кг; 25 % оплаты при 900 кг и более
	return clampf((keep_added[index] - 120.0) / 780.0, 0.0, 1.0) * 0.25


func _fill_snow() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = contract["seed"]
	noise.frequency = 0.16
	var depth: float = contract["depth"]
	var wall_z := Contracts.WORKSHOP.end.y
	for i in sim.nx * sim.nz:
		var p := sim.cell_center(i)
		var d := depth + noise.get_noise_2d(p.x, p.y) * 0.025
		d += 0.03 * clampf(1.0 - absf(p.y - wall_z) / 1.6, 0.0, 1.0)
		sim.set_depth(i, d)
	sim.finish_fill()


func _init_progress() -> void:
	zone_cells.clear()
	var seen := {}
	for z: Array in contract["zones"]:
		var r: Rect2 = z[1]
		var y := r.position.y + CELL * 0.5
		while y < r.end.y:
			var x := r.position.x + CELL * 0.5
			while x < r.end.x:
				var k := sim.index_at(x, y)
				if k >= 0 and sim.solid[k] == 0 and not seen.has(k):
					seen[k] = true
					zone_cells.append(k)
				x += CELL
			y += CELL
	_zone_clean.resize(zone_cells.size())
	_zone_mass.resize(zone_cells.size())
	_zone_clean.fill(0)
	_zone_mass.fill(0.0)
	clean_count = 0
	zone_mass = 0.0
	_cursor = 0
	scan(zone_cells.size())
	# Начальная масса зоны восстанавливается из параметров заказа (важно после загрузки)
	initial_zone_mass = zone_cells.size() * sim.area * float(contract["depth"]) * SnowSim.RHO_LOOSE


func scan(count: int) -> void:
	## Инкрементальная проверка зоны по текущему состоянию массы.
	var limit := CLEAN_KG_M2 * sim.area
	for n in mini(count, zone_cells.size()):
		var k := zone_cells[_cursor]
		var mass := sim.m[k]
		var clean := 1 if mass <= limit and sim.h[k] <= 0.056 else 0
		clean_count += clean - _zone_clean[_cursor]
		zone_mass += mass - _zone_mass[_cursor]
		_zone_clean[_cursor] = clean
		_zone_mass[_cursor] = mass
		_cursor = (_cursor + 1) % zone_cells.size()


func progress() -> float:
	return float(clean_count) / maxi(1, zone_cells.size())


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
	var wheels := loader.wheel_positions()
	loader.tick(dt, throttle, steering, sim.force_on_blade(), 0.0)
	var blade := loader.blade_pose()
	if _previous_blade == null:
		_previous_blade = blade
	var t0 := Time.get_ticks_usec()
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
	# Проезжесть пересчитывается порциями: полный круг примерно раз в секунду
	routes.scan(96)
	if routes.busy and routes.step(640):
		_read_routes()
	_route_timer += dt
	if _route_timer >= 1.0:
		_route_timer = 0.0
		routes.begin(ROUTE_START)
		for i in keep_added.size():
			keep_added[i] = maxf(0.0, _rect_mass(contract["keep"][i][1]) - keep_initial[i])
	scan(1600)
	var in_zone := Contracts.RETURN_ZONE.has_point(loader.hinge())
	if in_zone and absf(loader.speed) < 0.08 and progress() >= FINISH_PROGRESS:
		stopped_in_return += dt
	else:
		stopped_in_return = 0.0


func in_return() -> bool:
	return Contracts.RETURN_ZONE.has_point(loader.hinge())


func _run_rotor(dt: float, blade: SnowSim.Blade) -> void:
	loader.rotor_load = 0.0
	if not loader.is_rotor() or loader.blade_height > 0.3:
		return
	var rate: float = loader.spec["rate"]
	var from := Vector2(blade.x, blade.z)
	var taken := sim.intake(blade, rate * dt, chute_target(), from)
	loader.rotor_load = clampf(taken / (rate * dt), 0.0, 1.0)


func chute_target() -> Vector2:
	var blade := loader.blade_pose()
	return Vector2(blade.x, blade.z) + Loader.fwd(loader.heading + loader.chute_angle) * loader.chute_range


func update_visuals(dt: float, time: float) -> void:
	view.refresh()
	loader.animate_lights(time)
	effects.update(dt, sim, loader)


func safe_return() -> bool:
	## Переставить застрявшую технику в ближайшую свободную позу. Снег не меняется.
	var start_pos := loader.front_pos
	var start_heading := loader.heading
	var candidates: Array = []
	for radius: float in [1.5, 3.0, 4.5]:
		for a in 12:
			candidates.append([start_pos + Vector2.from_angle(TAU * a / 12.0) * radius, start_heading])
	candidates.append([Contracts.START_POS, Contracts.START_HEADING])
	loader.blade_target = Loader.BLADE_UP
	loader.blade_height = Loader.BLADE_UP
	loader.blade_angle = 0.0
	loader.blade_angle_target = 0.0
	loader.events.clear()
	var found := false
	for c: Array in candidates:
		loader.place(c[0], c[1])
		if loader.penetration() < 0.0001:
			found = true
			break
	if not found:
		loader.place(Contracts.START_POS, Contracts.START_HEADING)
	_previous_blade = loader.blade_pose()  # без "протаскивания" отвала через карту
	rig.snap()
	return found


func _hint() -> String:
	## Подсказки по ситуации вместо отдельного обучения.
	if loader.id == "grader" and absf(loader.blade_angle) < 0.2 and loader.axle_lift(true) > 0.2:
		return "Вал под передними колёсами: поверните отвал (Q / E)"
	if loader.slipping > 0.1:
		return "Буксуете: сдайте назад по колее и берите кучу частями"
	if loader.blocked_contact:
		return "Упор: сдайте назад. Над бордюром поднимайте отвал"
	if loader.is_rotor() and elapsed < 60.0:
		return "Ротор: опустите (Пробел), жёлоб Q/E, дальность T/G"
	return ""


func objective() -> String:
	var hint := _hint()
	if hint != "":
		return hint
	if progress() >= FINISH_PROGRESS:
		if Contracts.RETURN_ZONE.has_point(loader.hinge()):
			return "Остановитесь, чтобы сдать смену"
		return "Заказ выполнен: вернитесь в зелёную зону"
	if zone_mass_left() > 0.0 and loader.blade_target > 0.2 and elapsed < 40.0:
		return "Опустите отвал (Пробел) и начните с проезда"
	var worst := ""
	var worst_value := 2.0
	for z: Array in contract["zones"]:
		var value := zone_progress(z[1])
		if value < worst_value:
			worst_value = value
			worst = z[0]
	return "Расчистить: %s (%d%%)" % [worst, int(worst_value * 100.0)]


func zone_mass_left() -> float:
	return zone_mass


func zone_progress(r: Rect2) -> float:
	var total := 0
	var clean := 0
	# Разреженная выборка: достаточно для подсказки
	for n in range(0, zone_cells.size(), 17):
		if r.has_point(sim.cell_center(zone_cells[n])):
			total += 1
			clean += _zone_clean[n]
	return float(clean) / maxi(1, total)


func report() -> Dictionary:
	if sim.airborne_mass > 0.0:
		sim.land_all()
	scan(zone_cells.size())
	update_routes(true)
	var p := progress()
	var quality := clampf((p - 0.80) / 0.17, 0.0, 1.0)
	var bonus := 2500 if elapsed < float(contract["par"]) else 0
	var base := float(contract["pay"]) * (0.55 + 0.45 * quality)
	var routes_info: Array = []
	var penalty := 0.0
	for i in contract["routes"].size():
		routes_info.append([contract["routes"][i][0], route_open[i]])
		if not route_open[i]:
			penalty += base * ROUTE_PENALTY
	var keep_info: Array = []
	for i in keep_added.size():
		keep_added[i] = maxf(0.0, _rect_mass(contract["keep"][i][1]) - keep_initial[i])
		penalty += float(contract["pay"]) * keep_penalty_fraction(i)
		keep_info.append([contract["keep"][i][0], keep_added[i]])
	var broken := loader.stakes_down.size()
	penalty += broken * STAKE_FINE
	penalty = roundf(penalty / 100.0) * 100.0
	var pay := maxi(0, int(round(base / 100.0)) * 100 + bonus - int(penalty))
	return {"area": clean_count * sim.area, "area_total": zone_cells.size() * sim.area,
		"moved_kg": maxf(0.0, initial_zone_mass - zone_mass), "pushed_kg": sim.swept_total,
		"time": elapsed, "progress": p, "pay": pay, "bonus": bonus, "drift": sim.drift_percent(),
		"routes": routes_info, "keep": keep_info, "stakes": broken, "penalty": int(penalty)}


func save_state() -> Dictionary:
	return {"version": 1, "contract": contract_index, "elapsed": elapsed, "sim": sim.get_state(), "loader": loader.get_state(),
		"keep_initial": keep_initial.duplicate()}


func load_state(state: Dictionary) -> bool:
	if not sim.set_state(state["sim"]):
		return false
	elapsed = state["elapsed"]
	var wanted: String = state["loader"].get("vehicle", "loader")
	if wanted != loader.id:
		set_vehicle(wanted)
	loader.set_state(state["loader"])
	if state.has("keep_initial"):
		keep_initial.assign(state["keep_initial"])
	level.set_stakes(loader.stakes_down)
	update_routes(true)
	_previous_blade = loader.blade_pose()
	_init_progress()
	view.refresh(true)
	rig.snap()
	return true
