extends "res://scripts/swamp.gd"
## POOLROOMS (experiment): náhodně generované bazénové místnosti jako bažina.
## Dědí z bažiny hráče, bodycam a VHS, HUD, vlny zombie, mise a testovací panel (F3); vlastní je jen svět.
##
## Generování: mřížka GRID_N × GRID_N místností po ROOM metrech. Bludiště (náhodná kostra + pár smyček)
## určí průchody, některé sousední místnosti splynou do velké haly. Každá místnost dostane typ
## (bazén, hala se sloupy, šatna, chodba), výšku stropu, podlahu po kotníky ve vodě nebo suchou,
## a světlo (svítí / bliká / nesvítí). Celá mapa má jednu hladinu (WATER_Y = 0), suché místnosti stojí těsně nad ní.
## Modifikátor „výpadek proudu“ (asi pětina výjezdů): svítí jen nouzová světla, zbytek je na baterku.

const ROOM := 14.0
const GRID_N := 5
const WALL_T := 0.4
const WET_FLOOR := -0.3          # voda po kotníky
const DRY_FLOOR := 0.04          # suchá místnost těsně nad hladinou (schod 0,34 m zvládnou i zombie)
const C_TILE := Color(0.955, 0.965, 0.955)
const C_FLOOR := Color(0.93, 0.95, 0.94)
const C_CEIL := Color(0.90, 0.915, 0.91)
const C_POOL := Color(0.64, 0.86, 0.93)
const C_BLUE := Color(0.07, 0.20, 0.46)
const C_GREEN := Color(0.55, 0.78, 0.68)

var indoor := true                # režisér misí: odchod služebním východem místo vrtulníku
var alpha_bonus := 0.0            # bažinák do bazénů nepatří
var power_out := false
var rooms: Array = []             # [i][j] -> Dictionary
var links := {}                   # "i,j|k,l" -> {"door": šířka, "open": celá zeď pryč}
var tile_mat: ShaderMaterial
var exit_pos := Vector3.ZERO
var _exit_lamp: OmniLight3D
var _exit_mat: StandardMaterial3D
var _lights: Array = []           # [světlo, energie, režim (0 svítí, 1 bliká), materiál panelu, fáze]
var _occ := {}                    # mřížka 0,5 m: sloupy a vybavení (volná místa pro mise)
var _body: StaticBody3D
var _half := ROOM * GRID_N * 0.5

func _ready() -> void:
	add_to_group("swamp_main")
	_load_settings()
	var env_seed := OS.get_environment("SWAMP_SEED")
	seed_used = int(env_seed) if env_seed != "" else int(Time.get_unix_time_from_system()) % 1000000
	if Director.next_seed >= 0: seed_used = Director.next_seed
	Director.next_seed = -1
	rng.seed = seed_used
	map_name = "Poolrooms"
	power_out = rng.randf() < 0.2 or OS.get_environment("POOL_DARK") == "1"
	print("Poolrooms: seed ", seed_used, "  výpadek proudu: ", power_out)
	_body = StaticBody3D.new()
	_body.name = "Kolize"
	add_child(_body)
	_make_tile_mat()
	_layout()
	_build_environment()
	_build_rooms()
	_build_water()
	_build_room_lights()
	_build_spawn_room()
	_build_sound()
	_build_player()
	if flashlight:
		# bílé kachle odrážejí mnohem víc než bažina: slabší, ale delší kužel
		flashlight.visible = power_out
		flashlight.light_energy = 4.5
		flashlight.spot_range = 24.0
		flashlight.light_volumetric_fog_energy = 0.3
	_build_post()
	_build_hud()
	if player:
		waves = load("res://scripts/swamp_waves.gd").new()
		add_child(waves)
		waves.setup(self)
		if OS.get_environment("SWAMP_NO_MISSION") != "1":
			missions = Director.new()
			add_child(missions)
			missions.setup(self)
		_say("Poolrooms (experiment)" + (" – výpadek proudu, F baterka" if power_out else "") + ". E použít, T zaměřovač, F3 test, Esc menu.")
	elif OS.get_environment("HLADINA_MISSION") != "":
		missions = Director.new()
		add_child(missions)
		missions.setup_preview(self)
	if OS.get_environment("SWAMP_SHOTS") != "":
		_run_shots.call_deferred()

func mission_pool() -> Array:
	return ["crew", "clear", "cargo", "probes"]

# =================================================================== rozvržení

func _cell_rect(i: int, j: int) -> Rect2:
	return Rect2(-_half + i * ROOM, -_half + j * ROOM, ROOM, ROOM)

