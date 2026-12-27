extends SceneTree
## Прохождение заказов настоящим тиком смены: техника ставится в начало полосы и едет с опущенным
## отвалом (манёвры между полосами не имитируются). godot --headless --path . -s res://tests/playthrough.gd
const Loader = preload("res://scripts/vehicle/loader.gd")
const DT := 1.0 / 60.0
var main: Node
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _pass(start: Vector2, heading: float, length: float, angle: float) -> void:
	var shift: Node = main.shift
	var v: Node3D = shift.loader
	var f := Loader.fwd(heading)
	angle = clampf(angle, -v.max_blade_angle(), v.max_blade_angle())
	v.blade_angle = angle
	v.blade_angle_target = angle
	v.blade_height = Loader.BLADE_DOWN
	v.blade_target = Loader.BLADE_DOWN
	v.place(start - f * (-float(v.spec["blade_z"]) - float(v.spec["lf"])), heading)
	if v.penetration() > 0.001:
		if OS.get_cmdline_user_args().has("-v"):
			print("    старт %s занят" % start)
		return
	shift._previous_blade = v.blade_pose()
	if v.is_rotor():
		# Жёлоб в сторону ближайшего края площадки
		var right := Vector2(cos(heading), -sin(heading))
		var side := signf(start.dot(right)) if absf(start.dot(right)) > 0.5 else 1.0
		v.chute_angle = -side * deg_to_rad(90.0)
		v.chute_range = 7.0
	var from: Vector2 = v.front_pos
	var stuck := 0
	for i in 2400:
		if v.front_pos.distance_to(from) >= length:
			break
		shift.tick(DT, 1.0, 0.0, 0.0, 0.0)
		stuck = stuck + 1 if absf(v.speed) < 0.05 else 0
		if v.blocked_contact or stuck > 90:
			break
	if OS.get_cmdline_user_args().has("-v"):
		print("    от %s дл %.0f: прошёл %.1f, блок %s, стоп %d, сопр. колёс %.0f Н, отвала %.0f Н, lift %s" % [start, length, v.front_pos.distance_to(from), v.blocked_contact, stuck, v.wheel_resist_n, v.snow_force_n, str(v.wheel_lift.map(func(x: float) -> int: return int(x * 100)))])
	for i in 20:
		shift.tick(DT, 0.0, 0.0, 0.0, 0.0)

func _plan(location: String, width: float) -> Array:
	var out: Array = []
	var W := PI * 0.5
	var lane := width * 0.6
	match location:
		"road":
			for z: float in [-13.9, -12.2]:
				out.append([Vector2(8.0, z), W, 17.0, 0.0])
			for x: float in [0.0, -1.7, 1.7, -2.7, 2.7]:
				# вверх от въезда и вниз до южного края, снег - к обочинам
				out.append([Vector2(x, 12.5), 0.0, 23.0, 0.6 if x <= 0.0 else -0.6])
				out.append([Vector2(x, 6.0), PI, 12.0, -0.6 if x <= 0.0 else 0.6])
			for z: float in [-13.9, -12.0, -11.4]:
				out.append([Vector2(8.0, z), W, 18.0, 0.0])
			for x: float in [-0.7, 0.7]:
				out.append([Vector2(x, 12.5), 0.0, 25.5, 0.3 if x <= 0.0 else -0.3])
		"courtyard":
			# Гаражный въезд: вдоль ворот, снег в проезд и на газон
			for x: float in [11.4, 9.3, 7.2, 5.0, 3.2]:
				out.append([Vector2(x, 12.0), 0.0, 7.5, 0.55])
			for z: float in [-10.5, -9.2, -10.0]:
				out.append([Vector2(6.6, z), W, 17.0, 0.0])
				out.append([Vector2(1.5, z), -W, 8.0, 0.0])
			for x: float in [0.0, -1.4, 1.4, -2.0, 2.0]:
				out.append([Vector2(x, 12.5), 0.0, 21.5, 0.55 if x <= 0.0 else -0.55])
				out.append([Vector2(x, 6.0), PI, 12.0, -0.55 if x <= 0.0 else 0.55])
			for z: float in [-10.6, -9.3]:
				out.append([Vector2(6.6, z), W, 17.0, 0.0])
			# открыть перекрёстки, засыпанные сходом с поперечных проходов
			for x: float in [-0.6, 0.8]:
				out.append([Vector2(x, 12.5), 0.0, 21.5, 0.4 if x <= 0.0 else -0.4])
			for x: float in [11.0, 8.8]:
				out.append([Vector2(x, 12.0), 0.0, 6.0, 0.55])
		_:
			for z: float in [-13.4, -10.8, -8.4, -5.7, -3.0, -0.3, 2.4, 5.1, 7.8, 9.8]:
				var east := 1.0 if z < -10.0 else (2.0 if z < 2.0 else 3.6)
				out.append([Vector2(east, z), W, east + 9.8, 0.0])
			for x: float in [3.3, 5.9, 7.8]:
				out.append([Vector2(x, -10.0), PI, 17.0, 0.0])
			for x: float in [-2.0, 0.2, 2.2]:
				out.append([Vector2(x, -8.0), PI, 18.0, 0.0])
	return out

