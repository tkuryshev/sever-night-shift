extends "res://scripts/vehicle/loader.gd"
## Трёхосный грузовик 6×4 с поворотным скоростным отвалом.
##
## Отличия от сочленённой техники: рама жёсткая, поворачивают передние колёса, опорная
## точка кинематики - центр задней тележки (она идёт по меньшему радиусу и срезает
## поворот). heading - курс рамы, steer - угол передних колёс (плюс = влево),
## front_pos - передняя ось. Интерфейс тот же, что у loader.gd.

const TruckModel = preload("res://scripts/vehicle/truck_model.gd")

const IDLE_RPM := 600.0
const GEAR_TOP := [2.2, 3.4, 5.0, 6.8, 9.0, 11.8, 15.2, 19.4]   # м/с при 1900 об/мин
const CRUISE_STEPS := [0.0, 20.0, 40.0, 55.0]                  # км/ч
const LATERAL_GRIP := 0.29
const SPRAY_DRAG := 0.55

var engine_rpm := IDLE_RPM
var gear := 0                  # 0..7 вперёд, -1 задний
var shift_timer := 0.0
var throttle_pedal := 0.0
var brake_pedal := 0.0
var retarder := 0.0            # 0..1
var cruise_kmh := 0.0
var turbo := 0.0               # раскрутка турбины 0..1
var yaw_rate := 0.0
var accel := 0.0

# подвеска кузова
var sway_pitch := 0.0
var sway_roll := 0.0
var _sway_vp := 0.0
var _sway_vr := 0.0

# скоростной выброс (для эффектов и звука)
var cast_rate := 0.0           # кг/с, сглажено
var cast_speed := 0.0          # 0..1: насколько скорость даёт бросать
var cast_side := 0.0           # +1 снег уходит влево, -1 вправо
var cast_total := 0.0          # кг за смену
var plow_contact := 0.0        # 0..1: кромка в снегу
var plow_push := 0.0           # кг в клине
var _packets := 0
var _was_in_snow := false
var _dry_time := 1.0
var _wiper := 0.0
var _wiper_time := 0.0
var _screen_timer := 0.0
var _last_time := 0.0
var spray_history: Array = []   # точки схода за последние ~2 с (для струи)
var spray_time := 0.0


func _make_model() -> Node3D:
	return TruckModel.new()


func rear_heading() -> float:
	return heading


func place(pos: Vector2, yaw: float) -> void:
	gear = 0
	engine_rpm = IDLE_RPM
	throttle_pedal = 0.0
	brake_pedal = 0.0
	cruise_kmh = 0.0
	yaw_rate = 0.0
	accel = 0.0
	sway_pitch = 0.0
	sway_roll = 0.0
	_sway_vp = 0.0
	_sway_vr = 0.0
	cast_rate = 0.0
	cast_speed = 0.0
	plow_contact = 0.0
	_was_in_snow = false
	spray_history.clear()
	super.place(pos, yaw)


func cycle_cruise() -> float:
	var i := CRUISE_STEPS.find(cruise_kmh)
	cruise_kmh = CRUISE_STEPS[(i + 1) % CRUISE_STEPS.size()]
	return cruise_kmh


## Наибольший угол колёс на этой скорости: боковое ускорение не выше ~0,26 g.
func steer_limit(v: float) -> float:
	var full := deg_to_rad(float(spec["steer"]))
	if absf(v) < 1.0:
		return full
	return minf(full, atan(2.5 * float(spec["lf"]) / (v * v)))


