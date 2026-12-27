extends SceneTree
## Сквозной тест игры без рендера:
##   godot --headless --path . -s res://tests/smoke_game.gd
## Флаг "-- --quick" пропускает автопилот полного заказа.

const Loader = preload("res://scripts/vehicle/loader.gd")

var failures := 0
var main: Node


func check(name: String, condition: bool, info := "") -> void:
	if not condition:
		failures += 1
	print("[%s] %s  %s" % ["PASS" if condition else "FAIL", name, info])


func _initialize() -> void:
	_run.call_deferred()


func _frames(count: int) -> void:
	for i in count:
		await physics_frame


func _heights_difference(a: PackedFloat32Array, b: PackedFloat32Array) -> int:
	var n := 0
	for i in a.size():
		if absf(a[i] - b[i]) > 0.01:
			n += 1
	return n


func _run() -> void:
	# Не трогаем настоящее сохранение игрока: копируем и восстанавливаем
	var save_path := "user://shift.save"
	var backup := PackedByteArray()
	if FileAccess.file_exists(save_path):
		backup = FileAccess.get_file_as_bytes(save_path)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(3)
	var shift: Node = main.shift
	check("меню создаёт площадку, свет, камеру и технику",
		shift != null and shift.level.sun != null and shift.rig.camera != null and shift.loader != null and main.ui_root != null)
	main.start_contract(0)
	main.input_override = {"throttle": 0.0}
	await _frames(5)
	shift = main.shift
	check("старт без пересечения с препятствиями", shift.loader.penetration() < 0.0001)
	var start: Vector2 = shift.loader.front_pos
	var before: PackedFloat32Array = shift.sim.h.duplicate()
	main.input_override = {"throttle": 1.0}
	await _frames(90)
	check("газ двигает технику вперёд (-Z)", shift.loader.front_pos.y < start.y - 1.0, "%.2f м" % (start.y - shift.loader.front_pos.y))
	var tracks := _heights_difference(before, shift.sim.h)
	var blade_cell: float = shift.sim.sample_height(shift.loader.blade_pose().x, shift.loader.blade_pose().z - 0.5)
	check("поднятый отвал не убирает снег (есть только колея)", blade_cell > 0.17 and shift.progress() < 0.02,
		"изменено ячеек %d, высота перед отвалом %.2f" % [tracks, blade_cell])
	main.input_override = {"throttle": 0.0}
	shift.loader.blade_target = Loader.BLADE_DOWN
	await _frames(100)
	before = shift.sim.h.duplicate()
	main.input_override = {"throttle": 1.0}
	await _frames(150)
	var blade: Variant = shift.loader.blade_pose()
	check("опущенный отвал меняет видимую поверхность", _heights_difference(before, shift.sim.h) > 500
		and shift.sim.berm_mass > 50.0, "клин %.0f кг, нагрузка %.0f Н" % [shift.sim.berm_mass, shift.sim.force_on_blade().length()])
	check("кромка берётся из трансформации отвала", absf(blade.y - Loader.BLADE_DOWN) < 0.001 and absf(blade.x - shift.loader.front_pos.x) < 0.01)
	check("масса на площадке сохраняется", absf(shift.sim.drift_percent()) < 0.1, "%.7f%%" % shift.sim.drift_percent())

	# Пауза
	main.pause()
	var frozen: Vector2 = shift.loader.front_pos
	await _frames(30)
	check("на паузе техника не едет", shift.loader.front_pos == frozen)
	main.resume()
	main.input_override = {"throttle": -1.0, "steer": 1.0}
	await _frames(240)
	check("задний ход и поворот", shift.loader.speed < -0.3 and absf(shift.loader.heading) > 0.1,
		"v=%.2f м/с, курс=%.2f" % [shift.loader.speed, shift.loader.heading])
	check("скорость заднего хода ограничена", absf(shift.loader.speed) <= Loader.MAX_REVERSE + 0.01)

	# Упор в стену: нет бесконечного ускорения и проникновения
	shift.loader.place(Vector2(-4.0, -10.5), 0.0)
	shift._previous_blade = shift.loader.blade_pose()
	main.input_override = {"throttle": 1.0}
	await _frames(200)
	check("стена мастерской останавливает технику", absf(shift.loader.speed) < 0.3 and shift.loader.penetration() < 0.01
		and shift.loader.blade_pose().z > -15.5, "z кромки %.2f" % shift.loader.blade_pose().z)
	var mass_before: float = shift.sim.total_mass()
	shift.safe_return()
	check("R: перестановка не меняет снег", shift.sim.total_mass() == mass_before and shift.loader.penetration() < 0.001)

	await _test_keyboard()
	shift = main.shift

	# Сохранение и продолжение
	main.input_override = {"throttle": 0.0}
	await _frames(30)
	var saved_heights: PackedFloat32Array = shift.sim.h.duplicate()
	var saved_pos: Vector2 = shift.loader.front_pos
	var saved_time: float = shift.elapsed
	check("сохранение записано", main.save_shift())
	main.show_menu()
	await _frames(3)
	check("продолжить смену", main.continue_shift())
	shift = main.shift
	check("после загрузки снег и техника на месте", _heights_difference(saved_heights, shift.sim.h) == 0
		and shift.loader.front_pos.distance_to(saved_pos) < 0.01 and absf(shift.elapsed - saved_time) < 0.2)

	if "--quick" not in OS.get_cmdline_user_args():
		await _autopilot()
	main.start_contract(1)
	await _frames(20)
	check("второй контракт запускается", main.shift.contract["id"] == "night" and main.shift.loader.penetration() < 0.0001)
	for id in 5:
		main.start_bench(id)
		await _frames(8)
	check("стенд в 3D запускается", main.bench_view != null and main.bench_view.sim.total_mass() > 5759.0)

	DirAccess.remove_absolute(save_path)
	if not backup.is_empty():
		FileAccess.open(save_path, FileAccess.WRITE).store_buffer(backup)
	print("=== Нарушений: %d ===" % failures)
	quit(0 if failures == 0 else 1)


