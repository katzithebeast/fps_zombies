extends RefCounted
## Stav kampaně (runu): peníze, sklad na základně, výstroj na výjezd a kontrakt s kvótou.
## Statické proměnné přežijí přepnutí scén, soubor user://hladina_run.cfg přežije vypnutí hry.
##
## Smyčka: základna (výdejna, skříňka) → výjezd (náhodná mapa a mise) → výplata → zpět na základnu.
## Smrt: co měl hráč u sebe (zbraně, náboje, nalezené cennosti), je pryč. Peníze a sklad zůstávají.
## Kontrakt = 3 výjezdy; když na konci nemáš vyděláno na kvótu, FÚLZZ tě odepíše a run končí.

const SAVE := "user://hladina_run.cfg"
const EXPEDITIONS := 3
const MAX_GUNS := 2

## Zbraně: cena ve výdejně, náboje v jedné krabici (a její cena), jméno ráže
const GUNS := {
	"izh54":  {"name": "IŽ-54",        "price": 350,  "box": 12, "box_price": 70,  "cal": "broky 12"},
	"deagle": {"name": "Desert Eagle", "price": 480,  "box": 14, "box_price": 90,  "cal": ".50 AE"},
	"mp40":   {"name": "MP 40",        "price": 720,  "box": 64, "box_price": 110, "cal": "9 mm"},
	"ak":     {"name": "AK-47",        "price": 1250, "box": 60, "box_price": 130, "cal": "7,62 mm"},
}

static var loaded := false
static var active := false          # právě běží výjezd v rámci runu (mapa se chová podle runu)
static var money := 0
static var stash_guns := {}         # zbraň -> true (leží ve skladu na základně)
static var stash_ammo := {}         # zbraň -> počet nábojů ve skladu
static var loadout := {}            # zbraň -> počet nábojů, které si hráč bere s sebou
static var carried := {}            # během výjezdu: zbraň -> náboje (sleduje se při návratu)
static var loot_value := 0          # během výjezdu: nalezené cennosti (propadnou při smrti)
static var contract := 1
static var expedition := 1          # 1..EXPEDITIONS v rámci kontraktu
static var earned := 0              # vyděláno v tomto kontraktu
static var stock := []              # nabídka výdejny: [{id, kind, gun, price, sold}]
static var report := {}             # poslední výplata (základna ji ukáže po návratu)
static var total_runs := 0

static func quota() -> int:
	return 1500 + (contract - 1) * 900

# ------------------------------------------------------------------ uložení

static func ensure() -> void:
	if loaded: return
	loaded = true
	var cf := ConfigFile.new()
	if cf.load(SAVE) != OK or not cf.has_section("run"):
		new_run()
		return
	money = cf.get_value("run", "money", 0)
	stash_guns = cf.get_value("run", "stash_guns", {})
	stash_ammo = cf.get_value("run", "stash_ammo", {})
	loadout = cf.get_value("run", "loadout", {})
	contract = cf.get_value("run", "contract", 1)
	expedition = cf.get_value("run", "expedition", 1)
	earned = cf.get_value("run", "earned", 0)
	stock = cf.get_value("run", "stock", [])
	report = cf.get_value("run", "report", {})
	total_runs = cf.get_value("run", "total_runs", 0)
	if stock.is_empty(): restock()

static func save() -> void:
	var cf := ConfigFile.new()
	cf.set_value("run", "money", money)
	cf.set_value("run", "stash_guns", stash_guns)
	cf.set_value("run", "stash_ammo", stash_ammo)
	cf.set_value("run", "loadout", loadout)
	cf.set_value("run", "contract", contract)
	cf.set_value("run", "expedition", expedition)
	cf.set_value("run", "earned", earned)
	cf.set_value("run", "stock", stock)
	cf.set_value("run", "report", report)
	cf.set_value("run", "total_runs", total_runs)
	cf.save(SAVE)

## Nový run: trochu peněz a erární brokovnice v šatně.
static func new_run() -> void:
	loaded = true
	active = false
	money = 600
	stash_guns = {"izh54": true}
	stash_ammo = {"izh54": 24, "deagle": 0}
	loadout = {"izh54": 24}
	carried = {}
	loot_value = 0
	contract = 1
	expedition = 1
	earned = 0
	report = {}
	total_runs += 1
	restock()
	save()

# ------------------------------------------------------------------ výdejna

## Nová nabídka po každém výjezdu: několik krabic nábojů, 1–2 zbraně, které hráč nemá.
static func restock() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = hash([contract, expedition, total_runs, Time.get_ticks_usec()])
	stock = []
	var guns := GUNS.keys()
	var missing := guns.filter(func(g): return not stash_guns.has(g) and not loadout.has(g))
	missing.shuffle()
	for g in missing.slice(0, r.randi_range(1, 2)):
		var price := int(round(GUNS[g].price * r.randf_range(0.85, 1.15) / 10.0) * 10)
		stock.append({"kind": "gun", "gun": g, "price": price, "sold": false})
	for i in r.randi_range(4, 6):
		var g: String = guns[r.randi() % guns.size()]
		stock.append({"kind": "ammo", "gun": g, "price": int(GUNS[g].box_price), "sold": false})
	stock.sort_custom(func(a, b): return a.kind < b.kind)

