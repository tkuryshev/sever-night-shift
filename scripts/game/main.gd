extends Node
## Приложение: меню, смена, пауза, настройки, отчёт, стенд и автопроезд.

const Shift = preload("res://scripts/game/shift.gd")
const FjordShift = preload("res://scripts/fjord/fjord_shift.gd")
const Contracts = preload("res://scripts/game/contracts.gd")
const GameAudio = preload("res://scripts/game/audio.gd")
const Loader = preload("res://scripts/vehicle/loader.gd")
const Hud = preload("res://scripts/ui/hud.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const Bench = preload("res://scripts/sim/bench.gd")
const BenchView = preload("res://scripts/game/bench_view.gd")
const Specs = preload("res://scripts/vehicle/specs.gd")
const HitchLog = preload("res://scripts/core/hitch_log.gd")

enum State { MENU, PLAY, PAUSE, RESULT, BENCH }

const SAVE_PATH := "user://shift.save"
const SETTINGS_PATH := "user://settings.cfg"
const PROGRESS_PATH := "user://progress.cfg"
const RESOLUTIONS := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]
# [секунды, газ, руль, угол отвала °, отвал опущен]
const AUTODRIVE := [[1.5, 0.0, 0.0, 0.0, true], [6.0, 1.0, 0.0, 0.0, true], [4.0, -1.0, 0.0, 20.0, false],
	[6.0, 1.0, 0.25, 25.0, true], [4.0, -1.0, -0.6, 0.0, false], [7.0, 1.0, -0.35, -30.0, true],
	[4.0, -1.0, 0.4, -30.0, true], [5.0, 1.0, 0.1, 30.0, true]]

var state: State = State.MENU
var shift: Shift
var audio: GameAudio
var hud: Hud
var bench_view: BenchView
var ui_root: Control
var screen: Control
var settings := {"volume": 0.7, "mouse": 1.0, "resolution": 0, "fullscreen": false, "shadows": true, "quality": 1}
var input_override := {}        # используется тестами
var autodrive_time := -1.0
var autodrive_samples := PackedFloat64Array()
var quit_after_autodrive := false
var _menu_time := 0.0
var _autosave := 0.0
var _screen_back: Callable
var _debug_cells: MultiMeshInstance3D
var _debug_timer := 0.0
var vehicle_id := "loader"       # выбранная в гараже машина
var hitches := HitchLog.new()
var _save_thread: Thread
var _last_usec := 0
var _sense_timer := 0.0
var _garage_index := 0
var _garage_open := false
var _garage_dragged := false


func _ready() -> void:
	get_tree().auto_accept_quit = false
	_load_settings()
	audio = GameAudio.new()
	add_child(audio)
	var layer := CanvasLayer.new()
	add_child(layer)
	ui_root = Control.new()
	ui_root.theme = UI.theme()
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui_root)
	ui_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud = Hud.new()
	ui_root.add_child(hud)
	apply_settings()
	show_menu()
	if "--autodrive" in OS.get_cmdline_user_args():
		quit_after_autodrive = true
		start_autodrive()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if state == State.PLAY and autodrive_time < 0.0 and input_override.is_empty():
			pause()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		quit_game()


# ------------------------------------------------------------ Жизненный цикл смены

func _clear_world() -> void:
	audio.silence()
	autodrive_time = -1.0
	_debug_cells = null
	if shift != null:
		remove_child(shift)
		shift.queue_free()
		shift = null
	if bench_view != null:
		remove_child(bench_view)
		bench_view.queue_free()
		bench_view = null


func _build_shift(index: int, vehicle := "") -> void:
	_clear_world()
	shift = FjordShift.new() if Contracts.LIST[index].get("location") == "fjord" else Shift.new()
	add_child(shift)
	shift.setup(index, settings["shadows"], vehicle_id if vehicle == "" else vehicle)
	shift.rig.sensitivity = settings["mouse"]
	_apply_quality_to_world()


