extends SceneTree
## Проверки «Нордвика»:  godot --headless --path . -s res://tests/test_fjord.gd
const Contracts = preload("res://scripts/game/contracts.gd")
const Geo = preload("res://scripts/fjord/geo.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, name: String, info := "") -> void:
	print("[%s] %s  %s" % ["PASS" if ok else "FAIL", name, info])
	if not ok:
		failures += 1


func _index(id: String) -> int:
	for i in Contracts.LIST.size():
		if Contracts.LIST[i]["id"] == id:
			return i
	return -1


func run() -> void:
	var geo: Geo = Geo.shared()
	var total := 0.0
	var worst := -1000.0
	var steep := 0.0
	var sea := 0
	for r in geo.roads.size():
		var p: PackedVector3Array = geo.roads[r]["p"]
		total += geo.length(r)
		for i in range(6, p.size() - 6):
			steep = maxf(steep, absf(p[i + 5].y - p[i - 5].y) / 10.0)
			for lat: float in [-2.5, 0.0, 2.5]:
				var q := geo.at(r, i, lat)
				worst = maxf(worst, geo.ground(q.x, q.y) - geo.road_height(q.x, q.y))
				if geo.road_height(q.x, q.y) < 1.5:
					sea += 1
	check(total > 2500.0, "сеть дорог длиннее 2,5 км", "%.0f м" % total)
	check(steep < 0.125, "уклоны дорог не круче 12,5 %", "%.1f %%" % (steep * 100.0))
	check(worst < -0.05, "рельеф не протыкает полотно", "max %.3f м" % worst)
	check(sea == 0, "дороги выше моря")

	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.set_physics_process(false)
	for c: Dictionary in Contracts.LIST:
		if c["location"] != "fjord":
			continue
		main.vehicle_id = c["recommend"]
		main.start_contract(_index(c["id"]))
		var s: Node = main.shift
		check(s.loader.penetration() < 0.0001 and s.progress() < 0.05, c["id"] + ": старт свободен, зона засыпана", "%d м²" % (s.zone_cells.size() / 64))

	# сохранение -> загрузка -> продолжение
	main.vehicle_id = "loader"
	main.start_contract(_index("fj_road"))
	var s: Node = main.shift
	s.loader.blade_target = 0.012
	s.loader.blade_height = 0.012
	for i in 1500:
		s.tick(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0)
	var mass: float = s.window.world_mass()
	var pos: Vector2 = s.loader.front_pos
	var done: float = s.progress()
	s.scan(s.zone_cells.size())
	done = s.progress()
	check(absf(s.sim.drift_percent()) < 0.0001, "масса после переездов окна", "%.10f %%, переездов %d" % [s.sim.drift_percent(), s.window.window_moves])
	check(main.save_shift(), "смена на большой карте сохраняется")
	var bytes := FileAccess.get_file_as_bytes(main.SAVE_PATH).size()
	main.show_menu()
	check(main.continue_shift(), "сохранение загружается", "%d КБ" % (bytes / 1024))
	s = main.shift
	check(s.contract["id"] == "fj_road" and s.loader.front_pos.distance_to(pos) < 0.01, "позиция и заказ восстановлены")
	check(absf(s.window.world_mass() - mass) < 0.01, "снег восстановлен", "расхождение %.6f кг" % absf(s.window.world_mass() - mass))
	check(absf(s.progress() - done) < 0.002, "прогресс восстановлен", "%.1f %%" % (done * 100.0))
	for i in 120:
		s.tick(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0)
	check(s.loader.front_pos.distance_to(pos) > 1.0, "после загрузки техника едет")
	check(s.safe_return() and s.loader.penetration() < 0.0001, "клавиша R переставляет на дорогу")
	DirAccess.remove_absolute(main.SAVE_PATH)

	# прежние площадки после большой карты
	main.vehicle_id = "loader"
	main.start_contract(0)
	check(main.shift.loader.center().y == 0.0 and main.shift.sim.nx == 256, "прежние площадки без изменений")
	print("=== Нарушений: %d ===" % failures)
	quit(1 if failures > 0 else 0)