func _key(a: Vector2i, b: Vector2i) -> String:
	if a.x > b.x or (a.x == b.x and a.y > b.y):
		var t := a
		a = b
		b = t
	return "%d,%d|%d,%d" % [a.x, a.y, b.x, b.y]

func _layout() -> void:
	# bludiště: náhodné prohledávání do hloubky (kostra) + pár smyček navíc
	var seen := {}
	var stack: Array[Vector2i] = [Vector2i(rng.randi() % GRID_N, rng.randi() % GRID_N)]
	seen[stack[0]] = true
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not stack.is_empty():
		var c: Vector2i = stack[-1]
		var opts := []
		for d in dirs:
			var n: Vector2i = c + d
			if n.x >= 0 and n.y >= 0 and n.x < GRID_N and n.y < GRID_N and not seen.has(n): opts.append(n)
		if opts.is_empty():
			stack.pop_back()
			continue
		var n2: Vector2i = opts[rng.randi() % opts.size()]
		links[_key(c, n2)] = {"door": rng.randf_range(2.2, 3.6), "open": rng.randf() < 0.14}
		seen[n2] = true
		stack.append(n2)
	for i in GRID_N:
		for j in GRID_N:
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var a := Vector2i(i, j)
				var b: Vector2i = a + d
				if b.x >= GRID_N or b.y >= GRID_N or links.has(_key(a, b)): continue
				if rng.randf() < 0.22: links[_key(a, b)] = {"door": rng.randf_range(2.0, 3.0), "open": false}
	# místnosti
	for i in GRID_N:
		var col := []
		for j in GRID_N:
			var r := _cell_rect(i, j)
			var inner := r.grow(-WALL_T * 0.5)
			var roll := rng.randf()
			var kind := "pool" if roll < 0.45 else ("hall" if roll < 0.7 else ("locker" if roll < 0.85 else "plain"))
			var wet := kind != "locker" and rng.randf() < 0.82
			var h := rng.randf_range(3.3, 4.6)
			if kind == "hall": h = rng.randf_range(5.0, 7.5)
			var room := {"i": i, "j": j, "rect": inner, "kind": kind, "floor": WET_FLOOR if wet else DRY_FLOOR,
				"h": h, "pool": Rect2(), "pool_floor": 0.0, "light": 0 if rng.randf() < 0.72 else (1 if rng.randf() < 0.6 else 2)}
			if kind == "pool":
				var pw := rng.randf_range(5.0, ROOM - 4.5)
				var pd := rng.randf_range(4.0, ROOM - 4.5)
				var px := rng.randf_range(inner.position.x + 1.8, inner.end.x - 1.8 - pw)
				var pz := rng.randf_range(inner.position.y + 1.8, inner.end.y - 1.8 - pd)
				room.pool = Rect2(px, pz, pw, pd)
				room.pool_floor = -rng.randf_range(1.4, 2.8)
			col.append(room)
		rooms.append(col)
	# výsadek a cíl: nejvzdálenější místnost po průchodech
	var start := Vector2i(rng.randi() % GRID_N, 0 if rng.randf() < 0.5 else GRID_N - 1)
	var dist := {start: 0}
	var q: Array[Vector2i] = [start]
	var far := start
	while not q.is_empty():
		var c: Vector2i = q.pop_front()
		if dist[c] > dist[far]: far = c
		for d in dirs:
			var n: Vector2i = c + d
			if links.has(_key(c, n)) and not dist.has(n):
				dist[n] = dist[c] + 1
				q.append(n)
	var sr: Dictionary = rooms[start.x][start.y]
	sr.kind = "plain"
	sr.pool = Rect2()
	sr.light = 0
	var sc: Vector2 = (sr.rect as Rect2).get_center()
	spawn = Vector3(sc.x, 0.0, sc.y)
	var gc: Vector2 = (rooms[far.x][far.y].rect as Rect2).get_center()
	goal = Vector3(gc.x, 0.0, gc.y)

func room_at(x: float, z: float) -> Dictionary:
	var i := clampi(floori((x + _half) / ROOM), 0, GRID_N - 1)
	var j := clampi(floori((z + _half) / ROOM), 0, GRID_N - 1)
	return rooms[i][j]

## Výška podlahy (dno bazénu, voda po kotníky, suchá podlaha).
func ground(x: float, z: float) -> float:
	var r := room_at(x, z)
	var pr: Rect2 = r.pool
	if pr.size.x > 0.0 and pr.has_point(Vector2(x, z)): return r.pool_floor
	return r.floor

func height(x: float, z: float) -> float:
	return ground(x, z)

# =================================================================== stavba

