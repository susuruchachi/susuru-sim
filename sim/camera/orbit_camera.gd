class_name OrbitCamera
extends Camera3D
## 対象の周りを回るカメラ。
## PC: 右ドラッグ(または左ドラッグ)で回転、ホイールで距離。
## スマホ・タブレット: 1本指のドラッグで回転、2本指のピンチで距離。
## 操作パネル (テレグラフ・舵輪など) の上で始めたタッチはここに来ない。

@export var target: Node3D
@export var distance := 32.0
var yaw := 0.6
var pitch := -0.35
var _touches := {}   # 指の番号 -> 位置
## true: 平行投影 (遠近なし。横・前・上の図面のような見え方)。ドラッグで回すと遠近ありに戻る (Blender と同じ)
var ortho := false
## 2 本指のドラッグ (PC は中ボタンのドラッグ) で見る所をずらす (設定画面用)。ずらした量
@export var allow_pan := false
var pan := Vector3.ZERO
## true: 船橋 (ブリッジ) からの視点。船と一緒に揺れる。ドラッグで見回し、ホイール・ピンチで目の高さを変える
var bridge := false
## 船の座標での目の位置 (前 = -Z)
var bridge_eye := Vector3.ZERO
var look_yaw := 0.0
var look_pitch := -0.05
signal bridge_eye_changed


func _ready() -> void:
	far = 20000.0
	near = 0.1


func _unhandled_input(event: InputEvent) -> void:
	if Gizmo3D.dragging_any and (event is InputEventScreenDrag or event is InputEventMouseMotion):
		return  # ギズモを動かしている間は回らない
	if event is InputEventScreenTouch:
		if event.pressed:
			_touches[event.index] = event.position
		else:
			_touches.erase(event.index)
	elif event is InputEventScreenDrag:
		if not _touches.has(event.index):
			return
		if _touches.size() >= 2:
			var other := -1
			for k in _touches:
				if k != event.index:
					other = k
					break
			var o: Vector2 = _touches[other]
			var before := o.distance_to(_touches[event.index])
			var after := o.distance_to(event.position)
			if bridge and before > 1.0 and after > 1.0:
				_raise_eye((after - before) * 0.02)
			elif before > 1.0 and after > 1.0:
				distance = clampf(distance * before / after, 4.0, 2000.0)
			# 2 本の指の真ん中が動いた分だけずらす (ピンチだけなら 2 本の動きが打ち消し合う)
			if allow_pan:
				_pan_by(event.relative * 0.5)
		else:
			_rotate_by(event.relative)
		_touches[event.index] = event.position
	elif allow_pan and event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION \
			and (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE or (event.shift_pressed and event.button_mask & MOUSE_BUTTON_MASK_LEFT)):
		_pan_by(event.relative)
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION \
			and (event.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_LEFT)):
		_rotate_by(event.relative)
	elif event is InputEventMouseButton and event.pressed:
		if bridge and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_raise_eye(0.5 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -0.5)
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(distance * 0.9, 4.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(distance * 1.1, 2000.0)


## 画面の上で rel 画素動かした分、見る所を (画面の向きに) ずらす。指の下の物が指に付いてくる量
func _pan_by(rel: Vector2) -> void:
	var vp_h := float(get_viewport().get_visible_rect().size.y)
	if vp_h <= 0.0:
		return
	var view_h := 2.0 * distance * tan(deg_to_rad(fov) * 0.5)
	var k := view_h / vp_h
	pan += (-global_basis.x * rel.x + global_basis.y * rel.y) * k


func _raise_eye(dy: float) -> void:
	bridge_eye.y = clampf(bridge_eye.y + dy, 0.5, 80.0)
	bridge_eye_changed.emit()


func _rotate_by(rel: Vector2) -> void:
	# 計器の大きさに合わせて画面全体の倍率 (content_scale_factor) を変えても回る速さが変わらないように
	rel *= get_window().content_scale_factor
	if bridge:
		look_yaw -= rel.x * 0.004
		look_pitch = clampf(look_pitch - rel.y * 0.004, -1.2, 0.9)
		return
	ortho = false
	yaw -= rel.x * 0.005
	pitch = clampf(pitch - rel.y * 0.005, -1.45, 0.3)


func _process(_delta: float) -> void:
	if target == null:
		return
	if bridge:
		projection = PROJECTION_PERSPECTIVE
		near = 0.1
		# 物理の刻み (120/60 Hz) と描画の刻みがずれても揺れないよう、補間後の姿勢を使う
		var xf := target.get_global_transform_interpolated()
		global_position = xf * bridge_eye
		global_basis = xf.basis.orthonormalized() * Basis(Vector3.UP, look_yaw) * Basis(Vector3.RIGHT, look_pitch)
		return
	# 手前の切り口を離れた視点ほど遠くに置き、遠くの深さの精度 (海岸と海面の重なり) を上げる
	near = clampf(distance * 0.02, 0.1, 4.0)
	var c := target.get_global_transform_interpolated().origin + pan
	var offset := Vector3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch)) * distance
	global_position = c + offset
	if ortho:
		# 遠近ありで対象の所に見えていた広さのまま
		projection = PROJECTION_ORTHOGONAL
		size = 2.0 * distance * tan(deg_to_rad(fov) * 0.5)
		global_position = c + offset.normalized() * (distance + 1000.0)  # 近づいても船が手前で切れない
	else:
		projection = PROJECTION_PERSPECTIVE
	if absf(pitch) > 1.5:
		# 真上・真下から: UP では向きが決まらないので、画面の上 = 横から見たときの奥の向き (船首が右のまま)
		look_at(c, Vector3(-sin(yaw), 0.0, -cos(yaw)))
	else:
		look_at(c, Vector3.UP)
