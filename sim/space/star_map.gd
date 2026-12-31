class_name StarMap
extends Control
## 3D の星図。海図で表せる所 (地球の人工衛星の軌道あたり) より遠くでは、海図の代わりにこれを開く。
## - 太陽系の天体・軌道・宇宙船・宇宙船の進む道・近くの恒星を、全部本当の位置と大きさの比で置く。床の輪は黄道面
## - なぞると回り、ホイールかピンチで、小惑星の大きさから数千光年まで拡大・縮小する。天体を押すと、説明と「ここへ自動で向かう」
## - そばにいるほかの宇宙船・母港も出す。押すと名前・距離・速さなど。遠くから見ると自分の船と重なるので、「まわりの船」で近くまで寄る
## - mini = true: 計器の小さい星図。見る範囲を自動で決め、押すと大きい星図を開く。演習中などは 3D レーダーにもなる
##
## 位置は太陽を原点にした J2000 [m] を 64 bit で持ち、注目点からの差だけを Vector3 にして、1 単位 = (見る距離 ÷ EYE) に縮めて描く。

signal opened
signal message(t: String)
## 海図の外へ出た・戻った
signal changed(out: bool)

const EYE := 10.0                       # カメラと注目点の間 (星図の単位)
const LY := 9.4607304725808e15
## 海図で表すのは、静止軌道の少し外まで [m]
const CHART_TOP := 4.0e7
const FAR := 5000.0 * LY
const FOV := 45.0
const CYAN := Color(0.45, 0.9, 1.0)
const GREEN := Color(0.4, 1.0, 0.6)
const AMBER := Color(1.0, 0.8, 0.35)
const COLORS := {"sun": Color("fff0b8"), "mercury": Color("b8aca0"), "venus": Color("ecd29a"), "earth": Color("6fb0ff"), "moon": Color("d0d4da"), "mars": Color("ea7a50"),
	"jupiter": Color("ddb890"), "saturn": Color("ead8a4"), "uranus": Color("9fe4ea"), "neptune": Color("6a8cff"), "pluto": Color("cdb59c")}
enum Mode { MAP, RADAR, OFF }

var flight: Flight
var mini := false
var mode: int = Mode.MAP                # 小さい星図の表示
var out := false                        # 海図の外にいる
var chart: ChartPanel
var focus := "ship"                     # "ship"、天体の番号、"*12" (恒星)
var dist := 3.0e11                      # 見る距離 [m]
var yaw := 0.6
var pitch := 0.5
var pick := ""
var items: Array = []                   # 画面に出ている物 [番号, 名前, 画面の位置, 半径, 色, 奥行き]

var _want := 3.0e11
var _foc := PackedFloat64Array([0, 0, 0])
var _slip := PackedFloat64Array([0, 0, 0])      # 注目する物を替えたときの、前の所からのずれ (だんだん 0 に)
var _ship := PackedFloat64Array([0, 0, 0])
var _u := 1.0                           # 1 単位の長さ [m]
var _vp := SubViewport.new()
var _tex := TextureRect.new()
var _over := Control.new()
var _cam := Camera3D.new()
var _grid: MeshInstance3D
var _gridm := ShaderMaterial.new()
var _starm := ShaderMaterial.new()
var _skym := ShaderMaterial.new()
var _glow: MeshInstance3D
var _mark: MeshInstance3D
var _path: MeshInstance3D
var _lead: MeshInstance3D
var _lines := {}                        # 番号 → [節, 材料, 長半径, 作った時刻, 周期]
var _balls := {}
var _path_a := 1.0
var _path_t := 0.0
var _apsis := {}
var _ring_m := 1.0
var _t := 0.0
var _seen := false
var _touches := {}
var _moved := 0.0
var _bar: HFlowContainer
var _info: Label
var _card: PanelContainer
var _about: Label
var _go: Button
var _chart_btn: Button
var _near_btn: Button
var _others := {}                       # 番号 ("@…") → others() の 1 つ
static var _near := {}
## J2000 の赤道座標 → 星図の座標 (x = 春分点、y = 黄道の北)
static var ECL := _ecl()


static func _ecl() -> Basis:
	var e := deg_to_rad(Astro.OBLIQUITY)
	return Basis(Vector3(1, 0, 0), Vector3(0, -sin(e), -cos(e)), Vector3(0, cos(e), -sin(e)))


## 海図で表せないほど遠くか。境目で行ったり来たりしないように、戻るときは少し内側まで
static func beyond(r: Rocket, was := false) -> bool:
	return r != null and (Solar.away() or r.high and r.height_now > CHART_TOP * (0.95 if was else 1.0))


func _init(f: Flight, small := false) -> void:
	flight = f
	mini = small


func _ready() -> void:
	Solar.setup()
	mouse_filter = Control.MOUSE_FILTER_STOP
	if not mini:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		visible = false
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.msaa_3d = Viewport.MSAA_2X
	_vp.handle_input_locally = false
	_vp.positional_shadow_atlas_size = 0
	add_child(_vp)
	_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tex.texture = _vp.get_texture()
	add_child(_tex)
	if mini:
		var sh := Shader.new()
		sh.code = "shader_type canvas_item;
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	COLOR.rgb = texture(TEXTURE, UV).rgb * (0.93 + 0.07 * sin(UV.y * 260.0)) + vec3(0.02, 0.09, 0.13) * smoothstep(0.5, 1.0, d);
	COLOR.a = 0.94 * (1.0 - smoothstep(0.955, 0.97, d));
}"
		var mm := ShaderMaterial.new()
		mm.shader = sh
		_tex.material = mm
	_over.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_over.draw.connect(_paint)
	add_child(_over)
	_scene()
	if not mini:
		_ui()
	visibility_changed.connect(func():
		_touches.clear()
		if not visible:
			_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED)


func _scene() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.004, 0.01, 0.02)
	_cam.environment = env
	_cam.fov = FOV
	_cam.near = 0.05
	_cam.far = 6.0e4       # これより広いと、Godot が視野の面を計算できない。もっと遠い物は、同じ向きの近くに描く
	_vp.add_child(_cam)
	var sky := SphereMesh.new()
	sky.radius = 4.5e4
	sky.height = 9.0e4
	sky.radial_segments = 24
	sky.rings = 12
	_skym.shader = preload("res://sim/space/map_sky.gdshader")
	_skym.render_priority = -100
	_skym.set_shader_parameter("map", load("res://assets/sky/milkyway.png"))
	_skym.set_shader_parameter("back", ECL.transposed())
	_node(sky, _skym)
	_starm.shader = preload("res://sim/space/map_stars.gdshader")
	_starm.render_priority = -90
	_node(near_stars().mesh, _starm)
	var pl := PlaneMesh.new()
	pl.size = Vector2(80, 80)
	_gridm.shader = preload("res://sim/space/map_grid.gdshader")
	_gridm.render_priority = -50
	_grid = _node(pl, _gridm)
	var gm := ShaderMaterial.new()
	gm.shader = preload("res://sim/space/map_glow.gdshader")
	_glow = _node(QuadMesh.new(), gm)
	_path = _node(null, _line_mat(GREEN, 2.2))
	_lead = _node(null, _line_mat(AMBER, 1.6))
	(_lead.material_override as ShaderMaterial).set_shader_parameter("dash", 40.0)
	_mark = _node(_arrow(), null)
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.vertex_color_use_as_albedo = true
	mm.no_depth_test = true
	mm.render_priority = 20
	mm.cull_mode = BaseMaterial3D.CULL_BACK
	_mark.material_override = mm


