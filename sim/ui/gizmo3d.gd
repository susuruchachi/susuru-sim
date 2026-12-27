class_name Gizmo3D
extends Node3D
## 3D の場面の中で物を動かす・回す取っ手 (Blender のギズモのようなもの)。どの画面でも使える部品。
## - 矢印 (赤 X・緑 Y・青 Z) をドラッグ: その向きに動かす
## - 輪 (同じ色) をドラッグ: その軸のまわりに回す
## 使い方:
##   var g := Gizmo3D.new()
##   g.allow_rotate = false        # 動かすだけ (煙突の位置など)
##   world.add_child(g)            # カメラより後に足す (カメラより先に指・マウスを受け取る)
##   g.global_transform = ...
##   g.changed.connect(func(xf): ...)      # ドラッグ中ずっと
##   g.drag_ended.connect(func(xf): ...)   # 指・ボタンを離した (保存などはここで)
## 取っ手はいつも画面の上で同じ大きさに見え、船体に隠れない。マウスもタッチも使える。
## ドラッグ中は Gizmo3D.dragging_any が true (OrbitCamera はその間は回らない)。

signal changed(xf: Transform3D)
signal drag_ended(xf: Transform3D)
## 大きさの取っ手を引いた: 引き始めを 1 とした X・Y・Z の倍率 (changed の直前に出る)
signal scaled(f: Vector3)

## 矢印 (動かす) と輪 (回す) を出すか
@export var allow_move := true
@export var allow_rotate := true
## true: 物の向き (自分の軸) で動かす・回す。false: 世界の X/Y/Z
@export var local_space := true
## 画面の高さに対する取っ手の大きさ
@export var screen_size := 0.18
## 動かす向き・回す軸のうち使うもの (X, Y, Z)
@export var axes_enabled := Vector3i(1, 1, 1)
## 回せる軸・大きさを変えられる軸 (大きさは、いつも物の向きに沿って変える)
@export var move_axes := Vector3i(1, 1, 1)
@export var rotate_axes := Vector3i(1, 1, 1)
@export var scale_axes := Vector3i(0, 0, 0)

static var dragging_any := false
## 移動と回転の取っ手を同時に出すと押しにくいので、どちらかだけ出す ("move" / "rotate" / "scale")。
## 画面の切り替えボタンが変える (全部のギズモで共通。FunnelGizmo も見る)。
## 移動だけ・回転だけのギズモは、いつもそれを出す
static var edit_mode := "move"
var _built_mode := ""

const _COLORS := [Color(1.0, 0.3, 0.3), Color(0.4, 1.0, 0.4), Color(0.35, 0.55, 1.0)]
const _ARROW_LEN := 1.0
const _RING_R := 0.75
const _PICK := 0.09   # 取っ手を掴める太さ (取っ手の大きさ比)

var _vis: Node3D
var _parts: Array = []   # [kind ("move"/"rot"), 軸番号, MeshInstance3D]
var _drag := {}          # ドラッグ中: kind, axis, start (Transform3D), ...
var _hover := -1
var _scale := 1.0


func _ready() -> void:
	_vis = Node3D.new()
	add_child(_vis)
	_build()


func _exit_tree() -> void:
	if not _drag.is_empty():
		dragging_any = false


## 使う軸と、回せるかを替える
func set_only(axes: Vector3i, rotate: bool) -> void:
	if axes == axes_enabled and rotate == allow_rotate:
		return
	axes_enabled = axes
	allow_rotate = rotate
	_hover = -1
	if _vis:
		_build()


## 大きさの取っ手が無い物では、「大きさ」のときも移動の取っ手を出す
static func basic_mode() -> String:
	return "rotate" if edit_mode == "rotate" else "move"


func _show_scale() -> bool:
	return edit_mode == "scale" and scale_axes != Vector3i.ZERO


func _show_move() -> bool:
	return allow_move and not _show_scale() and (not allow_rotate or basic_mode() == "move")


func _show_rotate() -> bool:
	return allow_rotate and not _show_scale() and (not allow_move or basic_mode() == "rotate")


