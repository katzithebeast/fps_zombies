extends Node
## Základna v rámci runu: výdejna v sesterně (nákup jako v R.E.P.O. – zboží na regálech, E koupí),
## skříňka v pokoji 7 (výběr výstroje na výjezd), mříž u schodiště (výjezd), televize (stav kontraktu),
## hlášení po návratu z výjezdu a konec runu při nesplněné kvótě.

const Run := preload("res://scripts/run_state.gd")
const Rig := preload("res://scripts/weapon_rig.gd")
const Props := preload("res://scripts/props.gd")

var L: Node3D                 # lobby.gd
var ui_open := false
var _hud: Label
var _layer: CanvasLayer
var _panel: PanelContainer
var _shop_root: Node3D
const RACK_X := Vector2(10.3, 12.4)   # regál u jižní zdi sesterny
const RACK_Z := 8.17
const SHELVES := [0.42, 0.92, 1.42]

func _ready() -> void:
	L = get_parent()
	Run.ensure()
	Run.active = false
	_layer = CanvasLayer.new()
	_layer.layer = 30
	add_child(_layer)
	_hud = Label.new()
	_hud.add_theme_font_size_override("font_size", 18)
	_hud.add_theme_color_override("font_color", Color(0.9, 0.86, 0.72))
	_hud.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_hud.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_hud.position = Vector2(-430, 24)
	_hud.size = Vector2(400, 90)
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_layer.add_child(_hud)
	_hook_props()
	_build_rack()
	_build_shop()
	_update_hud()
	if not Run.report.is_empty() and not Run.report.get("shown", false):
		call_deferred("_show_report")

func _update_hud() -> void:
	_hud.text = "Kasa  %d Kčs\nKontrakt %d · výjezd %d/%d\nKvóta  %d / %d Kčs" % [Run.money, Run.contract, mini(Run.expedition, Run.EXPEDITIONS), Run.EXPEDITIONS, Run.earned, Run.quota()]

# ------------------------------------------------------------------ věci na základně

func _hook_props() -> void:
	for b in L.find_children("*", "StaticBody3D", true, false):
		var p := String(b.get_meta("prompt", ""))
		match p:
			"[E] Skříňka":
				b.set_meta("prompt", "[E] Skříňka – výstroj na výjezd")
				b.set_meta("use", open_loadout)
			"[E] Mříž":
				b.set_meta("prompt", "[E] Mříž – výjezd do terénu")
				b.set_meta("use", open_departure)
			"[E] Televize":
				b.set_meta("prompt", "[E] Televize – stav kontraktu")
				b.set_meta("use", func(): L.say("Kontrakt %d: vyděláno %d z %d Kčs, zbývá %d výjezd(ů)." % [Run.contract, Run.earned, Run.quota(), Run.EXPEDITIONS - Run.expedition + 1]))
	# sesterna je teď výdejna: odemknout
	for d in L.find_children("*", "Node3D", true, false):
		if d.get("label") == "sesterna" and d.has_method("toggle"):
			d.set("state", "closed")
			d.set("label", "výdejna")
			d._rebuild()
	var sign := Label3D.new()
	sign.text = "VÝDEJNA"
	sign.font_size = 64
	sign.pixel_size = 0.004
	sign.modulate = Color(0.95, 0.85, 0.55)
	sign.outline_size = 8
	sign.position = Vector3(12.74, 2.78, 4.35 - 0.015)
	sign.rotation.y = PI
	L.add_child(sign)

## Regál ze základny (plechové police) – staví se za běhu, není součástí bakované mapy.
func _build_rack() -> void:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load("res://assets/lobby/mats/painted_metal_albedo.jpg")
	m.albedo_color = Color(0.55, 0.6, 0.55)
	m.uv1_triplanar = true
	m.metallic = 0.4
	m.roughness = 0.6
	var root := Node3D.new()
	root.name = "Regal"
	L.add_child(root)
	var w := RACK_X.y - RACK_X.x
	var cx := (RACK_X.x + RACK_X.y) * 0.5
	for y in SHELVES:
		_box(root, Vector3(w, 0.025, 0.42), Vector3(cx, y - 0.0125, RACK_Z), m)
	for x in [RACK_X.x + 0.02, RACK_X.y - 0.02]:
		for z in [RACK_Z - 0.19, RACK_Z + 0.19]:
			_box(root, Vector3(0.035, 1.8, 0.035), Vector3(x, 0.9, z), m)
	var sb := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(w, 1.8, 0.42)
	cs.shape = sh
	sb.add_child(cs)
	sb.position = Vector3(cx, 0.9, RACK_Z)
	root.add_child(sb)
	# žárovka nad regálem (teplá, slabá)
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.75, 0.45)
	l.light_energy = 1.4
	l.omni_range = 3.4
	l.shadow_enabled = false          # police by jinak zboží zastínily
	l.position = Vector3(cx, 1.6, RACK_Z - 1.0)
	root.add_child(l)

