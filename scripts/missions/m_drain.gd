extends "res://scripts/missions/mission.gd"
## Vypusť bazén (poolrooms): tři ventily na rozvodech vody, pak se velký bazén vypustí
## a na dně čeká schránka z laboratoře. Vypouštění trvá a hluk přiláká zombie.

const COUNT := 3
const DRAIN_T := 22.0

var valves: Array = []
var opened := 0
var draining := false
var drained := false
var _k := 0.0
var _box: Node3D
var _box_pos := Vector3.ZERO
var _snd: AudioStreamPlayer3D

func _init() -> void:
	title = "Vypusť bazén"
	brief = "Na dně velkého bazénu leží schránka z laboratoře. Najděte tři ventily na rozvodech vody a bazén vypusťte. Pak schránku vyzvedněte."
	ambient_cap = 5

func place() -> void:
	var pool: Dictionary = main.main_pool
	for p in main.mission_points(COUNT, {"where": "any", "min_spawn": 14.0, "sep": 20.0, "clear": 1.2}):
		valves.append(_valve(p))
	# schránka na dně
	var pr: Rect2 = pool.pool
	var c := pr.get_center() + Vector2(main.rng.randf_range(-2, 2), main.rng.randf_range(-1.5, 1.5))
	_box_pos = Vector3(c.x, float(pool.pool_floor), c.y)
	_box = director.place_model(main, main.mission_theme().cargo, 0.9, _box_pos, main.rng.randf() * TAU)
	var l := OmniLight3D.new()
	l.light_color = Color(0.35, 1.0, 0.35)
	l.light_energy = 0.8
	l.omni_range = 4.0
	l.position = Vector3(0, 0.7, 0)
	_box.add_child(l)

## Ventil: trubka ze země do stropu a červené kolo.
func _valve(p: Vector3) -> Dictionary:
	var root := Node3D.new()
	main.add_child(root)
	root.global_position = p
	root.rotation.y = main.rng.randf() * TAU
	var pipe := StandardMaterial3D.new()
	pipe.albedo_color = Color(0.35, 0.38, 0.36)
	pipe.metallic = 0.6
	pipe.roughness = 0.5
	var r: Dictionary = main.room_at(p.x, p.z)
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.09
	cm.bottom_radius = 0.09
	cm.height = float(r.h) - p.y
	mi.mesh = cm
	mi.material_override = pipe
	mi.position.y = cm.height * 0.5
	root.add_child(mi)
	var wheel := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.17
	tm.outer_radius = 0.24
	wheel.mesh = tm
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.75, 0.08, 0.05)
	red.roughness = 0.4
	wheel.material_override = red
	wheel.position = Vector3(0, 1.15, 0.22)
	wheel.rotation.x = PI * 0.5
	root.add_child(wheel)
	director.box(wheel, Vector3(0.42, 0.03, 0.03), Vector3.ZERO, Color(0.75, 0.08, 0.05))
	var v := {"pos": p + Vector3(0, 0.6, 0), "wheel": wheel, "done": false}
	v.act = director.add_action(v.pos, "Otevřít ventil", 2.5, _open.bind(v))
	return v

func _open(v: Dictionary) -> void:
	v.done = true
	opened += 1
	var tw := create_tween()
	tw.tween_property(v.wheel, "rotation:y", (v.wheel as Node3D).rotation.y + TAU * 1.5, 1.2).set_trans(Tween.TRANS_SINE)
	director.snd("res://audio/crate_open.wav", -4.0, 0.6)
	if opened < COUNT:
		director.radio("Centrála: Ventil %d otevřený. Zbývá %d." % [opened, COUNT - opened], 4.0)
		return
	draining = true
	director.radio("Centrála: Všechny ventily jsou otevřené, bazén se vypouští. Hluk je přiláká.", 6.0)
	director.waves.surge(6)
	_snd = AudioStreamPlayer3D.new()
	_snd.stream = load("res://audio/amb_water.wav")
	_snd.unit_size = 10.0
	_snd.volume_db = 2.0
	_snd.pitch_scale = 0.7
	main.add_child(_snd)
	_snd.global_position = _box_pos + Vector3(0, 2.0, 0)
	_snd.play()

func tick(dt: float) -> void:
	if not draining or drained: return
	_k = minf(1.0, _k + dt / DRAIN_T)
	var bottom: float = float(main.main_pool.pool_floor) + 0.05
	main.set_drain_level(lerpf(main.WATER_Y, bottom, _k * _k * (3.0 - 2.0 * _k)))
	if main.sim and fmod(_k * DRAIN_T, 0.4) < dt:
		main.sim.add_impulse(Vector2(_box_pos.x, _box_pos.z), 1.5, -0.8)
	if _k >= 1.0:
		drained = true
		if _snd: _snd.queue_free()
		director.radio("Centrála: Bazén je prázdný. Slezte po žebříku a vyzvedněte schránku.", 6.0)
		director.add_action(_box_pos + Vector3(0, 0.3, 0), "Vyzvednout schránku", 1.5, _take, true, 2.6)

func _take() -> void:
	director.snd("res://audio/crate_close.wav", -2.0, 0.8)
	if is_instance_valid(_box): _box.queue_free()
	complete()

func lines() -> Array:
	if drained: return ["Bazén je prázdný – vyzvedni schránku ze dna"]
	if draining: return ["Bazén se vypouští… %d %%" % int(_k * 100.0)]
	return ["Ventily: %d/%d" % [opened, COUNT]]

func targets() -> Array:
	if drained: return [_box_pos]
	if draining: return []
	var out := []
	for v in valves:
		if not v.done: out.append(v.pos)
	return out