func start_contract(index: int, saved := {}) -> bool:
	_build_shift(index, saved["loader"].get("vehicle", "loader") if not saved.is_empty() else "")
	var ok := true
	if saved.is_empty() and shift.vehicle in ["grader", "plow"]:
		# Грейдер работает повёрнутым отвалом: прямой копит вал под передними колёсами.
		# Грузовик в Норвегии (правостороннее движение) по умолчанию бросает вправо.
		shift.loader.blade_angle = deg_to_rad(30.0 if shift.vehicle == "grader" else -32.0)
		shift.loader.blade_angle_target = shift.loader.blade_angle
		if shift is FjordShift:
			shift._place(shift.start_pos, shift.start_heading)
		else:
			shift.loader.place(Contracts.START_POS, Contracts.START_HEADING)
		shift._previous_blade = shift.loader.blade_pose()
	if not saved.is_empty():
		ok = shift.load_state(saved)
		vehicle_id = shift.vehicle
	state = State.PLAY
	shift.rig.screen_shift = 0.0
	_autosave = 0.0
	_close_screen()
	hud.visible = true
	hud.flash("Смена продолжена" if not saved.is_empty() else "%s · оплата до %d ₽" % [shift.contract["title"], shift.contract["pay"] + 2500], 4.0)
	return ok


func _join_save() -> void:
	if _save_thread != null:
		_save_thread.wait_to_finish()
		_save_thread = null


