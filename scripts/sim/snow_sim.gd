extends RefCounted
## Модель сухого зернистого снега на регулярной сетке (2.5D).
## СИ, Y вверх. Ячейка хранит массу (кг) и плотность (кг/м³); высота = m / (rho * s²).
## Это НЕ DEM и не MPM: локальный перенос массы парами "списание/поступление".
## Модуль не зависит от рендера и узлов сцены: его используют и игра, и стенд.

const G := 9.81
const BACK_END := 0.32         # м: у торцов отвала снег обтекает боковину
const BACK_CLEARANCE := 0.035   # м: зазор тыльной стороны отвала над остатком
const RHO_LOOSE := 200.0
const RHO_PUSHED := 330.0   # предел уплотнения толканием отвалом
const RHO_TRACK := 390.0    # предел уплотнения колесом
const RHO_MAX := 430.0      # абсолютный предел плотности

# Параметры материала (подлежат настройке)
var angle_start_deg := 40.0  # угол срыва осыпания
var angle_stop_deg := 32.0   # угол остановки
var cohesion := 0.018        # м, дополнительная связность покоящегося снега
var blade_friction := 0.32   # трение снег-отвал
var relax_iterations := 3
var relax_budget := 2600     # макс. ячеек за итерацию; остаток ждёт следующих тиков

var nx := 0
var nz := 0
var cell := 0.125
var area := 0.015625
var origin_x := 0.0
var origin_z := 0.0

var m := PackedFloat64Array()
var rho := PackedFloat32Array()
var h := PackedFloat32Array()
var solid := PackedByteArray()
var flowing := PackedByteArray()
var queued := PackedByteArray()
var queue := PackedInt32Array()

var _side := PackedByteArray()      # 1 - перед кромкой, 2 - за кромкой
var _side_list := PackedInt32Array()
var _dm := PackedFloat64Array()
var _dv := PackedFloat64Array()
var _touched := PackedByteArray()
var _touched_list := PackedInt32Array()

# Диагностика
var initial_mass := 0.0
var clamp_count := 0       # аварийные ограничения (отрицательная масса)
var blocked_events := 0    # снегу некуда было уйти
var processed_cells := 0
var swept_total := 0.0     # суммарная масса, подрезанная отвалом, кг
var flow_rate := 0.0       # кг/с, подрезаемый поток за последний шаг
var berm_mass := 0.0       # кг снега в клине перед отвалом
var changed := true        # поверхность менялась (для визуализации)
var flights: Array = []    # брошенный снег в полёте: [x, z, масса, осталось с]
var airborne_mass := 0.0   # кг в воздухе (входят в общую массу)

var _force := Vector2.ZERO
var _blade_y := 0.0
var _blade_top := 1.0
var _blade_active := false
var _last_blade: Blade
var _last_travel := 0.0
var _blocked_mass := 0.0
var _swept_step := 0.0


class Blade:
	## Поза кромки отвала. (x,z) - середина нижней кромки, y - высота кромки над основанием.
	## yaw - поворот вокруг +Y (правая рука). При yaw=0 ширина по X, вперёд = -Z.
	var x := 0.0
	var z := 0.0
	var yaw := 0.0
	var y := 0.0
	var width := 3.0
	var height := 1.0

	func _init(px := 0.0, pz := 0.0, pyaw := 0.0, py := 0.02, pwidth := 3.0, pheight := 1.0) -> void:
		x = px
		z = pz
		yaw = pyaw
		y = py
		width = pwidth
		height = pheight

	func duplicate_blade() -> Blade:
		return Blade.new(x, z, yaw, y, width, height)


func setup(min_x: float, min_z: float, size_x: float, size_z: float, cell_size := 0.125) -> void:
	cell = cell_size
	area = cell * cell
	nx = int(round(size_x / cell))
	nz = int(round(size_z / cell))
	origin_x = min_x
	origin_z = min_z
	var n := nx * nz
	m.resize(n)
	rho.resize(n)
	h.resize(n)
	solid.resize(n)
	flowing.resize(n)
	queued.resize(n)
	_side.resize(n)
	_dm.resize(n)
	_dv.resize(n)
	_touched.resize(n)
	solid.fill(0)
	reset(0.0)


func reset(depth: float, density := RHO_LOOSE) -> void:
	## Полный сброс: ровный слой заданной толщины.
	var mass := depth * density * area
	for i in nx * nz:
		if solid[i] == 0:
			m[i] = mass
			h[i] = depth
		else:
			m[i] = 0.0
			h[i] = 0.0
		rho[i] = density
	_clear_work()
	initial_mass = total_mass()
	clamp_count = 0
	blocked_events = 0
	swept_total = 0.0
	flow_rate = 0.0
	berm_mass = 0.0
	_force = Vector2.ZERO
	flights.clear()
	airborne_mass = 0.0
	changed = true


