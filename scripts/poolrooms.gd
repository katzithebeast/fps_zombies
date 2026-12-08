extends "res://scripts/swamp.gd"
## POOLROOMS (experiment): náhodně generované bazénové místnosti jako bažina.
## Dědí z bažiny hráče, bodycam a VHS, HUD, vlny zombie, mise a testovací panel (F3); vlastní je jen svět.
##
## Generování: mřížka GRID_N × GRID_N místností po ROOM metrech. Bludiště (náhodná kostra + pár smyček)
## určí průchody, některé sousední místnosti splynou do velké haly. Část místností stojí o patro výš (UP_Y),
## vede k nim schodiště v sousední místnosti a z horního patra jede tobogán dolů do bazénu.
## Každá místnost má typ (bazén, hala se sloupy, šatna, prázdná, schodiště), strop, podlahu po kotníky
## ve vodě nebo suchou, světlo (svítí / bliká / nesvítí) a vybavení (lehátka, plavčík, lana, kruhy).
## Celá mapa má jednu hladinu (WATER_Y = 0); jen „velký bazén“ jde vypustit (mise Vypusť bazén).
## Modifikátor „výpadek proudu“ (asi pětina výjezdů, vždy v misi Obnov proud): svítí jen nouzová světla.

const ROOM := 14.0
const GRID_N := 5
const WALL_T := 0.4
const WET_FLOOR := -0.3          # voda po kotníky
const DRY_FLOOR := 0.04          # suchá místnost těsně nad hladinou (schod 0,34 m zvládnou i zombie)
const UP_Y := 2.6                # podlaha horního patra
const STAIR_RUN := 8.0
const C_TILE := Color(0.86, 0.85, 0.79)       # zašedlé, zažloutlé kachle (jako statická mapa ve tmě)
const C_FLOOR := Color(0.78, 0.77, 0.71)
const C_CEIL := Color(0.62, 0.61, 0.57)
const C_POOL := Color(0.64, 0.86, 0.93)
const C_BLUE := Color(0.07, 0.20, 0.46)
const C_GREEN := Color(0.55, 0.78, 0.68)
const DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var indoor := true                # režisér misí: odchod služebním východem místo vrtulníku
var alpha_bonus := 0.0            # bažinák do bazénů nepatří
var power_out := false
var forced_mission := ""          # misi vybírá mapa předem (výpadek proudu k misi Obnov proud)
var rooms: Array = []             # [i][j] -> Dictionary
var links := {}                   # "i,j|k,l" -> {door, open, c (střed průchodu podél zdi), stairs?}
var holes := {}                   # "i,j|k,l" -> otvor ve zdi pro tobogán {c, w, b, t}
var main_pool: Dictionary = {}    # velký bazén (jde vypustit)
var drain_level := 0.0
var slide: Dictionary = {}        # tobogán {points, start, end}
var tile_mat: ShaderMaterial
var exit_pos := Vector3.ZERO
var _exit_lamp: OmniLight3D
var _exit_mat: StandardMaterial3D
var _lights: Array = []           # {light, energy, mode (0 svítí, 1 bliká), mat, ph, on}
var _emergency: Array = []        # nouzová světla (zhasnou po obnovení proudu)
var _water_cells := {}            # Vector2i -> MeshInstance3D hladiny v buňce
var _occ := {}                    # mřížka 0,5 m: sloupy a vybavení (volná místa pro mise)
var _doors: Array = []            # středy průchodů (vybavení je neblokuje)
var _body: StaticBody3D
var _half := ROOM * GRID_N * 0.5
var _riding := false
var _hum: AudioStreamPlayer

func _ready() -> void:
	add_to_group("swamp_main")
	_begin_loading()
	_load_settings()
	var env_seed := OS.get_environment("SWAMP_SEED")
	seed_used = int(env_seed) if env_seed != "" else int(Time.get_unix_time_from_system()) % 1000000
	if Director.next_seed >= 0: seed_used = Director.next_seed
	Director.next_seed = -1
	rng.seed = seed_used
	map_name = "Poolrooms"
	# mise se vybírá už tady: Obnov proud potřebuje tmu
	var forced := OS.get_environment("HLADINA_MISSION")
	if Director.next_mission != "": forced = Director.next_mission
	forced_mission = forced if forced in mission_pool() else mission_pool()[rng.randi() % mission_pool().size()]
	power_out = forced_mission == "power" or rng.randf() < 0.18 or OS.get_environment("POOL_DARK") == "1"
	print("Poolrooms: seed ", seed_used, "  mise ", forced_mission, "  výpadek proudu: ", power_out)
	_body = StaticBody3D.new()
	_body.name = "Kolize"
	add_child(_body)
	_make_tile_mat()
	_layout()
	_build_environment()
	await _stage("Obkládám místnosti", 0.45)
	_build_rooms()
	var ups := 0
	for col in rooms:
		for r in col: ups += 1 if r.level == 1 else 0
	print("Poolrooms: horní patro %d místností, tobogán %s, velký bazén %s" % [ups, "ano" if not slide.is_empty() else "ne", "ano" if not main_pool.is_empty() else "ne"])
	await _stage("Napouštím bazény", 0.58)
	_build_water()
	_build_room_lights()
	if OS.get_environment("POOL_DRAINED") == "1" and not main_pool.is_empty(): set_drain_level(float(main_pool.pool_floor) + 0.05)      # test: vypuštěný bazén
	await _stage("Rozvěšuji zářivky", 0.68)
	_build_spawn_room()
	_build_slide()
	await _stage("Roztírám krev po kachlích", 0.78)
	_dress()
	_build_sound()
	await _stage("Vysazuji četu", 0.88)
	_build_player()
	if flashlight:
		# bílé kachle odrážejí mnohem víc než bažina: slabší, ale delší kužel
		flashlight.visible = true
		flashlight.light_energy = 6.0
		flashlight.spot_range = 22.0
		flashlight.light_specular = 0.3
		flashlight.light_volumetric_fog_energy = 0.25
	_build_post()
	_build_hud()
	if player:
		preload("res://scripts/player.gd").water_at = water_level_at
		waves = load("res://scripts/swamp_waves.gd").new()
		add_child(waves)
		waves.setup(self)
		preload("res://scripts/zombie.gd").water_at = water_level_at
		if OS.get_environment("SWAMP_NO_MISSION") != "1":
			missions = Director.new()
			add_child(missions)
			missions.setup(self)
			if not slide.is_empty():
				missions.add_action(slide.start, "Sjet tobogánem", 0.25, _ride_slide, true, 2.0)
		if OS.get_environment("POOL_SLIDE_TEST") == "1" and not slide.is_empty():
			get_tree().create_timer(3.0).timeout.connect(_ride_slide)
			get_tree().create_timer(9.0).timeout.connect(func(): print("TOBOGÁN: hráč ", player.global_position.snapped(Vector3.ONE * 0.1), " konec ", (slide.end as Vector3).snapped(Vector3.ONE * 0.1), " plave ", player.swimming))
		_say("Poolrooms (experiment)" + (" – výpadek proudu" if power_out else "") + ". E použít, F baterka, T zaměřovač, F3 test, Esc menu.")
	elif OS.get_environment("HLADINA_MISSION") != "":
		missions = Director.new()
		add_child(missions)
		missions.setup_preview(self)
	if OS.get_environment("SWAMP_SHOTS") != "":
		_run_shots.call_deferred()
	_end_loading()

func mission_pool() -> Array:
	return ["crew", "clear", "cargo", "probes", "drain", "power"]

func _exit_tree() -> void:
	super._exit_tree()
	preload("res://scripts/zombie.gd").water_at = Callable()

# =================================================================== rozvržení

func _cell_rect(i: int, j: int) -> Rect2:
	return Rect2(-_half + i * ROOM, -_half + j * ROOM, ROOM, ROOM)