func read_save() -> Dictionary:
	_join_save()
	if not FileAccess.file_exists(SAVE_PATH):
		return {}
	var file := FileAccess.open_compressed(SAVE_PATH, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return {}
	var data: Variant = file.get_var()
	if data is Dictionary and data.get("version", 0) == 1 and data.has("sim") and data.has("loader"):
		return data
	return {}


static func _write_save(path: String, state: Dictionary) -> bool:
	# Сначала во временный файл: прерванная запись не портит прежнее сохранение
	var file := FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return false
	file.store_var(state)
	file.close()
	return DirAccess.rename_absolute(path + ".tmp", path) == OK


func save_shift(background := false) -> bool:
	if shift == null or autodrive_time >= 0.0 or state == State.RESULT or state == State.MENU:
		return false
	_join_save()
	var t0 := Time.get_ticks_usec()
	var data := shift.save_state()   # копии массивов: поток не пересекается с игрой
	var ok := true
	if background:
		_save_thread = Thread.new()
		_save_thread.start(_write_save.bind(SAVE_PATH, data))
	else:
		ok = _write_save(SAVE_PATH, data)
	hitches.note("save(%s) %.1fms" % ["thread" if background else "sync", (Time.get_ticks_usec() - t0) / 1000.0])
	if not ok:
		push_warning("Не удалось сохранить смену: %d" % FileAccess.get_open_error())
	return ok


func continue_shift() -> bool:
	var data := read_save()
	if data.is_empty():
		return false
	return start_contract(int(data["contract"]), data)


func pause() -> void:
	if state != State.PLAY:
		return
	state = State.PAUSE
	audio.silence()
	shift.effects.stop()
	hud.visible = false
	show_pause()


func resume() -> void:
	state = State.PLAY
	_close_screen()
	hud.visible = true


func finish_shift() -> void:
	var r := shift.report()
	state = State.RESULT
	audio.silence()
	shift.effects.stop()
	_join_save()
	DirAccess.remove_absolute(SAVE_PATH)
	hud.visible = false
	var cfg := ConfigFile.new()
	cfg.load(PROGRESS_PATH)
	var id: String = shift.contract["id"]
	cfg.set_value(id, "best_pay", maxi(int(cfg.get_value(id, "best_pay", 0)), int(r["pay"])))
	cfg.set_value("total", "earned", int(cfg.get_value("total", "earned", 0)) + int(r["pay"]))
	cfg.save(PROGRESS_PATH)
	_show_result(r)


func quit_game() -> void:
	if state == State.PLAY or state == State.PAUSE:
		save_shift()
	_shutdown()


func _shutdown() -> void:
	# Дать аудиосерверу освободить потоки до выхода
	state = State.MENU
	set_process(false)
	set_physics_process(false)
	audio.silence()
	_join_save()
	await get_tree().create_timer(0.15).timeout
	get_tree().quit()


# ------------------------------------------------------------ Циклы

func _key(code: Key) -> float:
	return 1.0 if Input.is_physical_key_pressed(code) else 0.0


func _physics_process(dt: float) -> void:
	if state == State.BENCH:
		bench_view.tick()
		return
	if state != State.PLAY or shift == null:
		return
	var throttle := clampf(_key(KEY_W) + _key(KEY_UP) - _key(KEY_S) - _key(KEY_DOWN), -1.0, 1.0)
	var steering := clampf(_key(KEY_A) + _key(KEY_LEFT) - _key(KEY_D) - _key(KEY_RIGHT), -1.0, 1.0)
	var turn := _key(KEY_Q) - _key(KEY_E)
	var fine := _key(KEY_X) - _key(KEY_Z)
	if not input_override.is_empty():
		throttle = input_override.get("throttle", 0.0)
		steering = input_override.get("steer", 0.0)
	if autodrive_time >= 0.0:
		var command := _autodrive_command(autodrive_time)
		autodrive_time += dt
		if command.is_empty():
			_finish_autodrive()
			return
		throttle = command[1]
		steering = command[2]
		turn = 0.0
		fine = 0.0
		shift.loader.blade_angle_target = deg_to_rad(command[3])
		shift.loader.blade_target = Loader.BLADE_DOWN if command[4] else Loader.BLADE_UP
	if shift.loader.is_rotor():
		shift.loader.chute_range = clampf(shift.loader.chute_range + (_key(KEY_T) - _key(KEY_G)) * 3.0 * dt, 3.0, 9.0)
	shift.tick(dt, throttle, steering, turn, fine)
	_handle_events()
	if autodrive_time >= 0.0:
		autodrive_samples.append(shift.last_snow_ms)
		return
	_autosave += dt
	if _autosave > 60.0 and input_override.is_empty():
		_autosave = 0.0
		save_shift(true)
	if shift.stopped_in_return > 1.5:
		finish_shift()


func _handle_events() -> void:
	var l := shift.loader
	for event in l.events:
		if event.begins_with("stake"):
			audio.hit("stake")
			shift.level.set_stakes(l.stakes_down)
			hud.flash("Сбита вешка: -%d ₽" % Shift.STAKE_FINE, 2.0)
		elif event == "gear" or event == "plow_in":
			audio.truck_event(event, l)
		elif event == "curb":
			audio.hit("curb")
		elif event == "clang":
			audio.hit("clang")
			if l.blade_height < 0.14 and l.curbs.size() > 0:
				hud.flash("Упор. Если это бордюр - поднимите отвал (Пробел или X)", 2.0)
	l.events.clear()


func _process(dt: float) -> void:
	if state == State.BENCH:
		bench_view.update_visuals(dt)
		return
	if shift == null:
		return
	_menu_time += dt
	var time := Time.get_ticks_msec() / 1000.0
	var now := Time.get_ticks_usec()
	var real_ms := (now - _last_usec) / 1000.0
	_last_usec = now
	var l := shift.loader
	if state == State.MENU:
		if not (_garage_open and _garage_dragged):
			shift.rig.orbit_yaw = 0.55 + sin(_menu_time * 0.06) * 0.6
		l.animate_lights(time)
	if state == State.PLAY:
		# Поза между двумя тиками физики - камера и модель движутся ровно при любом FPS
		l.render_pose(Engine.get_physics_interpolation_fraction())
		shift.update_visuals(dt, time)
		var scraping := 0.0
		if l.blade_height < 0.08 and absf(l.speed) > 0.1:
			scraping = clampf(0.25 + shift.sim.berm_mass / 900.0, 0.0, 1.0) * clampf(absf(l.speed), 0.0, 1.0)
		var under := shift.sim.sample_height(l.front_pos.x, l.front_pos.y)
		var crunch := clampf(absf(l.speed) / 1.5, 0.0, 1.0) * clampf(under * 8.0, 0.15, 1.0)
		if l.spec.get("truck", false):
			audio.update_truck(dt, l, under)
		else:
			audio.update(l.rpm, l.load_ratio, l.hydraulic_activity, scraping, l.speed < -0.15, crunch, l.rotor_load)
		_sense_timer -= dt
		if _sense_timer <= 0.0:
			_sense_timer = 0.15
			var direction := -1.0 if l.speed < -0.05 else 1.0
			hud.set_clearance(l.clearance(direction), direction)
		hud.update(shift, dt)
		_update_debug_cells(dt)
		if real_ms < 1000.0:
			hitches.frame(real_ms, [shift.last_snow_ms, shift.sim.active_count(),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), l.speed, l.id])
	shift.rig.update(dt)


