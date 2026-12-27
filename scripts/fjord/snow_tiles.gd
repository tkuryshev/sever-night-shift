extends Node3D
## Визуализация снега по тайлам: общие сетки, у каждого тайла только текстуры.
## Тот же интерфейс, что у snow_view.gd (refresh, last_update_ms).

const Geo = preload("res://scripts/fjord/geo.gd")
const SnowWindow = preload("res://scripts/fjord/snow_window.gd")
const SnowShader = preload("res://shaders/fjord_snow.gdshader")
const TS := 64

var sim: SnowWindow
var geo: Geo
var nodes := {}          # Vector2i -> {mesh, mat, h, rho, near}
var last_update_ms := 0.0
var focus := Vector2.ZERO
var hot: Array[Vector2] = []     # точки, где снег сейчас меняется
var _near: ArrayMesh
var _mid: ArrayMesh
var _far: ArrayMesh
var _base := Vector2i(-99999, 0)
var _cursor := 0
var _shadows := true
var _wait := 0
static var _static_cache := {}


## Создаёт тайлы вокруг машины порциями: весь мир не нужен сразу.
func _stream(radius: float, budget: int) -> void:
	var c := SnowWindow.tile_of(focus.x, focus.y)
	var r := int(radius / 8.0)
	var made := 0
	for ring in r + 1:
		for ty in range(-ring, ring + 1):
			for tx in range(-ring, ring + 1):
				if maxi(absi(tx), absi(ty)) != ring:
					continue
				var coord := c + Vector2i(tx, ty)
				if nodes.has(coord) or not sim.tiles.has(coord):
					continue
				_create(coord, _shadows)
				_upload(coord)
				_set_lod(coord)
				made += 1
				if made >= budget:
					return


func setup(window: SnowWindow, world: Geo, shadows := true) -> void:
	sim = window
	geo = world
	_near = _grid(64)
	_mid = _grid(32)
	_far = _grid(8)
	_shadows = shadows
	_stream(110.0, 100000)


