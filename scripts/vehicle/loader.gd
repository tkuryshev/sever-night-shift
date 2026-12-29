extends Node3D
## Физика сочленённой техники (кинематика рамы + продольная динамика + колёса в снегу).
## Состояние: передняя ось, курс передней полурамы, угол излома, скорость.
## Поза физики пишется в узлы на 60 Гц; кадры между тиками интерполируются (render_pose).

const Model = preload("res://scripts/vehicle/loader_model.gd")
const FleetModel = preload("res://scripts/vehicle/fleet_models.gd")
const Specs = preload("res://scripts/vehicle/specs.gd")
const SnowSim = preload("res://scripts/sim/snow_sim.gd")

# Значения погрузчика (базовая машина); фактические берутся из spec.
const LF := 1.6
const LR := 1.6
const MAX_FORWARD := 4.0
const MAX_REVERSE := 2.4
const MAX_STEER := deg_to_rad(36.0)
const MAX_BLADE_ANGLE := deg_to_rad(35.0)
const BLADE_DOWN := 0.012
const BLADE_UP := 0.55
const G := 9.81

var id := "loader"
var spec: Dictionary
var model: Model
var sim: SnowSim          # если задан, колёса чувствуют снег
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
var chute_angle := deg_to_rad(80.0)   # ротор: от курса, плюс = влево
var chute_range := 5.5

# Препятствия: Rect2 в XZ и окружности Vector3(x, z, r)
var rects: Array[Rect2] = []
var circles: Array[Vector3] = []
var curbs: Array = []        # [Rect2, высота]: можно переехать, отвал задевает
var stakes: Array = []       # Vector2: лёгкие вешки, ломаются
var stakes_down := {}
var events: Array[String] = []   # "clang", "curb", "stake", "blade_curb"

var load_ratio := 0.0    # 0..1
var slipping := 0.0
var rpm := 0.0
var hydraulic_activity := 0.0
var blocked_contact := false
var snow_force_n := 0.0
var wheel_resist_n := 0.0
var rotor_load := 0.0
var wheel_lift := [0.0, 0.0, 0.0, 0.0]    # на сколько каждое колесо поднято над асфальтом, м
var wheel_sink := [0.0, 0.0, 0.0, 0.0]    # глубина продавливания свежего снега, м
var _on_curb := [false, false, false, false]
var _wheel_prev := PackedVector2Array()
var _wheel_angle := [0.0, 0.0, 0.0, 0.0]
var _smoothed_force := Vector2.ZERO
var _snap_prev: Array = []
var _snap_curr: Array = []
var _rendered := false
var _center_prev := Vector2.ZERO
var _heading_prev := 0.0
var _rear_prev := 0.0
var render_center := Vector3.ZERO
var render_heading := 0.0
var render_rear_heading := 0.0
var ground_fn := Callable()    # высота основания (рельеф); пусто - ровная площадка
var outside_fn := Callable()   # вне разрешённой зоны
var grade := 0.0               # уклон по ходу: > 0 подъём


func _init(vehicle_id := "loader") -> void:
	id = vehicle_id if Specs.LIST.has(vehicle_id) else "loader"
	spec = Specs.get_spec(id)
	model = _make_model()
	add_child(model)


func _make_model() -> Node3D:
	return Model.new() if id == "loader" else FleetModel.create(id)


## Что техника делает со снегом сверх толкания отвалом (грузовик - скоростной выброс).
func after_snow(_dt: float, _sim: SnowSim, _blade: SnowSim.Blade) -> void:
	pass


static func create(vehicle_id: String) -> Node3D:
	if Specs.LIST.get(vehicle_id, {}).get("truck", false):
		return load("res://scripts/vehicle/truck.gd").new(vehicle_id)
	return load("res://scripts/vehicle/loader.gd").new(vehicle_id)


static func fwd(yaw: float) -> Vector2:
	return Vector2(-sin(yaw), -cos(yaw))


func is_rotor() -> bool:
	return spec.get("rotor", false)


func max_blade_angle() -> float:
	return deg_to_rad(spec["blade_angle"])


func place(pos: Vector2, yaw: float) -> void:
	front_pos = pos
	heading = yaw
	steer = 0.0
	speed = 0.0
	_smoothed_force = Vector2.ZERO
	wheel_lift = [0.0, 0.0, 0.0, 0.0]
	wheel_sink = [0.0, 0.0, 0.0, 0.0]
	_wheel_prev = wheel_positions()
	_settle(10.0)
	_apply_pose()
	_wheel_prev = wheel_positions()
	reset_interpolation()


