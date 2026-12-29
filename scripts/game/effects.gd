extends Node3D
## Декоративная снежная пыль и снегопад. На физику и массу не влияет.

const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")

var blade_dust: Array[CPUParticles3D] = []
var wheel_dust: Array[CPUParticles3D] = []
var snowfall: CPUParticles3D
var plume: CPUParticles3D
var quality := 1
const TruckSpray = preload("res://scripts/game/truck_spray.gd")
var spray: TruckSpray


static func _flake(size: float, alpha: float) -> QuadMesh:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gradient.colors = PackedColorArray([Color(1, 1, 1, alpha), Color(1, 1, 1, alpha * 0.5), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.width = 32
	tex.height = 32
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.albedo_texture = tex
	mat.albedo_color = Color(0.72, 0.79, 0.92)
	mat.vertex_color_use_as_albedo = true
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = mat
	return quad


func _emitter(amount: int, mesh: Mesh) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = 0.8
	p.mesh = mesh
	p.emitting = false
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.28
	p.direction = Vector3.UP
	p.spread = 70.0
	p.initial_velocity_min = 0.3
	p.initial_velocity_max = 1.3
	p.gravity = Vector3(0, -3.2, 0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.5
	p.fixed_fps = 30
	add_child(p)
	return p


func setup(with_snowfall: bool) -> void:
	var puff := _flake(0.24, 0.55)
	for i in 3:
		blade_dust.append(_emitter(36, puff))
	for i in 2:
		wheel_dust.append(_emitter(14, _flake(0.18, 0.35)))
	plume = _emitter(220, _flake(0.3, 0.75))
	plume.lifetime = 1.0
	plume.spread = 6.0
	plume.emission_sphere_radius = 0.18
	plume.gravity = Vector3(0, -9.8, 0)
	plume.fixed_fps = 0
	if with_snowfall:
		snowfall = CPUParticles3D.new()
		snowfall.amount = 1300
		snowfall.lifetime = 5.0
		snowfall.preprocess = 5.0
		snowfall.mesh = _flake(0.045, 0.9)
		snowfall.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		snowfall.emission_box_extents = Vector3(18, 0.5, 18)
		snowfall.direction = Vector3(0.35, -1, 0.1)
		snowfall.spread = 8.0
		snowfall.initial_velocity_min = 1.4
		snowfall.initial_velocity_max = 2.4
		snowfall.gravity = Vector3.ZERO
		snowfall.position = Vector3(0, 9, 0)
		add_child(snowfall)


func update(_dt: float, sim: SnowSim, loader: Loader) -> void:
	if loader.spec.get("truck", false):
		# у грузовика своя струя; декоративные облачка малой техники ему не нужны
		if spray == null:
			spray = TruckSpray.new()
			add_child(spray)
		spray.visible = true
		spray.density = [0.45, 0.8, 1.0][quality]
		loader.model.mirrors_enabled = quality > 0
		spray.update(_dt, loader)
		plume.emitting = false
		for e in blade_dust + wheel_dust:
			e.emitting = false
		return
	if spray != null:
		spray.visible = false
		spray.clear()
	var blade := loader.blade_pose()
	var fwd := Loader.fwd(blade.yaw)
	var right := Vector2(cos(blade.yaw), -sin(blade.yaw))
	var intensity := clampf(sim.flow_rate / 220.0, 0.0, 1.0) * clampf(absf(loader.speed) / 2.0, 0.0, 1.0)
	for i in 3:
		var u := (i - 1) * blade.width * 0.47
		var p := Vector2(blade.x, blade.z) + right * u + fwd * 0.2
		var h := sim.sample_height(p.x, p.y)
		var e := blade_dust[i]
		e.position = Vector3(p.x, h + 0.05, p.y)
		var on := intensity > 0.06 and h > blade.y + 0.02
		e.emitting = on
		if on:
			e.direction = Vector3(fwd.x, 0.9, fwd.y)
			e.initial_velocity_max = 0.5 + intensity * 1.8
			e.scale_amount_max = 0.6 + intensity * 1.4
	plume.emitting = loader.rotor_load > 0.02
	if plume.emitting:
		# Баллистика: за 1 с струя долетает ровно туда, куда модель кладёт снег
		var from := loader.model.chute.global_position + Vector3(0, 0.85, 0) - position
		var aim := Vector2(blade.x, blade.z) + Loader.fwd(loader.heading + loader.chute_angle) * loader.chute_range
		var velocity := Vector3(aim.x - from.x, 4.9 - from.y, aim.y - from.z)
		plume.position = from
		plume.direction = velocity.normalized()
		plume.initial_velocity_min = velocity.length() * 0.94
		plume.initial_velocity_max = velocity.length() * 1.04
	var wheels := loader.wheel_positions()
	for i in 2:
		var p := wheels[i + 2]
		var e := wheel_dust[i]
		e.position = Vector3(p.x, 0.2, p.y)
		e.emitting = sim.sample_height(p.x, p.y) > 0.04 and (absf(loader.speed) > 1.4 or loader.slipping > 0.1)


func stop() -> void:
	plume.emitting = false
	for e in blade_dust + wheel_dust:
		e.emitting = false
