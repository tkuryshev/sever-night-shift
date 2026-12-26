extends RefCounted
## Сравнительный стенд. Использует тот же SnowSim, что и игра.

const SnowSim = preload("res://scripts/sim/snow_sim.gd")

const DT := 1.0 / 60.0
const HALF := 6.0
const DEPTH := 0.20
const CELL := 0.125
const DIR := "user://bench/"

const CASES := [
	{"id": 0, "name": "0_rest", "title": "0. Покой 6 с", "angle": 0.0, "lift": 0.02},
	{"id": 1, "name": "1_straight", "title": "1. Прямой проход 0°", "angle": 0.0, "lift": 0.02},
	{"id": 2, "name": "2_plus30", "title": "2. Отвал +30°", "angle": 30.0, "lift": 0.02},
	{"id": 3, "name": "3_minus30", "title": "3. Отвал −30°", "angle": -30.0, "lift": 0.02},
	{"id": 4, "name": "4_raised", "title": "4. Кромка поднята 0.5 м", "angle": 0.0, "lift": 0.5},
]


static func make_sim() -> SnowSim:
	var sim := SnowSim.new()
	sim.setup(-HALF, -HALF, HALF * 2.0, HALF * 2.0, CELL)
	sim.reset(DEPTH)
	return sim


static func pose(case_id: int, t: float) -> SnowSim.Blade:
	var c: Dictionary = CASES[case_id]
	var z := 4.0 - 2.0 * minf(t, 4.0)
	return SnowSim.Blade.new(0.0, z, deg_to_rad(c["angle"]), c["lift"], 3.0, 1.0)


static func percentile(values: PackedFloat64Array, p: float) -> float:
	if values.is_empty():
		return 0.0
	var copy := values.duplicate()
	copy.sort()
	return copy[clampi(int(ceil(p * copy.size())) - 1, 0, copy.size() - 1)]


static func mean(values: PackedFloat64Array) -> float:
	var total := 0.0
	for v in values:
		total += v
	return total / maxi(1, values.size())


static func mass_where(sim: SnowSim, x_sign: int) -> float:
	var total := 0.0
	for i in sim.nx * sim.nz:
		if sim.cell_center(i).x * x_sign > 0.0:
			total += sim.m[i]
	return total


static func invalid_cells(sim: SnowSim) -> int:
	var bad := 0
	for i in sim.nx * sim.nz:
		if is_nan(sim.m[i]) or is_inf(sim.m[i]) or is_nan(sim.h[i]) or sim.m[i] < 0.0:
			bad += 1
	return bad


static func peak(sim: SnowSim) -> float:
	var best := 0.0
	for v in sim.h:
		best = maxf(best, v)
	return best


static func max_step_between_neighbours(sim: SnowSim) -> float:
	var best := 0.0
	for j in sim.nz - 1:
		for i in sim.nx - 1:
			var k := j * sim.nx + i
			best = maxf(best, maxf(absf(sim.h[k] - sim.h[k + 1]), absf(sim.h[k] - sim.h[k + sim.nx])))
	return best


static func residual(sim: SnowSim) -> float:
	## Средняя толщина в полосе |x|<1, |z|<3.
	var total := 0.0
	var count := 0
	for i in sim.nx * sim.nz:
		var p := sim.cell_center(i)
		if absf(p.x) < 1.0 and absf(p.y) < 3.0:
			total += sim.h[i]
			count += 1
	return total / maxi(1, count)


static func run_case(case_id: int) -> Dictionary:
	var sim := make_sim()
	var initial := sim.total_mass()
	var times := PackedFloat64Array()
	var drag := 0.0
	var drag_n := 0
	var previous := pose(case_id, 0.0)
	var last_second := PackedFloat64Array()
	for step_i in 360:
		var t := (step_i + 1) * DT
		var current := pose(case_id, t)
		if step_i == 300:
			last_second = sim.m.duplicate()
		var t0 := Time.get_ticks_usec()
		if case_id == 0:
			sim.step(DT)
		else:
			sim.step(DT, previous, current)
		times.append((Time.get_ticks_usec() - t0) / 1000.0)
		if step_i < 240:
			drag += sim.force_on_blade().y  # движение вдоль -Z, сопротивление направлено в +Z
			drag_n += 1
		previous = current
	var moved_late := 0.0
	for i in sim.nx * sim.nz:
		moved_late += absf(sim.m[i] - last_second[i])
	return {
		"case": CASES[case_id]["name"], "initial_kg": initial, "final_kg": sim.total_mass(),
		"peak_m": peak(sim), "left_kg": mass_where(sim, -1), "right_kg": mass_where(sim, 1),
		"drag_N": drag / drag_n, "mean_ms": mean(times), "p95_ms": percentile(times, 0.95),
		"residual_m": residual(sim), "moved_last_s_kg": moved_late * 0.5,
		"active_end": sim.active_count(), "invalid": invalid_cells(sim),
		"clamps": sim.clamp_count, "blocked": sim.blocked_events,
		"max_step_m": max_step_between_neighbours(sim), "sim": sim,
	}


static func write_height(sim: SnowSim, path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	for row in 120:
		var z := -5.95 + row * 0.1
		var parts := PackedStringArray()
		for col in 120:
			parts.append("%.5f" % sim.sample_height(-5.95 + col * 0.1, z))
		file.store_line(",".join(parts))
	return true


static func write_reports(results: Array) -> bool:
	DirAccess.make_dir_recursive_absolute(DIR)
	var table := FileAccess.open(DIR + "results.csv", FileAccess.WRITE)
	var extra := FileAccess.open(DIR + "extra.csv", FileAccess.WRITE)
	if table == null or extra == null:
		return false
	table.store_line("case,initial_kg,final_kg,peak_m,left_kg,right_kg,drag_N,mean_ms,p95_ms")
	extra.store_line("case,residual_m,moved_last_s_kg,active_end,invalid_cells,clamps,blocked,max_step_m,drift_percent")
	for r: Dictionary in results:
		table.store_line("%s,%.4f,%.4f,%.4f,%.3f,%.3f,%.1f,%.4f,%.4f" % [r["case"], r["initial_kg"],
			r["final_kg"], r["peak_m"], r["left_kg"], r["right_kg"], r["drag_N"], r["mean_ms"], r["p95_ms"]])
		extra.store_line("%s,%.5f,%.4f,%d,%d,%d,%d,%.4f,%.7f" % [r["case"], r["residual_m"],
			r["moved_last_s_kg"], r["active_end"], r["invalid"], r["clamps"], r["blocked"], r["max_step_m"],
			(r["final_kg"] - r["initial_kg"]) / r["initial_kg"] * 100.0])
	var ok := true
	for i in results.size():
		ok = write_height(results[i]["sim"], DIR + "height%d.csv" % i) and ok
	return ok