func _node(m: Mesh, mat: Material) -> MeshInstance3D:
	var i := MeshInstance3D.new()
	i.mesh = m
	i.material_override = mat
	i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	i.custom_aabb = AABB(Vector3.ONE * -1.0e6, Vector3.ONE * 2.0e6)
	_vp.add_child(i)
	return i


static func _line_mat(c: Color, px: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/space/map_line.gdshader")
	m.set_shader_parameter("col", c)
	m.set_shader_parameter("px", px)
	return m


## 宇宙船の印: 前 (-Z) がとがった、ひし形の矢じり
static func _arrow() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := Vector3(0, 0, -1.3)
	var l := Vector3(-0.75, 0, 0.8)
	var r := Vector3(0.75, 0, 0.8)
	var t := Vector3(0, 0.32, 0.45)
	var b := Vector3(0, -0.32, 0.45)
	for f: Array in [[n, r, t, 1.0], [n, t, l, 0.78], [n, l, b, 0.45], [n, b, r, 0.55], [t, r, b, 0.35], [t, b, l, 0.3]]:
		st.set_color(Color(0.55, 1.0, 0.75) * Color(f[3], f[3], f[3]))
		for k in 3:
			st.add_vertex(f[k])
	return st.commit()


# ---------------------------------------------------------------- 恒星

## 近くの恒星: {mesh, pos: [光年、星図の座標], mag: 絶対等級, names: {番号: 名前}}
static func near_stars() -> Dictionary:
	if not _near.is_empty():
		return _near
	var d: Dictionary = (load("res://assets/sky/near_stars.json") as JSON).data
	var b := Marshalls.base64_to_raw(d.stars)
	var n := b.size() / 14
	var v := PackedVector3Array()
	var c := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	var pos := PackedVector3Array()
	var mag := PackedFloat32Array()
	var tint := PackedColorArray()
	for i in n:
		var o := i * 14
		var p := ECL * Vector3(b.decode_float(o), b.decode_float(o + 4), b.decode_float(o + 8))
		var m := b[o + 12] / 8.0 - 10.0
		var col := NightSky.star_color(b[o + 13] / 85.0 - 0.5)
		pos.append(p)
		mag.append(m)
		tint.append(col.linear_to_srgb())
		for k: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
			v.append(p)
			c.append(col)
			uv.append(k)
			uv2.append(Vector2(m, 0.0))
		idx.append_array(PackedInt32Array([i * 4, i * 4 + 1, i * 4 + 2, i * 4, i * 4 + 2, i * 4 + 3]))
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_COLOR] = c
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_TEX_UV2] = uv2
	a[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	var names := {}
	for q: Array in d.names:
		names[int(q[0])] = q[1]
	_near = {"mesh": mesh, "pos": pos, "mag": mag, "tint": tint, "names": names}
	return _near


# ---------------------------------------------------------------- 軌道の形

## 中心から見た位置 p と速度 v の軌道 (楕円か双曲線)。点は今の位置からの差で、長さは a を 1 とする。今の位置の近くほど細かい。
## lim: 双曲線を描く、中心からの距離 [m]。返り値 {pts, k: 明るさ, a, period, peri, apo (今の位置からの差、a = 1)}
static func conic(p: Vector3, v: Vector3, mu: float, lim := INF, half := 96) -> Dictionary:
	var r := p.length()
	var h := p.cross(v)
	if r < 1.0 or h.length() < 1.0:
		return {}
	var ev := v.cross(h) / mu - p / r
	var e := ev.length()
	var en := 0.5 * v.length_squared() - mu / r
	if absf(en) < 1.0e-9 * mu / r:
		en = 1.0e-9 * mu / r
	var a := absf(mu / (2.0 * en))
	var P := ev / e if e > 1.0e-6 else p / r
	var Q := h.normalized().cross(P)
	var b := sqrt(absf(1.0 - e * e))
	var x := p.dot(P) / a
	var y := p.dot(Q) / a
	var pts := PackedVector3Array()
	var k := PackedFloat32Array()
	var out := {"a": a, "period": INF, "e": e}
	var shut := en < 0.0
	var e0 := atan2(y / b, x + e) if shut else asinh(y / b)
	var top := PI if shut else acosh(maxf((lim / a + 1.0) / e, cosh(e0) + 1.0e-6)) if is_finite(lim) else absf(e0) + 3.0
	for i in half * 2 + 1:
		var s := float(i - half) / half
		var w := signf(s) * pow(absf(s), 2.2)
		var at := e0 + PI * w if shut else e0 + (top - e0 if w > 0.0 else top + e0) * w
		if shut:
			pts.append(P * (-2.0 * sin((at + e0) * 0.5) * sin((at - e0) * 0.5)) + Q * (b * 2.0 * cos((at + e0) * 0.5) * sin((at - e0) * 0.5)))
		else:
			pts.append(P * (cosh(e0) - cosh(at)) + Q * (b * (sinh(at) - sinh(e0))))
		k.append(w)
	out.pts = pts
	out.k = k
	if shut:
		out.period = TAU * sqrt(a * a * a / mu)
		out.apo = P * (-1.0 - e) - P * x - Q * y
	out.peri = (P * (1.0 - e) if shut else P * (e - 1.0)) - P * x - Q * y
	return out


## 点の列 → 帯の網。bright: 点ごとの明るさ
static func ribbon(pts: PackedVector3Array, bright: PackedFloat32Array) -> ArrayMesh:
	var n := pts.size()
	if n < 2:
		return null
	var v := PackedVector3Array()
	var nm := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	for i in n:
		var t := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized()
		for s: float in [-1.0, 1.0]:
			v.append(ECL * pts[i])
			nm.append(ECL * t)
			uv.append(Vector2(s, bright[i]))
			uv2.append(Vector2(float(i) / (n - 1), 0.0))
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_NORMAL] = nm
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_TEX_UV2] = uv2
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, a)
	return m


static func _vec(p: PackedFloat64Array) -> Vector3:
	return Vector3(p[0], p[1], p[2])


static func color(b: Solar.Body) -> Color:
	return COLORS.get(b.id, Color("9fb4c4") if b.up and b.up.id != "sun" else Color("a89a88"))


