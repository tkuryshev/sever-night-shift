extends SceneTree
## Автопилот «Нордвика»: проезд всех дорог грейдером и выполнение всех пяти заданий
## настоящей физикой техники и снега. Между проходами машина переставляется (как клавиша R).
##   godot --headless --path . -s res://tests/fjord_play.gd -- [roads|fj_road|fj_quay|...]

const Contracts = preload("res://scripts/game/contracts.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const DT := 1.0 / 60.0

var main: Node
var shift: Node
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, name: String, info: String) -> void:
	print("[%s] %s  %s" % ["PASS" if ok else "FAIL", name, info])
	if not ok:
		failures += 1


func start(id: String, vehicle: String) -> void:
	for i in Contracts.LIST.size():
		if Contracts.LIST[i]["id"] == id:
			main.vehicle_id = vehicle
			main.start_contract(i)
			main.set_physics_process(false)
			main.set_process(false)
			shift = main.shift


## Ведёт переднюю ось по ломаной (pure pursuit). Возвращает статистику.
func follow(path: PackedVector2Array, angle: float, blade_down: bool, look := 3.5) -> Dictionary:
	var l: Loader = shift.loader
	var first := path[1] - path[0]
	l.blade_angle = deg_to_rad(angle)
	l.blade_angle_target = l.blade_angle
	l.blade_height = Loader.BLADE_DOWN if blade_down else Loader.BLADE_UP
	l.blade_target = l.blade_height
	shift._place(path[0], atan2(-first.x, -first.y))
	shift._previous_blade = l.blade_pose()
	var index := 0
	var stuck := 0.0
	var blocked := 0
	var time := 0.0
	var pitch := 0.0
	var retries := 0
	var back := 0.0
	while time < 900.0:
		if back > 0.0:
			# как игрок: сдать назад и взять вал с разгона
			back -= DT
			shift.tick(DT, -1.0, 0.0, 0.0, 0.0)
			time += DT
			continue
		var p := l.front_pos
		while index < path.size() - 1 and p.distance_to(path[index]) < look:
			index += 1
		var to := path[index] - p
		if index >= path.size() - 1 and (to.length() < 0.8 or to.dot(Loader.fwd(l.heading)) < 0.3):
			break
		var error := angle_difference(l.heading, atan2(-to.x, -to.y))
		shift.tick(DT, 1.0, clampf(error * 2.6, -1.0, 1.0), 0.0, 0.0)
		time += DT
		pitch = maxf(pitch, absf(l.grade))
		if l.blocked_contact:
			blocked += 1
		stuck = stuck + DT if absf(l.speed) < 0.08 and time > 3.0 else 0.0
		if stuck > 1.2:
			if retries >= 5:
				break
			retries += 1
			stuck = 0.0
			back = 2.2
	return {"time": time, "blocked": blocked, "left": path[-1].distance_to(l.front_pos), "stuck": retries >= 5, "retries": retries, "grade": pitch, "at": l.front_pos}