func _clear_work() -> void:
	flowing.fill(0)
	queued.fill(0)
	_side.fill(0)
	_dm.fill(0.0)
	_dv.fill(0.0)
	_touched.fill(0)
	queue.clear()
	_side_list.clear()
	_touched_list.clear()
	_last_blade = null
	_last_travel = 0.0


func add_solid_rect(x0: float, z0: float, x1: float, z1: float) -> void:
	## Непроходимая для снега область. Вызывать до reset().
	var i0 := clampi(int(floor((x0 - origin_x) / cell + 0.5)), 0, nx)
	var i1 := clampi(int(floor((x1 - origin_x) / cell + 0.5)), 0, nx)
	var j0 := clampi(int(floor((z0 - origin_z) / cell + 0.5)), 0, nz)
	var j1 := clampi(int(floor((z1 - origin_z) / cell + 0.5)), 0, nz)
	for j in range(j0, j1):
		for i in range(i0, i1):
			solid[j * nx + i] = 1


func set_depth(i: int, depth: float, density := RHO_LOOSE) -> void:
	if solid[i] != 0:
		return
	m[i] = depth * density * area
	rho[i] = density
	h[i] = depth
	changed = true


func finish_fill() -> void:
	initial_mass = total_mass()


func total_mass() -> float:
	var t := airborne_mass
	for i in nx * nz:
		t += m[i]
	return t


func active_count() -> int:
	return queue.size()


func active_mass() -> float:
	var t := 0.0
	for i in queue:
		t += m[i]
	return t


func drift_percent() -> float:
	if initial_mass <= 0.0:
		return 0.0
	return (total_mass() - initial_mass) / initial_mass * 100.0


func force_on_blade() -> Vector2:
	## Сила сопротивления снега на отвале в плоскости XZ, Н.
	return _force


func cell_center(i: int) -> Vector2:
	return Vector2(origin_x + (i % nx + 0.5) * cell, origin_z + (i / nx + 0.5) * cell)


func index_at(x: float, z: float) -> int:
	var i := int(floor((x - origin_x) / cell))
	var j := int(floor((z - origin_z) / cell))
	if i < 0 or j < 0 or i >= nx or j >= nz:
		return -1
	return j * nx + i