static func buy(i: int) -> String:
	if i < 0 or i >= stock.size(): return "Tohle už tu není."
	var it: Dictionary = stock[i]
	if it.sold: return "Vyprodáno."
	if money < int(it.price): return "Na to nemáš. Chybí %d Kčs." % (int(it.price) - money)
	money -= int(it.price)
	it.sold = true
	var g: String = it.gun
	if it.kind == "gun":
		stash_guns[g] = true
		stash_ammo[g] = int(stash_ammo.get(g, 0))
		save()
		return "Koupeno: %s. Leží ve skříňce." % GUNS[g].name
	stash_ammo[g] = int(stash_ammo.get(g, 0)) + int(GUNS[g].box)
	save()
	return "Koupeno: %d× %s (%s)." % [int(GUNS[g].box), GUNS[g].cal, GUNS[g].name]

static func item_label(it: Dictionary) -> String:
	var g: Dictionary = GUNS[it.gun]
	if it.kind == "gun": return "%s\n%d Kčs" % [g.name, it.price]
	return "%d× %s\n%d Kčs" % [g.box, g.cal, it.price]

# ------------------------------------------------------------------ výstroj

## Zbraně, které hráč vlastní (sklad), a kolik nábojů má k dispozici celkem.
static func owned_guns() -> Array:
	var a := []
	for g in GUNS:
		if stash_guns.has(g): a.append(g)
	return a

static func toggle_gun(g: String) -> String:
	if loadout.has(g):
		loadout.erase(g)
	else:
		if loadout.size() >= MAX_GUNS: return "Uneseš jen %d zbraně." % MAX_GUNS
		loadout[g] = mini(int(stash_ammo.get(g, 0)), int(GUNS[g].box) * 2)
	save()
	return ""

static func change_ammo(g: String, step: int) -> void:
	if not loadout.has(g): return
	var n := clampi(int(loadout[g]) + step, 0, int(stash_ammo.get(g, 0)))
	loadout[g] = n
	save()

# ------------------------------------------------------------------ výjezd

## Vyrazit: výstroj se vezme ze skladu. Když hráč nemá vůbec nic, dostane erární brokovnici.
static func depart() -> void:
	ensure()
	carried = {}
	for g in loadout:
		if not stash_guns.has(g): continue
		var n := mini(int(loadout[g]), int(stash_ammo.get(g, 0)))
		carried[g] = n
		stash_ammo[g] = int(stash_ammo.get(g, 0)) - n
		stash_guns.erase(g)
	if carried.is_empty():
		carried = {"izh54": 10}
		report = {"note": "Erár ti vydal starou IŽ-54 a deset broků. Víc nečekej."}
	loot_value = 0
	active = true
	save()

## Během výjezdu: náboje nalezené v terénu.
static func add_found_ammo(g: String, n: int) -> void:
	carried[g] = int(carried.get(g, 0)) + n

## Konec výjezdu. ok = evakuace, jinak smrt nebo selhání (výstroj je ztracená).
## ammo_left = zbraň -> náboje, které hráč na konci měl (zásobník + zásoba).
static func finish(ok: bool, mission_title: String, kills: int, ammo_left: Dictionary, found_guns: Array) -> Dictionary:
	active = false
	var r := {"ok": ok, "mission": mission_title, "kills": kills, "lost": [], "pay": 0, "loot": 0, "bonus": 0}
	if ok:
		r.pay = 700 + (contract - 1) * 150
		r.bonus = kills * 12
		r.loot = loot_value
		for g in ammo_left:
			stash_guns[g] = true
			stash_ammo[g] = int(stash_ammo.get(g, 0)) + int(ammo_left[g])
		for g in found_guns: stash_guns[g] = true
	else:
		for g in carried: r.lost.append(GUNS[g].name)
		for g in found_guns:
			if not carried.has(g): r.lost.append(GUNS[g].name)
		loot_value = 0
	var total: int = r.pay + r.bonus + r.loot
	money += total
	earned += total
	r.total = total
	carried = {}
	# výstroj na příští výjezd: co zbylo z minula, pokud to hráč ještě má
	for g in loadout.keys():
		if not stash_guns.has(g): loadout.erase(g)
		else: loadout[g] = mini(int(loadout[g]), int(stash_ammo.get(g, 0)))
	expedition += 1
	if expedition > EXPEDITIONS:
		if earned >= quota():
			r.contract = "ok"
			r.contract_bonus = 300
			money += 300
			contract += 1
			expedition = 1
			earned = 0
		else:
			r.contract = "fail"
	restock()
	report = r
	save()
	return r

## Kontrakt nesplněn: konec runu (volá základna, když hráč potvrdí).
static func game_over() -> void:
	new_run()
