extends Node
## Звук грузовика: рядный шестицилиндровый дизель в трёх режимах оборотов, турбина,
## ретардер, пневматика, нож по покрытию, гул снежной струи. Всё синтезируется при запуске.

const RATE := 22050
const BUS := "Truck"
const RPM_POINTS := [650.0, 1150.0, 1700.0]

var diesel: Array[AudioStreamPlayer] = []
var turbo: AudioStreamPlayer
var retarder: AudioStreamPlayer
var roll: AudioStreamPlayer
var scrape: AudioStreamPlayer     # нож и гул отвала
var rush: AudioStreamPlayer       # струя снега
var hydraulic: AudioStreamPlayer
var shots := {}
var levels := {}                  # текущие громкости (их проверяют тесты)
var _rng := RandomNumberGenerator.new()
var _braked := false
var _lowpass: AudioEffectLowPassFilter
var _scrape_gain := 0.0


func _ready() -> void:
	_rng.seed = 4711
	var bus := AudioServer.get_bus_index(BUS)
	if bus < 0:
		AudioServer.add_bus()
		bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, BUS)
		AudioServer.set_bus_send(bus, "Master")
		AudioServer.add_bus_effect(bus, AudioEffectLowPassFilter.new())
	_lowpass = AudioServer.get_bus_effect(bus, 0)
	for rpm: float in RPM_POINTS:
		diesel.append(_player(_diesel(rpm)))
	turbo = _player(_turbo())
	retarder = _player(_retarder())
	roll = _player(_noise_loop(2.0, 0.06, 0.005, 3.0, 0.15, 0.5))
	scrape = _player(_blade())
	rush = _player(_rush())
	hydraulic = _player(_hydraulic())
	shots = {
		"gear": _player(_air(0.32, 9.0, 0.5), false),
		"brake_air": _player(_air(0.7, 5.0, 0.8), false),
		"plow_in": _player(_thud(), false),
	}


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
	p.bus = BUS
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


## Петля 2 с с целым числом рабочих циклов (6 вспышек на два оборота).
func _diesel(rpm: float) -> PackedFloat32Array:
	var size := RATE * 2
	var out := PackedFloat32Array()
	out.resize(size)
	var cycles := maxi(1, roundi(rpm / 120.0 * 2.0))
	var shots_total := cycles * 6
	var period := float(size) / shots_total
	var cylinder := [1.0, 0.8, 0.92, 0.74, 0.97, 0.84]
	for n in shots_total:
		var start := int(n * period + _rng.randf_range(-0.025, 0.025) * period)
		var amp: float = cylinder[n % 6] * _rng.randf_range(0.9, 1.08)
		var f1 := 47.0 + rpm * 0.012
		var noise := 0.0
		var last := 0.0
		for i in int(period * 2.6):
			var t := float(i) / RATE
			var raw := _rng.randf_range(-1.0, 1.0)
			noise += (raw - noise) * 0.3
			# выхлопной толчок, гул трубы и "горошины" дизельного сгорания
			var v := sin(TAU * f1 * t) * exp(-t * 34.0) * 0.9 + sin(TAU * 112.0 * t) * exp(-t * 55.0) * 0.45 \
				+ sin(TAU * 236.0 * t) * exp(-t * 110.0) * 0.22
			v += (noise - last) * exp(-pow((t - 0.0035) * 520.0, 2.0)) * 2.6 + noise * exp(-t * 95.0) * 0.55
			last = noise
			out[posmod(start + i, size)] += v * amp * minf(1.0, i / 20.0)
	var low := 0.0
	for i in size:
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.02
		var whine := sin(TAU * roundi(rpm * 0.45) * i / RATE) * 0.03 + sin(TAU * roundi(rpm * 0.9) * i / RATE) * 0.012
		out[i] = tanh((out[i] + low * 0.8 + whine) * 1.35)
	return _normalize(out, 0.85)


func _turbo() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	var low2 := 0.0
	for i in RATE:
		var t := float(i) / RATE
		var n := _rng.randf_range(-1.0, 1.0)
		low += (n - low) * 0.7
		low2 += (n - low2) * 0.45
		out[i] = sin(TAU * 2140.0 * t + sin(TAU * 7.0 * t) * 0.8) * 0.32 + sin(TAU * 4280.0 * t) * 0.05 + (low - low2) * 0.55
	return _normalize(out, 0.5)


