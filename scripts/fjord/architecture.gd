extends RefCounted
## Застройка «Нордвика»: дома, рорбу, лодочные сараи, церковь, порт и уличное оборудование.
## Всё строится кодом. Возвращает препятствия, пятна для снега и точки фонарей.

const Geo = preload("res://scripts/fjord/geo.gd")
const Kit = preload("res://scripts/core/mesh_kit.gd")
const Mats = preload("res://scripts/core/materials.gd")
const Cladding = preload("res://shaders/cladding.gdshader")

const PAINT := {
	"red": Color(0.42, 0.055, 0.035), "ochre": Color(0.66, 0.42, 0.08), "white": Color(0.78, 0.77, 0.72),
	"blue": Color(0.09, 0.2, 0.32), "green": Color(0.12, 0.22, 0.17), "grey": Color(0.27, 0.3, 0.33),
	"tar": Color(0.055, 0.038, 0.03), "rust": Color(0.52, 0.17, 0.06), "sage": Color(0.4, 0.46, 0.39),
}

var parent: Node3D
var geo: Geo
var rng := RandomNumberGenerator.new()
var circles: Array[Vector3] = []       # препятствия для техники
var footprints: Array = []             # [центр Vector2, полу-X, полу-Z, yaw]
var lamps: Array[Vector3] = []         # положения источников света
var view_boxes: Array[AABB] = []
var drives: Array = []                 # [дверь Vector2, кромка дороги Vector2]
var _kits := {}
static var _mats := {}


func wall(name: String, horizontal := false) -> Material:
	var key := name + ("_h" if horizontal else "")
	if not _mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = Cladding
		m.set_shader_parameter("color", PAINT[name])
		m.set_shader_parameter("horizontal", 1.0 if horizontal else 0.0)
		_mats[key] = m
	return _mats[key]


func kit(x: float, z: float) -> Kit:
	var key := Vector2i(floori(x / 160.0), floori(z / 160.0))   # крупные куски - меньше draw calls
	if not _kits.has(key):
		_kits[key] = Kit.new()
	return _kits[key]


func trim() -> Material:
	return Mats.std("fj_trim", Color(0.82, 0.83, 0.82), 0.7)

func snow() -> Material:
	return Mats.std("fj_snow", Color(0.8, 0.84, 0.91), 0.92)

func wood() -> Material:
	return Mats.worn("fj_wood", Color(0.2, 0.14, 0.09), 0.9, 0.0, 1.1)

func dark() -> Material:
	return Mats.std("fj_dark", Color(0.04, 0.045, 0.05), 0.7)

func concrete() -> Material:
	return Mats.worn("fj_concrete", Color(0.27, 0.28, 0.29), 0.92, 0.0, 0.6)

func steel() -> Material:
	return Mats.std("fj_steel", Color(0.28, 0.31, 0.34), 0.45, 0.8)

func pane() -> Material:
	return Mats.std("fj_pane", Color(0.02, 0.035, 0.06), 0.08, 0.6)

func lit(i := 0) -> Material:
	var colors := [Color(1.0, 0.62, 0.26), Color(1.0, 0.76, 0.46), Color(0.98, 0.5, 0.18)]
	return Mats.glow("fj_lit%d" % i, colors[i % 3], 1.45)


func finish() -> void:
	for key: Vector2i in _kits:
		var node: MeshInstance3D = _kits[key].instance(parent)
		node.visibility_range_end = 900.0


func _bx(k: Kit, xf: Transform3D, mat: Material, c: Vector3, size: Vector3, rot := Vector3.ZERO, bevel := 0.0) -> void:
	k.box(mat, xf * Transform3D(Basis.from_euler(rot), c), size, bevel)


func solid_rect(center: Vector2, hx: float, hz: float, yaw: float) -> void:
	footprints.append([center, hx, hz, yaw])
	var ax := Vector2(cos(yaw), -sin(yaw))
	var az := Vector2(sin(yaw), cos(yaw))
	var corners := [center - ax * hx - az * hz, center + ax * hx - az * hz, center + ax * hx + az * hz, center - ax * hx + az * hz]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i + 1) % 4]
		var n := maxi(1, int(ceil(a.distance_to(b) / 0.7)))
		for j in n:
			var p := a.lerp(b, float(j) / n)
			circles.append(Vector3(p.x, p.y, 0.3))


## Окно с наличником, переплётом и подоконником. face: 0 +Z, 1 +X, 2 -Z, 3 -X.
func _window(k: Kit, xf: Transform3D, face: int, u: float, y: float, off: float, w: float, h: float, on: bool) -> void:
	var rot := Basis(Vector3.UP, face * PI * 0.5)
	var f := xf * Transform3D(rot, rot * Vector3(0, 0, off))
	_bx(k, f, trim(), Vector3(u, y, 0.02), Vector3(w + 0.2, h + 0.2, 0.06))
	_bx(k, f, lit(rng.randi() % 3) if on else pane(), Vector3(u, y, 0.055), Vector3(w, h, 0.02))
	_bx(k, f, trim(), Vector3(u, y, 0.075), Vector3(0.05, h, 0.02))
	_bx(k, f, trim(), Vector3(u, y + h * 0.18, 0.075), Vector3(w, 0.045, 0.02))
	if on and rng.randf() < 0.6:
		var curtain := Mats.glow("fj_curtain", Color(0.62, 0.24, 0.1), 0.7)
		for s: int in [-1, 1]:
			_bx(k, f, curtain, Vector3(u + s * w * 0.4, y, 0.066), Vector3(w * 0.16, h, 0.005))
	_bx(k, f, trim(), Vector3(u, y - h * 0.5 - 0.11, 0.09), Vector3(w + 0.28, 0.06, 0.14))
	_bx(k, f, snow(), Vector3(u, y - h * 0.5 - 0.055, 0.1), Vector3(w + 0.2, 0.06, 0.11))


