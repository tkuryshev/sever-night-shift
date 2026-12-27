extends SceneTree
## Снимки версии 2 (нужно окно):  godot --path . -s res://tests/screenshot_v2.gd -- <папка>
var main: Node
var frame := 0
var out := "user://shots"
var queue: Array = []
var step := 0
var wait := 6

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)

func _shot(name: String) -> void:
	root.get_texture().get_image().save_png(out + "/" + name + ".png")
	print("shot ", name, " draw=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))

func _drive(seconds: float, throttle: float, steer := 0.0) -> void:
	for i in int(seconds * 60.0):
		main.shift.tick(1.0 / 60.0, throttle, steer, 0.0, 0.0)
	main.shift.loader.reset_interpolation()
	main.shift.view.refresh(true)

func _start(index: int, id: String) -> void:
	main.vehicle_id = id
	main.start_contract(index)
	main.input_override = {"throttle": 0.0}
	main.hud._help.visible = false

func _view(yaw: float, pitch: float, dist: float) -> void:
	var rig: Node3D = main.shift.rig
	rig.mode = 0
	rig.orbit_yaw = yaw
	rig.orbit_pitch = pitch
	rig.distance = dist
	rig.snap()

func _process(_dt: float) -> bool:
	if wait > 0:
		wait -= 1
		return false
	var shift: Node = main.shift
	match step:
		0:
			_shot("01_menu")
			main.show_garage(2)
			wait = 12
		1:
			_shot("02_garage_mini")
			main.show_garage(3, "grader")
			wait = 10
		2:
			_shot("03_garage_grader")
			_start(2, "mini")
			main.shift.loader.blade_target = 0.012
			_drive(2.0, 0.0)
			_drive(4.0, 1.0)
			main.shift.rig.mode = 1
			main.shift.rig.snap()
			wait = 10
		3:
			_shot("04_cab_mini")
			_start(1, "loader")
			# Заезд одним бортом на плотный вал
			var sim: RefCounted = main.shift.sim
			for i in sim.nx * sim.nz:
				var p: Vector2 = sim.cell_center(i)
				var d := Vector2((p.x + 1.9) / 1.2, (p.y - 6.0) / 2.2).length()
				if d < 1.0:
					sim.set_depth(i, 0.28 + 0.75 * (1.0 - d * d), 340.0)
			_drive(2.35, 1.0)
			_view(PI - 0.25, 0.12, 8.5)
			wait = 14
		4:
			_shot("05_on_pile")
			_start(3, "rotor")
			main.shift.loader.blade_target = 0.012
			_drive(2.0, 0.0)
			_drive(3.0, 1.0)
			main.input_override = {"throttle": 1.0}
			_view(-0.25, 0.3, 12.0)
			wait = 45
		5:
			_shot("06_rotor_throw")
			_start(0, "loader")
			var sim: RefCounted = main.shift.sim
			sim.initial_mass = 0.0
			sim.h.fill(0.0)
			sim.m.fill(0.0)
			main.shift.view.refresh(true)
			main.shift.elapsed = 402.0
			main.shift.scan(main.shift.zone_cells.size())
			main.finish_shift()
			wait = 10
		6:
			_shot("07_result")
			_start(3, "grader")
			main.shift.loader.blade_target = 0.012
			main.shift.loader.blade_angle_target = 0.55
			_drive(2.0, 0.0)
			_drive(6.0, 1.0)
			_view(0.6, 0.3, 13.0)
			wait = 10
		7:
			_shot("08_road_grader")
			_start(2, "mini")
			main.shift.loader.blade_target = 0.012
			main.shift.loader.blade_angle_target = 0.5
			_drive(2.0, 0.0)
			_drive(6.0, 1.0)
			_view(0.7, 0.55, 11.0)
			wait = 12
		8:
			_shot("09_yard_mini")
			quit()
			return true
	step += 1
	return false