func sample_height(x: float, z: float) -> float:
	## Билинейная высота поверхности по центрам ячеек.
	var fx := clampf((x - origin_x) / cell - 0.5, 0.0, nx - 1.001)
	var fz := clampf((z - origin_z) / cell - 0.5, 0.0, nz - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := j * nx + i
	var a := lerpf(h[k], h[k + 1], tx)
	var b := lerpf(h[k + nx], h[k + nx + 1], tx)
	return lerpf(a, b, tz)


# ---------------------------------------------------------------- Шаг модели

func step(dt: float, previous: Blade = null, current: Blade = null) -> void:
	_force = Vector2.ZERO
	_blocked_mass = 0.0
	_swept_step = 0.0
	processed_cells = 0
	_blade_active = current != null
	_release_face(current)
	var iterations_done := 0
	var forward_travel := 0.0
	var tangent_travel := 0.0
	if current != null:
		if previous == null:
			previous = current
		var travel := _max_travel(previous, current)
		var subs := clampi(int(ceil(travel / (cell * 0.5))), 1, 64)
		var a := previous
		for k in range(1, subs + 1):
			var t := float(k) / subs
			var b := Blade.new(lerpf(previous.x, current.x, t), lerpf(previous.z, current.z, t),
				lerp_angle(previous.yaw, current.yaw, t), lerpf(previous.y, current.y, t),
				current.width, current.height)
			_mark_blade(b)
			_push(a, b)
			var dx := b.x - a.x
			var dz := b.z - a.z
			forward_travel += -sin(b.yaw) * dx - cos(b.yaw) * dz
			tangent_travel += cos(b.yaw) * dx - sin(b.yaw) * dz
			if k < subs and k % 2 == 0:
				_relax()
				iterations_done += 1
			a = b
	else:
		_clear_side()
	for k in maxi(1, relax_iterations - iterations_done):
		_relax()
	flow_rate = _swept_step / maxf(dt, 1e-4)
	swept_total += _swept_step
	if current != null:
		if forward_travel < -0.00001:
			_compute_force(dt, _mirrored(current, maxf(0.17, cell * 1.4)), -forward_travel, -tangent_travel)
		else:
			_compute_force(dt, current, forward_travel, tangent_travel)
	else:
		berm_mass = 0.0


func _max_travel(a: Blade, b: Blade) -> float:
	var best := absf(b.y - a.y)
	for sgn: float in [-0.5, 0.5]:
		var u: float = sgn * b.width
		var dx := (b.x + cos(b.yaw) * u) - (a.x + cos(a.yaw) * u)
		var dz := (b.z - sin(b.yaw) * u) - (a.z - sin(a.yaw) * u)
		best = maxf(best, Vector2(dx, dz).length())
	return best


func _release_face(current: Blade) -> void:
	## Отвал отошёл, поднялся или исчез: грань вала теряет опору и должна осыпаться.
	if _last_blade != null:
		var released := current == null
		if not released:
			var dx := current.x - _last_blade.x
			var dz := current.z - _last_blade.z
			var travel := -sin(current.yaw) * dx - cos(current.yaw) * dz
			var back := travel < -0.0002
			var reversed := travel > 0.0002 and _last_travel < 0.0
			if absf(travel) > 0.0002:
				_last_travel = travel
			released = back or reversed or current.y > _last_blade.y + 0.0005 or dx * dx + dz * dz > 0.25 \
				or absf(angle_difference(current.yaw, _last_blade.yaw)) > 0.001
		if released:
			for k in _side_list:
				# Назад осыпается только грань перед отвалом; вперёд после заднего хода - обе
				if _side[k] == 1 or (_side[k] != 0 and _last_travel > 0.0):
					_activate(k)
	_last_blade = current.duplicate_blade() if current != null else null


func _clear_side() -> void:
	for i in _side_list:
		_side[i] = 0
	_side_list.clear()


func _cell_range(cx: float, cz: float, rx: float, rz: float, fx: float, fz: float,
		half_w: float, d0: float, d1: float) -> Rect2i:
	var xs := PackedFloat32Array()
	var zs := PackedFloat32Array()
	for u: float in [-half_w, half_w]:
		for d: float in [d0, d1]:
			xs.append(cx + rx * u + fx * d)
			zs.append(cz + rz * u + fz * d)
	xs.sort()
	zs.sort()
	var i0 := clampi(int(floor((xs[0] - origin_x) / cell)), 0, nx - 1)
	var i1 := clampi(int(floor((xs[3] - origin_x) / cell)), 0, nx - 1)
	var j0 := clampi(int(floor((zs[0] - origin_z) / cell)), 0, nz - 1)
	var j1 := clampi(int(floor((zs[3] - origin_z) / cell)), 0, nz - 1)
	return Rect2i(i0, j0, i1 - i0 + 1, j1 - j0 + 1)


func _mark_blade(b: Blade) -> void:
	_clear_side()
	_blade_y = b.y
	_blade_top = b.y + b.height
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var rx := cos(b.yaw)
	var rz := -sin(b.yaw)
	var hw := b.width * 0.5
	var rect := _cell_range(b.x, b.z, rx, rz, fx, fz, hw, -0.3, 0.3)
	var reversing := _last_travel < 0.0
	for j in range(rect.position.y, rect.end.y):
		var pz := origin_z + (j + 0.5) * cell - b.z
		for i in range(rect.position.x, rect.end.x):
			var px := origin_x + (i + 0.5) * cell - b.x
			var u := px * rx + pz * rz
			var d := px * fx + pz * fz
			if absf(u) <= hw and d > -0.3 and d < 0.3:
				var k := j * nx + i
				# На заднем ходу корпус отвала изолирован с обеих сторон: снег не сыплется сквозь него
				_side[k] = 1 if d > 0.0 else (3 if reversing and d > -0.175 else 2)
				_side_list.append(k)


func _push(a: Blade, b: Blade) -> void:
	## Всё, что выше кромки в полосе тела отвала, переносится вперёд/вбок.
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var rx := cos(b.yaw)
	var rz := -sin(b.yaw)
	var arx := cos(a.yaw)
	var arz := -sin(a.yaw)
	var hw := b.width * 0.5
	var thick := maxf(0.17, cell * 1.4)
	var lowering := b.y < a.y - 0.0005
	var rect := _cell_range(b.x, b.z, rx, rz, fx, fz, hw, -thick, 0.0)
	var idx := PackedInt32Array()
	var us := PackedFloat32Array()
	var ds := PackedFloat32Array()
	var slides := PackedFloat32Array()
	var backs := PackedByteArray()
	# Тыльная сторона - "отвал наоборот": те же ячейки корпуса, но снег уходит назад
	var mirror := _mirrored(b, thick)
	for j in range(rect.position.y, rect.end.y):
		var cz := origin_z + (j + 0.5) * cell
		for i in range(rect.position.x, rect.end.x):
			var k := j * nx + i
			if h[k] <= b.y + 0.003 or solid[k] != 0:
				continue
			var px := origin_x + (i + 0.5) * cell - b.x
			var pz := cz - b.z
			var u := px * rx + pz * rz
			var d := px * fx + pz * fz
			if absf(u) > hw or d > 0.0 or d <= -thick:
				continue
			# Перемещение именно этой точки кромки (учитывает поворот)
			var mx := (b.x + rx * u) - (a.x + arx * u)
			var mz := (b.z + rz * u) - (a.z + arz * u)
			var dn := mx * fx + mz * fz
			var back := dn < -0.00001
			if back:
				# Тыльная сторона - не нож: тонкий остаток проходит под ней. И толкает она только то,
				# во что въезжает на этом шаге, а не то, что уже осыпалось внутрь корпуса.
				var ox := px + b.x - a.x
				var oz := pz + b.z - a.z
				var entering := ox * -sin(a.yaw) + oz * -cos(a.yaw) <= -thick or absf(ox * arx + oz * arz) > hw
				# У самых торцов снег огибает боковины, а не цепляется тыльной стороной
				if h[k] <= b.y + BACK_CLEARANCE or not entering or absf(u) > hw - BACK_END:
					continue
			if absf(dn) <= 0.00001 and not lowering:
				continue  # боковое скольжение вдоль кромки снег не подрезает
			var dt_ := mx * rx + mz * rz
			var slide := 0.0
			if absf(dn) > 0.00001:
				var carried := clampf(dt_, -blade_friction * absf(dn), blade_friction * absf(dn))
				slide = clampf(-(dt_ - carried) / absf(dn), -1.3, 1.3)
			idx.append(k)
			# В зеркальной системе u' = -u, d' = -thick - d
			us.append(-u if back else u)
			ds.append(-thick - d if back else d)
			slides.append(-slide if back else slide)
			backs.append(1 if back else 0)
	# Сначала снимаем всё, затем раскладываем: результат не зависит от порядка обхода
	var amounts := PackedFloat64Array()
	var dens := PackedFloat32Array()
	amounts.resize(idx.size())
	dens.resize(idx.size())
	for n in idx.size():
		var k := idx[n]
		var excess := h[k] - b.y - (BACK_CLEARANCE if backs[n] == 1 else 0.0)
		var take := m[k] * clampf(excess / h[k], 0.0, 1.0)
		var r := rho[k]
		amounts[n] = take
		dens[n] = minf(RHO_MAX, r + maxf(0.0, RHO_PUSHED - r) * 0.035)
		m[k] -= take
		h[k] = m[k] / (r * area)
		_activate(k)
	for n in idx.size():
		var k := idx[n]
		var take := amounts[n]
		var face := mirror if backs[n] == 1 else b
		# Крупный столб раскладывается частями: каждая скатывается по клину отдельно
		var chunks := clampi(int(ceil(take / (dens[n] * area * 0.11))), 1, 10)
		var part := take / chunks
		var part_h := part / (dens[n] * area)
		var done := true
		var placed := 0
		for c in chunks:
			var ahead := cell * 0.85
			var u2 := us[n] + slides[n] * (ahead - ds[n])
			ahead = _avalanche_front(face, u2, ahead, part_h)
			done = _deposit(face, u2, ahead, part, dens[n])
			if not done:
				done = _deposit(face, u2, ahead + cell * 2.0, part, dens[n])
			if not done and absf(us[n]) > hw * 0.55:
				var end := (hw + cell) * (1.0 if us[n] >= 0.0 else -1.0)
				done = _deposit(face, end, cell, part, dens[n])
			if not done:
				break
			placed += 1
		if not done:
			_swept_step += part * placed
			take -= part * placed
		if done:
			_swept_step += take
		else:
			# Некуда: снег остаётся у отвала, уплотняется и даёт нагрузку
			blocked_events += 1
			_blocked_mass += take
			var vol := m[k] / rho[k] + take / minf(RHO_MAX, dens[n] * 1.01)
			m[k] += take
			rho[k] = m[k] / vol
			h[k] = vol / area
	if idx.size() > 0:
		changed = true


func _mirrored(b: Blade, thick: float) -> Blade:
	return Blade.new(b.x + sin(b.yaw) * thick, b.z + cos(b.yaw) * thick, b.yaw + PI, b.y, b.width, b.height)


func _avalanche_front(b: Blade, u: float, d: float, extra: float) -> float:
	## Порция не громоздится у кромки: она скатывается по клину вперёд до первого
	## места, где склон ещё не насыщен (угол меньше угла срыва) и гребень не выше отвала.
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var x := b.x + cos(b.yaw) * u + fx * d
	var z := b.z - sin(b.yaw) * u + fz * d
	var limit := tan(deg_to_rad(angle_start_deg)) * cell
	var crest := b.y + b.height * 0.78
	var here := sample_height(x, z)
	for n in 20:
		var nx_ := x + fx * cell
		var nz_ := z + fz * cell
		var k := index_at(nx_, nz_)
		if k < 0 or solid[k] != 0:
			break
		var next := sample_height(nx_, nz_)
		if here + extra * 0.6 - next <= limit and here + extra * 0.6 <= crest:
			break
		x = nx_
		z = nz_
		here = next
		d += cell
	return d


func _deposit(b: Blade, u: float, d: float, mass: float, density: float) -> bool:
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var rx := cos(b.yaw)
	var rz := -sin(b.yaw)
	var hw := b.width * 0.5
	var px := b.x + rx * u + fx * d
	var pz := b.z + rz * u + fz * d
	var gx := (px - origin_x) / cell - 0.5
	var gz := (pz - origin_z) / cell - 0.5
	var i0 := int(floor(gx))
	var j0 := int(floor(gz))
	var tx := gx - i0
	var tz := gz - j0
	var ks := [-1, -1, -1, -1]
	var ws := [0.0, 0.0, 0.0, 0.0]
	var total := 0.0
	var cap := b.y + b.height + 0.35
	for c in 4:
		var i := i0 + (c & 1)
		var j := j0 + (c >> 1)
		if i < 0 or j < 0 or i >= nx or j >= nz:
			continue
		var k := j * nx + i
		if solid[k] != 0 or h[k] > cap:
			continue
		var qx := origin_x + (i + 0.5) * cell - b.x
		var qz := origin_z + (j + 0.5) * cell - b.z
		if absf(qx * rx + qz * rz) <= hw and qx * fx + qz * fz <= 0.0:
			continue  # за рабочей поверхностью отвала
		var w: float = (tx if (c & 1) == 1 else 1.0 - tx) * (tz if (c >> 1) == 1 else 1.0 - tz)
		ks[c] = k
		ws[c] = w
		total += w
	if total < 0.05:
		return false
	for c in 4:
		var k: int = ks[c]
		if k < 0 or ws[c] <= 0.0:
			continue
		var part: float = mass * ws[c] / total
		var vol := m[k] / rho[k] + part / density
		m[k] += part
		if vol > 0.0:
			rho[k] = m[k] / vol
		h[k] = vol / area
		flowing[k] = 1
		_activate(k)
	return true


func _activate(k: int) -> void:
	var i := k % nx
	var j := k / nx
	for jj in range(maxi(0, j - 1), mini(nz, j + 2)):
		var row := jj * nx
		for ii in range(maxi(0, i - 1), mini(nx, i + 2)):
			var q := row + ii
			if queued[q] == 0:
				queued[q] = 1
				queue.append(q)


func _touch(k: int) -> void:
	if _touched[k] == 0:
		_touched[k] = 1
		_touched_list.append(k)


func _relax() -> void:
	## Одна итерация осыпания (по Якоби: сначала все потоки, потом применение).
	if queue.is_empty():
		return
	var work := queue
	queue = PackedInt32Array()
	var count := work.size()
	if count > relax_budget:
		queue = work.slice(relax_budget)
		count = relax_budget
	for n in count:
		queued[work[n]] = 0
	processed_cells += count
	var t_start := tan(deg_to_rad(angle_start_deg)) * cell
	var t_stop := tan(deg_to_rad(angle_stop_deg)) * cell
	var offs := PackedInt32Array([-1, 1, -nx, nx, -nx - 1, -nx + 1, nx - 1, nx + 1])
	var dist := PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.41421, 1.41421, 1.41421, 1.41421])
	var ex := PackedFloat32Array()
	ex.resize(8)
	var blade_on := _blade_active
	for n in count:
		var k := work[n]
		var hk := h[k]
		if hk <= 0.004:
			flowing[k] = 0
			continue
		var i := k % nx
		if i == 0 or i == nx - 1 or k < nx or k >= nx * (nz - 1):
			_relax_edge(k, t_stop)
			continue
		var is_flowing := flowing[k] == 1
		if not is_flowing:
			# Порог покоя: пока ни один склон не превысил угол срыва, ячейка неподвижна
			if hk - minf(h[k - 1], minf(h[k + 1], minf(h[k - nx], h[k + nx]))) <= t_start + cohesion \
					and hk - minf(h[k - nx - 1], minf(h[k - nx + 1], minf(h[k + nx - 1], h[k + nx + 1]))) <= t_start * 1.41421 + cohesion:
				continue
		var sum := 0.0
		var top := 0.0
		var s0 := _side[k] if blade_on else 0
		for c in 8:
			var q := k + offs[c]
			var e := hk - h[q] - t_stop * dist[c]
			if e > 0.004 and solid[q] == 0 and not (blade_on and _side[q] == 3):
				if s0 != 0 and _side[q] != 0 and _side[q] != s0:
					var hi := maxf(hk, h[q])
					if hi > _blade_y and hi < _blade_top:
						e = 0.0  # отвал не пропускает снег сквозь себя
			else:
				e = 0.0
			ex[c] = e
			sum += e
			if e > top:
				top = e
		if sum <= 0.0:
			flowing[k] = 0
			continue
		flowing[k] = 1
		var out_h := minf(top * 0.5, sum * 0.25)
		var out_mass := minf(out_h * area * rho[k], m[k])
		var r := rho[k]
		_touch(k)
		_dm[k] -= out_mass
		_dv[k] -= out_mass / r
		for c in 8:
			if ex[c] <= 0.0:
				continue
			var q := k + offs[c]
			var part := out_mass * ex[c] / sum
			_touch(q)
			_dm[q] += part
			_dv[q] += part / r
	_apply_deltas()