## Двускатная крыша: конёк вдоль X. y - высота карниза.
func _gable(k: Kit, xf: Transform3D, wall_mat: Material, w: float, d: float, y: float, rise: float, roof_mat: Material, snowy := true) -> void:
	var half := d * 0.5
	for s: int in [-1, 1]:
		var x := s * w * 0.5
		var a := xf * Vector3(x, y, -half)
		var b := xf * Vector3(x, y, half)
		var c := xf * Vector3(x, y + rise, 0)
		k.flat(wall_mat, [a, b, c], xf.basis * Vector3(s, 0, 0))
		# ветровые доски
		for side: int in [-1, 1]:
			var from := Vector3(x + s * 0.32, y - rise * 0.35 / half + 0.06, side * (half + 0.36))
			var to := Vector3(x + s * 0.32, y + rise + 0.08, 0)
			var run := to - from
			_bx(k, xf, trim(), (from + to) * 0.5, Vector3(0.07, 0.19, run.length()), Vector3(atan2(run.y, -side * run.z) * side, 0, 0))
	var pitch := atan2(rise, half)
	var slope := Vector2(half, rise).length() + 0.42
	for side: int in [-1, 1]:
		var mid := Vector3(0, y + rise * 0.5 - sin(pitch) * 0.2 + 0.08, side * (half * 0.5 + cos(pitch) * 0.2))
		_bx(k, xf, roof_mat, mid, Vector3(w + 0.7, 0.1, slope), Vector3(side * pitch, 0, 0))
		if snowy:
			var up := Vector3(0, cos(pitch), side * sin(pitch))
			_bx(k, xf, snow(), mid + up * 0.14, Vector3(w + 0.58, 0.2, slope - 0.12), Vector3(side * pitch, 0, 0), 0.08)
	_bx(k, xf, snow(), Vector3(0, y + rise + 0.2, 0), Vector3(w + 0.6, 0.16, 0.34), Vector3.ZERO, 0.07)


func _icicles(k: Kit, xf: Transform3D, w: float, y: float, z: float) -> void:
	var ice := Mats.std("fj_ice", Color(0.65, 0.78, 0.9), 0.1, 0.4)
	var x := -w * 0.5
	while x < w * 0.5:
		var len := rng.randf_range(0.08, 0.34)
		k.cylinder(ice, xf * Transform3D(Basis.IDENTITY, Vector3(x, y - len * 0.5, z)), 0.003, len, 4, 0.022, false)
		x += rng.randf_range(0.12, 0.55)


## Жилой дом. kind: 0 одноэтажный с мансардой, 1 двухэтажный, 2 современный с односкатной крышей.
func house(pos: Vector2, yaw: float, w: float, d: float, kind: int, color: String, y: float) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, y, pos.y))
	var mat := wall(color, kind == 2 or color == "white" and rng.randf() < 0.6)
	var floors := 2 if kind == 1 else 1
	var base := 0.55
	var h := 2.75 * floors + (0.35 if kind != 2 else 0.6)
	geo.add_lot(pos, maxf(w, d) * 0.6, y)
	_bx(k, xf, concrete(), Vector3(0, base - 1.6, 0), Vector3(w + 0.08, 3.2, d + 0.08))
	_bx(k, xf, mat, Vector3(0, base + h * 0.5, 0), Vector3(w, h, d))
	for sx: int in [-1, 1]:
		for sz: int in [-1, 1]:
			_bx(k, xf, trim(), Vector3(sx * w * 0.5, base + h * 0.5, sz * d * 0.5), Vector3(0.16, h, 0.16))
	var top := base + h
	var roof := Mats.std("fj_roof%d" % (rng.randi() % 3), [Color(0.05, 0.055, 0.065), Color(0.16, 0.05, 0.035), Color(0.08, 0.1, 0.12)][rng.randi() % 3], 0.55, 0.3)
	if kind == 2:
		var slope := 0.16
		_bx(k, xf, trim(), Vector3(0, top + 0.16, 0), Vector3(w + 0.75, 0.2, d + 0.85), Vector3(slope, 0, 0))
		_bx(k, xf, snow(), Vector3(0, top + 0.38, 0), Vector3(w + 0.62, 0.26, d + 0.7), Vector3(slope, 0, 0), 0.1)
	else:
		var rise := d * (0.34 if kind == 1 else 0.42)
		_gable(k, xf, mat, w, d, top, rise, roof)
		_bx(k, xf, trim(), Vector3(0, top - 0.02, d * 0.5 + 0.03), Vector3(w, 0.13, 0.05))
		if kind == 0:
			for face: int in [1, 3]:
				_window(k, xf, face, 0.0, top + rise * 0.28, w * 0.5, 0.7, 0.8, rng.randf() < 0.35)
		# труба
		var cx := rng.randf_range(-w * 0.3, w * 0.3)
		_bx(k, xf, Mats.worn("fj_brick", Color(0.25, 0.09, 0.06), 0.9, 0.0, 1.5), Vector3(cx, top + rise * 0.85, -0.45), Vector3(0.55, rise * 0.9, 0.55))
		_bx(k, xf, dark(), Vector3(cx, top + rise * 1.32, -0.45), Vector3(0.66, 0.08, 0.66))
		if rng.randf() < 0.7:
			_icicles(k, xf, w * 0.9, top - 0.04, d * 0.5 + 0.36)
	# окна по всем фасадам
	var door_u := rng.randf_range(-w * 0.28, w * 0.28)
	for face in 4:
		var length := w if face % 2 == 0 else d
		var off := (d if face % 2 == 0 else w) * 0.5
		var cols := maxi(1, int(length / 2.6))
		for floor_i in floors:
			for c in cols:
				var u := -length * 0.5 + (c + 0.5) * length / cols
				if face == 0 and floor_i == 0 and absf(u - door_u) < 1.25:
					continue
				var tall := 1.5 if kind == 2 and face == 0 else 1.15
				_window(k, xf, face, u, base + 1.55 + floor_i * 2.75, off, 1.45 if kind == 2 else 0.95, tall,
					rng.randf() < (0.55 if face == 0 else 0.28))
	# крыльцо: настил, ступени, перила, козырёк и фонарь
	var front := d * 0.5
	_bx(k, xf, wood(), Vector3(door_u, base - 0.06, front + 0.75), Vector3(2.2, 0.12, 1.5))
	for i in 3:
		_bx(k, xf, wood(), Vector3(door_u, base - 0.22 - i * 0.18, front + 1.65 + i * 0.28), Vector3(1.3, 0.09, 0.3))
		_bx(k, xf, snow(), Vector3(door_u + 0.45, base - 0.15 - i * 0.18, front + 1.65 + i * 0.28), Vector3(0.34, 0.05, 0.27), Vector3.ZERO, 0.02)
	for s: int in [-1, 1]:
		for zz: float in [0.1, 0.75, 1.45]:
			_bx(k, xf, trim(), Vector3(door_u + s * 1.05, base + 0.45, front + zz), Vector3(0.08, 0.95, 0.08))
		_bx(k, xf, trim(), Vector3(door_u + s * 1.05, base + 0.92, front + 0.75), Vector3(0.09, 0.08, 1.5))
	var door_color := wall("tar" if color == "white" else "white", true)
	_bx(k, xf, trim(), Vector3(door_u, base + 1.1, front + 0.03), Vector3(1.2, 2.22, 0.07))
	_bx(k, xf, door_color, Vector3(door_u, base + 1.05, front + 0.07), Vector3(0.96, 2.05, 0.05))
	_bx(k, xf, lit(1), Vector3(door_u, base + 1.62, front + 0.1), Vector3(0.36, 0.36, 0.02))
	_bx(k, xf, roof, Vector3(door_u, base + 2.55, front + 0.55), Vector3(2.0, 0.08, 1.2), Vector3(0.28, 0, 0))
	_bx(k, xf, snow(), Vector3(door_u, base + 2.68, front + 0.55), Vector3(1.9, 0.18, 1.12), Vector3(0.28, 0, 0), 0.07)
	_bx(k, xf, Mats.glow("fj_porch", Color(1.0, 0.72, 0.4), 3.0), Vector3(door_u + 0.78, base + 1.9, front + 0.1), Vector3(0.14, 0.22, 0.1), Vector3.ZERO, 0.03)
	lamps.append(xf * Vector3(door_u + 0.7, base + 2.0, front + 0.8))
	# поленница у стены
	if rng.randf() < 0.55:
		var log_mat := Mats.std("fj_log", Color(0.33, 0.22, 0.12), 0.95)
		for row in 5:
			for i in 9:
				k.cylinder(log_mat, xf * Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3(-w * 0.5 - 0.3, 0.28 + row * 0.19, -d * 0.4 + i * 0.2 + (row % 2) * 0.1)), 0.095, 0.5, 6)
		_bx(k, xf, snow(), Vector3(-w * 0.5 - 0.3, 1.3, -d * 0.4 + 0.85), Vector3(0.62, 0.14, 2.0), Vector3.ZERO, 0.06)
	solid_rect(pos, w * 0.5 + 0.1, d * 0.5 + 0.1, yaw)
	view_boxes.append(_aabb(pos, w, d, y, h + 2.5, yaw))