func hinge() -> Vector2:
	return front_pos - fwd(heading) * float(spec["lf"])


func rear_heading() -> float:
	return heading - steer


func rear_pos() -> Vector2:
	return hinge() - fwd(rear_heading()) * float(spec["lr"])


func center() -> Vector3:
	var h := hinge()
	return Vector3(h.x, _base_height(h), h.y)


func _base_height(p: Vector2) -> float:
	return float(ground_fn.call(p.x, p.y)) if ground_fn.is_valid() else 0.0


## Наклон всей машины по рельефу вокруг точки под шарниром.
func _terrain_transform() -> Transform3D:
	var h := hinge()
	var lf: float = spec["lf"]
	var lr: float = spec["lr"]
	var track: float = spec["track"]
	var f := fwd(heading)
	var right := Vector2(-f.y, f.x)
	var ahead := _base_height(h + f * lf)
	var behind := _base_height(h - fwd(rear_heading()) * lr)
	grade = (ahead - behind) / (lf + lr)
	var side := (_base_height(h + right * track) - _base_height(h - right * track)) / (2.0 * track)
	var normal := Vector3(-f.x * grade - right.x * side, 1.0, -f.y * grade - right.y * side).normalized()
	var basis := Basis(Quaternion(Vector3.UP, normal))
	var y := lerpf(behind, ahead, lr / (lf + lr))
	return Transform3D(basis, Vector3(h.x, y, h.y) - basis * Vector3(h.x, 0, h.y))


func blade_pose() -> SnowSim.Blade:
	## Поза кромки из фактической трансформации видимого инструмента.
	if _rendered:
		_apply_pose()
	# Без учёта наклона рельефа: высота кромки нужна относительно основания под снегом
	var t := _chain(model.edge_marker)
	var f := -t.basis.z
	return SnowSim.Blade.new(t.origin.x, t.origin.z, atan2(-f.x, -f.z), t.origin.y, spec["blade_w"], spec["blade_h"])


func _chain(node: Node3D) -> Transform3D:
	var t := node.transform
	var p := node.get_parent() as Node3D
	while p != null and p != self:
		t = p.transform * t
		p = p.get_parent() as Node3D
	return t


func wheel_positions() -> PackedVector2Array:
	var out := PackedVector2Array()
	var h := hinge()
	var lf: float = spec["lf"]
	var lr: float = spec["lr"]
	var tr: float = spec["track"]
	for w: Array in [[heading, -tr, lf], [heading, tr, lf], [rear_heading(), -tr, -lr], [rear_heading(), tr, -lr]]:
		var yaw: float = w[0]
		var right := Vector2(cos(yaw), -sin(yaw))
		out.append(h + right * w[1] + fwd(yaw) * w[2])
	return out


func footprint() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var f := fwd(heading)
	var r := fwd(rear_heading())
	var h := hinge()
	for b: Array in spec["body"]:
		var p: Vector2 = h + (f if b[0] == "f" else r) * float(b[1])
		out.append(Vector3(p.x, p.y, b[2]))
	var centre := h + f * -float(spec["blade_z"])
	var yaw := heading + blade_angle
	var right := Vector2(cos(yaw), -sin(yaw))
	var width: float = spec["blade_w"]
	for i in 9:
		var u := (i / 8.0 - 0.5) * (width - 0.2)
		var p := centre + right * u - fwd(yaw) * (0.11 if not is_rotor() else 0.3)
		out.append(Vector3(p.x, p.y, 0.14))
	return out


func penetration() -> float:
	var total := 0.0
	var foot := footprint()
	for n in foot.size():
		var c := foot[n]
		var p := Vector2(c.x, c.y)
		if outside_fn.is_valid() and outside_fn.call(p.x, p.y):
			total += 0.25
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
		# Опущенный отвал упирается в бордюр; поднятый проходит над ним
		if n >= foot.size() - 9:
			for curb: Array in curbs:
				if blade_height < float(curb[1]) - 0.01 and (curb[0] as Rect2).grow(0.05).has_point(p):
					total += 0.05 + c.z
	return total


func clearance(direction: float, limit := 2.5) -> float:
	## Расстояние по прямой до первого препятствия вперёд (+1) или назад (-1).
	var saved := front_pos
	var start := penetration()
	var f := fwd(heading) * direction
	var found := limit
	var d := 0.1
	while d <= limit:
		front_pos = saved + f * d
		if penetration() > start + 0.001:
			found = d - 0.1
			break
		d += 0.1
	front_pos = saved
	return found


