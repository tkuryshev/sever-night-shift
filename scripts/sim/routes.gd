extends RefCounted
## Проезжесть: крупная сетка 0,5 м поверх снега и поиск пути от въезда.
## Клетка закрыта, если в ней есть препятствие или снег выше LIMIT.
## Путь считается для коридора шириной 2,5 м (легковая машина с запасом).

const LIMIT := 0.13
const BLOCK := 4          # ячеек модели на клетку
const RADIUS := 2         # запас вокруг центра коридора, клеток

var sim: RefCounted
var cx := 0
var cz := 0
var static_block := PackedByteArray()
var snow_block := PackedByteArray()
var reached := PackedByteArray()
var _cursor := 0


func setup(model: RefCounted, rects: Array) -> void:
	sim = model
	cx = sim.nx / BLOCK
	cz = sim.nz / BLOCK
	static_block.resize(cx * cz)
	snow_block.resize(cx * cz)
	reached.resize(cx * cz)
	for j in cz:
		for i in cx:
			var p := center_of(i, j)
			var hit := 0
			for r: Rect2 in rects:
				if r.has_point(p):
					hit = 1
			static_block[j * cx + i] = hit


func center_of(i: int, j: int) -> Vector2:
	var s: float = sim.cell * BLOCK
	return Vector2(sim.origin_x + (i + 0.5) * s, sim.origin_z + (j + 0.5) * s)


func scan(count: int) -> bool:
	## Обновляет count клеток; true после полного круга.
	var wrapped := false
	for n in count:
		var i := _cursor % cx
		var j := _cursor / cx
		var high := 0
		var tall := 0
		for b in BLOCK:
			var row: int = (j * BLOCK + b) * sim.nx + i * BLOCK
			for a in BLOCK:
				if sim.h[row + a] > LIMIT:
					tall += 1
		# Отдельный комок не перекрывает клетку
		high = 1 if tall >= 4 else 0
		snow_block[_cursor] = high
		_cursor += 1
		if _cursor >= cx * cz:
			_cursor = 0
			wrapped = true
	return wrapped


func solve(start: Vector2) -> void:
	begin(start)
	while not step(100000):
		pass


var _wide := PackedByteArray()
var _queue := PackedInt32Array()
var _seen := PackedByteArray()
var _head := 0
var _row := 0
var _start := Vector2.ZERO
var busy := false


func begin(start: Vector2) -> void:
	_start = start
	_wide.resize(cx * cz)
	_wide.fill(0)
	_row = 0
	busy = true


func step(budget: int) -> bool:
	## Порция расчёта; true, когда reached обновлён. Так поиск не даёт пика в одном кадре.
	if _row < cz:
		var last := mini(cz, _row + maxi(1, budget / cx))
		for j in range(_row, last):
			for i in cx:
				var k := j * cx + i
				if static_block[k] == 0 and snow_block[k] == 0:
					continue
				for jj in range(maxi(0, j - RADIUS), mini(cz, j + RADIUS + 1)):
					for ii in range(maxi(0, i - RADIUS), mini(cx, i + RADIUS + 1)):
						_wide[jj * cx + ii] = 1
		_row = last
		if _row >= cz:
			_seen.resize(cx * cz)
			_seen.fill(0)
			var s: float = sim.cell * BLOCK
			var si := clampi(int((_start.x - sim.origin_x) / s), 0, cx - 1)
			var sj := clampi(int((_start.y - sim.origin_z) / s), 0, cz - 1)
			# Въезд сам по себе всегда считается точкой отсчёта
			_queue = PackedInt32Array([sj * cx + si])
			_seen[_queue[0]] = 1
			_head = 0
		return false
	var limit := _head + budget
	while _head < _queue.size() and _head < limit:
		var k := _queue[_head]
		_head += 1
		var i := k % cx
		var j := k / cx
		if i > 0 and _seen[k - 1] == 0 and _wide[k - 1] == 0:
			_seen[k - 1] = 1
			_queue.append(k - 1)
		if i < cx - 1 and _seen[k + 1] == 0 and _wide[k + 1] == 0:
			_seen[k + 1] = 1
			_queue.append(k + 1)
		if j > 0 and _seen[k - cx] == 0 and _wide[k - cx] == 0:
			_seen[k - cx] = 1
			_queue.append(k - cx)
		if j < cz - 1 and _seen[k + cx] == 0 and _wide[k + cx] == 0:
			_seen[k + cx] = 1
			_queue.append(k + cx)
	if _head < _queue.size():
		return false
	reached = _seen.duplicate()
	busy = false
	return true


func is_open(target: Vector2) -> bool:
	for j in cz:
		for i in cx:
			if reached[j * cx + i] == 1 and center_of(i, j).distance_to(target) < 1.0:
				return true
	return false