func _make_tile_mat() -> void:
	tile_mat = ShaderMaterial.new()
	tile_mat.shader = load("res://shaders/tile.gdshader")
	for p in [["albedo_tex", "tiles_albedo.png"], ["normal_tex", "tiles_normal.png"], ["orm_tex", "tiles_orm.png"], ["caustic_tex", "caustics.png"], ["macro_tex", "macro_noise.png"]]:
		tile_mat.set_shader_parameter(p[0], load("res://textures/" + p[1]))
	tile_mat.set_shader_parameter("hall_rect", Vector4(-_half, _half, -_half, _half))
	tile_mat.set_shader_parameter("sun_slope", Vector2(0.05, 0.08))
	tile_mat.set_shader_parameter("caustic_strength", 0.7)
	tile_mat.set_shader_parameter("bounce_strength", 0.05)

## Kvádr s dlaždicemi (tint, měřítko dlaždic), volitelně pevný.
func tbox(a: Vector3, b: Vector3, tint := C_TILE, solid := true, scale := 1.0) -> MeshInstance3D:
	var size := (b - a).abs()
	if size.x < 0.005 or size.y < 0.005 or size.z < 0.005: return null
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = (a + b) * 0.5
	mi.material_override = tile_mat
	mi.set_instance_shader_parameter("tint", tint)
	mi.set_instance_shader_parameter("tile_scale", scale)
	add_child(mi)
	if solid:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		cs.position = mi.position
		_body.add_child(cs)
	return mi

func _occupy(r: Rect2) -> void:
	var x := floorf(r.position.x * 2.0)
	while x <= ceilf(r.end.x * 2.0):
		var z := floorf(r.position.y * 2.0)
		while z <= ceilf(r.end.y * 2.0):
			_occ[Vector2i(int(x), int(z))] = true
			z += 1.0
		x += 1.0

func _build_rooms() -> void:
	for i in GRID_N:
		for j in GRID_N:
			_build_room(rooms[i][j])
	# zdi mezi místnostmi (s průchody) a obvodové zdi
	for i in GRID_N + 1:
		for j in GRID_N:
			_wall_line(Vector2i(i - 1, j), Vector2i(i, j), true)
	for j in GRID_N + 1:
		for i in GRID_N:
			_wall_line(Vector2i(i, j - 1), Vector2i(i, j), false)