func _relax_edge(k: int, t_stop: float) -> void:
	# Граничные ячейки: только соседи внутри сетки (границы закрыты)
	var i := k % nx
	var j := k / nx
	var best := -1
	var diff := t_stop + cohesion
	for o in [[-1, 0], [1, 0], [0, -1], [0, 1]]:
		var ii: int = i + o[0]
		var jj: int = j + o[1]
		if ii < 0 or jj < 0 or ii >= nx or jj >= nz:
			continue
		var q := jj * nx + ii
		if solid[q] == 0 and h[k] - h[q] > diff:
			diff = h[k] - h[q]
			best = q
	if best >= 0:
		var mass := minf((diff - t_stop) * 0.4 * area * rho[k], m[k])
		_touch(k)
		_touch(best)
		_dm[k] -= mass
		_dv[k] -= mass / rho[k]
		_dm[best] += mass
		_dv[best] += mass / rho[k]


func _apply_deltas() -> void:
	if _touched_list.is_empty():
		return
	var changed_cells := _touched_list
	_touched_list = PackedInt32Array()
	for k in changed_cells:
		_touched[k] = 0
		var vol := m[k] / rho[k] + _dv[k]
		var mass := m[k] + _dm[k]
		if _dm[k] > 0.0:
			flowing[k] = 1
		_dm[k] = 0.0
		_dv[k] = 0.0
		if mass < 0.0:
			if mass < -1e-9:
				clamp_count += 1
			mass = 0.0
		m[k] = mass
		if vol > 1e-9 and mass > 0.0:
			rho[k] = clampf(mass / vol, 100.0, RHO_MAX)
		h[k] = mass / (rho[k] * area)
	for k in changed_cells:
		_activate(k)
	changed = true


