@tool
extends Node3D
## Dvoukřídlé plechové dveře s drátosklem (assets/lobby/models/door.glb).
## Otvor 1,6 × 2,2 m, počátek uzlu = střed prahu. Křídla se otvírají klávesou E do směru +Z uzlu.
@export_enum("closed","open","ajar","locked") var state:="closed":
	set(v): state=v; if is_inside_tree(): _set_open({"open":1.0,"ajar":0.35}.get(state,0.0))
@export var label:="pokoj"
@export var swing:=1.0     ## 1 = křídla se otvírají na jednu stranu, -1 na druhou
@export var sign:=""       ## cedulka na levém křídle (soubor v assets/lobby/), např. "sign_quarantine.jpg"
@export var sign_side:=1.0 ## 1 = cedulka na straně +Z uzlu, -1 na druhé

const MODEL:="res://assets/lobby/models/door.glb"
var _pivots:=[]
var _open:=0.0
var _shape: CollisionShape3D
var _blocker: StaticBody3D

func _ready() -> void:
	var m: Node3D=load(MODEL).instantiate()
	m.scale=Vector3(1.72/375.7,2.3/356.66,0.0055)
	add_child(m,false,Node.INTERNAL_MODE_BACK)
	var a:=_local_aabb(m)
	m.position=Vector3(-a.get_center().x,-a.position.y,-a.get_center().z)
	# z modelu zůstane jen rám; křídla se staví z kódu (rozřezaná křídla modelu se při otevření rozpadala:
	# okénka a sklo se točila kolem jiného bodu než plech)
	for p in _split_leaves(m): (p as Node3D).queue_free()
	_pivots=_build_leaves(_leaf_material(m))
	_blocker=StaticBody3D.new()
	_shape=CollisionShape3D.new()
	var sh:=BoxShape3D.new()
	sh.size=Vector3(1.6,2.2,0.2)
	_shape.shape=sh
	_blocker.add_child(_shape)
	_blocker.position=Vector3(0,1.1,0)
	add_child(_blocker,false,Node.INTERNAL_MODE_BACK)
	_blocker.set_meta("prompt","[E] Dveře – "+label)
	_blocker.set_meta("use",toggle)
	_set_open({"open":1.0,"ajar":0.35}.get(state,0.0))

func _local_aabb(n: Node3D) -> AABB:
	var a:=AABB(); var first:=true
	var inv:=global_transform.affine_inverse() if is_inside_tree() else Transform3D()
	for c in n.find_children("*","MeshInstance3D",true,false):
		var mi: MeshInstance3D=c
		var b: AABB=(inv*mi.global_transform)*mi.get_aabb()
		if first: a=b; first=false
		else: a=a.merge(b)
	return a

func _set_open(v: float) -> void:
	_open=v
	if _pivots.size()==2:
		(_pivots[0] as Node3D).rotation.y=-v*1.62*swing
		(_pivots[1] as Node3D).rotation.y=v*1.62*swing
	if _shape: _shape.disabled=v>0.3

func toggle() -> void:
	if state=="locked":
		get_tree().call_group("lobby_main","say","Zamčeno. %s."%label.capitalize())
		_sound("res://audio/locker_open.wav",0.7,-10.0)
		return
	var target:=0.0 if _open>0.5 else 1.0
	create_tween().tween_method(_set_open,_open,target,0.9).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_sound("res://audio/gate_open.wav",0.9 if target>0.5 else 1.15,-14.0)

func _sound(f: String, pitch: float, db: float) -> void:
	var s:=AudioStreamPlayer3D.new()
	s.stream=load(f)
	s.pitch_scale=pitch
	s.volume_db=db
	s.position=Vector3(0,1.1,0)
	add_child(s,false,Node.INTERNAL_MODE_BACK)
	s.play()
	s.finished.connect(s.queue_free)