func _build_room(r: Dictionary) -> void:
	var rect: Rect2 = r.rect
	var fy: float = r.floor
	var h: float = r.h
	var pr: Rect2 = r.pool
	var wet := fy < 0.0
	var ftint := C_FLOOR if r.kind != "locker" else C_GREEN.lerp(C_FLOOR, 0.6)
	# podlaha (s dírou pro bazén)
	if pr.size.x > 0.0:
		var parts := [
			Rect2(rect.position.x, rect.position.y, rect.size.x, pr.position.y - rect.position.y),
			Rect2(rect.position.x, pr.end.y, rect.size.x, rect.end.y - pr.end.y),
			Rect2(rect.position.x, pr.position.y, pr.position.x - rect.position.x, pr.size.y),
			Rect2(pr.end.x, pr.position.y, rect.end.x - pr.end.x, pr.size.y)]
		for p in parts:
			if p.size.x > 0.01 and p.size.y > 0.01:
				tbox(Vector3(p.position.x, fy - 0.5, p.position.y), Vector3(p.end.x, fy, p.end.y), ftint, true, 1.0)
		# bazén: dno a stěny v modrých dlaždicích, okraj s tmavým pruhem
		var pf: float = r.pool_floor
		tbox(Vector3(pr.position.x, pf - 0.5, pr.position.y), Vector3(pr.end.x, pf, pr.end.y), C_POOL, true, 1.0)
		tbox(Vector3(pr.position.x - 0.3, pf - 0.5, pr.position.y), Vector3(pr.position.x, fy, pr.end.y), C_POOL, true, 1.0)
		tbox(Vector3(pr.end.x, pf - 0.5, pr.position.y), Vector3(pr.end.x + 0.3, fy, pr.end.y), C_POOL, true, 1.0)
		tbox(Vector3(pr.position.x - 0.3, pf - 0.5, pr.position.y - 0.3), Vector3(pr.end.x + 0.3, fy, pr.position.y), C_POOL, true, 1.0)
		tbox(Vector3(pr.position.x - 0.3, pf - 0.5, pr.end.y), Vector3(pr.end.x + 0.3, fy, pr.end.y + 0.3), C_POOL, true, 1.0)
		# čára na dně a obruba
		tbox(Vector3(pr.get_center().x - 0.15, pf, pr.position.y + 0.8), Vector3(pr.get_center().x + 0.15, pf + 0.01, pr.end.y - 0.8), C_BLUE, false, 1.0)
		for e in [[pr.position.x - 0.12, pr.position.x, pr.position.y - 0.12, pr.end.y + 0.12], [pr.end.x, pr.end.x + 0.12, pr.position.y - 0.12, pr.end.y + 0.12],
				[pr.position.x, pr.end.x, pr.position.y - 0.12, pr.position.y], [pr.position.x, pr.end.x, pr.end.y, pr.end.y + 0.12]]:
			tbox(Vector3(e[0], fy, e[2]), Vector3(e[1], fy + 0.04, e[3]), C_BLUE, false, 0.5)
		# hloubka namalovaná na okraji
		var lbl := Label3D.new()
		lbl.text = "%s m" % String.num(absf(pf - WATER_Y), 1).replace(".", ",")
		lbl.font_size = 64
		lbl.pixel_size = 0.004
		lbl.modulate = Color(0.08, 0.2, 0.5)
		lbl.outline_size = 0
		lbl.rotation = Vector3(-PI * 0.5, 0, 0)
		lbl.position = Vector3(pr.get_center().x, fy + 0.045, pr.position.y - 0.45)
		add_child(lbl)
		# žebřík
		_ladder(Vector3(pr.position.x + 1.0 + rng.randf() * maxf(pr.size.x - 2.0, 0.1), fy, pr.position.y), pf)
	else:
		tbox(Vector3(rect.position.x, fy - 0.5, rect.position.y), Vector3(rect.end.x, fy, rect.end.y), ftint, true, 1.0)
	# strop (bez kolize – hráč na něj nedosáhne a navigace ho nemá vidět)
	tbox(Vector3(rect.position.x, h, rect.position.y), Vector3(rect.end.x, h + 0.3, rect.end.y), C_CEIL, false, 1.4)
	# vybavení podle typu
	match r.kind:
		"hall":
			var step := rng.randf_range(3.2, 4.2)
			var x := rect.position.x + step
			while x < rect.end.x - 1.0:
				var z := rect.position.y + step
				while z < rect.end.y - 1.0:
					var pc := Rect2(x - 0.35, z - 0.35, 0.7, 0.7)
					if not (pr.size.x > 0.0 and pr.grow(0.4).intersects(pc)):
						tbox(Vector3(pc.position.x, fy - 0.1, pc.position.y), Vector3(pc.end.x, h, pc.end.y), C_TILE, true, 0.8)
						_occupy(pc.grow(0.3))
					z += step
				x += step
		"locker":
			# řady skříněk a lavičky (šatna)
			var along := rng.randf() < 0.5
			var n := rng.randi_range(2, 3)
			for k in n:
				var t := (k + 1.0) / (n + 1.0)
				var lr: Rect2
				if along:
					var zc := lerpf(rect.position.y, rect.end.y, t)
					lr = Rect2(rect.position.x + 2.5, zc - 0.3, rect.size.x - 5.0, 0.6)
				else:
					var xc := lerpf(rect.position.x, rect.end.x, t)
					lr = Rect2(xc - 0.3, rect.position.y + 2.5, 0.6, rect.size.y - 5.0)
				tbox(Vector3(lr.position.x, fy, lr.position.y), Vector3(lr.end.x, fy + 1.9, lr.end.y), C_GREEN, true, 0.6)
				_occupy(lr.grow(0.3))
		"plain":
			if rng.randf() < 0.5:
				# lavička u zdi
				var bz := rect.position.y + 0.5
				tbox(Vector3(rect.position.x + 3.0, fy, bz), Vector3(rect.position.x + 6.0, fy + 0.45, bz + 0.45), C_TILE, true, 0.6)
				_occupy(Rect2(rect.position.x + 3.0, bz, 3.0, 0.5).grow(0.3))
	# odtoková mřížka, záchranný kruh
	if wet and rng.randf() < 0.6:
		var g := Vector2(rng.randf_range(rect.position.x + 2, rect.end.x - 2), rng.randf_range(rect.position.y + 2, rect.end.y - 2))
		if not (pr.size.x > 0.0 and pr.grow(0.5).has_point(g)):
			Director.box(self, Vector3(0.5, 0.02, 0.5), Vector3(g.x, fy + 0.01, g.y), Color(0.25, 0.27, 0.28))

