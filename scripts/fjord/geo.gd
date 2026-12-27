extends RefCounted
## География «Нордвика»: берег, дороги, площадки и поле высот. Без узлов сцены.
## Координаты: X - восток, Z - юг (фьорд на юге), море на y = 0.

const X0 := -704.0
const Z0 := -640.0
const NX := 1408
const NZ := 1024
const REACH := 24.0          # на таком расстоянии от кромки дороги кончается «инженерный» рельеф
const MARGIN := 3.8          # за кромкой снег ещё моделируется
const RUNOFF := 4.4          # и техника может съехать
const QUAY := Rect2(-42.0, 97.0, 92.0, 37.0)

const COAST := [Vector2(-900, 190), Vector2(-700, 140), Vector2(-560, 118), Vector2(-450, 128), Vector2(-370, 152),
	Vector2(-290, 150), Vector2(-220, 124), Vector2(-150, 120), Vector2(-100, 128), Vector2(-45, 133), Vector2(55, 133),
	Vector2(80, 124), Vector2(130, 128), Vector2(170, 140), Vector2(215, 190), Vector2(265, 215), Vector2(330, 185),
	Vector2(400, 140), Vector2(520, 150), Vector2(700, 120), Vector2(900, 170)]

# [x, z, высота полотна]
const ROADS := [
	{"name": "Strandveien", "half": 3.5, "marks": true, "pts": [[-570, 74, 5.5], [-500, 92, 4.6], [-420, 116, 3.8], [-345, 125, 3.6],
		[-300, 120, 3.6], [-230, 100, 4.0], [-140, 90, 3.8], [-60, 93, 3.5], [20, 92, 3.5], [100, 95, 3.6], [180, 112, 3.6],
		[235, 148, 4.2], [300, 152, 4.5], [370, 120, 5.5], [430, 100, 6.0]]},
	{"name": "Fjellveien", "half": 3.5, "marks": true, "pts": [[-300, 120, 3.6], [-327, 82, 5.0], [-352, 36, 9.0], [-392, -18, 15.0],
		[-436, -82, 22.5], [-432, -140, 29.0], [-380, -172, 34.5], [-290, -160, 41.0], [-205, -154, 47.0], [-148, -170, 50.5],
		[-132, -205, 53.0], [-160, -232, 55.5], [-225, -240, 59.0], [-310, -246, 64.0], [-372, -262, 68.0], [-402, -298, 70.5],
		[-384, -336, 73.0], [-330, -348, 76.0], [-240, -338, 81.0], [-155, -354, 86.0], [-80, -398, 90.0], [-32, -450, 92.5],
		[-6, -505, 94.0], [0, -540, 94.0]]},
	{"name": "Kirkebakken", "half": 3.0, "marks": false, "pts": [[20, 92, 3.5], [17, 62, 4.8], [24, 28, 7.6], [44, 2, 10.6],
		[80, -12, 13.2], [126, -14, 14.4], [168, 2, 13.2], [190, 40, 10.0], [190, 78, 6.4], [180, 112, 3.6]]},
	{"name": "Øvre gate", "half": 2.8, "marks": false, "pts": [[44, 2, 10.6], [4, -11, 11.4], [-48, -9, 11.8], [-96, 8, 11.0],
		[-126, 44, 7.6], [-138, 90, 3.8]]},
]

# прямоугольные площадки [rect, высота]
const PADS := [
	[Rect2(-42.0, 97.0, 92.0, 37.0), 3.5],     # причал
	[Rect2(-87.0, 83.6, 13.0, 5.0), 3.55],     # остановка
	[Rect2(108.0, -31.0, 34.0, 14.0), 14.3],   # церковная стоянка
	[Rect2(-17.0, -566.0, 34.0, 30.0), 94.0],  # перевал
	[Rect2(-318.0, 126.0, 22.0, 11.0), 3.6],   # карман у развилки
]

var roads: Array = []   # {name, half, marks, p: PackedVector3Array, half_at, rail, len}
var height := PackedFloat32Array()     # высота полотна (сглаженная по всем дорогам)
var edge := PackedFloat32Array()       # расстояние до кромки дороги/площадки (<0 - на ней)
var allowed := PackedByteArray()       # можно ли ехать
var near_road := PackedInt32Array()    # ближайшая точка: дорога*100000 + индекс
var _near_d := PackedFloat32Array()
var lots := {}                         # участки под зданиями: ячейка 32 м -> [центр, радиус, высота]
var _noise := FastNoiseLite.new()
var _ridge := FastNoiseLite.new()