func tick(dt: float, throttle: float, steering: float, snow_force: Vector2, wheel_drag: float) -> void:
	if _snap_curr.is_empty() or _rendered:
		_apply_pose()
	_snap_prev = _snapshot()
	_center_prev = hinge()
	_heading_prev = heading
	_rear_prev = heading
	var mass: float = spec["mass"]
	_smoothed_force = _smoothed_force.lerp(snow_force, 1.0 - exp(-dt * 7.0))
	var old_pen := penetration()

	# Гидравлика отвала
	var old_angle := blade_angle
	var old_height := blade_height
	blade_angle = move_toward(blade_angle, blade_angle_target, deg_to_rad(28.0) * dt)
	blade_height = move_toward(blade_height, blade_target, 0.45 * dt)
	hydraulic_activity = 1.0 if absf(blade_angle - old_angle) + absf(blade_height - old_height) > 0.00005 else 0.0
	var old_steer := steer
	var limit := steer_limit(speed)
	var goal := steering * limit
	var rate := deg_to_rad(float(spec["steer_rate"])) * 9.0 / (9.0 + absf(speed))
	if steering == 0.0 or signf(goal) != signf(steer):
		rate = maxf(rate * 1.7, deg_to_rad(14.0))
	steer = move_toward(steer, goal if absf(speed) > 0.05 or steering != 0.0 else steer, rate * dt)
	if absf(steer) > limit:
		steer = move_toward(steer, signf(steer) * limit, deg_to_rad(40.0) * dt)

	# Педали
	var drive_dir := 0.0
	var pedal := 0.0
	var braking := 0.0
	if throttle > 0.0:
		if speed < -0.15:
			braking = throttle
		else:
			drive_dir = 1.0
			pedal = throttle
	elif throttle < 0.0:
		if speed > 0.25:
			braking = -throttle
			cruise_kmh = 0.0
		else:
			drive_dir = -1.0
			pedal = -throttle
	var cruise := cruise_kmh / 3.6
	if drive_dir == 0.0 and braking == 0.0 and cruise > 0.0 and speed > -0.1:
		drive_dir = 1.0
		pedal = clampf((cruise - speed) * 0.9 + (0.25 if speed > cruise - 0.6 else 0.0), 0.0, 1.0)
	elif drive_dir > 0.0 and cruise > 0.0 and speed > cruise:
		pedal = 0.0
	throttle_pedal = move_toward(throttle_pedal, pedal, dt * (2.2 if pedal > throttle_pedal else 5.0))
	brake_pedal = move_toward(brake_pedal, braking, dt * 3.5)

	# Коробка-автомат
	shift_timer = maxf(0.0, shift_timer - dt)
	var av := absf(speed)
	if drive_dir < 0.0 or speed < -0.1:
		gear = -1
	elif gear < 0:
		gear = 0
	var top: float = 3.2 if gear < 0 else GEAR_TOP[gear]
	var shaft := av / top * 1900.0
	if shift_timer <= 0.0 and gear >= 0:
		if shaft > 1500.0 + throttle_pedal * 250.0 and gear < GEAR_TOP.size() - 1:
			gear += 1
			shift_timer = 0.42
			events.append("gear")
		elif gear > 0 and av / GEAR_TOP[gear - 1] * 1900.0 < 1150.0 + throttle_pedal * 350.0:
			gear -= 1
			shift_timer = 0.3
	var rpm_goal := maxf(IDLE_RPM, shaft)
	rpm_goal = maxf(rpm_goal, IDLE_RPM + throttle_pedal * 650.0 * clampf(1.0 - av / 5.0, 0.0, 1.0))
	if shift_timer > 0.12:
		rpm_goal = minf(rpm_goal, engine_rpm - 250.0)
	engine_rpm = lerpf(engine_rpm, clampf(rpm_goal, IDLE_RPM, 2100.0), 1.0 - exp(-dt * 9.0))
	turbo = lerpf(turbo, throttle_pedal * clampf((engine_rpm - 700.0) / 700.0, 0.0, 1.0), 1.0 - exp(-dt * 2.2))

	# Силы
	var forward := fwd(heading)
	var direction := signf(speed) if absf(speed) > 0.01 else drive_dir
	wheel_resist_n = _wheel_resistance(direction) * 0.24
	var snow := maxf(0.0, -_smoothed_force.dot(forward) * direction) * lerpf(1.0, 0.4, cast_speed)
	snow_force_n = snow
	var resist := 0.016 * mass * G + wheel_drag + wheel_resist_n + snow + 3.8 * speed * speed
	var traction: float = spec["grip"] * mass * 0.66 * G
	var available := minf(spec["force"], float(spec["power"]) * 0.9 / maxf(av, 0.8))
	var top_speed: float = spec["max_fwd"] if drive_dir >= 0.0 else spec["max_rev"]
	available *= clampf((top_speed - av) / 0.9, 0.0, 1.0)
	if shift_timer > 0.1:
		available *= 0.2
	var drive := drive_dir * throttle_pedal * minf(available, traction)
	var brake := brake_pedal * float(spec["brake"])
	retarder = 0.0
	if drive_dir == 0.0:
		if av < 0.35:
			brake += mass * 0.9
		else:
			# моторный тормоз и ретардер; на спуске сами добавляют удерживающее усилие
			var hold := 0.022 * mass * G
			if ground_fn.is_valid() and grade * signf(speed) < -0.02:
				hold = minf(absf(grade), 0.095) * mass * G
			retarder = clampf(hold / (0.095 * mass * G), 0.0, 1.0)
			brake += hold
	var v := speed + drive / mass * dt
	if ground_fn.is_valid():
		v -= G * grade / sqrt(1.0 + grade * grade) * dt
		if drive_dir == 0.0 and av < 0.35:
			brake += mass * G * absf(grade)
	var before := speed
	speed = move_toward(v, 0.0, (resist + brake) / mass * dt)
	slipping = 0.0
	if drive_dir != 0.0 and av < 0.2 and throttle_pedal > 0.5 and resist > minf(traction, spec["force"]) * 0.75:
		slipping = clampf(resist / traction - 0.55, 0.2, 1.0)
	accel = lerpf(accel, (speed - before) / dt, 1.0 - exp(-dt * 10.0))
	load_ratio = lerpf(load_ratio, clampf(resist / (float(spec["force"]) * 0.8) - 0.05 + throttle_pedal * clampf(av / 14.0, 0.0, 0.35)
		+ (0.8 if blocked_contact else 0.0), 0.0, 1.0), 1.0 - exp(-dt * 5.0))

	# Кинематика: рулят передние колёса
	var lf: float = spec["lf"]
	var omega := speed * tan(steer) / lf
	if absf(speed) > 1.0:
		# косой отвал тянет нос в сторону, противоположную сходу снега
		omega -= sin(blade_angle) * snow * 1.6e-6 * signf(speed)
		var grip := LATERAL_GRIP * (1.0 - brake_pedal * 0.35)
		var most := grip * G / absf(speed)
		if absf(omega) > most:
			slipping = maxf(slipping, clampf(absf(omega) / most - 1.0, 0.1, 0.6))
			omega = clampf(omega, -most, most)
	var old_pos := front_pos
	var old_heading := heading
	var was_blocked := blocked_contact
	var axle := hinge()
	heading = wrapf(heading + omega * dt, -PI, PI)
	front_pos = axle + fwd(heading) * speed * dt + fwd(heading) * lf
	yaw_rate = omega
	blocked_contact = false
	var pen := penetration()
	if pen > 0.0005 and pen > old_pen + 0.0002:
		front_pos = old_pos
		heading = old_heading
		steer = old_steer
		yaw_rate = 0.0
		blocked_contact = absf(speed) > 0.01 or throttle != 0.0
		if absf(speed) > 0.35 and not was_blocked:
			events.append("clang")
			_sway_vp -= clampf(speed * 0.025, -0.25, 0.25)
		speed = 0.0
		cruise_kmh = 0.0
		if throttle != 0.0:
			slipping = 0.4
	_hit_stakes()
	_settle(dt)

	# Кузов на подвеске
	var target_pitch := clampf(accel * 0.0065, -0.03, 0.022)
	var target_roll := clampf(-speed * yaw_rate * 0.011, -0.035, 0.035)
	_sway_vp += ((target_pitch - sway_pitch) * 45.0 - _sway_vp * 6.5) * dt
	_sway_vr += ((target_roll - sway_roll) * 32.0 - _sway_vr * 5.0) * dt
	if absf(speed) > 2.0:
		# мелкая тряска от наледи и ударов ножей
		var rough := clampf(absf(speed) / 14.0, 0.0, 1.0) * (0.35 + plow_contact * 0.65)
		_sway_vp += randf_range(-1.0, 1.0) * rough * 0.012
		_sway_vr += randf_range(-1.0, 1.0) * rough * 0.014
	sway_pitch += _sway_vp * dt
	sway_roll += _sway_vr * dt

	rpm = clampf((engine_rpm - IDLE_RPM) / 1400.0, 0.0, 1.0)
	_apply_pose()
	_animate_wheels(dt, throttle)
	_snap_curr = _snapshot()