func _inside(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < GRID_N and c.y < GRID_N

func _key(a: Vector2i, b: Vector2i) -> String:
	if a.x > b.x or (a.x == b.x and a.y > b.y):
		var t := a
		a = b
		b = t
	return "%d,%d|%d,%d" % [a.x, a.y, b.x, b.y]

## Nový průchod: šířka, střed podél zdi (náhodně posunutý), celá zeď pryč (hala).
func _new_link(a: Vector2i, b: Vector2i, w: float, open_chance: float) -> Dictionary:
	var along := -_half + (a.y if a.x != b.x else a.x) * ROOM + ROOM * 0.5
	return {"door": w, "open": rng.randf() < open_chance, "c": along + rng.randf_range(-ROOM * 0.25, ROOM * 0.25)}

func _layout() -> void:
	# bludiště: náhodné prohledávání do hloubky (kostra) + pár smyček navíc
	var seen := {}
	var stack: Array[Vector2i] = [Vector2i(rng.randi() % GRID_N, rng.randi() % GRID_N)]
	seen[stack[0]] = true
	while not stack.is_empty():
		var c: Vector2i = stack[-1]
		var opts := []
		for d in DIRS:
			var n: Vector2i = c + d
			if _inside(n) and not seen.has(n): opts.append(n)
		if opts.is_empty():
			stack.pop_back()
			continue
		var n2: Vector2i = opts[rng.randi() % opts.size()]
		links[_key(c, n2)] = _new_link(c, n2, rng.randf_range(2.2, 3.6), 0.14)
		seen[n2] = true
		stack.append(n2)
	for i in GRID_N:
		for j in GRID_N:
			for d in [Vector2i(1, 0), Vector2i(0, 1)]:
				var a := Vector2i(i, j)
				var b: Vector2i = a + d
				if not _inside(b) or links.has(_key(a, b)): continue
				if rng.randf() < 0.22: links[_key(a, b)] = _new_link(a, b, rng.randf_range(2.0, 3.0), 0.0)
	# místnosti
	for i in GRID_N:
		var col := []
		for j in GRID_N:
			var inner := _cell_rect(i, j).grow(-WALL_T * 0.5)
			var roll := rng.randf()
			var kind := "pool" if roll < 0.45 else ("hall" if roll < 0.7 else ("locker" if roll < 0.85 else "plain"))
			var wet := kind != "locker" and rng.randf() < 0.82
			var room := {"i": i, "j": j, "rect": inner, "kind": kind, "floor": WET_FLOOR if wet else DRY_FLOOR, "level": 0,
				"hgt": rng.randf_range(5.0, 7.5) if kind == "hall" else rng.randf_range(3.3, 4.6),
				"pool": Rect2(), "pool_floor": 0.0, "light": 0 if rng.randf() < 0.72 else (1 if rng.randf() < 0.6 else 2)}
			if kind == "pool": _make_pool(room, rng.randf_range(5.0, ROOM - 4.5), rng.randf_range(4.0, ROOM - 4.5), -rng.randf_range(1.4, 2.8))
			col.append(room)
		rooms.append(col)
	# výsadek na okraji mapy
	var start := Vector2i(rng.randi() % GRID_N, 0 if rng.randf() < 0.5 else GRID_N - 1)
	var sr: Dictionary = rooms[start.x][start.y]
	sr.kind = "plain"
	sr.pool = Rect2()
	sr.light = 0
	_upper_floor(start)
	_main_pool(start)
	_connect_all(start)
	for col in rooms:
		for r in col: r.h = float(r.floor) + float(r.hgt)
	var sc: Vector2 = (sr.rect as Rect2).get_center()
	spawn = Vector3(sc.x, 0.0, sc.y)
	# cíl: nejvzdálenější místnost
	var dist := {start: 0}
	var q: Array[Vector2i] = [start]
	var far := start
	while not q.is_empty():
		var c: Vector2i = q.pop_front()
		if dist[c] > dist[far]: far = c
		for d in DIRS:
			var n: Vector2i = c + d
			if links.has(_key(c, n)) and not dist.has(n):
				dist[n] = dist[c] + 1
				q.append(n)
	var gc: Vector2 = (rooms[far.x][far.y].rect as Rect2).get_center()
	goal = Vector3(gc.x, 0.0, gc.y)

func _make_pool(room: Dictionary, pw: float, pd: float, depth: float) -> void:
	var inner: Rect2 = room.rect
	var px := rng.randf_range(inner.position.x + 1.8, inner.end.x - 1.8 - pw)
	var pz := rng.randf_range(inner.position.y + 1.8, inner.end.y - 1.8 - pd)
	room.kind = "pool"
	room.pool = Rect2(px, pz, pw, pd)
	room.pool_floor = depth

## Horní patro: souvislá skupina 3–5 místností o patro výš, se schodištěm v jedné sousední místnosti.
func _upper_floor(start: Vector2i) -> void:
	for attempt in 30:
		var u0 := Vector2i(rng.randi() % GRID_N, rng.randi() % GRID_N)
		if Vector2(u0).distance_to(Vector2(start)) < 2.0: continue
		var group: Array[Vector2i] = [u0]
		var want := rng.randi_range(3, 5)
		var k := 0
		while group.size() < want and k < 40:
			k += 1
			var c: Vector2i = group[rng.randi() % group.size()]
			var n: Vector2i = c + DIRS[rng.randi() % 4]
			if _inside(n) and not n in group and Vector2(n).distance_to(Vector2(start)) >= 2.0: group.append(n)
		# schodiště: sousední spodní místnost (ne výsadek)
		var cand := []
		for c in group:
			for d in DIRS:
				var n: Vector2i = c + d
				if _inside(n) and not n in group and n != start: cand.append([n, c])
		if cand.is_empty(): continue
		var pick: Array = cand[rng.randi() % cand.size()]
		var s: Vector2i = pick[0]
		var u: Vector2i = pick[1]
		for c in group:
			var r: Dictionary = rooms[c.x][c.y]
			r.level = 1
			r.floor = UP_Y
			r.pool = Rect2()
			if r.kind == "pool": r.kind = "plain" if rng.randf() < 0.5 else "hall"
			if r.kind == "hall": r.hgt = rng.randf_range(4.5, 6.0)
		# všechny průchody mezi patry pryč, kromě schodiště
		for c in group:
			for d in DIRS:
				var n: Vector2i = c + d
				if _inside(n) and not n in group: links.erase(_key(c, n))
		var sroom: Dictionary = rooms[s.x][s.y]
		sroom.kind = "stairs"
		sroom.pool = Rect2()
		sroom.hgt = maxf(float(sroom.hgt), UP_Y - float(sroom.floor) + 3.2)
		var lk := _new_link(s, u, rng.randf_range(2.4, 3.0), 0.0)
		var lo := -_half + (s.y if s.x != u.x else s.x) * ROOM
		lk.c = clampf(lk.c, lo + 3.0, lo + ROOM - 3.0)
		lk.stairs = true
		links[_key(s, u)] = lk
		sroom.stair = {"to": u, "c": lk.c, "w": lk.door}
		return

## Velký bazén (mise Vypusť bazén): suchá místnost se širokým hlubokým bazénem, co nejdál od výsadku.
func _main_pool(start: Vector2i) -> void:
	var best: Dictionary = {}
	var bd := -1.0
	for col in rooms:
		for r in col:
			if r.level != 0 or r.kind == "stairs" or Vector2i(r.i, r.j) == start: continue
			var d := Vector2(r.i - start.x, r.j - start.y).length() + rng.randf() * 1.5
			if d > bd:
				bd = d
				best = r
	if best.is_empty(): return
	best.floor = DRY_FLOOR
	best.light = 0
	best.hgt = maxf(float(best.hgt), 5.0)
	_make_pool(best, ROOM - 4.2, ROOM - 5.0, -2.6)
	best.main = true
	main_pool = best

## Po úpravách pater musí jít projít celou mapu: nedosažitelné místnosti dostanou průchod k sousedovi na stejném patře.
func _connect_all(start: Vector2i) -> void:
	for guard in 40:
		var reach := {start: true}
		var q: Array[Vector2i] = [start]
		while not q.is_empty():
			var c: Vector2i = q.pop_front()
			for d in DIRS:
				var n: Vector2i = c + d
				if _inside(n) and links.has(_key(c, n)) and not reach.has(n):
					reach[n] = true
					q.append(n)
		if reach.size() == GRID_N * GRID_N: return
		var fixed := false
		for i in GRID_N:
			for j in GRID_N:
				var c := Vector2i(i, j)
				if reach.has(c) or fixed: continue
				for d in DIRS:
					var n: Vector2i = c + d
					if _inside(n) and reach.has(n) and rooms[n.x][n.y].level == rooms[i][j].level and not links.has(_key(c, n)):
						links[_key(c, n)] = _new_link(c, n, 2.4, 0.0)
						fixed = true
						break
		if not fixed: return

func room_at(x: float, z: float) -> Dictionary:
	var i := clampi(floori((x + _half) / ROOM), 0, GRID_N - 1)
	var j := clampi(floori((z + _half) / ROOM), 0, GRID_N - 1)
	return rooms[i][j]

## Výška podlahy (dno bazénu, voda po kotníky, suchá podlaha, horní patro, schody).
func ground(x: float, z: float) -> float:
	var r := room_at(x, z)
	var pr: Rect2 = r.pool
	if pr.size.x > 0.0 and pr.has_point(Vector2(x, z)): return r.pool_floor
	if r.has("stair_rect") and (r.stair_rect as Rect2).has_point(Vector2(x, z)):
		return lerpf(r.floor, UP_Y, clampf((Vector2(x, z) - (r.stair_a as Vector2)).dot(r.stair_dir) / STAIR_RUN, 0.0, 1.0))
	return r.floor

func height(x: float, z: float) -> float:
	return ground(x, z)

## Hladina v místě (vypuštěný velký bazén má vlastní).
func water_level_at(p: Vector3) -> float:
	if not main_pool.is_empty() and (main_pool.rect as Rect2).has_point(Vector2(p.x, p.z)): return drain_level
	return WATER_Y

# =================================================================== stavba

func _make_tile_mat() -> void:
	tile_mat = ShaderMaterial.new()
	tile_mat.shader = load("res://shaders/tile.gdshader")
	for p in [["albedo_tex", "tiles_albedo.png"], ["normal_tex", "tiles_normal.png"], ["orm_tex", "tiles_orm.png"], ["caustic_tex", "caustics.png"], ["macro_tex", "macro_noise.png"]]:
		tile_mat.set_shader_parameter(p[0], load("res://textures/" + p[1]))
	tile_mat.set_shader_parameter("hall_rect", Vector4(-_half, _half, -_half, _half))
	tile_mat.set_shader_parameter("sun_slope", Vector2(0.05, 0.08))
	tile_mat.set_shader_parameter("caustic_strength", 0.0)      # žádné světelné odlesky vody na zdech
	tile_mat.set_shader_parameter("bounce_strength", 0.0)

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
	if solid: _solid(Transform3D(Basis(), mi.position), size)
	return mi

func _solid(xf: Transform3D, size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.transform = xf
	_body.add_child(cs)

func _occupy(r: Rect2) -> void:
	var x := floorf(r.position.x * 2.0)
	while x <= ceilf(r.end.x * 2.0):
		var z := floorf(r.position.y * 2.0)
		while z <= ceilf(r.end.y * 2.0):
			_occ[Vector2i(int(x), int(z))] = true
			z += 1.0
		x += 1.0

func _free(r: Rect2) -> bool:
	for d in _doors:
		if r.grow(1.6).has_point(d): return false
	var x := floorf(r.position.x * 2.0)
	while x <= ceilf(r.end.x * 2.0):
		var z := floorf(r.position.y * 2.0)
		while z <= ceilf(r.end.y * 2.0):
			if _occ.has(Vector2i(int(x), int(z))): return false
			z += 1.0
		x += 1.0
	return true

func _pmat(c: Color, rough := 0.5, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _part(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _bm(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b

func _cy(r: float, h: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = h
	c.radial_segments = 10
	return c

func _build_rooms() -> void:
	for k in links:
		var l: Dictionary = links[k]
		var ab: PackedStringArray = (k as String).split("|")
		var a := Vector2i(int(ab[0].get_slice(",", 0)), int(ab[0].get_slice(",", 1)))
		var b := Vector2i(int(ab[1].get_slice(",", 0)), int(ab[1].get_slice(",", 1)))
		var base := -_half + maxi(a.x, b.x) * ROOM if a.x != b.x else -_half + maxi(a.y, b.y) * ROOM
		_doors.append(Vector2(base, l.c) if a.x != b.x else Vector2(l.c, base))
	for i in GRID_N:
		for j in GRID_N:
			_build_room(rooms[i][j])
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
	if r.kind == "stairs": _build_stairs(r)
	if pr.size.x > 0.0:
		for p in [Rect2(rect.position.x, rect.position.y, rect.size.x, pr.position.y - rect.position.y),
				Rect2(rect.position.x, pr.end.y, rect.size.x, rect.end.y - pr.end.y),
				Rect2(rect.position.x, pr.position.y, pr.position.x - rect.position.x, pr.size.y),
				Rect2(pr.end.x, pr.position.y, rect.end.x - pr.end.x, pr.size.y)]:
			if p.size.x > 0.01 and p.size.y > 0.01:
				tbox(Vector3(p.position.x, fy - 0.5, p.position.y), Vector3(p.end.x, fy, p.end.y), ftint, true, 1.0)
		_build_pool(r)
	else:
		tbox(Vector3(rect.position.x, fy - 0.5, rect.position.y), Vector3(rect.end.x, fy, rect.end.y), ftint, true, 1.0)
	# horní patro: pod podlahou plná hmota
	if r.level == 1: tbox(Vector3(rect.position.x, -0.8, rect.position.y), Vector3(rect.end.x, fy - 0.5, rect.end.y), C_TILE, false, 1.0)
	# strop (bez kolize – hráč na něj nedosáhne a navigace ho nemá vidět)
	tbox(Vector3(rect.position.x, h, rect.position.y), Vector3(rect.end.x, h + 0.3, rect.end.y), C_CEIL, false, 1.4)
	match r.kind:
		"hall":
			var step := rng.randf_range(3.2, 4.2)
			var x := rect.position.x + step
			while x < rect.end.x - 1.0:
				var z := rect.position.y + step
				while z < rect.end.y - 1.0:
					var pc := Rect2(x - 0.35, z - 0.35, 0.7, 0.7)
					if not (pr.size.x > 0.0 and pr.grow(0.4).intersects(pc)) and _free(pc):
						tbox(Vector3(pc.position.x, fy - 0.1, pc.position.y), Vector3(pc.end.x, h, pc.end.y), C_TILE, true, 0.8)
						_occupy(pc.grow(0.3))
					z += step
				x += step
		"locker":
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
	_furnish(r)
	if wet and rng.randf() < 0.6:
		var g := Vector2(rng.randf_range(rect.position.x + 2, rect.end.x - 2), rng.randf_range(rect.position.y + 2, rect.end.y - 2))
		if not (pr.size.x > 0.0 and pr.grow(0.5).has_point(g)):
			Director.box(self, Vector3(0.5, 0.02, 0.5), Vector3(g.x, fy + 0.01, g.y), Color(0.25, 0.27, 0.28))

func _build_pool(r: Dictionary) -> void:
	var pr: Rect2 = r.pool
	var fy: float = r.floor
	var pf: float = r.pool_floor
	tbox(Vector3(pr.position.x, pf - 0.5, pr.position.y), Vector3(pr.end.x, pf, pr.end.y), C_POOL, true, 1.0)
	tbox(Vector3(pr.position.x - 0.3, pf - 0.5, pr.position.y), Vector3(pr.position.x, fy, pr.end.y), C_POOL, true, 1.0)
	tbox(Vector3(pr.end.x, pf - 0.5, pr.position.y), Vector3(pr.end.x + 0.3, fy, pr.end.y), C_POOL, true, 1.0)
	tbox(Vector3(pr.position.x - 0.3, pf - 0.5, pr.position.y - 0.3), Vector3(pr.end.x + 0.3, fy, pr.position.y), C_POOL, true, 1.0)
	tbox(Vector3(pr.position.x - 0.3, pf - 0.5, pr.end.y), Vector3(pr.end.x + 0.3, fy, pr.end.y + 0.3), C_POOL, true, 1.0)
	tbox(Vector3(pr.get_center().x - 0.15, pf, pr.position.y + 0.8), Vector3(pr.get_center().x + 0.15, pf + 0.01, pr.end.y - 0.8), C_BLUE, false, 1.0)
	for e in [[pr.position.x - 0.12, pr.position.x, pr.position.y - 0.12, pr.end.y + 0.12], [pr.end.x, pr.end.x + 0.12, pr.position.y - 0.12, pr.end.y + 0.12],
			[pr.position.x, pr.end.x, pr.position.y - 0.12, pr.position.y], [pr.position.x, pr.end.x, pr.end.y, pr.end.y + 0.12]]:
		tbox(Vector3(e[0], fy, e[2]), Vector3(e[1], fy + 0.04, e[3]), C_BLUE, false, 0.5)
	var lbl := Label3D.new()
	lbl.text = "%s m" % String.num(absf(pf - WATER_Y), 1).replace(".", ",")
	lbl.font_size = 64
	lbl.pixel_size = 0.004
	lbl.modulate = Color(0.08, 0.2, 0.5)
	lbl.rotation = Vector3(-PI * 0.5, 0, 0)
	lbl.position = Vector3(pr.get_center().x, fy + 0.045, pr.position.y - 0.45)
	add_child(lbl)
	for k in (2 if r.get("main", false) else 1):
		_ladder(Vector3(pr.position.x + 1.0 + rng.randf() * maxf(pr.size.x - 2.0, 0.1), fy, pr.position.y), pf)

func _ladder(edge: Vector3, bottom: float) -> void:
	var chrome := _pmat(Color(0.9, 0.91, 0.93), 0.22, 0.8)
	for sx in [-0.25, 0.25]:
		_part(self, _cy(0.025, edge.y - bottom + 0.9), chrome, Vector3(edge.x + sx, (edge.y + 0.9 + bottom) * 0.5, edge.z + 0.12))
	var y := edge.y - 0.3
	while y > bottom + 0.2:
		_part(self, _bm(Vector3(0.5, 0.03, 0.06)), chrome, Vector3(edge.x, y, edge.z + 0.12))
		y -= 0.3
	_occupy(Rect2(edge.x - 0.5, edge.z - 0.5, 1.0, 1.0))

## Schodiště v místnosti ke dveřím do horního patra (viditelné schody, kolize jako šikmá rampa).
func _build_stairs(r: Dictionary) -> void:
	var st: Dictionary = r.stair
	var u: Vector2i = st.to
	var d := Vector2(u - Vector2i(r.i, r.j))                  # směr ke dveřím
	var rect: Rect2 = r.rect
	var w: float = st.w
	var c: float = st.c
	var fy: float = r.floor
	var sgn := d.x + d.y
	var wall_at := (rect.end.x if d.x > 0 else rect.position.x) if d.x != 0 else (rect.end.y if d.y > 0 else rect.position.y)
	var top := wall_at - sgn * 1.3                           # začátek podesty
	var bottom := top - sgn * STAIR_RUN
	var n := int(ceil((UP_Y - fy) / 0.19))
	for k in n:
		var t0 := bottom + (top - bottom) * (float(k) / n)
		var t1 := bottom + (top - bottom) * (float(k + 1) / n)
		var y := fy + (UP_Y - fy) * (float(k + 1) / n)
		var a := minf(t0, t1)
		var b := maxf(t0, t1)
		if d.x != 0: tbox(Vector3(a, fy - 0.3, c - w * 0.5), Vector3(b, y, c + w * 0.5), C_TILE, false, 0.6)
		else: tbox(Vector3(c - w * 0.5, fy - 0.3, a), Vector3(c + w * 0.5, y, b), C_TILE, false, 0.6)
	var la := minf(top, wall_at)
	var lb := maxf(top, wall_at)
	if d.x != 0: tbox(Vector3(la, fy - 0.3, c - w * 0.5), Vector3(lb, UP_Y, c + w * 0.5), C_TILE, true, 0.6)
	else: tbox(Vector3(c - w * 0.5, fy - 0.3, la), Vector3(c + w * 0.5, UP_Y, lb), C_TILE, true, 0.6)
	# šikmá rampa (kolize i navigace): deska natočená tak, že stoupá směrem ke dveřím
	var rise := UP_Y - fy
	var ang := atan2(rise, STAIR_RUN)
	var len := sqrt(rise * rise + STAIR_RUN * STAIR_RUN)
	var mid := (bottom + top) * 0.5
	var center := Vector3(mid, fy + rise * 0.5 - 0.1, c) if d.x != 0 else Vector3(c, fy + rise * 0.5 - 0.1, mid)
	var basis := Basis(Vector3.BACK, ang * sgn) if d.x != 0 else Basis(Vector3.RIGHT, -ang * sgn)
	_solid(Transform3D(basis, center), Vector3(len, 0.2, w) if d.x != 0 else Vector3(w, 0.2, len))
	var chrome := _pmat(Color(0.9, 0.91, 0.93), 0.22, 0.8)
	for side in [-1.0, 1.0]:
		var pts: Array[Vector3] = []
		for k in 5:
			var t := bottom + (top - bottom) * k / 4.0
			var y := fy + (UP_Y - fy) * k / 4.0 + 0.95
			pts.append(Vector3(t, y, c + side * (w * 0.5 + 0.05)) if d.x != 0 else Vector3(c + side * (w * 0.5 + 0.05), y, t))
		tube(pts, 0.025, chrome, 6, 2)
	r.stair_a = Vector2(bottom, c) if d.x != 0 else Vector2(c, bottom)
	r.stair_dir = d
	var sr := Rect2(Vector2(minf(bottom, wall_at), c - w * 0.5), Vector2(absf(wall_at - bottom), w)) if d.x != 0 else Rect2(Vector2(c - w * 0.5, minf(bottom, wall_at)), Vector2(w, absf(wall_at - bottom)))
	r.stair_rect = sr
	_occupy(sr.grow(0.6))

## Vybavení: lehátka u zdí, plavčíkovská sedačka u bazénu, dělicí lana, záchranné kruhy.
func _furnish(r: Dictionary) -> void:
	var rect: Rect2 = r.rect
	var fy: float = r.floor
	var pr: Rect2 = r.pool
	if pr.size.x > 0.0:
		if rng.randf() < 0.65:
			var corner := Vector2(pr.position.x - 1.0 if rng.randf() < 0.5 else pr.end.x + 1.0, pr.position.y - 1.0 if rng.randf() < 0.5 else pr.end.y + 1.0)
			var cr := Rect2(corner - Vector2(0.5, 0.5), Vector2(1.0, 1.0))
			# jen kde je ochoz dost široký (jinak sedačka ucpe cestu kolem bazénu)
			var gap_x := minf(absf(corner.x - rect.position.x), absf(rect.end.x - corner.x))
			var gap_z := minf(absf(corner.y - rect.position.y), absf(rect.end.y - corner.y))
			var walk_x := minf(pr.position.x - rect.position.x, rect.end.x - pr.end.x)
			var walk_z := minf(pr.position.y - rect.position.y, rect.end.y - pr.end.y)
			if rect.grow(-0.3).encloses(cr) and _free(cr) and walk_x > 2.6 and walk_z > 2.6 and gap_x > 0.9 and gap_z > 0.9:
				_lifeguard_chair(Vector3(corner.x, fy, corner.y), atan2(pr.get_center().x - corner.x, pr.get_center().y - corner.y))
				_occupy(cr.grow(0.2))
		var long_x := pr.size.x >= pr.size.y
		var lane_len := pr.size.x if long_x else pr.size.y
		var across := pr.size.y if long_x else pr.size.x
		if lane_len >= 7.0:
			var cnt := int(across / 2.4) - 1
			for k in cnt:
				_lane_rope(pr, long_x, across / (cnt + 1) * (k + 1), r)
	if r.kind in ["pool", "plain"] and r.level == 0:
		var n := rng.randi_range(2, 4)
		var tries := 0
		while n > 0 and tries < 20:
			tries += 1
			var side := rng.randi() % 4
			var t := rng.randf_range(1.5, ROOM - 3.0)
			var p: Vector2
			var yaw: float
			match side:
				0:
					p = Vector2(rect.position.x + t, rect.position.y + 0.6)
					yaw = 0.0
				1:
					p = Vector2(rect.position.x + t, rect.end.y - 0.6)
					yaw = PI
				2:
					p = Vector2(rect.position.x + 0.6, rect.position.y + t)
					yaw = PI * 0.5
				_:
					p = Vector2(rect.end.x - 0.6, rect.position.y + t)
					yaw = -PI * 0.5
			var lr := Rect2(p - Vector2(0.9, 0.9), Vector2(1.8, 1.8))
			if pr.size.x > 0.0 and pr.grow(1.5).intersects(lr): continue
			if not _free(lr): continue
			_lounger(Vector3(p.x, fy, p.y), yaw)
			_occupy(lr.grow(-0.3))
			n -= 1
	if pr.size.x > 0.0 or rng.randf() < 0.2:
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 0.2
		tm.outer_radius = 0.33
		ring.mesh = tm
		var rm := ShaderMaterial.new()
		rm.shader = _stripe_shader()
		ring.material_override = rm
		ring.position = Vector3(rng.randf_range(rect.position.x + 2.0, rect.end.x - 2.0), fy + 1.55, rect.position.y + 0.13)
		ring.rotation.x = PI * 0.5
		add_child(ring)

var _stripes: Shader
func _stripe_shader() -> Shader:
	if _stripes == null:
		_stripes = Shader.new()
		_stripes.code = "shader_type spatial;\nvarying vec3 lp;\nvoid vertex(){ lp = VERTEX; }\nvoid fragment(){ float a = atan(lp.z, lp.x); float s = step(0.0, sin(a * 4.0)); ALBEDO = mix(vec3(0.85,0.1,0.08), vec3(0.93,0.92,0.88), s); ROUGHNESS = 0.45; }\n"
	return _stripes

func _lifeguard_chair(pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	add_child(root)
	root.position = pos
	root.rotation.y = yaw + PI
	var white := _pmat(Color(0.92, 0.92, 0.9), 0.5)
	var red := _pmat(Color(0.75, 0.12, 0.1), 0.5)
	for leg in [Vector3(-0.35, 0, -0.3), Vector3(0.35, 0, -0.3), Vector3(-0.35, 0, 0.3), Vector3(0.35, 0, 0.3)]:
		_part(root, _cy(0.035, 2.0), white, leg + Vector3(0, 1.0, 0))
	for y in [0.5, 1.0, 1.5]:
		_part(root, _bm(Vector3(0.75, 0.04, 0.12)), white, Vector3(0, y, 0.3))
	_part(root, _bm(Vector3(0.8, 0.06, 0.7)), red, Vector3(0, 2.0, 0))
	_part(root, _bm(Vector3(0.8, 0.6, 0.06)), red, Vector3(0, 2.3, -0.33))
	_solid(Transform3D(Basis(Vector3.UP, root.rotation.y), pos + Vector3(0, 1.0, 0)), Vector3(0.85, 2.0, 0.75))

func _lounger(pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	add_child(root)
	root.position = pos
	root.rotation.y = yaw + rng.randf_range(-0.1, 0.1)       # podél zdi (kolmo by ucpalo ochoz)
	var plastic := _pmat(Color(0.95, 0.93, 0.88) if rng.randf() < 0.7 else Color(0.35, 0.55, 0.75), 0.45)
	_part(root, _bm(Vector3(1.4, 0.05, 0.6)), plastic, Vector3(0.1, 0.32, 0))
	_part(root, _bm(Vector3(0.6, 0.05, 0.6)), plastic, Vector3(-0.85, 0.55, 0), Vector3(0, 0, -0.6))
	for lx in [-0.5, 0.65]:
		for lz in [-0.25, 0.25]:
			_part(root, _cy(0.02, 0.32), plastic, Vector3(lx, 0.16, lz))
	_solid(Transform3D(Basis(Vector3.UP, root.rotation.y), pos + Vector3(0, 0.3, 0)), Vector3(1.9, 0.6, 0.62))

## Dělicí lano: plováky na hladině (u velkého bazénu klesají s vodou).
func _lane_rope(pr: Rect2, long_x: bool, off: float, r: Dictionary) -> void:
	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var len := pr.size.x if long_x else pr.size.y
	var t := 0.15
	var i := 0
	while t < len - 0.15:
		var sag := sin(t / len * PI) * 0.06
		var p := Vector3(pr.position.x + t, 0.01, pr.position.y + off + sag) if long_x else Vector3(pr.position.x + off + sag, 0.01, pr.position.y + t)
		xforms.append(Transform3D(Basis(Vector3.RIGHT, PI / 2).rotated(Vector3.UP, (PI / 2 if long_x else 0.0) + rng.randf_range(-0.05, 0.05)), p))
		var edge := t < 1.3 or t > len - 1.3
		colors.append(Color(0.12, 0.25, 0.75) if edge else (Color(0.8, 0.1, 0.08) if i % 2 == 0 else Color(0.92, 0.9, 0.85)))
		t += 0.14
		i += 1
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.055
	mesh.bottom_radius = 0.055
	mesh.height = 0.11
	mesh.radial_segments = 8
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.45
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for k in xforms.size():
		mm.set_instance_transform(k, xforms[k])
		mm.set_instance_color(k, colors[k])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if r.get("main", false): r.ropes = r.get("ropes", []) + [mmi]
	add_child(mmi)

## Trubka podél bodů (zábradlí, tobogán).
func tube(points: Array[Vector3], radius: float, mat: Material, seg := 10, sub := 8) -> MeshInstance3D:
	var pts: Array[Vector3] = []
	for i in points.size() - 1:
		var p0 := points[maxi(i - 1, 0)]
		var p1 := points[i]
		var p2 := points[i + 1]
		var p3 := points[mini(i + 2, points.size() - 1)]
		for s in sub: pts.append(p1.cubic_interpolate(p2, p0, p3, float(s) / sub))
	pts.append(points[-1])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in pts.size():
		var tg := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var n1 := Vector3.RIGHT
		if absf(tg.dot(n1)) > 0.9: n1 = Vector3.UP
		n1 = (n1 - tg * tg.dot(n1)).normalized()
		var n2 := tg.cross(n1)
		for j in seg:
			var a := TAU * j / seg
			var n := n1 * cos(a) + n2 * sin(a)
			st.set_normal(n)
			st.add_vertex(pts[i] + n * radius)
	for i in pts.size() - 1:
		for j in seg:
			var a := i * seg + j
			var b := i * seg + (j + 1) % seg
			st.add_index(a); st.add_index(a + seg); st.add_index(b)
			st.add_index(b); st.add_index(a + seg); st.add_index(b + seg)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	add_child(mi)
	return mi

## Zeď mezi dvěma buňkami (nebo obvodová). Otvor = průchod (links) nebo díra pro tobogán (holes).
func _wall_line(a: Vector2i, b: Vector2i, vertical: bool) -> void:
	var both := _inside(a) and _inside(b)
	var link: Dictionary = links.get(_key(a, b), {}) if both else {}
	if link.get("open", false):
		# splynulé místnosti: pruh podlahy místo zdi (u různých podlah mezischod) a zeď mezi různě vysokými stropy
		var ra: Dictionary = rooms[a.x][a.y]
		var rb: Dictionary = rooms[b.x][b.y]
		var fb := (float(ra.floor) + float(rb.floor)) * 0.5
		var bs := -_half + (b.x if vertical else b.y) * ROOM
		var t0 := -_half + (b.y if vertical else b.x) * ROOM + WALL_T * 0.5
		var t1 := t0 + ROOM - WALL_T
		if vertical: tbox(Vector3(bs - WALL_T * 0.5, fb - 0.5, t0), Vector3(bs + WALL_T * 0.5, fb, t1), C_FLOOR, true, 1.0)
		else: tbox(Vector3(t0, fb - 0.5, bs - WALL_T * 0.5), Vector3(t1, fb, bs + WALL_T * 0.5), C_FLOOR, true, 1.0)
		var hl := minf(ra.h, rb.h)
		var hh := maxf(ra.h, rb.h) + 0.3
		if vertical: tbox(Vector3(bs - WALL_T * 0.5, hl, t0 - WALL_T * 0.5), Vector3(bs + WALL_T * 0.5, hh, t1 + WALL_T * 0.5), C_TILE, false, 1.0)
		else: tbox(Vector3(t0 - WALL_T * 0.5, hl, bs - WALL_T * 0.5), Vector3(t1 + WALL_T * 0.5, hh, bs + WALL_T * 0.5), C_TILE, false, 1.0)
		return
	var h := 0.0
	var fy := 9.0
	var fmax := -9.0
	for c in [a, b]:
		if _inside(c):
			h = maxf(h, rooms[c.x][c.y].h)
			fy = minf(fy, rooms[c.x][c.y].floor)
			fmax = maxf(fmax, rooms[c.x][c.y].floor)
	var base := -_half + (b.x if vertical else b.y) * ROOM
	var s0 := -_half + (b.y if vertical else b.x) * ROOM
	var s1 := s0 + ROOM
	var y0 := fy - 0.6
	var y1 := h + 0.3
	var mk := func(t0: float, t1: float, yy0: float, yy1: float) -> void:
		if t1 - t0 < 0.01 or yy1 - yy0 < 0.01: return
		if vertical: tbox(Vector3(base - WALL_T * 0.5, yy0, t0), Vector3(base + WALL_T * 0.5, yy1, t1), C_TILE, true, 1.0)
		else: tbox(Vector3(t0, yy0, base - WALL_T * 0.5), Vector3(t1, yy1, base + WALL_T * 0.5), C_TILE, true, 1.0)
	var op: Dictionary = {}
	if not link.is_empty():
		# mezi suchou a mokrou místností mezischod v průchodu (dva schody po 17 cm zvládnou i zombie)
		var bottom := UP_Y if link.get("stairs", false) else (fy + fmax) * 0.5
		if not link.get("stairs", false):
			# průchod mezi dvěma místnostmi horního patra
			var lv := true
			for c in [a, b]: lv = lv and rooms[c.x][c.y].level == 1
			if lv: bottom = UP_Y
		op = {"c": link.c, "w": link.door, "b": bottom, "t": bottom + minf(2.6 + rng.randf() * 0.5, h - bottom - 0.2), "floor": true}
	elif both and holes.has(_key(a, b)):
		op = holes[_key(a, b)]
	if op.is_empty():
		mk.call(s0 - WALL_T * 0.5, s1 + WALL_T * 0.5, y0, y1)
		return
	var c: float = op.c
	var w: float = op.w
	mk.call(s0 - WALL_T * 0.5, c - w * 0.5, y0, y1)
	mk.call(c + w * 0.5, s1 + WALL_T * 0.5, y0, y1)
	mk.call(c - w * 0.5, c + w * 0.5, op.t, y1)
	mk.call(c - w * 0.5, c + w * 0.5, y0, op.b - (0.5 if op.has("floor") else 0.0))
	if op.has("floor"):
		if vertical: tbox(Vector3(base - WALL_T * 0.5, op.b - 0.5, c - w * 0.5), Vector3(base + WALL_T * 0.5, op.b, c + w * 0.5), C_FLOOR, true, 1.0)
		else: tbox(Vector3(c - w * 0.5, op.b - 0.5, base - WALL_T * 0.5), Vector3(c + w * 0.5, op.b, base + WALL_T * 0.5), C_FLOOR, true, 1.0)

# =================================================================== tobogán

## Z horního patra přes díru ve zdi dolů do bazénu v sousední místnosti.
func _plan_slide() -> void:
	for col in rooms:
		for u in col:
			if u.level != 1: continue
			for d in DIRS:
				var n: Vector2i = Vector2i(u.i, u.j) + d
				if not _inside(n): continue
				var p: Dictionary = rooms[n.x][n.y]
				if p.level != 0 or (p.pool as Rect2).size.x <= 0.0 or links.has(_key(Vector2i(u.i, u.j), n)) or p.get("main", false): continue
				p.h = maxf(float(p.h), float(p.floor) + 4.9)
				var along := -_half + (n.y if d.x != 0 else n.x) * ROOM + ROOM * 0.5 + rng.randf_range(-2.5, 2.5)
				holes[_key(Vector2i(u.i, u.j), n)] = {"c": along, "w": 1.3, "b": UP_Y + 0.05, "t": UP_Y + 1.35}
				var wallc := -_half + maxi(u.i, n.x) * ROOM if d.x != 0 else -_half + maxi(u.j, n.y) * ROOM
				var dv := Vector3(d.x, 0, d.y)
				var lat := Vector3(-d.y, 0, d.x)
				var cross := Vector3(wallc, UP_Y + 0.7, along) if d.x != 0 else Vector3(along, UP_Y + 0.7, wallc)
				var pr: Rect2 = p.pool
				var e2 := pr.get_center() + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1))
				var end := Vector3(e2.x, 0.45, e2.y)
				var mid := cross + dv * 3.0 + lat * 2.0
				mid.y = UP_Y - 0.4
				var mid2 := (mid + end) * 0.5 - lat * 1.5
				mid2.y = 1.3
				var st := cross - dv * 3.2
				slide = {"points": [st, cross - dv * 0.5, cross + dv * 1.2, mid, mid2, end], "start": Vector3(st.x, UP_Y, st.z), "end": end}
				_occupy(Rect2(Vector2(st.x, st.z) - Vector2(1.5, 1.5), Vector2(3, 3)))
				return

func _build_slide() -> void:
	if slide.is_empty(): return
	var pts: Array[Vector3] = []
	for p in slide.points: pts.append(p)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.16, 0.26, 0.34)      # vybledlý, ušmudlaný plast
	m.roughness = 0.7
	m.detail_enabled = true
	m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
	var grime := NoiseTexture2D.new()
	var fn := FastNoiseLite.new()
	fn.frequency = 0.02
	grime.noise = fn
	grime.color_ramp = Gradient.new()
	grime.color_ramp.set_color(0, Color(0.35, 0.3, 0.25))
	grime.color_ramp.set_color(1, Color(1, 1, 1))
	m.detail_albedo = grime
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.6, 0.6, 0.6)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	tube(pts, 0.5, m, 14, 10)
	var lbl := Label3D.new()
	lbl.text = "TOBOGÁN"
	lbl.font_size = 48
	lbl.pixel_size = 0.005
	lbl.modulate = Color(0.95, 0.85, 0.2)
	lbl.position = (slide.points[0] as Vector3) + Vector3(0, 1.0, 0)
	lbl.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	add_child(lbl)

## Jízda tobogánem: hráč projede trubkou a žbluňkne do bazénu.
func _ride_slide() -> void:
	if _riding or player == null: return
	_riding = true
	player.set_physics_process(false)
	player.control_enabled = false
	player.weapon.holster()
	var pts: Array = slide.points
	var curve := Curve3D.new()
	for k in pts.size():
		var p: Vector3 = pts[k]
		var tg := ((pts[mini(k + 1, pts.size() - 1)] as Vector3) - (pts[maxi(k - 1, 0)] as Vector3)) * 0.25
		curve.add_point(p, -tg, tg)
	var length := curve.get_baked_length()
	var sl := AudioStreamPlayer.new()
	sl.stream = load("res://audio/amb_water.wav")
	sl.volume_db = -6.0
	sl.pitch_scale = 1.6
	add_child(sl)
	sl.play()
	var tw := create_tween()
	tw.tween_method(func(dd: float):
		var p := curve.sample_baked(dd)
		var q := curve.sample_baked(minf(dd + 0.6, length))
		var f := (q - p).normalized()
		player.teleport(p - Vector3(0, 0.9, 0), atan2(-f.x, -f.z), clampf(asin(clampf(f.y, -1.0, 1.0)), -0.9, 0.3)), 0.0, length, length / 9.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(func():
		sl.queue_free()
		player.set_physics_process(true)
		player.control_enabled = true
		player.weapon.switch_to(player.weapon.current)
		var e: Vector3 = slide.end
		player.teleport(e + Vector3(0, -0.6, 0), player.yaw, 0.0)
		_on_splash(1.4)
		if sim: sim.add_impulse(Vector2(e.x, e.z), 1.2, -3.0)
		_riding = false
		if missions:
			for a in missions._acts:
				if a.text == "Sjet tobogánem": a.on = true)

# =================================================================== voda

func _build_water() -> void:
	water_mat = ShaderMaterial.new()
	water_mat.shader = load("res://shaders/water.gdshader")
	water_mat.set_shader_parameter("planar_mix", 0.0)
	water_mat.set_shader_parameter("refl_gain", 0.6)
	_apply_power_env(not power_out)
	# jedna hladina přes celou mapu (v suchých místnostech je pod podlahou), po buňkách 14 m
	var grid := 0.35
	var n := int(ROOM / grid)
	for i in GRID_N:
		for j in GRID_N:
			if rooms[i][j].level == 1: continue
			var r := _cell_rect(i, j)
			var verts := PackedVector3Array()
			var idx := PackedInt32Array()
			for z in n + 1:
				for x in n + 1:
					verts.append(Vector3(r.position.x + x * grid, 0.0, r.position.y + z * grid))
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
			mi.position.y = WATER_Y
			add_child(mi)
			_water_cells[Vector2i(i, j)] = mi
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
			if rr.level == 1: continue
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

## Mise Vypusť bazén: hladina velkého bazénu (a jeho lana) klesá.
func set_drain_level(y: float) -> void:
	drain_level = y
	if main_pool.is_empty(): return
	var mi: MeshInstance3D = _water_cells.get(Vector2i(main_pool.i, main_pool.j))
	if mi: mi.position.y = y
	for rope in main_pool.get("ropes", []): (rope as Node3D).position.y = y - WATER_Y

# =================================================================== světlo a prostředí

func _build_environment() -> void:
	_plan_slide()
	# stejné jako statická mapa: skoro tma, ACES, globální osvětlení, hustý vzduch, krvavá voda
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.012, 0.018, 0.04)
	sky_mat.sky_horizon_color = Color(0.04, 0.055, 0.09)
	sky_mat.ground_bottom_color = Color(0.01, 0.012, 0.02)
	sky_mat.ground_horizon_color = Color(0.04, 0.055, 0.09)
	sky_mat.sky_energy_multiplier = 0.03
	var sky := Sky.new()
	sky.sky_material = sky_mat
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0, 0, 0)
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.3, 0.32, 0.35)
	_env.ambient_light_energy = 0.012
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_white = 6.0
	_env.tonemap_exposure = 1.0
	_env.sdfgi_enabled = true
	_env.sdfgi_use_occlusion = true
	_env.sdfgi_bounce_feedback = 0.6
	_env.sdfgi_cascades = 4
	_env.sdfgi_min_cell_size = 0.2
	_env.sdfgi_energy = 0.35
	_env.ssr_enabled = true
	_env.ssr_max_steps = 64
	_env.ssr_fade_in = 0.15
	_env.ssr_fade_out = 1.2
	_env.ssr_depth_tolerance = 0.06
	_env.ssao_enabled = true
	_env.ssao_radius = 1.1
	_env.ssao_intensity = 2.2
	_env.ssao_power = 1.6
	_env.ssao_detail = 0.6
	_env.ssao_light_affect = 0.15
	_env.ssil_enabled = true
	_env.ssil_radius = 5.0
	_env.glow_enabled = true
	_env.glow_intensity = 0.24
	_env.glow_bloom = 0.0
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	_env.glow_hdr_threshold = 1.8
	for i in 7: _env.set_glow_level(i, [0.0, 0.5, 1.0, 0.7, 0.35, 0.0, 0.0][i])
	_env.volumetric_fog_enabled = true
	_env.volumetric_fog_density = 0.012
	_env.volumetric_fog_albedo = Color(0.62, 0.58, 0.5)
	_env.volumetric_fog_anisotropy = 0.25
	_env.volumetric_fog_length = 42.0
	_env.volumetric_fog_gi_inject = 0.0
	_env.volumetric_fog_ambient_inject = 0.0
	_env.volumetric_fog_temporal_reprojection_enabled = true
	_env.adjustment_enabled = true
	_env.adjustment_contrast = 1.08
	_env.adjustment_saturation = 1.08
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)

## Voda zkalená krví (stejně jako statická mapa): rychle pohlcuje světlo, dno se ztrácí v načervenalé černi.
func _apply_power_env(_lit: bool) -> void:
	if water_mat:
		water_mat.set_shader_parameter("absorb", Vector3(0.75, 1.45, 1.5))
		water_mat.set_shader_parameter("scatter_color", Color(0.08, 0.012, 0.01))
		water_mat.set_shader_parameter("scatter_energy", 0.08)
		water_mat.set_shader_parameter("fallback_refl", Color(0.03, 0.04, 0.05))

## Světla jako na statické mapě: většina zářivek je mrtvá, jen v asi třetině místností skomírá
## oranžová lampa (ostrůvek světla ve tmě); zbytek ukáže baterka. Při výpadku proudu nesvítí nic.
func _build_room_lights() -> void:
	for i in GRID_N:
		for j in GRID_N:
			var r: Dictionary = rooms[i][j]
			var rect: Rect2 = r.rect
			var h: float = r.h
			# mrtvé zářivky ve stropě (jen jako tvar)
			var dead := _pmat(Color(0.16, 0.16, 0.15), 0.6)
			var nx := 2 if rect.size.x > 10.0 else 1
			for a in nx:
				for b in 2:
					var c := Vector3(lerpf(rect.position.x, rect.end.x, (a + 1.0) / (nx + 1.0)), h - 0.02, lerpf(rect.position.y, rect.end.y, (b + 1.0) / 3.0))
					_part(self, _bm(Vector3(0.6, 0.04, 2.2)), dead, c).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if power_out and rng.randf() < 0.3:
				# nouzové světlo: slabé zelené nad průchodem
				var el := OmniLight3D.new()
				el.light_color = Color(0.2, 1.0, 0.4)
				el.light_energy = 0.35
				el.omni_range = 4.0
				el.light_volumetric_fog_energy = 1.0
				el.position = Vector3(rect.position.x + 0.4, float(r.floor) + 2.6, rect.get_center().y)
				add_child(el)
				_emergency.append(el)
				_emergency.append(Director.box(self, Vector3(0.05, 0.16, 0.36), el.position + Vector3(-0.15, 0, 0), Color(0.2, 1.0, 0.4), 2.0))
			var roll := rng.randf()
			if roll > 0.36 and not r.get("main", false): continue
			var pos := Vector3(rng.randf_range(rect.position.x + 2.5, rect.end.x - 2.5), minf(h, float(r.floor) + 3.4) - 0.04, rng.randf_range(rect.position.y + 2.5, rect.end.y - 2.5))
			var e := rng.randf_range(0.3, 0.8)
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.9, 0.9, 0.9)
			m.emission_enabled = true
			m.emission = Color(1.0, 0.66, 0.3)
			m.emission_energy_multiplier = 0.0 if power_out else 1.1
			if pos.y < h - 0.3:
				# lampa visí na řetízku pod vysokým stropem
				_part(self, _cy(0.008, h - pos.y), _pmat(Color(0.2, 0.2, 0.2), 0.5, 0.6), Vector3(pos.x, (h + pos.y) * 0.5, pos.z))
			_part(self, _bm(Vector3(0.4, 0.06, 0.9)), m, pos).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var l := OmniLight3D.new()
			l.position = pos + Vector3(0, -0.3, 0)
			l.light_color = Color(1.0, 0.68, 0.34)
			l.light_energy = e
			l.omni_range = rng.randf_range(5.0, 9.0)
			l.omni_attenuation = 1.2
			l.shadow_enabled = true
			l.shadow_blur = 2.0
			l.light_size = 0.12
			l.light_volumetric_fog_energy = 0.0
			l.light_specular = 0.35
			l.distance_fade_enabled = true
			l.distance_fade_begin = 22.0
			l.distance_fade_shadow = 12.0
			l.distance_fade_length = 6.0
			l.visible = not power_out
			add_child(l)
			_lights.append({"light": l, "energy": e, "mode": 1 if rng.randf() < 0.55 else 0, "mat": m, "ph": rng.randf() * 10.0, "on": not power_out})

