extends Node
## Все звуки синтезируются при запуске в зацикленные AudioStreamWAV.

const RATE := 22050

var engine: AudioStreamPlayer
var hydraulic: AudioStreamPlayer
var scrape: AudioStreamPlayer
var beeper: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 99
	engine = _player(_engine_wave())
	hydraulic = _player(_hydraulic_wave())
	scrape = _player(_scrape_wave())
	beeper = _player(_beep_wave())


func _player(samples: PackedFloat32Array) -> AudioStreamPlayer:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = samples.size()
	stream.data = data
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = -60.0
	add_child(p)
	return p


func _engine_wave() -> PackedFloat32Array:
	# 1 с, целые частоты - петля без щелчка; "такты" дизеля на 14 Гц
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	for i in RATE:
		var t := float(i) / RATE
		low += (_rng.randf_range(-1.0, 1.0) - low) * 0.08
		var thump := 0.65 + 0.35 * pow(absf(sin(PI * 14.0 * t)), 3.0)
		var tone := sin(TAU * 42.0 * t) * 0.5 + sin(TAU * 84.0 * t + 0.7) * 0.28 + sin(TAU * 126.0 * t) * 0.14 + sin(TAU * 210.0 * t) * 0.07
		out[i] = (tone + low * 0.8) * thump * 0.55
	return out


func _hydraulic_wave() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE)
	var low := 0.0
	for i in RATE:
		var t := float(i) / RATE
		var n := _rng.randf_range(-1.0, 1.0)
		low += (n - low) * 0.25
		out[i] = sin(TAU * 420.0 * t + sin(TAU * 6.0 * t) * 2.0) * 0.16 + (n - low) * 0.14
	return out


func _scrape_wave() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE * 2)
	var a := 0.0
	var b := 0.0
	var click := 0.0
	for i in out.size():
		var n := _rng.randf_range(-1.0, 1.0)
		a += (n - a) * 0.34
		b += (n - b) * 0.04
		if _rng.randf() < 0.0022:
			click = _rng.randf_range(-0.8, 0.8)
		click *= 0.985
		out[i] = (a - b) * (0.55 + 0.25 * sin(TAU * 7.0 * i / RATE)) + click * 0.35
	return out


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


func update(rpm: float, load_ratio: float, hydraulics: float, scraping: float, reversing: bool) -> void:
	_level(engine, 0.34 + rpm * 0.3 + load_ratio * 0.2, 0.75 + rpm * 0.85 - load_ratio * 0.12)
	_level(hydraulic, hydraulics * 0.4, 0.9 + rpm * 0.3)
	_level(scrape, scraping * 0.55, 0.7 + scraping * 0.5)
	_level(beeper, 0.22 if reversing else 0.0)


func silence() -> void:
	for p: AudioStreamPlayer in [engine, hydraulic, scrape, beeper]:
		p.stop()