func _animate_wheels(dt: float, throttle: float) -> void:
	var now := wheel_positions()
	if _wheel_prev.size() == 4:
		var forward := fwd(heading)
		for i in 4:
			var f := fwd(heading + steer) if i < 2 else forward
			var travel := (now[i] - _wheel_prev[i]).dot(f)
			travel += signf(throttle) * slipping * 2.5 * dt
			_wheel_angle[i] = wrapf(_wheel_angle[i] - travel / float(spec["wheel_r"]), -PI, PI)
		for i in 6:
			model.wheel_spin[i].rotation.x = _wheel_angle[[0, 1, 2, 3, 2, 3][i]]
	_wheel_prev = now


func _apply_pose() -> void:
	var h := hinge()
	var lf: float = spec["lf"]
	var front_y := axle_lift(true)
	var rear_y := axle_lift(false)
	var pitch := atan2(front_y - rear_y, lf)
	var roll := atan2((wheel_lift[1] - wheel_lift[0] + wheel_lift[3] - wheel_lift[2]) * 0.5, float(spec["track"]) * 2.0)
	var base := Transform3D(Basis(Vector3.UP, heading) * Basis(Vector3.RIGHT, pitch) * Basis(Vector3.BACK, roll * 0.5), Vector3(h.x, rear_y, h.y))
	model.front.transform = base
	var pivot := Vector3(0, 1.05, -2.3)
	var tilt := Basis(Vector3.RIGHT, sway_pitch) * Basis(Vector3.BACK, sway_roll + roll * 0.35)
	model.rear.transform = base * Transform3D(tilt, pivot - tilt * pivot)
	var bz: float = spec["blade_z"]
	var ground := maxf(0.0, front_y - 0.07)
	model.blade_lift.position.y = (blade_height + ground - rear_y + bz * sin(pitch)) / cos(pitch)
	model.blade_lift.rotation.x = -pitch
	model.blade_yaw.rotation.y = blade_angle
	# Аккерман: внутреннее колесо повёрнуто сильнее наружного
	var t := tan(steer) / lf
	var half := float(spec["track"])
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		model.steer_hubs[i].rotation.y = atan(t * lf / maxf(0.2, 1.0 + side * half * t))
	model.steering_wheel.rotation = Vector3(0.62, 0, 0)
	model.steering_wheel.rotate_object_local(Vector3.UP, steer * 14.0)
	model.update_links()
	if ground_fn.is_valid():
		transform = _terrain_transform()
	_rendered = false