func _retarder() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	for i in RATE:
		var t := float(i) / RATE
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.15
		out[i] = (sin(TAU * 312.0 * t) * 0.4 + sin(TAU * 468.0 * t) * 0.25 + sin(TAU * 936.0 * t) * 0.1) * (0.75 + 0.25 * sin(TAU * 13.0 * t)) + low * 0.6
	return _normalize(out, 0.55)


## Шум с огибающей: low/high - срезы однополюсных фильтров, wobble - частота пульсаций.
func _noise_loop(seconds: float, low_k: float, high_k: float, wobble: float, depth: float, peak: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(RATE * seconds))
	var a := 0.0
	var b := 0.0
	for i in out.size():
		var n := _rng.randf_range(-1.0, 1.0)
		a += (n - a) * low_k
		b += (n - b) * high_k
		out[i] = (a - b) * (1.0 - depth + depth * sin(TAU * wobble * i / RATE))
	return _crossfade(_normalize(out, peak))


func _crossfade(out: PackedFloat32Array) -> PackedFloat32Array:
	var n := RATE / 10
	var size := out.size() - n
	for i in n:
		var w := float(i) / n
		out[i] = out[i] * w + out[size + i] * (1.0 - w)
	return out.slice(0, size)


func _blade() -> PackedFloat32Array:
	# Стальной отвал гудит на низких модах, нож скрежещет по наледи
	var size := RATE * 3
	var out := PackedFloat32Array()
	out.resize(size)
	var modes := [[86.0, 0.997, 1.0], [193.0, 0.994, 0.8], [424.0, 0.99, 0.5], [1180.0, 0.975, 0.3], [2650.0, 0.93, 0.22]]
	var y1 := [0.0, 0.0, 0.0, 0.0, 0.0]
	var y2 := [0.0, 0.0, 0.0, 0.0, 0.0]
	var grain := 0.4
	var target := 0.5
	var soft := 0.0
	for i in size:
		if i % 610 == 0:
			target = _rng.randf_range(0.2, 1.0)
		grain += (target - grain) * 0.008
		var x := _rng.randf_range(-1.0, 1.0) * grain
		if _rng.randf() < 0.0009:
			x += _rng.randf_range(-9.0, 9.0)
		soft += (x - soft) * 0.2
		var sum := soft * 0.9
		for m in 5:
			var r: float = modes[m][1]
			var y: float = x * (1.0 - r) + 2.0 * r * cos(TAU * modes[m][0] / RATE) * y1[m] - r * r * y2[m]
			y2[m] = y1[m]
			y1[m] = y
			sum += y * modes[m][2] * 6.0
		out[i] = tanh(sum * 0.9)
	return _crossfade(_normalize(out, 0.75))


func _rush() -> PackedFloat32Array:
	# Мощный шелестящий поток с шлепками тяжёлых комьев
	var size := RATE * 3
	var out := PackedFloat32Array()
	out.resize(size)
	var a := 0.0
	var b := 0.0
	var deep := 0.0
	var gust := 0.7
	var target := 0.7
	for i in size:
		if i % 1700 == 0:
			target = _rng.randf_range(0.5, 1.0)
		gust += (target - gust) * 0.0015
		var n := _rng.randf_range(-1.0, 1.0)
		a += (n - a) * 0.42
		b += (n - b) * 0.035
		deep += (n - deep) * 0.012
		out[i] = ((a - b) * 0.9 + deep * 2.2) * gust
	for g in 240:
		var start := _rng.randi_range(0, size - 1)
		var amp := pow(_rng.randf(), 2.5) * 0.7
		var low := 0.0
		var k := _rng.randf_range(0.05, 0.3)
		for i in _rng.randi_range(200, 1200):
			low += (_rng.randf_range(-1.0, 1.0) - low) * k
			out[(start + i) % size] += low * amp * exp(-i * 0.006) * 3.0
	return _crossfade(_normalize(out, 0.8))


func _hydraulic() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	for i in RATE:
		var t := float(i) / RATE
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.25
		out[i] = sin(TAU * 310.0 * t + sin(TAU * 11.0 * t) * 0.5) * 0.14 + sin(TAU * 620.0 * t) * 0.07 + low * 0.22
	return out


func _air(seconds: float, decay: float, peak: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(RATE * seconds))
	var low := 0.0
	for i in out.size():
		var t := float(i) / RATE
		var n := _rng.randf_range(-1.0, 1.0)
		low += (n - low) * 0.25
		out[i] = (n - low) * exp(-t * decay) * minf(1.0, i / 90.0)
	return _normalize(out, peak)


