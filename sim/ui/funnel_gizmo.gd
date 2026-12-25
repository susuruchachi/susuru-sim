class_name FunnelGizmo
extends Node3D
## 設定画面の 3D で、選んでいる煙突を手で動かすギズモ (Blender の移動・回転ギズモのようなもの)。
## 矢印: 赤 = 左右, 緑 = 前後, 青 = 上下 (付け根を動かす)。輪: オレンジ = 前後の傾き, 水色 = 左右の傾き。
## 黄色の玉 = 煙突の口 (引くと高さが変わる)。マウスでも指でも引ける。つかんでいる間はカメラを回さない。

var tab: FunnelTab
var cam: Camera3D

const AXES := [[Vector3.RIGHT, Color(0.95, 0.3, 0.3)], [Vector3.BACK, Color(0.45, 0.85, 0.25)], [Vector3.UP, Color(0.3, 0.55, 1.0)]]
const RAKE_COLOR := Color(1.0, 0.6, 0.15)
const LIST_COLOR := Color(0.35, 0.9, 1.0)
const BALL_COLOR := Color(1.0, 0.9, 0.2)

var _parts: Node3D
var _scale := 1.0
## つかんでいるもの: "" / "ax0".."ax2" / "rake" / "list" / "height"
var _grab := ""
var _start_mouse := Vector2.ZERO
var _start := {}
var _touch := -1
var _mode := ""


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	if tab == null or cam == null or tab.current().is_empty():
		visible = false
		return
	visible = true
	var f := tab.current()
	var b := FunnelSmoke.base_ship(f, tab.mt)
	# 画面の上でいつも同じ大きさ (平行投影ではカメラが遠くにあるので、距離でなく見えている広さで決める)
	var view_h := cam.size if cam.projection == Camera3D.PROJECTION_ORTHOGONAL \
		else 2.0 * cam.global_position.distance_to(b) * tan(deg_to_rad(cam.fov) * 0.5)
	var s := maxf(view_h * 0.08, 0.05)
	if _parts == null or absf(s - _scale) > 0.02 * _scale or _mode != Gizmo3D.basic_mode():
		_scale = s
		_build()
	_parts.position = b
	var top := _parts.get_node("Ball") as Node3D
	top.position = FunnelSmoke.axis(f) * float(f.get("height", 10.0))


func _build() -> void:
	if _parts:
		_parts.free()
	_parts = Node3D.new()
	add_child(_parts)
	_mode = Gizmo3D.basic_mode()
	var s := _scale
	# 移動と回転は切り替え式 (Gizmo3D.edit_mode)。玉 (高さ) は移動のときだけ
	for a in (AXES if _mode == "move" else []):
		var n := Node3D.new()
		var dir: Vector3 = a[0]
		n.basis = Basis(Quaternion(Vector3.UP, dir)) if not dir.is_equal_approx(Vector3.UP) else Basis.IDENTITY
		var shaft := CylinderMesh.new()
		shaft.top_radius = 0.025 * s
		shaft.bottom_radius = 0.025 * s
		shaft.height = 0.8 * s
		shaft.radial_segments = 8
		n.add_child(_mesh(shaft, a[1], Vector3(0, 0.4 * s, 0)))
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 0.08 * s
		cone.height = 0.22 * s
		cone.radial_segments = 12
		n.add_child(_mesh(cone, a[1], Vector3(0, 0.9 * s, 0)))
		_parts.add_child(n)
	for r in ([[Vector3.RIGHT, RAKE_COLOR], [Vector3.BACK, LIST_COLOR]] if _mode == "rotate" else []):
		var t := TorusMesh.new()
		t.inner_radius = 0.66 * s
		t.outer_radius = 0.7 * s
		t.rings = 48
		t.ring_segments = 6
		var mi := _mesh(t, r[1], Vector3.ZERO)
		mi.basis = Basis(Quaternion(Vector3.UP, r[0]))  # 輪の面が回す軸に直角
		_parts.add_child(mi)
	var sp := SphereMesh.new()
	sp.radius = 0.09 * s
	sp.height = 0.18 * s
	sp.radial_segments = 12
	sp.rings = 6
	var ball := _mesh(sp, BALL_COLOR, Vector3.ZERO)
	ball.name = "Ball"
	ball.visible = _mode == "move"
	_parts.add_child(ball)


