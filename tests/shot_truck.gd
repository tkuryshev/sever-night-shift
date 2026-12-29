extends SceneTree
## Игровые кадры грузовика VARDE VX 560 (нужно окно):
##   godot --path . -s res://tests/shot_truck.gd -- <папка> [имена кадров]
## Все проезды выполняются настоящими тиками физики и снега.

const Contracts = preload("res://scripts/game/contracts.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const DT := 1.0 / 60.0

var main: Node
var out := "user://shots"
var only: PackedStringArray


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	only = args.slice(1)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	call_deferred("run")


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _want(name: String) -> bool:
	return only.is_empty() or name in only


func _index(id: String) -> int:
	for i in Contracts.LIST.size():
		if Contracts.LIST[i]["id"] == id:
			return i
	return 0


func _shot(name: String, settle := 4) -> void:
	await _frames(settle)
	root.get_texture().get_image().save_png(out + "/" + name + ".png")
	print("shot ", name, " draws=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		" prim=", Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))


## Камера в системе координат грузовика (x вправо, y вверх, z назад от тележки).
func _look(from: Vector3, to: Vector3, fov := 50.0) -> void:
	var l: Node3D = main.shift.loader
	var body: Transform3D = l.model.front.global_transform
	var cam: Camera3D = main.shift.rig.camera
	var a := body * from
	cam.transform = Transform3D(Basis.looking_at(body * to - a, Vector3.UP), a)
	cam.fov = fov
	cam.h_offset = 0.0
	main.shift.level.follow(l.hinge(), a, 1.0)
	if l.model.has_method("set_cab_view"):
		l.model.set_cab_view(false)
		for g in l.model.cab_glass:
			g.visible = true


func _cab(yaw := 0.0, pitch := -0.2) -> void:
	var rig: Node3D = main.shift.rig
	rig.mode = 1
	rig.look_yaw = yaw
	rig.look_pitch = pitch
	rig._blend = 1.0
	for i in 8:
		rig.update(0.1)
		await process_frame


func _start(id: String) -> void:
	main.vehicle_id = "plow"
	main.start_contract(_index(id))
	main.input_override = {"throttle": 0.0}
	main.set_physics_process(false)
	main.set_process(false)
	main.hud._help.visible = false


func _visuals() -> void:
	var s: Node = main.shift
	s.loader.reset_interpolation()
	s.view.focus = s.loader.hinge()
	s.view.refresh(true)
	s.loader.animate_lights(s.loader.spray_time)


## Ведёт по дороге: от пробега from, seconds секунд, не быстрее kmh.
func _drive(road: int, from: float, to: float, lat: float, angle: float, kmh: float, place := true) -> float:
	var s: Node = main.shift
	var l: Node3D = s.loader
	var way := signf(to - from)
	if place:
		l.blade_angle = deg_to_rad(angle)
		l.blade_angle_target = l.blade_angle
		l.blade_height = 0.012
		l.blade_target = 0.012
		var a: Vector2 = s.geo.at(road, from, lat)
		var d: Vector2 = s.geo.dir(road, int(from)) * way
		s._place(a, atan2(-d.x, -d.y))
		s._previous_blade = l.blade_pose()
	var at := from
	var guard := 0
	while (to - at) * way > 0.0 and guard < 3000:
		guard += 1
		at = s.geo.station(road, l.front_pos.x, l.front_pos.y)
		var target: Vector2 = s.geo.at(road, at + (5.0 + absf(l.speed) * 0.55) * way, lat)
		var v: Vector2 = target - l.front_pos
		var err: float = angle_difference(l.heading, atan2(-v.x, -v.y))
		var throttle: float = 1.0 if l.speed * 3.6 < kmh else 0.0
		s.tick(DT, throttle, clampf(err * 1.7 / maxf(0.01, l.steer_limit(l.speed)), -1.0, 1.0), 0.0, 0.0)
		s.update_visuals(DT, guard * DT)
		main.hud.update(s, DT)
		if l.blocked_contact:
			print("blocked at ", at)
			break
	print("drive: v=%.1f km/h cast=%.0f kg/s air=%.0f at=%.0f" % [l.speed * 3.6, l.cast_rate, s.sim.airborne_mass, at])
	_visuals()
	return at


func run() -> void:
	await _frames(3)
	if _want("garage") or _want("front") or _want("side") or _want("rear") or _want("detail"):
		main.show_garage(_index("fj_road"), "plow")
		main.set_process(false)
		main.shift.loader.model.set_lights(true)
		main.shift.loader.blade_angle = deg_to_rad(-28.0)
		main.shift.loader.blade_angle_target = main.shift.loader.blade_angle
		main.shift.loader.blade_height = 0.012
		main.shift.loader.blade_target = 0.012
		main.shift.loader._apply_pose()
		main.shift.loader.reset_interpolation()
		main.shift.view.refresh(true)
		if _want("garage"):
			main.shift.rig.orbit_yaw = 2.35
			main.shift.rig._blend = 1.0
			for i in 3:
				main.shift.rig.snap()
			await _shot("garage")
		main.screen.visible = false
		if _want("side"):
			_look(Vector3(-19.0, 2.1, -3.1), Vector3(0, 1.75, -3.1), 33.0)
			await _shot("side")
		if _want("front"):
			_look(Vector3(-5.6, 2.6, -12.6), Vector3(0.1, 1.65, -5.0), 46.0)
			await _shot("front")
		if _want("detail"):
			_look(Vector3(-4.4, 2.3, -8.6), Vector3(-0.7, 1.55, -5.6), 46.0)
			await _shot("detail")
		if _want("rear"):
			_look(Vector3(6.8, 3.9, 8.2), Vector3(0, 1.6, -1.5), 46.0)
			await _shot("rear")
	if _want("fast") or _want("cab") or _want("fastfront") or _want("fastrear") or _want("chase") or _want("top"):
		_start("fj_road")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		_drive(0, z["s0"] - 22.0, z["s0"] + 52.0, 1.5, -32.0, 50.0)
		var rig: Node3D = main.shift.rig
		if _want("chase"):
			rig.mode = 0
			rig.orbit_yaw = 0.75
			rig.orbit_pitch = 0.26
			rig._blend = 1.0
			rig.snap()
			for i in 30:
				rig.update(0.1)
			await _shot("chase")
		if _want("fast"):
			_look(Vector3(15.0, 3.4, -15.0), Vector3(1.5, 1.5, -3.0), 48.0)
			await _shot("fast")
		if _want("fastfront"):
			_look(Vector3(-3.6, 2.2, -19.0), Vector3(1.4, 1.8, -5.0), 42.0)
			await _shot("fastfront")
		if _want("fastrear"):
			_look(Vector3(-2.0, 5.2, 9.5), Vector3(3.0, 1.2, -6.0), 58.0)
			await _shot("fastrear")
		if _want("top"):
			_look(Vector3(5.0, 19.0, 2.0), Vector3(2.0, 0.0, -5.0), 55.0)
			await _shot("top")
		if _want("cab"):
			await _cab()
			await _shot("cab")
			await _cab(-1.0, -0.22)
			await _shot("cab_right")
			await _cab(0.75, -0.2)
			await _shot("cab_left")
	if _want("slow"):
		_start("fj_road")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		_drive(0, z["s0"] - 8.0, z["s0"] + 18.0, 1.5, -32.0, 9.0)
		_look(Vector3(13.0, 4.0, -13.0), Vector3(1.0, 1.0, -4.0), 48.0)
		await _shot("slow")
	if _want("pass"):
		_start("fj_pass")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		_drive(1, z["s0"] - 14.0, z["s0"] + 34.0, 1.2, -30.0, 38.0)
		var rig: Node3D = main.shift.rig
		rig.mode = 0
		rig.orbit_yaw = -0.55
		rig.orbit_pitch = 0.22
		rig._blend = 1.0
		rig.snap()
		for i in 30:
			rig.update(0.1)
		await _shot("pass")
		await _cab()
		await _shot("pass_cab")
	quit()