func _update_debug_cells(dt: float) -> void:
	_debug_timer -= dt
	if _debug_cells == null or not _debug_cells.visible or _debug_timer > 0.0:
		return
	_debug_timer = 0.1
	var sim := shift.sim
	var count := mini(sim.queue.size(), 1500)
	_debug_cells.multimesh.visible_instance_count = count
	for n in count:
		var k := sim.queue[n]
		var p := sim.cell_center(k)
		_debug_cells.multimesh.set_instance_transform(n, Transform3D(Basis.IDENTITY, Vector3(p.x, sim.h[k] + 0.03, p.y)))


func _toggle_debug_cells() -> void:
	if _debug_cells == null:
		var box := BoxMesh.new()
		box.size = Vector3(0.07, 0.04, 0.07)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(1.0, 0.15, 0.55)
		box.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = box
		mm.instance_count = 1500
		mm.visible_instance_count = 0
		_debug_cells = MultiMeshInstance3D.new()
		_debug_cells.multimesh = mm
		shift.add_child(_debug_cells)
	else:
		_debug_cells.visible = not _debug_cells.visible
	hud.flash("F4: розовые метки - ячейки активного осыпания", 2.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key: Key = event.physical_keycode
		if key == KEY_ESCAPE:
			if state == State.PLAY:
				pause()
			elif state == State.PAUSE:
				if _screen_back.is_valid():
					_screen_back.call()
				else:
					resume()
			elif state == State.BENCH:
				show_menu()
			elif state == State.MENU and _screen_back.is_valid():
				_screen_back.call()
			return
		if key == KEY_F3:
			hud.toggle_diagnostics()
		if state != State.PLAY:
			return
		var l := shift.loader
		match key:
			KEY_SPACE:
				l.blade_target = Loader.BLADE_UP if l.blade_target < 0.2 else Loader.BLADE_DOWN
			KEY_K:
				if l.has_method("cycle_cruise"):
					var kmh: float = l.cycle_cruise()
					hud.flash("Круиз: %d км/ч" % kmh if kmh > 0.0 else "Круиз выключен", 1.5)
			KEY_C:
				shift.rig.next_mode()
				hud.flash("Камера: %s" % shift.rig.NAMES[shift.rig.mode], 1.2)
			KEY_F:
				l.lights_on = not l.lights_on
				l.model.set_lights(l.lights_on)
			KEY_B:
				l.beacon_on = not l.beacon_on
				l.model.set_beacon(l.beacon_on)
			KEY_V:
				shift.level.zone_lines.visible = not shift.level.zone_lines.visible
			KEY_H:
				hud.toggle_help()
			KEY_M:
				hud.minimap.overview = not hud.minimap.overview
			KEY_F9:
				var path := hitches.dump()
				hud.flash("Рывки записаны: %s" % path if path != "" else "Не удалось записать журнал", 5.0)
			KEY_R:
				var ok := shift.safe_return()
				hud.flash("Техника переставлена, снег не изменён" if ok else "Техника возвращена на старт")
			KEY_F4:
				_toggle_debug_cells()
	elif event is InputEventMouseMotion and (event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT)) != 0:
		if state == State.PLAY:
			shift.rig.orbit(event.relative)
		elif state == State.MENU and _garage_open:
			_garage_dragged = true
			shift.rig.orbit(event.relative)
		elif state == State.BENCH:
			bench_view.orbit(event.relative)
	elif event is InputEventMouseButton and event.pressed:
		var steps := 0.0
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			steps = -1.0
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			steps = 1.0
		if steps != 0.0:
			if state == State.PLAY or (state == State.MENU and _garage_open):
				shift.rig.zoom(steps)
			elif state == State.BENCH:
				bench_view.zoom(steps)


# ------------------------------------------------------------ Автопроезд

