extends "res://scripts/core/mesh_kit.gd"
## Дополнения к конструктору геометрии для грузовика: гладкие поверхности,
## скруглённые корпуса и комья налипшего снега.

var _rng := RandomNumberGenerator.new()


## Гладкая поверхность p = fn(u, v), u,v ∈ [0,1]. Нормали - по конечным разностям.
## outward задаёт примерное направление лицевой стороны.
func surface(mat: Material, fn: Callable, nu: int, nv: int, outward: Vector3) -> void:
	var pts: Array = []
	var nrm: Array = []
	for j in nv + 1:
		for i in nu + 1:
			var u := float(i) / nu
			var v := float(j) / nv
			var p: Vector3 = fn.call(u, v)
			pts.append(p)
			var du: Vector3 = fn.call(minf(u + 0.004, 1.0), v) - fn.call(maxf(u - 0.004, 0.0), v)
			var dv: Vector3 = fn.call(u, minf(v + 0.004, 1.0)) - fn.call(u, maxf(v - 0.004, 0.0))
			var n := du.cross(dv).normalized()
			if n.dot(outward) < 0.0:
				n = -n
			nrm.append(n)
	for j in nv:
		for i in nu:
			var a := j * (nu + 1) + i
			var b := a + 1
			var c := a + nu + 1
			var d := c + 1
			tri(mat, pts[a], pts[b], pts[d], nrm[a], nrm[b], nrm[d])
			tri(mat, pts[a], pts[d], pts[c], nrm[a], nrm[d], nrm[c])


## Замкнутая труба по ломаной (уплотнители, поручни с плавными углами).
func loop(mat: Material, path: Array, radius: float, sides := 5) -> void:
	var closed := path.duplicate()
	closed.append(path[0])
	tube(mat, closed, radius, sides)


## Профиль ZY, выдавленный вдоль X, со скруглёнными боковыми кромками.
func slab(mat: Material, center_x: float, profile: PackedVector2Array, width: float, round_r: float) -> void:
	var half := width * 0.5
	var mid := Vector2.ZERO
	for p in profile:
		mid += p
	mid /= profile.size()
	var steps := [[half - round_r, 0.0], [half - round_r * 0.3, round_r * 0.3], [half, round_r]]
	var rings: Array = []
	for side: float in [-1.0, 1.0]:
		var list: Array = []
		for s: Array in steps:
			var ring: Array = []
			for p in profile:
				var q := p + (mid - p).normalized() * float(s[1])
				ring.append(Vector3(center_x + side * float(s[0]), q.y, q.x))
			list.append(ring)
		rings.append(list)
	var n := profile.size()
	for side in 2:
		var x := -1.0 if side == 0 else 1.0
		for r in 2:
			var a: Array = rings[side][r]
			var b: Array = rings[side][r + 1]
			for i in n:
				var k := (i + 1) % n
				var out: Vector3 = (a[i] + a[k]) * 0.5 - Vector3(center_x, mid.y, mid.x)
				out.x = x * 0.6 * out.length()
				flat(mat, [a[i], a[k], b[k], b[i]], out)
		var cap: Array = rings[side][2]
		var poly := PackedVector2Array()
		for v: Vector3 in cap:
			poly.append(Vector2(v.z, v.y))
		var idx := Geometry2D.triangulate_polygon(poly)
		var normal := Vector3(x, 0, 0)
		for i in range(0, idx.size(), 3):
			tri(mat, cap[idx[i]], cap[idx[i + 1]], cap[idx[i + 2]], normal, normal, normal)
	var area := 0.0
	for i in n:
		area += profile[i].cross(profile[(i + 1) % n])
	for i in n:
		var k := (i + 1) % n
		var edge := profile[k] - profile[i]
		var n2 := Vector2(edge.y, -edge.x) * (1.0 if area > 0.0 else -1.0)
		flat(mat, [rings[0][0][i], rings[1][0][i], rings[1][0][k], rings[0][0][k]], Vector3(0, n2.y, n2.x))


## Неровный комок снега: эллипсоид с шумом по радиусу.
func clump(mat: Material, center: Vector3, radii: Vector3, seed_value: int, rough := 0.3) -> void:
	_rng.seed = seed_value
	var lat := 5
	var lon := 9
	var pts: Array = []
	for j in lat + 1:
		var a := PI * j / lat - PI * 0.5
		var row: Array = []
		for i in lon:
			var b := TAU * i / lon
			var k := 1.0 + _rng.randf_range(-rough, rough)
			if j == 0 or j == lat:
				k = 1.0
			row.append(center + Vector3(cos(a) * cos(b) * radii.x, sin(a) * radii.y, cos(a) * sin(b) * radii.z) * k)
		pts.append(row)
	for j in lat:
		for i in lon:
			var a: Vector3 = pts[j][i]
			var b: Vector3 = pts[j][(i + 1) % lon]
			var c: Vector3 = pts[j + 1][(i + 1) % lon]
			var d: Vector3 = pts[j + 1][i]
			var na := ((a - center) / radii).normalized()
			var nb := ((b - center) / radii).normalized()
			var nc := ((c - center) / radii).normalized()
			var nd := ((d - center) / radii).normalized()
			if j > 0:
				tri(mat, a, b, c, na, nb, nc)
			if j < lat - 1:
				tri(mat, a, c, d, na, nc, nd)


## Наносы снега вдоль отрезка: цепочка сплюснутых комьев разного размера.
func drift(mat: Material, a: Vector3, b: Vector3, thick: float, depth: float, seed_value: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := maxi(1, int(a.distance_to(b) / (depth * 0.75)))
	var dir := (b - a).normalized()
	for i in n:
		var p := a.lerp(b, (i + 0.5) / n)
		var len := a.distance_to(b) / n * rng.randf_range(0.75, 1.0)
		var r := Vector3.ONE * depth * 0.5 * rng.randf_range(0.7, 1.15)
		r.y = thick * rng.randf_range(0.6, 1.2)
		if absf(dir.x) > absf(dir.z):
			r.x = maxf(r.x, len)
		else:
			r.z = maxf(r.z, len)
		clump(mat, p, r, seed_value * 31 + i, 0.18)
