extends Node
## Autoload „Loading“: načítací obrazovka B6 „Genom 3D“ (zelený monitor) a přechody mezi scénami.
##
## Loading.goto("res://swamp.tscn") – zatmí do načítací obrazovky, scénu načte v pozadí
## (ResourceLoader ve vlákně), starou scénu uvolní a novou přidá. Mapy, které se generují
## v _ready (bažina, poolrooms), mezi kroky volají `await Loading.stage("text", 0.6)`:
## načítačka se tak mezi kroky překreslí a hra nevypadá zamrzle. Mimo načítání je stage()
## okamžitý (testy a nástroje se nezdrží ani o snímek).

signal finished

const GenomeView := preload("res://scripts/loading/genome_view.gd")
const AREA := {
	"res://swamp.tscn": "BAŽINA",
	"res://poolrooms.tscn": "POOLROOMS",
	"res://lobby.tscn": "ZÁKLADNA FÚLZZ",
	"res://main.tscn": "LÁZNĚ",
}

var active := false           # právě běží přechod (scény podle toho dělí _ready na kroky)
var _layer: CanvasLayer
var _out: TextureRect
var _mat: ShaderMaterial
var _vp: SubViewport
var _hvp: SubViewport
var _view: Control
var _helix: Control
var _shown := 0.0             # zobrazený průběh (plynule dohání cílový)
var _target := 0.0
var _t0 := 0.0
var _fade := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# vlákno DNA: SubViewport, který se nemaže (dosvit fosforu)
	_hvp = _make_vp(SubViewport.CLEAR_MODE_NEVER)
	_helix = GenomeView.new()
	_helix.helix = true
	_helix.size = Vector2(1280, 720)
	_hvp.add_child(_helix)
	# celý obraz: pozadí, vlákno (sčítá světlo), rámeček a texty
	_vp = _make_vp(SubViewport.CLEAR_MODE_ALWAYS)
	var bg := TextureRect.new()
	var gt := GradientTexture2D.new()
	var g := Gradient.new()
	g.set_color(0, Color(0.055, 0.141, 0.086))
	g.set_color(1, Color(0.008, 0.016, 0.012))
	g.add_point(0.6, Color(0.024, 0.071, 0.039))
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.45)
	gt.fill_to = Vector2(1.1, 1.0)
	gt.width = 256
	gt.height = 144
	bg.texture = gt
	bg.size = Vector2(1280, 720)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_vp.add_child(bg)
	var hx := TextureRect.new()
	hx.texture = _hvp.get_texture()
	hx.size = Vector2(1280, 720)
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	hx.material = add
	_vp.add_child(hx)
	_view = GenomeView.new()
	_view.size = Vector2(1280, 720)
	_vp.add_child(_view)
	# výstup přes celou obrazovku: řádky, pruh, vinětace monitoru
	_layer = CanvasLayer.new()
	_layer.layer = 120
	_layer.visible = false
	add_child(_layer)
	_out = TextureRect.new()
	_out.texture = _vp.get_texture()
	_out.set_anchors_preset(Control.PRESET_FULL_RECT)
	_out.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_out.stretch_mode = TextureRect.STRETCH_SCALE
	_out.mouse_filter = Control.MOUSE_FILTER_STOP
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/loading_crt.gdshader")
	_out.material = _mat
	_layer.add_child(_out)
	_set_running(false)
	var test := OS.get_environment("HLADINA_LOADING_TEST")      # test: přechod + snímky do /tmp/ld_*.png
	if test != "": _self_test.call_deferred(test)

func _self_test(path: String) -> void:
	await get_tree().create_timer(2.0).timeout
	var t0 := Time.get_ticks_msec()
	goto(path)
	var n := 0
	while active:
		await get_tree().create_timer(0.7).timeout
		if DisplayServer.get_name() != "headless": get_viewport().get_texture().get_image().save_png("/tmp/ld_%02d.png" % n)
		print("LOADING %.1f s  %d %%  %s" % [(Time.get_ticks_msec() - t0) / 1000.0, int(_shown * 100), _view.message])
		n += 1
	print("LOADING hotovo za %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	await get_tree().create_timer(1.0).timeout
	if DisplayServer.get_name() != "headless": get_viewport().get_texture().get_image().save_png("/tmp/ld_end.png")
	get_tree().quit()

func _make_vp(clear: int) -> SubViewport:
	var v := SubViewport.new()
	v.size = Vector2i(1280, 720)
	v.transparent_bg = false
	v.render_target_clear_mode = clear
	v.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(v)
	return v

func _set_running(on: bool) -> void:
	for v in [_hvp, _vp]:
		v.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	_view.set_process(on)
	_helix.set_process(on)

func _process(dt: float) -> void:
	if not _layer.visible: return
	_shown = move_toward(_shown, _target, dt * 0.9)
	_view.progress = _shown
	_helix.progress = _shown
	_mat.set_shader_parameter("fade", _fade)

## Krok načítání (volají ho mapy z _ready). Mimo načítání nedělá nic a nečeká.
func stage(text: String, frac: float) -> void:
	if not active: return
	_view.message = text
	_target = maxf(_target, clampf(frac, 0.0, 1.0))
	await get_tree().process_frame
	await get_tree().process_frame

## Přechod na scénu přes načítací obrazovku.
func goto(path: String) -> void:
	if active: return
	active = true
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_t0 = Time.get_ticks_msec() / 1000.0
	_shown = 0.0
	_target = 0.02
	_view.area = AREA.get(path, "OBLAST")
	_view.message = "Navazuji spojení"
	_view.progress = 0.0
	_set_running(true)
	_layer.visible = true
	await _fade_to(1.0, 0.25)
	# 1) soubory scény ve vlákně
	ResourceLoader.load_threaded_request(path, "", true)
	var prog := []
	while true:
		var st := ResourceLoader.load_threaded_get_status(path, prog)
		if st == ResourceLoader.THREAD_LOAD_LOADED: break
		if st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_error("Loading: nelze načíst " + path)
			break
		_target = maxf(_target, 0.05 + float(prog[0]) * 0.3 if not prog.is_empty() else 0.05)
		_view.message = "Stahuji data oblasti"
		await get_tree().process_frame
	var packed: PackedScene = ResourceLoader.load_threaded_get(path)
	# 2) stará scéna pryč, nová dovnitř (její _ready si dál hlásí kroky přes stage())
	_view.message = "Rozbaluji oblast"
	_target = maxf(_target, 0.38)
	await get_tree().process_frame
	var old := get_tree().current_scene
	if old:
		old.queue_free()
		await get_tree().process_frame
	var inst := packed.instantiate()
	await get_tree().process_frame
	get_tree().root.add_child(inst)
	get_tree().current_scene = inst
	# scény, které se staví po krocích, si nastaví loading_done = false a na konci true
	while inst.get("loading_done") == false:
		await get_tree().process_frame
	_view.message = "Spojení navázáno"
	_target = 1.0
	while _shown < 0.999:
		await get_tree().process_frame
	await get_tree().create_timer(0.35).timeout
	await _fade_to(0.0, 0.35)
	_layer.visible = false
	_set_running(false)
	active = false
	finished.emit()

## Znovu načíst aktuální scénu (např. další výjezd na novou mapu).
func reload() -> void:
	var cur := get_tree().current_scene
	if cur and cur.scene_file_path != "": goto(cur.scene_file_path)
	else: get_tree().reload_current_scene()

func _fade_to(v: float, dur: float) -> void:
	var tw := create_tween()
	tw.tween_property(self, "_fade", v, dur)
	await tw.finished