func start_autodrive() -> void:
	vehicle_id = "loader"
	start_contract(0)
	seed(12345)
	autodrive_time = 0.0
	autodrive_samples.clear()
	hud.flash("Замер: автопроезд с фиксированным сценарием, Esc - пауза", 4.0)


func _autodrive_command(t: float) -> Array:
	var start := 0.0
	for c: Array in AUTODRIVE:
		start += c[0]
		if t < start:
			return c
	return []


func _finish_autodrive() -> void:
	autodrive_time = -1.0
	var text := "Автопроезд: %d тиков\nСнег (модель + колея), среднее: %.3f мс\np95: %.3f мс\nДрейф массы: %.7f%%\nПодрезано отвалом: %.0f кг\nПозиция в конце: (%.3f; %.3f)\nЗаторы: %d, аварийные ограничения: %d" % [
		autodrive_samples.size(), Bench.mean(autodrive_samples), Bench.percentile(autodrive_samples, 0.95),
		shift.sim.drift_percent(), shift.sim.swept_total, shift.loader.front_pos.x, shift.loader.front_pos.y,
		shift.sim.blocked_events, shift.sim.clamp_count]
	DirAccess.make_dir_recursive_absolute(Bench.DIR)
	var file := FileAccess.open(Bench.DIR + "autodrive.txt", FileAccess.WRITE)
	if file != null:
		file.store_string(text + "\n")
		file.close()
	print(text)
	if quit_after_autodrive:
		_shutdown()
		return
	state = State.RESULT
	audio.silence()
	var box := _open_screen("РЕЗУЛЬТАТ ЗАМЕРА")
	box.add_child(UI.label(text + "\n\nФайл: user://bench/autodrive.txt", 24))
	box.add_child(UI.button("В меню", show_menu))


# ------------------------------------------------------------ Экраны

func _close_screen() -> void:
	_garage_open = false
	_screen_back = Callable()
	if screen != null:
		screen.queue_free()
		screen = null


func _open_screen(title: String, subtitle := "") -> VBoxContainer:
	_close_screen()
	screen = Control.new()
	ui_root.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.06, 0.35)
	screen.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var box := UI.panel(screen, Control.PRESET_CENTER_LEFT, Vector2(90, 0))
	box.add_child(UI.label(title, 58 if title == "СЕВЕР" else 40, UI.AMBER))
	if subtitle != "":
		box.add_child(UI.label(subtitle, 24, UI.MUTED))
	return box


func show_menu() -> void:
	if shift != null and (state == State.PLAY or state == State.PAUSE):
		save_shift()
	if shift == null or state != State.MENU:
		state = State.MENU
		_build_shift(0)
		shift.level.zone_lines.visible = false
		shift.rig.distance = 13.5
		shift.rig.orbit_pitch = 0.3
		shift.rig.screen_shift = -3.0
	state = State.MENU
	hud.visible = false
	var box := _open_screen("СЕВЕР", "н о ч н а я   с м е н а")
	var resume_button := UI.button("Продолжить смену", func() -> void: continue_shift())
	resume_button.disabled = read_save().is_empty()
	box.add_child(resume_button)
	box.add_child(UI.button("Начать смену", show_contracts))
	box.add_child(UI.button("Стенд испытаний снега", show_bench_menu))
	box.add_child(UI.button("Замер: автопроезд", start_autodrive))
	box.add_child(UI.button("Настройки", show_settings.bind(show_menu)))
	box.add_child(UI.button("Выход", quit_game))