func _compute_force(dt: float, b: Blade, forward: float, tangent: float) -> void:
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var rx := cos(b.yaw)
	var rz := -sin(b.yaw)
	var hw := b.width * 0.5 + cell
	var rect := _cell_range(b.x, b.z, rx, rz, fx, fz, hw, 0.0, 1.3)
	var berm := 0.0
	var floor_y := b.y + 0.08
	for j in range(rect.position.y, rect.end.y):
		var pz := origin_z + (j + 0.5) * cell - b.z
		for i in range(rect.position.x, rect.end.x):
			var k := j * nx + i
			if h[k] <= floor_y:
				continue
			var px := origin_x + (i + 0.5) * cell - b.x
			if absf(px * rx + pz * rz) > hw:
				continue
			var d := px * fx + pz * fz
			if d > 0.0 and d < 1.3:
				berm += (h[k] - floor_y) * area * rho[k]
	# Клин считается касающимся отвала только если снег есть прямо у кромки
	var touching := false
	for t: float in [-0.45, -0.3, -0.15, 0.0, 0.15, 0.3, 0.45]:
		var u: float = t * b.width
		if sample_height(b.x + rx * u + fx * cell, b.z + rz * u + fz * cell) > b.y + 0.015:
			touching = true
			break
	berm_mass = berm if touching else 0.0
	if not touching or forward <= 0.00001:
		return
	var v := forward / maxf(dt, 1e-4)
	var per_metre := _swept_step / maxf(forward, 0.005)
	var fn := berm * G * 0.85 + per_metre * G * 2.2 + _swept_step / maxf(dt, 1e-4) * v \
		+ _blocked_mass * G * 60.0
	var ft := 0.0
	if absf(tangent) > 0.0:
		ft = fn * blade_friction * clampf(tangent / maxf(forward, 0.001), -1.0, 1.0)
	_force = Vector2(-fx * fn - rx * ft, -fz * fn - rz * ft)


