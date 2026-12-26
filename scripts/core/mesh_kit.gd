extends RefCounted
## Процедурная геометрия: фаски, цилиндры, экструзия, тела вращения, трубки.
## Грани с одним материалом объединяются в одну поверхность (меньше draw call).

var _verts := {}
var _norms := {}


func _ensure(mat: Material) -> void:
	if not _verts.has(mat):
		_verts[mat] = PackedVector3Array()
		_norms[mat] = PackedVector3Array()


func tri(mat: Material, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3) -> void:
	_ensure(mat)
	# В Godot лицевая сторона обходится по часовой стрелке
	if (b - a).cross(c - a).dot(na + nb + nc) > 0.0:
		var t := b
		b = c
		c = t
		t = nb
		nb = nc
		nc = t
	_verts[mat].push_back(a)
	_verts[mat].push_back(b)
	_verts[mat].push_back(c)
	_norms[mat].push_back(na)
	_norms[mat].push_back(nb)
	_norms[mat].push_back(nc)


func flat(mat: Material, points: Array, outward: Vector3) -> void:
	## Плоский выпуклый многоугольник с нормалью в сторону outward.
	var n: Vector3 = (points[1] - points[0]).cross(points[2] - points[0]).normalized()
	if n.dot(outward) < 0.0:
		n = -n
	for i in range(1, points.size() - 1):
		tri(mat, points[0], points[i], points[i + 1], n, n, n)


func box(mat: Material, xf: Transform3D, size: Vector3, bevel := 0.0) -> void:
	var e := size * 0.5
	var b := minf(bevel, minf(e.x, minf(e.y, e.z)) * 0.9)
	var corner := func(sx: int, sy: int, sz: int, axis: int) -> Vector3:
		var p := Vector3(sx * (e.x - b), sy * (e.y - b), sz * (e.z - b))
		p[axis] = [sx, sy, sz][axis] * e[axis]
		return xf * p
	for axis in 3:
		for s: int in [-1, 1]:
			var pts: Array = []
			for pair: Array in [[-1, -1], [1, -1], [1, 1], [-1, 1]]:
				var sg := [0, 0, 0]
				sg[axis] = s
				sg[(axis + 1) % 3] = pair[0]
				sg[(axis + 2) % 3] = pair[1]
				pts.append(corner.call(sg[0], sg[1], sg[2], axis))
			var out := Vector3.ZERO
			out[axis] = s
			flat(mat, pts, xf.basis * out)
	if b <= 0.0:
		return
	for axis in 3:  # рёбра вдоль оси axis
		var u := (axis + 1) % 3
		var v := (axis + 2) % 3
		for su: int in [-1, 1]:
			for sv: int in [-1, 1]:
				var sg := [0, 0, 0]
				sg[u] = su
				sg[v] = sv
				sg[axis] = -1
				var a0: Vector3 = corner.call(sg[0], sg[1], sg[2], u)
				var a1: Vector3 = corner.call(sg[0], sg[1], sg[2], v)
				sg[axis] = 1
				var b0: Vector3 = corner.call(sg[0], sg[1], sg[2], u)
				var b1: Vector3 = corner.call(sg[0], sg[1], sg[2], v)
				var out := Vector3.ZERO
				out[u] = su
				out[v] = sv
				flat(mat, [a0, b0, b1, a1], xf.basis * out)
	for sx: int in [-1, 1]:
		for sy: int in [-1, 1]:
			for sz: int in [-1, 1]:
				flat(mat, [corner.call(sx, sy, sz, 0), corner.call(sx, sy, sz, 1), corner.call(sx, sy, sz, 2)],
					xf.basis * Vector3(sx, sy, sz))


func bx(mat: Material, center: Vector3, size: Vector3, bevel := 0.0, rot := Vector3.ZERO) -> void:
	box(mat, Transform3D(Basis.from_euler(rot), center), size, bevel)


static func along(a: Vector3, b: Vector3) -> Transform3D:
	## Система координат с осью Y вдоль отрезка a-b и началом в середине.
	var y := (b - a).normalized()
	var helper := Vector3.RIGHT if absf(y.x) < 0.9 else Vector3.FORWARD
	var z := helper.cross(y).normalized()
	var x := y.cross(z)
	return Transform3D(Basis(x, y, z), (a + b) * 0.5)