## 天体の軌道の線。時間がたって形がずれたら作り直す
func _orbit_line(b: Solar.Body) -> Array:
	var q: Array = _lines.get(b.id, [])
	if not q.is_empty() and absf(Solar.t - q[3]) < q[4] / 1500.0:
		return q
	var p0 := Solar.local(b, Solar.t - 30.0)
	var p1 := Solar.local(b, Solar.t + 30.0)
	var v := Vector3((p1[0] - p0[0]) / 60.0, (p1[1] - p0[1]) / 60.0, (p1[2] - p0[2]) / 60.0)
	var c := conic(_vec(Solar.local(b, Solar.t)), v, b.up.gm + b.gm)
	if c.is_empty():
		return []
	var k := PackedFloat32Array()
	for w: float in c.k:                 # 通ってきた側を明るく
		k.append(lerpf(1.0, 0.3, w if w > 0.0 else -w * 0.7) if w <= 0.0 else 0.3)
	var m := ribbon(c.pts, k)
	if q.is_empty():
		var mat := _line_mat(color(b), 1.3 if b.up.id == "sun" and not b.std.is_empty() else 0.9)
		mat.render_priority = -20
		q = [_node(m, mat), mat, c.a, Solar.t, c.period]
		_lines[b.id] = q
	else:
		q[0].mesh = m
		q[2] = c.a
		q[3] = Solar.t
		q[4] = c.period
	return q


func _ball(b: Solar.Body) -> Array:
	if _balls.has(b.id):
		var q: Array = _balls[b.id]
		if not q[2]:
			var tx: Variant = q[3][1].get_shader_parameter("map")
			if tx:
				q[2] = true
				q[1].set_shader_parameter("map", tx)
				q[1].set_shader_parameter("has_map", true)
		return q
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/space/map_ball.gdshader")
	m.set_shader_parameter("base", color(b))
	m.set_shader_parameter("star", b.kind == Solar.Kind.STAR)
	m.set_shader_parameter("tint", SolarView._tint(b) if b.kind != Solar.Kind.STAR else Vector3(1.25, 1.1, 0.95))
	m.set_shader_parameter("rim", Color(b.air.col, 0.9) if not b.air.is_empty() else Color(0, 0, 0, 0))
	var s := SphereMesh.new()
	s.radius = 1.0
	s.height = 2.0
	s.radial_segments = 48
	s.rings = 24
	var n := _node(s, m)
	# 写真は、窓の外の天体を描く SolarView と同じものを使う (2 枚持たない)
	var v: SolarView = flight.main.space.view
	var d := v._disc(b)
	v._load(b, d)
	_balls[b.id] = [n, m, false, d]
	if b.id == "saturn":
		var rm := ShaderMaterial.new()
		rm.shader = preload("res://sim/space/map_ring.gdshader")
		rm.set_shader_parameter("map", load("res://assets/solar/saturn_ring.png"))
		rm.set_shader_parameter("r", Vector2(74500.0, 140220.0) * 1000.0 / b.r)
		var qm := QuadMesh.new()
		qm.size = Vector2(5, 5)
		var ring := MeshInstance3D.new()
		ring.mesh = qm
		ring.material_override = rm
		n.add_child(ring)
	return _balls[b.id]


# ---------------------------------------------------------------- 場所

func rocket() -> Rocket:
	return flight.plane as Rocket if flight and flight.active and is_instance_valid(flight.plane) else null


func _body_at(b: Solar.Body) -> PackedFloat64Array:
	Solar.refresh(b)
	return PackedFloat64Array([b.x, b.y, b.z])


func place(id: String) -> PackedFloat64Array:
	if id.begins_with("*"):
		var p: Vector3 = ECL.transposed() * near_stars().pos[int(id.substr(1))]
		return PackedFloat64Array([p.x * LY, p.y * LY, p.z * LY])
	if _others.has(id):
		var o: Vector3 = _to_j2000(rocket()) * _others[id].p
		return PackedFloat64Array([_ship[0] + o.x, _ship[1] + o.y, _ship[2] + o.z])
	return _ship if id == "ship" or not Solar.by.has(id) else _body_at(Solar.by[id])


## 注目点から見た、星図の中の位置
func rel(p: PackedFloat64Array) -> Vector3:
	return ECL * Vector3((p[0] - _foc[0]) / _u, (p[1] - _foc[1]) / _u, (p[2] - _foc[2]) / _u)


## 注目する物を替える。id: "ship"、天体の番号、"*番号"。d: 見る距離 [m] (0 = その物に合わせる)
func look(id: String, d := 0.0) -> void:
	var a := _foc
	focus = id
	var p := place(id)
	_slip = PackedFloat64Array([a[0] - p[0], a[1] - p[1], a[2] - p[2]])
	if d > 0.0:
		_want = d
	elif id.begins_with("*"):
		_want = minf(_want, 6.0 * LY)
	elif Solar.by.has(id):
		_want = Solar.by[id].r * 7.0
	_want = clampf(_want, nearest(), FAR)


## いちばん近づける距離 [m]
func nearest() -> float:
	return Solar.by[focus].r * 2.6 if Solar.by.has(focus) else 0.05 * LY if focus.begins_with("*") else 2000.0


func zoom(k: float) -> void:
	_want = clampf(_want * k, nearest(), FAR)


## 海図の外なら開く (true を返す)。海図の中なら false
func divert() -> bool:
	if visible:
		visible = false
		return true
	if not out:
		return false
	open()
	return true


func open() -> void:
	var r := rocket()
	if r == null:
		return
	_update_ship(r)
	visible = true
	_seen = false
	pick = ""
	look("ship", _auto(r))
	dist = _want
	_slip = PackedFloat64Array([0, 0, 0])


## 今の飛び方が収まる距離 [m]
func _auto(r: Rocket) -> float:
	var b := Solar.main
	var pl := r.autopilot
	if (pl is GravityPilot or pl is TripPilot) and pl.trip and pl.trip != b:
		return clampf(Solar.dist(pl.trip, _ship) * 2.4, b.r * 4.0, 200.0 * Solar.AU)
	var d := r.orbit.radius() if r.high else b.r
	if b.up == null:
		return clampf(d * 2.6, b.r * 6.0, 200.0 * Solar.AU)
	var far := d
	if r.high:
		var e := r.orbit.elements()
		if is_finite(e.apo):
			far = minf(maxf(d, Orbit.R + float(e.apo)), b.soi)
	return maxf(far * 3.2, b.r * 3.6)


func _update_ship(r: Rocket) -> void:
	_ship = Solar.ship(r.orbit) if r.high else _body_at(Solar.main)
	_others.clear()
	if r.high and not mini:
		for o in others(r):
			_others[o.id] = o
	if focus.begins_with("@") and not _others.has(focus):
		look("ship")
	if pick.begins_with("@") and not _others.has(pick):
		_choose("")


## 世界の向き → J2000 の向き
static func _to_j2000(r: Rocket) -> Basis:
	return Solar.world_from_j2000(r.orbit).transposed()