## Mise Obnov proud: světla naskakují postupně od rozvodny (zablikají a chytnou).
func restore_power(from: Vector3) -> void:
	if not power_out: return
	power_out = false
	for e in _emergency: (e as Node3D).visible = false
	var env_tw := create_tween()
	env_tw.tween_interval(1.0)
	env_tw.tween_callback(func(): _apply_power_env(true))
	for L in _lights:
		var l: OmniLight3D = L.light
		var pm: StandardMaterial3D = L.mat
		var tw := create_tween()
		tw.tween_interval(l.global_position.distance_to(from) / 22.0 + randf() * 0.3)
		for k in 3:
			tw.tween_callback(func():
				l.visible = true
				l.light_energy = L.energy
				pm.emission_energy_multiplier = 1.1)
			tw.tween_interval(0.06 + randf() * 0.08)
			tw.tween_callback(func():
				l.light_energy = 0.0
				pm.emission_energy_multiplier = 0.2)
			tw.tween_interval(0.05 + randf() * 0.1)
		tw.tween_callback(func():
			L.on = true
			l.light_energy = L.energy
			pm.emission_energy_multiplier = 1.1
			var a := AudioStreamPlayer3D.new()
			a.stream = load("res://audio/lamp_click.wav")
			a.unit_size = 6.0
			add_child(a)
			a.global_position = l.global_position
			a.play()
			a.finished.connect(a.queue_free))

