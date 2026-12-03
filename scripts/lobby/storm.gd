extends Node
## Bouřka za okny základny: déšť (smyčka), vítr, blesky a hromy.
## Blesk = krátké záblesky směrového světla „Blesk“ (svítí přes mříže do místností) + rozsvícení oblohy za okny.
## Při silném úderu zakolísají i zářivky v budově.

var _flash: DirectionalLight3D
var _env: Environment
var _sky_mats:=[]
var _thunders:=[]
var _t:=6.0
var _seq:=[]        # [čas, síla] záblesků právě probíhajícího blesku
var _st:=0.0
var _rain: AudioStreamPlayer

func _ready() -> void:
	var root:=get_parent()
	for n in root.find_children("Blesk","DirectionalLight3D",true,false): _flash=n
	for n in root.find_children("*","WorldEnvironment",true,false): _env=(n as WorldEnvironment).environment
	for n in root.find_children("Obloha*","MeshInstance3D",true,false):
		var m: StandardMaterial3D=(n as MeshInstance3D).get_active_material(0)
		if m:
			m=m.duplicate()
			(n as MeshInstance3D).material_override=m
			_sky_mats.append(m)
	for i in range(1,4): _thunders.append(load("res://audio/thunder_%d.wav"%i))
	_rain=AudioStreamPlayer.new()
	var s: AudioStreamWAV=(load("res://audio/amb_rain.wav") as AudioStreamWAV).duplicate()
	s.loop_mode=AudioStreamWAV.LOOP_FORWARD
	s.loop_end=int(s.get_length()*s.mix_rate)
	_rain.stream=s
	_rain.volume_db=-13.0
	_rain.pitch_scale=0.9      # trochu tlumené – posloucháme přes zdi a okna
	add_child(_rain)
	_rain.play()
	if OS.get_environment("LOBBY_FLASH")!="": _apply(float(OS.get_environment("LOBBY_FLASH")))
	else: _apply(0.0)

func _process(dt: float) -> void:
	_t-=dt
	if _t<=0.0 and _seq.is_empty():
		_t=randf_range(9.0,26.0)
		_strike(randf()<0.35)
	if not _seq.is_empty():
		_st+=dt
		var k:=0.0
		while not _seq.is_empty() and _st>_seq[0][0]+_seq[0][2]: _seq.pop_front()
		if not _seq.is_empty() and _st>=_seq[0][0]: k=_seq[0][1]
		_apply(k)
		if _seq.is_empty(): _apply(0.0)

func _strike(big: bool) -> void:
	_st=0.0
	_seq=[]
	var t:=0.0
	for i in randi_range(2,4):
		_seq.append([t,randf_range(0.5,1.0)*(1.6 if big else 1.0),randf_range(0.04,0.11)])
		t+=randf_range(0.06,0.22)
	var a:=AudioStreamPlayer.new()
	a.stream=_thunders.pick_random()
	a.volume_db=(-4.0 if big else -11.0)+randf_range(-2.0,1.0)
	a.pitch_scale=randf_range(0.85,1.05)
	add_child(a)
	get_tree().create_timer(randf_range(0.2,0.6) if big else randf_range(1.0,3.0)).timeout.connect(a.play)
	a.finished.connect(a.queue_free)
	if big:
		# zářivky zakolísají (napětí v síti)
		for l in get_tree().root.find_children("*","Node3D",true,false):
			if l.has_method("_rebuild") and l.get("mode")!=null and l.get("mode")!="dead": l.set("_f",randf_range(0.2,0.7))

func _apply(k: float) -> void:
	if _flash: _flash.light_energy=k*7.0
	for m in _sky_mats: (m as StandardMaterial3D).albedo_color=Color(0.05,0.055,0.07).lerp(Color(0.9,0.95,1.1),clampf(k,0.0,1.0))
	if _env and _env.sky and _env.sky.sky_material is ProceduralSkyMaterial:
		(_env.sky.sky_material as ProceduralSkyMaterial).sky_energy_multiplier=1.0+k*8.0
