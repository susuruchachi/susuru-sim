class_name SpaceConsole
extends Control
## 宇宙船の操縦席の計器盤。本物の 3D で組んで、小さな別の画面 (SubViewport) に描く:
## 真ん中に姿勢の球と、いつも水平を保つ輪・進む向きの印・出力と燃料の弧、左右に内側を向いた表示板、手前に傾いた機関の表示板。
## 文字は Label3D なので、板と一緒に傾く。数字は RocketHud が set_text で入れる。

const CYAN := Color(0.45, 0.9, 1.0)
const DIM := Color(0.55, 0.74, 0.86)
const TURN := 0.42                      # 左右の板の傾き [rad]
const BALL := Vector3(0, 0.12, 0)
const R := 0.56
const WIDE := 4.1                       # 映す幅
const HIGH := 2.06

var _vp := SubViewport.new()
var _tex := TextureRect.new()
var _ball := ShaderMaterial.new()
var _ring := ShaderMaterial.new()
var _level: Node3D
var _roll: Node3D
var _marks := {}
var _texts := {}                        # 名前 → [Label3D, 幅, 大きさ]
var _nums: Array = []
var _t := 0.0


## ガラスの板の見た目 (光る縁と、斜めの光)
static func glass(a := 0.72) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.015, 0.05, 0.085, a)
	sb.border_color = Color(0.4, 0.85, 1.0, 0.6)
	sb.set_border_width_all(1)
	sb.border_width_top = 2
	sb.set_corner_radius_all(9)
	sb.corner_detail = 1                # 角を斜めに切る
	sb.shadow_color = Color(0.15, 0.65, 1.0, 0.16)
	sb.shadow_size = 5
	sb.set_content_margin_all(10)
	return sb


## ボタンを、縁の光る厚みのある押しボタンにする
static func skin(b: Button) -> void:
	for s: String in ["normal", "hover", "pressed", "disabled"]:
		var sb := glass(0.8)
		var down := s == "pressed"
		sb.bg_color = Color(0.05, 0.12, 0.18, 0.86) if not down else Color(0.06, 0.3, 0.42, 0.95)
		if s == "hover":
			sb.bg_color = Color(0.07, 0.18, 0.26, 0.9)
		sb.set_corner_radius_all(7)
		sb.border_blend = true
		sb.border_width_top = 1 if not down else 4
		sb.border_width_bottom = 5 if not down else 1
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_color = Color(0.3, 0.7, 0.9, 0.75) if not down else Color(0.5, 1.0, 1.0, 0.9)
		sb.shadow_size = 3
		sb.set_content_margin_all(5)
		b.add_theme_stylebox_override(s, sb)
	b.add_theme_color_override("font_color", Color(0.86, 0.97, 1.0))


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_4X if not GraphicsQuality.is_compat() else Viewport.MSAA_2X
	_vp.positional_shadow_atlas_size = 0
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tex.texture = _vp.get_texture()
	add_child(_tex)
	var cam := Camera3D.new()
	cam.fov = 24.0
	cam.position = Vector3(0, 0.0, HIGH * 0.5 / tan(deg_to_rad(12.0)))
	cam.near = 1.0
	cam.far = 12.0
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.75, 0.95)
	env.ambient_light_energy = 0.55
	cam.environment = env
	_vp.add_child(cam)
	for q in [[Vector3(-0.9, -0.8, -0.35), Color(1, 1, 1), 1.5], [Vector3(0.5, 0.9, -0.7), Color(0.3, 0.75, 1.0), 0.6]]:
		var l := DirectionalLight3D.new()
		l.basis = Basis.looking_at(q[0])
		l.light_color = q[1]
		l.light_energy = q[2]
		_vp.add_child(l)
	_build()


func _part(m: Mesh, mat: Material, to: Node3D = null, at := Vector3.ZERO) -> MeshInstance3D:
	var i := MeshInstance3D.new()
	i.mesh = m
	i.material_override = mat
	i.position = at
	i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(to if to else _vp).add_child(i)
	return i


static func _metal(c: Color, rough := 0.38) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = 0.35
	m.roughness = rough
	m.rim_enabled = true
	m.rim = 0.4
	return m