static var _shared: RefCounted


static func shared() -> RefCounted:
	if _shared == null:
		_shared = load("res://scripts/fjord/geo.gd").new()
		_shared.build()
	return _shared


func build() -> void:
	_noise.seed = 1147
	_noise.frequency = 0.008
	_noise.fractal_octaves = 4
	_ridge.seed = 88
	_ridge.frequency = 0.0042
	_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridge.fractal_octaves = 3
	for def: Dictionary in ROADS:
		roads.append(_spline(def))
	_fields()
	_rails()


func _spline(def: Dictionary) -> Dictionary:
	var c: Array = def["pts"]
	var pts: Array[Vector3] = []
	for p: Array in c:
		pts.append(Vector3(p[0], p[2], p[1]))
	var dense := PackedVector3Array()
	for i in pts.size() - 1:
		var p0 := pts[maxi(i - 1, 0)]
		var p1 := pts[i]
		var p2 := pts[i + 1]
		var p3 := pts[mini(i + 2, pts.size() - 1)]
		var n := maxi(2, int(p1.distance_to(p2) * 2.0))
		for k in n:
			var t := float(k) / n
			dense.append(p1.cubic_interpolate(p2, p0, p3, t))
	dense.append(pts[-1])
	# равномерный шаг 1 м
	var out := PackedVector3Array([dense[0]])
	var last := dense[0]
	for i in range(1, dense.size()):
		while Vector2(dense[i].x - last.x, dense[i].z - last.z).length() >= 1.0:
			var f := 1.0 / Vector2(dense[i].x - last.x, dense[i].z - last.z).length()
			last = last.lerp(dense[i], f)
			out.append(last)
	# виражи шире
	var half_at := PackedFloat32Array()
	half_at.resize(out.size())
	for i in out.size():
		var a := out[maxi(i - 8, 0)]
		var b := out[i]
		var d := out[mini(i + 8, out.size() - 1)]
		var u := Vector2(b.x - a.x, b.z - a.z)
		var v := Vector2(d.x - b.x, d.z - b.z)
		var k := absf(u.angle_to(v)) / 8.0 if u.length() > 1.0 and v.length() > 1.0 else 0.0
		half_at[i] = float(def["half"]) + clampf((k - 0.012) * 45.0, 0.0, 1.8)
	var rail := PackedInt32Array()
	rail.resize(out.size())
	return {"name": def["name"], "half": def["half"], "marks": def["marks"], "p": out, "half_at": half_at, "rail": rail}


func dir(r: int, i: int) -> Vector2:
	var p: PackedVector3Array = roads[r]["p"]
	var a := p[maxi(i - 1, 0)]
	var b := p[mini(i + 1, p.size() - 1)]
	return Vector2(b.x - a.x, b.z - a.z).normalized()


func right(r: int, i: int) -> Vector2:
	var d := dir(r, i)
	return Vector2(-d.y, d.x)


## Точка на дороге r: пробег s (м) и боковое смещение (плюс - вправо по ходу).
func at(r: int, s: float, lat := 0.0) -> Vector2:
	var p: PackedVector3Array = roads[r]["p"]
	var i := clampi(int(s), 0, p.size() - 2)
	var t := clampf(s - i, 0.0, 1.0)
	var c := p[i].lerp(p[i + 1], t)
	return Vector2(c.x, c.z) + right(r, i) * lat


func length(r: int) -> float:
	return float((roads[r]["p"] as PackedVector3Array).size() - 1)


## Пробег ближайшей к (x, z) точки дороги r.
func station(r: int, x: float, z: float) -> float:
	var p: PackedVector3Array = roads[r]["p"]
	var best := 0
	var bd := 1e18
	for i in p.size():
		var d := (p[i].x - x) * (p[i].x - x) + (p[i].z - z) * (p[i].z - z)
		if d < bd:
			bd = d
			best = i
	return float(best)


static func rect_distance(rect: Rect2, x: float, z: float) -> float:
	var dx := maxf(rect.position.x - x, x - rect.end.x)
	var dz := maxf(rect.position.y - z, z - rect.end.y)
	if dx > 0.0 and dz > 0.0:
		return sqrt(dx * dx + dz * dz)
	return maxf(dx, dz)