## そばにいるほかの宇宙船 (保存した船・演習の相手) と母港:
## {id, name, kind, p: 船から見た位置 (世界の向き) [m], v: 船から見た速度, len, col, fwd, (hp: 0〜1)}
func others(r: Rocket) -> Array[Dictionary]:
	var l: Array[Dictionary] = []
	var fleet: SavedFleet = flight.main.fleet if flight.main else null
	if is_instance_valid(fleet):
		for f in fleet.flyers:
			if is_instance_valid(f) and f.phase == FleetFlyer.Phase.SPACE and not f.gone:
				l.append({"id": "@f%d" % f.get_instance_id(), "name": "「%s」" % f.stand.title, "kind": "保存した宇宙船", "p": f.global_position - r.global_position, "v": f.rel,
					"len": f.stand.length, "col": Color(0.55, 0.85, 1.0), "fwd": -f.global_basis.z})
	if is_instance_valid(flight.arms):
		for t in flight.arms.targets():
			if t.cls != "ms" and t.cls != "sea":
				l.append({"id": "@a%d" % t.id, "name": t.label, "kind": "演習の相手", "p": t.p, "v": t.v, "len": SpaceFoes.CLASSES[t.cls].size[0], "hp": t.hp / t.max,
					"col": Color(1.0, 0.42, 0.36), "fwd": -t.node.global_basis.z})
	var dock := flight.dock
	if is_instance_valid(dock) and dock.on and is_instance_valid(dock._view) and dock.distance() < 1.0e6:
		l.append({"id": "@dock", "name": dock.port.get("name", "母港"), "kind": "宇宙港", "p": dock._view.global_position - r.global_position, "v": dock.to_world() * -dock.vel,
			"len": 0.0, "col": GREEN, "fwd": Vector3.ZERO})
	var iss: Iss = flight.main.space.iss if flight.main and flight.main.get("space") else null
	if iss and iss.known and iss.rocket() == r and not Solar.away():
		l = l.filter(func(o): return o.id != "@dock" or not dock.at_iss())
		var b := r.orbit.frame().inverse() * iss.frame()
		l.append({"id": "@iss", "name": "ISS", "kind": "国際宇宙ステーション・高さ %d km" % roundi(iss.orbit.alt() / 1000.0), "p": iss.pos, "v": iss.vel, "len": Iss.SIZE, "col": Color(1.0, 0.95, 0.7), "fwd": -b.z})
	return l


# ---------------------------------------------------------------- 毎コマ

func _process(dt: float) -> void:
	var r := rocket()
	if not mini:
		var o := beyond(r, out)
		if o != out:
			out = o
			if chart and (chart.visible or visible):      # 開いていたら、もう一方に替える
				chart.visible = false
				visible = false
				if out:
					open()
				elif r:
					chart.toggle()
			changed.emit(out)
			if r:
				message.emit("海図で表せる所の外へ出ました。星図に切り替えます" if out else "地球の近くに戻りました。海図に切り替えます")
		if visible and r == null:
			visible = false
	if not is_visible_in_tree() or r == null or size.x < 8.0:
		return
	if mini:
		_t -= dt
		if _t > 0.0:
			return
		dt = 1.0 / 15.0 - _t
		_t = 1.0 / 15.0
	_over.queue_redraw()
	if mini and mode == Mode.RADAR:
		_tex.visible = false
		return
	_tex.visible = true
	_update_ship(r)
	if mini:
		focus = Solar.main.id if Solar.main.up and r.high and r.orbit.radius() < Solar.main.r * 12.0 else "ship"
		_want = _auto(r)
		yaw += dt * 0.05
	dist = _want if not _seen else dist * pow(_want / dist, 1.0 - exp(-dt * 7.0))
	_seen = true
	var fade := exp(-dt * 7.0)
	var p := place(focus)
	for i in 3:
		_slip[i] *= fade
		_foc[i] = p[i] + (_slip[i] if not mini else 0.0)
	_u = dist / EYE
	var k: float = get_window().get_final_transform().get_scale().x if is_inside_tree() else 1.0
	var px := Vector2i(size * minf(k, 1700.0 / maxf(size.x, 1.0)))
	if _vp.size != px:
		_vp.size = px
	_cam.basis = Basis.from_euler(Vector3(-pitch, yaw, 0.0))
	_cam.position = _cam.basis.z * EYE
	_draw_space(r, k)
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not mini:
		_text(r)


## 画面の位置 (x, y) と奥行き z (後ろなら z <= 0)
func screen(p: Vector3) -> Vector3:
	var q := (p - _cam.position) * _cam.basis
	var f := size.y * 0.5 / tan(deg_to_rad(FOV * 0.5))
	return Vector3(size.x * 0.5 + q.x / -q.z * f, size.y * 0.5 - q.y / -q.z * f, -q.z) if q.z < -1.0e-4 else Vector3(0, 0, -1)


## 奥行き z にある長さ 1 の画素数
func _px(z: float) -> float:
	return size.y * 0.5 / tan(deg_to_rad(FOV * 0.5)) / maxf(z, 1.0e-4)


func _draw_space(r: Rocket, k: float) -> void:
	items.clear()
	var S := ECL
	_starm.set_shader_parameter("focus", S * Vector3(_foc[0] / LY, _foc[1] / LY, _foc[2] / LY))
	_starm.set_shader_parameter("scale", LY / _u)
	_starm.set_shader_parameter("size", maxf(k, 1.0) * (0.8 if mini else 1.0))
	_ring_m = ring_step(dist * 0.8)
	_gridm.set_shader_parameter("ring", _ring_m / _u)
	_gridm.set_shader_parameter("reach", 26.0)
	var built := 0
	for b in Solar.bodies:
		var at := rel(_body_at(b))
		var s := screen(at)
		var pr := b.r / _u * _px(s.z) if s.z > 0.0 else 0.0
		# ---- 軌道 ----
		var line: Array = _lines.get(b.id, [])
		if b.up:
			var wide: float = (line[2] if not line.is_empty() else (b.std[0] * Solar.AU if not b.std.is_empty() else b.el[1])) / _u * _px(EYE)
			var show := wide > 14.0 and (not mini or wide > 25.0) and (b.up.id == "sun" or at.length() < 400.0)
			if show and built < 6:
				var was: Variant = line[3] if not line.is_empty() else null
				line = _orbit_line(b)
				built += 1 if line.is_empty() or line[3] != was else 0
			if not line.is_empty():
				line[0].visible = show
				if show:
					line[0].transform = Transform3D(Basis.from_scale(Vector3.ONE * (line[2] / _u)), at)
					var c := color(b)
					c.a = clampf((wide - 14.0) / 40.0, 0.0, 1.0) * (0.85 if not b.std.is_empty() or b.up.id != "sun" else 0.4)
					line[1].set_shader_parameter("col", c)
		# ---- 球 ----
		if pr > 1.5 and pr < 1.0e5:
			var q := _ball(b)
			q[0].visible = true
			var sc := Vector3(1, 1, 1.0 - b.flat) * b.r if not b.irregular() else b.shape
			q[0].transform = Transform3D(S * Solar.pole_basis(b) * Basis(Vector3(0, 0, 1), Solar.spin_angle(b)) * Basis.from_scale(sc / _u), at)
			if b.up:
				q[1].set_shader_parameter("sun", S * -Vector3(b.x, b.y, b.z).normalized())
		elif _balls.has(b.id):
			_balls[b.id][0].visible = false
		if b.id == "sun":
			var near := _cam.position + (at - _cam.position).limit_length(2.0e4)
			var g := maxf(pr * 5.0, 46.0 if not mini else 24.0) / maxf(_px(screen(near).z), 1.0e-9)
			_glow.visible = s.z > 0.0 and dist < 0.5 * LY
			_glow.transform = Transform3D(_cam.basis.scaled_local(Vector3.ONE * g), near)
		if s.z <= 0.0:
			continue
		# 親と重なるほど遠くからは、衛星を出さない
		if b.up:
			var o := screen(rel(_body_at(b.up)))
			var gap := Vector2(s.x - o.x, s.y - o.y).length()
			var orbit: float = (b.std[0] * Solar.AU if not b.std.is_empty() else b.el[1]) / _u * _px(EYE)
			if orbit < (16.0 if b.up.id != "sun" else 6.0) and gap < 40.0:
				continue
		items.append([b.id, b.name if b.id != "sun" or dist < 0.1 * LY else "太陽系", Vector2(s.x, s.y), pr, color(b), s.z, at])
	# ---- 恒星の名前 ----
	if dist > 0.02 * LY or focus.begins_with("*"):
		var n := near_stars()
		var f := S * Vector3(_foc[0] / LY, _foc[1] / LY, _foc[2] / LY)
		for i: int in n.names:
			var at: Vector3 = (n.pos[i] - f) * (LY / _u)
			var s := screen(at)
			if s.z > 0.0 and s.z < EYE * 6.0:
				items.append(["*%d" % i, n.names[i], Vector2(s.x, s.y), 0.0, Color(0.85, 0.9, 1.0), s.z, at])
	_ship_marks(r)