# ---------------------------------------------------------------- Скоростной выброс

## Снимает с клина перед отвалом долю снега на участке ширины [u0, u1] (метры от
## середины кромки) и глубине до depth вперёд. Возвращает массу - её надо запустить launch().
func scoop(b: Blade, u0: float, u1: float, depth: float, fraction: float) -> float:
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var rx := cos(b.yaw)
	var rz := -sin(b.yaw)
	var reach := maxf(absf(u0), absf(u1))
	var rect := _cell_range(b.x, b.z, rx, rz, fx, fz, reach, -0.1, depth)
	var total := 0.0
	for j in range(rect.position.y, rect.end.y):
		var pz := origin_z + (j + 0.5) * cell - b.z
		for i in range(rect.position.x, rect.end.x):
			var k := j * nx + i
			if h[k] <= b.y + 0.022 or solid[k] != 0:
				continue
			var px := origin_x + (i + 0.5) * cell - b.x
			var u := px * rx + pz * rz
			if u < u0 or u > u1:
				continue
			var d := px * fx + pz * fz
			if d < -0.1 or d > depth:
				continue
			var take := m[k] * clampf((h[k] - b.y - 0.022) / h[k], 0.0, 1.0) * fraction
			m[k] -= take
			h[k] = m[k] / (rho[k] * area)
			total += take
			_activate(k)
	if total > 0.0:
		changed = true
	return total


