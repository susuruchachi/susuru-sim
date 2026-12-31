class_name SolarView
extends Node3D
## 宇宙から見える太陽・惑星・衛星・小惑星。全部、本当の位置・大きさ・向きで描く。
## - 遠い天体は光の点か円盤 (body_disc.gdshader)。遠い順に描いて、手前の天体が隠す
## - いちばん大きく見える固い天体は、近づくと地面の網 (BodyTerrain) に替わる
## - 大気・ガスの惑星の雲・太陽の中・岩の中は、カメラを囲む箱 (body_air.gdshader)
## - 日差しは、太陽からの距離・ほかの天体の影・大気で変わる

const FIRST := -98               # いちばん遠い天体の描く順番 (星は -100)

var sky: SkyTime
var globe: Globe
var terrain := BodyTerrain.new()
## 天体の名前を画面に出すか
var names := false
var target := ""                 # 行き先に選んだ天体
var iss: Iss
var _discs := {}                 # 番号 → [MeshInstance3D, ShaderMaterial, 写真を読んだか]
var _rings := {}
var _air: MeshInstance3D
var _am := ShaderMaterial.new()
var _jobs := BgJobs.new()
var _quad := QuadMesh.new()
var _marks: Marks
var _time := 0.0
var _last := PackedFloat64Array()    # 前のコマのカメラの位置 (天体と回る座標)
var _last_b: Solar.Body
var _drift := PackedFloat64Array([0, 0, 0])
var _flash := 0.0
var _flash_t := 2.0
var _flash_dir := Vector3.DOWN
var _expo := 1.0
var list: Array = []                 # 今のコマの天体 [Body, 世界の向き, 距離, 半径の画素数]
var clear := 1.0                     # 星と遠くの天体が見える割合 (雲や昼の空の中では 0)
var where := {}                      # いる所のようす (HUD 用。Solar.inside と同じ)


func _ready() -> void:
	_quad.size = Vector2(2, 2)
	add_child(_jobs)
	add_child(terrain)
	terrain.name = "BodyTerrain"
	_air = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(2, 2, 2)
	_air.mesh = box
	_am.shader = preload("res://sim/space/body_air.gdshader")
	_am.render_priority = -4
	_am.set_shader_parameter("noise", BodyTerrain.grain())
	_am.set_shader_parameter("steps", 9 if GraphicsQuality.is_compat() else 18)
	_air.material_override = _am
	_fix(_air)
	add_child(_air)
	var c := CanvasLayer.new()
	c.layer = 0
	add_child(c)
	_marks = Marks.new()
	_marks.view = self
	c.add_child(_marks)
	off()


func _fix(i: MeshInstance3D) -> void:
	i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	i.custom_aabb = AABB(Vector3.ONE * -1.0e6, Vector3.ONE * 2.0e6)
	i.visible = false


## 宇宙にいないとき
func off() -> void:
	visible = false
	_marks.visible = false
	list.clear()
	where = {}
	terrain.show_body(null)
	_last_b = null
	if globe:
		globe.mat.render_priority = -100
		globe.far_off = false
	if sky:
		sky.sky_material.set_shader_parameter("discs", false)
		sky.night_view.planets_on = true
		sky.leave_deep()


# ---------------------------------------------------------------- 天体ごとの材料

func _disc(b: Solar.Body) -> Array:
	if _discs.has(b.id):
		return _discs[b.id]
	var i := MeshInstance3D.new()
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/space/body_disc.gdshader")
	i.mesh = _quad
	i.material_override = m
	_fix(i)
	add_child(i)
	m.set_shader_parameter("kind", b.kind if not Solar.CLOUDS.has(b.id) else 1)
	m.set_shader_parameter("squash", 1.0 / (1.0 - b.flat))
	m.set_shader_parameter("tint", _tint(b))
	m.set_shader_parameter("flatten", 0.75 if b.solid() and b.air.is_empty() else 0.0)
	m.set_shader_parameter("grain", BodyTerrain.grain())
	if not b.air.is_empty():
		m.set_shader_parameter("air_col", _v(b.air.col))
		m.set_shader_parameter("haze_col", _v(b.air.haze))
		m.set_shader_parameter("air_h", b.air.H * (1.6 if b.kind == Solar.Kind.GAS else 1.0) / b.r)
		m.set_shader_parameter("air_tau", b.air.tau)
	if b.id == "saturn":
		m.set_shader_parameter("ring_map", load("res://assets/solar/saturn_ring.png"))
		m.set_shader_parameter("ring_r", Vector2(74500.0, 140220.0) * 1000.0 / b.r)
	_discs[b.id] = [i, m, false]
	return _discs[b.id]