func _build() -> void:
	for c in _vis.get_children():
		c.queue_free()
	_parts.clear()
	_built_mode = edit_mode
	for i in 3:
		var dir := Vector3.ZERO
		dir[i] = 1.0
		var b := _basis_for(dir)
		if _show_scale() and scale_axes[i] != 0:
			var mi := MeshInstance3D.new()
			mi.mesh = _scale_mesh()
			mi.transform = Transform3D(b, Vector3.ZERO)
			mi.material_override = _mat(_COLORS[i])
			_vis.add_child(mi)
			_parts.append(["scale", i, mi])
		if _show_move() and axes_enabled[i] != 0 and move_axes[i] != 0:
			var mi := MeshInstance3D.new()
			mi.mesh = _arrow_mesh()
			mi.transform = Transform3D(b, Vector3.ZERO)
			mi.material_override = _mat(_COLORS[i])
			_vis.add_child(mi)
			_parts.append(["move", i, mi])
		if _show_rotate() and axes_enabled[i] != 0 and rotate_axes[i] != 0:
			var mi := MeshInstance3D.new()
			var tm := TorusMesh.new()
			tm.inner_radius = _RING_R - 0.02
			tm.outer_radius = _RING_R + 0.02
			tm.rings = 48
			tm.ring_segments = 6
			mi.mesh = tm
			mi.transform = Transform3D(b, Vector3.ZERO)  # 輪の面は dir に垂直 (TorusMesh は Y 軸まわり)
			mi.material_override = _mat(_COLORS[i])
			_vis.add_child(mi)
			_parts.append(["rot", i, mi])
	var c := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.06
	s.height = 0.12
	c.mesh = s
	c.material_override = _mat(Color(1, 1, 1))
	_vis.add_child(c)


## Y 軸を dir へ向ける回転
static func _basis_for(dir: Vector3) -> Basis:
	if dir.is_equal_approx(Vector3.UP):
		return Basis.IDENTITY
	if dir.is_equal_approx(Vector3.DOWN):
		return Basis(Vector3.RIGHT, PI)
	var ax := Vector3.UP.cross(dir).normalized()
	return Basis(ax, Vector3.UP.angle_to(dir))


static func _arrow_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 8
	for k in n:
		var a0 := TAU * k / n
		var a1 := TAU * (k + 1) / n
		var r := 0.015
		var p0 := Vector3(cos(a0), 0, sin(a0))
		var p1 := Vector3(cos(a1), 0, sin(a1))
		# 軸の棒
		for v in [p0 * r, p1 * r + Vector3(0, 0.8, 0), p1 * r, p0 * r, p0 * r + Vector3(0, 0.8, 0), p1 * r + Vector3(0, 0.8, 0)]:
			st.add_vertex(v)
		# 先の円錐
		for v in [p0 * 0.06 + Vector3(0, 0.8, 0), Vector3(0, _ARROW_LEN, 0), p1 * 0.06 + Vector3(0, 0.8, 0)]:
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()


## 大きさの取っ手: 棒の先に箱
static func _scale_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var m := BoxMesh.new()
	m.size = Vector3(0.03, 0.85, 0.03)
	st.append_from(m, 0, Transform3D(Basis.IDENTITY, Vector3(0, 0.425, 0)))
	m = BoxMesh.new()
	m.size = Vector3.ONE * 0.13
	st.append_from(m, 0, Transform3D(Basis.IDENTITY, Vector3(0, 0.9, 0)))
	return st.commit()


static func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.no_depth_test = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = 10
	return m


## 取っ手の向き (local_space なら自分の向き、そうでなければ世界の軸)。大きさは除く
func _frame() -> Basis:
	return global_transform.basis.orthonormalized() if local_space or _show_scale() else Basis.IDENTITY


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return
	if _built_mode != edit_mode and _drag.is_empty():
		_build()
		_hover = -1
	# 画面の上でいつも同じ大きさ
	var d := cam.global_position.distance_to(global_position)
	var h := 2.0 * d * tan(deg_to_rad(cam.fov) * 0.5) if cam.projection == Camera3D.PROJECTION_PERSPECTIVE else cam.size
	_scale = maxf(h * screen_size, 1e-4)
	_vis.global_transform = Transform3D(_frame().scaled(Vector3.ONE * _scale), global_position)
	for i in _parts.size():
		var mat: StandardMaterial3D = (_parts[i][2] as MeshInstance3D).material_override
		var col: Color = _COLORS[_parts[i][1]]
		mat.albedo_color = Color(1.0, 0.9, 0.2) if (i == _hover or (not _drag.is_empty() and _drag.part == i)) else col


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var press := false
	var release := false
	var pos := Vector2.ZERO
	var motion := false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		press = event.pressed
		release = not event.pressed
		pos = event.position
	elif event is InputEventMouseMotion:
		motion = true
		pos = event.position
	elif event is InputEventScreenTouch and event.index == 0:
		press = event.pressed
		release = not event.pressed
		pos = event.position
	elif event is InputEventScreenDrag and event.index == 0:
		motion = true
		pos = event.position
	else:
		return
	if press and _drag.is_empty():
		var i := pick(cam, pos)
		if i < 0:
			return
		_start(i, cam, pos)
		get_viewport().set_input_as_handled()
	elif motion:
		if _drag.is_empty():
			if event is InputEventMouseMotion:
				_hover = pick(cam, pos)
			return
		_move(cam, pos)
		get_viewport().set_input_as_handled()
	elif release and not _drag.is_empty():
		_drag = {}
		dragging_any = false
		get_viewport().set_input_as_handled()
		drag_ended.emit(global_transform)


