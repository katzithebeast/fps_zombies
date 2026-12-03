extends Node
## Kořist na výjezdu (jen v runu): krabice nábojů, cennosti a vzácně bedna se zbraní.
## Náboje jdou rovnou do zbraní, které má hráč u sebe; cennosti a zbraně se počítají až po evakuaci.

const Props := preload("res://scripts/props.gd")
const Run := preload("res://scripts/run_state.gd")

var director: Node
var main: Node3D
var found_guns: Array = []
var _items: Array = []

func setup(d: Node, m: Node3D) -> void:
	director = d
	main = m
	var r: RandomNumberGenerator = m.rng
	var where := "any" if m.get("indoor") else "land"
	var pts: Array = m.mission_points(9, {"where": where, "min_spawn": 12.0, "sep": 16.0, "clear": 1.2})
	for i in pts.size():
		var roll := r.randf()
		var kind := "ammo" if roll < 0.55 else ("cash" if roll < 0.9 else "gun")
		if i == 0: kind = "ammo"           # aspoň jedna krabice nábojů na mapě vždycky
		_spawn(kind, pts[i], r)

func _spawn(kind: String, p: Vector3, r: RandomNumberGenerator) -> void:
	var y: float = maxf(p.y, float(main.WATER_Y) - 0.05)
	var node: Node3D
	match kind:
		"ammo": node = Props.make("ammo")
		"cash": node = Props.make("money")
		_: node = Props.make("crate")
	main.add_child(node)
	node.global_position = Vector3(p.x, y, p.z)
	node.rotation.y = r.randf() * TAU
	# slabé světélko, ať se dá kořist v noci najít
	var l := OmniLight3D.new()
	l.light_color = {"ammo": Color(1.0, 0.75, 0.3), "cash": Color(0.6, 1.0, 0.6), "gun": Color(0.5, 0.75, 1.0)}[kind]
	l.light_energy = 0.5
	l.omni_range = 2.5
	l.position = Vector3(0, 0.5, 0)
	node.add_child(l)
	var it := {"kind": kind, "node": node, "value": r.randi_range(6, 22) * 10}
	var text: String = {"ammo": "Sebrat náboje", "cash": "Sebrat cennosti", "gun": "Otevřít zbraňovou bednu"}[kind]
	it.act = director.add_action(node.global_position + Vector3(0, 0.3, 0), text, 0.8 if kind != "gun" else 2.0, _take.bind(it), true, 2.0)
	_items.append(it)

func _take(it: Dictionary) -> void:
	it.act.on = false
	var w = main.player.weapon
	match it.kind:
		"ammo":
			var guns: Array = w.owned.keys()
			if guns.is_empty(): return
			var g: String = guns.pick_random()
			var n: int = int(Run.GUNS[g].box) / 2 + randi_range(0, int(Run.GUNS[g].box) / 2)
			_add_ammo(g, n)
			main._say("Náboje: +%d (%s)" % [n, Run.GUNS[g].cal])
		"cash":
			Run.loot_value += int(it.value)
			main._say("Cennosti za ~%d Kčs. Platí, jen když se vrátíš." % int(it.value))
		"gun":
			var free: Array = Run.GUNS.keys().filter(func(g): return not w.owned.has(g))
			if free.is_empty():
				var g2: String = w.owned.keys().pick_random()
				_add_ammo(g2, int(Run.GUNS[g2].box))
				main._say("V bedně jen náboje: +%d (%s)" % [int(Run.GUNS[g2].box), Run.GUNS[g2].cal])
			else:
				var g: String = free.pick_random()
				found_guns.append(g)
				w.give(g, false)
				w._store()
				var n: int = int(Run.GUNS[g].box)
				var mag: int = mini(int(w.stats_of(g).mag), n)
				w.clips[g] = [mag, n - mag]
				w._load_current()
				main._say("Zbraň: %s a %d nábojů. Domů ji dostaneš, jen když přežiješ." % [Run.GUNS[g].name, n])
	main.sfx.play("item_pickup", -4.0)
	var node: Node3D = it.node
	var tw := node.create_tween()
	tw.tween_property(node, "scale", Vector3.ONE * 0.01, 0.25)
	tw.tween_callback(node.queue_free)

func _add_ammo(g: String, n: int) -> void:
	var w = main.player.weapon
	w._store()
	if not w.clips.has(g): w.clips[g] = [0, 0]
	w.clips[g][1] = int(w.clips[g][1]) + n
	w._load_current()

## Kolik nábojů má hráč na konci u sebe (zásobník + zásoba) pro každou zbraň.
func ammo_left() -> Dictionary:
	var w = main.player.weapon
	w._store()
	var out := {}
	for g in w.owned:
		if w.clips.has(g): out[g] = int(w.clips[g][0]) + int(w.clips[g][1])
	return out
