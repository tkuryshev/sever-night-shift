extends Node3D
## Физика сочленённого погрузчика (кинематика рамы + продольная динамика).
## Состояние: передняя ось, курс передней полурамы, угол излома, скорость.

const Model = preload("res://scripts/vehicle/loader_model.gd")
const SnowSim = preload("res://scripts/sim/snow_sim.gd")

const MASS := 9500.0
const LF := 1.6
const LR := 1.6
const ENGINE_FORCE := 40000.0
const ENGINE_POWER := 85000.0
const TRACTION := 0.45 * MASS * 9.81
const BRAKE_FORCE := 38000.0
const MAX_FORWARD := 4.0
const MAX_REVERSE := 2.4
const MAX_STEER := deg_to_rad(36.0)
const MAX_BLADE_ANGLE := deg_to_rad(35.0)
const BLADE_DOWN := 0.012
const BLADE_UP := 0.55

var model: Model
var front_pos := Vector2(0, 0)
var heading := 0.0
var steer := 0.0
var speed := 0.0
var blade_angle := 0.0
var blade_angle_target := 0.0
var blade_height := BLADE_UP
var blade_target := BLADE_UP
var lights_on := true
var beacon_on := true

# Препятствия: Rect2 в XZ и окружности Vector3(x, z, r)
var rects: Array[Rect2] = []
var circles: Array[Vector3] = []

var load_ratio := 0.0    # 0..1
var slipping := 0.0
var rpm := 0.0
var hydraulic_activity := 0.0
var blocked_contact := false
var snow_force_n := 0.0
var _wheel_prev := PackedVector2Array()
var _wheel_angle := [0.0, 0.0, 0.0, 0.0]
var _smoothed_force := Vector2.ZERO


func _init() -> void:
	model = Model.new()
	add_child(model)


static func fwd(yaw: float) -> Vector2:
	return Vector2(-sin(yaw), -cos(yaw))


func place(pos: Vector2, yaw: float) -> void:
	front_pos = pos
	heading = yaw
	steer = 0.0
	speed = 0.0
	_smoothed_force = Vector2.ZERO
	_apply_pose()
	_wheel_prev = wheel_positions()


func hinge() -> Vector2:
	return front_pos - fwd(heading) * LF


func rear_heading() -> float:
	return heading - steer


func rear_pos() -> Vector2:
	return hinge() - fwd(rear_heading()) * LR


func center() -> Vector3:
	var h := hinge()
	return Vector3(h.x, 0.0, h.y)


func blade_pose() -> SnowSim.Blade:
	## Поза кромки из фактической трансформации видимого инструмента.
	var t := model.edge_marker.global_transform if model.is_inside_tree() else _chain(model.edge_marker)
	var f := -t.basis.z
	return SnowSim.Blade.new(t.origin.x, t.origin.z, atan2(-f.x, -f.z), t.origin.y, Model.BLADE_W, Model.BLADE_H)


func _chain(node: Node3D) -> Transform3D:
	var t := node.transform
	var p := node.get_parent() as Node3D
	while p != null:
		t = p.transform * t
		p = p.get_parent() as Node3D
	return t


func wheel_positions() -> PackedVector2Array:
	var out := PackedVector2Array()
	var h := hinge()
	for spec: Array in [[heading, -1.12, LF], [heading, 1.12, LF], [rear_heading(), -1.12, -LR], [rear_heading(), 1.12, -LR]]:
		var yaw: float = spec[0]
		var right := Vector2(cos(yaw), -sin(yaw))
		out.append(h + right * spec[1] + fwd(yaw) * spec[2])
	return out


func footprint() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var f := fwd(heading)
	var r := fwd(rear_heading())
	var h := hinge()
	out.append(Vector3(front_pos.x, front_pos.y, 1.3))
	var q := h - r * LR
	out.append(Vector3(q.x, q.y, 1.3))
	var tail := h - r * 2.75
	out.append(Vector3(tail.x, tail.y, 1.0))
	var centre := h + f * -Model.BLADE_Z
	var yaw := heading + blade_angle
	var right := Vector2(cos(yaw), -sin(yaw))
	for i in 9:
		var u := (i / 8.0 - 0.5) * (Model.BLADE_W - 0.2)
		var p := centre + right * u - fwd(yaw) * 0.11
		out.append(Vector3(p.x, p.y, 0.14))
	return out


func penetration() -> float:
	var total := 0.0
	for c in footprint():
		var p := Vector2(c.x, c.y)
		for rect in rects:
			var q := Vector2(clampf(p.x, rect.position.x, rect.end.x), clampf(p.y, rect.position.y, rect.end.y))
			var d := p.distance_to(q)
			if d < c.z:
				total += c.z - d
				if d == 0.0:
					total += minf(minf(p.x - rect.position.x, rect.end.x - p.x), minf(p.y - rect.position.y, rect.end.y - p.y))
		for o in circles:
			var d := p.distance_to(Vector2(o.x, o.y))
			if d < c.z + o.z:
				total += c.z + o.z - d
	return total