func _thud() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(RATE * 0.9))
	var low := 0.0
	for i in out.size():
		var t := float(i) / RATE
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.09
		out[i] = (sin(TAU * 52.0 * t) * exp(-t * 9.0) + sin(TAU * 131.0 * t) * exp(-t * 14.0) * 0.45
			+ low * exp(-t * 5.0) * 2.4) * minf(1.0, i / 40.0)
	return _normalize(out, 0.9)


func _level(name: String, p: AudioStreamPlayer, gain: float, pitch := 1.0) -> void:
	levels[name] = gain
	if gain < 0.005:
		if p.playing:
			p.stop()
		return
	p.volume_db = linear_to_db(gain)
	p.pitch_scale = clampf(pitch, 0.4, 2.5)
	if not p.playing:
		p.play()


func update(dt: float, l: Node3D, _under: float) -> void:
	var cab: bool = l.model.get("_cab_view") == true
	_lowpass.cutoff_hz = lerpf(_lowpass.cutoff_hz, 2600.0 if cab else 15000.0, 1.0 - exp(-dt * 8.0))
	var rpm: float = l.engine_rpm
	var load: float = maxf(l.throttle_pedal, l.load_ratio * 0.8)
	var names := ["idle", "mid", "high"]
	for i in 3:
		var centre: float = RPM_POINTS[i]
		var weight := 0.0
		if rpm <= RPM_POINTS[0]:
			weight = 1.0 if i == 0 else 0.0
		elif rpm >= RPM_POINTS[2]:
			weight = 1.0 if i == 2 else 0.0
		elif i < 2 and rpm >= centre and rpm <= RPM_POINTS[i + 1]:
			weight = cos((rpm - centre) / (RPM_POINTS[i + 1] - centre) * PI * 0.5)
		elif i > 0 and rpm >= RPM_POINTS[i - 1] and rpm < centre:
			weight = sin((rpm - RPM_POINTS[i - 1]) / (centre - RPM_POINTS[i - 1]) * PI * 0.5)
		_level(names[i], diesel[i], weight * (0.34 + load * 0.3) * (1.0 - (0.15 if cab else 0.0)), rpm / centre)
	var speed := absf(l.speed)
	_level("turbo", turbo, l.turbo * 0.11, 0.55 + l.turbo * 0.55)
	_level("retarder", retarder, l.retarder * clampf((speed - 2.0) / 6.0, 0.0, 1.0) * 0.22, 0.6 + speed * 0.045)
	_level("roll", roll, clampf(speed / 16.0, 0.0, 1.0) * 0.42, 0.7 + speed * 0.03)
	var contact: float = l.plow_contact
	var ground := 1.0 if l.blade_height < 0.06 else 0.0
	# по чистому асфальту нож звенит тише и выше, в снегу - тяжёлый гул
	var goal := clampf(speed / 3.0, 0.0, 1.0) * ground * (0.14 + contact * 0.5 + clampf(l.plow_push / 1800.0, 0.0, 0.35))
	_scrape_gain = lerpf(_scrape_gain, goal, 1.0 - exp(-dt * 14.0))
	_level("scrape", scrape, _scrape_gain, 1.12 - contact * 0.28 + speed * 0.012)
	var flow: float = clampf(l.cast_rate / 1400.0, 0.0, 1.0)
	_level("rush", rush, sqrt(flow) * (0.55 if cab else 0.8), 0.78 + l.cast_speed * 0.35)
	_level("hydraulic", hydraulic, l.hydraulic_activity * 0.32, 0.9 + l.rpm * 0.3)
	if l.brake_pedal > 0.3 and speed < 1.0:
		_braked = true
	if _braked and l.brake_pedal < 0.05:
		_braked = false
		_shot("brake_air", -12.0)


func _shot(kind: String, db: float) -> void:
	var p: AudioStreamPlayer = shots[kind]
	p.volume_db = db
	p.pitch_scale = _rng.randf_range(0.92, 1.08)
	p.play()


func event(kind: String, l: Node3D) -> void:
	if kind == "gear":
		_shot("gear", -20.0)
	elif kind == "plow_in":
		_shot("plow_in", linear_to_db(clampf(absf(l.speed) / 10.0, 0.25, 1.0)))


func silence() -> void:
	for p: Node in get_children():
		(p as AudioStreamPlayer).stop()