func _ladder(edge: Vector3, bottom: float) -> void:
	var chrome := StandardMaterial3D.new()
	chrome.albedo_color = Color(0.9, 0.91, 0.93)
	chrome.metallic = 0.8
	chrome.roughness = 0.22
	for sx in [-0.25, 0.25]:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.025
		cm.bottom_radius = 0.025
		cm.height = edge.y - bottom + 0.9
		mi.mesh = cm
		mi.material_override = chrome
		mi.position = Vector3(edge.x + sx, (edge.y + 0.9 + bottom) * 0.5, edge.z + 0.12)
		add_child(mi)
	var y := edge.y - 0.3
	while y > bottom + 0.2:
		var st := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.5, 0.03, 0.06)
		st.mesh = bm
		st.material_override = chrome
		st.position = Vector3(edge.x, y, edge.z + 0.12)
		add_child(st)
		y -= 0.3

## Zeď mezi dvěma buňkami (nebo obvodová, když jedna leží mimo mapu). Průchod podle links.
func _wall_line(a: Vector2i, b: Vector2i, vertical: bool) -> void:
	var inside_a := a.x >= 0 and a.y >= 0 and a.x < GRID_N and a.y < GRID_N
	var inside_b := b.x >= 0 and b.y >= 0 and b.x < GRID_N and b.y < GRID_N
	var link: Dictionary = links.get(_key(a, b), {}) if inside_a and inside_b else {}
	if link.get("open", false): return
	var h := 0.0
	var fy := 1.0
	for c in [a, b]:
		if c.x >= 0 and c.y >= 0 and c.x < GRID_N and c.y < GRID_N:
			h = maxf(h, rooms[c.x][c.y].h)
			fy = minf(fy, rooms[c.x][c.y].floor)
	var base := -_half + (b.x if vertical else b.y) * ROOM
	var s0 := -_half + (b.y if vertical else b.x) * ROOM
	var s1 := s0 + ROOM
	var y0 := fy - 0.6
	var y1 := h + 0.3
	var mk := func(t0: float, t1: float, yy0: float, yy1: float) -> void:
		if vertical: tbox(Vector3(base - WALL_T * 0.5, yy0, t0), Vector3(base + WALL_T * 0.5, yy1, t1), C_TILE, true, 1.0)
		else: tbox(Vector3(t0, yy0, base - WALL_T * 0.5), Vector3(t1, yy1, base + WALL_T * 0.5), C_TILE, true, 1.0)
	if link.is_empty():
		mk.call(s0 - WALL_T * 0.5, s1 + WALL_T * 0.5, y0, y1)
		return
	var w: float = link.door
	var c := (s0 + s1) * 0.5 + rng.randf_range(-ROOM * 0.25, ROOM * 0.25)
	mk.call(s0 - WALL_T * 0.5, c - w * 0.5, y0, y1)
	mk.call(c + w * 0.5, s1 + WALL_T * 0.5, y0, y1)
	# nadpraží a podlaha v průchodu
	var dh := minf(2.6 + rng.randf() * 0.6, h - 0.2)
	mk.call(c - w * 0.5, c + w * 0.5, fy + dh, y1)
	var ff := -0.5
	if vertical: tbox(Vector3(base - WALL_T * 0.5, fy + ff, c - w * 0.5), Vector3(base + WALL_T * 0.5, fy, c + w * 0.5), C_FLOOR, true, 1.0)
	else: tbox(Vector3(c - w * 0.5, fy + ff, base - WALL_T * 0.5), Vector3(c + w * 0.5, fy, base + WALL_T * 0.5), C_FLOOR, true, 1.0)

# =================================================================== voda