func tick(dt: float, throttle: float, steering: float, snow_force: Vector2, wheel_drag: float) -> void:
	_smoothed_force = _smoothed_force.lerp(snow_force, minf(1.0, dt * 8.0))
	var forward := fwd(heading)
	var old_pen := penetration()
	# Отвал: гидравлика с ограниченной скоростью
	var old_angle := blade_angle
	var old_height := blade_height
	blade_angle = move_toward(blade_angle, blade_angle_target, deg_to_rad(24.0) * dt)
	blade_height = move_toward(blade_height, blade_target, 0.42 * dt)
	if blade_angle != old_angle and penetration() > old_pen + 0.0005:
		blade_angle = old_angle
		blade_angle_target = old_angle
	hydraulic_activity = 1.0 if (blade_angle != old_angle or blade_height != old_height) else 0.0

	# Руль: излом меняется быстрее на ходу, на месте - медленно, с прокаткой колёс
	var old_steer := steer
	var rate := deg_to_rad(34.0) * clampf(0.3 + absf(speed) * 0.6, 0.0, 1.0)
	if steering != 0.0:
		steer = move_toward(steer, steering * MAX_STEER, rate * dt)
		hydraulic_activity = maxf(hydraulic_activity, 0.6 if steer != old_steer else 0.0)
	elif absf(speed) > 0.2:
		steer = move_toward(steer, 0.0, rate * 0.55 * dt)

	# Продольная динамика
	var resist := 0.03 * MASS * 9.81 + wheel_drag
	var sign_move := signf(speed) if speed != 0.0 else signf(throttle)
	var along_force := -_smoothed_force.dot(forward) * sign_move  # > 0: мешает движению
	var snow_resist := maxf(0.0, along_force) if sign_move > 0.0 else 0.0
	snow_force_n = snow_resist
	resist += snow_resist
	var drive := 0.0
	var brake := 0.0
	if throttle != 0.0:
		if speed * throttle < -0.02:
			brake = BRAKE_FORCE
		else:
			var limit := MAX_FORWARD if throttle > 0.0 else MAX_REVERSE
			var available := minf(ENGINE_FORCE, ENGINE_POWER / maxf(absf(speed), 0.5))
			available *= clampf((limit - absf(speed)) / 0.8, 0.0, 1.0)
			drive = throttle * minf(available, TRACTION)
	else:
		brake = 9000.0
	var v := speed + drive / MASS * dt
	var friction := (resist + brake) / MASS * dt
	v = move_toward(v, 0.0, friction)  # сопротивление не может разогнать в обратную сторону
	speed = v
	slipping = 0.0
	if throttle != 0.0 and absf(speed) < 0.15 and resist > TRACTION * 0.72:
		slipping = clampf(resist / TRACTION - 0.6, 0.2, 1.0)
	load_ratio = lerpf(load_ratio, clampf(snow_resist / 24000.0 + wheel_drag / 30000.0 + (0.8 if blocked_contact else 0.0), 0.0, 1.0), minf(1.0, dt * 6.0))

	# Кинематика сочленённой рамы
	var steer_rate := (steer - old_steer) / dt
	var omega := (speed * sin(steer) + LR * steer_rate) / (LF * cos(steer) + LR)
	var old_pos := front_pos
	var old_heading := heading
	heading = wrapf(heading + omega * dt, -PI, PI)
	front_pos += fwd(heading) * speed * dt
	blocked_contact = false
	var pen := penetration()
	if pen > 0.0005 and pen > old_pen + 0.0002:
		front_pos = old_pos
		heading = old_heading
		steer = old_steer
		blocked_contact = absf(speed) > 0.01 or throttle != 0.0
		speed = 0.0
		if throttle != 0.0:
			slipping = 0.5

	rpm = lerpf(rpm, clampf(absf(throttle) * (0.45 + load_ratio * 0.45) + absf(speed) / MAX_FORWARD * 0.5 + hydraulic_activity * 0.15, 0.0, 1.0), minf(1.0, dt * 4.0))
	_apply_pose()
	_animate_wheels(dt, throttle)


func _animate_wheels(dt: float, throttle: float) -> void:
	var now := wheel_positions()
	if _wheel_prev.size() == 4:
		for i in 4:
			var yaw := heading if i < 2 else rear_heading()
			var travel := (now[i] - _wheel_prev[i]).dot(fwd(yaw))
			travel += signf(throttle) * slipping * 2.5 * dt
			_wheel_angle[i] = wrapf(_wheel_angle[i] - travel / Model.WHEEL_R, -PI, PI)
			model.wheel_spin[i].rotation.x = _wheel_angle[i]
	_wheel_prev = now


func _apply_pose() -> void:
	var h := hinge()
	model.front.transform = Transform3D(Basis(Vector3.UP, heading), Vector3(h.x, 0, h.y))
	model.rear.transform = Transform3D(Basis(Vector3.UP, rear_heading()), Vector3(h.x, 0, h.y))
	model.blade_lift.position.y = blade_height
	model.blade_yaw.rotation.y = blade_angle
	model.steering_wheel.rotation = Vector3(0.55, 0, 0)
	model.steering_wheel.rotate_object_local(Vector3.UP, steer * 4.0)
	model.update_links()


func animate_lights(time: float) -> void:
	model.beacon_rotor.rotation.y = fmod(time * 6.0, TAU)


func get_state() -> Dictionary:
	return {"pos": front_pos, "heading": heading, "steer": steer, "blade_angle": blade_angle,
		"blade_angle_target": blade_angle_target, "blade_height": blade_height, "blade_target": blade_target,
		"lights": lights_on, "beacon": beacon_on}


func set_state(s: Dictionary) -> void:
	place(s["pos"], s["heading"])
	steer = s["steer"]
	blade_angle = s["blade_angle"]
	blade_angle_target = s["blade_angle_target"]
	blade_height = s["blade_height"]
	blade_target = s["blade_target"]
	lights_on = s["lights"]
	beacon_on = s["beacon"]
	model.set_lights(lights_on)
	model.set_beacon(beacon_on)
	_apply_pose()
	_wheel_prev = wheel_positions()