func show_contracts() -> void:
	if state == State.RESULT:
		state = State.MENU
	var box := _open_screen("Заказы", "Новая смена заменит незавершённое сохранение")
	var panel: Control = screen.get_child(1)
	panel.position.x = 40
	var cfg := ConfigFile.new()
	cfg.load(PROGRESS_PATH)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 28)
	box.add_child(columns)
	var fjord := VBoxContainer.new()
	var yards := VBoxContainer.new()
	columns.add_child(fjord)
	columns.add_child(yards)
	fjord.add_child(UI.label("НОРДВИК · БОЛЬШАЯ КАРТА У ФЬОРДА", 22, UI.AMBER))
	yards.add_child(UI.label("ПЛОЩАДКИ", 22, UI.AMBER))
	for i in Contracts.LIST.size():
		var c: Dictionary = Contracts.LIST[i]
		var best := int(cfg.get_value(c["id"], "best_pay", 0))
		var column := fjord if c["location"] == "fjord" else yards
		var button := UI.button("%s%s" % [c["title"], "  ·  %d ₽" % best if best > 0 else ""], func() -> void: _open_garage(i), 700)
		button.add_theme_font_size_override("font_size", 24)
		column.add_child(button)
		var note := UI.label(c["desc"], 16, UI.MUTED)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size.x = 700
		column.add_child(note)
	box.add_child(UI.button("Назад", show_menu, 700))
	_screen_back = show_menu


func _open_garage(index: int) -> void:
	## Большая карта строится несколько секунд - показать это заранее.
	if Contracts.LIST[index]["location"] == "fjord" and (shift == null or shift.contract_index != index):
		var box := _open_screen("Нордвик", "Прокладываем дороги и засыпаем их снегом…")
		box.add_child(UI.label(Contracts.LIST[index]["title"], 30))
		for n in 3:
			await get_tree().process_frame
	show_garage(index)


func show_garage(index: int, choice := "") -> void:
	## Осмотр и сравнение техники на площадке выбранного заказа.
	if choice == "":
		choice = Contracts.LIST[index].get("recommend", vehicle_id)
	if shift == null or shift.contract_index != index:
		_build_shift(index, choice)
		shift.level.zone_lines.visible = false
	elif shift.vehicle != choice:
		shift.set_vehicle(choice)
	_garage_index = index
	var spec := Specs.get_spec(choice)
	if shift.loader.model.has_method("set_showroom") and not shift.loader.model.has_meta("showroom"):
		shift.loader.model.set_meta("showroom", true)
		shift.loader.model.set_showroom()
	shift.rig.mode = 0
	shift.rig.distance = spec.get("cam_dist", 8.0 if choice == "mini" else (12.5 if choice == "grader" else 10.0))
	shift.rig.orbit_pitch = 0.2 if choice == "plow" else 0.24
	shift.rig.screen_shift = -shift.rig.distance * 0.3
	var box := _open_screen("Гараж", Contracts.LIST[index]["title"])
	var panel: Control = screen.get_child(1)
	panel.position.x = 30
	screen.get_child(0).color.a = 0.12
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	for id: String in Specs.ORDER:
		var b := UI.button(Specs.LIST[id]["name"].get_slice(" ", 0), func() -> void: show_garage(index, id), 126)
		b.add_theme_font_size_override("font_size", 17)
		b.disabled = id == choice
		row.add_child(b)
	box.add_child(UI.label(spec["name"], 34, UI.AMBER))
	var recommend: String = Contracts.LIST[index].get("recommend", "loader")
	box.add_child(UI.label(spec["role"] + ("   ★ совет для этого заказа" if recommend == choice else ""), 22))
	box.add_child(UI.label(spec["desc"], 19, UI.MUTED))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	box.add_child(grid)
	for stat: String in spec["stats"]:
		grid.add_child(UI.label(stat, 20))
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(330, 14)
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar.show_percentage = false
		bar.max_value = 1.0
		bar.step = 0.0
		bar.value = spec["stats"][stat]
		bar.add_theme_stylebox_override("background", UI.style(Color(0.15, 0.18, 0.23), Color(0, 0, 0, 0), 0))
		bar.add_theme_stylebox_override("fill", UI.style(UI.AMBER, Color(0, 0, 0, 0), 0))
		grid.add_child(bar)
	var turn: float = (spec["lf"] * cos(deg_to_rad(spec["steer"])) + spec["lr"]) / sin(deg_to_rad(spec["steer"]))
	box.add_child(UI.label("Отвал %.1f м  ·  масса %.1f т  ·  радиус разворота %.1f м  ·  до %d км/ч" % [
		spec["blade_w"], spec["mass"] / 1000.0, turn, int(spec["max_fwd"] * 3.6)], 19, UI.MUTED))
	if spec.get("rotor", false):
		box.add_child(UI.label("Q / E - повернуть жёлоб, T / G - дальность. Пробел - опустить ротор.", 19, UI.AMBER))
	if spec.get("truck", false):
		box.add_child(UI.label("K - круиз 20 / 40 / 55. Бросает снег от ~25 км/ч повёрнутым отвалом.", 19, UI.AMBER))
	box.add_child(UI.button("Выйти на смену", func() -> void:
		vehicle_id = choice
		start_contract(index), 660))
	box.add_child(UI.button("Назад к заказам", show_contracts, 660))
	box.add_child(UI.label("Осмотр: мышь с зажатой кнопкой и колесо", 17, UI.MUTED))
	_screen_back = show_contracts
	_garage_open = true