func _support(p: Vector2) -> Array:
	## [высота опоры колеса, высота нетронутой поверхности, плотность]
	var top := 0.0
	var h := 0.0
	var rho := 200.0
	if sim != null:
		h = sim.sample_height(p.x, p.y)
		var k := sim.index_at(p.x, p.y)
		if k >= 0:
			rho = sim.rho[k]
		# Чем плотнее снег, тем меньше в нём тонет колесо
		var firm := clampf(remap(rho, 200.0, 390.0, 0.3, 0.88), 0.3, 0.9)
		top = minf(h * firm, float(spec["wheel_r"]) * 0.95)
	for curb: Array in curbs:
		if (curb[0] as Rect2).has_point(p):
			top = maxf(top, curb[1])
			h = maxf(h, curb[1])
	return [top, h, rho]


func _settle(dt: float) -> void:
	var now := wheel_positions()
	for i in 4:
		var s := _support(now[i])
		var target: float = s[0]
		var curb_now := false
		for curb: Array in curbs:
			if (curb[0] as Rect2).has_point(now[i]):
				curb_now = true
		if curb_now and not _on_curb[i] and dt < 1.0 and absf(speed) > 0.2:
			events.append("curb")
			speed *= 0.55
		_on_curb[i] = curb_now
		wheel_lift[i] = move_toward(wheel_lift[i], target, dt * (0.3 + absf(speed) * 0.45))
		wheel_sink[i] = maxf(0.0, float(s[1]) - target)


func _wheel_resistance(direction: float) -> float:
	## Работа колёс в снегу перед ними: продавливание и подъём на кучу.
	if direction == 0.0 or sim == null:
		return 0.0
	var now := wheel_positions()
	var total := 0.0
	var r: float = spec["wheel_r"]
	var deep := 0.15 * float(spec["ride"])   # мелкий снег колесу безразличен
	for i in 4:
		var yaw := heading if i < 2 else rear_heading()
		var probe := r * 0.85
		var ahead := _support(now[i] + fwd(yaw) * direction * probe)
		var sink := maxf(0.0, float(ahead[1]) - float(ahead[0]))
		var rise := maxf(0.0, float(ahead[0]) - float(wheel_lift[i]) - 0.07)
		var f := maxf(0.0, sink - deep) * 1.8 + minf(1.0, rise / probe) * 0.75 / float(spec["ride"])
		total += float(spec["mass"]) * G * 0.25 * f
	return total


func axle_lift(front_axle: bool) -> float:
	var i := 0 if front_axle else 2
	return (wheel_lift[i] + wheel_lift[i + 1]) * 0.5


