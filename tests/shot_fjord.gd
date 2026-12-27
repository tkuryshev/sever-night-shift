extends SceneTree
## Снимки «Нордвика» (нужно окно):  godot --path . -s res://tests/shot_fjord.gd -- <папка> [список имён]
## Свободная камера: [имя, задание, позиция камеры (x, высота над землёй, z), цель (x, высота, z)]

const VIEWS := [
	["harbor", 5, Vector3(-62, 17, 182), Vector3(-6, 2, 100)],
	["village_air", 4, Vector3(-160, 55, 190), Vector3(20, 6, 30)],
	["street", 7, Vector3(18, 2.6, 84), Vector3(28, 2, 20)],
	["mainstreet", 6, Vector3(-132, 2.8, 93), Vector3(-60, 1.6, 87)],
	["coast_road", 4, Vector3(-262, 3.2, 106), Vector3(-150, 1.5, 92)],
	["serpentine", 8, Vector3(-95, 26, -120), Vector3(-260, 4, -240)],
	["pass", 8, Vector3(-80, 8, -385), Vector3(-10, 2, -500)],
	["church", 7, Vector3(92, 9, 10), Vector3(125, 8, -45)],
	["quay", 5, Vector3(-28, 6, 98), Vector3(30, 1, 124)],
	["shore", 4, Vector3(-190, 2.0, 122), Vector3(-60, 1.5, 128)],
	["overview", 4, Vector3(-420, 200, 420), Vector3(-60, 0, -120)],
	["forest", 4, Vector3(-352, 4, 62), Vector3(-400, 5, -40)],
	["rorbu", 5, Vector3(-46, 3, 160), Vector3(-80, 1.5, 128)],
	["houses", 4, Vector3(60, 7, 20), Vector3(10, 3, 45)],
]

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


func run() -> void:
	await _frames(3)
	var current := -1
	var cam := Camera3D.new()
	cam.far = 3600.0
	cam.near = 0.2
	cam.fov = 62.0
	root.add_child(cam)
	for v: Array in VIEWS:
		if not only.is_empty() and not v[0] in only:
			continue
		if current != v[1]:
			current = v[1]
			main.start_contract(current)
			main.input_override = {"throttle": 0.0}
			main.hud.visible = false
		var shift: Node = main.shift
		var geo: RefCounted = shift.geo
		var a: Vector3 = v[2]
		var b: Vector3 = v[3]
		var from := Vector3(a.x, maxf(geo.drive_height(a.x, a.z), 0.0) + a.y, a.z)
		var to := Vector3(b.x, maxf(geo.drive_height(b.x, b.z), 0.0) + b.y, b.z)
		cam.transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
		cam.make_current()
		var focus: Vector3 = from.lerp(to, 0.4)
		shift.view.focus = Vector2(focus.x, focus.z)
		shift.view.refresh(true)
		shift.view._stream(260.0, 100000)
		shift.level.follow(Vector2(focus.x, focus.z), from, 1.0)
		shift.level.zone_lines.visible = false
		await _frames(4)
		root.get_texture().get_image().save_png(out + "/" + v[0] + ".png")
		print("shot ", v[0], " draws=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			" prim=", Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	quit()