## 遠くから見た地球: 昼の写真に雲を重ねる
static func _blue() -> Image:
	var day: Image = (load("res://assets/space/earth_day.jpg") as Texture2D).get_image()
	var cl: Image = (load("res://assets/space/earth_clouds.jpg") as Texture2D).get_image()
	for im: Image in [day, cl]:
		if im.is_compressed():
			im.decompress()
		im.clear_mipmaps()
		im.resize(1024, 512, Image.INTERPOLATE_BILINEAR)
	day.convert(Image.FORMAT_RGB8)
	for y in 512:
		for x in 1024:
			var c := day.get_pixel(x, y)
			c = Color(c.r * 0.72, c.g * 0.72, c.b * 0.7) if c.b < c.r * 1.15 else Color(c.r * 0.4, c.g * 0.42, c.b * 0.5)
			day.set_pixel(x, y, c.lerp(Color(0.93, 0.94, 0.95), clampf(cl.get_pixel(x, y).r * 1.15 - 0.08, 0.0, 0.95)))
	return day


## 雲に覆われた天体 (金星・タイタン) の、外から見た模様。人の目には、ほとんどむらのない淡い色
static func _veil(b: Solar.Body) -> Image:
	var n := FastNoiseLite.new()
	n.frequency = 0.8
	n.fractal_octaves = 5
	n.seed = hash(b.id)
	var im := Image.create(512, 256, false, Image.FORMAT_RGB8)
	var c: Color = Solar.CLOUDS[b.id][2]
	var k := 0.055 if b.id == "venus" else 0.02
	for y in 256:
		var la := (0.5 - (y + 0.5) / 256.0) * PI
		for x in 512:
			var lo := TAU * x / 512.0 + absf(la) * 1.3      # 赤道が先へ進む、横倒しの V の字の流れ
			var p := Vector3(cos(la) * cos(lo), cos(la) * sin(lo), sin(la) * 3.2) * 1.6
			var v := 1.0 + n.get_noise_3dv(p) * k * 2.4 - 0.10 * pow(absf(sin(la)), 6.0)
			im.set_pixel(x, y, Color(c.r * v, c.g * v * (1.0 + (v - 1.0) * 0.4), c.b * v * v).linear_to_srgb())
	return im


static func _tint(b: Solar.Body) -> Vector3:
	return Vector3(b.tint.r, b.tint.g, b.tint.b) * b.gain