func show_pause() -> void:
	var box := _open_screen("Пауза", shift.contract["title"])
	box.add_child(UI.button("Продолжить", resume))
	var can_finish := shift.progress() >= Shift.FINISH_PROGRESS and shift.in_return()
	var finish := UI.button("Сдать заказ" if can_finish else "Сдать: нужно %d%% и зелёная зона" % int(Shift.FINISH_PROGRESS * 100), finish_shift)
	finish.disabled = not can_finish
	box.add_child(finish)
	box.add_child(UI.button("Повторить смену сначала", func() -> void: start_contract(shift.contract_index)))
	box.add_child(UI.button("Настройки", show_settings.bind(show_pause)))
	box.add_child(UI.button("Сохранить и выйти в меню", show_menu))
	box.add_child(UI.button("Сохранить и выйти из игры", quit_game))


func _show_result(r: Dictionary) -> void:
	var box := _open_screen("Смена сдана", shift.contract["title"])
	var seconds := int(r["time"])
	box.add_child(UI.label("Расчищено: %.0f из %.0f м²\nУбрано из рабочей зоны: %.1f т\nПодрезано отвалом (с повторами): %.1f т\nВремя: %02d:%02d\nКачество: %d%%\nДрейф массы модели: %.6f%%" % [
		r["area"], r["area_total"], r["moved_kg"] / 1000.0, r["pushed_kg"] / 1000.0, seconds / 60, seconds % 60,
		int(r["progress"] * 100.0), r["drift"]], 22))
	for route: Array in r["routes"]:
		box.add_child(UI.label(("✔  %s: проезд открыт" if route[1] else "✘  %s: не проехать (-%d%%)") % ([route[0]] if route[1] else [route[0], int(Shift.ROUTE_PENALTY * 100)]),
			22, Color(0.45, 1.0, 0.6) if route[1] else Color(1.0, 0.45, 0.35)))
	for keep: Array in r["keep"]:
		box.add_child(UI.label("%s: нагребли %d кг" % [keep[0], int(keep[1])], 22, UI.MUTED if keep[1] < 120.0 else Color(1.0, 0.45, 0.35)))
	if r["stakes"] > 0:
		box.add_child(UI.label("Сбито вешек: %d" % r["stakes"], 22, Color(1.0, 0.45, 0.35)))
	box.add_child(UI.label("Оплата: %d ₽%s" % [r["pay"], ("  (бонус за скорость %d ₽)" % r["bonus"] if r["bonus"] > 0 else "") + ("  ·  штрафы -%d ₽" % r["penalty"] if r["penalty"] > 0 else "")], 34, UI.AMBER))
	var index := shift.contract_index
	box.add_child(UI.button("Повторить смену", func() -> void: start_contract(index)))
	box.add_child(UI.button("Другой заказ или машина", show_contracts))
	box.add_child(UI.button("В меню", show_menu))


func show_bench_menu() -> void:
	var box := _open_screen("Стенд испытаний", "Та же модель снега, что и в игре. Квадрат 12 × 12 м, слой 0.20 м.")
	for i in Bench.CASES.size():
		box.add_child(UI.button(Bench.CASES[i]["title"], start_bench.bind(i), 560))
	var note := UI.label("", 20, UI.MUTED)
	box.add_child(UI.button("Прогнать все и записать CSV", func() -> void:
		var results: Array = []
		for i in 5:
			results.append(Bench.run_case(i))
		var ok := Bench.write_reports(results)
		note.text = ("Записано: " if ok else "Ошибка записи: ") + ProjectSettings.globalize_path(Bench.DIR), 560))
	box.add_child(note)
	box.add_child(UI.button("Назад", show_menu, 560))
	_screen_back = show_menu


