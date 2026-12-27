extends SceneTree
## Время CPU физического тика и тяжёлых операций на фиксированном сценарии автопроезда.
## Работает и на исходной версии: godot --headless --path . -s res://tests/perf.gd
var main: Node

func _initialize() -> void:
	_run.call_deferred()

func _stat(name: String, a: PackedFloat64Array) -> void:
	a.sort()
	var t := 0.0
	for v in a:
		t += v
	print("%-24s n=%d  ср. %.2f  p50 %.2f  p95 %.2f  p99 %.2f  max %.2f мс" % [name, a.size(), t / a.size(),
		a[a.size() / 2], a[int(a.size() * 0.95)], a[int(a.size() * 0.99)], a[a.size() - 1]])

func _run() -> void:
	var path := "user://shift.save"
	var backup := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.start_contract(0)
	main.state = main.State.PAUSE
	var shift: Node = main.shift
	var ticks := PackedFloat64Array()
	var time := 0.0
	while true:
		var c: Array = main._autodrive_command(time)
		if c.is_empty():
			break
		time += 1.0 / 60.0
		shift.loader.blade_angle_target = deg_to_rad(c[3])
		shift.loader.blade_target = 0.012 if c[4] else 0.55
		var t0 := Time.get_ticks_usec()
		shift.tick(1.0 / 60.0, c[1], c[2], 0.0, 0.0)
		ticks.append((Time.get_ticks_usec() - t0) / 1000.0)
	_stat("тик смены (физика+снег)", ticks)
	var saves := PackedFloat64Array()
	for i in 10:
		main.state = main.State.PLAY
		var t0 := Time.get_ticks_usec()
		if shift.has_method("update_routes"):
			main.save_shift(true)
		else:
			main.save_shift()
		saves.append((Time.get_ticks_usec() - t0) / 1000.0)
		main.state = main.State.PAUSE
		OS.delay_msec(150)
	_stat("автосохранение (кадр)", saves)
	if shift.has_method("update_routes"):
		var a := PackedFloat64Array()
		var b := PackedFloat64Array()
		for i in 30:
			var t0 := Time.get_ticks_usec()
			shift.update_routes()
			a.append((Time.get_ticks_usec() - t0) / 1000.0)
			t0 = Time.get_ticks_usec()
			shift.loader.clearance(1.0)
			b.append((Time.get_ticks_usec() - t0) / 1000.0)
		_stat("расчёт маршрутов", a)
		_stat("датчик расстояния", b)
		main._join_save()
	DirAccess.remove_absolute(path)
	if not backup.is_empty():
		FileAccess.open(path, FileAccess.WRITE).store_buffer(backup)
	quit()