func _fields() -> void:
	var n := NX * NZ
	height.resize(n)
	edge.resize(n)
	edge.fill(1000.0)
	allowed.resize(n)
	near_road.resize(n)
	near_road.fill(-1)
	_near_d.resize(n)
	_near_d.fill(1e9)
	var wsum := PackedFloat32Array()
	var wh := PackedFloat32Array()
	wsum.resize(n)
	wh.resize(n)
	var reach := int(REACH) + 4
	for r in roads.size():
		var p: PackedVector3Array = roads[r]["p"]
		var half_at: PackedFloat32Array = roads[r]["half_at"]
		for i in p.size():
			# дальнее кольцо штампуется реже - этого хватает для рельефа
			var wide := i % 4 == 0 or i == p.size() - 1
			var rr := reach if wide else 9
			var c := p[i]
			var half := half_at[i]
			var ci := int(c.x - X0)
			var cj := int(c.z - Z0)
			for j in range(maxi(cj - rr, 0), mini(cj + rr + 1, NZ)):
				var dz := Z0 + j + 0.5 - c.z
				for ii in range(maxi(ci - rr, 0), mini(ci + rr + 1, NX)):
					var dx := X0 + ii + 0.5 - c.x
					var d := sqrt(dx * dx + dz * dz)
					if d > rr:
						continue
					var k := j * NX + ii
					if d - half < edge[k]:
						edge[k] = d - half
					if d < _near_d[k]:
						_near_d[k] = d
						near_road[k] = r * 100000 + i
					if d < half + 14.0:
						var w := 1.0 / ((d * d + 1.0) * (d * d + 1.0))
						wsum[k] += w
						wh[k] += w * c.y
	for k in n:
		if wsum[k] > 0.0:
			height[k] = wh[k] / wsum[k]
		elif near_road[k] >= 0:
			var code := near_road[k]
			height[k] = (roads[code / 100000]["p"] as PackedVector3Array)[code % 100000].y
	for pad: Array in PADS:
		var rect: Rect2 = pad[0]
		var y: float = pad[1]
		for j in range(maxi(int(rect.position.y - Z0) - reach, 0), mini(int(rect.end.y - Z0) + reach, NZ)):
			for i in range(maxi(int(rect.position.x - X0) - reach, 0), mini(int(rect.end.x - X0) + reach, NX)):
				var k := j * NX + i
				var d := rect_distance(rect, X0 + i + 0.5, Z0 + j + 0.5)
				if d > REACH:
					continue
				var blend := 1.0 - smoothstep(0.0, 7.0, d)
				if edge[k] > 900.0:
					height[k] = y
				else:
					height[k] = lerpf(height[k], y, blend)
				edge[k] = minf(edge[k], d)
	for k in n:
		allowed[k] = 1 if edge[k] < RUNOFF else 0
	_near_d.clear()


func _rails() -> void:
	## Ограждения: у моря и над обрывом.
	for r in [0, 1]:
		var p: PackedVector3Array = roads[r]["p"]
		var rail: PackedInt32Array = roads[r]["rail"]
		for i in range(4, p.size() - 4):
			var c := p[i]
			var rv := right(r, i)
			for side: int in [-1, 1]:
				var q := Vector2(c.x, c.z) + rv * side * 13.0
				var drop := c.y - natural(q.x, q.y)
				var other := edge_at(Vector2(c.x, c.z).x + rv.x * side * 7.0, c.z + rv.y * side * 7.0)
				var limit := 2.2 if r == 0 else 3.5
				if drop > limit and other > 2.0 and not QUAY.grow(9.0).has_point(q):
					rail[i] = side
		roads[r]["rail"] = rail
		# запретить езду за ограждением
		for i in p.size():
			if rail[i] == 0:
				continue
			var half: float = roads[r]["half_at"][i]
			var rv := right(r, i)
			for off: float in [1.7, 2.4, 3.1, 3.8, 4.5]:
				var q := Vector2(p[i].x, p[i].z) + rv * rail[i] * (half + off)
				var k := _index(q.x, q.y)
				allowed[k] = 0


func _index(x: float, z: float) -> int:
	return clampi(int(z - Z0), 0, NZ - 1) * NX + clampi(int(x - X0), 0, NX - 1)


