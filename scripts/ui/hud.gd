extends Control
## Приборный блок, цель, справка и диагностика F3.

const UI = preload("res://scripts/ui/ui_kit.gd")
const Shift = preload("res://scripts/game/shift.gd")
const Bench = preload("res://scripts/sim/bench.gd")
const Minimap = preload("res://scripts/fjord/minimap.gd")

var _objective: Label
var _progress: ProgressBar
var _progress_text: Label
var _speed: Label
var _info: Label
var _load: ProgressBar
var _message: Label
var _help: Control
var _routes: Label
var _sensor: Label
var _diag_panel: Control
var _diag: Label
var _message_time := 0.0
var _diag_timer := 0.0
var diagnostics := false
var minimap: Minimap


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := UI.panel(self, Control.PRESET_TOP_LEFT)
	top.add_child(UI.label("ТЕКУЩАЯ ЦЕЛЬ", 17, UI.AMBER))
	_objective = UI.label("", 25)
	top.add_child(_objective)
	_progress = _bar(430)
	top.add_child(_progress)
	_progress_text = UI.label("", 20, UI.MUTED)
	top.add_child(_progress_text)
	_routes = UI.label("", 19)
	top.add_child(_routes)
	var bottom := UI.panel(self, Control.PRESET_BOTTOM_LEFT)
	_speed = UI.label("", 44)
	bottom.add_child(_speed)
	_info = UI.label("", 22, UI.MUTED)
	bottom.add_child(_info)
	_sensor = UI.label("", 22, UI.AMBER)
	bottom.add_child(_sensor)
	bottom.add_child(UI.label("НАГРУЗКА", 17, UI.AMBER))
	_load = _bar(330)
	bottom.add_child(_load)
	var help := UI.panel(self, Control.PRESET_BOTTOM_RIGHT)
	_help = help.get_parent()
	help.add_child(UI.label("УПРАВЛЕНИЕ  (H - скрыть)", 17, UI.AMBER))
	help.add_child(UI.label("W / S  ход, тормоз, задний\nA / D  руль     Q / E  угол отвала\nПробел  отвал вверх / вниз\nZ / X  высота точно\nC камера · мышь с кнопкой - обзор\nF фары · B маяк · V зоны\nR вытащить технику · Esc пауза\nF3 диагностика · F4 активный снег\nF9 записать рывок в файл\nM вся карта (Нордвик)\nРотор: Q/E жёлоб, T/G дальность\nГрузовик: K круиз", 20))
	var diag := UI.panel(self, Control.PRESET_TOP_RIGHT)
	_diag_panel = diag.get_parent()
	_diag = UI.label("", 19)
	diag.add_child(_diag)
	_diag_panel.visible = false
	minimap = Minimap.new()
	add_child(minimap)
	minimap.anchor_left = 1.0
	minimap.anchor_right = 1.0
	minimap.offset_left = -364.0
	minimap.offset_right = -24.0
	minimap.offset_top = 24.0
	minimap.offset_bottom = 324.0
	minimap.visible = false
	_message = UI.label("", 30, UI.AMBER)
	_message.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_message.position.y = 200
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.add_theme_color_override("font_outline_color", Color.BLACK)
	_message.add_theme_constant_override("outline_size", 8)
	add_child(_message)