## Krev a špína ze statické mapy (stejné skripty): cákance, otisky dlaní, šmouhy, kaluže krve,
## vylomené kachle, plíseň, střepy, papíry, rezavé trubky a smaltované cedule.
func _dress() -> void:
	if OS.get_environment("POOL_CLEAN") == "1": return
	var rects: Array = []
	for col in rooms:
		for r in col:
			if r.level == 0: rects.append((r.rect as Rect2).grow(-0.4))
	var blood: Node3D = load("res://scripts/blood_dressing.gd").new()
	add_child(blood)
	blood.scatter(rects, seed_used)
	var clutter: Node3D = load("res://scripts/clutter_dressing.gd").new()
	add_child(clutter)
	clutter.dress(rects, _body, WATER_Y, seed_used + 5)

## Služební východ: vysílačka u dveří ve výchozí místnosti. Po odvysílání se dveře „otevřou“ (zelené světlo).
func _build_spawn_room() -> void:
	var sr := room_at(spawn.x, spawn.z)
	var rect: Rect2 = sr.rect
	var fy: float = sr.floor
	var back_z := rect.position.y if spawn.z < 0.0 else rect.end.y
	var inward := 1.0 if spawn.z < 0.0 else -1.0
	var dx := rect.get_center().x
	exit_pos = Vector3(dx, fy, back_z + inward * 1.3)
	_part(self, _bm(Vector3(1.3, 2.3, 0.08)), _pmat(Color(0.32, 0.36, 0.34), 0.45, 0.6), Vector3(dx, fy + 1.15, back_z + inward * 0.06))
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
	var lamp := _part(self, _bm(Vector3(0.16, 0.16, 0.1)), _exit_mat, Vector3(dx + 0.9, fy + 2.35, back_z + inward * 0.06))
	_exit_lamp = OmniLight3D.new()
	_exit_lamp.light_color = Color(1.0, 0.1, 0.05)
	_exit_lamp.light_energy = 1.2
	_exit_lamp.omni_range = 5.0
	_exit_lamp.position = lamp.position + Vector3(0, 0, inward * 0.2)
	add_child(_exit_lamp)
	var cp := Vector3(dx + 2.4, fy, back_z + inward * 1.0)
	Director.box(self, Vector3(0.75, 0.5, 0.5), cp + Vector3(0, 0.25, 0), Color(0.16, 0.2, 0.12))
	radio_node = Director.place_model(self, MD + "army_transmitter.glb", 0.55, cp + Vector3(0, 0.5, 0), 0.4)
	radio_pos = cp + Vector3(0, 0.6, 0)
	cargo_drop = Vector3(dx - 2.4, fy, back_z + inward * 1.6)
	_occupy(Rect2(dx - 3.5, minf(back_z, back_z + inward * 2.5), 7.0, 2.5))
	_reserved.append(spawn)

