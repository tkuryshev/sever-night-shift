extends SceneTree
## Испытания грузовика VARDE VX 560 настоящими тиками физики и снега на дорогах Нордвика.
##   godot --headless --path . -s res://tests/test_truck.gd [-- speed|sides|pass|brake|turn|starts|save|audio]

const Contracts = preload("res://scripts/game/contracts.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const DT := 1.0 / 60.0

var main: Node
var shift: Node
var l: Node3D
var failures := 0
var passed := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, name: String, info := "") -> void:
	print("[%s] %s  %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failures += 1


func _index(id: String) -> int:
	for i in Contracts.LIST.size():
		if Contracts.LIST[i]["id"] == id:
			return i
	return 0


func start(id: String) -> void:
	main.vehicle_id = "plow"
	main.start_contract(_index(id))
	main.set_physics_process(false)
	main.set_process(false)
	shift = main.shift
	l = shift.loader


func set_blade(angle: float, down := true) -> void:
	l.blade_angle = deg_to_rad(angle)
	l.blade_angle_target = l.blade_angle
	l.blade_height = 0.012 if down else Loader.BLADE_UP
	l.blade_target = l.blade_height


func place(road: int, s: float, way: float, lat: float) -> void:
	var a: Vector2 = shift.geo.at(road, s, lat)
	var d: Vector2 = shift.geo.dir(road, int(s)) * way
	shift._place(a, atan2(-d.x, -d.y))
	shift._previous_blade = l.blade_pose()


## Один тик руления по дороге; lat считается в сторону движения.
func steer_to(road: int, way: float, lat: float, kmh: float) -> void:
	var at: float = shift.geo.station(road, l.front_pos.x, l.front_pos.y)
	# как водитель: перед крутым поворотом сбросить скорость и держаться ближе к оси
	var sharp := 0.0
	for ahead: float in [4.0, 12.0, 22.0]:
		var d0: Vector2 = shift.geo.dir(road, int(clampf(at + (ahead - 6.0) * way, 1.0, shift.geo.length(road) - 1.0)))
		var d1: Vector2 = shift.geo.dir(road, int(clampf(at + (ahead + 6.0) * way, 1.0, shift.geo.length(road) - 1.0)))
		sharp = maxf(sharp, absf(d0.angle_to(d1)) / 12.0)
	if sharp > 0.02:
		kmh = minf(kmh, maxf(11.0, sqrt(1.6 / sharp) * 3.6))
		lat *= clampf(1.0 - (sharp - 0.02) * 25.0, 0.0, 1.0)
	var target: Vector2 = shift.geo.at(road, at + (5.0 + absf(l.speed) * 0.55) * way, lat * way)
	var v: Vector2 = target - l.front_pos
	var err := angle_difference(l.heading, atan2(-v.x, -v.y))
	var throttle := 0.0
	if l.speed * 3.6 < kmh:
		throttle = 1.0
	elif l.speed * 3.6 > kmh + 4.0:
		throttle = -0.5
	shift.tick(DT, throttle, clampf(err * 1.7 / maxf(0.01, l.steer_limit(l.speed)), -1.0, 1.0), 0.0, 0.0)


func drive(road: int, from: float, to: float, lat: float, kmh: float) -> Dictionary:
	var way := signf(to - from)
	place(road, from, way, lat * way)
	var stats := {"top": 0.0, "min": 99.0, "blocked": 0, "cast": 0.0, "time": 0.0, "grade": 0.0, "off": 0.0, "stopped": false}
	var at := from
	var still := 0.0
	while (to - at) * way > 0.0 and stats["time"] < 400.0:
		at = shift.geo.station(road, l.front_pos.x, l.front_pos.y)
		steer_to(road, way, lat, kmh)
		stats["time"] += DT
		stats["top"] = maxf(stats["top"], l.speed * 3.6)
		if stats["time"] > 12.0:
			stats["min"] = minf(stats["min"], l.speed * 3.6)
		stats["cast"] = maxf(stats["cast"], l.cast_rate)
		stats["grade"] = maxf(stats["grade"], absf(l.grade))
		if l.blocked_contact:
			stats["blocked"] += 1
		var centre: Vector2 = shift.geo.at(road, at, lat * way)
		if stats["time"] > 4.0:
			stats["off"] = maxf(stats["off"], l.front_pos.distance_to(centre))
		still = still + DT if absf(l.speed) < 0.1 and stats["time"] > 3.0 else 0.0
		if still > 2.0:
			stats["stopped"] = true
			break
	stats["at"] = at
	return stats


## Высоты поперёк дороги на участке: для оценки, куда уехал снег.
func profile(road: int, s0: float, s1: float) -> Dictionary:
	shift.sim.land_all()
	var out := {}
	var s := s0
	while s <= s1:
		var lat := -16.0
		while lat <= 16.0:
			var p: Vector2 = shift.geo.at(road, s, lat)
			out[Vector2(s, lat)] = shift.window.height_world(p.x, p.y)
			lat += 0.25
		s += 2.0
	return out


## [средний боковой вынос прибавки, м²-объём справа (+lat), слева]
func displaced(before: Dictionary, after: Dictionary) -> Array:
	var weight := 0.0
	var moment := 0.0
	var far := 0.0
	var plus := 0.0
	var minus := 0.0
	for key: Vector2 in before:
		var d: float = after[key] - before[key]
		if d > 0.01:
			weight += d
			moment += d * key.y
			if absf(key.y) > 6.5:
				far += d
			if key.y > 0.0:
				plus += d
			else:
				minus += d
	return [moment / maxf(weight, 0.001), plus, minus, far / maxf(weight, 0.001)]


func want(name: String) -> bool:
	var args := OS.get_cmdline_user_args()
	return args.is_empty() or name in args


func run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	if want("speed"):
		speed_test()
	if want("sides"):
		sides_test()
	if want("pass"):
		pass_test()
	if want("brake"):
		brake_test()
	if want("turn"):
		turn_test()
	if want("starts"):
		starts_test()
	if want("save"):
		save_test()
	if want("audio"):
		await audio_test()
	print("ИТОГ: пройдено %d, ошибок %d" % [passed, failures])
	main.audio.silence()
	quit(1 if failures > 0 else 0)


## Медленный проход против прохода с разгона на одном участке Страндвейен.
func speed_test() -> void:
	var results := {}
	for kmh: float in [10.0, 55.0]:
		start("fj_road")
		var z: Dictionary = shift.contract["zones"][0][1]
		var s0: float = z["s0"]
		var before := profile(0, s0 + 30.0, s0 + 60.0)
		var mass0: float = shift.window.world_mass()
		set_blade(-32.0)
		var st := drive(0, s0 - 25.0, s0 + 85.0, 1.5, kmh)
		var out := displaced(before, profile(0, s0 + 30.0, s0 + 60.0))
		results[kmh] = {"stats": st, "out": out}
		check(st["blocked"] == 0 and not st["stopped"], "проход %d км/ч без упоров" % kmh,
			"%.0f с, макс %.1f км/ч, отклонение %.2f м" % [st["time"], st["top"], st["off"]])
		check(absf(shift.window.world_mass() - mass0) < 1.0, "масса снега сохраняется на %d км/ч" % kmh,
			"расхождение %.4f кг из %.0f" % [shift.window.world_mass() - mass0, mass0])
	var slow: Dictionary = results[10.0]
	var fast: Dictionary = results[55.0]
	check(fast["stats"]["top"] > 40.0 and fast["stats"]["top"] < 62.0, "рабочая скорость 40-60 км/ч достигается", "%.1f км/ч" % fast["stats"]["top"])
	check(slow["stats"]["cast"] < 50.0, "на малой скорости снег не бросает", "пик %.0f кг/с" % slow["stats"]["cast"])
	check(fast["stats"]["cast"] > 900.0, "на скорости идёт струя", "пик %.2f т/с" % (fast["stats"]["cast"] / 1000.0))
	check(fast["out"][0] > slow["out"][0] + 0.8, "с разгона вал ложится дальше за обочину",
		"средний вынос: медленно %.2f м, быстро %.2f м; дальше 6,5 м: %.0f %% и %.0f %%" % [slow["out"][0], fast["out"][0], slow["out"][3] * 100.0, fast["out"][3] * 100.0])


func sides_test() -> void:
	for angle: float in [-32.0, 32.0]:
		start("fj_road")
		var z: Dictionary = shift.contract["zones"][0][1]
		var s0: float = z["s0"]
		var before := profile(0, s0 + 20.0, s0 + 44.0)
		set_blade(angle)
		drive(0, s0 - 20.0, s0 + 65.0, 0.0, 45.0)
		var out := displaced(before, profile(0, s0 + 20.0, s0 + 44.0))
		# +lat по geo.at - правая сторона дороги по ходу пробега
		var right: bool = angle < 0.0
		var ok: bool = out[1] > out[2] * 2.0 if right else out[2] > out[1] * 2.0
		check(ok, "угол %+d°: снег уходит %s" % [angle, "вправо" if right else "влево"], "прибавка справа %.1f, слева %.1f" % [out[1], out[2]])
		check(l.cast_side == (1.0 if angle > 0.0 else -1.0), "струя на той же стороне, что и снег")
	# подъём отвала и остановка
	set_blade(-32.0, false)
	for i in 90:
		steer_to(0, 1.0, 0.0, 45.0)
	check(l.cast_rate < 20.0 and l.plow_contact < 0.05, "поднятый отвал не бросает снег", "%.1f кг/с" % l.cast_rate)
	for i in 600:
		shift.tick(DT, -1.0 if l.speed > 0.3 else 0.0, 0.0, 0.0, 0.0)
	check(absf(l.speed) < 0.05 and shift.sim.airborne_mass == 0.0, "после остановки весь брошенный снег лёг",
		"в воздухе %.1f кг" % shift.sim.airborne_mass)


## Серпантин Fjellveien вверх и вниз, отвал поднят и опущен.
func pass_test() -> void:
	start("fj_pass")
	var length: float = shift.geo.length(1)
	set_blade(-28.0, false)
	var up := drive(1, 12.0, length - 40.0, 1.4, 40.0)
	check(not up["stopped"] and up["blocked"] == 0, "Скарвшар вверх: вся дорога без упоров",
		"%.0f м за %.0f с, уклон до %.1f %%, мин %.0f км/ч, отклонение %.1f м" % [length - 52.0, up["time"], up["grade"] * 100.0, up["min"], up["off"]])
	check(up["off"] < 3.0, "в поворотах серпантина держится своей дороги", "%.2f м" % up["off"])
	var down := drive(1, length - 30.0, 20.0, 1.4, 32.0)
	check(not down["stopped"] and down["blocked"] == 0, "Скарвшар вниз: спуск без упоров",
		"%.0f с, макс %.1f км/ч, отклонение %.1f м" % [down["time"], down["top"], down["off"]])
	check(down["top"] < 39.0, "на спуске скорость удерживается тормозами и ретардером", "%.1f км/ч" % down["top"])
	var z: Dictionary = shift.contract["zones"][0][1]
	set_blade(-28.0)
	var work := drive(1, z["s0"] - 14.0, z["s1"] + 6.0, 1.2, 40.0)
	check(not work["stopped"] and work["blocked"] == 0, "участок заказа на перевале чистится на подъёме",
		"макс %.1f км/ч, выброс до %.2f т/с" % [work["top"], work["cast"] / 1000.0])
	# глубокий снег нагружает машину
	var loads := {}
	for depth: float in [0.05, 0.5]:
		start("fj_road")
		var zone: Dictionary = shift.contract["zones"][0][1]
		for k in shift.window.nx * shift.window.nz:
			if shift.window.solid[k] == 0:
				shift.window.set_depth(k, depth)
		set_blade(-20.0)
		place(0, zone["s0"], 1.0, 1.5)
		var peak := 0.0
		for i in 420:
			steer_to(0, 1.0, 1.5, 70.0)
			peak = maxf(peak, l.load_ratio)
		loads[depth] = [l.speed * 3.6, peak]
	check(loads[0.5][0] < loads[0.05][0] - 5.0 and loads[0.5][1] > loads[0.05][1] + 0.05, "глубокий снег чувствуется как нагрузка",
		"5 см: %.0f км/ч, нагрузка %.2f; 50 см: %.0f км/ч, нагрузка %.2f" % [loads[0.05][0], loads[0.05][1], loads[0.5][0], loads[0.5][1]])


func brake_test() -> void:
	start("fj_pass")
	# самый крутой участок вниз
	var p: PackedVector3Array = shift.geo.roads[1]["p"]
	var best := 100
	for i in range(100, p.size() - 120):
		if p[i + 30].y - p[i].y > p[best + 30].y - p[best].y:
			best = i
	for brake: bool in [false, true]:
		set_blade(0.0, false)
		place(1, best + 55.0, -1.0, -1.4)
		l.speed = 40.0 / 3.6
		var from: Vector2 = l.front_pos
		var dist := 0.0
		var t := 0.0
		while t < 6.0:
			var at: float = shift.geo.station(1, l.front_pos.x, l.front_pos.y)
			var target: Vector2 = shift.geo.at(1, at - 9.0, -1.4)
			var v: Vector2 = target - l.front_pos
			var err := angle_difference(l.heading, atan2(-v.x, -v.y))
			shift.tick(DT, -1.0 if brake and l.speed > 0.3 else 0.0, clampf(err * 1.7 / maxf(0.01, l.steer_limit(l.speed)), -1.0, 1.0), 0.0, 0.0)
			t += DT
			dist += absf(l.speed) * DT
			if brake and absf(l.speed) < 0.3:
				break
		if brake:
			check(l.speed < 0.35 and dist < 40.0, "торможение с 40 км/ч на спуске", "путь %.1f м, %.1f с, уклон %.1f %%" % [dist, t, l.grade * 100.0])
			for i in 180:
				shift.tick(DT, 0.0, 0.0, 0.0, 0.0)
			check(absf(l.speed) < 0.05, "на уклоне стоит без скатывания")
		else:
			check(l.speed * 3.6 < 48.0, "накатом на спуске ретардер не даёт разогнаться", "%.1f км/ч через 6 с" % (l.speed * 3.6))


func turn_test() -> void:
	start("fj_road")
	l.ground_fn = Callable()
	l.outside_fn = Callable()
	l.circles = [] as Array[Vector3]
	l.stakes = []
	l.sim = null
	l.place(Vector2.ZERO, 0.0)
	var front: Array[Vector2] = []
	var rear: Array[Vector2] = []
	for i in 2400:
		l.tick(DT, 0.6 if l.speed < 2.0 else 0.0, 1.0, Vector2.ZERO, 0.0)
		if i > 600:
			front.append(l.front_pos)
			rear.append(l.hinge())
	var radius := func(points: Array[Vector2]) -> float:
		var box := Rect2(points[0], Vector2.ZERO)
		for q in points:
			box = box.expand(q)
		return (box.size.x + box.size.y) * 0.25
	var rf: float = radius.call(front)
	var rr: float = radius.call(rear)
	check(rf - rr > 1.0, "задняя тележка срезает поворот", "радиус передней оси %.2f м, тележки %.2f м" % [rf, rr])
	check(absf(l.hinge().distance_to(l.front_pos) - 4.6) < 0.001, "рама остаётся цельной: база 4,6 м")
	check(absf(l.model.steer_hubs[0].rotation.y) > 0.4 and absf(l.model.steer_hubs[0].rotation.y - l.model.steer_hubs[1].rotation.y) > 0.05,
		"передние колёса повёрнуты по Аккерману", "%.1f° и %.1f°" % [rad_to_deg(l.model.steer_hubs[0].rotation.y), rad_to_deg(l.model.steer_hubs[1].rotation.y)])
	for angle: float in [-35.0, 35.0]:
		for height: float in [0.012, Loader.BLADE_UP]:
			l.blade_angle = deg_to_rad(angle)
			l.blade_height = height
			l.place(Vector2.ZERO, 0.0)
			var pose = l.blade_pose()
			check(absf(pose.y - height) < 0.01 and absf(pose.z - l.hinge().y + 7.75) < 0.05, "кромка там, где видимый нож (%+d°, %.0f см)" % [angle, height * 100.0],
				"y %.3f, от тележки %.3f м" % [pose.y, pose.z - l.hinge().y])
	var worst := 0.0
	for link: Dictionary in l.model._links:
		if link["type"] == "hyd":
			var a: Vector3 = l.model._to_model(link["a"])
			var b: Vector3 = l.model._to_model(link["b"])
			worst = maxf(worst, maxf(link["eyes"][0].position.distance_to(a), link["eyes"][1].position.distance_to(b)))
	check(worst < 0.001, "гидроцилиндры соединены с обоих концов")


func starts_test() -> void:
	for c: Dictionary in Contracts.LIST:
		start(c["id"])
		var pen: float = l.penetration()
		var from: Vector2 = l.front_pos
		l.blade_height = Loader.BLADE_UP
		l.blade_target = Loader.BLADE_UP
		for i in 90:
			shift.tick(DT, 1.0, 0.0, 0.0, 0.0)
		var went: float = from.distance_to(l.front_pos)
		check(pen < 0.0001 and went > 0.4, "старт заказа %s" % c["id"], "пересечение %.3f, проехал %.1f м" % [pen, went])


func save_test() -> void:
	start("fj_road")
	var z: Dictionary = shift.contract["zones"][0][1]
	set_blade(-32.0)
	drive(0, z["s0"] - 20.0, z["s0"] + 30.0, 1.5, 45.0)
	check(shift.sim.airborne_mass > 100.0, "перед сохранением снег в полёте", "%.0f кг" % shift.sim.airborne_mass)
	var total: float = shift.window.world_mass()
	var pos: Vector2 = l.front_pos
	check(main.save_shift(), "смена с грузовиком сохраняется")
	start("fj_stop")
	check(main.continue_shift(), "сохранение загружается")
	shift = main.shift
	l = shift.loader
	check(l.id == "plow" and l.front_pos.distance_to(pos) < 0.01, "машина и позиция восстановлены")
	check(absf(shift.window.world_mass() - total) < 1.0, "масса снега после загрузки та же", "%.3f кг" % (shift.window.world_mass() - total))
	main.set_physics_process(false)
	main.set_process(false)
	var found: bool = shift.safe_return()
	check(found and l.penetration() < 0.0001, "клавиша R переставляет грузовик")


func audio_test() -> void:
	start("fj_road")
	var z: Dictionary = shift.contract["zones"][0][1]
	set_blade(-32.0)
	place(0, z["s0"] - 30.0, 1.0, 1.5)
	var clean := 0.0
	var deep := 0.0
	var rush := 0.0
	var events := {}
	for i in 900:
		steer_to(0, 1.0, 1.5, 45.0)
		for e: String in l.events:
			events[e] = events.get(e, 0) + 1
			if e == "gear" or e == "plow_in":
				main.audio.truck_event(e, l)
		l.events.clear()
		main.audio.update_truck(DT, l, 0.1)
		var levels: Dictionary = main.audio.truck.levels
		if l.speed > 6.0:
			if l.plow_contact > 0.9:
				deep = maxf(deep, levels["scrape"])
				rush = maxf(rush, levels["rush"])
			elif l.plow_contact < 0.1:
				clean = maxf(clean, levels["scrape"])
	check(deep > 0.4 and rush > 0.3, "вход в снег слышен: гул отвала и струя", "нож %.2f, струя %.2f, по чистому %.2f" % [deep, rush, clean])
	check(events.get("gear", 0) >= 4, "коробка переключает передачи", "%d переключений" % events.get("gear", 0))
	check(events.get("plow_in", 0) >= 1, "удар при входе отвала в снег", "%d" % events.get("plow_in", 0))
	await process_frame