func _aabb(pos: Vector2, w: float, d: float, y: float, h: float, yaw: float) -> AABB:
	# с запасом на свесы крыши и крыльцо
	var ex := absf(cos(yaw)) * w * 0.5 + absf(sin(yaw)) * d * 0.5 + 0.8
	var ez := absf(sin(yaw)) * w * 0.5 + absf(cos(yaw)) * d * 0.5 + 0.8
	return AABB(Vector3(pos.x - ex, y, pos.y - ez), Vector3(ex * 2.0, h, ez * 2.0))


func garage(pos: Vector2, yaw: float, color: String, y: float) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, y, pos.y))
	_bx(k, xf, concrete(), Vector3(0, -0.9, 0), Vector3(4.5, 2.0, 5.6))
	geo.add_lot(pos, 3.4, y)
	_bx(k, xf, wall(color), Vector3(0, 1.45, 0), Vector3(4.4, 2.7, 5.5))
	var turned := xf * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	_gable(k, turned, wall(color), 5.5, 4.4, 2.8, 1.1, dark())
	_bx(k, xf, trim(), Vector3(0, 1.25, 2.76), Vector3(3.2, 2.35, 0.06))
	for i in 7:
		_bx(k, xf, Mats.std("fj_gate", Color(0.45, 0.47, 0.5), 0.55, 0.4), Vector3(0, 0.3 + i * 0.3, 2.8), Vector3(2.95, 0.26, 0.04))
	_bx(k, xf, lit(1), Vector3(0, 2.62, 2.8), Vector3(0.34, 0.12, 0.08))
	solid_rect(pos, 2.3, 2.85, yaw)
	view_boxes.append(_aabb(pos, 4.4, 5.5, y, 4.0, yaw))


## Лодочный сарай у воды: просмолённые доски, широкие ворота, спуск.
func naust(pos: Vector2, yaw: float, color: String) -> void:
	var k := kit(pos.x, pos.y)
	var y := maxf(geo.ground(pos.x, pos.y), 0.7)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, y, pos.y))
	var w := rng.randf_range(4.2, 5.6)
	var d := rng.randf_range(6.0, 8.0)
	_bx(k, xf, concrete(), Vector3(0, -0.8, 0), Vector3(w + 0.1, 1.8, d + 0.1))
	_bx(k, xf, wall(color), Vector3(0, 1.3, 0), Vector3(w, 2.5, d))
	var turned := xf * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	_gable(k, turned, wall(color), d, w, 2.55, w * 0.42, dark())
	for s: int in [-1, 1]:
		_bx(k, xf, wall("white" if color == "red" else "red"), Vector3(s * 0.72, 1.05, d * 0.5 + 0.04), Vector3(1.36, 2.1, 0.07))
		for r: int in [-1, 1]:
			_bx(k, xf, trim(), Vector3(s * 0.72, 1.05, d * 0.5 + 0.09), Vector3(0.09, 2.3, 0.02), Vector3(0, 0, r * 0.57))
	_window(k, xf, 0, 0.0, 3.0, d * 0.5, 0.7, 0.55, rng.randf() < 0.3)
	for i in 8:
		_bx(k, xf, wood(), Vector3(0, -0.1 - i * 0.2, d * 0.5 + 0.5 + i * 0.6), Vector3(2.6, 0.08, 0.2))
	for s: int in [-1, 1]:
		_bx(k, xf, wood(), Vector3(s * 1.1, -0.95, d * 0.5 + 2.7), Vector3(0.14, 0.14, 5.1), Vector3(0.32, 0, 0))
	solid_rect(pos, w * 0.5, d * 0.5, yaw)
	view_boxes.append(_aabb(pos, w, d, y, 4.5, yaw))