func cylinder(mat: Material, xf: Transform3D, radius: float, length: float, sides := 16,
		top_radius := -1.0, caps := true) -> void:
	var r2 := radius if top_radius < 0.0 else top_radius
	var half := length * 0.5
	var top: Array = []
	var bottom: Array = []
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var slope := Vector3(0, (radius - r2) / maxf(length, 0.001), 0)
		var n0 := xf.basis * (d0 + slope).normalized()
		var n1 := xf.basis * (d1 + slope).normalized()
		var p0 := xf * (d0 * radius + Vector3(0, -half, 0))
		var p1 := xf * (d1 * radius + Vector3(0, -half, 0))
		var q0 := xf * (d0 * r2 + Vector3(0, half, 0))
		var q1 := xf * (d1 * r2 + Vector3(0, half, 0))
		tri(mat, p0, p1, q1, n0, n1, n1)
		if r2 > 0.001:
			tri(mat, p0, q1, q0, n0, n1, n0)
		bottom.append(p0)
		top.append(q0)
	if caps:
		flat(mat, bottom, -xf.basis.y)
		if r2 > 0.001:
			flat(mat, top, xf.basis.y)


func rod(mat: Material, a: Vector3, b: Vector3, radius: float, sides := 8) -> void:
	cylinder(mat, along(a, b), radius, a.distance_to(b), sides)


func tube(mat: Material, path: Array, radius: float, sides := 7) -> void:
	for i in path.size() - 1:
		var a: Vector3 = path[i]
		var b: Vector3 = path[i + 1]
		var dir := (b - a).normalized() * radius * 0.45
		cylinder(mat, along(a - dir, b + dir), radius, a.distance_to(b) + radius * 0.9, sides, -1.0, false)


func extrude(mat: Material, xf: Transform3D, polygon: PackedVector2Array, width: float) -> void:
	## Профиль в плоскости ZY (Vector2(z, y)), выдавленный вдоль X.
	var half := width * 0.5
	var indices := Geometry2D.triangulate_polygon(polygon)
	for side: float in [-1.0, 1.0]:
		var n := (xf.basis.x * side).normalized()
		for i in range(0, indices.size(), 3):
			var p: Array = []
			for j in 3:
				var q := polygon[indices[i + j]]
				p.append(xf * Vector3(side * half, q.y, q.x))
			tri(mat, p[0], p[1], p[2], n, n, n)
	var area := 0.0
	for i in polygon.size():
		area += polygon[i].cross(polygon[(i + 1) % polygon.size()])
	for i in polygon.size():
		var a := polygon[i]
		var b := polygon[(i + 1) % polygon.size()]
		var edge := b - a
		var n2 := Vector2(edge.y, -edge.x) * (1.0 if area > 0.0 else -1.0)
		var out := (xf.basis * Vector3(0, n2.y, n2.x)).normalized()
		flat(mat, [xf * Vector3(-half, a.y, a.x), xf * Vector3(half, a.y, a.x),
			xf * Vector3(half, b.y, b.x), xf * Vector3(-half, b.y, b.x)], out)


func revolve(mat: Material, xf: Transform3D, profile: Array, sides := 24) -> void:
	## profile: Vector2(радиус, смещение по оси Y).
	for k in profile.size() - 1:
		var p: Vector2 = profile[k]
		var q: Vector2 = profile[k + 1]
		var d := q - p
		var n2 := Vector2(d.y, -d.x).normalized()
		for i in sides:
			var a0 := TAU * i / sides
			var a1 := TAU * (i + 1) / sides
			var d0 := Vector3(cos(a0), 0, sin(a0))
			var d1 := Vector3(cos(a1), 0, sin(a1))
			var n0 := xf.basis * (d0 * n2.x + Vector3.UP * n2.y)
			var n1 := xf.basis * (d1 * n2.x + Vector3.UP * n2.y)
			var v0 := xf * (d0 * p.x + Vector3.UP * p.y)
			var v1 := xf * (d1 * p.x + Vector3.UP * p.y)
			var w0 := xf * (d0 * q.x + Vector3.UP * q.y)
			var w1 := xf * (d1 * q.x + Vector3.UP * q.y)
			if p.x > 0.001:
				tri(mat, v0, v1, w1, n0, n1, n1)
			if q.x > 0.001:
				tri(mat, v0, w1, w0, n0, n1, n0)


func commit() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for mat: Material in _verts:
		if _verts[mat].is_empty():
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _verts[mat]
		arrays[Mesh.ARRAY_NORMAL] = _norms[mat]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
	return mesh


func instance(parent: Node3D, position := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = commit()
	node.position = position
	parent.add_child(node)
	return node
