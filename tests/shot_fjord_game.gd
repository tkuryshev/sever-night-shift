extends SceneTree
## Игровые кадры «Нордвика» с HUD во время настоящей работы (нужно окно):
##   godot --path . -s res://tests/shot_fjord_game.gd -- <папка> [имена]
const Contracts = preload("res://scripts/game/contracts.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")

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


func _shot(name: String) -> void:
	await _frames(5)
	root.get_texture().get_image().save_png(out + "/" + name + ".png")
	print("shot ", name, " draws=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))


func _index(id: String) -> int:
	for i in Contracts.LIST.size():
		if Contracts.LIST[i]["id"] == id:
			return i
	return 0


func _start(id: String, vehicle: String) -> void:
	main.vehicle_id = vehicle
	main.start_contract(_index(id))
	main.input_override = {"throttle": 0.0}
	main.set_physics_process(false)
	main.hud._help.visible = false


## Ведёт по дороге с отвалом внизу настоящими тиками.
func _plow(road: int, from: float, to: float, lat: float, angle: float) -> void:
	var s: Node = main.shift
	var l: Loader = s.loader
	l.blade_angle = deg_to_rad(angle)
	l.blade_angle_target = l.blade_angle
	l.blade_height = Loader.BLADE_DOWN
	l.blade_target = Loader.BLADE_DOWN
	var way := signf(to - from)
	var a: Vector2 = s.geo.at(road, from, lat)
	var d: Vector2 = s.geo.dir(road, int(from)) * way
	s._place(a, atan2(-d.x, -d.y))
	s._previous_blade = l.blade_pose()
	var at := from
	var guard := 0
	while (to - at) * way > 0.0 and guard < 6000:
		guard += 1
		at = s.geo.station(road, l.front_pos.x, l.front_pos.y)
		var target: Vector2 = s.geo.at(road, at + 4.5 * way, lat)
		var v := target - l.front_pos
		s.tick(1.0 / 60.0, 1.0, clampf(angle_difference(l.heading, atan2(-v.x, -v.y)) * 2.6, -1.0, 1.0), 0.0, 0.0)
	l.reset_interpolation()
	s.view.focus = l.hinge()
	s.view.refresh(true)


func _view(mode: int, yaw := 0.6, pitch := 0.3, dist := 12.0) -> void:
	var rig: Node3D = main.shift.rig
	rig.mode = mode
	rig.orbit_yaw = yaw
	rig.orbit_pitch = pitch
	rig.distance = dist
	rig.look_yaw = 0.0
	rig.look_pitch = main.shift.loader.spec.get("cab_pitch", -0.2)
	rig._blend = 1.0
	rig.snap()
	main.shift.level.follow(main.shift.loader.hinge(), rig.camera.position, 1.0)


func _want(name: String) -> bool:
	return only.is_empty() or name in only


func run() -> void:
	await _frames(3)
	if _want("menu"):
		main.show_contracts()
		await _shot("menu")
	if _want("garage"):
		main.show_garage(_index("fj_quay"), "loader")
		main.shift.rig.orbit_yaw = 2.3
		main.set_process(false)
		main.shift.rig.snap()
		main.shift.view.refresh(true)
		await _shot("garage")
		main.set_process(true)
	if _want("grader"):
		_start("fj_road", "grader")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		_plow(0, z["s0"] - 8.0, z["s0"] + 46.0, 1.3, -30.0)
		_view(0, 0.75, 0.32, 14.0)
		await _shot("grader_outside")
		_view(1)
		await _shot("grader_cab")
		_view(0, 2.75, 0.2, 12.0)
		await _shot("grader_front")
		_view(2)
		await _shot("grader_top")
	if _want("pass"):
		_start("fj_pass", "loader")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		_plow(1, z["s0"] - 4.0, z["s0"] + 30.0, 1.0, -28.0)
		_view(0, 0.5, 0.25, 11.0)
		await _shot("pass_climb")
		_view(1)
		await _shot("pass_cab")
	if _want("stop"):
		_start("fj_stop", "mini")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		_plow(0, z["s0"] - 2.0, z["s1"] - 16.0, -4.6, 30.0)
		_view(0, -0.7, 0.35, 8.0)
		await _shot("stop_mini")
	if _want("rotor"):
		_start("fj_church", "rotor")
		var z: Dictionary = main.shift.contract["zones"][0][1]
		main.shift.loader.chute_angle = deg_to_rad(-80.0)
		_plow(2, z["s0"] - 3.0, z["s0"] + 24.0, 0.9, 0.0)
		main.input_override = {"throttle": 0.4}
		_view(0, 0.9, 0.3, 11.0)
		for i in 40:
			main.shift.tick(1.0 / 60.0, 0.6, 0.0, 0.0, 0.0)
			await process_frame
		await _shot("rotor_climb")
		_view(1)
		await _shot("church_cab")
	if _want("quay"):
		_start("fj_quay", "loader")
		var s: Node = main.shift
		s.loader.blade_height = Loader.BLADE_DOWN
		s.loader.blade_target = Loader.BLADE_DOWN
		for x: float in [-6.0, -3.2, -0.4]:
			s._place(Vector2(x, 99.0), PI)
			s._previous_blade = s.loader.blade_pose()
			var guard := 0
			while s.loader.front_pos.y < (121.0 if x < -1.0 else 115.0) and guard < 1500:
				guard += 1
				s.tick(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0)
		s.loader.reset_interpolation()
		s.view.focus = s.loader.hinge()
		s.view.refresh(true)
		_view(0, 0.55, 0.42, 15.0)
		await _shot("quay_work")
		_view(1)
		await _shot("quay_cab")
	quit()
