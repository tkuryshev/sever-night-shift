extends RefCounted
## Сетки рельефа (кешируются на время работы программы), море и дальние горы.

const Geo = preload("res://scripts/fjord/geo.gd")
const TerrainShader = preload("res://shaders/terrain.gdshader")
const WaterShader = preload("res://shaders/water.gdshader")
const CHUNK := 64.0

static var _cache: Array = []


static func build(parent: Node3D, geo: Geo) -> void:
	if _cache.is_empty():
		_generate(geo)
	for item: Array in _cache:
		var node := MeshInstance3D.new()
		node.mesh = item[0]
		node.position = item[1]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if item[2] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(node)
	var water := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(5200, 2600)
	var wm := ShaderMaterial.new()
	wm.shader = WaterShader
	plane.material = wm
	water.mesh = plane
	water.position = Vector3(0, 0, 1180)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(water)


static func _generate(geo: Geo) -> void:
	var near_mat := ShaderMaterial.new()
	near_mat.shader = TerrainShader
	var far_mat := ShaderMaterial.new()
	far_mat.shader = TerrainShader
	far_mat.set_shader_parameter("far_fade", 1.0)
	for cj in 16:
		for ci in 22:
			var origin := Vector3(Geo.X0 + ci * CHUNK, 0, Geo.Z0 + cj * CHUNK)
			var closest := 1e9
			for j in 9:
				for i in 9:
					closest = minf(closest, geo.edge_at(origin.x + i * 8.0, origin.z + j * 8.0))
			if geo.coast_z(origin.x + 32.0) < origin.z - 40.0 and closest > 30.0:
				continue  # дно под водой не видно
			var cells := 64 if closest < 9.0 else (32 if closest < 40.0 else 16)
			var fn := func(x: float, z: float) -> float: return geo.ground(x, z)
			var mesh := _grid(origin, CHUNK, cells, fn, near_mat)
			_cache.append([mesh, origin, cells < 64])
	# дальний план: противоположный берег и хребты
	var noise := FastNoiseLite.new()
	noise.seed = 5
	noise.frequency = 0.0016
	noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.42
	var far := func(x: float, z: float) -> float:
		if x > Geo.X0 + 20.0 and x < -Geo.X0 - 20.0 and z > Geo.Z0 + 20.0 and z < 372.0:
			return -45.0
		var r := clampf(noise.get_noise_2d(x, z) * 0.5 + 0.55, 0.0, 1.3)
		if z > 300.0:
			var d := z - 690.0 - noise.get_noise_2d(x * 0.6, 40.0) * 220.0
			return -12.0 + smoothstep(-20.0, 60.0, d) * 18.0 + smoothstep(20.0, 620.0, d) * (r * r * 210.0 + r * 120.0)
		var out := maxf(maxf(Geo.X0 - x, x + Geo.X0), Geo.Z0 - z)
		return geo.natural(x, z) + smoothstep(0.0, 560.0, out) * (r * r * 150.0 + r * 60.0) - 1.0
	for tz in 9:
		for tx in 10:
			var origin := Vector3(-2560.0 + tx * 512.0, 0, -2176.0 + tz * 512.0)
			_cache.append([_grid(origin, 512.0, 20, far, far_mat), origin, false])


static func _grid(origin: Vector3, size: float, cells: int, fn: Callable, mat: Material) -> ArrayMesh:
	var n := cells + 1
	var step := size / cells
	var hs := PackedFloat32Array()
	hs.resize((n + 2) * (n + 2))
	for j in n + 2:
		var z := origin.z + (j - 1) * step
		for i in n + 2:
			hs[j * (n + 2) + i] = fn.call(origin.x + (i - 1) * step, z)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var indices := PackedInt32Array()
	verts.resize(n * n)
	norms.resize(n * n)
	for j in n:
		for i in n:
			var k := (j + 1) * (n + 2) + i + 1
			verts[j * n + i] = Vector3(i * step, hs[k], j * step)
			norms[j * n + i] = Vector3(hs[k - 1] - hs[k + 1], 2.0 * step, hs[k - n - 2] - hs[k + n + 2]).normalized()
	for j in cells:
		for i in cells:
			var k := j * n + i
			indices.append_array(PackedInt32Array([k, k + 1, k + n, k + 1, k + n + 1, k + n]))
	# юбка закрывает щели между кусками разной подробности
	var drop := Vector3(0, -step * 1.5 - 0.5, 0)
	var rim: Array = []
	for i in n:
		rim.append(i)
	for j in range(1, n):
		rim.append(j * n + cells)
	for i in range(cells - 1, -1, -1):
		rim.append(cells * n + i)
	for j in range(cells - 1, -1, -1):
		rim.append(j * n)
	var first := verts.size()
	for k: int in rim:
		verts.append(verts[k] + drop)
		norms.append(norms[k])
	for r in rim.size() - 1:
		var a: int = rim[r]
		var b: int = rim[r + 1]
		indices.append_array(PackedInt32Array([a, first + r, b, b, first + r, first + r + 1]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	return mesh