func _ship_marks(r: Rocket) -> void:
	var at := rel(_ship)
	var s := screen(at)
	_mark.visible = s.z > 0.0
	var body := Solar.world_from_j2000(r.orbit).transposed() * r.global_basis.orthonormalized() if r.high else Basis.IDENTITY
	_mark.transform = Transform3D((ECL * body).orthonormalized().scaled_local(Vector3.ONE * ((11.0 if not mini else 8.0) / _px(s.z))), at)
	if s.z > 0.0:
		items.append(["ship", "この船", Vector2(s.x, s.y), 9.0, GREEN, s.z, at])
	# ---- ほかの船 (自分の船と重なるほど遠くからは出さない) ----
	var turn := ECL * _to_j2000(r) if not _others.is_empty() else Basis.IDENTITY
	for id: String in _others:
		var o: Dictionary = _others[id]
		var q := at + turn * (o.p as Vector3) / _u
		var z := screen(q)
		if z.z > 0.0 and (Vector2(z.x - s.x, z.y - s.y).length() > 16.0 or id == pick or id == focus):
			items.append([id, o.name, Vector2(z.x, z.y), 7.0, o.col, z.z, q])
	# ---- 進む道 ----
	var gs := r as GravityShip
	_path_t -= get_process_delta_time() if not mini else 1.0 / 15.0
	var free := r.high and not (gs and (gs.inner or gs.lit))
	if free and _path_t <= 0.0:
		_path_t = 0.0 if r.warp > 10.0 else 0.25
		var o := r.orbit
		var p := Solar.to_j2000(Solar.main, o.x, o.y, o.z)
		var v := Solar.to_j2000(Solar.main, o.vx, o.vy, o.vz)
		var c := conic(_vec(p), _vec(v), Orbit.MU, minf(maxf(Solar.main.soi, o.radius() * 1.01), 60.0 * Solar.AU))
		_apsis = c
		if not c.is_empty():
			var b := PackedFloat32Array()
			for w: float in c.k:
				b.append(0.95 if w >= 0.0 else 0.35)
			_path.mesh = ribbon(c.pts, b)
			_path_a = c.a
	_path.visible = free and not _apsis.is_empty()
	if _path.visible:
		_path.transform = Transform3D(Basis.from_scale(Vector3.ONE * (_path_a / _u)), at)
	# ---- 行き先 ----
	var pl := r.autopilot
	var trip: Solar.Body = pl.trip if pl is GravityPilot or pl is TripPilot else null
	_lead.visible = trip != null
	if trip:
		var to := rel(_body_at(trip)) - at
		if pl is TripPilot and pl.arrive > Solar.t:       # 着くころに天体がいる所へ
			to = rel(_later(trip, pl.arrive)) - at
		var L := to.length()
		_lead.visible = L > 1.0e-4
		if _lead.visible:
			if _lead.mesh == null:
				var pts := PackedVector3Array()
				var b := PackedFloat32Array()
				for i in 65:         # 帯の向きが画面の中で変わるので、分けておく。ribbon が掛ける ECL を先に戻す
					pts.append(ECL.transposed() * Vector3(0, 0, -pow(i / 64.0, 2.0)))
					b.append(0.8)
				_lead.mesh = ribbon(pts, b)
			var up := Vector3.UP if absf(to.y) < L * 0.99 else Vector3.RIGHT
			_lead.transform = Transform3D(Basis.looking_at(to / L, up).scaled_local(Vector3.ONE * L), at)


## 時刻 t での位置 (太陽から)
static func _later(b: Solar.Body, t: float) -> PackedFloat64Array:
	var o := PackedFloat64Array([0, 0, 0])
	while b.up:
		var p := Solar.local(b, t)
		for i in 3:
			o[i] += p[i]
		b = b.up
	return o


# ---------------------------------------------------------------- 文字

## 床の輪の間隔 [m]: 切りのよい km・天文単位・光年
static func ring_step(d: float) -> float:
	var one := 1.0 if d < 0.1 * Solar.AU else Solar.AU if d < 0.1 * LY else LY
	var q := pow(10.0, floorf(log(d / one) / log(10.0)))
	var m := d / one / q
	return one * q * (0.5 if m > 5.0 else 0.2 if m > 2.0 else 0.1) * 2.0


static func length_text(d: float) -> String:
	if d >= 0.1 * LY:
		return "%s 光年" % _short(d / LY)
	if d >= 0.1 * Solar.AU:
		return "%s 天文単位" % _short(d / Solar.AU)
	return SolarView.far_text(d)


static func _short(v: float) -> String:
	return str(roundi(v)) if v > 20.0 or absf(v - roundf(v)) < 0.005 else String.num(v, 2)