func _moving_nodes() -> Array:
	var out: Array = [self, model.front, model.rear, model.blade_lift, model.blade_yaw, model.steering_wheel]
	out.append_array(model.wheel_spin)
	out.append_array(model.steer_hubs)
	return out


# ------------------------------------------------------------ Скоростной выброс

## Положение комка через t секунд: баллистика с линейным сопротивлением воздуха.
static func ballistic(p0: Vector3, v0: Vector3, t: float) -> Vector3:
	var k := SPRAY_DRAG
	var e := (1.0 - exp(-k * t)) / k
	return Vector3(p0.x + v0.x * e, p0.y + (v0.y + G / k) * e - G * t / k, p0.z + v0.z * e)


static func flight_time(y0: float, vy: float) -> float:
	var t := 0.1
	while t < 3.0 and ballistic(Vector3(0, y0, 0), Vector3(0, vy, 0), t).y > 0.0:
		t += 0.05
	return t


## Начальная скорость снега: вбок, вверх и часть скорости машины вперёд.
func throw_velocity() -> Vector3:
	return Vector3(2.4 + 7.2 * cast_speed, 1.8 + 3.4 * cast_speed, absf(speed) * 0.42)


func after_snow(dt: float, snow_sim: SnowSim, blade: SnowSim.Blade) -> void:
	var down := blade_height < 0.14
	var angle_factor := clampf(absf(blade_angle) / deg_to_rad(22.0), 0.0, 1.0)
	cast_speed = smoothstep(2.8, 12.5, speed) if down else 0.0
	var factor := cast_speed * angle_factor
	if absf(blade_angle) > 0.02:
		cast_side = signf(blade_angle)
	elif cast_side == 0.0:
		cast_side = -1.0
	var hw := blade.width * 0.5
	var taken := 0.0
	var pack := 0.0
	if factor > 0.01:
		# ось u отвала смотрит вправо; снег уходит к концу со стороны cast_side
		var su := -cast_side
		var near := snow_sim.scoop(blade, minf(su * -0.3, su * (hw + 0.8)), maxf(su * -0.3, su * (hw + 0.8)), 1.15, 1.0 - exp(-dt * 34.0 * factor))
		var far := snow_sim.scoop(blade, minf(su * -(hw + 0.15), su * -0.3), maxf(su * -(hw + 0.15), su * -0.3), 1.0, 1.0 - exp(-dt * 9.0 * factor))
		taken = near + far
		pack = taken
	cast_total += taken
	cast_rate = lerpf(cast_rate, taken / maxf(dt, 0.001), 1.0 - exp(-dt * 9.0))
	_packets += 1
	if pack > 0.0:
		var yaw := blade.yaw
		var right := Vector2(cos(yaw), -sin(yaw))
		var end := Vector2(blade.x, blade.z) + right * (-cast_side * hw)
		var travel := fwd(heading)
		var side := Vector2(travel.y, -travel.x) * cast_side   # влево от курса при +1
		var v := throw_velocity()
		var spread: float = [0.78, 1.12, 0.95, 0.62, 1.02][_packets % 5]
		var t := flight_time(0.95, v.y)
		var reach := ballistic(Vector3.ZERO, Vector3(v.x * spread, 0, v.z), t)
		var land := end + side * (0.5 + reach.x) + travel * reach.z
		# в стену дома снег не проходит: падает перед ней
		for i in 4:
			var k := snow_sim.index_at(land.x, land.y)
			if k < 0 or snow_sim.solid[k] == 0:
				break
			land = land.lerp(end + side * 0.7, 0.4)
		snow_sim.launch(pack, land.x, land.y, t)

	_record_spray(dt, blade, factor)
	plow_push = snow_sim.berm_mass
	var in_snow := down and snow_sim.sample_height(blade.x - sin(blade.yaw) * 0.25, blade.z - cos(blade.yaw) * 0.25) > blade.y + 0.05
	var deep := down and (in_snow or snow_sim.flow_rate > 40.0 or taken / maxf(dt, 0.001) > 60.0)
	plow_contact = move_toward(plow_contact, 1.0 if deep and absf(speed) > 0.1 else 0.0, dt * (6.0 if deep else 2.5))
	if deep and not _was_in_snow and absf(speed) > 1.0 and _dry_time > 0.45:
		events.append("plow_in")
		_sway_vp -= clampf(speed * 0.006, 0.0, 0.07)
		_sway_vr += cast_side * clampf(speed * 0.004, 0.0, 0.05)
	_dry_time = 0.0 if deep else _dry_time + dt
	_was_in_snow = deep