func on_extract_open() -> void:
	_exit_mat.emission = Color(0.1, 1.0, 0.2)
	_exit_lamp.light_color = Color(0.1, 1.0, 0.25)

func extraction_point() -> Vector3:
	return exit_pos

func mission_theme() -> Dictionary:
	return {"dictaphone": MD + "dictaphone.glb", "cargo": MD + "cargo_case.glb"}

## Body pro mise: náhodná místa v místnostech. where: land (mimo bazén), water (v bazénu), any.
## Velký bazén (vypouštění) se pro jiné úkoly ve vodě nepoužívá.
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
			if r.get("main", false) and where == "water": continue
			var rect: Rect2 = (r.rect as Rect2).grow(-1.2)
			var x := rng.randf_range(rect.position.x, rect.end.x)
			var z := rng.randf_range(rect.position.y, rect.end.y)
			var pr: Rect2 = r.pool
			var in_pool := pr.size.x > 0.0 and pr.grow(-0.6).has_point(Vector2(x, z))
			var near_pool := pr.size.x > 0.0 and pr.grow(0.5).has_point(Vector2(x, z))
			if where == "water" and not in_pool: continue
			if where != "water" and near_pool: continue
			if r.has("stair_rect") and (r.stair_rect as Rect2).grow(1.0).has_point(Vector2(x, z)): continue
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
	_hum = AudioStreamPlayer.new()
	_hum.stream = _loop(load("res://audio/amb_drone.wav"))
	_hum.volume_db = -18.0
	_hum.autoplay = true
	add_child(_hum)
	for i in range(1, 7): _steps_water.append(load("res://audio/step_water_%d.wav" % i))
	for i in range(1, 5): _swims.append(load("res://audio/swim_%d.wav" % i))
	for i in range(1, 7): _steps_mud.append(load("res://audio/step_tile_%d.wav" % i))      # suchá podlaha: dlaždice
	for k in 10:
		var r: Dictionary = rooms[rng.randi() % GRID_N][rng.randi() % GRID_N]
		var c: Vector2 = (r.rect as Rect2).get_center() + Vector2(rng.randf_range(-4, 4), rng.randf_range(-4, 4))
		var a := AudioStreamPlayer3D.new()
		a.stream = _loop(load("res://audio/drip_%d.wav" % rng.randi_range(1, 6)))
		a.unit_size = 3.0
		a.volume_db = -6.0
		a.position = Vector3(c.x, float(r.floor) + 0.5, c.y)
		a.autoplay = true
		add_child(a)