func launch(mass: float, x: float, z: float, time: float) -> void:
	flights.append([x, z, mass, time])
	airborne_mass += mass


func step_flights(dt: float) -> void:
	var n := 0
	while n < flights.size():
		var f: Array = flights[n]
		f[3] -= dt
		if f[3] <= 0.0:
			airborne_mass = maxf(0.0, airborne_mass - float(f[2]))
			_land(f[0], f[1], f[2])
			flights.remove_at(n)
		else:
			n += 1
	if flights.is_empty():
		airborne_mass = 0.0


## Всё, что летит, ложится немедленно (перед сохранением и отчётом).
func land_all() -> void:
	for f: Array in flights:
		_land(f[0], f[1], f[2])
	flights.clear()
	airborne_mass = 0.0


## Упавший ком: пятно радиусом ~0,8 м. Нет свободных ячеек - ложится ближе к центру сетки.
func _land(x: float, z: float, mass: float) -> void:
	var ks := PackedInt32Array()
	var ws := PackedFloat32Array()
	var total := 0.0
	var ci := clampi(int((x - origin_x) / cell), 7, nx - 8)
	var cj := clampi(int((z - origin_z) / cell), 7, nz - 8)
	for dj in range(-6, 7, 2):
		for di in range(-6, 7, 2):
			var w := 1.0 - float(di * di + dj * dj) / 52.0
			if w <= 0.0:
				continue
			for o: int in [0, 1, nx, nx + 1]:
				var k := (cj + dj) * nx + ci + di + o
				if solid[k] != 0:
					continue
				ks.append(k)
				ws.append(w)
				total += w
	if total <= 0.0:
		for k in nx * nz:
			if solid[k] == 0:
				ks.append(k)
				ws.append(1.0)
				total = 1.0
				break
	for n in ks.size():
		var k := ks[n]
		var part := mass * ws[n] / total
		var vol := m[k] / rho[k] + part / 240.0
		m[k] += part
		rho[k] = m[k] / vol
		h[k] = vol / area
		flowing[k] = 1
		_activate(k)
	changed = true


# ---------------------------------------------------------------- Ротор

