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
## true: 対象に貼り付いて、傾きにも一緒に付いていく (飛行機の「機体固定」)。yaw・pitch は対象から見た向き
var rigid := false
## true: 追尾。機首の向き (上下も) を少し遅れて追う枠 chase から見る。yaw・pitch は枠から見た向き
var chasing := false
var chase := Basis.IDENTITY
## 2 本指のドラッグ (PC は中ボタンのドラッグ) で見る所をずらす (設定画面用)。ずらした量
@export var allow_pan := false
var pan := Vector3.ZERO
## true: 船橋 (ブリッジ) からの視点。船と一緒に揺れる。ドラッグで見回し、ホイール・ピンチで目の高さを変える
var bridge := false
## 船の座標での目の位置 (前 = -Z)
var bridge_eye := Vector3.ZERO
var look_yaw := 0.0
var look_pitch := -0.05
## 見上げられる角度 [rad]
var look_top := 0.9
signal bridge_eye_changed
## 目の高さの範囲 [m]
var eye_min := 0.5
var eye_max := 80.0
## true: 船から離れた所の視点。船の向きには付いていくが、揺れには付いていかない
## (船と一緒に傾けると、遠いほど大きく上下に振られて海に潜ってしまう)
var eye_level := false
## 双眼鏡 (船橋の視点だけ)。倍率はホイール・ピンチで変える
var binoc := false
var binoc_zoom := 7.0
## true: 双眼鏡と同じ見え方で、潜望鏡を覗いている (目の位置は bridge_eye)
var scope := false
const BINOC_MIN := 2.0
const BINOC_MAX := 20.0
var _base_fov := 75.0
## 見回す速さの倍率 (設定画面)
static var sensitivity := 1.0
## 船の上からの視点で、船の傾きのうち打ち消す割合と、打ち消す角度の上限 [rad] (設定画面)
static var steady := 0.75
## 追尾の視点が、機体の横の傾き (ロール) にも付いていくか (設定画面)
static var chase_roll := true
static var steady_max := deg_to_rad(12.0)
signal binoc_changed


func _ready() -> void:
	far = 20000.0
	near = 0.1
	_base_fov = fov


## 視野の広さ (縦の角度 [度])
func set_base_fov(deg: float) -> void:
	_base_fov = deg


func set_binoc(on: bool) -> void:
	binoc = on and bridge
	scope = false
	binoc_changed.emit()


## 潜望鏡を覗く (倍率 1.5 倍から)
func set_scope() -> void:
	bridge = true
	eye_level = false
	set_binoc(true)
	scope = true
	binoc_zoom = 1.5
	look_yaw = 0.0
	look_pitch = 0.0
	binoc_changed.emit()


func _zoom_binoc(k: float) -> void:
	binoc_zoom = clampf(binoc_zoom * k, 1.0 if scope else BINOC_MIN, BINOC_MAX)
	binoc_changed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if Gizmo3D.dragging_any and (event is InputEventScreenDrag or event is InputEventMouseMotion):
		return  # ギズモを動かしている間は回らない
	if bridge and target is Airplane and ((event is InputEventScreenTouch and event.double_tap)
			or (event is InputEventMouseButton and event.double_click and event.button_index == MOUSE_BUTTON_LEFT)):
		look_yaw = 0.0      # 操縦席: 2 回たたくと正面へ
		look_pitch = -0.04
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
			if binoc and before > 1.0 and after > 1.0:
				_zoom_binoc(after / before)
			elif bridge and before > 1.0 and after > 1.0:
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
		if binoc and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom_binoc(1.12 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.12)
		elif bridge and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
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
	bridge_eye.y = clampf(bridge_eye.y + dy, eye_min, eye_max)
	bridge_eye_changed.emit()


## 目の位置を、見ている向き (左右だけ) を前として d [m] 動かす (保存は呼んだ側)
func walk(d: Vector3) -> void:
	bridge_eye += Basis(Vector3.UP, look_yaw) * d
	bridge_eye.y = clampf(bridge_eye.y, eye_min, eye_max)