## Где и с какой скоростью сейчас сходит снег - в мировых координатах.
func _record_spray(dt: float, blade: SnowSim.Blade, factor: float) -> void:
	spray_time += dt
	var right := Vector2(cos(blade.yaw), -sin(blade.yaw))
	var end := Vector2(blade.x, blade.z) + right * (-cast_side * blade.width * 0.5)
	var ground := _base_height(end)
	var travel := fwd(heading)
	var v := throw_velocity()
	spray_history.append({
		"t": spray_time,
		"end": Vector3(end.x, ground + blade.y, end.y),
		"along": Vector3(right.x, 0, right.y) * cast_side,
		"side": Vector3(travel.y, 0, -travel.x) * cast_side,
		"fwd": Vector3(travel.x, 0, travel.y),
		"v": v,
		"ground": ground,
		"flight": flight_time(1.0, v.y),
		"power": clampf(cast_rate / 1100.0, 0.0, 1.0) if factor > 0.01 else 0.0,
	})
	if spray_history.size() > 140:
		spray_history.pop_front()


# ------------------------------------------------------------ Анимация кабины

func animate_lights(time: float) -> void:
	var dt := clampf(time - _last_time, 0.0, 0.1)
	_last_time = time
	for rotor: Node3D in model.beacon_rotors:
		rotor.rotation.y = fmod(time * 7.5, TAU)
	# Маяки: двойная вспышка
	if beacon_on:
		var phase := fmod(time * 2.4, 1.0)
		var flash := phase < 0.12 or (phase > 0.22 and phase < 0.34)
		model.beacon_mat.emission_energy_multiplier = 5.0 if flash else 1.1
	# Дворники включаются при снежной пыли и плавно паркуются
	var wet := 1.0 if cast_rate > 250.0 else 0.0
	_wiper = move_toward(_wiper, maxf(wet, 0.0), dt * (2.0 if wet > 0.0 else 0.12))
	if _wiper > 0.0 or _wiper_time > 0.0:
		_wiper_time += dt * 0.85
		if _wiper <= 0.0 and fmod(_wiper_time, 1.0) < 0.05:
			_wiper_time = 0.0
	var sweep := (1.0 - cos(fmod(_wiper_time, 1.0) * TAU)) * 0.5
	for w: Node3D in model.wipers:
		w.rotation.z = -1.32 + sweep * 1.75
	model.needle_speed.rotation.z = deg_to_rad(225.0 - clampf(absf(speed) * 3.6 / 100.0, 0.0, 1.0) * 270.0)
	model.needle_rpm.rotation.z = deg_to_rad(225.0 - clampf(engine_rpm / 2400.0, 0.0, 1.0) * 270.0)
	model.joystick.rotation = Vector3(clampf((blade_target - blade_height) * 2.0, -0.3, 0.3), 0, clampf((blade_angle_target - blade_angle) * 2.0, -0.3, 0.3))
	model.brake_mat.emission_energy_multiplier = 3.2 if brake_pedal > 0.05 else 0.3
	model.set_caked(clampf(cast_total / 14000.0, 0.0, 1.0))
	_screen_timer -= dt
	if _screen_timer <= 0.0:
		_screen_timer = 0.12
		var side := "ПРЯМО" if absf(blade_angle) < 0.02 else ("◄ ВЛЕВО" if blade_angle > 0.0 else "ВПРАВО ►")
		model.screen_text.text = "ОТВАЛ %+d°\n%s\n%s %d см\nВЫБРОС %.1f т/с" % [roundi(rad_to_deg(blade_angle)), side,
			"▲" if blade_height > 0.2 else "▼", roundi(blade_height * 100.0), cast_rate / 1000.0]
		model.dash_text.text = "%d  %s%s" % [roundi(absf(speed) * 3.6), "R" if gear < 0 else "D%d" % (gear + 1),
			"  ◔%d" % cruise_kmh if cruise_kmh > 0.0 else ""]


func get_state() -> Dictionary:
	var s := super.get_state()
	s["cast_total"] = cast_total
	return s


func set_state(s: Dictionary) -> void:
	super.set_state(s)
	cast_total = s.get("cast_total", 0.0)