func _bilinear(field: PackedFloat32Array, x: float, z: float) -> float:
	var fx := clampf(x - X0 - 0.5, 0.0, NX - 1.001)
	var fz := clampf(z - Z0 - 0.5, 0.0, NZ - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var k := j * NX + i
	return lerpf(lerpf(field[k], field[k + 1], tx), lerpf(field[k + NX], field[k + NX + 1], tx), fz - j)


func edge_at(x: float, z: float) -> float:
	return _bilinear(edge, x, z)


## Высота твёрдого основания под снегом (полотно, причал, откосы).
func road_height(x: float, z: float) -> float:
	return _bilinear(height, x, z)


func drive_outside(x: float, z: float) -> bool:
	return allowed[_index(x, z)] == 0 or z > QUAY.end.y - 0.6 and x > QUAY.position.x - 4.0 and x < QUAY.end.x + 4.0


func coast_z(x: float) -> float:
	for i in COAST.size() - 1:
		var a: Vector2 = COAST[i]
		var b: Vector2 = COAST[i + 1]
		if x <= b.x:
			return lerpf(a.x * 0.0 + a.y, b.y, clampf((x - a.x) / (b.x - a.x), 0.0, 1.0))
	return 170.0


## Природный рельеф без дорог.
func natural(x: float, z: float) -> float:
	var warp := _noise.get_noise_2d(x * 2.4, z * 2.4) * 9.0
	var quay_flat := 1.0 - smoothstep(0.0, 30.0, maxf(0.0, maxf(QUAY.position.x - x, x - QUAY.end.x)))
	var c := coast_z(x) - z + warp * (1.0 - quay_flat)
	if c < 0.0:
		return maxf(-14.0, -0.6 + c * 0.28)
	var y := -0.3 + 2.4 * smoothstep(0.0, 9.0, c) + c * 0.045
	y += maxf(0.0, c - 110.0) * 0.12
	var ridge := (_ridge.get_noise_2d(x, z) * 0.5 + 0.5)
	y += _noise.get_noise_2d(x, z) * 11.0 * smoothstep(25.0, 140.0, c)
	y += ridge * 170.0 * smoothstep(640.0, 1080.0, c) + ridge * 34.0 * smoothstep(380.0, 640.0, c) * smoothstep(70.0, 190.0, absf(x + 120.0) - 180.0)
	# восточный скальный мыс и западный хребет
	y += 70.0 * ridge * smoothstep(230.0, 420.0, x) * smoothstep(40.0, 200.0, c)
	y += 90.0 * ridge * smoothstep(490.0, 660.0, -x) * smoothstep(40.0, 200.0, c)
	# скалистые гребни у берега
	y += maxf(0.0, _noise.get_noise_2d(x * 6.0, z * 6.0)) * 2.6 * (1.0 - smoothstep(6.0, 30.0, c)) * (1.0 - quay_flat)
	return y


## Видимый рельеф: природа, срезанная и подсыпанная под дороги.
func ground(x: float, z: float) -> float:
	var e := edge_at(x, z)
	var nat := natural(x, z)
	if x > QUAY.position.x - 0.5 and x < QUAY.end.x + 0.5 and z > QUAY.end.y - 0.3:
		return minf(nat, -1.5)
	if e >= REACH - 2.0:
		return _on_lot(x, z, nat, e)
	var y := road_height(x, z)
	if e < MARGIN - 0.3:
		return y - 0.12
	var t := e - MARGIN
	var bank := y + 0.19
	var rough := 0.0
	if nat > bank + 1.0:
		rough = _noise.get_noise_2d(x * 17.0, z * 17.0) * 1.6 * smoothstep(0.0, 3.0, t)
	var shaped := clampf(nat, bank - maxf(0.0, t - 0.3) * 0.65, bank + maxf(0.0, t - 0.8) * 1.05 + rough)
	return _on_lot(x, z, lerpf(shaped, nat, smoothstep(14.0, REACH - 2.0, e)), e)


func add_lot(center: Vector2, radius: float, y: float) -> void:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var key := Vector2i(floori(center.x / 32.0) + dx, floori(center.y / 32.0) + dy)
			if not lots.has(key):
				lots[key] = []
			lots[key].append([center, radius, y])


func _on_lot(x: float, z: float, y: float, e: float) -> float:
	var list: Variant = lots.get(Vector2i(floori(x / 32.0), floori(z / 32.0)))
	if list == null or e < MARGIN + 0.4:
		return y
	for lot: Array in list:
		var d := Vector2(x, z).distance_to(lot[0])
		var r: float = lot[1]
		if d < r + 6.0:
			var w := (1.0 - smoothstep(r, r + 6.0, d)) * smoothstep(MARGIN + 0.4, MARGIN + 2.4, e)
			y = lerpf(y, lot[2], w)
	return y


## Высота, по которой катится техника.
func drive_height(x: float, z: float) -> float:
	if edge_at(x, z) < MARGIN + 0.5:
		return road_height(x, z)
	return ground(x, z)