static func _v(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


## 円盤に見える大きさになったら写真を読む
func _load(b: Solar.Body, d: Array) -> void:
	if d[2]:
		return
	d[2] = true
	var m: ShaderMaterial = d[1]
	_jobs.run(func() -> Image:
		var im := _blue() if b.id == "earth" else BodyShape.read_map(b.map) if not Solar.CLOUDS.has(b.id) else _veil(b)
		if im:
			im.generate_mipmaps()
		return im, func(im: Image):
		if im:
			m.set_shader_parameter("map", ImageTexture.create_from_image(im)))


func _ring(b: Solar.Body) -> Array:
	if _rings.has(b.id):
		return _rings[b.id]
	var i := MeshInstance3D.new()
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/space/ring.gdshader")
	var rr := Vector2(74500.0, 140220.0) * 1000.0 / b.r if b.id == "saturn" else Vector2(1.95, 2.02)
	var col := Vector4.ONE
	if b.id == "saturn":
		m.set_shader_parameter("ring_map", load("res://assets/solar/saturn_ring.png"))
	else:
		# 天王星の環は細くて暗い (いちばん外の ε 環だけ)
		var im := Image.create(8, 1, false, Image.FORMAT_RGBA8)
		im.fill(Color(0.35, 0.35, 0.36, 0.0))
		im.fill_rect(Rect2i(3, 0, 2, 1), Color(0.35, 0.35, 0.36, 0.35))
		m.set_shader_parameter("ring_map", ImageTexture.create_from_image(im))
	m.set_shader_parameter("ring_r", rr)
	m.set_shader_parameter("col", col)
	m.set_shader_parameter("squash", 1.0 / (1.0 - b.flat))
	m.set_shader_parameter("grain", BodyTerrain.grain())
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	const SEG := 256
	const CUT := 6
	for s in SEG + 1:
		var a := TAU * s / SEG
		for j in CUT + 1:
			var r := lerpf(rr.x * 0.998, rr.y * 1.001, float(j) / CUT)
			v.append(Vector3(cos(a) * r, sin(a) * r, 0.0))
			if s < SEG and j < CUT:
				var n := s * (CUT + 1) + j
				idx.append_array(PackedInt32Array([n, n + 1, n + CUT + 1, n + 1, n + CUT + 2, n + CUT + 1]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	i.mesh = mesh
	i.material_override = m
	_fix(i)
	add_child(i)
	_rings[b.id] = [i, m]
	return _rings[b.id]


# ---------------------------------------------------------------- 毎コマ

## o: 宇宙船の軌道 (宇宙船は世界の原点)、ghost: 地面をすり抜ける
func update(dt: float, cam: Camera3D, o: Orbit, ghost: bool) -> void:
	visible = true
	_time = fmod(_time + dt, 3600.0)
	var b := Solar.main
	Solar.refresh(b)
	var w := Solar.world_from_j2000(o)
	var back := w.transposed()
	var off := cam.global_position
	var p := Solar.ship(o)
	var e := back * off
	for i in 3:
		p[i] += float(e[i])
	var px := deg_to_rad(cam.fov) / maxf(cam.get_viewport().get_visible_rect().size.y, 200.0)
	# カメラの位置 (今の天体と回る座標)
	var f := o.frame() * off
	var ca := cos(o.ang)
	var sa := sin(o.ang)
	var ix := o.x + float(f.x)
	var iy := o.y + float(f.y)
	var cz := o.z + float(f.z)
	var cx := ix * ca + iy * sa
	var cy := -ix * sa + iy * ca
	var turn := (o.frame().transposed() * Basis(Vector3(ca, sa, 0), Vector3(-sa, ca, 0), Vector3(0, 0, 1))).orthonormalized()
	var h := sqrt(cx * cx + cy * cy + cz * cz) - b.r
	if b.flat > 0.0:
		h = Orbit.height_at(ix, iy, cz)
	list.clear()
	for q in Solar.bodies:
		Solar.refresh(q)
		var x := q.x - p[0]
		var y := q.y - p[1]
		var z := q.z - p[2]
		var d := maxf(sqrt(x * x + y * y + z * z), 0.001)
		list.append([q, w * Vector3(x / d, y / d, z / d), d, q.r / d / px])
	list.sort_custom(func(m, n): return m[2] > n[2])
	var sun: Array = list.filter(func(q): return q[0].id == "sun")[0]
	var far_earth := b.id != "earth" or h > 4.0e7
	var deep := b.id != "earth" or h > (1.8e6 if sky.deep else 2.0e6)
	globe.far_off = far_earth
	sky.sky_material.set_shader_parameter("discs", true)
	sky.night_view.planets_on = false
	# 地面を描く天体
	var focus: Solar.Body = null
	var big := 0.0
	for q in list:
		var c: Solar.Body = q[0]
		var near: bool = q[3] > 3.0 if c.irregular() else q[2] < c.r * (2.6 if c == terrain.body else 2.4)
		if Solar.CLOUDS.has(c.id) and (c != b or h > Solar.CLOUDS[c.id][0] - 3000.0):
			near = false                # 雲に覆われて、外からは地面が見えない
		if c.solid() and c.id != "earth" and near and q[3] > big:
			big = q[3]
			focus = c
	var under := b.solid() and b == focus and terrain.shape and terrain.shape.ready and ghost \
		and h < b.r * 0.02 and off.y < terrain.under(o, off) - 3.0
	terrain.show_body(focus)
	var hollow := focus != null and terrain.visible
	_bodies(o, w, back, px, sun, far_earth, hollow, focus, b, h, under)
	var occ := _shade(sun, b)
	_ground(dt, cam, focus, w, back, p, turn, cx, cy, cz, b, h, under)
	var a := _fill(dt, b, h, cx, cy, cz, turn, sun, under)
	if deep:
		_light(b, h, w, sun, occ, a, under)
	else:
		clear = 1.0
		sky.leave_deep()
	_marks.visible = names and clear > 0.25
	if names:
		_marks.queue_redraw()


func _bodies(o: Orbit, w: Basis, back: Basis, px: float, sun: Array, far_earth: bool, hollow: bool, focus: Solar.Body, b: Solar.Body, h: float, under: bool) -> void:
	var pr := FIRST
	for q in list:
		var c: Solar.Body = q[0]
		var d: Array = _disc(c)
		var node: MeshInstance3D = d[0]
		var m: ShaderMaterial = d[1]
		var ring: Array = _ring(c) if c.id == "saturn" or c.id == "uranus" else []
		pr += 1
		if c.id == "earth" and not far_earth:
			node.visible = false
			globe.mat.render_priority = pr
			continue
		var inside := c == b and (h < 0.0 or under)
		var skip := under or inside
		# 地面の網に替わった天体。大気の光の輪だけは、大気の外にいる間は残す
		if hollow and c == focus:
			skip = skip or c.air.is_empty() or c.irregular() or c == b and h < c.air.top * 0.6
		elif c.irregular() and c == focus:
			skip = true
		if c != b and b.kind != Solar.Kind.ROCK and h < -200000.0 or c != b and under:
			skip = true
		m.render_priority = pr
		var nx: float = c.x - sun[0].x
		var ds := maxf(sqrt(nx * nx + c.y * c.y + c.z * c.z), 1.0)
		var body_px: float = q[3]
		var show := not skip
		if show and body_px < 1.2 and c.id != "sun":
			# 光の点
			var s := back * -(q[1] as Vector3)
			var cosp := (s.x * -c.x + s.y * -c.y + s.z * -c.z) / ds
			var ph := acos(clampf(cosp, -1.0, 1.0))
			var f := (sin(ph) + (PI - ph) * cos(ph)) / PI * 0.667 * c.albedo * pow(c.r / q[2], 2.0) * pow(Solar.AU / ds, 2.0)
			var mag := -26.74 - 2.5 * log(maxf(f, 1.0e-30)) / log(10.0)
			show = mag < 6.8
			if show:
				var light := minf(0.75 * pow(10.0, -0.17 * (mag - 3.5)), 3.0) * clampf((7.0 - mag) / 1.5, 0.0, 1.0)
				m.set_shader_parameter("point", maxf(2.0 + 0.75 * maxf(2.5 - mag, 0.0), 2.0))
				m.set_shader_parameter("point_e", light * 3.0 / maxf(sky.exposure, 0.05))
				m.set_shader_parameter("point_col", _v(c.air.col.lerp(Color.WHITE, 0.6) if not c.air.is_empty() else c.tint))
				m.set_shader_parameter("to_body", q[1])
		elif show:
			_load(c, d)
			m.set_shader_parameter("point", 0.0)
			_face(m, c, q, ds, w, px)
		node.visible = show
		if ring.is_empty():
			continue
		var rn: MeshInstance3D = ring[0]
		rn.visible = body_px > 1.0 and not inside
		if rn.visible:
			var rm: ShaderMaterial = ring[1]
			pr += 1
			rm.render_priority = pr
			var t := _axes(c, w)
			rm.set_shader_parameter("turn", t)
			rm.set_shader_parameter("cam", t.transposed() * (-(q[1] as Vector3)) * (q[2] / c.r))
			rm.set_shader_parameter("sun", _sunward(c, ds))
			rm.set_shader_parameter("sun_e", _sun_e(ds))


## 天体と回る座標 → 世界
func _axes(c: Solar.Body, w: Basis) -> Basis:
	return (w * Solar.pole_basis(c) * Basis(Vector3(0, 0, 1), Solar.spin_angle(c))).orthonormalized()


## 天体から見た太陽の向き (天体と回る座標)
func _sunward(c: Solar.Body, ds: float) -> Vector3:
	var s := Solar.from_j2000(c, -c.x / ds, -c.y / ds, -c.z / ds)
	return Basis(Vector3(0, 0, 1), -Solar.spin_angle(c)) * Vector3(s[0], s[1], s[2])


## 目が慣れるぶん、距離の 2 乗では暗くしない
static func _sun_e(ds: float) -> float:
	return minf(3.2 * pow(ds / Solar.AU, -0.25), 6.0)


func _face(m: ShaderMaterial, c: Solar.Body, q: Array, ds: float, w: Basis, px: float) -> void:
	var dist: float = maxf(q[2] / c.r, 1.0 + 1.0e-6)
	var lim := 1.0 / sqrt(maxf(1.0 - 1.0 / (dist * dist), 1.0e-5))      # 縁までの、中心を通る面での半径
	var ext := lim * 1.03
	if not c.air.is_empty():
		ext = lim * (1.02 + c.air.H * 14.0 / c.r)
	if c.kind == Solar.Kind.STAR:
		var small := clampf(30.0 / maxf(q[3], 0.5) - 0.1, 0.0, 1.0)
		ext = lim * lerpf(5.0, 26.0, small)
		m.set_shader_parameter("tint", Vector3(1.0, lerpf(1.0, 1.1, small), lerpf(1.0, 1.35, small)) * lerpf(0.75, 12.0, small))
		m.set_shader_parameter("sun_e", lerpf(1.0, 14.0, small * small))
	else:
		m.set_shader_parameter("sun_e", _sun_e(ds))
		m.set_shader_parameter("sun", _sunward(c, ds))
	m.set_shader_parameter("ext", minf(ext, 400.0))
	m.set_shader_parameter("dist", dist)
	m.set_shader_parameter("to_body", q[1])
	m.set_shader_parameter("turn", _axes(c, w).transposed())
	m.set_shader_parameter("px", px)
	m.set_shader_parameter("time_s", _time)
	if c.kind == Solar.Kind.GAS:
		m.set_shader_parameter("fine", clampf(2.2 - dist * 0.35, 0.0, 1.0))
	if c.id == "saturn":
		m.set_shader_parameter("ring", 1.0)


## 太陽が隠れていない割合
func _shade(sun: Array, _b: Solar.Body) -> float:
	var v := 1.0
	var rs := asin(clampf(sun[0].r / sun[2], 0.0, 1.0))
	for q in list:
		if q[0] == sun[0] or q[2] > sun[2]:
			continue
		var rb := asin(clampf(q[0].r / q[2], 0.0, 1.0))
		if rb < rs * 0.05:
			continue
		var a := (q[1] as Vector3).angle_to(sun[1])
		var cut := clampf((rb + rs - a) / (2.0 * minf(rs, rb)), 0.0, 1.0)
		v = minf(v, 1.0 - cut * minf(1.0, pow(rb / rs, 2.0)))
	return v


func _ground(dt: float, cam: Camera3D, c: Solar.Body, w: Basis, back: Basis, p: PackedFloat64Array, turn: Basis, cx: float, cy: float, cz: float, b: Solar.Body, h: float, under: bool) -> void:
	if c == null:
		return
	if c == b:
		terrain.update(dt, cam, cx, cy, cz, turn, cam.far)
	else:
		var r := Solar.from_j2000(c, p[0] - c.x, p[1] - c.y, p[2] - c.z)
		var a := Solar.spin_angle(c)
		terrain.update(dt, cam, r[0] * cos(a) + r[1] * sin(a), -r[0] * sin(a) + r[1] * cos(a), r[2], _axes(c, w), cam.far)
	if under and h < -600.0:
		terrain.visible = false


## 大気と中身の箱。[空の濃さ, 天頂の色, 日差しの通る割合 (色), 中の明るさ, 見通しの悪さ] を返す
func _fill(dt: float, b: Solar.Body, h: float, cx: float, cy: float, cz: float, turn: Basis, sun: Array, under: bool) -> Array:
	var none := [0.0, Color.BLACK, Color.WHITE, Color.BLACK, 0.0]
	where = {}
	# 流れる雲の模様の位置: 天体に対して動いた分を足していく
	if b != _last_b:
		_last_b = b
		_last = PackedFloat64Array([cx, cy, cz, h])
	var mv := turn * Vector3(cx - _last[0], cy - _last[1], cz - _last[2])
	var dh := h - _last[3]
	_last = PackedFloat64Array([cx, cy, cz, h])
	_air.visible = false
	if b.id == "earth":
		return none
	var gas := not b.solid()
	var air := b.air
	var se := _sun_e(sun[2])
	var s: Vector3 = sun[1]
	var up := 0.0
	var row := {}
	var top := -1.0
	var bottom := -2.0
	var scale := 1000.0
	var fade := 1.0
	var cover := 0.0
	var out := none.duplicate()
	var space := 0.0
	# 1. 空
	if b.solid() and not air.is_empty() and not under and h < air.top:
		up = air.tau * exp(-maxf(h, 0.0) / air.H)
		space = 1.0 - exp(-up * 3.0)
	elif b.kind == Solar.Kind.GAS and h < air.top:
		up = air.tau * exp(-maxf(h, 0.0) / air.H)
		space = 1.0 - exp(-up * 1.5)
	var day := smoothstep(-0.12, 0.25, s.y)
	var low := smoothstep(0.35, -0.02, s.y)
	var zen := Color.BLACK
	if space > 0.0:
		var c := air.col as Color
		var hz := (air.haze as Color)
		zen = c * (se * 0.34 * day)
		if b.id == "mars":
			c = Color(0.80, 0.60, 0.42)
			zen = c * (se * 0.22 * day)
		var hor := c.lerp(hz, 0.25 + 0.4 * low) * (se * 0.42 * day)
		_am.set_shader_parameter("zenith", _v(zen))
		_am.set_shader_parameter("horizon", _v(hor))
		_am.set_shader_parameter("sunset", _v(hz) * se * 0.5 * smoothstep(-0.2, 0.05, s.y))
		_am.set_shader_parameter("sun_disk", exp(-up * 0.8) if b.solid() else 0.0)
		_am.set_shader_parameter("dip", sqrt(maxf(1.0 - pow(b.r / (b.r + maxf(h, 0.0)), 2.0), 0.0)))
		var path := up / maxf(s.y + 0.12, 0.1) * 0.35
		var k := 1.0 - exp(-path)
		out[2] = Color.WHITE.lerp(c.lerp(hz, 0.5), k) * exp(-path * (0.55 if b.id != "titan" and b.id != "venus" else 1.0)) * 1.0
		out[2].a = 1.0
	# 2. 雲と中身
	var lit := day
	if under or gas and h < _first(b) + 40.0 * _row_scale(b):
		row = Solar.inside(b, h)
		where = row
		scale = row.scale
		cover = row.cover
		var deck := _first(b) + scale * 0.5
		if under:
			deck = h + maxf(-h, 0.0) + 5.0
			top = clampf((terrain.under_h - h) / scale, 0.02, 8.0)
			bottom = -8.0
		elif h > deck:
			scale = _row_scale(b)
			deck = _first(b) + scale * 0.5
			top = (deck - h) / scale
			bottom = top - 4.0
			cover = 0.82
			row = Solar.inside(b, _first(b))
			fade = clampf(1.0 - (-top - 12.0) / 24.0, 0.0, 1.0)
		else:
			top = minf((deck - h) / scale, 8.0)
			bottom = -8.0
		if h < 0.0 and not under:
			lit = day * exp(h / (70000.0 if b.kind == Solar.Kind.GAS else 1.0e4))
			space *= clampf(1.0 + h / 30000.0, 0.0, 1.0)
	elif b.solid() and Solar.CLOUDS.has(b.id) and not under:
		var c: Array = Solar.CLOUDS[b.id]
		scale = c[4]
		var in_c := smoothstep(c[0] - 6000.0, c[0] + 2000.0, h)      # 下からは、一面のもやにしか見えない
		if in_c > 0.0 and h - c[1] < 30.0 * scale:
			cover = c[3] * in_c
			top = (c[1] - h) / scale
			bottom = (c[0] - h) / scale
			fade = clampf(1.0 - (-top - 12.0) / 16.0, 0.0, 1.0)
			row = {"col": c[2], "glow": 0.0, "vis": scale * 1.5, "name": "雲の中" if h > c[0] and h < c[1] else ""}
	if b.solid() and not air.is_empty() and not under and h < air.top:
		where = {"T": maxf(air.T - (h * 0.0077 if b.id == "venus" else h * 0.0008), 40.0), "p": air.p0 * exp(-h / air.H), "name": row.get("name", ""), "vis": 1.0e5}
	if space <= 0.0 and cover <= 0.0:
		return out
	for i in 3:
		_drift[i] = fposmod(_drift[i] + ([mv.x, dh, mv.z][i] + [6.0, 0.0, 0.0][i] * dt * scale / 26000.0) / scale, 1000.0)
	_air.visible = true
	_am.set_shader_parameter("space_h", space)
	_am.set_shader_parameter("fade", fade if space <= 0.0 or gas else 1.0)
	_am.set_shader_parameter("sun_dir", s)
	_am.set_shader_parameter("cover", cover * (fade if space > 0.0 and not gas else 1.0))
	_am.set_shader_parameter("fill", 1.4 if top < 0.0 else 0.6)
	_am.set_shader_parameter("top", top)
	_am.set_shader_parameter("bottom", bottom)
	_am.set_shader_parameter("at", Vector2(_drift[0], _drift[2]))
	_am.set_shader_parameter("at_y", _drift[1])
	_am.set_shader_parameter("stretch", 1.0)
	_am.set_shader_parameter("time_s", _time)
	if cover > 0.0:
		var col: Color = row.col
		if h > 0.0 and gas and b.kind == Solar.Kind.GAS:
			col = col.lerp(_map_color(b, cx, cy, cz), 0.45)
		var lamp := 0.10 if under else 0.012
		var sunc := Color(1.0, 0.96, 0.9).lerp(Color(1.0, 0.62, 0.36), low) * (se * lit * 0.72)
		if b.kind == Solar.Kind.STAR:
			sunc = Color.BLACK
		_am.set_shader_parameter("cloud", _v(col * sunc) + _v(col) * lamp)
		_am.set_shader_parameter("shade", (_v(col.darkened(0.25)) * (se * lit * 0.15)) + _v(col) * lamp * 0.4)
		_am.set_shader_parameter("hot", _v(col))
		var glow: float = row.glow * (0.95 if b.kind == Solar.Kind.STAR else 1.0)
		_am.set_shader_parameter("glow", glow)
		_am.set_shader_parameter("veins", 1.0 if under else 0.0)
		_am.set_shader_parameter("dense", 14.0 if under else 3.0)
		_am.set_shader_parameter("fog", scale / maxf(row.vis, 1.0) * (0.5 if h < 0.0 or b.solid() else 0.12))
		_am.set_shader_parameter("fog_col", _v(col) * (se * lit * 0.4 + glow * 0.7 + lamp * 0.3))
		_lightning(dt, b, h)
		var inner: Color = col * (se * lit * 0.35 + glow * 0.8 + lamp)
		if top > 0.0:
			out[3] = inner
			out[4] = clampf(top, 0.0, 1.0)
			out[2] = out[2] * exp(-maxf(top, 0.0) * 1.2) if b.kind != Solar.Kind.STAR else Color(0.02, 0.02, 0.02)
			out[2].a = 1.0
	else:
		_am.set_shader_parameter("fog", 0.0)
	out[0] = maxf(space, out[4])
	out[1] = zen
	return out


## いちばん上の厚い雲の高さ [m] と、その大きさ
static func _first(b: Solar.Body) -> float:
	for r in b.rows:
		if r[7] >= 0.6:
			return r[0] * 1000.0
	return 0.0


static func _row_scale(b: Solar.Body) -> float:
	for r in b.rows:
		if r[7] >= 0.6:
			return r[8] * 1000.0
	return 1000.0


var _pics := {}


## 真下の雲の色 (全体の写真から)
func _map_color(b: Solar.Body, x: float, y: float, z: float) -> Color:
	if not _pics.has(b.id):
		_pics[b.id] = null
		_jobs.run(func() -> Image:
			var im := BodyShape.read_map(b.map)
			if im:
				im.resize(256, 128, Image.INTERPOLATE_BILINEAR)
			return im, func(im: Image): _pics[b.id] = im)
	var im: Image = _pics[b.id]
	if im == null:
		return Color(0.8, 0.75, 0.68)
	var r := sqrt(x * x + y * y + z * z)
	var c := im.get_pixel(int(fposmod(atan2(y, x) / TAU + 0.5, 1.0) * 255.9), clampi(int((0.5 - asin(z / r) / PI) * 128.0), 0, 127)).srgb_to_linear()
	var t := _tint(b)
	return Color(minf(c.r * t.x * 1.25, 1.0), minf(c.g * t.y * 1.25, 1.0), minf(c.b * t.z * 1.25, 1.0))


func _lightning(dt: float, b: Solar.Body, h: float) -> void:
	_flash = maxf(_flash - dt * 5.0, 0.0)
	if (b.id == "jupiter" or b.id == "saturn") and h < 20000.0 and h > -400000.0:
		_flash_t -= dt
		if _flash_t <= 0.0:
			_flash_t = randf_range(0.08, 0.2) if randf() < 0.5 else randf_range(1.5, 7.0)
			_flash = randf_range(0.8, 2.6)
			_flash_dir = Vector3(randf_range(-1, 1), randf_range(-1.0, -0.1), randf_range(-1, 1)).normalized()
	_am.set_shader_parameter("flash", _flash)
	_am.set_shader_parameter("flash_dir", _flash_dir)


## 船と地面に当たる光、空の明るさ
func _light(b: Solar.Body, h: float, w: Basis, sun: Array, occ: float, a: Array, under: bool) -> void:
	var se := _sun_e(sun[2])
	var vis := maxf(occ, 0.012)
	var c: Color = Color(1.0, 0.97, 0.92) * (a[2] as Color) * (se * vis)
	if under:
		c = Color(0.004, 0.004, 0.004)
	# 近くの天体の照り返し
	var ang := asin(clampf(b.r / maxf(b.r + h, b.r), 0.0, 1.0))
	var mu := (sun[1] as Vector3).dot(Vector3.UP)
	var face := clampf(mu * 0.75 + 0.25, 0.0, 1.0)
	var tone := Color(0.7, 0.68, 0.64) if b.air.is_empty() else (b.air.col as Color).lerp(Color.WHITE, 0.4)
	var down := tone * (b.albedo * se * face * 0.9 * pow(sin(ang), 1.0))
	if b.kind == Solar.Kind.STAR:
		down = Color(1.0, 0.8, 0.5) * (1.6 * sin(ang))
	var up_c := Color(0.004, 0.0045, 0.006)
	var haze: float = a[0]
	if haze > 0.0:
		up_c = up_c.lerp((a[1] as Color).lerp(a[3], a[4]), haze)
		down = down.lerp((a[3] as Color) if a[4] > 0.0 else (a[1] as Color) * 0.5, a[4] if a[4] > 0.0 else haze * 0.3)
	# 暗い所では目が慣れる
	var lum := maxf(c.g * maxf(occ, 0.3), maxf(up_c.g, down.g) * 1.4)
	var want := clampf(1.05 / maxf(lum / 3.2, 0.04) * 0.9, 0.5, 2.6) if haze > 0.1 or b.kind == Solar.Kind.STAR else 0.95
	if where.get("glow", 0.0) > 0.0 and (b.kind != Solar.Kind.STAR or h < 0.0):
		want = clampf(1.6 / (1.0 + where.glow), 0.4, 1.6)
	elif b.kind == Solar.Kind.STAR:
		want = lerpf(0.45, 0.8, smoothstep(2.0e8, 5.0e9, h))
	_expo = lerpf(_expo, want, 0.04) if absf(_expo - want) > 0.004 else want
	clear = clampf(1.0 - haze * 1.3 * (smoothstep(-0.15, 0.0, mu) if a[4] <= 0.0 else 1.0), 0.0, 1.0)
	if under:
		clear = 0.0
	elif b.kind == Solar.Kind.STAR:
		clear *= smoothstep(0.0, 3.0e9, h)
	sky.set_deep(sun[1], c, w, up_c, down, Vector3.DOWN, cos(ang), _expo, clear)
	var t := terrain
	if t.body:
		var own := t.body == b
		var sm := Vector3.ONE / vis if a[4] <= 0.0 else Vector3.ONE
		t.param("sun_mul", sm)
		t.param("flatten", 0.75 if t.body.air.is_empty() else 0.15)
		var amb := Vector3.ONE * 0.006 * se
		if own and not t.body.air.is_empty():
			var s := smoothstep(-0.12, 0.25, mu)
			amb += _v(t.body.air.col) * (0.3 * se * s * (1.0 - exp(-float(t.body.air.tau) * 1.2)))
			var thin := exp(-maxf(h, 0.0) / float(t.body.air.H))
			var clear_m: float = {"mars": 60000.0, "venus": 9000.0, "titan": 12000.0}.get(t.body.id, 4.0e6)
			t.param("fog", lerpf(0.12, 1.0, thin) / clear_m if h < t.body.air.top else 0.0)
			t.param("fog_col", _v((t.body.air.col as Color).lerp(t.body.air.haze, 0.25)) * (se * 0.4 * s))
		else:
			t.param("fog", 0.0)
		if own and under:
			amb = Vector3.ONE * 0.12
		t.param("ambient", amb)


# ---------------------------------------------------------------- 名前

class Marks:
	extends Control
	## 天体の名前と距離

	var view: SolarView

	func _ready() -> void:
		set_anchors_preset(PRESET_FULL_RECT)
		mouse_filter = MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var cam := get_viewport().get_camera_3d()
		if cam == null:
			return
		var font := get_theme_default_font()
		var used: Array[Rect2] = []
		var rows := view.list.duplicate()
		var m := Solar.main
		# 大事なものから順に、重ならないように
		var rank := func(b: Solar.Body) -> float:
			return 0.0 if b.id == view.target else 1.0 if b == m or b.up == m or m.up and b.up == m.up and m.up.id != "sun" or b == m.up else 2.0 if not b.std.is_empty() or b.id == "sun" else 3.0 if b.up and b.up.id == "sun" else 4.0
		rows.sort_custom(func(a, b): return rank.call(a[0]) < rank.call(b[0]) or rank.call(a[0]) == rank.call(b[0]) and a[2] < b[2])
		var home: Variant = null
		for q in rows:
			if q[0] == m:
				home = q
		if view.iss and view.iss.visible and view.iss.rocket():
			_iss(cam, font, used)
		for q in rows:
			var b: Solar.Body = q[0]
			var r: float = rank.call(b)
			if r >= 4.0 or b == m and q[3] > 200.0 or r == 3.0 and q[2] > 3.0e10:
				continue
			# 今の天体の陰
			if b != m and home != null and q[2] > home[2] and (q[1] as Vector3).angle_to(home[1]) < asin(clampf(m.r / home[2], 0.0, 1.0)) + 0.01:
				continue
			var at := cam.global_position + (q[1] as Vector3) * 1000.0
			if cam.is_position_behind(at):
				continue
			var p := cam.unproject_position(at)
			if not get_viewport_rect().grow(-4.0).has_point(p):
				continue
			var rr := clampf(q[3], 5.0, 200.0) + 3.0
			var text := "%s  %s" % [b.name, SolarView.far_text(q[2] - b.r)]
			var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
			var box := Rect2(p + Vector2(rr + 4.0, -w.y * 0.5), w)
			if used.any(func(u: Rect2): return u.intersects(box)):
				continue
			used.append(box)
			var c := Color(1.0, 0.85, 0.35, 0.95) if r == 0.0 else Color(0.75, 0.88, 1.0, 0.75)
			draw_arc(p, rr, 0.0, TAU, 40, c * Color(1, 1, 1, 0.7), 1.0, true)
			draw_string_outline(font, Vector2(box.position.x, box.end.y - 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color(0, 0, 0, 0.6))
			draw_string(font, Vector2(box.position.x, box.end.y - 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, c)


	## ISS の名前と距離 (地球の陰のときは出さない)
	func _iss(cam: Camera3D, font: Font, used: Array[Rect2]) -> void:
		var i := view.iss
		var d := i.distance()
		var o := cam.global_position + i.pos.normalized() * 1000.0
		var h := Iss.RE + i.rocket().height_now
		var b := i.pos.y * h / d      # 地球の中心までの距離 h の、視線の向きの分
		if d < 300.0 or cam.is_position_behind(o) or b < 0.0 and d > -b and h * h - b * b < Iss.RE * Iss.RE:
			return
		var p := cam.unproject_position(o if d > 5000.0 else i.rocket().global_position + i.pos)
		var text := "ISS  %s" % SolarView.far_text(d)
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
		var side := cam.unproject_position(cam.global_position + i.pos.normalized() * 1000.0 + cam.global_basis.x * 60000.0 / d).distance_to(cam.unproject_position(cam.global_position + i.pos.normalized() * 1000.0))
		var box := Rect2(p + Vector2(12.0 + side, -w.y * 0.5), w)
		used.append(box)
		var c := Color(1.0, 0.95, 0.7, 0.9)
		if d > 1500.0:
			draw_arc(p, 8.0, 0.0, TAU, 24, c * Color(1, 1, 1, 0.7), 1.0, true)
		draw_string_outline(font, Vector2(box.position.x, box.end.y - 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color(0, 0, 0, 0.6))
		draw_string(font, Vector2(box.position.x, box.end.y - 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, c)


static func far_text(d: float) -> String:
	d = maxf(d, 0.0)
	if d < 10000.0:
		return "%d m" % roundi(d)
	if d < 1.0e8:
		return "%s km" % String.num(d / 1000.0, 0 if d > 1.0e6 else 1)
	if d < 1.0e11:
		return "%s万 km" % String.num(d / 1.0e7, 0 if d > 1.0e9 else 1)
	return "%.2f 億 km" % (d / 1.0e11)