static func _lamp(c: Color, on_top := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if c.a < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED
	m.no_depth_test = on_top
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _torus(inner: float, outer: float, seg := 64) -> TorusMesh:
	var t := TorusMesh.new()
	t.inner_radius = inner
	t.outer_radius = outer
	t.rings = seg
	t.ring_segments = 12
	return t


## 角を切った板 (w × h)。d: 厚み。前の面が z = 0
static func _plate(w: float, h: float, cut: float, d: float) -> ArrayMesh:
	var x := w * 0.5
	var y := h * 0.5
	var p := [Vector2(-x + cut, y), Vector2(x - cut, y), Vector2(x, y - cut), Vector2(x, -y + cut), Vector2(x - cut, -y), Vector2(-x + cut, -y), Vector2(-x, -y + cut), Vector2(-x, y - cut)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	for i in range(1, 7):
		for k in [0, i, i + 1]:
			st.add_vertex(Vector3(p[k].x, p[k].y, 0.0))
	if d > 0.0:
		for i in 8:
			var a: Vector2 = p[i]
			var b: Vector2 = p[(i + 1) % 8]
			var q := [Vector3(a.x, a.y, 0), Vector3(a.x * 1.03, a.y * 1.03, -d), Vector3(b.x * 1.03, b.y * 1.03, -d), Vector3(b.x, b.y, 0)]
			for k in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(q[k])
	st.generate_normals()
	return st.commit()


## 表示板: 金属の枠、光る縁、暗いガラス
func _screen(at: Vector3, turn: Vector3, w: float, h: float) -> Node3D:
	var n := Node3D.new()
	n.position = at
	n.rotation = turn
	_vp.add_child(n)
	_part(_plate(w, h, 0.1, 0.12), _metal(Color(0.2, 0.26, 0.32)), n)
	_part(_plate(w - 0.045, h - 0.045, 0.088, 0.0), _lamp(Color(0.25, 0.75, 0.95)), n, Vector3(0, 0, 0.004))
	_part(_plate(w - 0.07, h - 0.07, 0.08, 0.0), _lamp(Color(0.012, 0.04, 0.066)), n, Vector3(0, 0, 0.008))
	# ガラスに映る、斜めの光
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x := w * 0.5 - 0.05
	var y := h * 0.5 - 0.05
	for v in [Vector2(-x + 0.1, y), Vector2(x * 0.1, y), Vector2(-x, -y * 0.2), Vector2(-x + 0.1, y), Vector2(-x, -y * 0.2), Vector2(-x, y - 0.1)]:
		st.add_vertex(Vector3(v.x, v.y, 0.012))
	_part(st.commit(), _lamp(Color(0.5, 0.85, 1.0, 0.045)), n)
	return n


## 板の上の文字。at: 左下、w: 入る幅、h: 字の高さ
func _label(name_: String, to: Node3D, at: Vector2, w: float, h: float, c: Color, mid := false) -> void:
	var l := Label3D.new()
	l.font_size = 48
	l.outline_size = 0
	l.pixel_size = h / 48.0
	l.shaded = false
	l.double_sided = false
	l.modulate = c
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if mid else HORIZONTAL_ALIGNMENT_LEFT
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.position = Vector3(at.x, at.y + h * 0.5, 0.02)
	l.render_priority = 4
	to.add_child(l)
	_texts[name_] = [l, w, h]


func _build() -> void:
	# ---- 真ん中の球 ----
	_ball.shader = preload("res://sim/space/console_ball.gdshader")
	var s := SphereMesh.new()
	s.radius = R
	s.height = R * 2.0
	s.radial_segments = 48
	s.rings = 24
	_part(s, _ball, null, BALL)
	var turn := Basis(Vector3.RIGHT, PI * 0.5)
	for q in [[R + 0.035, R + 0.13, Color(0.24, 0.3, 0.36), -0.12], [R + 0.215, R + 0.25, Color(0.45, 0.55, 0.64), -0.14]]:
		var t := _part(_torus(q[0], q[1]), _metal(q[2], 0.3), null, BALL + Vector3(0, 0, q[3]))
		t.basis = turn
	var gauge := QuadMesh.new()
	gauge.size = Vector2.ONE * (R + 0.215) * 2.0
	_ring.shader = preload("res://sim/space/console_ring.gdshader")
	_part(gauge, _ring, null, BALL + Vector3(0, 0, 0.0))
	var back := CylinderMesh.new()
	back.top_radius = R + 0.23
	back.bottom_radius = R + 0.23
	back.height = 0.02
	_part(back, _lamp(Color(0.012, 0.035, 0.055)), null, BALL + Vector3(0, 0, -0.2)).basis = turn
	# いつも水平な輪 (球を囲んで傾く) と、機体の傾きの三角
	_level = Node3D.new()
	_level.position = BALL
	_vp.add_child(_level)
	_part(_torus(R + 0.018, R + 0.034), _lamp(Color(0.75, 0.95, 1.0)), _level)
	_roll = Node3D.new()
	_roll.position = BALL + Vector3(0, 0, 0.06)
	_vp.add_child(_roll)
	var tri := PrismMesh.new()
	tri.size = Vector3(0.11, 0.1, 0.05)
	_part(tri, _metal(Color(1.0, 0.8, 0.35)), _roll, Vector3(0, R + 0.085, 0))
	# 機首の印 (球の手前に固定)
	var amber := _metal(Color(1.0, 0.72, 0.2), 0.3)
	amber.emission_enabled = true
	amber.emission = Color(0.8, 0.5, 0.1)
	for x: float in [-1.0, 1.0]:
		var bar := BoxMesh.new()
		bar.size = Vector3(0.19, 0.024, 0.024)
		_part(bar, amber, null, BALL + Vector3(x * 0.2, 0, R + 0.05))
		var tip := BoxMesh.new()
		tip.size = Vector3(0.024, 0.065, 0.024)
		_part(tip, amber, null, BALL + Vector3(x * 0.105, -0.022, R + 0.05))
	var dot := SphereMesh.new()
	dot.radius = 0.02
	dot.height = 0.04
	_part(dot, amber, null, BALL + Vector3(0, 0, R + 0.05))
	# 進む向き (緑の輪)・その逆 (橙の×)・行き先 (桃色の菱形)・目標 (赤い輪)
	_marks.fore = _pin(Color(0.35, 1.0, 0.5), true)
	_marks.aft = _pin(Color(1.0, 0.6, 0.3), false)
	_marks.goal = _pin(Color(1.0, 0.5, 1.0), false, true)
	_marks.foe = _pin(Color(1.0, 0.35, 0.3), true)
	for q in [["北", 0, 0], ["東", 90, 0], ["南", 180, 0], ["西", 270, 0], ["30", 0, 30], ["60", 0, 60], ["−30", 0, -30], ["−60", 0, -60], ["30", 180, 30], ["60", 180, 60], ["−30", 180, -30], ["−60", 180, -60]]:
		var l := Label3D.new()
		l.text = q[0]
		l.font_size = 40
		l.pixel_size = 0.0026
		l.outline_size = 8
		l.outline_modulate = Color(0, 0.03, 0.06, 0.8)
		l.modulate = Color(0.85, 0.97, 1.0)
		_vp.add_child(l)
		_nums.append([l, Vector3(0, 0, -1).rotated(Vector3.RIGHT, deg_to_rad(q[2])).rotated(Vector3.UP, -deg_to_rad(q[1]))])
	# ---- 左右の板 ----
	var a := _screen(Vector3(-1.37, 0.17, 0.0), Vector3(0, TURN, 0), 1.16, 1.62)
	var b := _screen(Vector3(1.37, 0.17, 0.0), Vector3(0, -TURN, 0), 1.16, 1.62)
	for q in [["l", a], ["r", b]]:
		var y := [0.58, 0.32, 0.12, -0.12, -0.38, -0.62]
		_label(q[0] + "0h", q[1], Vector2(-0.49, y[0]), 0.98, 0.115, DIM)
		_label(q[0] + "0", q[1], Vector2(-0.49, y[1]), 0.98, 0.225, Color(0.9, 1.0, 1.0))
		_label(q[0] + "1h", q[1], Vector2(-0.49, y[2]), 0.98, 0.115, DIM)
		_label(q[0] + "1", q[1], Vector2(-0.49, y[3]), 0.98, 0.185, Color(0.9, 1.0, 1.0))
		_label(q[0] + "2", q[1], Vector2(-0.49, y[4]), 0.98, 0.125, Color(0.9, 1.0, 1.0))
		_label(q[0] + "3", q[1], Vector2(-0.49, y[5]), 0.98, 0.125, Color(0.9, 1.0, 1.0))
		var rule := QuadMesh.new()
		rule.size = Vector2(0.98, 0.008)
		_part(rule, _lamp(Color(0.2, 0.55, 0.7)), q[1], Vector3(0, -0.2, 0.014))
	# ---- 手前の板 (段・燃料) ----
	var c := _screen(Vector3(0, -0.845, 0.25), Vector3(-0.35, 0, 0), 1.5, 0.27)
	_label("b", c, Vector2(0, -0.0625), 1.34, 0.125, Color(0.9, 1.0, 1.0), true)


func _pin(c: Color, ring: bool, diamond := false) -> Node3D:
	var n := Node3D.new()
	_vp.add_child(n)
	var m := _lamp(c)
	if ring:
		_part(_torus(0.052, 0.074, 24), m, n).basis = Basis(Vector3.RIGHT, PI * 0.5)
		var d := SphereMesh.new()
		d.radius = 0.016
		d.height = 0.032
		_part(d, m, n)
	else:
		for k: float in [-1.0, 1.0]:
			var b := BoxMesh.new()
			b.size = Vector3(0.14, 0.024, 0.02) if not diamond else Vector3(0.09, 0.09, 0.02)
			_part(b, m, n).rotation.z = k * PI * 0.25
			if diamond:
				break
	n.visible = false
	return n


# ---------------------------------------------------------------- 入れる値

func set_text(k: String, t: String, c := Color.TRANSPARENT) -> void:
	var q: Array = _texts[k]
	var l: Label3D = q[0]
	if c.a > 0.0 and l.modulate != c:
		l.modulate = c
	if l.text == t:
		return
	l.text = t
	Glyphs.can_show(t)
	var w := get_theme_default_font().get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, l.font_size).x
	l.pixel_size = minf(q[2] / 48.0, q[1] / maxf(w, 1.0))


## 球の上の場所 (真ん中が機首)。d: 機体から見た向き
static func spot(d: Vector3) -> Vector3:
	return Vector3(d.x, d.y, -d.z)


## bi: 世界 → 機体の向き。dirs: 印の向き {fore, aft, goal, foe} (世界の座標。ZERO なら出さない)
func aim(bi: Basis, dirs: Dictionary, power: float, fuel: float, fuel_col: Color, deep: float) -> void:
	var b := bi.inverse()
	_ball.set_shader_parameter("look", Basis(b.x, b.y, -b.z))
	_ball.set_shader_parameter("dim", deep)
	_ring.set_shader_parameter("power", power)
	_ring.set_shader_parameter("fuel", fuel)
	_ring.set_shader_parameter("fuel_col", fuel_col)
	var up := spot(bi * Vector3.UP).normalized()
	var x := up.cross(Vector3(0, 0, 1))
	x = x.normalized() if x.length() > 0.001 else Vector3.RIGHT
	_level.basis = Basis(x, up, x.cross(up))
	if Vector2(up.x, up.y).length() > 0.02:
		_roll.rotation.z = -atan2(up.x, up.y)
	for k: String in _marks:
		var d: Vector3 = dirs.get(k, Vector3.ZERO)
		var n: Node3D = _marks[k]
		n.visible = d.length_squared() > 1.0e-6
		if n.visible:
			var p := spot(bi * d.normalized())
			n.visible = p.z > -0.15
			n.position = BALL + p * (R + 0.02)
			n.basis = Basis.looking_at(-p, Vector3.UP if absf(p.y) < 0.95 else Vector3.RIGHT)
	for q in _nums:
		var p := spot(bi * (q[1] as Vector3))
		var l: Label3D = q[0]
		l.visible = p.z > 0.3
		if l.visible:
			l.position = BALL + p * (R + 0.012)
			l.basis = Basis.looking_at(-p, Vector3.UP if absf(p.y) < 0.95 else Vector3.RIGHT)


## 今の値で描き直す
func redraw() -> void:
	var k := get_window().get_final_transform().get_scale().x
	var s := Vector2i(size * k)
	if s.x < 8 or s.y < 8:
		return
	if _vp.size != s:
		_vp.size = s
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