## Rozdělí síť modelu na rám a dvě křídla a pověsí křídla na panty (místní osa Z modelu = nahoru).
func _split_leaves(holder: Node3D) -> Array:
	var mis:=holder.find_children("*","MeshInstance3D",true,false)
	var host: MeshInstance3D=null
	for m in mis:
		if (m as MeshInstance3D).mesh.get_surface_count()>0 and (m as MeshInstance3D).mesh.surface_get_array_len(0)>500: host=m
	if host==null: return []
	var piv:=[]
	for side in [-1.0,1.0]:
		var p:=Node3D.new()
		p.position=Vector3(side*171.5,0,0)
		host.add_child(p)
		piv.append(p)
	var gl:=StandardMaterial3D.new()
	gl.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	gl.albedo_texture=load("res://assets/lobby/gen/glass_wired.png")
	gl.uv1_triplanar=true
	gl.uv1_world_triplanar=true
	gl.uv1_scale=Vector3.ONE/0.5
	gl.roughness=0.45
	for m in mis:
		var mi: MeshInstance3D=m
		var mesh: Mesh=mi.mesh
		var arr: Array=mesh.surface_get_arrays(0)
		var v: PackedVector3Array=arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array=arr[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			idx.resize(v.size())
			for i in v.size(): idx[i]=i
		var groups:=[[],[],[]]
		var is_glass: bool=mi!=host and mesh.surface_get_array_len(0)<50
		for t in range(0,idx.size(),3):
			var c:=(v[idx[t]]+v[idx[t+1]]+v[idx[t+2]])/3.0
			var g:=0
			if is_glass or (absf(c.x)<168.0 and c.z<342.0): g=1 if c.x<0.0 else 2
			(groups[g] as Array).append_array([idx[t],idx[t+1],idx[t+2]])
		var mat: Material=mi.get_active_material(0)
		var glass:=mat!=null and mat.resource_name.begins_with("glass")
		for g in 3:
			if (groups[g] as Array).is_empty(): continue
			var a2:=arr.duplicate()
			a2[Mesh.ARRAY_INDEX]=PackedInt32Array(groups[g])
			var am:=ArrayMesh.new()
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a2)
			am.surface_set_material(0,mat)
			if g==0:
				mi.mesh=am
			else:
				var leaf:=MeshInstance3D.new()
				leaf.mesh=am
				leaf.material_override=gl if glass else mat
				if glass: leaf.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				var p: Node3D=piv[g-1]
				p.add_child(leaf)
				leaf.position=-p.position
		if (groups[0] as Array).is_empty() and mi!=host: mi.visible=false
	return piv

const LEAF_W:=0.795      # šířka křídla (otvor 1,6 m, spára uprostřed)
const LEAF_H:=2.18
const LEAF_T:=0.045
const WIN_X:=Vector2(0.17,0.62)     # okénko od pantu
const WIN_Y:=Vector2(1.08,1.86)

## Materiál křídel: stejný otlučený plech jako rám modelu, jen promítnutý triplanárně (krabice nemají UV modelu).
func _leaf_material(_m: Node3D) -> Material:
	var f:=StandardMaterial3D.new()
	var mp:="res://assets/lobby/mats/"
	f.albedo_texture=load(mp+"rusty_metal_albedo.jpg")
	f.albedo_color=Color(0.42,0.46,0.52)
	f.detail_enabled=true
	f.detail_albedo=load(mp+"painted_metal_albedo.jpg")
	f.detail_blend_mode=BaseMaterial3D.BLEND_MODE_MUL
	f.metallic=0.35
	f.roughness=0.75
	f.uv1_triplanar=true
	f.uv1_scale=Vector3.ONE/0.9
	f.uv2_triplanar=true
	f.uv2_scale=Vector3.ONE/0.45
	return f

