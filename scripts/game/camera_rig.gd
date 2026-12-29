extends Node3D
## Три камеры (орбита / кабина / рабочая сверху) на одной Camera3D с плавным переходом.

const Loader = preload("res://scripts/vehicle/loader.gd")
const NAMES := ["Внешняя", "Кабина", "Рабочая"]

var camera: Camera3D
var target: Loader
var view_boxes: Array[AABB] = []
var mode := 0
var orbit_yaw := 0.45
var orbit_pitch := 0.42
var distance := 12.0
var high_height := 17.0
var look_yaw := 0.0
var look_pitch := -0.2
var sensitivity := 1.0
var ground_fn := Callable()  # не даёт камере уйти под рельеф
var screen_shift := 0.0   # м: в меню и гараже машина уходит правее панели
var _follow_yaw := 0.0
var _focus := Vector3.ZERO
var _blend := 1.0
var _boost := 0.0             # отъезд камеры на скорости
var _from := Transform3D.IDENTITY


func _init() -> void:
	camera = Camera3D.new()
	camera.fov = 60.0
	camera.near = 0.08
	camera.far = 450.0
	add_child(camera)


func follow(loader: Loader) -> void:
	target = loader
	look_pitch = loader.spec.get("cab_pitch", -0.2)
	if loader.spec.has("cam_dist"):
		distance = loader.spec["cam_dist"]
		orbit_pitch = 0.3
	else:
		distance = minf(distance, 12.0)
	_boost = 0.0
	snap()


func snap() -> void:
	if target == null:
		return
	_follow_yaw = target.rear_heading()
	_focus = target.center() + Vector3(0, target.spec["look"], 0)
	var f := Loader.fwd(target.heading) * float(target.spec.get("focus", 1.2))
	_focus += Vector3(f.x, 0, f.y)
	_blend = 1.0
	update(0.016)


func next_mode() -> void:
	mode = (mode + 1) % 3
	_from = camera.transform
	_blend = 0.0
	look_yaw = 0.0
	look_pitch = target.spec.get("cab_pitch", -0.2) if target != null else -0.2


func orbit(relative: Vector2) -> void:
	var k := 0.0045 * sensitivity
	if mode == 1:
		look_yaw = clampf(look_yaw - relative.x * k, -2.6, 2.6)
		look_pitch = clampf(look_pitch - relative.y * k, -0.9, 0.5)
	else:
		orbit_yaw = wrapf(orbit_yaw - relative.x * k, -PI, PI)
		orbit_pitch = clampf(orbit_pitch + relative.y * k, 0.08, 1.3)


func zoom(steps: float) -> void:
	if mode == 2:
		high_height = clampf(high_height + steps * 1.5, 9.0, 30.0)
	else:
		distance = clampf(distance + steps, 6.0, 30.0)


func update(dt: float) -> void:
	if target == null:
		return
	# Всё следование идёт за интерполированной позой и не зависит от частоты кадров
	var forward2 := Loader.fwd(target.render_heading)
	var forward := Vector3(forward2.x, 0, forward2.y)
	_follow_yaw = lerp_angle(_follow_yaw, target.render_rear_heading, 1.0 - exp(-dt * 3.0))
	_focus = _focus.lerp(target.render_center + Vector3(0, target.spec["look"], 0) + forward * float(target.spec.get("focus", 1.2)), 1.0 - exp(-dt * 9.0))
	var goal: Transform3D
	var fov := 60.0
	if mode == 1:
		var seat := target.model.rear.global_transform if target.is_inside_tree() else target.model.rear.transform
		var basis := seat.basis * Basis(Vector3.UP, look_yaw) * Basis(Vector3.RIGHT, look_pitch)
		goal = Transform3D(basis, seat * (target.spec["cab"] as Vector3))
		fov = 76.0
	else:
		var pos: Vector3
		var look := _focus
		if mode == 2:
			var yaw := _follow_yaw + orbit_yaw - 0.45
			look = target.render_center + forward * 3.0
			pos = look + Vector3(sin(yaw), 0, cos(yaw)) * high_height * 0.42 + Vector3(0, high_height, 0)
			fov = 52.0
		else:
			var yaw := _follow_yaw + orbit_yaw
			_boost = lerpf(_boost, clampf((absf(target.speed) - 4.0) / 12.0, 0.0, 1.0) * 3.5, 1.0 - exp(-dt * 1.5))
			var dist := distance + _boost
			fov += _boost * 1.5
			var flat := cos(orbit_pitch) * dist
			pos = look + Vector3(sin(yaw) * flat, sin(orbit_pitch) * dist, cos(yaw) * flat)
			pos = _avoid(look, pos)
		if ground_fn.is_valid():
			pos.y = maxf(pos.y, float(ground_fn.call(pos.x, pos.z)) + 1.3)
		goal = Transform3D(Basis.looking_at(look - pos, Vector3.UP), pos)
		if _blend >= 1.0 and dt < 0.5:
			var smooth := 1.0 - exp(-dt * 14.0)
			goal = camera.transform.interpolate_with(goal, smooth) if camera.transform.origin.distance_to(goal.origin) < 8.0 else goal
	if _blend < 1.0:
		_blend = minf(1.0, _blend + dt / 0.55)
		goal = _from.interpolate_with(goal, smoothstep(0.0, 1.0, _blend))
	camera.transform = goal.orthonormalized()
	camera.h_offset = screen_shift
	camera.fov = lerpf(camera.fov, fov, 1.0 - exp(-dt * 8.0))
	# Внутри кабины стёкла не мешают обзору
	for glass in target.model.cab_glass:
		glass.visible = mode != 1
	if target.model.has_method("set_cab_view"):
		target.model.set_cab_view(mode == 1)


func _avoid(from: Vector3, to: Vector3) -> Vector3:
	var best := 1.0
	for box in view_boxes:
		var hit: Variant = box.grow(0.3).intersects_segment(from, to)
		if hit != null:
			best = minf(best, from.distance_to(hit) / maxf(0.01, from.distance_to(to)))
	var out := from.lerp(to, clampf(best - 0.02, 0.2, 1.0))
	if best < 0.6:
		out.y += (0.6 - best) * 5.0  # приподняться над препятствием
	if not ground_fn.is_valid():
		out.y = maxf(out.y, 0.9)
	return out
