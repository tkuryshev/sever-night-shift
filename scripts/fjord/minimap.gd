extends Control
## Навигатор: берег, дороги, зоны задания и машина. M - вся карта.

const Geo = preload("res://scripts/fjord/geo.gd")

var shift: Node
var overview := false
var _timer := 0.0
var _spots := PackedVector2Array()
var _center := Vector2.ZERO
var _scale := 1.6


func _init() -> void:
	custom_minimum_size = Vector2(340, 300)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func refresh(current: Node, dt: float) -> void:
	shift = current
	_timer -= dt
	if _timer > 0.0:
		return
	_timer = 0.15
	_spots = shift.dirty_spots()
	queue_redraw()


func _to(p: Vector2) -> Vector2:
	return size * 0.5 + (p - _center) * _scale


func _draw() -> void:
	if shift == null or not is_instance_valid(shift):
		return
	var geo: Geo = shift.geo
	var car: Vector2 = shift.loader.hinge()
	_center = Vector2(-60, -200) if overview else car
	_scale = 0.33 if overview else 1.7
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.13, 0.17, 0.24, 0.92))
	var sea := PackedVector2Array()
	for p: Vector2 in Geo.COAST:
		sea.append(_to(p))
	sea.append(_to(Vector2(900, 900)))
	sea.append(_to(Vector2(-900, 900)))
	draw_colored_polygon(sea, Color(0.04, 0.09, 0.16))
	for pad: Array in Geo.PADS:
		var rect: Rect2 = pad[0]
		draw_rect(Rect2(_to(rect.position), rect.size * _scale), Color(0.45, 0.5, 0.6))
	for r in geo.roads.size():
		var pts: PackedVector3Array = geo.roads[r]["p"]
		var line := PackedVector2Array()
		for i in range(0, pts.size(), 4):
			line.append(_to(Vector2(pts[i].x, pts[i].z)))
		draw_polyline(line, Color(0.62, 0.68, 0.78), maxf(2.0, float(geo.roads[r]["half"]) * 2.0 * _scale))
	for z: Array in shift.contract["zones"]:
		var shape: Variant = z[1]
		if shape is Rect2:
			draw_rect(Rect2(_to(shape.position), shape.size * _scale), Color(1.0, 0.68, 0.12, 0.55))
		else:
			var line := PackedVector2Array()
			var s: float = shape["s0"]
			while s < shape["s1"]:
				line.append(_to(geo.at(shape["road"], s, (shape["lat0"] + shape["lat1"]) * 0.5)))
				s += 4.0
			line.append(_to(geo.at(shape["road"], shape["s1"], (shape["lat0"] + shape["lat1"]) * 0.5)))
			draw_polyline(line, Color(1.0, 0.68, 0.12, 0.6), maxf(3.0, (shape["lat1"] - shape["lat0"]) * _scale))
	for p in _spots:
		draw_circle(_to(p), maxf(2.0, 1.6 * _scale), Color(1.0, 0.35, 0.15, 0.95))
	var back: Rect2 = shift.return_rect
	draw_rect(Rect2(_to(back.position), back.size * _scale), Color(0.2, 1.0, 0.45, 0.8), false, 2.0)
	var f := Vector2(-sin(shift.loader.heading), -cos(shift.loader.heading))
	var at := _to(car)
	draw_colored_polygon(PackedVector2Array([at + f * 11.0, at - f * 7.0 + f.orthogonal() * 7.0, at - f * 7.0 - f.orthogonal() * 7.0]), Color.WHITE)
	var font := get_theme_default_font()
	draw_string(font, Vector2(10, 20), "С ↑  ·  M - вся карта", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1, 0.75))
	draw_string(font, Vector2(10, size.y - 10), "высота %d м  ·  уклон %+d %%" % [int(round(geo.drive_height(car.x, car.y))), int(round(shift.loader.grade * 100.0))],
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 0.8, 0.35))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1.0, 0.68, 0.12, 0.6), false, 2.0)
