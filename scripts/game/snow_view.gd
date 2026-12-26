extends Node3D
## Визуализация поверхности: тайлы с общей сеткой вершин + текстуры высоты/плотности.
## Геометрия не пересобирается: обновляются только данные текстур.

const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const SnowShader = preload("res://shaders/snow.gdshader")
const TILE := 32

var sim: SnowSim
var material: ShaderMaterial
var _height_tex: ImageTexture
var _density_tex: ImageTexture
var last_update_ms := 0.0
var _density_timer := 0


func setup(model: SnowSim, markings := true, shadows := true) -> void:
	sim = model
	for child in get_children():
		child.queue_free()
	material = ShaderMaterial.new()
	material.shader = SnowShader
	_height_tex = ImageTexture.create_from_image(_image(sim.h))
	_density_tex = ImageTexture.create_from_image(_image(sim.rho))
	material.set_shader_parameter("height_tex", _height_tex)
	material.set_shader_parameter("density_tex", _density_tex)
	material.set_shader_parameter("grid_origin", Vector2(sim.origin_x, sim.origin_z))
	material.set_shader_parameter("cell_size", sim.cell)
	material.set_shader_parameter("grid_size", Vector2i(sim.nx, sim.nz))
	material.set_shader_parameter("markings", 1.0 if markings else 0.0)
	var mesh := _grid_mesh(TILE, sim.cell)
	mesh.surface_set_material(0, material)
	var size := TILE * sim.cell
	for tz in int(ceil(float(sim.nz) / TILE)):
		for tx in int(ceil(float(sim.nx) / TILE)):
			var tile := MeshInstance3D.new()
			tile.mesh = mesh
			tile.position = Vector3(sim.origin_x + (tx * TILE + 0.5) * sim.cell, 0, sim.origin_z + (tz * TILE + 0.5) * sim.cell)
			tile.custom_aabb = AABB(Vector3(-0.2, -0.2, -0.2), Vector3(size + 0.4, 2.4, size + 0.4))
			tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(tile)
	sim.changed = false


func _image(data: PackedFloat32Array) -> Image:
	return Image.create_from_data(sim.nx, sim.nz, false, Image.FORMAT_RF, data.to_byte_array())


func refresh(force := false) -> void:
	if sim == null or (not sim.changed and not force):
		return
	var t0 := Time.get_ticks_usec()
	_height_tex.update(_image(sim.h))
	_density_timer += 1
	if _density_timer >= 3 or force:
		_density_timer = 0
		_density_tex.update(_image(sim.rho))
	sim.changed = false
	last_update_ms = (Time.get_ticks_usec() - t0) / 1000.0


static func _grid_mesh(cells: int, step: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	var n := cells + 1
	for j in n:
		for i in n:
			verts.append(Vector3(i * step, 0, j * step))
	for j in cells:
		for i in cells:
			var k := j * n + i
			# Диагонали чередуются, чтобы рельеф не имел направленного излома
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
