extends Node
## Все звуки синтезируются при запуске в AudioStreamWAV: сторонних записей нет.
## Дизель - не тон, а последовательность вспышек цилиндров с разной силой и механическим стуком.

const RATE := 22050

var engine: AudioStreamPlayer        # холостой ход
var engine_load: AudioStreamPlayer   # под нагрузкой
var hydraulic: AudioStreamPlayer
var scrape: AudioStreamPlayer
var crunch: AudioStreamPlayer
var rotor: AudioStreamPlayer
var beeper: AudioStreamPlayer
var shots := {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 99
	engine = _player(_diesel_wave(30, false))
	engine_load = _player(_diesel_wave(30, true))
	hydraulic = _player(_hydraulic_wave())
	scrape = _player(_scrape_wave())
	crunch = _player(_crunch_wave())
	rotor = _player(_rotor_wave())
	beeper = _player(_beep_wave())
	shots = {
		"clang": _player(_impact([[212.0, 9.0, 0.5], [547.0, 12.0, 0.35], [1130.0, 16.0, 0.22], [1870.0, 22.0, 0.12]], 0.5, 0.9), false),
		"curb": _player(_impact([[64.0, 14.0, 0.8], [148.0, 22.0, 0.35], [690.0, 40.0, 0.14]], 0.6, 0.5), false),
		"stake": _player(_impact([[610.0, 38.0, 0.45], [1420.0, 55.0, 0.25], [2600.0, 70.0, 0.1]], 0.45, 0.35), false),
	}


func samples_of(p: AudioStreamPlayer) -> AudioStreamWAV:
	return p.stream as AudioStreamWAV


func all_players() -> Dictionary:
	var out := {"diesel_idle": engine, "diesel_load": engine_load, "hydraulics": hydraulic,
		"blade_scrape": scrape, "snow_crunch": crunch, "rotor": rotor, "reverse_beeper": beeper}
	out.merge(shots)
	return out


func _player(samples: PackedFloat32Array, loop := true) -> AudioStreamPlayer:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	if loop:
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_end = samples.size()
	stream.data = data
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = -60.0
	add_child(p)
	return p


func _normalize(out: PackedFloat32Array, peak: float) -> PackedFloat32Array:
	var high := 0.001
	for v in out:
		high = maxf(high, absf(v))
	for i in out.size():
		out[i] = out[i] * peak / high
	return out


func _diesel_wave(firing_hz: int, loaded: bool) -> PackedFloat32Array:
	# 2 с петли: целое число рабочих циклов 6 цилиндров, хвосты импульсов переносятся в начало
	var size := RATE * 2
	var out := PackedFloat32Array()
	out.resize(size)
	var cylinders := [1.0, 0.82, 0.93, 0.76, 0.97, 0.86]
	var period := RATE / float(firing_hz)
	for n in firing_hz * 2:
		var start := int(n * period + _rng.randf_range(-18.0, 18.0))
		var amp: float = cylinders[n % 6] * _rng.randf_range(0.88, 1.1)
		var f1 := 62.0 * _rng.randf_range(0.95, 1.05)
		var f2 := (205.0 if loaded else 155.0) * _rng.randf_range(0.94, 1.06)
		var noise := 0.0
		for i in int(period * 2.4):
			var t := float(i) / RATE
			var raw := _rng.randf_range(-1.0, 1.0)
			noise += (raw - noise) * (0.42 if loaded else 0.25)
			var v := sin(TAU * f1 * t) * exp(-t * 48.0) * 0.8 + sin(TAU * f2 * t) * exp(-t * 90.0) * 0.55
			v += noise * exp(-t * (130.0 if loaded else 210.0)) * (1.1 if loaded else 0.75)
			v *= amp * minf(1.0, i / 24.0)
			out[posmod(start + i, size)] += v
	var low := 0.0
	for i in size:
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.03
		out[i] += low * 0.5
		if loaded:
			out[i] += sin(TAU * 1730.0 * i / RATE) * 0.018  # свист турбины
		out[i] = tanh(out[i] * (1.5 if loaded else 1.0))
	return _normalize(out, 0.85)


func _hydraulic_wave() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	var low2 := 0.0
	for i in RATE:
		var t := float(i) / RATE
		var n := _rng.randf_range(-1.0, 1.0)
		low += (n - low) * 0.35
		low2 += (n - low2) * 0.07
		var wobble := sin(TAU * 9.0 * t) * 0.6
		out[i] = sin(TAU * 236.0 * t + wobble) * 0.1 + sin(TAU * 472.0 * t + wobble * 2.0) * 0.07 \
			+ sin(TAU * 708.0 * t) * 0.03 + (low - low2) * 0.3
	return out


func _crunch_wave() -> PackedFloat32Array:
	# Хруст: сотни коротких зёрен разной "жёсткости"
	var size := RATE * 2
	var out := PackedFloat32Array()
	out.resize(size)
	for g in 520:
		var start := _rng.randi_range(0, size - 1)
		var length := _rng.randi_range(40, 260)
		var amp := pow(_rng.randf(), 2.2)
		var colour := _rng.randf_range(0.2, 0.75)
		var low := 0.0
		for i in length:
			var n := _rng.randf_range(-1.0, 1.0)
			low += (n - low) * colour
			out[(start + i) % size] += low * amp * (1.0 - float(i) / length)
	var smooth := 0.0
	for i in size:
		smooth += (out[i] - smooth) * 0.6
		out[i] = smooth
	return _normalize(out, 0.7)


func _scrape_wave() -> PackedFloat32Array:
	# Нож по покрытию: узкие металлические резонансы, возбуждаемые неровным шумом
	var size := RATE * 2
	var out := PackedFloat32Array()
	out.resize(size)
	var modes := [[640.0, 0.985, 1.0], [1480.0, 0.975, 0.7], [2930.0, 0.96, 0.45]]
	var y1 := [0.0, 0.0, 0.0]
	var y2 := [0.0, 0.0, 0.0]
	var grain := 0.0
	var target := 0.5
	for i in size:
		if i % 420 == 0:
			target = _rng.randf_range(0.15, 1.0)
		grain += (target - grain) * 0.02
		var x := _rng.randf_range(-1.0, 1.0) * grain
		if _rng.randf() < 0.0016:
			x += _rng.randf_range(-7.0, 7.0)
		var sum := x * 0.6
		for m in 3:
			var r: float = modes[m][1]
			var y: float = x * (1.0 - r) + 2.0 * r * cos(TAU * modes[m][0] / RATE) * y1[m] - r * r * y2[m]
			y2[m] = y1[m]
			y1[m] = y
			sum += y * modes[m][2] * 5.0
		out[i] = sum
	return _normalize(out, 0.6)


func _rotor_wave() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	for i in RATE:
		var t := float(i) / RATE
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.22
		out[i] = low * (0.7 + 0.3 * sin(TAU * 23.0 * t)) + sin(TAU * 92.0 * t) * 0.14 + sin(TAU * 184.0 * t) * 0.06
	return _normalize(out, 0.7)


func _impact(modes: Array, seconds: float, noise: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(RATE * seconds))
	for i in out.size():
		var t := float(i) / RATE
		var v := _rng.randf_range(-1.0, 1.0) * exp(-t * 70.0) * noise
		for m: Array in modes:
			v += sin(TAU * m[0] * t) * exp(-t * m[1]) * m[2]
		out[i] = v * minf(1.0, i / 12.0)
	return _normalize(out, 0.85)


func _beep_wave() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	for i in RATE:
		var t := float(i) / RATE
		var env := clampf(minf(fmod(t, 1.0), 0.45 - fmod(t, 1.0)) * 100.0, 0.0, 1.0)
		out[i] = (sin(TAU * 1100.0 * t) + sin(TAU * 2200.0 * t) * 0.2) * env * 0.35
	return out


func _level(p: AudioStreamPlayer, gain: float, pitch := 1.0) -> void:
	if gain < 0.005:
		if p.playing:
			p.stop()
		return
	p.volume_db = linear_to_db(gain)
	p.pitch_scale = pitch
	if not p.playing:
		p.play()


func update(rpm: float, load_ratio: float, hydraulics: float, scraping: float, reversing: bool,
		crunching := 0.0, rotor_load := 0.0) -> void:
	var pitch := 0.85 + rpm * 0.95 - load_ratio * 0.12
	var mix := clampf(load_ratio * 0.9 + rpm * 0.35, 0.0, 1.0)
	_level(engine, (0.3 + rpm * 0.1) * (1.0 - mix * 0.75), pitch)
	_level(engine_load, mix * 0.48, pitch)
	_level(hydraulic, hydraulics * 0.45, 0.9 + rpm * 0.3)
	_level(scrape, scraping * 0.75, 0.75 + scraping * 0.4)
	_level(crunch, crunching * 0.8, 0.8 + crunching * 0.35)
	_level(rotor, (0.18 + rotor_load * 0.4) if rotor_load > 0.01 else 0.0, 0.85 + rotor_load * 0.25)
	_level(beeper, 0.22 if reversing else 0.0)


func hit(kind: String) -> void:
	var p: AudioStreamPlayer = shots.get(kind)
	if p != null:
		p.volume_db = -4.0
		p.pitch_scale = _rng.randf_range(0.92, 1.08)
		p.play()


func silence() -> void:
	for p: AudioStreamPlayer in all_players().values():
		p.stop()
	if truck != null:
		truck.silence()


# ------------------------------------------------------------ Грузовик

const TruckAudio = preload("res://scripts/game/truck_audio.gd")
var truck: TruckAudio


func _truck() -> TruckAudio:
	if truck == null:
		truck = TruckAudio.new()
		add_child(truck)
	return truck


func update_truck(dt: float, l: Node3D, under: float) -> void:
	for p: AudioStreamPlayer in [engine, engine_load, hydraulic, scrape, crunch, rotor]:
		p.stop()
	_truck().update(dt, l, under)
	_level(beeper, 0.22 if l.speed < -0.15 else 0.0)


func truck_event(event: String, l: Node3D) -> void:
	_truck().event(event, l)