func _build_water() -> void:
	water_mat = ShaderMaterial.new()
	water_mat.shader = load("res://shaders/water.gdshader")
	water_mat.set_shader_parameter("planar_mix", 0.0)
	water_mat.set_shader_parameter("fallback_refl", Color(0.55, 0.62, 0.66) if not power_out else Color(0.03, 0.04, 0.05))
	water_mat.set_shader_parameter("refl_gain", 0.6)
	# jedna hladina přes celou mapu (v suchých místnostech je pod podlahou), po kouscích 14 m
	var grid := 0.35
	var n := int(ROOM / grid)
	for i in GRID_N:
		for j in GRID_N:
			var r := _cell_rect(i, j)
			var verts := PackedVector3Array()
			var idx := PackedInt32Array()
			for z in n + 1:
				for x in n + 1:
					verts.append(Vector3(r.position.x + x * grid, WATER_Y, r.position.y + z * grid))
			for z in n:
				for x in n:
					var a := z * (n + 1) + x
					idx.append_array(PackedInt32Array([a, a + 1, a + n + 1, a + 1, a + n + 2, a + n + 1]))
			var normals := PackedVector3Array()
			normals.resize(verts.size())
			normals.fill(Vector3.UP)
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = verts
			arr[Mesh.ARRAY_NORMAL] = normals
			arr[Mesh.ARRAY_INDEX] = idx
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var mi := MeshInstance3D.new()
			mi.mesh = m
			mi.material_override = water_mat
			mi.layers = 2
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
	# simulace vln (maska: všude voda kromě zdí a suchých místností)
	sim = WaterSim.new()
	sim.fit(Rect2(-_half, -_half, _half * 2.0, _half * 2.0))
	add_child(sim)
	var res: int = sim.res
	var img := Image.create(res, res, false, Image.FORMAT_R8)
	img.fill(Color(0, 0, 0))
	var px := func(v: float, o: float) -> int: return int(round((v - o) / sim.size * res))
	for i in GRID_N:
		for j in GRID_N:
			var rr: Dictionary = rooms[i][j]
			var wet: Rect2 = rr.rect if rr.floor < 0.0 else rr.pool
			if wet.size.x <= 0.0: continue
			var x0: int = px.call(wet.position.x, sim.origin.x)
			var z0: int = px.call(wet.position.y, sim.origin.y)
			img.fill_rect(Rect2i(x0, z0, px.call(wet.end.x, sim.origin.x) - x0, px.call(wet.end.y, sim.origin.y) - z0), Color(1, 1, 1))
	sim.setup(img)
	for m in [tile_mat, water_mat]:
		m.set_shader_parameter("sim_tex", sim.texture)
		m.set_shader_parameter("sim_origin", sim.origin)
		m.set_shader_parameter("sim_size", sim.size)
		m.set_shader_parameter("sim_res", float(res))

# =================================================================== světlo a prostředí

func _build_environment() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0, 0, 0)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.6, 0.72, 0.75) if not power_out else Color(0.2, 0.25, 0.3)
	_env.ambient_light_energy = 0.12 if not power_out else 0.02
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.tonemap_exposure = 1.0
	_env.tonemap_white = 3.0
	_env.ssr_enabled = true
	_env.ssr_max_steps = 48
	_env.ssao_enabled = true
	_env.ssao_intensity = 1.6
	_env.ssil_enabled = not power_out
	_env.glow_enabled = true
	_env.glow_intensity = 0.5
	_env.glow_bloom = 0.04
	_env.volumetric_fog_enabled = true
	_env.volumetric_fog_density = 0.004 if not power_out else 0.02
	_env.volumetric_fog_albedo = Color(0.85, 0.92, 0.95)
	_env.volumetric_fog_length = 40.0
	_env.fog_enabled = true
	_env.fog_light_color = Color(0.55, 0.65, 0.68) if not power_out else Color(0.02, 0.025, 0.03)
	_env.fog_density = 0.004 if not power_out else 0.02
	_env.adjustment_enabled = true
	_env.adjustment_saturation = 0.95
	_env.adjustment_contrast = 1.08
	we.environment = _env
	add_child(we)

func _build_room_lights() -> void:
	for i in GRID_N:
		for j in GRID_N:
			var r: Dictionary = rooms[i][j]
			var rect: Rect2 = r.rect
			var h: float = r.h
			var mode: int = r.light               # 0 svítí, 1 bliká, 2 nesvítí
			if power_out: mode = 2
			var cold := Color(0.9, 0.96, 1.0) if rng.randf() < 0.7 else Color(0.85, 1.0, 0.9)
			var pm := StandardMaterial3D.new()
			pm.albedo_color = Color(0.9, 0.9, 0.9)
			pm.emission_enabled = true
			pm.emission = cold
			pm.emission_energy_multiplier = 0.0 if mode == 2 else 3.0
			# zářivkové panely ve stropě
			var nx := 2 if rect.size.x > 10.0 else 1
			for a in nx:
				for b in 2:
					var c := Vector3(lerpf(rect.position.x, rect.end.x, (a + 1.0) / (nx + 1.0)), h - 0.02, lerpf(rect.position.y, rect.end.y, (b + 1.0) / 3.0))
					var mi := MeshInstance3D.new()
					var bm := BoxMesh.new()
					bm.size = Vector3(0.6, 0.04, 2.2)
					mi.mesh = bm
					mi.material_override = pm
					mi.position = c
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					add_child(mi)
			if mode == 2:
				# nouzové světlo nad průchodem (zelené) v části tmavých místností
				if rng.randf() < 0.4:
					var el := OmniLight3D.new()
					el.light_color = Color(0.2, 1.0, 0.4)
					el.light_energy = 0.7
					el.omni_range = 5.0
					el.light_volumetric_fog_energy = 1.5
					el.position = Vector3(rect.position.x + 0.4, 2.6, rect.get_center().y)
					add_child(el)
					Director.box(self, Vector3(0.05, 0.16, 0.36), el.position + Vector3(-0.15, 0, 0), Color(0.2, 1.0, 0.4), 4.0)
				continue
			var l := OmniLight3D.new()
			l.light_color = cold
			l.light_energy = 1.6 if h < 5.0 else 2.4
			l.omni_range = ROOM * 0.95
			l.omni_attenuation = 1.1
			l.position = Vector3(rect.get_center().x, h - 0.4, rect.get_center().y)
			l.shadow_enabled = rng.randf() < 0.35
			l.light_volumetric_fog_energy = 0.6
			l.light_specular = 0.6
			add_child(l)
			_lights.append([l, l.light_energy, mode, pm, rng.randf() * 10.0])