## 見る向き (船の座標)
func look_dir() -> Vector3:
	return Basis(Vector3.UP, look_yaw) * Basis(Vector3.RIGHT, look_pitch) * Vector3.FORWARD


func set_look_dir(d: Vector3) -> void:
	look_yaw = atan2(-d.x, -d.z)
	look_pitch = asin(clampf(d.y, -1.0, 1.0))


## 船の姿勢から、目の土台にする姿勢 (eye_level なら左右の向きだけ)
func eye_frame(xf: Transform3D) -> Transform3D:
	if not eye_level:
		return xf
	var fw := -xf.basis.z
	return Transform3D(Basis(Vector3.UP, atan2(-fw.x, -fw.z)), xf.origin)


## 船の上の人は、揺れても遠くを見続ける。船の姿勢 b から、傾きを打ち消した頭の姿勢を作る。
## 沈みかけの大きな傾きは、上限を超えた分がそのまま見える
static func steady_basis(b: Basis, share: float, most: float) -> Basis:
	var fw := -b.z
	if share <= 0.0 or Vector2(fw.x, fw.z).length() < 0.2:
		return b
	var q := b.get_rotation_quaternion()
	var level := Quaternion(Vector3.UP, atan2(-fw.x, -fw.z))
	var a := q.angle_to(level)
	if a < 1e-4:
		return b
	return Basis(q.slerp(level, minf(share, most / a)))


## 前と上の向きはそのままで、左右の裏返し・大きさを除いた姿勢。
## 裏返しの姿勢をカメラに入れると、そのあとずっと反対を向き、機体が映らなくなる
static func unmirrored(b: Basis) -> Basis:
	b = b.orthonormalized()
	return b if b.determinant() > 0.0 else Basis(b.y.cross(b.z), b.y, b.z)


## 追尾の枠を、機首がまっすぐ前 (水平) の姿勢から始める
static func chase_start(nose: Vector3) -> Basis:
	var h := Vector3(nose.x, 0.0, nose.z)
	return Basis.looking_at(h.normalized() if h.length() > 0.01 else Vector3.FORWARD, Vector3.UP)


## 追尾の枠 c を dt 秒進める。body = 機体の姿勢、follow = 機首の上げ下げに付いていく割合 (0 = 左右だけ)。
## 前の向きは最短の回り方で機首を追うので、真上・真下を通っても急に振り返らない。
## roll = 機体の横の傾き (ロール) に付いていく割合。付いていかない分は、画面の傾きを地平線に合わせて戻す。真上・真下の近くではゆっくり、
## 宙返りで背面の間は戻さない (戻すと画面が半回転してしまう)
static func chase_step(c: Basis, body: Basis, follow: float, dt: float, roll := 0.0) -> Basis:
	var nose := -body.z
	var flat := Vector2(nose.x, nose.z).length()
	var goal := nose
	if follow < 0.999:
		var h := Vector3(nose.x, 0.0, nose.z)
		if flat < 0.2:
			h = Vector3(-c.z.x, 0.0, -c.z.z)   # 真上・真下では左右の向きが決まらないので、今のまま
		if h.length() > 0.01:
			var el := asin(clampf(nose.y, -1.0, 1.0)) * follow
			goal = h.normalized() * cos(el) + Vector3.UP * sin(el)
	var f := -c.z
	var axis := f.cross(goal)
	var a := f.angle_to(goal) * (1.0 - exp(-4.0 * dt))
	if a > 1e-6:
		c = Basis(axis.normalized() if axis.length() > 1e-5 else c.x, a) * c
	f = -c.z
	var level := 0.0       # 地平線を水平にするのに要る回り
	var rate := 0.0
	var up := Vector3.UP - f * f.y
	if up.length() > 0.05:
		level = c.y.signed_angle_to(up.normalized(), f)
		rate = 2.5 * up.length_squared()
		if c.y.y < 0.0 and body.y.dot(c.y) > 0.0:
			rate *= clampf(1.0 - a / maxf(dt, 1e-4) / 0.15, 0.0, 1.0)   # 背面のまままっすぐ飛び続けるなら戻す
	var turn := clampf(level * (1.0 - exp(-rate * dt)), -dt, dt)   # 水平へ戻す速さは 1 rad/秒まで
	var top := body.y - f * f.dot(body.y)
	if roll > 0.0 and top.length() > 0.05:
		# 速い横転でも遅れて逆に回らないよう、上げ下げより早く追う
		turn = lerpf(turn, c.y.signed_angle_to(top.normalized(), f) * (1.0 - exp(-8.0 * dt)), roll)
	c = Basis(f, turn) * c
	return c.orthonormalized()