## 画面の点 pos の下にある取っ手の番号 (無ければ -1)
func pick(cam: Camera3D, pos: Vector2) -> int:
	var ro := cam.project_ray_origin(pos)
	var rd := cam.project_ray_normal(pos)
	var f := _frame()
	var c := global_position
	var best := -1
	var best_t := INF
	var thr := _PICK * _scale
	for i in _parts.size():
		var ax: Vector3 = f[_parts[i][1]]
		if _parts[i][0] != "rot":
			var r := _ray_segment(ro, rd, c + ax * 0.15 * _scale, c + ax * _ARROW_LEN * _scale)
			if r.x < thr and r.y < best_t:
				best = i
				best_t = r.y
		else:
			var denom := rd.dot(ax)
			if absf(denom) < 1e-4:
				continue
			var t := (c - ro).dot(ax) / denom
			if t <= 0.0:
				continue
			var hit := ro + rd * t
			if absf(hit.distance_to(c) - _RING_R * _scale) < thr and t < best_t:
				best = i
				best_t = t
	return best


## 光線と線分の [いちばん近い距離, 光線の上の距離]
static func _ray_segment(ro: Vector3, rd: Vector3, a: Vector3, b: Vector3) -> Vector2:
	var best := Vector2(INF, INF)
	for k in 17:
		var p := a.lerp(b, k / 16.0)
		var t := maxf((p - ro).dot(rd), 0.0)
		var d := (ro + rd * t).distance_to(p)
		if d < best.x:
			best = Vector2(d, t)
	return best


func _start(i: int, cam: Camera3D, pos: Vector2) -> void:
	var ax: Vector3 = _frame()[_parts[i][1]]
	_drag = {"part": i, "kind": _parts[i][0], "ax": ax, "start": global_transform}
	if _drag.kind != "rot":
		_drag["t0"] = _axis_param(cam, pos, global_position, ax)
	else:
		_drag["v0"] = _ring_vec(cam, pos, global_position, ax)
	dragging_any = true


func _move(cam: Camera3D, pos: Vector2) -> void:
	var st: Transform3D = _drag.start
	var ax: Vector3 = _drag.ax
	if _drag.kind == "move":
		var t := _axis_param(cam, pos, st.origin, ax)
		if is_nan(t) or is_nan(float(_drag.t0)):
			return
		global_transform = Transform3D(st.basis, st.origin + ax * (t - float(_drag.t0)))
	elif _drag.kind == "scale":
		var t := _axis_param(cam, pos, st.origin, ax)
		if is_nan(t) or is_nan(float(_drag.t0)):
			return
		var f := Vector3.ONE
		f[_parts[_drag.part][1]] = clampf(t / maxf(float(_drag.t0), 0.05 * _scale), 0.05, 50.0)
		scaled.emit(f)
	else:
		var v0: Vector3 = _drag.v0
		var v1 := _ring_vec(cam, pos, st.origin, ax)
		if v0 == Vector3.ZERO or v1 == Vector3.ZERO:
			return
		var ang := atan2(v0.cross(v1).dot(ax), v0.dot(v1))
		global_transform = Transform3D(Basis(ax, ang) * st.basis, st.origin)
	changed.emit(global_transform)


## 軸 (c を通り ax の向き) の上で、光線にいちばん近い点の位置 (c からの距離)
static func _axis_param(cam: Camera3D, pos: Vector2, c: Vector3, ax: Vector3) -> float:
	var ro := cam.project_ray_origin(pos)
	var rd := cam.project_ray_normal(pos)
	var w := c - ro
	var b := ax.dot(rd)
	var den := 1.0 - b * b
	if den < 1e-5:
		return NAN  # 軸が視線と平行
	return (b * rd.dot(w) - ax.dot(w)) / den


## 輪の面 (c を通り ax に垂直) と光線の交点の、c からの向き
static func _ring_vec(cam: Camera3D, pos: Vector2, c: Vector3, ax: Vector3) -> Vector3:
	var ro := cam.project_ray_origin(pos)
	var rd := cam.project_ray_normal(pos)
	var den := rd.dot(ax)
	if absf(den) < 1e-4:
		return Vector3.ZERO
	var hit := ro + rd * ((c - ro).dot(ax) / den)
	var v := hit - c
	return v.normalized() if v.length() > 1e-6 else Vector3.ZERO