## Рыбацкий домик на сваях над водой. Фасад (+Z) смотрит на море.
func rorbu(pos: Vector2, yaw: float, color: String, floor_y := 2.7) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, floor_y, pos.y))
	var w := rng.randf_range(5.4, 6.8)
	var d := rng.randf_range(7.0, 8.5)
	var mat := wall(color)
	var pile := Mats.worn("fj_pile", Color(0.1, 0.075, 0.055), 0.9, 0.0, 1.2)
	for ix in 4:
		for iz in 5:
			var p := Vector3(-w * 0.5 + 0.2 + ix * (w - 0.4) / 3.0, -2.9, -d * 0.5 + 0.2 + iz * (d + 1.3) / 4.0)
			k.cylinder(pile, xf * Transform3D(Basis.IDENTITY, p), 0.15, 5.6, 7)
		_bx(k, xf, pile, Vector3(-w * 0.5 + 0.2 + ix * (w - 0.4) / 3.0, -1.2, 0.6), Vector3(0.09, 0.14, d + 1.2), Vector3(0.0, 0, 0))
	_bx(k, xf, wood(), Vector3(0, -0.13, 0.85), Vector3(w + 0.9, 0.2, d + 1.9))
	_bx(k, xf, mat, Vector3(0, 1.4, 0), Vector3(w, 2.8, d))
	for sx: int in [-1, 1]:
		for sz: int in [-1, 1]:
			_bx(k, xf, trim(), Vector3(sx * w * 0.5, 1.4, sz * d * 0.5), Vector3(0.15, 2.8, 0.15))
	var turned := xf * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	var rise := w * 0.4
	_gable(k, turned, mat, d, w, 2.8, rise, Mats.std("fj_roof_r", Color(0.07, 0.07, 0.08), 0.6, 0.3))
	for u: float in [-w * 0.27, w * 0.27]:
		_window(k, xf, 0, u, 1.6, d * 0.5, 0.95, 1.05, rng.randf() < 0.6)
	_window(k, xf, 0, 0.0, 3.4, d * 0.5, 0.75, 0.7, rng.randf() < 0.4)
	for face: int in [1, 3]:
		for u: float in [-d * 0.22, d * 0.22]:
			_window(k, xf, face, u, 1.6, w * 0.5, 0.85, 0.95, rng.randf() < 0.35)
	_window(k, xf, 2, w * 0.2, 1.6, d * 0.5, 0.85, 0.95, true)
	_bx(k, xf, trim(), Vector3(-w * 0.2, 1.05, -d * 0.5 - 0.04), Vector3(1.0, 2.1, 0.07))
	_bx(k, xf, wall("white", true), Vector3(-w * 0.2, 1.02, -d * 0.5 - 0.08), Vector3(0.82, 1.96, 0.04))
	var rail_z := d * 0.5 + 1.7
	var x := -w * 0.5 - 0.35
	while x <= w * 0.5 + 0.4:
		_bx(k, xf, trim(), Vector3(x, 0.45, rail_z), Vector3(0.07, 0.95, 0.07))
		x += 0.85
	_bx(k, xf, trim(), Vector3(0, 0.93, rail_z), Vector3(w + 0.9, 0.08, 0.09))
	_bx(k, xf, snow(), Vector3(0, 1.0, rail_z), Vector3(w + 0.8, 0.08, 0.12), Vector3.ZERO, 0.03)
	lamps.append(xf * Vector3(0, 2.4, d * 0.5 + 1.0))
	_bx(k, xf, Mats.glow("fj_porch", Color(1.0, 0.72, 0.4), 3.0), Vector3(0, 2.3, d * 0.5 + 0.09), Vector3(0.18, 0.18, 0.1))
	solid_rect(pos, w * 0.5, d * 0.5, yaw)
	view_boxes.append(_aabb(pos, w, d, floor_y, 5.0, yaw))


func church(pos: Vector2, yaw: float, y: float) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, y, pos.y))
	var white := wall("white")
	_bx(k, xf, concrete(), Vector3(0, -0.9, 0), Vector3(9.3, 2.8, 17.3))
	geo.add_lot(pos, 11.0, y)
	_bx(k, xf, white, Vector3(0, 2.9, 0), Vector3(9.0, 4.8, 17.0))
	var turned := xf * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	var roof := Mats.std("fj_church_roof", Color(0.04, 0.045, 0.055), 0.45, 0.4)
	_gable(k, turned, white, 17.0, 9.0, 5.3, 4.6, roof)
	for face: int in [1, 3]:
		for u: float in [-5.6, -2.0, 1.6, 5.2]:
			_window(k, xf, face, u, 2.9, 4.5, 0.95, 2.2, true)
	# башня с высоким шпилем
	_bx(k, xf, white, Vector3(0, 6.0, 9.4), Vector3(4.0, 11.0, 4.0))
	for sx: int in [-1, 1]:
		for sz: int in [-1, 1]:
			_bx(k, xf, trim(), Vector3(sx * 2.0, 6.0, 9.4 + sz * 2.0), Vector3(0.2, 11.0, 0.2))
	_bx(k, xf, trim(), Vector3(0, 11.6, 9.4), Vector3(4.5, 0.25, 4.5))
	k.cylinder(roof, xf * Transform3D(Basis(Vector3.UP, PI * 0.25), Vector3(0, 15.6, 9.4)), 2.9, 7.8, 4, 0.05)
	k.cylinder(snow(), xf * Transform3D(Basis(Vector3.UP, PI * 0.25), Vector3(0, 11.95, 9.4)), 3.0, 0.4, 4, 2.55)
	_bx(k, xf, steel(), Vector3(0, 20.1, 9.4), Vector3(0.1, 1.4, 0.1))
	_bx(k, xf, steel(), Vector3(0, 20.35, 9.4), Vector3(0.7, 0.1, 0.1))
	for face in 4:
		var f := xf * Transform3D(Basis(Vector3.UP, face * PI * 0.5), Vector3(0, 0, 9.4))
		_bx(k, f, dark(), Vector3(0, 10.0, 2.02), Vector3(1.0, 1.5, 0.05))
		for i in 6:
			_bx(k, f, trim(), Vector3(0, 9.4 + i * 0.24, 2.07), Vector3(1.0, 0.07, 0.05))
	_bx(k, xf, trim(), Vector3(0, 1.75, 11.45), Vector3(2.3, 3.0, 0.1))
	_bx(k, xf, wall("tar"), Vector3(0, 1.65, 11.52), Vector3(1.95, 2.75, 0.07))
	_window(k, xf, 0, 0.0, 5.0, 11.4, 1.1, 1.2, true)
	for i in 3:
		_bx(k, xf, concrete(), Vector3(0, 0.4 - i * 0.2, 11.9 + i * 0.38), Vector3(3.4, 0.2, 0.42))
	lamps.append(xf * Vector3(0, 3.8, 13.0))
	solid_rect(pos, 4.6, 8.6, yaw)
	solid_rect(pos + Vector2(sin(yaw), cos(yaw)) * 9.4, 2.1, 2.1, yaw)
	view_boxes.append(_aabb(pos, 9.0, 19.0, y, 12.0, yaw))