func tick(dt: float, throttle: float, steering: float, snow_force: Vector2, wheel_drag: float) -> void:
	if _snap_curr.is_empty() or _rendered:
		_apply_pose()
	_snap_prev = _snapshot()
	_center_prev = hinge()
	_heading_prev = heading
	_rear_prev = rear_heading()
	var mass: float = spec["mass"]
	_smoothed_force = _smoothed_force.lerp(snow_force, 1.0 - exp(-dt * 8.0))
	var forward := fwd(heading)
	var old_pen := penetration()
	# Отвал: гидравлика с ограниченной скоростью
	var old_angle := blade_angle
	var old_height := blade_height
	blade_angle = move_toward(blade_angle, blade_angle_target, deg_to_rad(24.0) * dt)
	blade_height = move_toward(blade_height, blade_target, 0.42 * dt)
	if (blade_angle != old_angle or blade_height < old_height) and penetration() > old_pen + 0.0005:
		blade_angle = old_angle
		blade_angle_target = old_angle
		blade_height = old_height
		blade_target = old_height
	hydraulic_activity = 1.0 if (blade_angle != old_angle or blade_height != old_height) else 0.0

	# Руль: излом меняется быстрее на ходу, на месте - медленно, с прокаткой колёс
	var old_steer := steer
	var max_steer := deg_to_rad(spec["steer"])
	var rate := deg_to_rad(spec["steer_rate"]) * clampf(0.3 + absf(speed) * 0.6, 0.0, 1.0)
	if steering != 0.0:
		steer = move_toward(steer, steering * max_steer, rate * dt)
		hydraulic_activity = maxf(hydraulic_activity, 0.6 if steer != old_steer else 0.0)
	elif absf(speed) > 0.2:
		steer = move_toward(steer, 0.0, rate * 0.55 * dt)

	# Продольная динамика
	var sign_move := signf(speed) if speed != 0.0 else signf(throttle)
	wheel_resist_n = _wheel_resistance(sign_move)
	var resist := 0.03 * mass * G + wheel_drag + wheel_resist_n
	var along_force := -_smoothed_force.dot(forward) * sign_move  # > 0: мешает движению
	snow_force_n = maxf(0.0, along_force)
	resist += snow_force_n
	var traction: float = spec["grip"] * mass * G
	var drive := 0.0
	var brake := 0.0
	if throttle != 0.0:
		if speed * throttle < -0.02:
			brake = spec["brake"]
		else:
			var limit: float = spec["max_fwd"] if throttle > 0.0 else spec["max_rev"]
			var available := minf(spec["force"], spec["power"] / maxf(absf(speed), 0.5))
			available *= clampf((limit - absf(speed)) / 0.8, 0.0, 1.0)
			drive = throttle * minf(available, traction)
	else:
		brake = mass * 0.95
	var v := speed + drive / mass * dt
	if ground_fn.is_valid():
		v -= G * grade / sqrt(1.0 + grade * grade) * dt
		if throttle == 0.0:
			brake += mass * G * absf(grade)   # стояночный тормоз держит на склоне
	var friction := (resist + brake) / mass * dt
	speed = move_toward(v, 0.0, friction)  # сопротивление не может разогнать в обратную сторону
	slipping = 0.0
	if throttle != 0.0 and absf(speed) < 0.15 and resist > minf(traction, spec["force"]) * 0.72:
		slipping = clampf(resist / traction - 0.6, 0.2, 1.0)
	load_ratio = lerpf(load_ratio, clampf(resist / (float(spec["force"]) * 0.85) - 0.08 + rotor_load * 0.6 + (0.8 if blocked_contact else 0.0), 0.0, 1.0), 1.0 - exp(-dt * 6.0))

	# Кинематика сочленённой рамы
	var lf: float = spec["lf"]
	var lr: float = spec["lr"]
	var steer_rate := (steer - old_steer) / dt
	var omega := (speed * sin(steer) + lr * steer_rate) / (lf * cos(steer) + lr)
	var old_pos := front_pos
	var old_heading := heading
	var was_blocked := blocked_contact
	heading = wrapf(heading + omega * dt, -PI, PI)
	front_pos += fwd(heading) * speed * dt
	blocked_contact = false
	var pen := penetration()
	if pen > 0.0005 and pen > old_pen + 0.0002:
		front_pos = old_pos
		heading = old_heading
		steer = old_steer
		blocked_contact = absf(speed) > 0.01 or throttle != 0.0
		if absf(speed) > 0.35 and not was_blocked:
			events.append("clang")
		speed = 0.0
		if throttle != 0.0:
			slipping = 0.5
	_hit_stakes()
	_settle(dt)

	rpm = lerpf(rpm, clampf(absf(throttle) * (0.45 + load_ratio * 0.45) + absf(speed) / float(spec["max_fwd"]) * 0.5 + hydraulic_activity * 0.15 + rotor_load * 0.4, 0.0, 1.0), 1.0 - exp(-dt * 4.0))
	_apply_pose()
	_animate_wheels(dt, throttle)
	_snap_curr = _snapshot()


func _hit_stakes() -> void:
	if stakes.is_empty():
		return
	var foot := footprint()
	for i in stakes.size():
		if stakes_down.has(i):
			continue
		for c in foot:
			if Vector2(c.x, c.y).distance_to(stakes[i]) < c.z + 0.06:
				stakes_down[i] = true
				speed *= 0.85
				events.append("stake%d" % i)
				break


func _animate_wheels(dt: float, throttle: float) -> void:
	var now := wheel_positions()
	if _wheel_prev.size() == 4:
		for i in 4:
			var yaw := heading if i < 2 else rear_heading()
			var travel := (now[i] - _wheel_prev[i]).dot(fwd(yaw))
			travel += signf(throttle) * slipping * 2.5 * dt
			_wheel_angle[i] = wrapf(_wheel_angle[i] - travel / float(spec["wheel_r"]), -PI, PI)
			model.wheel_spin[i].rotation.x = _wheel_angle[i]
	_wheel_prev = now