func start_bench(case_id: int) -> void:
	_clear_world()
	_close_screen()
	state = State.BENCH
	hud.visible = false
	bench_view = BenchView.new()
	add_child(bench_view)
	bench_view.setup(case_id)
	var box := _open_screen("Стенд", Bench.CASES[case_id]["title"])
	screen.get_child(0).visible = false
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var side: PanelContainer = screen.get_child(1)
	side.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 24)
	side.grow_vertical = Control.GROW_DIRECTION_END
	bench_view.status = UI.label("", 21)
	box.add_child(bench_view.status)
	box.add_child(UI.button("Повторить", start_bench.bind(case_id), 300))
	box.add_child(UI.button("В меню (Esc)", show_menu, 300))


# ------------------------------------------------------------ Настройки

func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for key: String in settings:
		settings[key] = cfg.get_value("settings", key, settings[key])


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	for key: String in settings:
		cfg.set_value("settings", key, settings[key])
	cfg.save(SETTINGS_PATH)


func apply_settings(window := true) -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(0.0001, settings["volume"])))
	if window and DisplayServer.get_name() != "headless":
		if settings["fullscreen"]:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			var size: Vector2i = RESOLUTIONS[clampi(settings["resolution"], 0, 2)]
			DisplayServer.window_set_size(size)
			var area := DisplayServer.screen_get_usable_rect()
			DisplayServer.window_set_position(area.position + Vector2i(maxi(0, (area.size.x - size.x) / 2), maxi(0, (area.size.y - size.y) / 2)))
	_apply_quality_to_world()


func _apply_quality_to_world() -> void:
	# Графика не влияет на физику: меняется только рендер
	var viewport := get_viewport()
	var q: int = settings["quality"]
	viewport.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][q]
	viewport.scaling_3d_scale = [0.67, 1.0, 1.0][q]
	if shift != null:
		shift.level.set_shadows(settings["shadows"], [32.0, 50.0, 75.0][q])
		shift.level.environment.glow_enabled = q > 0
		shift.rig.sensitivity = settings["mouse"]
		if shift.effects != null:
			shift.effects.quality = q


func show_settings(back: Callable) -> void:
	var box := _open_screen("Настройки")
	_screen_back = back
	_slider(box, "Громкость", "volume", 0.0, 1.0)
	_slider(box, "Чувствительность мыши", "mouse", 0.3, 2.5)
	_option(box, "Разрешение окна", "resolution", ["1280 × 720", "1920 × 1080", "2560 × 1440"], true)
	_option(box, "Качество", "quality", ["Экономное (3D 720p)", "Среднее", "Высокое"], false)
	_check(box, "Полный экран", "fullscreen", true)
	_check(box, "Тени", "shadows", false)
	box.add_child(UI.button("Назад", back))


func _setting(key: String, value: Variant, window: bool) -> void:
	settings[key] = value
	apply_settings(window)
	_save_settings()


func _slider(box: VBoxContainer, title: String, key: String, low: float, high: float) -> void:
	box.add_child(UI.label(title, 22))
	var s := HSlider.new()
	s.min_value = low
	s.max_value = high
	s.step = 0.05
	s.value = settings[key]
	s.custom_minimum_size = Vector2(440, 30)
	s.value_changed.connect(func(v: float) -> void: _setting(key, v, false))
	box.add_child(s)


func _option(box: VBoxContainer, title: String, key: String, items: Array, window: bool) -> void:
	box.add_child(UI.label(title, 22))
	var o := OptionButton.new()
	for item: String in items:
		o.add_item(item)
	o.selected = settings[key]
	o.item_selected.connect(func(i: int) -> void: _setting(key, i, window))
	box.add_child(o)


func _check(box: VBoxContainer, title: String, key: String, window: bool) -> void:
	var c := CheckBox.new()
	c.text = title
	c.button_pressed = settings[key]
	c.toggled.connect(func(v: bool) -> void: _setting(key, v, window))
	box.add_child(c)