## Большой производственный или торговый корпус.
func hall(pos: Vector2, yaw: float, w: float, d: float, color: String, y: float, title: String, shop := false) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, y, pos.y))
	var mat := wall(color, shop)
	geo.add_lot(pos, maxf(w, d) * 0.6, y)
	_bx(k, xf, concrete(), Vector3(0, -0.9, 0), Vector3(w + 0.2, 2.4, d + 0.2))
	_bx(k, xf, mat, Vector3(0, 2.4, 0), Vector3(w, 4.2, d))
	_gable(k, xf, mat, w, d, 4.5, d * 0.2, Mats.std("fj_roof_hall", Color(0.09, 0.11, 0.13), 0.5, 0.5))
	var front := d * 0.5
	if shop:
		var shine := Mats.glow("fj_shop", Color(0.92, 0.9, 0.72), 1.1)
		for i in int(w / 2.2) - 1:
			var u := -w * 0.5 + 1.7 + i * 2.2
			_bx(k, xf, trim(), Vector3(u, 1.65, front + 0.02), Vector3(2.05, 2.3, 0.05))
			_bx(k, xf, shine, Vector3(u, 1.65, front + 0.06), Vector3(1.9, 2.15, 0.02))
			for s in 3:
				_bx(k, xf, dark(), Vector3(u, 0.95 + s * 0.55, front + 0.075), Vector3(1.8, 0.05, 0.01))
		_bx(k, xf, Mats.glow("fj_sign_green", Color(0.04, 0.55, 0.25), 1.3), Vector3(0, 3.55, front + 0.08), Vector3(w * 0.7, 0.85, 0.1))
		lamps.append(xf * Vector3(0, 2.8, front + 2.0))
	else:
		for i in 3:
			var u := -w * 0.3 + i * w * 0.3
			_bx(k, xf, trim(), Vector3(u, 1.75, front + 0.02), Vector3(3.0, 3.0, 0.06))
			for s in 9:
				_bx(k, xf, Mats.std("fj_dockdoor", Color(0.2, 0.3, 0.38), 0.5, 0.5), Vector3(u, 0.5 + s * 0.32, front + 0.06), Vector3(2.75, 0.28, 0.04))
			for s: int in [-1, 1]:
				_bx(k, xf, Mats.std("fj_yellow", Color(0.85, 0.6, 0.05), 0.6), Vector3(u + s * 1.62, 0.6, front + 0.28), Vector3(0.16, 1.2, 0.16))
			_bx(k, xf, Mats.glow("fj_flood", Color(0.86, 0.92, 1.0), 3.0), Vector3(u, 3.65, front + 0.18), Vector3(0.5, 0.14, 0.24))
			lamps.append(xf * Vector3(u, 3.7, front + 1.2))
		for face: int in [1, 3]:
			for u: float in [-d * 0.25, d * 0.2]:
				_window(k, xf, face, u, 2.3, w * 0.5, 1.2, 1.0, rng.randf() < 0.5)
	for i in int(w / 2.4):
		_window(k, xf, 2, -w * 0.5 + 1.4 + i * 2.4, 2.4, d * 0.5, 1.1, 1.1, rng.randf() < 0.4)
	_label(title, xf * Vector3(0, 3.55 if shop else 4.05, front + 0.16), 110 if shop else 96, Color(1, 1, 0.94), yaw)
	solid_rect(pos, w * 0.5 + 0.1, d * 0.5 + 0.1, yaw)
	view_boxes.append(_aabb(pos, w, d, y, 6.5, yaw))


func _label(text: String, at: Vector3, size: int, color: Color, yaw: float, pixel := 0.0065) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = pixel
	l.modulate = color
	l.outline_size = 0
	l.position = at
	l.rotation.y = yaw
	l.visibility_range_end = 160.0
	parent.add_child(l)


func street_lamp(p: Vector2, toward: Vector2, y: float, collide := true) -> void:
	var k := kit(p.x, p.y)
	var base := Vector3(p.x, y - 0.6, p.y)
	var out := Vector3(toward.x, 0, toward.y).normalized()
	k.cylinder(steel(), Transform3D(Basis.IDENTITY, base + Vector3(0, 3.1, 0)), 0.11, 6.2, 8, 0.07)
	k.rod(steel(), base + Vector3(0, 6.15, 0), base + Vector3(0, 6.55, 0) + out * 1.1, 0.045, 6)
	var head := base + Vector3(0, 6.55, 0) + out * 1.35
	k.box(dark(), Transform3D(Basis.looking_at(out, Vector3.UP), head), Vector3(0.3, 0.15, 0.6), 0.04)
	k.box(Mats.glow("fj_lamp", Color(1.0, 0.77, 0.45), 4.0), Transform3D(Basis.looking_at(out, Vector3.UP), head - Vector3(0, 0.09, 0)), Vector3(0.22, 0.05, 0.4))
	lamps.append(head - Vector3(0, 0.3, 0))
	if collide:
		circles.append(Vector3(p.x, p.y, 0.14))