func intake(b: Blade, budget_kg: float, target: Vector2, from: Vector2) -> float:
	## Шнек забирает снег перед кромкой и выбрасывает его в target. Масса сохраняется.
	## Луч выброса не проходит сквозь стены и машины: снег ложится перед ними.
	var fx := -sin(b.yaw)
	var fz := -cos(b.yaw)
	var rx := cos(b.yaw)
	var rz := -sin(b.yaw)
	var hw := b.width * 0.5
	var rect := _cell_range(b.x, b.z, rx, rz, fx, fz, hw, -0.2, 0.4)
	var cells := PackedInt32Array()
	var available := 0.0
	for j in range(rect.position.y, rect.end.y):
		var pz := origin_z + (j + 0.5) * cell - b.z
		for i in range(rect.position.x, rect.end.x):
			var k := j * nx + i
			if h[k] <= b.y + 0.004 or solid[k] != 0:
				continue
			var px := origin_x + (i + 0.5) * cell - b.x
			var d := px * fx + pz * fz
			if absf(px * rx + pz * rz) > hw or d < -0.2 or d > 0.4:
				continue
			cells.append(k)
			available += m[k] * clampf((h[k] - b.y) / h[k], 0.0, 1.0)
	if available < 0.05 or budget_kg <= 0.0:
		return 0.0
	var land := _throw_landing(from, target)
	if land == Vector2.INF:
		return 0.0
	var share := minf(1.0, budget_kg / available)
	var taken := 0.0
	for k in cells:
		var take := m[k] * clampf((h[k] - b.y) / h[k], 0.0, 1.0) * share
		m[k] -= take
		h[k] = m[k] / (rho[k] * area)
		taken += take
		_activate(k)
	# Факел: пятно радиусом 0.8 м
	var spots := PackedInt32Array()
	var weights := PackedFloat64Array()
	var total := 0.0
	var ci := int(floor((land.x - origin_x) / cell))
	var cj := int(floor((land.y - origin_z) / cell))
	for j in range(cj - 6, cj + 7):
		for i in range(ci - 6, ci + 7):
			if i < 0 or j < 0 or i >= nx or j >= nz or solid[j * nx + i] != 0:
				continue
			var w := 1.0 - Vector2(i - ci, j - cj).length() / 6.5
			if w <= 0.0:
				continue
			spots.append(j * nx + i)
			weights.append(w * w)
			total += w * w
	for n in spots.size():
		var k := spots[n]
		var part := taken * weights[n] / total
		var vol := m[k] / rho[k] + part / 260.0
		m[k] += part
		rho[k] = m[k] / vol
		h[k] = vol / area
		flowing[k] = 1
		_activate(k)
	changed = true
	return taken


func _throw_landing(from: Vector2, target: Vector2) -> Vector2:
	var length := from.distance_to(target)
	var steps := int(ceil(length / (cell * 2.0)))
	var last := Vector2.INF
	for n in range(1, steps + 1):
		var p := from.lerp(target, float(n) / steps)
		var k := index_at(p.x, p.y)
		if k < 0 or solid[k] != 0:
			# Факел имеет радиус 0,8 м: отступаем, чтобы он не перехлестнул преграду
			if last != Vector2.INF:
				var reach := from.distance_to(last) - 0.95
				last = from + from.direction_to(last) * reach if reach > 0.3 else Vector2.INF
			break
		last = p
	return last


# ---------------------------------------------------------------- Колёса

func compact_patch(x: float, z: float, yaw: float, half_w: float, half_l: float, travel: float) -> void:
	## Уплотнение пятном контакта шины. Масса не меняется - уменьшается высота.
	if travel <= 0.0001:
		return
	var fx := -sin(yaw)
	var fz := -cos(yaw)
	var rx := cos(yaw)
	var rz := -sin(yaw)
	var rect := _cell_range(x, z, rx, rz, fx, fz, half_w, -half_l, half_l)
	var gain := minf(1.0, travel / 0.3)
	for j in range(rect.position.y, rect.end.y):
		var pz := origin_z + (j + 0.5) * cell - z
		for i in range(rect.position.x, rect.end.x):
			var k := j * nx + i
			if h[k] <= 0.03 or rho[k] >= RHO_TRACK:
				continue
			var px := origin_x + (i + 0.5) * cell - x
			if absf(px * rx + pz * rz) > half_w or absf(px * fx + pz * fz) > half_l:
				continue
			rho[k] = rho[k] + (RHO_TRACK - rho[k]) * gain
			h[k] = m[k] / (rho[k] * area)
			flowing[k] = 0
			changed = true


# ---------------------------------------------------------------- Сохранение

func get_state() -> Dictionary:
	land_all()
	return {"nx": nx, "nz": nz, "cell": cell, "m": m.duplicate(), "rho": rho.duplicate(),
		"flowing": flowing.duplicate(), "queue": queue.duplicate(),
		"initial": initial_mass, "swept": swept_total}


func set_state(state: Dictionary) -> bool:
	if state.get("nx", -1) != nx or state.get("nz", -1) != nz:
		return false
	var sm: PackedFloat64Array = state["m"]
	var sr: PackedFloat32Array = state["rho"]
	if sm.size() != nx * nz or sr.size() != nx * nz:
		return false
	_clear_work()
	flights.clear()
	airborne_mass = 0.0
	m = sm.duplicate()
	rho = sr.duplicate()
	for i in nx * nz:
		h[i] = m[i] / (rho[i] * area) if rho[i] > 0.0 else 0.0
	flowing = (state["flowing"] as PackedByteArray).duplicate()
	queue = (state["queue"] as PackedInt32Array).duplicate()
	for k in queue:
		queued[k] = 1
	initial_mass = state["initial"]
	swept_total = state.get("swept", 0.0)
	changed = true
	return true