func _apply_pose() -> void:
	var h := hinge()
	var lf: float = spec["lf"]
	var lr: float = spec["lr"]
	var track: float = spec["track"]
	var front_y := axle_lift(true)
	var rear_y := axle_lift(false)
	# Тангаж общий для рамы, крен у каждой полурамы свой (качающийся шарнир)
	var pitch := atan2(front_y - rear_y, lf + lr)
	var mid := (front_y * lr + rear_y * lf) / (lf + lr)
	var roll_f := atan2(wheel_lift[1] - wheel_lift[0], track * 2.0)
	var roll_r := atan2(wheel_lift[3] - wheel_lift[2], track * 2.0)
	var basis_f := Basis(Vector3.UP, heading) * Basis(Vector3.RIGHT, pitch) * Basis(Vector3.BACK, roll_f)
	var basis_r := Basis(Vector3.UP, rear_heading()) * Basis(Vector3.RIGHT, pitch) * Basis(Vector3.BACK, roll_r)
	model.front.transform = Transform3D(basis_f, Vector3(h.x, mid, h.y))
	model.rear.transform = Transform3D(basis_r, Vector3(h.x, mid, h.y))
	# Плавающее положение отвала: кромка следует за грунтом под машиной, а не за тангажом рамы
	var bz: float = spec["blade_z"]
	var t := clampf((-bz + lr) / (lf + lr), 0.0, 1.0)
	# Отвал между осями (грейдер): передние колёса идут по валу перед ним, опора - задние
	var under := rear_y if -bz < lf else lerpf(rear_y, front_y, t)
	var ground := maxf(0.0, under - 0.07)
	model.blade_lift.position.y = (blade_height + ground - mid + bz * sin(pitch)) / cos(pitch)
	model.blade_lift.rotation.x = -pitch
	model.blade_yaw.rotation.y = blade_angle
	if is_rotor():
		model.chute.rotation.y = chute_angle
	model.steering_wheel.rotation = Vector3(0.55, 0, 0)
	model.steering_wheel.rotate_object_local(Vector3.UP, steer * 4.0)
	model.update_links()
	if ground_fn.is_valid():
		transform = _terrain_transform()
	_rendered = false


func _moving_nodes() -> Array:
	var out: Array = [self, model.front, model.rear, model.blade_lift, model.blade_yaw]
	out.append_array(model.wheel_spin)
	return out


func _snapshot() -> Array:
	var out: Array = []
	for node: Node3D in _moving_nodes():
		out.append(node.transform)
	return out


func reset_interpolation() -> void:
	_snap_curr = _snapshot()
	_snap_prev = _snap_curr
	_center_prev = hinge()
	_heading_prev = heading
	_rear_prev = rear_heading()
	render_center = center()
	render_heading = heading
	render_rear_heading = rear_heading()
	_rendered = false


func render_pose(fraction: float) -> void:
	## Кадр между двумя тиками физики: убирает рывки при частоте кадров, не кратной 60.
	if _snap_curr.is_empty():
		reset_interpolation()
	var f := clampf(fraction, 0.0, 1.0)
	var nodes := _moving_nodes()
	for i in nodes.size():
		(nodes[i] as Node3D).transform = (_snap_prev[i] as Transform3D).interpolate_with(_snap_curr[i], f)
	var c := _center_prev.lerp(hinge(), f)
	render_center = Vector3(c.x, _base_height(c), c.y)
	render_heading = lerp_angle(_heading_prev, heading, f)
	render_rear_heading = lerp_angle(_rear_prev, rear_heading(), f)
	model.update_links()
	_rendered = true


func animate_lights(time: float) -> void:
	model.beacon_rotor.rotation.y = fmod(time * 6.0, TAU)
	if model.rotor_spin != null and rotor_load > 0.01:
		model.rotor_spin.rotation.x = fmod(time * -14.0, TAU)


func get_state() -> Dictionary:
	return {"pos": front_pos, "heading": heading, "steer": steer, "blade_angle": blade_angle,
		"blade_angle_target": blade_angle_target, "blade_height": blade_height, "blade_target": blade_target,
		"lights": lights_on, "beacon": beacon_on, "vehicle": id, "chute_angle": chute_angle,
		"chute_range": chute_range, "stakes": stakes_down.keys()}


func set_state(s: Dictionary) -> void:
	stakes_down.clear()
	for i in s.get("stakes", []):
		stakes_down[i] = true
	chute_angle = s.get("chute_angle", chute_angle)
	chute_range = s.get("chute_range", chute_range)
	blade_angle = s["blade_angle"]
	blade_height = s["blade_height"]
	place(s["pos"], s["heading"])
	steer = s["steer"]
	blade_angle_target = s["blade_angle_target"]
	blade_target = s["blade_target"]
	lights_on = s["lights"]
	beacon_on = s["beacon"]
	model.set_lights(lights_on)
	model.set_beacon(beacon_on)
	_settle(10.0)
	_apply_pose()
	_wheel_prev = wheel_positions()
	reset_interpolation()