func _on_footstep(kind: String, strength: float) -> void:
	var a := AudioStreamPlayer.new()
	match kind:
		"water":
			a.stream = _steps_water.pick_random()
			a.volume_db = -12.0
		"swim":
			a.stream = _swims.pick_random()
			a.volume_db = -10.0
		_:
			a.stream = _steps_mud.pick_random()
			a.volume_db = -14.0
	a.volume_db += linear_to_db(maxf(strength, 0.1)) * 0.5
	a.pitch_scale = rng.randf_range(0.92, 1.08)
	add_child(a)
	a.play()
	a.finished.connect(a.queue_free)

## Testovací tlačítka v panelu F3.
func debug_buttons(d: Node, box: Container) -> void:
	for col in rooms:
		for r in col:
			if r.has("stair_rect"):
				var a: Vector2 = r.stair_a
				d._btn(box, "Teleport: pod schody do patra", func(): d._tp(Vector3(a.x, float(r.floor), a.y)))
			if r.level == 1 and not d.has_meta("up_done"):
				d.set_meta("up_done", true)
				var c: Vector2 = (r.rect as Rect2).get_center()
				d._btn(box, "Teleport: horní patro", func(): d._tp(Vector3(c.x, UP_Y, c.y)))
	d.remove_meta("up_done")
	if not slide.is_empty():
		d._btn(box, "Teleport: nahoru k tobogánu", func(): d._tp(slide.start))
		d._btn(box, "Sjet tobogánem hned", func():
			d.toggle_debug()
			_ride_slide())
	if not main_pool.is_empty():
		var mc: Vector2 = (main_pool.rect as Rect2).get_center()
		d._btn(box, "Teleport: velký bazén", func(): d._tp(Vector3(mc.x, float(main_pool.floor), (main_pool.rect as Rect2).position.y + 0.8)))
		d._btn(box, "Velký bazén: " + ("napustit" if drain_level < WATER_Y - 0.1 else "vypustit") + " hned", func():
			set_drain_level(WATER_Y if drain_level < WATER_Y - 0.1 else float(main_pool.pool_floor) + 0.05))
	if power_out:
		d._btn(box, "Obnovit proud hned (od hráče)", func(): restore_power(player.global_position))

