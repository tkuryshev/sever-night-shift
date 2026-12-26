extends Node3D
## Игровая смена: площадка, снег, техника, прогресс и отчёт.

const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const SnowView = preload("res://scripts/game/snow_view.gd")
const Level = preload("res://scripts/game/level.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const Effects = preload("res://scripts/game/effects.gd")
const CameraRig = preload("res://scripts/game/camera_rig.gd")
const Contracts = preload("res://scripts/game/contracts.gd")

const CELL := 0.125
const CLEAN_KG_M2 := 10.5     # не более ~5 см рыхлого снега
const FINISH_PROGRESS := 0.88

var contract_index := 0
var contract: Dictionary
var sim: SnowSim
var view: SnowView
var level: Level
var loader: Loader
var effects: Effects
var rig: CameraRig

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


func setup(index: int, shadows := true) -> void:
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
	loader = Loader.new()
	loader.rects = level.rects
	loader.circles = level.circles
	add_child(loader)
	loader.place(Contracts.START_POS, Contracts.START_HEADING)
	effects = Effects.new()
	add_child(effects)
	effects.setup(contract["snowfall"])
	rig = CameraRig.new()
	rig.view_boxes = level.view_boxes
	add_child(rig)
	rig.follow(loader)
	_previous_blade = loader.blade_pose()
	_init_progress()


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
		loader.blade_angle_target = clampf(loader.blade_angle_target + blade_turn * deg_to_rad(24.0) * dt,
			-Loader.MAX_BLADE_ANGLE, Loader.MAX_BLADE_ANGLE)
	if blade_fine != 0.0:
		loader.blade_target = clampf(loader.blade_target + blade_fine * 0.16 * dt, 0.0, 0.62)
	# Глубокий снег под передними колёсами
	var wheels := loader.wheel_positions()
	var drag := 0.0
	var dir := Loader.fwd(loader.heading) * signf(loader.speed)
	for i in 4:
		var ahead := wheels[i] + dir * 0.7
		drag += maxf(0.0, sim.sample_height(ahead.x, ahead.y) - 0.3) * 14000.0
	loader.tick(dt, throttle, steering, sim.force_on_blade(), drag)
	var blade := loader.blade_pose()
	if _previous_blade == null:
		_previous_blade = blade
	var t0 := Time.get_ticks_usec()
	sim.step(dt, _previous_blade, blade)
	var now := loader.wheel_positions()
	for i in 4:
		var travel := now[i].distance_to(wheels[i])
		var yaw := loader.heading if i < 2 else loader.rear_heading()
		sim.compact_patch(now[i].x, now[i].y, yaw, 0.27, 0.3, travel)
	last_snow_ms = (Time.get_ticks_usec() - t0) / 1000.0
	snow_ms.append(last_snow_ms)
	if snow_ms.size() > 600:
		snow_ms = snow_ms.slice(snow_ms.size() - 600)
	_previous_blade = blade
	scan(1600)
	var in_zone := Contracts.RETURN_ZONE.has_point(loader.hinge())
	if in_zone and absf(loader.speed) < 0.08 and progress() >= FINISH_PROGRESS:
		stopped_in_return += dt
	else:
		stopped_in_return = 0.0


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


func objective() -> String:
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
	scan(zone_cells.size())
	var p := progress()
	var quality := clampf((p - 0.80) / 0.17, 0.0, 1.0)
	var bonus := 2500 if elapsed < float(contract["par"]) else 0
	var pay := int(round(float(contract["pay"]) * (0.55 + 0.45 * quality) / 100.0)) * 100 + bonus
	return {"area": clean_count * sim.area, "area_total": zone_cells.size() * sim.area,
		"moved_kg": maxf(0.0, initial_zone_mass - zone_mass), "pushed_kg": sim.swept_total,
		"time": elapsed, "progress": p, "pay": pay, "bonus": bonus, "drift": sim.drift_percent()}


func save_state() -> Dictionary:
	return {"version": 1, "contract": contract_index, "elapsed": elapsed, "sim": sim.get_state(), "loader": loader.get_state()}


func load_state(state: Dictionary) -> bool:
	if not sim.set_state(state["sim"]):
		return false
	elapsed = state["elapsed"]
	loader.set_state(state["loader"])
	_previous_blade = loader.blade_pose()
	_init_progress()
	view.refresh(true)
	rig.snap()
	return true
