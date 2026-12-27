extends SceneTree
## Headless-тесты модели снега:  godot --headless --path . -s res://tests/run_tests.gd
## Код возврата 0 - все проверки пройдены, 1 - есть нарушения.

const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const Bench = preload("res://scripts/sim/bench.gd")

var failures := 0


func check(name: String, condition: bool, info := "") -> void:
	if not condition:
		failures += 1
	print("[%s] %s  %s" % ["PASS" if condition else "FAIL", name, info])


func _initialize() -> void:
	var results: Array = []
	for id in 5:
		var r := Bench.run_case(id)
		results.append(r)
		var drift: float = absf(r["final_kg"] - r["initial_kg"]) / r["initial_kg"] * 100.0
		print("--- %s: peak=%.3f residual=%.4f L=%.1f R=%.1f drag=%.0f mean=%.3fms p95=%.3fms active=%d late=%.3fkg step=%.3f blocked=%d" % [
			r["case"], r["peak_m"], r["residual_m"], r["left_kg"], r["right_kg"], r["drag_N"],
			r["mean_ms"], r["p95_ms"], r["active_end"], r["moved_last_s_kg"], r["max_step_m"], r["blocked"]])
		check("%s: дрейф массы < 0.1%%" % r["case"], drift < 0.1, "%.8f%%" % drift)
		check("%s: нет NaN и отрицательной массы" % r["case"], r["invalid"] == 0 and r["clamps"] == 0)
	check("отчёты CSV записаны", Bench.write_reports(results), ProjectSettings.globalize_path(Bench.DIR))

	var rest: SnowSim = results[0]["sim"]
	var deviation := 0.0
	for v in rest.h:
		deviation = maxf(deviation, absf(v - 0.2))
	check("покой: слой не дрейфует", deviation < 1e-5, "max=%.7f м" % deviation)
	check("покой: начальная масса 5760 кг", absf(results[0]["initial_kg"] - 5760.0) < 0.01)
	var raised: SnowSim = results[4]["sim"]
	deviation = 0.0
	for v in raised.h:
		deviation = maxf(deviation, absf(v - 0.2))
	check("поднятый отвал не касается снега", deviation < 1e-5 and results[4]["drag_N"] == 0.0)
	var res1: float = results[1]["residual_m"]
	check("прямой проход: остаток 1.5-4.5 см", res1 > 0.015 and res1 < 0.045, "%.2f см" % (res1 * 100.0))
	var asym: float = absf(results[1]["left_kg"] - results[1]["right_kg"])
	check("0°: симметрия (< 1% массы)", asym < 57.6, "%.3f кг" % asym)
	var side2: float = results[2]["left_kg"] - results[2]["right_kg"]
	var side3: float = results[3]["left_kg"] - results[3]["right_kg"]
	check("+30°: боковой сход влево (-X)", side2 > 100.0, "%.1f кг" % side2)
	check("-30°: боковой сход вправо (+X)", side3 < -100.0, "%.1f кг" % side3)
	for id in [1, 2, 3]:
		check("%s: нет столбов (пик < 1.3 м)" % results[id]["case"], results[id]["peak_m"] < 1.3)
		check("%s: после остановки успокаивается" % results[id]["case"],
			results[id]["moved_last_s_kg"] < 2.0, "%.3f кг за последнюю секунду" % results[id]["moved_last_s_kg"])

	_test_second_pass()
	_test_stop_and_reverse()
	_test_turn_at_wall()
	_test_seam_and_walls()
	_test_save_load()
	_test_frame_rate()
	_test_compaction()

	print("=== Нарушений: %d ===" % failures)
	quit(0 if failures == 0 else 1)


func _drive(sim: SnowSim, x0: float, z0: float, x1: float, z1: float, yaw: float, speed: float,
		y := 0.02, dt := 1.0 / 60.0) -> void:
	var length := Vector2(x1 - x0, z1 - z0).length()
	var steps := maxi(1, int(round(length / speed / dt)))
	var previous := SnowSim.Blade.new(x0, z0, yaw, y)
	for i in steps:
		var t := float(i + 1) / steps
		var current := SnowSim.Blade.new(lerpf(x0, x1, t), lerpf(z0, z1, t), yaw, y)
		sim.step(dt, previous, current)
		previous = current


func _settle(sim: SnowSim, steps := 120) -> void:
	for i in steps:
		sim.step(1.0 / 60.0)


func _test_second_pass() -> void:
	var sim := Bench.make_sim()
	_drive(sim, 0, 4, 0, -4, 0.0, 2.0)
	_settle(sim)
	var first := Bench.residual(sim)
	_drive(sim, 0, 4, 0, -4, 0.0, 2.0)
	_settle(sim)
	var second := Bench.residual(sim)
	check("повторный проход не добавляет снег в колею и не теряет массу",
		second <= first + 0.004 and absf(sim.drift_percent()) < 0.1, "%.4f -> %.4f м" % [first, second])