func _key(code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code  # только физический код: раскладка не важна
	event.pressed = down
	Input.parse_input_event(event)


func _tap(code: Key) -> void:
	_key(code, true)
	await _frames(2)
	_key(code, false)
	await _frames(2)


func _test_keyboard() -> void:
	main.start_contract(0)
	main.input_override = {}
	await _frames(3)
	var shift: Node = main.shift
	var y: float = shift.loader.front_pos.y
	_key(KEY_W, true)
	await _frames(60)
	_key(KEY_W, false)
	check("клавиша W (физический код) двигает технику", shift.loader.front_pos.y < y - 0.5)
	await _tap(KEY_SPACE)
	check("Пробел опускает отвал", shift.loader.blade_target < 0.1)
	_key(KEY_Q, true)
	await _frames(30)
	_key(KEY_Q, false)
	check("Q поворачивает отвал", shift.loader.blade_angle > 0.05)
	await _tap(KEY_C)
	check("C переключает камеру", shift.rig.mode == 1)
	await _tap(KEY_F3)
	check("F3 включает диагностику", main.hud.diagnostics)
	await _tap(KEY_F4)
	await _tap(KEY_ESCAPE)
	check("Esc ставит паузу", main.state == main.State.PAUSE)
	y = shift.loader.front_pos.y
	_key(KEY_W, true)
	await _frames(30)
	_key(KEY_W, false)
	check("на паузе клавиши не двигают технику", shift.loader.front_pos.y == y)
	await _tap(KEY_ESCAPE)
	check("Esc снимает паузу", main.state == main.State.PLAY)
	main.input_override = {"throttle": 0.0}


func _pass(start_blade: Vector2, heading: float, length: float, angle := 0.0) -> void:
	## Один настоящий проход: техника ставится в начало полосы и едет вперёд с опущенным отвалом.
	var shift: Node = main.shift
	var loader: Node = shift.loader
	var f := Loader.fwd(heading)
	loader.blade_angle = angle
	loader.blade_angle_target = angle
	loader.blade_height = Loader.BLADE_DOWN
	loader.blade_target = Loader.BLADE_DOWN
	loader.place(start_blade - f * 1.85, heading)
	shift._previous_blade = loader.blade_pose()
	var from: Vector2 = loader.front_pos
	var guard := 0
	while loader.front_pos.distance_to(from) < length and guard < 900:
		shift.tick(1.0 / 60.0, 1.0, 0.0, 0.0, 0.0)
		guard += 1
		if loader.blocked_contact:
			break
	for i in 30:
		shift.tick(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0)


func _autopilot() -> void:
	main.start_contract(0)
	main.input_override = {"throttle": 0.0}
	main.state = main.State.PAUSE  # тики подаёт только автопилот
	var shift: Node = main.shift
	var t0 := Time.get_ticks_msec()
	var passes := 0
	# Подход к воротам и проезд - на запад, парковка - на юг
	for round_id in 2:
		var shift_z := 0.0 if round_id == 0 else 1.35
		for z: float in [-13.4, -10.8, -8.4, -5.7, -3.0, -0.3, 2.4, 5.1, 7.8, 9.8]:
			var row := z + (shift_z if z > -13.0 and z < 9.0 else 0.0)
			var east := 1.0 if row < -10.0 else 3.6
			_pass(Vector2(east, row), PI * 0.5, east + 9.8)
			passes += 1
		for x: float in [3.3, 5.9, 7.8]:
			_pass(Vector2(x - (0.6 if round_id == 1 else 0.0), -10.0), PI, 17.0)
			passes += 1
		print("  круг %d: расчищено %.1f%%, проходов %d, смена %.0f с, дрейф %.6f%%" % [round_id + 1,
			shift.progress() * 100.0, passes, shift.elapsed, shift.sim.drift_percent()])
		shift.scan(shift.zone_cells.size())
		if shift.progress() >= 0.9:
			break
	shift.scan(shift.zone_cells.size())
	for z: Array in shift.contract["zones"]:
		print("  зона %s: %.0f%%" % [z[0], shift.zone_progress(z[1]) * 100.0])
	check("автопилот: заказ физически выполним (>= 88%)", shift.progress() >= 0.88, "%.1f%% за %d проходов, %.1f с расчёта" % [
		shift.progress() * 100.0, passes, (Time.get_ticks_msec() - t0) / 1000.0])
	check("автопилот: масса сохранена", absf(shift.sim.drift_percent()) < 0.1, "%.6f%%, заторы %d, ограничения %d" % [
		shift.sim.drift_percent(), shift.sim.blocked_events, shift.sim.clamp_count])
	var times: PackedFloat64Array = shift.snow_ms.duplicate()
	times.sort()
	print("  время снега (последние 600 тиков): p50 %.2f мс, p95 %.2f мс" % [times[times.size() / 2], times[int(times.size() * 0.95)]])
	shift.loader.blade_height = Loader.BLADE_UP
	shift.loader.blade_target = Loader.BLADE_UP
	shift.loader.blade_angle = 0.0
	shift.loader.blade_angle_target = 0.0
	shift.loader.place(Vector2(-0.5, 12.5), 0.0)
	shift._previous_blade = shift.loader.blade_pose()
	main.state = main.State.PLAY
	await _frames(150)
	check("остановка в зоне возврата сдаёт смену с отчётом", main.state == main.State.RESULT and main.screen != null)
	if main.state == main.State.RESULT:
		var r: Dictionary = shift.report()
		print("  маршруты %s, вешки %d, штраф %d" % [str(r["routes"]), r["stakes"], r["penalty"]])
		print("  отчёт: %.0f м², убрано %.1f т, оплата %d ₽, качество %.1f%%" % [r["area"], r["moved_kg"] / 1000.0, r["pay"], r["progress"] * 100.0])