## Služební východ: vysílačka u dveří ve výchozí místnosti. Po odvysílání se dveře „otevřou“ (zelené světlo).
func _build_spawn_room() -> void:
	var sr := room_at(spawn.x, spawn.z)
	var rect: Rect2 = sr.rect
	var fy: float = sr.floor
	# dveře v zadní zdi (na straně mapy)
	var back_z := rect.position.y if spawn.z < 0.0 else rect.end.y
	var inward := 1.0 if spawn.z < 0.0 else -1.0
	var dx := rect.get_center().x
	exit_pos = Vector3(dx, fy, back_z + inward * 1.3)
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.32, 0.36, 0.34)
	dm.metallic = 0.6
	dm.roughness = 0.45
	var door := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.3, 2.3, 0.08)
	door.mesh = bm
	door.material_override = dm
	door.position = Vector3(dx, fy + 1.15, back_z + inward * 0.06)
	add_child(door)
	var sign := Label3D.new()
	sign.text = "SLUŽEBNÍ VCHOD"
	sign.font_size = 48
	sign.pixel_size = 0.005
	sign.modulate = Color(0.9, 0.9, 0.85)
	sign.position = Vector3(dx, fy + 2.6, back_z + inward * 0.03)
	if inward < 0.0: sign.rotation.y = PI
	add_child(sign)
	_exit_mat = StandardMaterial3D.new()
	_exit_mat.albedo_color = Color(0.2, 0.02, 0.02)
	_exit_mat.emission_enabled = true
	_exit_mat.emission = Color(1.0, 0.1, 0.05)
	_exit_mat.emission_energy_multiplier = 3.0
	var lamp := MeshInstance3D.new()
	var lb := BoxMesh.new()
	lb.size = Vector3(0.16, 0.16, 0.1)
	lamp.mesh = lb
	lamp.material_override = _exit_mat
	lamp.position = Vector3(dx + 0.9, fy + 2.35, back_z + inward * 0.06)
	add_child(lamp)
	_exit_lamp = OmniLight3D.new()
	_exit_lamp.light_color = Color(1.0, 0.1, 0.05)
	_exit_lamp.light_energy = 1.2
	_exit_lamp.omni_range = 5.0
	_exit_lamp.position = lamp.position + Vector3(0, 0, inward * 0.2)
	add_child(_exit_lamp)
	# bedna s vysílačkou
	var cp := Vector3(dx + 2.4, fy, back_z + inward * 1.0)
	Director.box(self, Vector3(0.75, 0.5, 0.5), cp + Vector3(0, 0.25, 0), Color(0.16, 0.2, 0.12))
	radio_node = Director.place_model(self, MD + "army_transmitter.glb", 0.55, cp + Vector3(0, 0.5, 0), 0.4)
	radio_pos = cp + Vector3(0, 0.6, 0)
	cargo_drop = Vector3(dx - 2.4, fy, back_z + inward * 1.6)
	_occupy(Rect2(dx - 3.5, minf(back_z, back_z + inward * 2.5), 7.0, 2.5))
	_reserved.append(spawn)

## Režisér misí zavolá, když se služební východ otevře.
func on_extract_open() -> void:
	_exit_mat.emission = Color(0.1, 1.0, 0.2)
	_exit_lamp.light_color = Color(0.1, 1.0, 0.25)

func extraction_point() -> Vector3:
	return exit_pos

func mission_theme() -> Dictionary:
	return {"dictaphone": MD + "dictaphone.glb", "cargo": MD + "cargo_case.glb"}

