extends SceneTree
## Снимки экрана для визуальной проверки (нужен обычный, не headless, запуск):
##   godot --path . -s res://tests/screenshot.gd -- <папка>

var main: Node
var frame := 0
var out := "user://shots"
var step := 0
var wait := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _shot(name: String) -> void:
	root.get_texture().get_image().save_png(out + "/" + name + ".png")
	print("shot ", name, " draw_calls=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		" prims=", Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))


func _drive(seconds: float, throttle: float, steer := 0.0) -> void:
	for i in int(seconds * 60.0):
		main.shift.tick(1.0 / 60.0, throttle, steer, 0.0, 0.0)


func _work() -> void:
	# Несколько проходов на запад и на юг
	var l: Node = main.shift.loader
	l.blade_height = 0.012
	l.blade_target = 0.012
	l.blade_angle = 0.0
	l.blade_angle_target = 0.0
	for p: Array in [[Vector2(3.6, -8.4), PI * 0.5, 13.0], [Vector2(3.6, -5.6), PI * 0.5, 13.0], [Vector2(3.6, -2.8), PI * 0.5, 13.0],
			[Vector2(3.6, 0.0), PI * 0.5, 13.0], [Vector2(3.6, 2.8), PI * 0.5, 13.0], [Vector2(5.9, -10.0), PI, 17.0]]:
		var f := Vector2(-sin(p[1]), -cos(p[1]))
		l.place(p[0] - f * 1.85, p[1])
		main.shift._previous_blade = l.blade_pose()
		var from: Vector2 = l.front_pos
		for i in 600:
			if l.front_pos.distance_to(from) >= p[2]:
				break
			main.shift.tick(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0)


func _process(_dt: float) -> bool:
	frame += 1
	if wait > 0:
		wait -= 1
		return false
	match step:
		0:
			wait = 8
		1:
			_shot("01_menu")
			main.start_contract(0)
			main.input_override = {"throttle": 0.0}
			wait = 6
		2:
			_shot("02_start")
			main.shift.loader.blade_target = 0.012
			main.shift.loader.blade_angle_target = deg_to_rad(22)
			_drive(2.0, 0.0)
			_drive(6.0, 1.0)
			main.shift.view.refresh(true)
			main.shift.rig.snap()
			wait = 30
		3:
			_shot("03_push")
			main.shift.rig.mode = 2
			main.shift.rig.snap()
			wait = 6
		4:
			_shot("04_high")
			main.shift.rig.mode = 1
			main.shift.rig.snap()
			wait = 6
		5:
			_shot("05_cab")
			main.shift.rig.mode = 0
			main.shift.rig.orbit_yaw = 2.4
			main.shift.rig.orbit_pitch = 0.22
			main.shift.rig.distance = 9.0
			main.shift.rig.snap()
			wait = 6
		6:
			_shot("06_front")
			main.shift.rig.orbit_yaw = -1.45
			main.shift.rig.snap()
			wait = 6
		7:
			_shot("07_side")
			_work()
			main.shift.view.refresh(true)
			main.shift.rig.mode = 2
			main.shift.rig.high_height = 27.0
			main.shift.rig.orbit_yaw = 0.45
			main.shift.level.zone_lines.visible = false
			main.shift.rig.snap()
			wait = 10
		8:
			_shot("10_cleared")
			main.shift.rig.mode = 0
			main.shift.rig.orbit_yaw = 0.9
			main.shift.rig.orbit_pitch = 0.3
			main.shift.rig.distance = 13.0
			main.shift.rig.snap()
			wait = 10
		9:
			_shot("11_berms")
			main.start_contract(1)
			wait = 40
		10:
			_shot("08_night")
			main.start_bench(2)
			wait = 200
		11:
			_shot("09_bench")
			quit()
			return true
	step += 1
	return false
