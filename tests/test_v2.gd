extends SceneTree
## Проверки версии 2: задний ход отвала, колёса в кучах, препятствия, интерполяция,
## сохранение техники, проезжесть, ротор и каждая машина на новых заказах.
##   godot --headless --path . -s res://tests/test_v2.gd

const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const Bench = preload("res://scripts/sim/bench.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const Specs = preload("res://scripts/vehicle/specs.gd")
const Contracts = preload("res://scripts/game/contracts.gd")

var failures := 0
var main: Node
const DT := 1.0 / 60.0


func check(name: String, condition: bool, info := "") -> void:
	if not condition:
		failures += 1
	print("[%s] %s  %s" % ["PASS" if condition else "FAIL", name, info])


func _initialize() -> void:
	_run.call_deferred()


func _mass(sim: SnowSim, x0: float, z0: float, x1: float, z1: float) -> float:
	var total := 0.0
	for i in sim.nx * sim.nz:
		var p := sim.cell_center(i)
		if p.x >= x0 and p.x < x1 and p.y >= z0 and p.y < z1:
			total += sim.m[i]
	return total


func _move(sim: SnowSim, z0: float, z1: float, yaw: float, previous: SnowSim.Blade = null) -> SnowSim.Blade:
	var steps := maxi(1, int(absf(z1 - z0) / (2.0 * DT)))
	if previous == null:
		previous = SnowSim.Blade.new(0.0, z0, yaw, 0.012)
	for i in steps:
		var b := SnowSim.Blade.new(0.0, lerpf(z0, z1, float(i + 1) / steps), yaw, 0.012)
		sim.step(DT, previous, b)
		previous = b
	return previous


func _test_reverse() -> void:
	for degrees: float in [0.0, 25.0, -25.0]:
		var sim := Bench.make_sim()
		var yaw := deg_to_rad(degrees)
		var before := _mass(sim, -2.5, 2.2, 2.5, 5.5)
		_move(sim, 0.0, 2.5, yaw)   # назад (+Z) по свежему снегу
		var after := _mass(sim, -2.5, 2.2, 2.5, 5.5)
		var inside: float = sim.sample_height(0.0, 1.5)
		check("задний ход %+.0f°: свежий снег толкается тыльной стороной" % degrees,
			after > before + 60.0 and inside < 0.068 and absf(sim.drift_percent()) < 0.001,
			"сзади %.0f -> %.0f кг, в следе %.1f см" % [before, after, inside * 100.0])
		# Собрать вал и отъехать назад: вал остаётся
		var s2 := Bench.make_sim()
		var last := _move(s2, 4.0, 0.0, yaw)
		var front := _mass(s2, -3.0, -3.0, 3.0, 0.0)
		_move(s2, 0.0, 2.0, yaw, last)
		var front_after := _mass(s2, -3.0, -3.0, 3.0, 0.0)
		var behind: float = 100.0   # грань вала, потеряв опору, осыпается на 0,3-0,5 м
		check("отъезд %+.0f° от вала: вал остаётся на месте" % degrees, front_after > front - behind,
			"перед валом %.0f -> %.0f кг" % [front, front_after])
	var wall := Bench.make_sim()
	wall.add_solid_rect(-6.0, 2.0, 6.0, 2.5)
	wall.reset(0.2)
	var beyond := _mass(wall, -6.0, 2.5, 6.0, 6.0)
	_move(wall, 0.0, 1.8, 0.0)
	check("задний ход к стене: сквозь стену ничего не проходит", absf(_mass(wall, -6.0, 2.5, 6.0, 6.0) - beyond) < 0.01
		and absf(wall.drift_percent()) < 0.001)


func _flat_world(depth: float, density: float, vehicle := "loader", left_only := false) -> Array:
	var sim := SnowSim.new()
	sim.setup(-8.0, -20.0, 16.0, 28.0, 0.125)
	sim.reset(0.0)
	if depth > 0.0:
		for i in sim.nx * sim.nz:
			var p := sim.cell_center(i)
			if p.y < -3.0 and p.y > -8.0 and (not left_only or p.x < -0.4):
				sim.set_depth(i, depth, density)
		sim.finish_fill()
	var v: Node3D = Loader.new(vehicle)
	v.sim = sim
	root.add_child(v)
	v.place(Vector2(0, 0), 0.0)
	return [sim, v]


func _drive(sim: SnowSim, v: Node3D, seconds: float, throttle: float) -> Dictionary:
	var stats := {"lift": 0.0, "roll": 0.0, "slip": 0.0}
	for i in int(seconds / DT):
		var wheels: PackedVector2Array = v.wheel_positions()
		v.tick(DT, throttle, 0.0, Vector2.ZERO, 0.0)
		var now: PackedVector2Array = v.wheel_positions()
		for w in 4:
			sim.compact_patch(now[w].x, now[w].y, v.heading, 0.27, 0.31, now[w].distance_to(wheels[w]))
			stats["lift"] = maxf(stats["lift"], v.wheel_lift[w])
		stats["roll"] = maxf(stats["roll"], absf(v.wheel_lift[0] - v.wheel_lift[1]))
		stats["slip"] = maxf(stats["slip"], v.slipping)
	return stats


func _test_piles() -> void:
	var table := {}
	for spec: Array in [[0.5, 200.0], [0.75, 200.0], [1.1, 200.0], [0.5, 340.0], [0.75, 340.0]]:
		var w := _flat_world(spec[0], spec[1])
		var mass: float = w[0].total_mass()
		var st := _drive(w[0], w[1], 9.0, 1.0)
		var went: float = -w[1].front_pos.y
		table["%d_%d" % [int(spec[0] * 100), int(spec[1])]] = [went, st]
		print("  куча %.2f м, %d кг/м³: проехал %.1f м, подъём %.2f м, пробуксовка %.2f, колея %.2f м" % [spec[0], spec[1], went,
			st["lift"], st["slip"], w[0].sample_height(-1.12, -4.0)])
		check("колёса: масса кучи %.2f/%d сохранена" % spec, absf(w[0].total_mass() - mass) < 0.01)
		var stuck_at: float = w[1].front_pos.y
		_drive(w[0], w[1], 3.0, -1.0)
		check("после кучи %.2f/%d можно отъехать назад" % spec, w[1].front_pos.y > stuck_at + 2.0, "%.1f м" % (w[1].front_pos.y - stuck_at))
		w[1].queue_free()
	check("рыхлая 50 см: проезжается с колеёй и подъёмом", table["50_200"][0] > 8.0 and table["50_200"][1]["lift"] > 0.1)
	check("рыхлая 110 см: машина вязнет и буксует", table["110_200"][0] < 7.0 and table["110_200"][1]["slip"] > 0.1)
	check("плотная 75 см поднимает машину выше рыхлой 50 см", table["75_340"][1]["lift"] > table["50_200"][1]["lift"] + 0.08)
	var side := _flat_world(0.55, 340.0, "loader", true)
	var st := _drive(side[0], side[1], 4.0, 1.0)
	check("заезд одним бортом кренит машину", st["roll"] > 0.15, "разница колёс %.2f м" % st["roll"])
	side[1].queue_free()
	var again := _flat_world(0.75, 200.0)
	_drive(again[0], again[1], 9.0, 1.0)
	var first: float = again[0].sample_height(-1.12, -5.0)
	again[1].place(Vector2.ZERO, 0.0)
	var t0: float = again[0].sample_height(-1.12, -5.0)
	_drive(again[0], again[1], 9.0, 1.0)
	check("повторный проход по колее: легче и колея не растёт вверх", again[0].sample_height(-1.12, -5.0) <= t0 + 0.02 and first < 0.6,
		"колея %.2f -> %.2f м, проехал %.1f м" % [first, again[0].sample_height(-1.12, -5.0), -again[1].front_pos.y])
	again[1].queue_free()


func _test_obstacles() -> void:
	var w := _flat_world(0.0, 200.0)
	var v: Node3D = w[1]
	v.curbs = [[Rect2(-4, -6, 8, 0.35), 0.16]]
	var st := _drive(w[0], v, 5.0, 1.0)
	check("бордюр: переезжается с ударом и подъёмом", v.front_pos.y < -7.0 and st["lift"] > 0.1 and "curb" in v.events)
	v.events.clear()
	v.blade_height = Loader.BLADE_DOWN
	v.blade_target = Loader.BLADE_DOWN
	v.place(Vector2.ZERO, 0.0)
	_drive(w[0], v, 5.0, 1.0)
	check("бордюр: опущенный отвал упирается", v.blade_pose().z > -6.0 and "clang" in v.events, "кромка z=%.2f" % v.blade_pose().z)
	v.curbs = []
	v.stakes = [Vector2(0, -6)]
	v.events.clear()
	v.blade_height = Loader.BLADE_UP
	v.blade_target = Loader.BLADE_UP
	v.place(Vector2.ZERO, 0.0)
	_drive(w[0], v, 5.0, 1.0)
	check("вешка: ломается, машина проезжает", v.stakes_down.size() == 1 and v.front_pos.y < -8.0)
	v.stakes = []
	v.rects.assign([Rect2(-4, -7, 8, 0.3)])
	v.events.clear()
	v.place(Vector2.ZERO, 0.0)
	_drive(w[0], v, 5.0, 1.0)
	var at: float = v.front_pos.y
	check("ограда: жёсткий упор без проникновения", v.penetration() < 0.01 and at > -6.0 and "clang" in v.events)
	check("датчик расстояния видит ограду", v.clearance(1.0) < 0.2 and v.clearance(-1.0) > 2.0)
	_drive(w[0], v, 3.0, -1.0)
	check("от ограды можно отъехать", v.front_pos.y > at + 2.0)
	v.queue_free()


func _test_smoothness() -> void:
	for fps: int in [45, 75, 144]:
		var w := _flat_world(0.0, 200.0)
		var v: Node3D = w[1]
		for i in 120:
			v.tick(DT, 1.0, 0.0, Vector2.ZERO, 0.0)
		# Кадры идут с частотой fps, физика - 60 Гц: шаг видимого положения должен быть ровным
		var steps := PackedFloat64Array()
		var accumulator := 0.0
		var previous := INF
		for frame in fps:
			accumulator += 1.0 / fps
			while accumulator >= DT:
				v.tick(DT, 1.0, 0.0, Vector2.ZERO, 0.0)
				accumulator -= DT
			v.render_pose(accumulator / DT)
			var z: float = v.model.front.position.z
			if previous != INF:
				steps.append(previous - z)
			previous = z
		var low := INF
		var high := 0.0
		for s in steps:
			low = minf(low, s)
			high = maxf(high, s)
		check("интерполяция при %d FPS: шаг кадра ровный" % fps, high - low < 0.002 and low > 0.0, "%.4f..%.4f м" % [low, high])
		v.queue_free()


func _test_rotor() -> void:
	var sim := Bench.make_sim()
	var mass := sim.total_mass()
	var blade := SnowSim.Blade.new(0.0, 3.0, 0.0, 0.012, 2.4, 1.05)
	var previous := blade
	var right := _mass(sim, 3.0, -6.0, 6.0, 6.0)
	for i in 240:
		var b := SnowSim.Blade.new(0.0, 3.0 - 1.2 * DT * i, 0.0, 0.012, 2.4, 1.05)
		sim.intake(b, 75.0 * DT, Vector2(4.5, b.z), Vector2(0, b.z))
		sim.step(DT, previous, b)
		previous = b
	check("ротор: перебрасывает снег в сторону и сохраняет массу", _mass(sim, 3.0, -6.0, 6.0, 6.0) > right + 200.0
		and absf(sim.total_mass() - mass) < 0.001, "+%.0f кг справа" % (_mass(sim, 3.0, -6.0, 6.0, 6.0) - right))
	var wall := Bench.make_sim()
	wall.add_solid_rect(2.5, -6.0, 3.0, 6.0)
	wall.reset(0.2)
	var beyond := _mass(wall, 3.0, -6.0, 6.0, 6.0)
	for i in 120:
		wall.intake(SnowSim.Blade.new(0.0, 2.0 - 1.2 * DT * i, 0.0, 0.012, 2.4, 1.05), 75.0 * DT, Vector2(5.0, 1.0), Vector2(0, 1.0))
	check("ротор: не бросает сквозь стену", absf(_mass(wall, 3.0, -6.0, 6.0, 6.0) - beyond) < 0.001)


func _pass(start: Vector2, heading: float, length: float, angle := 0.0) -> void:
	var shift: Node = main.shift
	var v: Node3D = shift.loader
	var f := Loader.fwd(heading)
	v.blade_angle = angle
	v.blade_angle_target = angle
	v.blade_height = Loader.BLADE_DOWN
	v.blade_target = Loader.BLADE_DOWN
	v.place(start - f * (-float(v.spec["blade_z"]) - float(v.spec["lf"])), heading)
	shift._previous_blade = v.blade_pose()
	var from: Vector2 = v.front_pos
	for i in 900:
		if v.front_pos.distance_to(from) >= length:
			break
		shift.tick(DT, 1.0, 0.0, 0.0, 0.0)
		if v.blocked_contact:
			break


func _test_game() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	for index in Contracts.LIST.size():
		if Contracts.LIST[index]["location"] == "fjord":
			continue   # большая карта проверяется в test_fjord.gd и fjord_play.gd
		for id: String in Specs.ORDER:
			main.vehicle_id = id
			main.start_contract(index)
			main.state = main.State.PAUSE
			var shift: Node = main.shift
			var ok: bool = shift.loader.id == id and shift.loader.penetration() < 0.0001
			shift.loader.blade_target = Loader.BLADE_DOWN
			for i in 90:
				shift.tick(DT, 0.0, 0.0, 0.0, 0.0)
			var from: Vector2 = shift.loader.front_pos
			var m0: float = shift.sim.total_mass()
			for i in 180:
				shift.tick(DT, 1.0, 0.0, 0.0, 0.0)
			var went: float = from.distance_to(shift.loader.front_pos)
			for i in 90:
				shift.tick(DT, -1.0, 0.5, 0.0, 0.0)
			check("%s / %s: старт, работа, масса" % [shift.contract["id"], id], ok and went > 2.0
				and absf(shift.sim.total_mass() - m0) < 0.05 and shift.zone_cells.size() > 1000,
				"проехал %.1f м, расчищено %.0f%%" % [went, shift.progress() * 100.0])
		# Маршруты: закрыты под свежим снегом, открываются после полной расчистки
		var s: Node = main.shift
		s.update_routes(true)
		var closed: int = s.route_open.count(false)
		var saved_h: PackedFloat32Array = s.sim.h.duplicate()
		s.sim.h.fill(0.0)
		s.update_routes(true)
		check("%s: все маршруты проходимы геометрически и закрыты снегом до работы" % s.contract["id"],
			closed == s.route_open.size() and s.route_open.count(true) == s.route_open.size(), str(s.route_open))
		s.sim.h = saved_h
	# Сохранение возвращает ту же машину
	main.vehicle_id = "grader"
	main.start_contract(3)
	main.shift.stopped_in_return = 0.0
	main.shift.tick(DT, 1.0, 0.0, 0.0, 0.0)
	main.shift.loader.blade_angle_target = 0.4
	check("сохранение в фоне", main.save_shift(true))
	main.vehicle_id = "loader"
	main.state = main.State.MENU
	check("продолжение с той же техникой", main.continue_shift() and main.shift.vehicle == "grader"
		and main.shift.contract["id"] == "road" and is_equal_approx(main.shift.loader.blade_angle_target, 0.4))
	# Старое сохранение версии 1 без поля vehicle
	var old: Dictionary = main.shift.save_state()
	old["contract"] = 0
	old["loader"].erase("vehicle")
	old.erase("keep_initial")
	main.start_contract(0, {})
	old["sim"] = main.shift.sim.get_state()
	main.vehicle_id = "mini"
	check("сохранение версии 1 загружается с погрузчиком", main.start_contract(0, old) and main.shift.vehicle == "loader")
	main.show_contracts()
	main.show_garage(2)
	check("гараж открывается и показывает рекомендованную машину", main.shift.vehicle == "mini")
	main.show_garage(2, "rotor")
	check("гараж переключает машину", main.shift.vehicle == "rotor")
	var path: String = main.hitches.dump("тест")
	check("журнал рывков записывается", path != "" and FileAccess.file_exists(path))


func _run() -> void:
	var save_path := "user://shift.save"
	var backup := PackedByteArray()
	if FileAccess.file_exists(save_path):
		backup = FileAccess.get_file_as_bytes(save_path)
	_test_reverse()
	_test_piles()
	_test_obstacles()
	_test_smoothness()
	_test_rotor()
	await _test_game()
	main._join_save()
	DirAccess.remove_absolute(save_path)
	if not backup.is_empty():
		FileAccess.open(save_path, FileAccess.WRITE).store_buffer(backup)
	main.audio.silence()
	await create_timer(0.2).timeout
	print("=== Нарушений: %d ===" % failures)
	quit(0 if failures == 0 else 1)