## Body pro mise: náhodná místa v místnostech. where: land (mimo bazén), water (v bazénu), any.
func mission_points(n: int, opts := {}) -> Array:
	var out: Array = []
	var sep: float = opts.get("sep", 18.0)
	var min_s: float = opts.get("min_spawn", 18.0)
	var where: String = opts.get("where", "any")
	var clear: float = opts.get("clear", 1.2)
	for pass_i in 6:
		for attempt in 1500:
			if out.size() >= n: break
			var r: Dictionary = rooms[rng.randi() % GRID_N][rng.randi() % GRID_N]
			var rect: Rect2 = (r.rect as Rect2).grow(-1.2)
			var x := rng.randf_range(rect.position.x, rect.end.x)
			var z := rng.randf_range(rect.position.y, rect.end.y)
			var pr: Rect2 = r.pool
			var in_pool := pr.size.x > 0.0 and pr.grow(-0.6).has_point(Vector2(x, z))
			var near_pool := pr.size.x > 0.0 and pr.grow(0.5).has_point(Vector2(x, z))
			if where == "water" and not in_pool: continue
			if where != "water" and near_pool: continue
			if Vector2(x - spawn.x, z - spawn.z).length() < min_s: continue
			var ok := true
			var c := ceili(clear * 2.0)
			for dx in range(-c, c + 1):
				for dz in range(-c, c + 1):
					if _occ.has(Vector2i(floori(x * 2.0) + dx, floori(z * 2.0) + dz)): ok = false
			if not ok: continue
			for q in out:
				if Vector2(q.x - x, q.z - z).length() < sep: ok = false
			for q in _reserved:
				if Vector2(q.x - x, q.z - z).length() < 5.0: ok = false
			if ok: out.append(Vector3(x, ground(x, z), z))
		if out.size() >= n: break
		sep *= 0.75
		min_s *= 0.8
	_reserved.append_array(out)
	return out

# =================================================================== zvuk a průběh

func _build_sound() -> void:
	sfx = Sfx.new()
	add_child(sfx)
	sfx.set_zone("hall")
	sfx.music_volume = 0.22
	var hum := AudioStreamPlayer.new()
	hum.stream = _loop(load("res://audio/buzz.wav" if not power_out else "res://audio/amb_drone.wav"))
	hum.volume_db = -26.0 if not power_out else -20.0
	hum.autoplay = true
	add_child(hum)
	for i in range(1, 7): _steps_water.append(load("res://audio/step_water_%d.wav" % i))
	for i in range(1, 5): _swims.append(load("res://audio/swim_%d.wav" % i))
	for i in range(1, 7): _steps_mud.append(load("res://audio/step_tile_%d.wav" % i))      # suchá podlaha: dlaždice
	# kapání ze stropu
	for k in 10:
		var r: Dictionary = rooms[rng.randi() % GRID_N][rng.randi() % GRID_N]
		var c: Vector2 = (r.rect as Rect2).get_center() + Vector2(rng.randf_range(-4, 4), rng.randf_range(-4, 4))
		var a := AudioStreamPlayer3D.new()
		a.stream = _loop(load("res://audio/drip_%d.wav" % rng.randi_range(1, 6)))
		a.unit_size = 3.0
		a.volume_db = -6.0
		a.position = Vector3(c.x, 0.5, c.y)
		a.autoplay = true
		add_child(a)

func _on_footstep(kind: String, strength: float) -> void:
	var a := AudioStreamPlayer.new()
	match kind:
		"water": a.stream = _steps_water.pick_random(); a.volume_db = -12.0
		"swim": a.stream = _swims.pick_random(); a.volume_db = -10.0
		_: a.stream = _steps_mud.pick_random(); a.volume_db = -14.0
	a.volume_db += linear_to_db(maxf(strength, 0.1)) * 0.5
	a.pitch_scale = rng.randf_range(0.92, 1.08)
	add_child(a)
	a.play()
	a.finished.connect(a.queue_free)

func _process(dt: float) -> void:
	_time += dt
	if _toast_t > 0.0:
		_toast_t -= dt
		_toast.modulate.a = clampf(_toast_t, 0.0, 1.0)
	_update_post(dt)
	# blikající zářivky
	for L in _lights:
		if L[2] != 1: continue
		L[4] += dt
		var ph: float = L[4]
		var on := fmod(ph, 4.3) > 0.5 or fmod(ph * 13.0, 1.0) > 0.6
		if fmod(ph, 11.0) < 1.4: on = fmod(ph * 21.0, 1.0) > 0.5
		(L[0] as OmniLight3D).light_energy = float(L[1]) if on else 0.0
		(L[3] as StandardMaterial3D).emission_energy_multiplier = 3.0 if on else 0.15