static func _grid(cells: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	var n := cells + 1
	var step := 8.0 / cells
	for j in n:
		for i in n:
			verts.append(Vector3(i * step, 0, j * step))
	for j in cells:
		for i in cells:
			var k := j * n + i
			if (i + j) % 2 == 0:
				indices.append_array(PackedInt32Array([k, k + 1, k + n + 1, k, k + n + 1, k + n]))
			else:
				indices.append_array(PackedInt32Array([k, k + 1, k + n, k + 1, k + n + 1, k + n]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _static_image(coord: Vector2i) -> Array:
	var data := PackedFloat32Array()
	data.resize(33 * 33 * 4)
	var lo := 1e9
	var hi := -1e9
	var marks := false
	var k := 0
	for j in 33:
		var z := coord.y * 8.0 + j * 0.25
		for i in 33:
			var x := coord.x * 8.0 + i * 0.25
			var y := geo.road_height(x, z)
			var lat := 50.0
			var s := 0.0
			var code := geo.near_road[geo._index(x, z)]
			if code >= 0:
				var r := code / 100000
				var idx := code % 100000
				var p: Vector3 = geo.roads[r]["p"][idx]
				var d := geo.dir(r, idx)
				var rel := Vector2(x - p.x, z - p.z)
				lat = rel.dot(Vector2(-d.y, d.x))
				s = idx + rel.dot(d)
				if geo.roads[r]["marks"]:
					marks = true
			var e := geo.edge_at(x, z)
			if z > Geo.QUAY.end.y and x > Geo.QUAY.position.x - 1.0 and x < Geo.QUAY.end.x + 1.0:
				e = 10.0
			data[k] = y
			data[k + 1] = lat
			data[k + 2] = s
			data[k + 3] = e
			k += 4
			lo = minf(lo, y)
			hi = maxf(hi, y)
	return [Image.create_from_data(33, 33, false, Image.FORMAT_RGBAF, data.to_byte_array()), lo, hi, marks]


func _create(coord: Vector2i, shadows: bool) -> void:
	if not _static_cache.has(coord):
		_static_cache[coord] = _static_image(coord)
	var st: Array = _static_cache[coord]
	var mat := ShaderMaterial.new()
	mat.shader = SnowShader
	var empty := Image.create_empty(66, 66, false, Image.FORMAT_RF)
	var ht := ImageTexture.create_from_image(empty)
	var rt := ImageTexture.create_from_image(empty)
	mat.set_shader_parameter("static_tex", ImageTexture.create_from_image(st[0]))
	mat.set_shader_parameter("height_tex", ht)
	mat.set_shader_parameter("density_tex", rt)
	mat.set_shader_parameter("marks", 1.0 if st[3] else 0.0)
	mat.set_shader_parameter("cells", 8.0)
	var node := MeshInstance3D.new()
	node.mesh = _far
	node.material_override = mat
	node.position = Vector3(coord.x * 8.0, 0, coord.y * 8.0)
	node.custom_aabb = AABB(Vector3(0, st[1] - 0.5, 0), Vector3(8, st[2] - st[1] + 2.6, 8))
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 150.0
	add_child(node)
	nodes[coord] = {"mesh": node, "mat": mat, "h": ht, "rho": rt, "lod": 2, "shadows": shadows}


## Кайма 66×66 собирается из самого тайла и соседей.
func _upload(coord: Vector2i) -> void:
	var hs := PackedFloat32Array()
	var rs := PackedFloat32Array()
	var live := sim.in_window(coord) and sim.in_window(coord - Vector2i(1, 1)) and sim.in_window(coord + Vector2i(1, 1))
	if live:
		var off := (coord - sim.base) * TS
		for j in range(-1, TS + 1):
			var from := (off.y + j) * sim.nx + off.x - 1
			hs.append_array(sim.h.slice(from, from + TS + 2))
			rs.append_array(sim.rho.slice(from, from + TS + 2))
	else:
		# соседи берутся из окна (если они в нём) или из сохранённых тайлов - строками
		var around: Array = []
		for dy: int in [-1, 0, 1]:
			for dx: int in [-1, 0, 1]:
				var c := coord + Vector2i(dx, dy)
				if not sim.tiles.has(c):
					c = coord
				if sim.in_window(c):
					around.append([sim.h, sim.rho, ((c - sim.base).y * TS) * sim.nx + (c - sim.base).x * TS, sim.nx])
				else:
					around.append([sim.heights(c), sim.tiles[c]["rho"], 0, TS])
		for j in range(-1, TS + 1):
			var row := 0 if j < 0 else (2 if j >= TS else 1)
			var sj := posmod(j, TS)
			for part: Array in [[0, TS - 1, 1], [1, 0, TS], [2, 0, 1]]:
				var src: Array = around[row * 3 + part[0]]
				var from: int = src[2] + sj * int(src[3]) + part[1]
				hs.append_array((src[0] as PackedFloat32Array).slice(from, from + part[2]))
				rs.append_array((src[1] as PackedFloat32Array).slice(from, from + part[2]))
	var entry: Dictionary = nodes[coord]
	(entry["h"] as ImageTexture).update(Image.create_from_data(66, 66, false, Image.FORMAT_RF, hs.to_byte_array()))
	(entry["rho"] as ImageTexture).update(Image.create_from_data(66, 66, false, Image.FORMAT_RF, rs.to_byte_array()))


func _set_lod(coord: Vector2i) -> void:
	var entry: Dictionary = nodes[coord]
	var center := Vector2(coord.x * 8.0 + 4.0, coord.y * 8.0 + 4.0)
	var d := center.distance_to(focus)
	var lod := 0 if d < 22.0 else (1 if d < 70.0 else 2)
	if lod != entry["lod"]:
		entry["lod"] = lod
		var node: MeshInstance3D = entry["mesh"]
		node.mesh = [_near, _mid, _far][lod]
		(entry["mat"] as ShaderMaterial).set_shader_parameter("cells", [64.0, 32.0, 8.0][lod])
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if lod == 0 and entry["shadows"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func refresh(force := false) -> void:
	if sim == null:
		return
	var t0 := Time.get_ticks_usec()
	var todo := {}
	if _base != sim.base:
		# окно переехало: выгрузить вышедшие тайлы и загрузить вошедшие
		var old := _base
		_base = sim.base
		for ty in SnowWindow.WT + 2:
			for tx in SnowWindow.WT + 2:
				for b: Vector2i in [old, _base]:
					var c := b + Vector2i(tx - 1, ty - 1)
					if nodes.has(c):
						todo[c] = true
	if force:
		for c: Vector2i in nodes:
			todo[c] = true
	if sim.changed or force:
		for p in hot:
			var lo := SnowWindow.tile_of(p.x - 3.2, p.y - 3.2)
			var hi := SnowWindow.tile_of(p.x + 3.2, p.y + 3.2)
			for y in range(lo.y, hi.y + 1):
				for x in range(lo.x, hi.x + 1):
					if nodes.has(Vector2i(x, y)):
						todo[Vector2i(x, y)] = true
		# осыпание вдали от отвала
		for n in mini(sim.queue.size(), 24):
			var k := sim.queue[(_cursor + n * 37) % sim.queue.size()]
			var c := sim.base + Vector2i((k % sim.nx) / TS, (k / sim.nx) / TS)
			if nodes.has(c):
				todo[c] = true
		_cursor += 1
		sim.changed = false
	for c: Vector2i in todo:
		if nodes.has(c):
			_upload(c)
	_wait -= 1
	if force:
		_stream(130.0, 100000)
	elif _wait <= 0:
		_wait = 6
		_stream(170.0, 5)
	for ty in range(-3, 4):
		for tx in range(-3, 4):
			var c := SnowWindow.tile_of(focus.x, focus.y) + Vector2i(tx, ty)
			if nodes.has(c):
				_set_lod(c)
	# дальние тайлы, оставшиеся с подробной сеткой, упрощаются постепенно
	if not nodes.is_empty():
		var keys: Array = nodes.keys()
		for n in 20:
			_cursor = (_cursor + 1) % keys.size()
			_set_lod(keys[_cursor])
	if not todo.is_empty():
		last_update_ms = (Time.get_ticks_usec() - t0) / 1000.0