func _bar(width: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(width, 12)
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.step = 0.0
	bar.add_theme_stylebox_override("background", UI.style(Color(0.15, 0.18, 0.23), Color(0, 0, 0, 0), 0))
	bar.add_theme_stylebox_override("fill", UI.style(UI.AMBER, Color(0, 0, 0, 0), 0))
	return bar


func toggle_help() -> void:
	_help.visible = not _help.visible


func toggle_diagnostics() -> void:
	diagnostics = not diagnostics
	_diag_panel.visible = diagnostics
	_diag_timer = 0.0


func set_clearance(distance: float, direction: float) -> void:
	var where := "впереди" if direction > 0.0 else "сзади"
	_sensor.text = "До препятствия %s: %.1f м" % [where, distance] if distance < 2.45 else "%s свободно" % where.capitalize()
	_sensor.add_theme_color_override("font_color", Color(1.0, 0.35, 0.25) if distance < 0.7 else (UI.AMBER if distance < 2.45 else UI.MUTED))


func flash(text: String, seconds := 2.5) -> void:
	_message.text = text
	_message_time = seconds


func update(shift: Shift, dt: float) -> void:
	_message_time -= dt
	_message.visible = _message_time > 0.0
	var l := shift.loader
	_objective.text = shift.objective()
	minimap.visible = shift.has_method("dirty_spots")
	_diag_panel.position.y = 350.0 if minimap.visible else 24.0
	if minimap.visible:
		minimap.refresh(shift, dt)
	var p := shift.progress()
	_progress.value = p
	var minutes := int(shift.elapsed) / 60
	_progress_text.text = "Расчищено %d%% (нужно %d%%)  ·  %02d:%02d" % [int(p * 100.0), int(Shift.FINISH_PROGRESS * 100.0), minutes, int(shift.elapsed) % 60]
	_speed.text = "%.1f км/ч" % (absf(l.speed) * 3.6)
	var gear := "стоп"
	if l.speed > 0.05:
		gear = "вперёд"
	elif l.speed < -0.05:
		gear = "назад"
	var blade_state := "поднят" if l.blade_height > 0.2 else ("опущен" if l.blade_height < 0.06 else "приподнят")
	var side := "прямо"
	if absf(l.blade_angle) > 0.01:
		side = "сход %s" % ("влево" if l.blade_angle > 0 else "вправо")
	if l.is_rotor():
		side = "жёлоб %+.0f° на %.1f м" % [rad_to_deg(l.chute_angle), l.chute_range]
	var lines := PackedStringArray(["ПРОЕЗДЫ (влияют на оплату):"])
	for i in shift.route_open.size():
		lines.append(("✔ " if shift.route_open[i] else "✘ ") + shift.contract["routes"][i][0] + ("" if shift.route_open[i] else " - закрыт"))
	for i in shift.keep_added.size():
		if shift.keep_added[i] > 120.0:
			lines.append("! %s: +%d кг снега" % [shift.contract["keep"][i][0], int(shift.keep_added[i])])
	_routes.text = "\n".join(lines)
	var tool_line := side if l.is_rotor() else "%+.0f° (%s)" % [rad_to_deg(l.blade_angle), side]
	_info.text = "%s\nХод: %s  ·  камера: %s\nОтвал: %s\nКромка: %.0f см (%s)%s" % [l.spec["name"], gear, shift.rig.NAMES[shift.rig.mode],
		tool_line, l.blade_height * 100.0, blade_state, ("\nПРОБУКСОВКА - сдайте назад по своей колее" if l.slipping > 0.1 else "") + ("\nКолёса на куче: %d см" % int(maxf(l.axle_lift(true), l.axle_lift(false)) * 100.0) if maxf(l.axle_lift(true), l.axle_lift(false)) > 0.15 else "")]
	if l.spec.get("truck", false):
		_info.text += "\n%s · %d об/мин%s%s\nВыброс: %s" % ["R" if l.gear < 0 else "D%d" % (l.gear + 1), int(l.engine_rpm),
			" · круиз %d" % l.cruise_kmh if l.cruise_kmh > 0.0 else "", " · ретардер" if l.retarder > 0.05 and absf(l.speed) > 1.0 else "",
			"%.1f т/с" % (l.cast_rate / 1000.0) if l.cast_rate > 80.0 else ("нет (нужна скорость и угол)" if l.blade_height < 0.14 else "отвал поднят")]
	_load.value = l.load_ratio
	_diag_timer -= dt
	if diagnostics and _diag_timer <= 0.0:
		_diag_timer = 0.4
		var sim := shift.sim
		var total := sim.total_mass()
		var active := sim.active_mass()
		_diag.text = "FPS %d\nСнег: %.2f мс (ср. %.2f / p95 %.2f)\nАктивных ячеек: %d  (обработано %d)\nМасса всего: %.1f кг\n  покой %.1f · активные %.1f · в пути 0\nДрейф массы: %.6f%%\nНагрузка отвала: %.0f Н · клин %.0f кг\nПоток: %.0f кг/с\nОбновление текстур: %.2f мс\nОграничения: %d · заторы: %d\nDraw calls: %d · примитивы: %d тыс." % [
			Engine.get_frames_per_second(), shift.last_snow_ms, Bench.mean(shift.snow_ms), Bench.percentile(shift.snow_ms, 0.95),
			sim.active_count(), sim.processed_cells, total, total - active, active, (total - sim.initial_mass) / sim.initial_mass * 100.0,
			sim.force_on_blade().length(), sim.berm_mass, sim.flow_rate, shift.view.last_update_ms, sim.clamp_count, sim.blocked_events,
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)) / 1000] \
			+ "\nF9 - записать журнал кадров"
