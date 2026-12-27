extends RefCounted
## Журнал кадров: кольцевой буфер последних ~20 с. F9 записывает его в user://hitches/.

const DIR := "user://hitches/"
const SIZE := 1200
const SPIKE_MS := 34.0

var _rows: Array = []
var _next := 0
var spikes := 0
var worst_ms := 0.0
var _note := ""


func note(text: String) -> void:
	# Событие (автосохранение и т.п.) помечается в ближайшем кадре
	_note += text + " "


func frame(ms: float, context: Array) -> void:
	var row: Array = [Time.get_ticks_msec(), ms] + context + [_note.strip_edges()]
	_note = ""
	if _rows.size() < SIZE:
		_rows.append(row)
	else:
		_rows[_next] = row
		_next = (_next + 1) % SIZE
	if ms > SPIKE_MS:
		spikes += 1
		worst_ms = maxf(worst_ms, ms)


func dump(reason := "F9") -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var path := DIR + "hitch_%s.csv" % Time.get_datetime_string_from_system().replace(":", "-")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_line("# %s; GPU: %s; кадров > %d мс: %d; худший: %.1f мс" % [reason, RenderingServer.get_video_adapter_name(), int(SPIKE_MS), spikes, worst_ms])
	file.store_line("time_ms,frame_ms,snow_ms,active_cells,draw_calls,speed,vehicle,note")
	for n in _rows.size():
		var row: Array = _rows[(_next + n) % _rows.size()]
		var parts := PackedStringArray()
		for v: Variant in row:
			parts.append("%.2f" % v if v is float else str(v))
		file.store_line(",".join(parts))
	return ProjectSettings.globalize_path(path)
