extends Node3D
## Наблюдение испытаний стенда в 3D. Один тик физики = один внешний шаг 1/60 с.

const Bench = preload("res://scripts/sim/bench.gd")
const SnowSim = preload("res://scripts/sim/snow_sim.gd")
const SnowView = preload("res://scripts/game/snow_view.gd")
const Level = preload("res://scripts/game/level.gd")
const Kit = preload("res://scripts/core/mesh_kit.gd")
const Mats = preload("res://scripts/core/materials.gd")

var case_id := 0
var sim: SnowSim
var view: SnowView
var status: Label
var _blade: MeshInstance3D
var _camera: Camera3D
var _previous: SnowSim.Blade
var _step := 0
var _times := PackedFloat64Array()
var _drag := 0.0
var _yaw := 0.7
var _pitch := 0.8
var _distance := 14.0


func setup(id: int) -> void:
	case_id = id
	var level := Level.new()
	add_child(level)
	level._lighting(false)
	level.sun.light_energy = 0.9
	sim = Bench.make_sim()
	view = SnowView.new()
	add_child(view)
	view.setup(sim, false, true)
	var k := Kit.new()
	var wall := Mats.paint_dark()
	for side: float in [-6.12, 6.12]:
		k.bx(wall, Vector3(side, 0.2, 0), Vector3(0.22, 0.45, 12.45), 0.04)
		k.bx(wall, Vector3(0, 0.2, side), Vector3(12.0, 0.45, 0.22), 0.04)
	k.bx(Mats.std("bench_floor", Color(0.05, 0.06, 0.08), 0.8), Vector3(0, -0.12, 0), Vector3(12.2, 0.15, 12.2))
	k.instance(self)
	var b := Kit.new()
	b.bx(Mats.paint(), Vector3(0, 0.5, 0.06), Vector3(3.0, 1.0, 0.1), 0.02)
	b.bx(Mats.edge_steel(), Vector3(0, 0.06, 0.0), Vector3(3.0, 0.12, 0.03))
	_blade = b.instance(self)
	_camera = Camera3D.new()
	add_child(_camera)
	_camera.current = true
	_previous = Bench.pose(case_id, 0.0)
	_place(_previous)
	_update_camera()


func _place(b: SnowSim.Blade) -> void:
	_blade.position = Vector3(b.x, b.y, b.z)
	_blade.rotation.y = b.yaw


func tick() -> void:
	if _step >= 360:
		return
	_step += 1
	var current := Bench.pose(case_id, _step * Bench.DT)
	var t0 := Time.get_ticks_usec()
	if case_id == 0:
		sim.step(Bench.DT)
	else:
		sim.step(Bench.DT, _previous, current)
	_times.append((Time.get_ticks_usec() - t0) / 1000.0)
	if _step <= 240:
		_drag += sim.force_on_blade().y
	_previous = current
	_place(current)


func update_visuals(_dt: float) -> void:
	view.refresh()
	if status != null and (_step % 6 == 0 or _step >= 360):
		status.text = "Время: %.1f / 6.0 с\nМасса: %.2f кг (дрейф %.6f%%)\nПик: %.2f м\nОстаток |x|<1, |z|<3: %.1f см\nx<0: %.0f кг   x>0: %.0f кг\nСопротивление (ср.): %.0f Н\nСнег: ср. %.2f мс, p95 %.2f мс\nАктивных ячеек: %d" % [
			_step * Bench.DT, sim.total_mass(), sim.drift_percent(), Bench.peak(sim), Bench.residual(sim) * 100.0,
			Bench.mass_where(sim, -1), Bench.mass_where(sim, 1), _drag / clampi(_step, 1, 240),
			Bench.mean(_times), Bench.percentile(_times, 0.95), sim.active_count()]


func orbit(relative: Vector2) -> void:
	_yaw -= relative.x * 0.005
	_pitch = clampf(_pitch + relative.y * 0.005, 0.15, 1.5)
	_update_camera()


func zoom(steps: float) -> void:
	_distance = clampf(_distance + steps, 6.0, 25.0)
	_update_camera()


func _update_camera() -> void:
	var pos := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch)) * _distance
	_camera.transform = Transform3D(Basis.looking_at(-pos), pos)