## 機体から見た向き (機体固定・追尾) を、世界の向きに直してやめる。今見えている所から続く
func to_free() -> void:
	if rigid and target:
		_yaw_from(target.global_basis.orthonormalized())
	elif chasing:
		_yaw_from(chase)
	rigid = false
	chasing = false


func _yaw_from(b: Basis) -> void:
	var d := b * _offset()
	yaw = atan2(d.x, d.z)
	pitch = clampf(-asin(clampf(d.y, -1.0, 1.0)), -1.45, 1.3)


func _offset() -> Vector3:
	return Vector3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))


func _rotate_by(rel: Vector2) -> void:
	# 計器の大きさに合わせて画面全体の倍率 (content_scale_factor) を変えても回る速さが変わらないように
	rel *= get_window().content_scale_factor * sensitivity
	if bridge:
		if binoc:
			rel /= binoc_zoom  # 拡大しているほどゆっくり (指の下の物が指に付いてくる)
		look_yaw -= rel.x * 0.004
		look_pitch = clampf(look_pitch - rel.y * 0.004, -1.5, look_top)
		return
	ortho = false
	yaw -= rel.x * 0.005
	pitch = clampf(pitch - rel.y * 0.005, -1.45, 1.3)  # 上は水中から見上げる所まで


func _process(_delta: float) -> void:
	if target == null:
		return
	if not bridge and binoc:
		set_binoc(false)
	if binoc:
		# 視野を倍率分せまく (tan で割る)。遠くを見るので手前の切り口も離して深さの精度を上げる
		fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(_base_fov) * 0.5) / binoc_zoom))
	else:
		fov = _base_fov
	if bridge:
		projection = PROJECTION_PERSPECTIVE
		near = 1.0 if binoc else 0.1
		# 物理の刻み (120/60 Hz) と描画の刻みがずれても揺れないよう、補間後の姿勢を使う
		var xf := eye_frame(target.get_global_transform_interpolated())
		global_position = xf * bridge_eye
		if binoc and not target is Rocket:
			# 双眼鏡は人が水平に構えるので、船の横揺れ・縦揺れを打ち消す (向きだけ船に付いていく)
			var fw := -xf.basis.z
			var ship_yaw := atan2(-fw.x, -fw.z)
			global_basis = Basis(Vector3.UP, ship_yaw + look_yaw) * Basis(Vector3.RIGHT, look_pitch)
		else:
			var b := unmirrored(xf.basis)
			if target is Ship:
				b = steady_basis(b, steady, steady_max)
			global_basis = b * Basis(Vector3.UP, look_yaw) * Basis(Vector3.RIGHT, look_pitch)
		return
	# look_at は前の大きさ (裏返しも) を引き継ぐので、まっさらにしてから向ける
	global_basis = Basis.IDENTITY
	# 手前の切り口を離れた視点ほど遠くに置き、遠くの深さの精度 (海岸と海面の重なり) を上げる
	near = clampf(distance * 0.02, 0.1, 4.0)
	var c := target.get_global_transform_interpolated().origin + pan
	var offset := _offset() * distance
	if rigid or chasing:
		var b := chase if chasing else target.get_global_transform_interpolated().basis.orthonormalized()
		projection = PROJECTION_PERSPECTIVE
		global_position = c + b * offset
		look_at(c, b.y)
		return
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


func geo_rebase(sh: Geo.Shift) -> void:
	global_position = sh.v3(global_position)