func road_path(r: int, from: float, to: float, lat: float, step := 2.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	var sign_dir := signf(to - from)
	var s := from
	while (to - s) * sign_dir > 0.0:
		out.append(shift.geo.at(r, s, lat * sign_dir))
		s += step * sign_dir
	out.append(shift.geo.at(r, to, lat * sign_dir))
	return out


func straight(a: Vector2, b: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := maxi(2, int(a.distance_to(b) / 2.0))
	for i in n + 1:
		out.append(a.lerp(b, float(i) / n))
	return out


func roads() -> void:
	start("fj_road", "grader")
	for r in shift.geo.roads.size():
		var length: float = shift.geo.length(r)
		for way: int in [1, -1]:
			var from := 12.0 if way > 0 else length - 12.0
			var to := length - 9.0 if way > 0 else 9.0
			var stats := follow(road_path(r, from, to, 1.4), 0.0, false, 4.5)
			check(not stats["stuck"] and stats["left"] < 6.0 and stats["blocked"] == 0,
				"грейдер: %s %s" % [shift.geo.roads[r]["name"], "вперёд" if way > 0 else "обратно"],
				"%.0f м за %.0f с, макс. уклон %.1f %%, упоров %d, не доехал %.1f м %s" % [length - 21.0, stats["time"], stats["grade"] * 100.0, stats["blocked"], stats["left"], stats["at"]])


func road_passes(zone: Dictionary, lats: Array, angle: float, lead := 6.0, tail := 5.0) -> void:
	for lat: float in lats:
		var path := road_path(zone["road"], zone["s0"] - lead, zone["s1"] + tail, 0.0)
		for i in path.size():
			path[i] = shift.geo.at(zone["road"], zone["s0"] - lead + i * 2.0 if i < path.size() - 1 else zone["s1"] + tail, lat)
		var stats := follow(path, -signf(lat) * angle, true)
		print("   проход lat %+.1f: %.0f с, осталось %.1f м, упоров %d, %d %%" % [lat, stats["time"], stats["left"], stats["blocked"], int(progress() * 100)])


func lanes(a: Vector2, b: Vector2, offsets: Array, angle := 0.0) -> void:
	for off: Vector2 in offsets:
		if progress() > 0.965:
			break
		var stats := follow(straight(a + off, b + off), angle, true, 2.5)
		print("   полоса %s: %.0f с, осталось %.1f м, упоров %d, отъездов %d, %d %%" % [off, stats["time"], stats["left"], stats["blocked"], stats["retries"], int(progress() * 100)])


func progress() -> float:
	shift.scan(shift.zone_cells.size())
	return shift.progress()


func finish(id: String) -> void:
	var p := progress()
	shift.update_routes(true)
	var report: Dictionary = shift.report()
	check(p >= 0.88, id + ": расчищено не менее 88 %", "%.1f %%, оплата %d ₽, проезды %s, сбито вешек %d" % [p * 100.0, report["pay"], report["routes"], report["stakes"]])
	check(shift.route_open.count(true) == shift.route_open.size(), id + ": проезды открыты", str(report["routes"]))
	check(absf(shift.sim.drift_percent()) < 0.001, id + ": масса снега сохраняется", "%.9f %%, переездов окна %d" % [shift.sim.drift_percent(), shift.window.window_moves])
	# возврат в зелёную зону и сдача
	var back: Rect2 = shift.return_rect
	shift.loader.blade_target = Loader.BLADE_UP
	shift.loader.blade_height = Loader.BLADE_UP
	shift._place(back.get_center() + Loader.fwd(shift.start_heading) * float(shift.loader.spec["lf"]), shift.start_heading)
	for i in 120:
		shift.tick(DT, 0.0, 0.0, 0.0, 0.0)
	check(shift.stopped_in_return > 1.5 and shift.in_return(), id + ": смену можно сдать", "стоим в зоне %.1f с" % shift.stopped_in_return)


func job(id: String) -> void:
	var t0 := Time.get_ticks_msec()
	match id:
		"fj_road":
			start(id, "grader")
			road_passes(shift.contract["zones"][0][1], [1.1, 2.5, -1.1, -2.5], 30.0, 9.0, 7.0)
		"fj_quay":
			start(id, "loader")
			var offs: Array = []
			var x := -12.6
			while x < 28.0:
				offs.append(Vector2(x, 0))
				x += 2.7
			offs.append(Vector2(27.6, 0))
			x = -11.3
			while x < 28.0:
				offs.append(Vector2(x, 0))
				x += 2.7
			lanes(Vector2(0, 99.0), Vector2(0, 126.5), offs)
		"fj_stop":
			start(id, "mini")
			road_passes(shift.contract["zones"][0][1], [-4.55, -5.4], 30.0, 2.0, 3.0)
			lanes(Vector2(-90, 0), Vector2(-75, 0), [Vector2(0, 87.05), Vector2(0, 87.2)], 20.0)
		"fj_church":
			start(id, "loader")
			road_passes(shift.contract["zones"][0][1], [0.7, 1.8, -0.7, -1.8], 28.0, 3.0, 3.0)
			lanes(Vector2(109.2, 0), Vector2(136.0, 0), [Vector2(0, -28.6), Vector2(0, -26.0), Vector2(0, -23.6), Vector2(0, -27.4), Vector2(0, -24.8), Vector2(0, -22.8)])
		"fj_pass":
			start(id, "loader")
			road_passes(shift.contract["zones"][0][1], [0.8, 2.2, -0.8, -2.2], 28.0, 4.0, 2.0)
			var offs: Array = []
			for x: float in [-7.4, -4.8, -2.2, 0.4, 3.0, 5.6, 8.4, -6.1, -3.5, -0.9, 1.7, 4.3, 6.9, -8.2, 9.1, -4.0, 1.0, 5.0]:
				offs.append(Vector2(x, 0))
			lanes(Vector2(0, -527.0), Vector2(0, -561.0), offs)
	finish(id)
	print("   (расчёт %.0f с)" % ((Time.get_ticks_msec() - t0) / 1000.0))


func run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var args := OS.get_cmdline_user_args()
	var list: Array = args if not args.is_empty() else ["roads", "fj_road", "fj_quay", "fj_stop", "fj_church", "fj_pass"]
	for item: String in list:
		if item == "roads":
			roads()
		else:
			job(item)
	print("=== Нарушений: %d ===" % failures)
	quit(1 if failures > 0 else 0)