func _box(parent: Node3D, size: Vector3, pos: Vector3, m: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = m
	mi.position = pos
	parent.add_child(mi)

func _build_shop() -> void:
	if _shop_root: _shop_root.queue_free()
	_shop_root = Node3D.new()
	L.add_child(_shop_root)
	var per := 3
	for i in Run.stock.size():
		var it: Dictionary = Run.stock[i]
		if it.sold: continue
		var shelf: float = SHELVES[mini(i / per, SHELVES.size() - 1)]
		var slot := i % per
		var x: float = lerpf(RACK_X.x + 0.4, RACK_X.y - 0.4, float(slot) / float(per - 1))
		var pos := Vector3(x, shelf, RACK_Z - 0.02)
		var model := _model(it)
		_shop_root.add_child(model)
		model.position = pos
		var tag := Label3D.new()
		tag.text = Run.item_label(it)
		tag.font_size = 32
		tag.pixel_size = 0.0018
		tag.modulate = Color(0.12, 0.1, 0.08)
		tag.outline_size = 0
		tag.no_depth_test = false
		tag.position = Vector3(x, shelf - 0.06, RACK_Z - 0.22)
		tag.rotation.y = PI
		_shop_root.add_child(tag)
		var card := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.24, 0.085)
		card.mesh = q
		var cm := StandardMaterial3D.new()
		cm.albedo_color = Color(0.92, 0.88, 0.75)
		card.material_override = cm
		card.position = tag.position + Vector3(0, 0, 0.004)
		card.rotation.y = PI
		_shop_root.add_child(card)
		var sb := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(0.5, 0.36, 0.3)
		cs.shape = sh
		sb.add_child(cs)
		sb.position = pos + Vector3(0, 0.18, -0.08)
		sb.set_meta("prompt", "[E] Koupit – %s" % Run.item_label(it).replace("\n", " · "))
		sb.set_meta("use", _buy.bind(i))
		_shop_root.add_child(sb)

func _model(it: Dictionary) -> Node3D:
	var n: Node3D
	if it.kind == "gun" and Rig.GUNS.has(it.gun):
		n = load(Rig.GUNS[it.gun].scene).instantiate()
		return _fit(n, 0.66 if it.gun in ["ak", "mp40", "izh54"] else 0.3, Vector3(0, PI * 0.5, PI * 0.5))
	n = Props.make("ammo")
	return _fit(n, 0.3, Vector3.ZERO)

## Zmenší model na danou největší délku a postaví ho dnem na místo.
func _fit(n: Node3D, size: float, rot: Vector3) -> Node3D:
	var holder := Node3D.new()
	var inner := Node3D.new()
	inner.rotation = rot
	holder.add_child(inner)
	inner.add_child(n)
	var bb := AABB()
	var first := true
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = c
		var t := _rel(mi, holder)
		var b := t * mi.get_aabb()
		if first: bb = b; first = false
		else: bb = bb.merge(b)
	var s := size / maxf(maxf(bb.size.x, bb.size.y), maxf(bb.size.z, 0.001))
	inner.scale = Vector3.ONE * s
	inner.position = -Vector3(bb.get_center().x, bb.position.y, bb.get_center().z) * s
	return holder

func _rel(n: Node3D, top: Node3D) -> Transform3D:
	var t := Transform3D()
	var c: Node = n
	while c and c != top:
		if c is Node3D: t = (c as Node3D).transform * t
		c = c.get_parent()
	return t

func _buy(i: int) -> void:
	var msg := Run.buy(i)
	L.say(msg)
	if msg.begins_with("Koupeno"):
		_sound("res://audio/locker_open.wav", 1.3)
		_build_shop()
	_update_hud()

func _sound(f: String, pitch: float) -> void:
	if not ResourceLoader.exists(f): return
	var a := AudioStreamPlayer.new()
	a.stream = load(f)
	a.pitch_scale = pitch
	a.volume_db = -8.0
	add_child(a)
	a.play()
	a.finished.connect(a.queue_free)

# ------------------------------------------------------------------ panely

func _open_panel(title: String) -> VBoxContainer:
	_close_panel()
	ui_open = true
	if L.player: L.player.control_enabled = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.065, 0.06, 0.94)
	sb.border_color = Color(0.55, 0.5, 0.35)
	sb.set_border_width_all(2)
	sb.set_content_margin_all(26)
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.custom_minimum_size = Vector2(640, 0)
	_layer.add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_panel.add_child(v)
	var t := _text(v, title, 26, Color(0.95, 0.85, 0.55))
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_panel.resized.connect(func(): _panel.position = (_panel.get_viewport_rect().size - _panel.size) * 0.5)
	return v

func _close_panel() -> void:
	if _panel: _panel.queue_free()
	_panel = null
	ui_open = false
	if L.player: L.player.control_enabled = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _text(parent: Control, s: String, size := 18, col := Color(0.88, 0.86, 0.8)) -> Label:
	var l := Label.new()
	l.text = s
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l