func _paint() -> void:
	var r := rocket()
	if r == null:
		return
	if mini:
		if mode == Mode.RADAR:
			_paint_radar(r)
		_frame()
		if mode == Mode.RADAR:
			return
	var f := get_theme_default_font()
	var c := _over
	var fs := 14 if not mini else maxi(int(size.y * 0.052), 8)
	var used: Array[Rect2] = []
	var lim := size.x * 0.46
	var o := size * 0.5
	# 大事なものから順に、名前が重ならないように
	var rank := func(q: Array) -> float:
		var id: String = q[0]
		if id == pick or id == "ship":
			return 0.0
		if id == focus:
			return 0.5
		if id.begins_with("@"):
			return 0.7
		if id.begins_with("*"):
			return 3.0 + near_stars().mag[int(id.substr(1))] * 0.02 + q[5] * 0.01
		var b: Solar.Body = Solar.by[id]
		return 1.0 if b.up == null else 1.5 + b.std[0] * 0.001 if not b.std.is_empty() and id != "pluto" else 2.0 if b.up.id != "sun" else 2.5
	items.sort_custom(func(a, b): return rank.call(a) < rank.call(b))
	var balls := items.filter(func(q): return q[3] > 6.0 and q[0] != "ship" and not _others.has(q[0]))
	for q in items:
		var p: Vector2 = q[2]
		if q[5] > 80.0 and rank.call(q) == 2.5:         # 天体に寄っているときは、遠くの小惑星や彗星を出さない
			continue
		if mini and p.distance_to(o) > lim or not mini and not Rect2(-60, -60, size.x + 120, size.y + 120).has_point(p):
			continue
		var hid := false
		for b: Array in balls:
			if b[0] != q[0] and b[5] < q[5] and p.distance_to(b[2]) < b[3]:
				hid = true
				break
		if hid and q[0] != "ship":
			continue
		var col: Color = q[4]
		var id: String = q[0]
		var star := id.begins_with("*")
		var boat := _others.has(id)
		# 床 (黄道面) からの足
		var foot := screen(Vector3(q[6].x, 0.0, q[6].z))
		if (star or not mini) and foot.z > 0.0 and absf(q[6].y) < 60.0 and Vector2(q[6].x, q[6].z).length() < 24.0 and (star or boat or id == "ship" or Solar.by[id].up == null or Solar.by[id].up.id == "sun"):
			var g := Vector2(foot.x, foot.y)
			if g.distance_to(p) > 5.0:
				c.draw_line(p, g, Color(CYAN, 0.28), 1.0, true)
				c.draw_arc(g, 2.5, 0.0, TAU, 10, Color(CYAN, 0.45), 1.0, true)
		var rr: float = q[3]
		if boat:
			_boat_mark(c, q, _others[id])
		elif id != "ship" and not star and rr < 3.0:
			var d := 3.0 if Solar.by[id].up == null or not Solar.by[id].std.is_empty() else 2.0
			if mini:
				d *= 0.7
			c.draw_circle(p, d * 2.2, Color(col, 0.16), true, -1.0, true)
			c.draw_circle(p, d, col, true, -1.0, true)
			rr = d
		if star:
			var i := int(id.substr(1))
			var d := clampf(3.4 - near_stars().mag[i] * 0.16, 1.5, 5.0) * (0.7 if mini else 1.0)
			c.draw_circle(p, d * 2.6, Color(near_stars().tint[i], 0.14), true, -1.0, true)
			c.draw_circle(p, d, near_stars().tint[i], true, -1.0, true)
			rr = d
		if id == pick:
			_target(c, p, maxf(rr, 5.0) + 7.0)
		if mini and (id == "ship" or star or rank.call(q) >= 2.0 and Solar.by[id].up != Solar.main and Solar.by[id] != Solar.main):
			continue
		var t: String = q[1]
		var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var box := Rect2(p + Vector2(minf(rr, 4000.0) + 6.0, -w.y * 0.5), w)
		if rr > size.y * 0.4:
			continue
		if used.any(func(u: Rect2): return u.intersects(box)):
			continue
		used.append(box)
		var at := Vector2(box.position.x, box.end.y - fs * 0.32)
		c.draw_string_outline(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0.02, 0.05, 0.8))
		c.draw_string(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(col.lerp(Color.WHITE, 0.35), 1.0 if id in [pick, focus, "ship"] else 0.82))
	if mini:
		_mini_text(r, f, fs)
		return
	# ---- 軌道のいちばん遠い所・近い所 ----
	if _path.visible and _apsis.get("e", 0.0) > 0.002:
		for k in [["apo", "いちばん遠い所"], ["peri", "いちばん近い所"]]:
			if _apsis.has(k[0]):
				var s := screen(rel(_ship) + ECL * (_apsis[k[0]] as Vector3) * (_path_a / _u))
				if s.z > 0.0:
					var p := Vector2(s.x, s.y)
					c.draw_colored_polygon(PackedVector2Array([p, p + Vector2(-5, -9), p + Vector2(5, -9)]), GREEN)
					c.draw_string_outline(f, p + Vector2(8, -4), k[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 3, Color(0, 0, 0, 0.7))
					c.draw_string(f, p + Vector2(8, -4), k[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, GREEN)
	# ---- 輪の距離 ----
	var right := Vector3(_cam.basis.x.x, 0.0, _cam.basis.x.z).normalized()
	for i in [1, 2, 3, 4]:
		var s := screen(right * (_ring_m / _u * i))
		var t := length_text(_ring_m * i)
		var box := Rect2(s.x + 3, s.y + 1, f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x, 13)
		if s.z > 0.0 and s.x < size.x - 40.0 and not used.any(func(u: Rect2): return u.intersects(box)):
			c.draw_string(f, Vector2(s.x + 3, s.y + 12), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(CYAN, 0.6))


## ほかの船の印: 船首の向きの三角。向きの無い物 (母港) と、こちらを向いているときは菱形
func _boat_mark(c: Control, q: Array, o: Dictionary) -> void:
	var p: Vector2 = q[2]
	var col: Color = q[4]
	c.draw_circle(p, 11.0, Color(col, 0.16), true, -1.0, true)
	var f := (ECL * _to_j2000(rocket()) * (o.fwd as Vector3)) * _cam.basis
	var d := Vector2(f.x, -f.y)
	if d.length() > 0.25:
		d = d.normalized()
		var n := Vector2(-d.y, d.x)
		c.draw_colored_polygon(PackedVector2Array([p + d * 9.0, p + n * 4.5 - d * 6.0, p - n * 4.5 - d * 6.0]), col)
	else:
		c.draw_colored_polygon(PackedVector2Array([p + Vector2(0, -6), p + Vector2(6, 0), p + Vector2(0, 6), p + Vector2(-6, 0)]), col)


static func _target(c: Control, p: Vector2, w: float) -> void:
	for x: float in [-1.0, 1.0]:
		for y: float in [-1.0, 1.0]:
			var q := p + Vector2(x, y) * w
			c.draw_line(q, q - Vector2(x * w * 0.5, 0), AMBER, 2.0)
			c.draw_line(q, q - Vector2(0, y * w * 0.5), AMBER, 2.0)


# ---------------------------------------------------------------- 小さい計器

## 光る金属の枠
func _frame() -> void:
	var c := _over
	var o := size * 0.5
	var rr := size.x * 0.485
	for q in [[0.0, 7.0, Color(0.1, 0.15, 0.2, 0.95)], [2.4, 1.6, Color(0.62, 0.74, 0.84, 0.85)], [-2.6, 1.2, Color(0.02, 0.04, 0.06)]]:
		c.draw_arc(o, rr + q[0], 0.0, TAU, 72, q[2], q[1], true)
	c.draw_arc(o, rr + 1.6, PI * 1.08, PI * 1.72, 32, Color(0.92, 0.98, 1.0, 0.9), 1.8, true)
	c.draw_arc(o, rr - 4.2, 0.0, TAU, 72, Color(CYAN, 0.55), 1.0, true)
	for i in 36:
		var d := Vector2.from_angle(TAU * i / 36.0)
		c.draw_line(o + d * (rr - 4.5), o + d * (rr - (11.0 if i % 9 == 0 else 7.5)), Color(CYAN, 0.75), 1.2, true)


func _mini_text(r: Rocket, f: Font, fs: int) -> void:
	var c := _over
	var e := {} if r is GravityShip and (r.lit or r.inner) else _apsis
	var b := Solar.main
	var t := "%sから %s" % [b.name, SolarView.far_text(r.height_now)] if r.high else b.name
	c.draw_string_outline(f, Vector2(0, size.y * 0.13), t, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, 4, Color(0, 0.02, 0.05, 0.9))
	c.draw_string(f, Vector2(0, size.y * 0.13), t, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, CYAN)
	if is_finite(e.get("period", INF)) and e.get("period", INF) < 3.0e9:
		t = "1 周 " + (RocketPilot.clock(e.period) if e.period < 200000.0 else Trip.span(e.period))
		c.draw_string_outline(f, Vector2(0, size.y * 0.91), t, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, 4, Color(0, 0.02, 0.05, 0.9))
		c.draw_string(f, Vector2(0, size.y * 0.91), t, HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, Color(0.7, 0.85, 0.95))


## レーダーに映る物 [船から見た位置 (世界の向き) m, 色, 大きさ]
func contacts(r: Rocket) -> Array:
	var l := []
	for o in others(r):
		if o.id.begins_with("@f") or o.id == "@iss" and o.p.length() < 1.0e6:
			l.append([o.p, o.col, 3.2])
	if is_instance_valid(flight.arms):
		for t in flight.arms.targets():
			l.append([t.p, AMBER if t.cls == "ms" else Color(0.5, 0.85, 1.0) if t.cls == "sea" else Color(1.0, 0.42, 0.36), 2.0 if t.cls == "ms" else 3.2])
	var dock := flight.dock
	if is_instance_valid(dock) and dock.on and is_instance_valid(dock._view) and dock.distance() < 1.0e6:
		l.append([dock._view.global_position - r.global_position, GREEN, 3.6])
	return l


## 3D レーダー: 船を真ん中に置いた円い板。板より上・下にいる物は、足の長さで分かる。上が船の前
func _paint_radar(r: Rocket) -> void:
	var c := _over
	var o := size * 0.5 + Vector2(0, size.y * 0.05)
	var R := size.x * 0.4
	var f := get_theme_default_font()
	var fs := maxi(int(size.y * 0.052), 8)
	c.draw_circle(size * 0.5, size.x * 0.48, Color(0.01, 0.045, 0.07, 0.92), true, -1.0, true)
	const FLAT := 0.5
	var list := contacts(r)
	var most := 1000.0
	for t: Array in list:
		most = maxf(most, (t[0] as Vector3).length())
	var reach := pow(2.0, ceilf(log(most / 1000.0) / log(2.0))) * 1000.0
	var ring := func(k: float, col: Color, w: float) -> void:
		var pts := PackedVector2Array()
		for i in 49:
			pts.append(o + Vector2(cos(TAU * i / 48.0), sin(TAU * i / 48.0) * FLAT) * R * k)
		c.draw_polyline(pts, col, w, true)
	var disc := PackedVector2Array()
	for i in 48:
		disc.append(o + Vector2(cos(TAU * i / 48.0), sin(TAU * i / 48.0) * FLAT) * R)
	c.draw_colored_polygon(disc, Color(0.05, 0.3, 0.4, 0.3))
	for i in 4:
		ring.call((i + 1) * 0.25, Color(CYAN, 0.75 if i == 3 else 0.3), 1.6 if i == 3 else 1.0)
	for i in 8:
		var d := Vector2.from_angle(TAU * i / 8.0)
		c.draw_line(o, o + Vector2(d.x, d.y * FLAT) * R, Color(CYAN, 0.16), 1.0, true)
	# 正面の視野
	c.draw_colored_polygon(PackedVector2Array([o, o + Vector2(-0.5, -0.87 * FLAT) * R, o + Vector2(0, -FLAT) * R, o + Vector2(0.5, -0.87 * FLAT) * R]), Color(CYAN, 0.1))
	var sw := fmod(Time.get_ticks_msec() / 2600.0, 1.0)
	ring.call(sw, Color(CYAN, 0.5 * (1.0 - sw)), 2.0)
	c.draw_colored_polygon(PackedVector2Array([o + Vector2(0, -6), o + Vector2(4.5, 4), o + Vector2(-4.5, 4)]), GREEN)
	var bi := r.global_basis.orthonormalized().inverse()
	for t: Array in list:
		var p: Vector3 = bi * (t[0] as Vector3)
		var L := p.length()
		p *= sqrt(L / reach) / maxf(L, 1.0) * R          # 近くを広く
		var g := o + Vector2(p.x, p.z * FLAT)
		var q := g + Vector2(0, -p.y * 0.8)
		c.draw_line(g, q, Color(t[1], 0.55), 1.2, true)
		c.draw_arc(g, 2.0, 0.0, TAU, 8, Color(t[1], 0.55), 1.0, true)
		c.draw_circle(q, t[2] * 2.0, Color(t[1], 0.2), true, -1.0, true)
		c.draw_circle(q, t[2], t[1], true, -1.0, true)
	for q in [["3D レーダー", 0.14, CYAN], ["%s まで" % SolarView.far_text(reach) if not list.is_empty() else "近くに何もありません", 0.9, Color(0.7, 0.85, 0.95)]]:
		c.draw_string(f, Vector2(0, size.y * q[1]), q[0], HORIZONTAL_ALIGNMENT_CENTER, size.x, fs, q[2])


# ---------------------------------------------------------------- 操作 (大きい星図)

func _ui() -> void:
	_bar = HFlowContainer.new()
	_bar.add_theme_constant_override("h_separation", 6)
	_bar.add_theme_constant_override("v_separation", 6)
	add_child(_bar)
	_button(_bar, "閉じる (M)", func(): visible = false)
	_button(_bar, "この船", func():
		var r := rocket()
		if r:
			look("ship", _auto(r)))
	_near_btn = _button(_bar, "まわりの船", look_near)
	_button(_bar, "今いる天体", func(): look(Solar.main.id, Solar.main.r * 9.0))
	_button(_bar, "内側の惑星", func(): look("sun", 4.6 * Solar.AU))
	_button(_bar, "太陽系の全体", func(): look("sun", 85.0 * Solar.AU))
	_button(_bar, "近くの恒星", func(): look("sun", 32.0 * LY))
	_button(_bar, "＋", func(): zoom(0.4))
	_button(_bar, "－", func(): zoom(2.5))
	_chart_btn = _button(_bar, "海図", func():
		visible = false
		chart.toggle())
	_info = Label.new()
	_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info.add_theme_font_size_override("font_size", 14)
	_info.add_theme_color_override("font_color", Color(0.75, 0.92, 1.0))
	_info.add_theme_color_override("font_outline_color", Color(0, 0.02, 0.05, 0.85))
	_info.add_theme_constant_override("outline_size", 4)
	add_child(_info)
	_card = PanelContainer.new()
	_card.add_theme_stylebox_override("panel", SpaceConsole.glass(0.9))
	_card.visible = false
	add_child(_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_card.add_child(v)
	_about = Label.new()
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.custom_minimum_size.x = 330
	_about.add_theme_font_size_override("font_size", 14)
	v.add_child(_about)
	var h := HFlowContainer.new()
	h.add_theme_constant_override("h_separation", 6)
	v.add_child(h)
	_go = _button(h, "ここへ自動で向かう", func():
		var id := pick
		_choose("")
		visible = false
		flight.travel_to(id))
	_go.add_theme_color_override("font_color", GREEN)
	_button(h, "ここを真ん中に", func(): look(pick))
	_button(h, "×", func(): _choose(""))
	add_to_group(UiScale.TOP_GROUP)
	resized.connect(fit_top)
	fit_top()


func _button(to: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(44, 40)
	b.add_theme_font_size_override("font_size", 15)
	SpaceConsole.skin(b)
	b.pressed.connect(f)
	to.add_child(b)
	return b


func fit_top() -> void:
	if _bar == null:
		return
	_bar.position = Vector2(12, 10 + UiScale.top)
	_bar.size = Vector2(size.x - 24.0, 0.0)


func _choose(id: String) -> void:
	pick = id
	_card.visible = id != ""


func _text(r: Rocket) -> void:
	_chart_btn.visible = not out
	_near_btn.visible = not _others.is_empty()
	_info.position = Vector2(14, _bar.position.y + _bar.size.y + 8.0)
	var b := Solar.main
	var l := ["%s（日本の日付）" % Trip.date(Solar.t)]
	if r.high:
		l.append("%sの表面から %s" % [b.name, SolarView.far_text(r.height_now)])
		if b.up:
			l.append("太陽から %s" % length_text(Solar.dist(Solar.by.sun, _ship)))
	if r.autopilot:
		l.append(r.autopilot.status())
	l.append("輪の間隔 %s" % length_text(_ring_m))
	_info.text = "\n".join(l)
	if pick == "":
		return
	_about.text = about(pick, r)
	_go.visible = Solar.by.has(pick) and Solar.by[pick] != Solar.main
	_card.reset_size()
	_card.position = Vector2(size.x - _card.size.x - 14.0, size.y - _card.size.y - 14.0)


## この船を真ん中に、まわりの船が全部入るまで寄る
func look_near() -> void:
	var far := 1000.0
	for id in _others:
		if id != "@iss" or _others.size() == 1 or _others[id].p.length() < 1.0e6:
			far = maxf(far, (_others[id].p as Vector3).length())
	look("ship", far * 2.8)


func about(id: String, r: Rocket) -> String:
	if _others.has(id):
		return "\n".join(ContactInfo.space(_others[id], r.global_basis.orthonormalized()))
	var p := place(id)
	var d := Vector3(p[0] - _ship[0], p[1] - _ship[1], p[2] - _ship[2]).length()
	if id == "ship":
		return "この船\n%sのそば" % Solar.main.name
	if id.begins_with("*"):
		var n := near_stars()
		var i := int(id.substr(1))
		var lum := pow(10.0, (4.83 - n.mag[i]) / 2.5)
		var ly := d / LY
		return "%s（恒星）\nここから約 %s 光年・明るさは太陽の %s 倍\n光の速さで %s 年。太陽系の外の星へは、まだ行けません" % [n.names[i], String.num(ly, 1 if ly < 100.0 else 0),
			String.num(lum, 0 if lum > 10.0 else 1 if lum > 1.0 else 5), String.num(ly, 1 if ly < 100.0 else 0)]
	return "%s\nここから %s（光の速さで %s）" % [RocketPanel.about(Solar.by[id]), SolarView.far_text(d - Solar.by[id].r), "%.1f 秒" % (d / 299792458.0) if d < 3.6e10 else Trip.span(d / 299792458.0)]


func tap(p: Vector2) -> void:
	var best := ""
	var near := 30.0
	for q in items:
		var d := maxf(p.distance_to(q[2]) - minf(q[3], 400.0), 0.0) + (4.0 if q[0] == "ship" else 0.0)
		if d < near:
			near = d
			best = q[0]
	if best != "" and best == pick:
		look(best)
	_choose(best)


func _gui_input(event: InputEvent) -> void:
	if event.device == InputEvent.DEVICE_ID_EMULATION and not event is InputEventScreenTouch and not event is InputEventScreenDrag:
		accept_event()
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed and not mini:
			zoom(0.8)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed and not mini:
			zoom(1.25)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_press(-1, event.position, event.pressed)
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_drag(-1, event.position)
	elif event is InputEventScreenTouch:
		_press(event.index, event.position, event.pressed)
	elif event is InputEventScreenDrag:
		_drag(event.index, event.position)
	elif event is InputEventMagnifyGesture and not mini:
		zoom(1.0 / event.factor)
	else:
		return
	accept_event()


func _press(i: int, p: Vector2, down: bool) -> void:
	if down:
		if _touches.is_empty():
			_moved = 0.0
		_touches[i] = p
		if _touches.size() > 1:
			_moved = 1000.0
	elif _touches.has(i):
		_touches.erase(i)
		if _touches.is_empty() and _moved < 10.0:
			if mini:
				opened.emit()
			else:
				tap(p)


func _drag(i: int, p: Vector2) -> void:
	if not _touches.has(i):
		return
	var was: Vector2 = _touches[i]
	_moved += p.distance_to(was)
	if mini:
		_touches[i] = p
		return
	if _touches.size() == 1:
		var d := (p - was) / maxf(size.y, 1.0) * 3.6
		yaw = wrapf(yaw - d.x, -PI, PI)
		pitch = clampf(pitch + d.y, -1.55, 1.55)
	elif _touches.size() == 2:
		var o: Vector2 = _touches.values()[1] if _touches.keys()[0] == i else _touches.values()[0]
		zoom(clampf(was.distance_to(o) / maxf(p.distance_to(o), 1.0), 0.5, 2.0))
	_touches[i] = p