func _test_stop_and_reverse() -> void:
	var sim := Bench.make_sim()
	_drive(sim, 0, 4, 0, 0, 0.0, 2.0)
	# v2: отвал остаётся в модели во время паузы, как в игре. Без него вал осыпается на место отвала,
	# и вернувшийся отвал законно толкает этот снег тыльной стороной. Условия и пороги прежние.
	var parked := SnowSim.Blade.new(0.0, 0.0, 0.0, 0.02)
	for i in 120:
		sim.step(1.0 / 60.0, parked, parked)
	var frozen := sim.h.duplicate()
	for i in 180:
		sim.step(1.0 / 60.0, parked, parked)
	var moved := 0.0
	for i in frozen.size():
		moved = maxf(moved, absf(sim.h[i] - frozen[i]))
	check("остановка перед валом: вал держит форму", moved < 0.005, "max=%.4f м, высота вала %.2f м" % [moved, Bench.peak(sim)])
	var behind_before := _mass_in(sim, -1.25, 1.0, 1.25, 2.5)
	var peak_before := Bench.peak(sim)
	_drive(sim, 0, 0, 0, 3, 0.0, 1.5)
	_settle(sim, 240)
	var behind_after := _mass_in(sim, -1.25, 1.0, 1.25, 2.5)
	check("реверс не тащит вал за отвалом", absf(behind_after - behind_before) < 1.0,
		"в колее позади %.2f -> %.2f кг" % [behind_before, behind_after])
	var face := 0.0
	var z := -1.5
	while z < 1.5:
		face = maxf(face, absf(sim.sample_height(0.0625, z) - sim.sample_height(0.0625, z + Bench.CELL)))
		z += Bench.CELL
	var limit := tan(deg_to_rad(sim.angle_start_deg)) * Bench.CELL + sim.cohesion + 0.01
	check("отвал отошёл: отвесной грани не остаётся", face <= limit and Bench.peak(sim) <= peak_before + 0.001,
		"макс. перепад %.3f м (предел %.3f), пик %.2f -> %.2f м" % [face, limit, peak_before, Bench.peak(sim)])
	check("реверс: масса сохранена", absf(sim.drift_percent()) < 0.1, "%.7f%%" % sim.drift_percent())


func _mass_in(sim: SnowSim, x0: float, z0: float, x1: float, z1: float) -> float:
	var total := 0.0
	for i in sim.nx * sim.nz:
		var p := sim.cell_center(i)
		if p.x >= x0 and p.x < x1 and p.y >= z0 and p.y < z1:
			total += sim.m[i]
	return total


func _test_turn_at_wall() -> void:
	var sim := Bench.make_sim()
	var previous := SnowSim.Blade.new(3.5, 1.0, 0.0, 0.02)
	for i in 240:
		var t := float(i + 1) / 240.0
		var current := SnowSim.Blade.new(3.5 + 0.9 * t, 1.0 - 6.6 * t, -0.9 * t, 0.02)
		sim.step(1.0 / 60.0, previous, current)
		previous = current
	check("поворот у границы: масса сохранена, NaN нет",
		absf(sim.drift_percent()) < 0.1 and Bench.invalid_cells(sim) == 0,
		"дрейф %.7f%%, пик %.2f м, заблокировано %d" % [sim.drift_percent(), Bench.peak(sim), sim.blocked_events])


func _test_seam_and_walls() -> void:
	var sim := SnowSim.new()
	sim.setup(-6, -6, 12, 12, Bench.CELL)
	sim.add_solid_rect(-6, -3.0, 6, -2.0)
	sim.reset(0.2)
	_drive(sim, 0, 4, 0, -1.75, 0.0, 2.0)
	_settle(sim)
	var behind := _mass_in(sim, -6, -6, 6, -3)
	var expected := 12.0 * 3.0 * 0.2 * 200.0
	check("стена: снег не проходит насквозь", absf(behind - expected) < 0.01 and _mass_in(sim, -6, -3, 6, -2) == 0.0,
		"за стеной %.2f из %.2f кг" % [behind, expected])
	check("стена: масса сохранена", absf(sim.drift_percent()) < 0.1, "%.7f%%" % sim.drift_percent())
	# Стык тайлов визуализации проходит по x=0 и z=0: там не должно быть разрыва расчёта
	var jump := absf(sim.sample_height(-0.001, 0.4) - sim.sample_height(0.001, 0.4))
	check("стык тайлов: поле высот непрерывно", jump < 0.002, "%.5f м" % jump)


func _test_save_load() -> void:
	var a := Bench.make_sim()
	_drive(a, 0, 4, 0, 1, 0.3, 2.0)
	var state := a.get_state()
	var path := "user://test_state.bin"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_var(state)
	file.close()
	var b := Bench.make_sim()
	var loaded: Dictionary = FileAccess.open(path, FileAccess.READ).get_var()
	var ok := b.set_state(loaded)
	_drive(a, 0, 1, 0, -1, 0.3, 2.0)
	_drive(b, 0, 1, 0, -1, 0.3, 2.0)
	var diff := 0.0
	for i in a.h.size():
		diff = maxf(diff, absf(a.m[i] - b.m[i]))
	check("сохранение -> загрузка -> продолжение", ok and diff < 1e-6, "max расхождение %.9f кг" % diff)
	DirAccess.remove_absolute(path)


func _test_frame_rate() -> void:
	var a := Bench.make_sim()
	var b := Bench.make_sim()
	_drive(a, 0, 4, 0, -3, 0.0, 2.0, 0.02, 1.0 / 60.0)
	_drive(b, 0, 4, 0, -3, 0.0, 2.0, 0.02, 1.0 / 30.0)
	_settle(a)
	_settle(b)
	var diff := 0.0
	for i in a.m.size():
		diff += absf(a.m[i] - b.m[i])
	var percent := diff * 0.5 / a.total_mass() * 100.0
	# Игра всегда использует фиксированный шаг 1/60; это проверка подшагов
	check("шаг 1/60 и 1/30 дают близкое распределение", percent < 6.0, "перераспределено %.2f%% массы" % percent)


func _test_compaction() -> void:
	var sim := Bench.make_sim()
	var before := sim.total_mass()
	for i in 30:
		sim.compact_patch(0.0, 2.0 - i * 0.1, 0.0, 0.27, 0.3, 0.1)
	var height := sim.sample_height(0.0, 0.5)
	check("колея: высота уменьшается, масса прежняя",
		height < 0.15 and height > 0.08 and absf(sim.total_mass() - before) < 1e-6, "%.3f м" % height)