## Сушилка для трески: козлы с жердями.
func fish_rack(pos: Vector2, yaw: float, bays: int, y: float) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, y, pos.y))
	var pole := Mats.worn("fj_pole", Color(0.3, 0.25, 0.2), 0.95, 0.0, 1.4)
	var fish := Mats.std("fj_fish", Color(0.42, 0.34, 0.2), 0.8)
	for i in bays + 1:
		var x := (i - bays * 0.5) * 2.6
		for s: int in [-1, 1]:
			k.rod(pole, xf * Vector3(x, -0.6, s * 1.8), xf * Vector3(x, 3.7, s * 0.25), 0.08, 6)
		k.rod(pole, xf * Vector3(x, 2.2, -0.85), xf * Vector3(x, 2.2, 0.85), 0.05, 5)
		circles.append(Vector3((xf * Vector3(x, 0, 1.4)).x, (xf * Vector3(x, 0, 1.4)).z, 0.3))
		circles.append(Vector3((xf * Vector3(x, 0, -1.4)).x, (xf * Vector3(x, 0, -1.4)).z, 0.3))
	var len := bays * 2.6 + 0.5
	for z: float in [-0.85, -0.3, 0.3, 0.85]:
		var h := 2.25 if absf(z) > 0.5 else 3.5
		k.rod(pole, xf * Vector3(-len * 0.5, h, z), xf * Vector3(len * 0.5, h, z), 0.05, 5)
		var x := -len * 0.5 + 0.2
		while x < len * 0.5:
			var l := rng.randf_range(0.45, 0.68)
			_bx(k, xf, fish, Vector3(x, h - l * 0.5, z + rng.randf_range(-0.03, 0.03)), Vector3(0.1, l, 0.04), Vector3(0, rng.randf() * 3.0, rng.randf_range(-0.07, 0.07)))
			x += rng.randf_range(0.14, 0.3)
		k.rod(snow(), xf * Vector3(-len * 0.5, h + 0.07, z), xf * Vector3(len * 0.5, h + 0.07, z), 0.05, 5)


## Рыболовный катер (шарк).
func boat(pos: Vector2, yaw: float, hull: String, length: float) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, 0.0, pos.y))
	var w := length * 0.3
	var mat := wall(hull, true)
	var stations: Array = []
	for i in 9:
		var t := i / 8.0
		var z := (t - 0.5) * length
		var beam := w * 0.5 * (1.0 - pow(maxf(0.0, t - 0.45) / 0.55, 2.2)) * (0.86 + 0.14 * smoothstep(0.0, 0.3, t))
		var sheer := 1.05 + pow(maxf(0.0, t - 0.4), 2.0) * 1.9
		stations.append([z, maxf(beam, 0.04), sheer])
	for i in 8:
		var a: Array = stations[i]
		var b: Array = stations[i + 1]
		for s: int in [-1, 1]:
			var at := xf * Vector3(s * a[1], a[2], a[0])
			var bt := xf * Vector3(s * b[1], b[2], b[0])
			var am := xf * Vector3(s * a[1] * 0.92, 0.25, a[0])
			var bm := xf * Vector3(s * b[1] * 0.92, 0.25, b[0])
			var ak := xf * Vector3(s * a[1] * 0.3, -0.45, a[0])
			var bk := xf * Vector3(s * b[1] * 0.3, -0.45, b[0])
			var out := xf.basis * Vector3(s, 0, 0)
			k.flat(mat, [at, bt, bm, am], out)
			k.flat(dark(), [am, bm, bk, ak], out)
			k.rod(trim(), at, bt, 0.06, 5)
		k.flat(wood(), [xf * Vector3(-a[1], a[2] - 0.22, a[0]), xf * Vector3(a[1], a[2] - 0.22, a[0]),
			xf * Vector3(b[1], b[2] - 0.22, b[0]), xf * Vector3(-b[1], b[2] - 0.22, b[0])], Vector3.UP)
	var st: Array = stations[0]
	k.flat(mat, [xf * Vector3(-st[1], st[2], st[0]), xf * Vector3(st[1], st[2], st[0]), xf * Vector3(st[1] * 0.3, -0.45, st[0]), xf * Vector3(-st[1] * 0.3, -0.45, st[0])], xf.basis * Vector3(0, 0, -1))
	var cab := -length * 0.18
	_bx(k, xf, wall("white", true), Vector3(0, 1.75, cab), Vector3(w * 0.62, 1.7, length * 0.24), Vector3.ZERO, 0.08)
	_bx(k, xf, pane(), Vector3(0, 2.15, cab), Vector3(w * 0.64, 0.6, length * 0.2))
	_bx(k, xf, lit(0), Vector3(0, 2.15, cab), Vector3(w * 0.645, 0.42, length * 0.08))
	_bx(k, xf, snow(), Vector3(0, 2.68, cab), Vector3(w * 0.7, 0.16, length * 0.27), Vector3.ZERO, 0.06)
	k.rod(steel(), xf * Vector3(0, 2.6, cab), xf * Vector3(0, 5.3, cab), 0.05, 6)
	k.rod(steel(), xf * Vector3(0, 5.0, cab), xf * Vector3(0, 1.6, length * 0.46), 0.012, 4)
	k.rod(wood(), xf * Vector3(0, 0.9, length * 0.18), xf * Vector3(0, 3.6, length * 0.18), 0.07, 6)
	_bx(k, xf, Mats.glow("fj_mast", Color(1.0, 0.95, 0.85), 3.0), Vector3(0, 5.35, cab), Vector3(0.14, 0.14, 0.14))
	for i in 4:
		var p := xf * Vector3(w * 0.5, 0.65, -length * 0.3 + i * length * 0.18)
		k.cylinder(Mats.std("fj_fender", Color(0.75, 0.2, 0.05), 0.5), Transform3D(Basis.IDENTITY, p), 0.16, 0.45, 8)