func _button(parent: Control, s: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = s
	b.add_theme_font_size_override("font_size", 18)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _unhandled_input(e: InputEvent) -> void:
	if ui_open and e is InputEventKey and e.pressed and not e.echo and e.physical_keycode in [KEY_ESCAPE, KEY_TAB]:
		if not (Run.report.get("contract", "") == "fail" and not Run.report.get("shown", false)): _close_panel()
		get_viewport().set_input_as_handled()

func open_loadout() -> void:
	var v := _open_panel("SKŘÍŇKA – VÝSTROJ NA VÝJEZD")
	_text(v, "Vezmi max. %d zbraně. Co si vezmeš, můžeš v terénu ztratit. Zbytek zůstává tady." % Run.MAX_GUNS, 16, Color(0.7, 0.7, 0.65))
	var owned := Run.owned_guns()
	if owned.is_empty():
		_text(v, "Skříňka je prázdná. Na výjezdu dostaneš jen erární brokovnici.")
	for g in owned:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		v.add_child(row)
		var cb := CheckBox.new()
		cb.text = "%s  (%s)" % [Run.GUNS[g].name, Run.GUNS[g].cal]
		cb.button_pressed = Run.loadout.has(g)
		cb.custom_minimum_size = Vector2(300, 0)
		cb.add_theme_font_size_override("font_size", 18)
		cb.toggled.connect(func(_on):
			var msg := Run.toggle_gun(g)
			if msg != "": L.say(msg)
			open_loadout())
		row.add_child(cb)
		var step: int = maxi(int(preload("res://scripts/player_weapon.gd").STATS[g].mag), 2)
		_button(row, "−", func(): Run.change_ammo(g, -step); open_loadout())
		var n := _text(row, "%d / %d nábojů" % [int(Run.loadout.get(g, 0)), int(Run.stash_ammo.get(g, 0))], 18)
		n.custom_minimum_size = Vector2(160, 0)
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_button(row, "+", func(): Run.change_ammo(g, step); open_loadout())
	var loose := []
	for g in Run.stash_ammo:
		if not Run.stash_guns.has(g) and int(Run.stash_ammo[g]) > 0: loose.append("%d× %s" % [int(Run.stash_ammo[g]), Run.GUNS[g].cal])
	if not loose.is_empty(): _text(v, "Náboje bez zbraně: " + ", ".join(loose), 15, Color(0.65, 0.65, 0.6))
	_button(v, "Hotovo  [Esc]", _close_panel)

func open_departure() -> void:
	if Run.report.get("contract", "") == "fail":
		_show_report()
		return
	var v := _open_panel("VÝJEZD %d / %d" % [mini(Run.expedition, Run.EXPEDITIONS), Run.EXPEDITIONS])
	_text(v, "Kontrakt %d · kvóta %d Kčs · zatím vyděláno %d Kčs" % [Run.contract, Run.quota(), Run.earned])
	var gear := []
	for g in Run.loadout:
		if Run.stash_guns.has(g): gear.append("%s (%d nábojů)" % [Run.GUNS[g].name, int(Run.loadout[g])])
	_text(v, "Bereš s sebou: " + (", ".join(gear) if not gear.is_empty() else "nic – dostaneš erární IŽ-54 s deseti broky"))
	_text(v, "Cíl: náhodná bažina, náhodná mise. Když zemřeš, výstroj i nalezené cennosti zůstanou v terénu. Peníze a sklad na základně ti zůstanou.", 16, Color(0.7, 0.7, 0.65))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	v.add_child(row)
	_button(row, "Vyrazit", _depart)
	_button(row, "Ještě ne  [Esc]", _close_panel)

func _depart() -> void:
	Run.depart()
	_close_panel()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	get_node("/root/Loading").goto("res://swamp.tscn")

func _show_report() -> void:
	var r: Dictionary = Run.report
	if r.has("note") and not r.has("mission"):
		L.say(String(r.note))
		r.shown = true
		Run.save()
		return
	var v := _open_panel("NÁVRAT NA ZÁKLADNU" if r.get("ok", false) else "ZTRÁTY HLÁŠENY")
	if r.get("ok", false):
		_text(v, "%s – splněno.\nVýplata %d Kčs (mise %d, prémie %d, cennosti %d)." % [r.mission, r.total, r.pay, r.bonus, r.loot])
	else:
		_text(v, "%s – nepřežil jsi / mise selhala.\nV terénu zůstalo: %s" % [r.get("mission", "Výjezd"), ", ".join(r.lost) if not r.get("lost", []).is_empty() else "nic"])
	match r.get("contract", ""):
		"ok":
			_text(v, "Kontrakt splněn. Prémie %d Kčs. FÚLZZ ti dává další, s vyšší kvótou (%d Kčs)." % [int(r.get("contract_bonus", 0)), Run.quota()], 18, Color(0.7, 0.95, 0.65))
		"fail":
			_text(v, "Kontrakt nesplněn: kvóta %d Kčs, vyděláno %d Kčs.\nFÚLZZ tě odepsal. Run končí." % [Run.quota(), Run.earned], 20, Color(0.95, 0.4, 0.35))
			_button(v, "Začít znovu", func():
				Run.game_over()
				_close_panel()
				get_node("/root/Loading").reload())
			return
	r.shown = true
	Run.save()
	_button(v, "Pokračovat  [Esc]", _close_panel)
