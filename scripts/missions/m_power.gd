extends "res://scripts/missions/mission.gd"
## Obnov proud (poolrooms, vždy při výpadku proudu): najdi dvě náhradní pojistky a v rozvodně
## je vyměň. Pak světla postupně naskočí po celé budově – a ukáže se, co tam celou dobu bylo.

const COUNT := 2

var fuses: Array = []
var got := 0
var panel_pos := Vector3.ZERO
var _panel_act: Dictionary
var _lever: Node3D
var _done := false

func _init() -> void:
	title = "Obnov proud"
	brief = "V celé budově vypadl proud. Najděte dvě náhradní pojistky a v rozvodně je vyměňte. Svítilny máte."
	ambient_cap = 5

func place() -> void:
	var pts: Array = main.mission_points(1, {"where": "any", "min_spawn": 26.0, "clear": 1.5})
	panel_pos = pts[0]
	_build_panel(panel_pos)
	for p in main.mission_points(COUNT, {"where": "any", "min_spawn": 12.0, "sep": 18.0, "clear": 1.0}):
		fuses.append(_fuse(p))

## Rozvodná skříň: šedá skříň s cedulí, páka a blikající červená kontrolka.
func _build_panel(p: Vector3) -> void:
	var root := Node3D.new()
	main.add_child(root)
	root.global_position = p
	root.rotation.y = main.rng.randf() * TAU
	director.box(root, Vector3(1.0, 1.9, 0.4), Vector3(0, 0.95, 0), Color(0.45, 0.47, 0.45))
	director.box(root, Vector3(0.9, 1.0, 0.02), Vector3(0, 1.2, 0.21), Color(0.3, 0.32, 0.3))
	var lbl := Label3D.new()
	lbl.text = "ROZVODNA 380 V\n⚡ NEBEZPEČÍ"
	lbl.font_size = 40
	lbl.pixel_size = 0.004
	lbl.modulate = Color(0.95, 0.85, 0.2)
	lbl.position = Vector3(0, 1.78, 0.215)
	root.add_child(lbl)
	_lever = Node3D.new()
	_lever.position = Vector3(0.3, 1.1, 0.25)
	root.add_child(_lever)
	director.box(_lever, Vector3(0.05, 0.35, 0.05), Vector3(0, -0.15, 0), Color(0.15, 0.15, 0.15))
	director.box(_lever, Vector3(0.12, 0.08, 0.08), Vector3(0, -0.33, 0), Color(0.8, 0.1, 0.05))
	var led := OmniLight3D.new()
	led.light_color = Color(1.0, 0.15, 0.05)
	led.light_energy = 0.8
	led.omni_range = 3.0
	led.position = Vector3(-0.3, 1.5, 0.3)
	root.add_child(led)
	director.flicker(led)
	main.call("_solid", Transform3D(Basis(Vector3.UP, root.rotation.y), p + Vector3(0, 0.95, 0)), Vector3(1.0, 1.9, 0.4))
	var front: Vector3 = root.global_basis * Vector3(0, 0, 0.9)
	_panel_act = director.add_action(p + front + Vector3(0, 1.0, 0), "Vyměnit pojistky a nahodit proud", 3.0, _restore, false, 2.4)

## Pojistka: malá krabička s porcelánovými válečky, slabě se leskne.
func _fuse(p: Vector3) -> Dictionary:
	var root := Node3D.new()
	main.add_child(root)
	root.global_position = p + Vector3(0, 0.02, 0)
	root.rotation.y = main.rng.randf() * TAU
	director.box(root, Vector3(0.28, 0.12, 0.18), Vector3(0, 0.06, 0), Color(0.75, 0.62, 0.15))
	for k in 2: director.box(root, Vector3(0.05, 0.05, 0.12), Vector3(-0.06 + k * 0.12, 0.14, 0), Color(0.92, 0.9, 0.85))
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.8, 0.3)
	l.light_energy = 0.35
	l.omni_range = 1.6
	l.position = Vector3(0, 0.3, 0)
	root.add_child(l)
	var f := {"pos": root.global_position, "node": root, "done": false}
	f.act = director.add_action(f.pos + Vector3(0, 0.2, 0), "Vzít pojistku", 0.6, _take.bind(f))
	return f

func _take(f: Dictionary) -> void:
	f.done = true
	got += 1
	director.show_item(f.node, 1.2, Callable(), false, Vector3(0.3, 0.4, 0))
	if got >= COUNT:
		_panel_act.on = true
		director.radio("Centrála: Máte obě pojistky. Rozvodna je někde v budově, zaměřovač vás dovede.", 6.0)
	else:
		director.radio("Centrála: Jedna pojistka. Potřebujete ještě %d." % (COUNT - got), 4.0)

func _restore() -> void:
	_done = true
	var tw := create_tween()
	tw.tween_property(_lever, "rotation:x", -1.2, 0.35).set_trans(Tween.TRANS_BACK)
	director.snd("res://audio/crate_close.wav", 0.0, 0.5)
	main.restore_power(panel_pos)
	director.waves.surge(6)
	director.radio("Centrála: Proud je zpátky! …a teď vidíte, s čím jste tu celou dobu byli.", 6.0)
	complete()

func lines() -> Array:
	if got < COUNT: return ["Pojistky: %d/%d" % [got, COUNT]]
	return ["Vyměň pojistky v rozvodně"]

func targets() -> Array:
	if got >= COUNT: return [panel_pos]
	var out := []
	for f in fuses:
		if not f.done: out.append(f.pos)
	return out
