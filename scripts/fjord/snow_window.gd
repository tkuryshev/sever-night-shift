extends "res://scripts/sim/snow_sim.gd"
## Скользящее окно той же модели снега над картой из тайлов 8×8 м.
## Всё, что выходит из окна, сохраняется в тайлах; масса не теряется и не создаётся.

const TS := 64                 # ячеек в стороне тайла
const WT := 5                  # тайлов в стороне окна
const TILE_M := 8.0

var tiles := {}                # Vector2i -> {m, rho, solid, zone, dirty, clean, zmass, zcells}
var base := Vector2i(-99999, 0)
var window_moves := 0
var stored_initial := 0.0      # суммарная начальная масса всех тайлов


func setup_window() -> void:
	setup(0.0, 0.0, WT * TILE_M, WT * TILE_M, 0.125)


func add_tile(coord: Vector2i, mass: PackedFloat64Array, density: PackedFloat32Array, blocked: PackedByteArray, zone: PackedByteArray) -> void:
	var total := 0.0
	var zcells := 0
	var zmass := 0.0
	for k in TS * TS:
		total += mass[k]
		if zone.size() > 0 and zone[k] != 0:
			zcells += 1
			zmass += mass[k]
	stored_initial += total
	var t := {"m": mass, "rho": density, "solid": blocked, "zone": zone, "dirty": false,
		"clean": 0, "zmass": zmass, "zcells": zcells}
	tiles[coord] = t
	initial_mass = stored_initial


static func tile_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / TILE_M), floori(z / TILE_M))


func in_window(coord: Vector2i) -> bool:
	return coord.x >= base.x and coord.y >= base.y and coord.x < base.x + WT and coord.y < base.y + WT


func needs_move(x: float, z: float) -> bool:
	var cx := (base.x + WT * 0.5) * TILE_M
	var cz := (base.y + WT * 0.5) * TILE_M
	return absf(x - cx) > TILE_M * 0.75 or absf(z - cz) > TILE_M * 0.75


## Высоты тайла вне окна (кешируются).
func heights(coord: Vector2i) -> PackedFloat32Array:
	var t: Dictionary = tiles[coord]
	if t.has("h"):
		return t["h"]
	var tm: PackedFloat64Array = t["m"]
	var tr: PackedFloat32Array = t["rho"]
	var out := PackedFloat32Array()
	out.resize(TS * TS)
	for n in TS * TS:
		out[n] = tm[n] / (tr[n] * area)
	t["h"] = out
	return out


## Переносит изменения окна обратно в тайлы.
func flush() -> void:
	if base.x == -99999:
		return
	for ty in WT:
		for tx in WT:
			var coord := base + Vector2i(tx, ty)
			if not tiles.has(coord):
				continue
			var t: Dictionary = tiles[coord]
			var mm := PackedFloat64Array()
			var rr := PackedFloat32Array()
			var hh := PackedFloat32Array()
			for j in TS:
				var from := (ty * TS + j) * nx + tx * TS
				mm.append_array(m.slice(from, from + TS))
				rr.append_array(rho.slice(from, from + TS))
				hh.append_array(h.slice(from, from + TS))
			if mm != t["m"] or rr != t["rho"]:
				t["dirty"] = true
			t["h"] = hh
			t["m"] = mm
			t["rho"] = rr


func move_to(x: float, z: float) -> void:
	var next := tile_of(x, z) - Vector2i(WT / 2, WT / 2)
	if next == base:
		return
	flush()
	var shift_cells := (next - base) * TS
	var old_queue := queue.duplicate()
	var old_flowing := flowing.duplicate()
	var had := base.x != -99999
	base = next
	origin_x = base.x * TILE_M
	origin_z = base.y * TILE_M
	var new_m := PackedFloat64Array()
	var new_rho := PackedFloat32Array()
	var new_solid := PackedByteArray()
	var new_h := PackedFloat32Array()
	var zero_m := PackedFloat64Array()
	zero_m.resize(TS)
	var zero_rho := PackedFloat32Array()
	zero_rho.resize(TS)
	zero_rho.fill(RHO_LOOSE)
	var zero_rho_h := PackedFloat32Array()
	zero_rho_h.resize(TS)
	var full := PackedByteArray()
	full.resize(TS)
	full.fill(1)
	for ty in WT:
		var row: Array = []
		for tx in WT:
			var coord := base + Vector2i(tx, ty)
			row.append(tiles.get(coord))
			if tiles.has(coord):
				heights(coord)
		for j in TS:
			for tx in WT:
				var t: Variant = row[tx]
				if t == null:
					new_m.append_array(zero_m)
					new_rho.append_array(zero_rho)
					new_solid.append_array(full)
					new_h.append_array(zero_rho_h)
				else:
					new_m.append_array((t["m"] as PackedFloat64Array).slice(j * TS, j * TS + TS))
					new_rho.append_array((t["rho"] as PackedFloat32Array).slice(j * TS, j * TS + TS))
					new_solid.append_array((t["solid"] as PackedByteArray).slice(j * TS, j * TS + TS))
					new_h.append_array((t["h"] as PackedFloat32Array).slice(j * TS, j * TS + TS))
	m = new_m
	rho = new_rho
	solid = new_solid
	var last := _last_blade
	var travel := _last_travel
	_clear_work()
	_last_blade = last
	_last_travel = travel
	h = new_h
	if had:
		# активные ячейки переезжают вместе с окном
		for k in old_queue:
			var i: int = k % nx - shift_cells.x
			var j: int = k / nx - shift_cells.y
			if i > 0 and j > 0 and i < nx - 1 and j < nz - 1:
				var n := j * nx + i
				if queued[n] == 0 and solid[n] == 0:
					queued[n] = 1
					flowing[n] = old_flowing[k]
					queue.append(n)
	changed = true
	window_moves += 1


