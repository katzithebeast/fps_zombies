extends SceneTree
## Test základny: výdejna, skříňka, výjezd (headless): --script res://tools/t_base.gd
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var Run := preload("res://scripts/run_state.gd")
	Run.new_run()
	Run.money = 5000
	var lob: Node3D = load("res://lobby.tscn").instantiate()
	root.add_child(lob)
	for i in 30: await process_frame
	var b = lob.base
	print("stock: ", Run.stock.size(), " ", Run.stock.map(func(x): return x.kind + ":" + x.gun))
	var shop_bodies := 0
	for n in b._shop_root.get_children(): if n is StaticBody3D: shop_bodies += 1
	print("zboží na regálu: ", shop_bodies)
	print(Run.buy(0))
	print(Run.buy(Run.stock.size() - 1))
	b._build_shop()
	print("kasa ", Run.money, " sklad ", Run.stash_guns, " ", Run.stash_ammo)
	b.open_loadout()
	for g in Run.owned_guns(): if not Run.loadout.has(g): print("toggle ", g, ": '", Run.toggle_gun(g), "'")
	print("loadout ", Run.loadout)
	b.open_departure()
	await process_frame
	print("panel ", b.ui_open)
	var hooked := 0
	for s in lob.find_children("*", "StaticBody3D", true, false):
		if String(s.get_meta("prompt", "")).contains("výjezd"): hooked += 1
	print("háčky (skříňka+mříž): ", hooked)
	Run.depart()
	print("carried ", Run.carried, " sklad ", Run.stash_guns, " ", Run.stash_ammo)
	quit()