## Причал: бетонная плита, шпунтовая стенка, отбойники, тумбы, кран и огни.
func quay() -> void:
	var k := kit(0, 130)
	var q: Rect2 = Geo.QUAY
	var z := q.end.y
	var x := q.position.x
	var rust := Mats.worn("fj_sheet", Color(0.16, 0.085, 0.055), 0.75, 0.45, 0.8)
	while x < q.end.x:
		k.bx(rust, Vector3(x + 0.35, 0.9, z + (0.1 if int(x * 1.45) % 2 == 0 else 0.24)), Vector3(0.62, 5.0, 0.3))
		x += 0.7
	k.bx(concrete(), Vector3(q.get_center().x, 3.33, z - 0.1), Vector3(q.size.x + 0.6, 0.45, 0.85), 0.08)
	for side: float in [q.position.x - 0.15, q.end.x + 0.15]:
		k.bx(concrete(), Vector3(side, 0.9, (z + 126.0) * 0.5), Vector3(0.6, 5.1, z - 126.0 + 0.5), 0.05)
	x = q.position.x + 2.0
	while x < q.end.x:
		# деревянный брус-отбойник по кромке, швартовная тумба и покрышка
		k.cylinder(Mats.std("fj_bollard", Color(0.05, 0.05, 0.055), 0.45, 0.7), Transform3D(Basis.IDENTITY, Vector3(x, 3.82, z - 0.45)), 0.17, 0.55, 12, 0.2)
		k.cylinder(snow(), Transform3D(Basis.IDENTITY, Vector3(x, 4.14, z - 0.45)), 0.2, 0.1, 10, 0.06)
		circles.append(Vector3(x, z - 0.45, 0.22))
		for s in 14:
			var a := TAU * s / 14.0
			var b := TAU * (s + 1) / 14.0
			k.rod(Mats.rubber(), Vector3(x + 3.0 + cos(a) * 0.48, 1.7 + sin(a) * 0.48, z + 0.5), Vector3(x + 3.0 + cos(b) * 0.48, 1.7 + sin(b) * 0.48, z + 0.5), 0.17, 6)
		x += 8.0
	for i in 2:
		var p := Vector2(q.position.x + 1.4 + i * (q.size.x - 2.8), z - 2.2)
		street_lamp(p, Vector2(1 if i == 0 else -1, -0.4), 3.5 + 0.6)
	# кран-укосина
	var crane := Vector3(38.0, 3.5, 131.6)
	var yellow := Mats.worn("fj_crane", Color(0.85, 0.52, 0.04), 0.55, 0.3, 0.7)
	k.cylinder(yellow, Transform3D(Basis.IDENTITY, crane + Vector3(0, 1.9, 0)), 0.3, 3.8, 10, 0.22)
	k.rod(yellow, crane + Vector3(0, 3.7, 0), crane + Vector3(-1.5, 6.2, 4.0), 0.16, 8)
	k.rod(yellow, crane + Vector3(0, 2.2, 0), crane + Vector3(-0.8, 5.0, 2.1), 0.08, 6)
	k.rod(dark(), crane + Vector3(-1.5, 6.2, 4.0), crane + Vector3(-1.5, 2.0, 4.0), 0.015, 4)
	k.bx(yellow, crane + Vector3(-1.5, 1.85, 4.0), Vector3(0.3, 0.35, 0.3), 0.06)
	circles.append(Vector3(crane.x, crane.z, 0.55))


## Ящики, поддоны и топливный бак на причале.
func quay_props() -> void:
	var k := kit(0, 115)
	var crate := [Mats.std("fj_crate_b", Color(0.05, 0.22, 0.5), 0.55), Mats.std("fj_crate_o", Color(0.75, 0.28, 0.04), 0.55), Mats.std("fj_crate_g", Color(0.55, 0.57, 0.6), 0.55)]
	for stack: Array in [[-33.0, 99.6, 3], [-30.8, 99.7, 2], [44.0, 100.0, 3], [46.3, 100.4, 2], [-38.5, 128.0, 2], [28.0, 129.5, 3]]:
		var x: float = stack[0]
		var z: float = stack[1]
		for i in int(stack[2]):
			var m: Material = crate[rng.randi() % 3]
			var yaw := rng.randf_range(-0.1, 0.1)
			k.bx(m, Vector3(x, 3.9 + i * 0.74, z), Vector3(1.2, 0.68, 1.0), 0.05, Vector3(0, yaw, 0))
			k.bx(dark(), Vector3(x, 4.17 + i * 0.74, z), Vector3(1.24, 0.07, 1.04), 0.0, Vector3(0, yaw, 0))
		k.bx(snow(), Vector3(x, 3.58 + int(stack[2]) * 0.74, z), Vector3(1.1, 0.14, 0.92), 0.06)
		solid_rect(Vector2(x, z), 0.65, 0.55, 0.0)
	var tank := Vector3(-37.5, 4.7, 108.0)
	k.cylinder(Mats.worn("fj_tank", Color(0.72, 0.74, 0.76), 0.5, 0.5, 0.7), Transform3D(Basis(Vector3.RIGHT, PI * 0.5), tank), 1.0, 4.2, 18)
	for s: int in [-1, 1]:
		k.bx(steel(), tank + Vector3(0, -0.95, s * 1.4), Vector3(1.6, 0.5, 0.2), 0.02)
	k.bx(snow(), tank + Vector3(0, 1.0, 0), Vector3(0.9, 0.16, 3.9), 0.07)
	solid_rect(Vector2(tank.x, tank.z), 1.1, 2.2, 0.0)
	_label("DIESEL", tank + Vector3(1.02, 0.0, 0), 90, Color(0.7, 0.05, 0.02), PI * 0.5)


