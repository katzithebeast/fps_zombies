extends Control
## Načítací obrazovka „Genom 3D“: rotující dvoušroubovice DNA v zeleném fosforu, která vybíhá za okraje.
## Přečtená část svítí, mutace blikají rudě. Vlákno se kreslí do SubViewportu, který se nemaže
## (helix = true) – průsvitný obdélník přes minulý snímek dělá dosvit fosforu.

var helix := false
var progress := 0.0          # 0..1
var message := ""
var area := ""
var f := 0
var _t := 0.0
var _mono: SystemFont
var _bold: SystemFont

const GREEN := Color(0.498, 0.847, 0.573)
const LIGHT := Color(0.714, 0.961, 0.765)
const WHITE := Color(0.91, 1.0, 0.94)
const DIM := Color(0.31, 0.58, 0.38)
const RED := Color(1.0, 0.416, 0.302)

func _ready() -> void:
	_mono = SystemFont.new()
	_mono.font_names = PackedStringArray(["VT323", "DejaVu Sans Mono", "Consolas", "Courier New", "monospace"])
	_bold = SystemFont.new()
	_bold.font_names = PackedStringArray(["Oswald", "Impact", "Bahnschrift", "DejaVu Sans", "sans-serif"])
	_bold.font_weight = 700

func _process(dt: float) -> void:
	_t += dt
	f = int(_t * 25.0)
	queue_redraw()

func _draw() -> void:
	if helix: _draw_helix()
	else: _draw_frame()

func _draw_helix() -> void:
	var W := size.x
	var H := size.y
	draw_rect(Rect2(0, 0, W, H), Color(0.016, 0.055, 0.031, 0.45))
	var p := 0.2 + clampf(progress, 0.0, 1.0) * 0.6
	var t := _t * 0.875
	var tilt := 0.42
	var yaw := sin(t * 0.4) * 0.25
	var cam := 900.0
	var R := 105.0
	var L := 2700.0
	var turns := 7.6
	var ct := cos(tilt); var st := sin(tilt); var cy := cos(yaw); var sy := sin(yaw)
	var proj := func(u: float, off: float) -> Vector4:
		var a := u * turns * TAU + t + off
		var X := (u - 0.5) * L
		var Y := sin(a) * R
		var Z := cos(a) * R
		var Y2 := Y * ct - X * st * 0.35
		var X2 := X * ct + Y * st * 0.35
		var X3 := X2 * cy + Z * sy
		var Z3 := -X2 * sy + Z * cy
		var s := cam / (cam + Z3 + 300.0)
		return Vector4(W / 2.0 + X3 * s, H / 2.0 - 10.0 + Y2 * s, Z3, s)
	var items: Array = []
	var N := 84
	for i in N + 1:
		var u := float(i) / N
		var a: Vector4 = proj.call(u, 0.0)
		var b: Vector4 = proj.call(u, PI)
		var read := u < p
		items.append([(a.z + b.z) * 0.5, 0, a, b, read, read and (i * 7) % 11 == 3])
	var M := 470
	for i in M + 1:
		var u := float(i) / M
		for off in [0.0, PI]:
			var q: Vector4 = proj.call(u, off)
			items.append([q.z, 1, q, null, u < p, false])
	items.sort_custom(func(m, n): return m[0] > n[0])
	for it in items:
		var d := 1.0 - (float(it[0]) + R) / (2.0 * R)
		if it[1] == 0:
			var a: Vector4 = it[2]
			var b: Vector4 = it[3]
			var c: Color = (RED if f % 8 < 4 else Color(0.54, 0.17, 0.11)) if it[5] else (LIGHT if it[4] else Color(0.18, 0.42, 0.24))
			c.a = 0.25 + 0.6 * d
			draw_line(Vector2(a.x, a.y), Vector2(b.x, b.y), c, 1.0 + 2.5 * a.w, true)
			if it[4]:
				var mid := Vector2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5)
				draw_rect(Rect2(mid - Vector2(2, 2), Vector2(4, 4)), RED if it[5] else WHITE)
		else:
			var q: Vector4 = it[2]
			var r := 1.5 + 4.5 * q.w * (0.5 + d * 0.7)
			var c: Color = LIGHT if it[4] else Color(0.37, 0.68, 0.45)
			if d > 0.75:
				var g := c
				g.a = 0.18
				draw_circle(Vector2(q.x, q.y), r * 2.4, g)
			c.a = 0.2 + 0.8 * d
			draw_circle(Vector2(q.x, q.y), r, c)

func _draw_frame() -> void:
	var W := size.x
	var H := size.y
	var line := Color(GREEN.r, GREEN.g, GREEN.b, 0.6)
	draw_rect(Rect2(40, 112, W - 80, 2), line)
	draw_rect(Rect2(40, 606, W - 80, 2), line)
	var x := 40.0
	while x <= W - 40:
		var big := int(x - 40) % 40 == 0
		var w := 2.0 if big else 1.0
		var h := 10.0 if big else 5.0
		draw_rect(Rect2(x, 114, w, h), line)
		draw_rect(Rect2(x, 606 - h, w, h), line)
		x += 8.0
	for r in [Rect2(40, 112, 2, 40), Rect2(W - 42, 112, 2, 40), Rect2(40, 568, 2, 40), Rect2(W - 42, 568, 2, 40)]:
		draw_rect(r, line)
	var pct := int(round(clampf(progress, 0.0, 1.0) * 100.0))
	_glow_text(_mono, Vector2(60, 92), "VZOREK 07 · UTOPENEC", 24, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	_glow_text(_mono, Vector2(W - 60, 92), "MUTACE %s %%" % String.num(pct * 0.031, 1).replace(".", ","), 24, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_glow_text(_bold, Vector2(60, 668), "WHAT THEY LEFT BEHIND", 38, Color(0.66, 0.94, 0.72), HORIZONTAL_ALIGNMENT_LEFT)
	_glow_text(_mono, Vector2(W - 60, 668), "%d %%%s" % [pct, "_" if f % 20 < 10 else " "], 34, GREEN, HORIZONTAL_ALIGNMENT_RIGHT)

func _glow_text(font: Font, pos: Vector2, text: String, fs: int, col: Color, align: HorizontalAlignment) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var x := pos.x
	if align == HORIZONTAL_ALIGNMENT_RIGHT: x -= w
	elif align == HORIZONTAL_ALIGNMENT_CENTER: x -= w * 0.5
	var g := Color(GREEN.r, GREEN.g, GREEN.b, 0.22)
	for o in [Vector2(-1.5, 0), Vector2(1.5, 0), Vector2(0, -1.5), Vector2(0, 1.5)]:
		draw_string(font, Vector2(x, pos.y) + o, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, g)
	draw_string(font, Vector2(x, pos.y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