## Вся масса мира: окно плюс тайлы вне окна.
func world_mass() -> float:
	var total := total_mass()
	for coord: Vector2i in tiles:
		if in_window(coord):
			continue
		for v in (tiles[coord]["m"] as PackedFloat64Array):
			total += v
	return total


func drift_percent() -> float:
	if stored_initial <= 0.0:
		return 0.0
	return (world_mass() - stored_initial) / stored_initial * 100.0


func height_world(x: float, z: float) -> float:
	var k := index_at(x, z)
	if k >= 0:
		return sample_height(x, z)
	var coord := tile_of(x, z)
	if not tiles.has(coord):
		return 0.0
	var t: Dictionary = tiles[coord]
	var i := clampi(int((x - coord.x * TILE_M) / cell), 0, TS - 1)
	var j := clampi(int((z - coord.y * TILE_M) / cell), 0, TS - 1)
	var n := j * TS + i
	return float(t["m"][n]) / (float(t["rho"][n]) * area)


## Брошенный снег может упасть уже за окном - тогда прямо в тайл.
func _land(x: float, z: float, mass: float) -> void:
	var i := int(floor((x - origin_x) / cell))
	var j := int(floor((z - origin_z) / cell))
	if i >= 8 and j >= 8 and i < nx - 8 and j < nz - 8:
		super._land(x, z, mass)
		return
	var coord := tile_of(x, z)
	if not tiles.has(coord) or in_window(coord):
		super._land(x, z, mass)
		return
	var t: Dictionary = tiles[coord]
	var tm: PackedFloat64Array = t["m"]
	var tr: PackedFloat32Array = t["rho"]
	var blocked: PackedByteArray = t["solid"]
	var ci := clampi(int((x - coord.x * TILE_M) / cell), 6, TS - 7)
	var cj := clampi(int((z - coord.y * TILE_M) / cell), 6, TS - 7)
	var ks := PackedInt32Array()
	for dj in range(-6, 7):
		for di in range(-6, 7):
			var k := (cj + dj) * TS + ci + di
			if di * di + dj * dj <= 36 and blocked[k] == 0:
				ks.append(k)
	if ks.is_empty():
		super._land(x, z, mass)
		return
	for k in ks:
		var part := mass / ks.size()
		var vol := tm[k] / tr[k] + part / 240.0
		tm[k] += part
		tr[k] = tm[k] / vol
	t["m"] = tm
	t["rho"] = tr
	t["dirty"] = true
	t.erase("h")


func get_world_state() -> Dictionary:
	land_all()
	flush()
	var out := {}
	for coord: Vector2i in tiles:
		var t: Dictionary = tiles[coord]
		if t["dirty"]:
			out[coord] = [t["m"], t["rho"]]
	return {"tiles": out, "swept": swept_total}


func set_world_state(state: Dictionary) -> bool:
	if not state.has("tiles"):
		return false
	flights.clear()
	airborne_mass = 0.0
	for coord: Vector2i in state["tiles"]:
		if not tiles.has(coord):
			return false
		var t: Dictionary = tiles[coord]
		t["m"] = (state["tiles"][coord][0] as PackedFloat64Array).duplicate()
		t["rho"] = (state["tiles"][coord][1] as PackedFloat32Array).duplicate()
		t.erase("h")
		t["dirty"] = true
	swept_total = state.get("swept", 0.0)
	base = Vector2i(-99999, 0)   # окно перечитается из тайлов
	return true
