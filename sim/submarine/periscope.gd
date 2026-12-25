class_name Periscope
extends Node
## 潜望鏡: 名前で見つけた部品 (無ければ司令塔のいちばん高い所に筒を足す) を上げ下げし、頭の位置を出す。

const RATE := 1.2   ## 上げ下げの速さ [m/s]

var get_ship: Callable
var raised := false
var height := 0.0
var length := 8.0
## 下げているときの頭の位置 (船の座標)
var head := Vector3(0, 3, 0)

var _ship: Ship
var _tube: MeshInstance3D


func fit(s: Ship, want_len: float) -> void:
	_ship = s
	raised = false
	height = 0.0
	_tube = null
	if not s.sub.on:
		return
	length = want_len if want_len > 0.0 else clampf(0.09 * s.hull_length, 4.0, 10.0)
	if not s.place.has("scope") and not s.sub_parts.scopes.is_empty():
		head = s.sub_parts.scopes[0].head
		return
	# 部品が無い: モデルのいちばん高い所 (中心線の近く) から伸ばす
	head = Vector3(0, s.hull_freeboard + 2.0, 0)
	if s.place.has("scope"):
		head = s.place.scope
		if not s.sub_parts.scopes.is_empty():
			return   # 上げ下げする部品はモデルのもの
	elif s._visual:
		var top := -INF
		for p in ModelLoader.collect_triangles(s._visual):
			if p.y > top and absf(p.x) < 0.25 * s.hull_beam + 0.5:
				top = p.y
				head = Vector3(0.0, p.y, p.z)
	var cm := CylinderMesh.new()
	cm.top_radius = 0.09
	cm.bottom_radius = 0.12
	cm.height = length
	cm.radial_segments = 10
	_tube = MeshInstance3D.new()
	_tube.mesh = cm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.2, 0.22, 0.23)
	_tube.material_override = m
	s.add_child(_tube)
	_move()


## 見る所 (レンズ。船の座標)
func eye() -> Vector3:
	return head + Vector3(0, height - 0.15, 0)


## 潜望鏡深度: 艦橋の上が水面の下 2 m になり、上げた潜望鏡の頭が水面から 1.5 m 以上出る深さ
func periscope_depth() -> float:
	return maxf(head.y - _ship.design_waterline + minf(2.0, length - 2.0), 3.0)


func up() -> bool:
	return raised and height > 0.6 * length


func _process(delta: float) -> void:
	if _ship == null or not is_instance_valid(_ship) or not _ship.sub.on:
		return
	var want := length if raised else 0.0
	if is_equal_approx(height, want):
		return
	height = move_toward(height, want, RATE * delta)
	_move()


func _move() -> void:
	if _tube and is_instance_valid(_tube):
		_tube.position = head + Vector3(0, height - 0.5 * length, 0)
		_tube.visible = height > 0.05
	_ship.sub_parts.raise_scopes(height)