func bus_shelter(pos: Vector2, y: float) -> void:
	var k := kit(pos.x, pos.y)
	var xf := Transform3D(Basis.IDENTITY, Vector3(pos.x, y, pos.y))
	var glass := Mats.glass("fj_shelter_glass", Color(0.35, 0.55, 0.65, 0.3))
	_bx(k, xf, glass, Vector3(0, 1.25, -0.75), Vector3(3.5, 2.0, 0.04))
	for s: int in [-1, 1]:
		_bx(k, xf, glass, Vector3(s * 1.78, 1.25, -0.1), Vector3(0.04, 2.0, 1.3))
		for zz: float in [-0.78, 0.58]:
			_bx(k, xf, dark(), Vector3(s * 1.8, 1.2, zz), Vector3(0.09, 2.5, 0.09))
			circles.append(Vector3(pos.x + s * 1.8, pos.y + zz, 0.12))
	_bx(k, xf, wall("red"), Vector3(0, 2.52, -0.05), Vector3(3.95, 0.18, 1.75))
	_bx(k, xf, snow(), Vector3(0, 2.73, -0.05), Vector3(3.85, 0.26, 1.65), Vector3.ZERO, 0.1)
	_bx(k, xf, wood(), Vector3(0, 0.55, -0.5), Vector3(2.8, 0.08, 0.42))
	_bx(k, xf, Mats.glow("fj_shelter_lamp", Color(0.85, 0.93, 1.0), 2.5), Vector3(0, 2.4, -0.3), Vector3(1.0, 0.06, 0.14))
	lamps.append(Vector3(pos.x, y + 2.2, pos.y + 0.2))
	for i in 9:
		circles.append(Vector3(pos.x - 1.8 + i * 0.45, pos.y - 0.75, 0.1))
	footprints.append([pos + Vector2(0, -0.75), 1.85, 0.1, 0.0])
	# столб остановки
	k.cylinder(steel(), Transform3D(Basis.IDENTITY, Vector3(pos.x + 3.2, y + 1.4, pos.y + 0.9)), 0.05, 2.8, 8)
	_bx(k, xf, Mats.std("fj_busblue", Color(0.03, 0.22, 0.6), 0.5), Vector3(3.2, 2.65, 0.9), Vector3(0.7, 0.7, 0.05))
	_label("BUSS\nNordvik", Vector3(pos.x + 3.2, y + 2.65, pos.y + 0.94), 40, Color.WHITE, 0.0, 0.005)
	circles.append(Vector3(pos.x + 3.2, pos.y + 0.9, 0.1))


## Дорожный знак с норвежской надписью. kind: 0 синий указатель, 1 белый «населённый пункт», 2 жёлтый.
func road_sign(p: Vector2, facing: Vector2, text: String, y: float, kind := 0) -> void:
	var k := kit(p.x, p.y)
	var yaw := atan2(facing.x, facing.y)
	var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, y, p.y))
	var width := maxf(1.2, text.length() * 0.17 + 0.4)
	for s: int in [-1, 1]:
		_bx(k, xf, steel(), Vector3(s * width * 0.35, 1.0, -0.05), Vector3(0.07, 2.6, 0.07))
	var back: Material = [Mats.glow("fj_sign_blue", Color(0.02, 0.16, 0.5), 0.45), Mats.glow("fj_sign_white", Color(0.75, 0.78, 0.8), 0.35),
		Mats.glow("fj_sign_yellow", Color(0.9, 0.62, 0.02), 0.45)][kind]
	_bx(k, xf, back, Vector3(0, 2.2, 0), Vector3(width, 0.62, 0.05))
	_label(text, xf * Vector3(0, 2.2, 0.032), 64, Color.WHITE if kind == 0 else Color(0.03, 0.03, 0.04), yaw, 0.0047)
	circles.append(Vector3(p.x, p.y, 0.2))


## Чёрно-жёлтые шевроны на внешней стороне виража.
func chevron(p: Vector2, facing: Vector2, flip: bool, y: float) -> void:
	var k := kit(p.x, p.y)
	var xf := Transform3D(Basis(Vector3.UP, atan2(facing.x, facing.y)), Vector3(p.x, y, p.y))
	_bx(k, xf, steel(), Vector3(0, 0.6, -0.06), Vector3(0.07, 1.6, 0.07))
	_bx(k, xf, Mats.std("fj_chev_bg", Color(0.02, 0.02, 0.025), 0.6), Vector3(0, 1.45, 0), Vector3(0.75, 0.75, 0.04))
	var yellow := Mats.glow("fj_chev", Color(1.0, 0.72, 0.0), 0.8)
	var s := -1.0 if flip else 1.0
	for r: int in [-1, 1]:
		_bx(k, xf, yellow, Vector3(0, 1.45 + r * 0.17, 0.03), Vector3(0.16, 0.5, 0.02), Vector3(0, 0, r * s * 0.75))


func power_line(points: Array) -> void:
	var prev: Array = []
	for i in points.size():
		var p: Vector3 = points[i]
		var k := kit(p.x, p.z)
		var pole := Mats.worn("fj_powerpole", Color(0.16, 0.1, 0.065), 0.95, 0.0, 1.0)
		k.cylinder(pole, Transform3D(Basis.IDENTITY, p + Vector3(0, 3.8, 0)), 0.16, 9.0, 8, 0.1)
		var next: Vector3 = points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]
		var side := Vector3(-next.z, 0, next.x).normalized()
		k.rod(pole, p + Vector3(0, 8.0, 0) - side * 0.8, p + Vector3(0, 8.0, 0) + side * 0.8, 0.055, 5)
		var tops: Array = [p + Vector3(0, 8.1, 0) - side * 0.72, p + Vector3(0, 8.45, 0), p + Vector3(0, 8.1, 0) + side * 0.72]
		if not prev.is_empty():
			var wire := Mats.std("fj_wire", Color(0.015, 0.015, 0.018), 0.6)
			var wires := Kit.new()
			for w in 3:
				var a: Vector3 = prev[w]
				var b: Vector3 = tops[w]
				var last := a
				for s in range(1, 7):
					var t := s / 6.0
					var q := a.lerp(b, t) - Vector3(0, sin(t * PI) * 0.55, 0)
					wires.rod(wire, last, q, 0.014, 3)
					last = q
			wires.instance(parent).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		prev = tops
		circles.append(Vector3(p.x, p.z, 0.2))