func _play(index: int, id: String, required: float) -> void:
	main.vehicle_id = id
	main.start_contract(index)
	main.state = main.State.PAUSE
	var shift: Node = main.shift
	var rounds := 0
	while rounds < 4 and (shift.progress() < 0.95 or rounds < 1):
		rounds += 1
		for p: Array in _plan(shift.contract["location"], shift.loader.spec["blade_w"]):
			var start: Vector2 = p[0]
			if rounds % 2 == 0:
				start += Vector2(0, 0.5) if p[1] != 0.0 else Vector2(0.35, 0)
			_pass(start, p[1], p[2], p[3])
		shift.scan(shift.zone_cells.size())
		var r: Dictionary = shift.report()
		var open: int = shift.route_open.count(true)
		print("  %s/%s круг %d: %.1f%%, маршруты %d/%d, вешки %d, нагребли %s, оплата %d ₽, дрейф %.6f%%" % [shift.contract["id"], id, rounds,
			shift.progress() * 100.0, open, shift.route_open.size(), r["stakes"], str(shift.keep_added.map(func(v: float) -> int: return int(v))), r["pay"], r["drift"]])
	if OS.get_cmdline_user_args().has("-v"):
		var rt = shift.routes
		for j in range(0, rt.cz, 2):
			var line := "z=%5.1f " % rt.center_of(0, j).y
			for i in range(0, rt.cx, 2):
				var k: int = j * rt.cx + i
				line += "#" if rt.static_block[k] else ("s" if rt.snow_block[k] else ("o" if rt.reached[k] else "."))
			print(line)
	var zones := ""
	for z: Array in shift.contract["zones"]:
		zones += "%s %d%%; " % [z[0], int(shift.zone_progress(z[1]) * 100.0)]
	var ok: bool = shift.progress() >= required and absf(shift.sim.drift_percent()) < 0.1
	if not ok:
		failures += 1
	print("[%s] %s / %s: %.1f%% (порог %.0f%%)  %s" % ["PASS" if ok else "FAIL", shift.contract["id"], id, shift.progress() * 100.0, required * 100.0, zones])

func _run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var args := OS.get_cmdline_user_args()
	if args.has("-v"):
		_play(int(args[1]), args[2], 0.88)
		quit()
		return
	var jobs := [[2, "loader"], [2, "mini"], [3, "grader"], [3, "loader"], [2, "rotor"], [0, "rotor"], [0, "mini"], [0, "grader"], [1, "loader"]]
	if args.size() >= 2:
		jobs = [[int(args[0]), args[1]]]
	for job: Array in jobs:
		_play(job[0], job[1], 0.0 if job[1] == "rotor" and job[0] == 0 else 0.88 if (job[1] in ["loader"] or job == [3, "grader"] or job == [2, "mini"]) else 0.5)
	main.audio.silence()
	await create_timer(0.2).timeout
	print("=== Нарушений: %d ===" % failures)
	quit(0 if failures == 0 else 1)