func _mesh(m: Mesh, c: Color, p: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.position = p
	var mat := StandardMaterial3D.new()
	mat.albedo_color = c
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true  # モデルの中にあっても見える
	mat.render_priority = 10
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION \
			and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _press(event.position):
				get_viewport().set_input_as_handled()
		elif _grab != "":
			_release()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION and _grab != "" and _touch < 0:
		_drag(event.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch:
		if event.pressed and _grab == "":
			if _press(event.position):
				_touch = event.index
				get_viewport().set_input_as_handled()
		elif not event.pressed and event.index == _touch:
			_release()
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and event.index == _touch and _grab != "":
		_drag(event.position)
		get_viewport().set_input_as_handled()


## 押した所にギズモの部品があればつかむ
func _press(m: Vector2) -> bool:
	var f := tab.current()
	if f.is_empty() or cam == null:
		return false
	var b := FunnelSmoke.base_ship(f, tab.mt)
	var s := _scale
	var tol := 14.0 * get_window().content_scale_factor if get_window() else 14.0
	var best := tol
	var hit := ""
	# 玉 (高さ) を先に: 輪や矢印と重なっても選べるように
	var top := b + FunnelSmoke.axis(f) * float(f.get("height", 10.0))
	var moving := _mode == "move"
	if moving and not cam.is_position_behind(top) and cam.unproject_position(top).distance_to(m) < tol * 1.3:
		hit = "height"
		best = 0.0
	if hit == "":
		for i in (AXES.size() if moving else 0):
			var d := _seg_dist(m, b, b + AXES[i][0] * s)
			if d < best:
				best = d
				hit = "ax%d" % i
		for r in ([] if moving else [["rake", Vector3.RIGHT], ["list", Vector3.BACK]]):
			var d := _ring_dist(m, b, r[1], 0.68 * s)
			if d < best:
				best = d
				hit = r[0]
	if hit == "":
		return false
	_grab = hit
	_start_mouse = m
	_start = {"base": b, "rake": float(f.get("rake", 0.0)), "list": float(f.get("list", 0.0)),
		"height": float(f.get("height", 10.0)), "top": top}
	return true


func _drag(m: Vector2) -> void:
	var b0: Vector3 = _start["base"]
	var base := b0
	var rake: float = _start["rake"]
	var list: float = _start["list"]
	var h: float = _start["height"]
	if _grab.begins_with("ax"):
		var dir: Vector3 = AXES[int(_grab.substr(2))][0]
		base = b0 + dir * _along(m, b0, dir)
	elif _grab == "height":
		var ax := FunnelSmoke.axis(tab.current())
		h = maxf(0.1, h + _along(m, _start["top"], ax))
	else:
		var a: Vector3 = Vector3.RIGHT if _grab == "rake" else Vector3.BACK
		var c := cam.unproject_position(b0)
		var d0 := (_start_mouse - c).angle()
		var d1 := (m - c).angle()
		var dth := wrapf(d1 - d0, -PI, PI)
		# 画面は y が下向き: 軸がこちらを向いているとき、右手の回り (反時計回り) は角度が減る向き
		var facing := signf(a.dot(cam.global_position - b0))
		var ang := rad_to_deg(-dth * (facing if facing != 0.0 else 1.0))
		if _grab == "rake":
			rake = snappedf(rake + ang, 0.5)
		else:
			list = snappedf(list - ang, 0.5)
	tab.set_pose(base, rake, list, h, false)


func _release() -> void:
	_grab = ""
	_touch = -1
	var f := tab.current()
	if not f.is_empty():
		tab.set_pose(FunnelSmoke.base_ship(f, tab.mt), float(f["rake"]), float(f["list"]), float(f["height"]), true)


## マウスを動かした分を、p0 から dir 方向へ何 m 動かしたかにする (画面に映った軸の向きに沿った分だけ)
func _along(m: Vector2, p0: Vector3, dir: Vector3) -> float:
	var a := cam.unproject_position(p0)
	var bb := cam.unproject_position(p0 + dir)
	var d := bb - a  # 1 m あたりの画素
	if d.length_squared() < 1.0e-4:
		return 0.0
	return (m - _start_mouse).dot(d) / d.length_squared()


func _seg_dist(m: Vector2, p0: Vector3, p1: Vector3) -> float:
	if cam.is_position_behind(p0) or cam.is_position_behind(p1):
		return INF
	var a := cam.unproject_position(p0)
	var b := cam.unproject_position(p1)
	return m.distance_to(Geometry2D.get_closest_point_to_segment(m, a, b))


func _ring_dist(m: Vector2, c: Vector3, axis: Vector3, r: float) -> float:
	var u := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
	var v := axis.cross(u)
	var best := INF
	var prev := Vector2.ZERO
	for i in 49:
		var t := TAU * i / 48.0
		var p := c + (u * cos(t) + v * sin(t)) * r
		if cam.is_position_behind(p):
			return INF
		var q := cam.unproject_position(p)
		if i > 0:
			best = minf(best, m.distance_to(Geometry2D.get_closest_point_to_segment(m, prev, q)))
		prev = q
	return best