## Záběry pro snímky (SWAMP_SHOTS): stairs, slide, mainpool, lounge. Vrací [pozice, yaw, pitch] nebo null.
func shot_spec(name: String):
	var look := func(from: Vector3, to: Vector3) -> Array:
		var d := to - from
		return [from, atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length())]
	match name:
		"stairs":
			for col in rooms:
				for r in col:
					if r.has("stair_rect"):
						var sr: Rect2 = r.stair_rect
						var dir: Vector2 = r.stair_dir
						var a: Vector2 = r.stair_a
						var side := Vector2(-dir.y, dir.x)
						var from2 := a - dir * 2.5 + side * 3.0
						return look.call(Vector3(from2.x, float(r.floor) + 1.7, from2.y), Vector3(sr.get_center().x, float(r.floor) + 1.4, sr.get_center().y))
		"slide":
			if not slide.is_empty():
				var e: Vector3 = slide.end
				var m: Vector3 = slide.points[3]
				var from := e + (e - m).normalized() * 3.5
				from.y = 1.9
				return look.call(from, m)
		"mainpool":
			if not main_pool.is_empty():
				var rr: Rect2 = main_pool.rect
				return look.call(Vector3(rr.position.x + 0.9, float(main_pool.floor) + 1.8, rr.position.y + 0.9), Vector3(rr.get_center().x, -1.0, rr.get_center().y))
		"upper":
			for col in rooms:
				for r in col:
					if r.level == 1:
						var rr: Rect2 = r.rect
						return look.call(Vector3(rr.position.x + 1.0, UP_Y + 1.7, rr.position.y + 1.0), Vector3(rr.end.x, UP_Y + 0.8, rr.end.y))
	return null