## Dvě křídla s okénkem (drátosklo), klikou a cedulkou. Panty na vnějších hranách otvoru.
func _build_leaves(mat: Material) -> Array:
	var gl:=StandardMaterial3D.new()
	gl.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	gl.albedo_texture=load("res://assets/lobby/gen/glass_wired.png")
	gl.uv1_triplanar=true
	gl.uv1_world_triplanar=true
	gl.uv1_scale=Vector3.ONE/0.5
	gl.roughness=0.45
	gl.cull_mode=BaseMaterial3D.CULL_DISABLED
	var knob:=StandardMaterial3D.new()
	knob.albedo_color=Color(0.5,0.46,0.4)
	knob.metallic=0.8
	knob.roughness=0.4
	var piv:=[]
	for side in [-1.0,1.0]:
		var p:=Node3D.new()
		p.position=Vector3(side*0.8,0,0)
		add_child(p,false,Node.INTERNAL_MODE_BACK)
		piv.append(p)
		# křídlo míří od pantu ke středu: místní x = -side
		var leaf:=Node3D.new()
		leaf.scale=Vector3(-side,1,1)
		p.add_child(leaf)
		var w0:=WIN_X.x; var w1:=WIN_X.y; var y0:=WIN_Y.x; var y1:=WIN_Y.y
		_slab(leaf,Vector3(0,0,0),Vector3(LEAF_W,y0,0),mat)                 # pod okénkem
		_slab(leaf,Vector3(0,y1,0),Vector3(LEAF_W,LEAF_H,0),mat)            # nad okénkem
		_slab(leaf,Vector3(0,y0,0),Vector3(w0,y1,0),mat)                    # u pantu
		_slab(leaf,Vector3(w1,y0,0),Vector3(LEAF_W,y1,0),mat)               # u spáry
		var g:=MeshInstance3D.new()
		var q:=QuadMesh.new()
		q.size=Vector2(w1-w0,y1-y0)
		g.mesh=q
		g.material_override=gl
		g.position=Vector3((w0+w1)*0.5,(y0+y1)*0.5,0)
		g.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		leaf.add_child(g)
		# lišty kolem okénka z obou stran
		for z in [-1.0,1.0]:
			for e in [[w0-0.02,w1+0.02,y0-0.02,y0],[w0-0.02,w1+0.02,y1,y1+0.02],[w0-0.02,w0,y0,y1],[w1,w1+0.02,y0,y1]]:
				var b:=_box(leaf,Vector3(e[1]-e[0],e[3]-e[2],0.012),Vector3((e[0]+e[1])*0.5,(e[2]+e[3])*0.5,z*(LEAF_T*0.5+0.006)),mat)
			# klika u spáry
			_box(leaf,Vector3(0.13,0.025,0.025),Vector3(LEAF_W-0.12,1.02,z*0.045),knob)
			_box(leaf,Vector3(0.025,0.06,0.03),Vector3(LEAF_W-0.06,1.02,z*0.03),knob)
		# kopací plech dole
		for z in [-1.0,1.0]: _box(leaf,Vector3(LEAF_W-0.06,0.22,0.004),Vector3(LEAF_W*0.5,0.14,z*(LEAF_T*0.5+0.002)),knob)
		if sign!="" and side<0.0:
			# cedulka pod okénkem na straně, kam se dveře otvírají (do chodby)
			var sm:=StandardMaterial3D.new()
			sm.albedo_texture=load("res://assets/lobby/gen/"+sign)
			sm.roughness=0.6
			var t: Texture2D=sm.albedo_texture
			var w:=0.4
			var h:=w*float(t.get_height())/maxf(float(t.get_width()),1.0)
			var sg:=MeshInstance3D.new()
			var sq:=QuadMesh.new()
			sq.size=Vector2(w,h)
			sg.mesh=sq
			sg.material_override=sm
			sg.position=Vector3(LEAF_W*0.5,0.82,sign_side*(LEAF_T*0.5+0.004))
			if sign_side<0.0: sg.rotation.y=PI
			leaf.add_child(sg)
	return piv

func _slab(parent: Node3D, a: Vector3, b: Vector3, m: Material) -> void:
	_box(parent,Vector3(b.x-a.x,b.y-a.y,LEAF_T),Vector3((a.x+b.x)*0.5,(a.y+b.y)*0.5,0),m)

func _box(parent: Node3D, size: Vector3, pos: Vector3, m: Material) -> MeshInstance3D:
	var mi:=MeshInstance3D.new()
	var bm:=BoxMesh.new()
	bm.size=size
	mi.mesh=bm
	mi.material_override=m
	mi.position=pos
	parent.add_child(mi)
	return mi