var _nav_tested := false
func _nav_test() -> void:
	# POOL_NAV_TEST=1: dojde se ze startu navigací do každé místnosti (i nahoru po schodech)?
	_nav_tested = true
	var map := get_world_3d().navigation_map
	var bad := []
	for col in rooms:
		for r in col:
			var c: Vector2 = (r.rect as Rect2).get_center()
			var target := Vector3(c.x, float(r.floor), c.y)
			for k in 60:
				var rr: Rect2 = (r.rect as Rect2).grow(-0.9)
				var tp := Vector3(randf_range(rr.position.x, rr.end.x), float(r.floor), randf_range(rr.position.y, rr.end.y))
				var pr: Rect2 = r.pool
				if pr.size.x > 0.0 and pr.grow(0.8).has_point(Vector2(tp.x, tp.z)): continue
				if r.has("stair_rect") and (r.stair_rect as Rect2).grow(0.8).has_point(Vector2(tp.x, tp.z)): continue
				var free := true
				for dx in range(-1, 2):
					for dz in range(-1, 2):
						if _occ.has(Vector2i(floori(tp.x * 2.0) + dx, floori(tp.z * 2.0) + dz)): free = false
				if free:
					target = tp
					break
			var path := NavigationServer3D.map_get_path(map, Vector3(spawn.x, _spawn_y(), spawn.z), target, true)
			if path.is_empty() or path[-1].distance_to(target) > 1.5: bad.append("%d,%d(l%d,%s) %.1f" % [r.i, r.j, r.level, r.kind, 999.0 if path.is_empty() else path[-1].distance_to(target)])
	print("NAV: nedosažitelné místnosti: ", bad.size(), " ", bad)
	# průchody: dojde se ze startu ke každému?
	var bad_doors := []
	for k in links:
		var l: Dictionary = links[k]
		var ab: PackedStringArray = (k as String).split("|")
		var a := Vector2i(int(ab[0].get_slice(",", 0)), int(ab[0].get_slice(",", 1)))
		var b := Vector2i(int(ab[1].get_slice(",", 0)), int(ab[1].get_slice(",", 1)))
		var base := -_half + maxi(a.x, b.x) * ROOM if a.x != b.x else -_half + maxi(a.y, b.y) * ROOM
		var dp := Vector3(base, 0.0, l.c) if a.x != b.x else Vector3(l.c, 0.0, base)
		dp.y = UP_Y if l.get("stairs", false) or (rooms[a.x][a.y].level == 1 and rooms[b.x][b.y].level == 1) else (float(rooms[a.x][a.y].floor) + float(rooms[b.x][b.y].floor)) * 0.5
		var path := NavigationServer3D.map_get_path(map, Vector3(spawn.x, _spawn_y(), spawn.z), dp, true)
		var dd := 999.0 if path.is_empty() else path[-1].distance_to(dp)
		if dd > 1.0: bad_doors.append("%s %.1f%s" % [k, dd, " OPEN" if l.open else ""])
	print("NAV: nedosažitelné průchody: ", bad_doors)
	for b in bad:
		var ij: PackedStringArray = (b as String).get_slice("(", 0).split(",")
		var me := Vector2i(int(ij[0]), int(ij[1]))
		var r: Dictionary = rooms[me.x][me.y]
		var info := "  %s floor %.2f h %.1f:" % [str(me), r.floor, r.h]
		for d in DIRS:
			var n: Vector2i = me + d
			if links.has(_key(me, n)):
				var l: Dictionary = links[_key(me, n)]
				var base := -_half + maxi(me.x, n.x) * ROOM if me.x != n.x else -_half + maxi(me.y, n.y) * ROOM
				var dp := Vector3(base, 0.0, l.c) if me.x != n.x else Vector3(l.c, 0.0, base)
				dp.y = (float(r.floor) + float(rooms[n.x][n.y].floor)) * 0.5
				var cp := NavigationServer3D.map_get_closest_point(map, dp)
				var q := PhysicsShapeQueryParameters3D.new()
				var sph := SphereShape3D.new()
				sph.radius = 0.35
				q.shape = sph
				q.transform = Transform3D(Basis(), dp + Vector3(0, 0.6, 0))
				var hits := get_world_3d().direct_space_state.intersect_shape(q, 8)
				info += " ->%s(lv%d f%.2f %s c%.1f w%.1f%s nav%.2f kolize%d)" % [str(n), rooms[n.x][n.y].level, rooms[n.x][n.y].floor, rooms[n.x][n.y].kind, l.c, l.door, " OPEN" if l.open else "", cp.distance_to(dp), hits.size()]
		print(info)

func _process(dt: float) -> void:
	if not _nav_tested and waves and waves._nav_ready and OS.get_environment("POOL_NAV_TEST") == "1": _nav_test()
	_time += dt
	if _toast_t > 0.0:
		_toast_t -= dt
		_toast.modulate.a = clampf(_toast_t, 0.0, 1.0)
	_update_post(dt)
	for L in _lights:
		if L.mode != 1 or not L.on: continue
		L.ph += dt
		var ph: float = L.ph
		var on := fmod(ph, 6.7) > 0.35 or fmod(ph * 17.0, 1.0) > 0.55
		if fmod(ph, 13.0) < 0.9: on = fmod(ph * 23.0, 1.0) > 0.45
		(L.light as OmniLight3D).light_energy = float(L.energy) if on else 0.0
		(L.mat as StandardMaterial3D).emission_energy_multiplier = 1.1 if on else 0.08
