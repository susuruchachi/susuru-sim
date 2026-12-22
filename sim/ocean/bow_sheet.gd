class_name BowSheet
extends MeshInstance3D
## 船首が切り裂いた水の薄い膜。船首材の喫水線から上へ飛び出した水が、船体の面に沿って駆け上がり、
## フレア (上ほど外へ張り出した船首の面) に押されて外へ向きを変え、放物線を描いて落ちる。
##
## 海面のメッシュ (高さの場) は外へ張り出した形を作れないので、膜は別の小さなメッシュで表す。
## 船首材から初めの上向きの速さを変えた水の粒を何本か飛ばし、その道筋を面でつなぐ:
##   前後: 水はほぼ止まっているので、船から見ると船速で後ろへ流れる (速い船ほど高くではなく長く伸びる)
##   上下: 初めの速さ √(2 g h) と重力
##   左右: 船体の面より内側へは入れない。面に押された速さは、面を離れた後も残る
## 船体の座標で作り、船の子にする。

const GRAVITY := 9.81
const ROWS := 5
const STEPS := 12
const NZ := 20   ## 船体の形の表: 前後の区切り
const NY := 8    ## 高さの区切り

var rise := [0.0, 0.0]   ## 膜の上がる高さ [m] (左舷、右舷)
var _tab := PackedFloat32Array()   # 船体の半幅 (前後 × 高さ)
var _z0 := 0.0
var _dz := 1.0
var _y0 := 0.0
var _dy := 1.0
var _mesh := ArrayMesh.new()
var _mat := ShaderMaterial.new()
var _idx := PackedInt32Array()
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()   # 膜の点の速さ (船体の座標、水から見た速さ)
var _uv := PackedVector2Array()
var _uv2 := PackedVector2Array()
var _clock := 0.0
var _travel := 0.0


func _init() -> void:
	name = "BowSheet"
	mesh = _mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mat.shader = preload("res://sim/ocean/bow_sheet.gdshader")
	material_override = _mat
	var n := 2 * ROWS * STEPS
	_pos.resize(n)
	_vel.resize(n)
	_uv.resize(n)
	_uv2.resize(n)
	for side in 2:
		for j in ROWS - 1:
			for i in STEPS - 1:
				var a := (side * ROWS + j) * STEPS + i
				_idx.append_array([a, a + 1, a + STEPS, a + 1, a + STEPS + 1, a + STEPS])


## 船体の三角形から、船首側の半幅の表を作る。z_front = 船体の前の端、wl = 喫水線の高さ
func build(tris: PackedVector3Array, wl: float, length: float, foam: Texture2D) -> void:
	_mat.set_shader_parameter("foam_tex", foam)
	var z_front := 1.0e9
	var top := wl
	for p in tris:
		z_front = minf(z_front, p.z)
	for p in tris:
		if p.z < z_front + 0.4 * length:
			top = maxf(top, p.y)
	_z0 = z_front
	_dz = 0.4 * length / (NZ - 1)
	_y0 = wl - 0.15 * (top - wl)
	_dy = maxf(top - _y0, 0.1) / (NY - 1)
	_tab.resize(NZ * NY)
	_tab.fill(0.0)
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var lo := minf(a.z, minf(b.z, c.z))
		var hi := maxf(a.z, maxf(b.z, c.z))
		for iz in range(maxi(0, ceili((lo - _z0) / _dz)), mini(NZ - 1, floori((hi - _z0) / _dz)) + 1):
			# 断面 z = 一定 との交わりの線分
			var z := _z0 + iz * _dz
			var s := PackedVector3Array()
			for e: Array in [[a, b], [b, c], [c, a]]:
				var p: Vector3 = e[0]
				var q: Vector3 = e[1]
				if (p.z - z) * (q.z - z) <= 0.0 and absf(p.z - q.z) > 1.0e-6:
					s.append(p.lerp(q, (z - p.z) / (q.z - p.z)))
			if s.size() < 2:
				continue
			var p0 := s[0]
			var p1 := s[1]
			if s.size() > 2 and p0.distance_squared_to(s[2]) > p0.distance_squared_to(p1):
				p1 = s[2]
			var y_lo := minf(p0.y, p1.y)
			var y_hi := maxf(p0.y, p1.y)
			for iy in range(maxi(0, ceili((y_lo - _y0) / _dy)), mini(NY - 1, floori((y_hi - _y0) / _dy)) + 1):
				var y := _y0 + iy * _dy
				var t := (y - p0.y) / (p1.y - p0.y) if absf(p1.y - p0.y) > 1.0e-6 else 0.0
				var k := iz * NY + iy
				_tab[k] = maxf(_tab[k], absf(lerpf(p0.x, p1.x, t)))


## 船体の半幅 [m] (船首より前では 0)
func half_breadth(z: float, y: float) -> float:
	if _tab.is_empty():
		return 0.0
	var u := (z - _z0) / _dz
	if u <= 0.0:
		return 0.0
	u = minf(u, NZ - 1.001)
	var v := clampf((y - _y0) / _dy, 0.0, NY - 1.001)
	var i := int(u)
	var j := int(v)
	var k := i * NY + j
	return lerpf(lerpf(_tab[k], _tab[k + 1], v - j), lerpf(_tab[k + NY], _tab[k + NY + 1], v - j), u - i)


## 膜の形を作り直す。stem = 船首材の喫水線の点 (船体の座標)、speed = 船の前向きの速さ [m/s]、
## h = 左舷・右舷の膜の上がる高さ [m]
func update(stem: Vector3, speed: float, h_port: float, h_stbd: float, dt: float) -> void:
	rise[0] = h_port
	rise[1] = h_stbd
	_clock = fmod(_clock + dt, 1000.0)
	_travel = fmod(_travel + speed * dt, 4096.0)
	visible = speed > 1.0 and maxf(h_port, h_stbd) > 0.15 and not _tab.is_empty()
	if not visible:
		return
	for side in 2:
		var sx := -1.0 if side == 0 else 1.0
		var w0 := sqrt(2.0 * GRAVITY * maxf(rise[side], 0.01))
		var step := 2.3 * w0 / GRAVITY / (STEPS - 1)
		var drag := exp(-0.45 * step)
		for j in ROWS:
			var f := float(j) / (ROWS - 1)
			var x := 0.0
			var vx := 0.0
			var o := (side * ROWS + j) * STEPS
			for i in STEPS:
				var t := i * step
				# 飛び出した時刻ごとに強さが少し違う (むらは水と一緒に後ろへ流れる)
				var te := _clock - t
				var gust := 1.0 + 0.09 * sin(te * 3.1 + side * 2.0) + 0.07 * sin(te * 7.3 + side)
				var w := w0 * f * gust
				var y := stem.y + maxf(w * t - 0.5 * GRAVITY * t * t, -0.6 * rise[side] - 0.5)
				var z := stem.z + speed * t
				vx *= drag
				var nx := x + vx * step
				var hull := half_breadth(z, y) + 0.05
				if i == 0:
					nx = hull
				elif nx < hull:
					# 船体の面 (入射角 + フレア) に押し出される。面に当たった水は面の動く速さより速く
					# はじかれるので (止まった水が動く面で跳ね返ると 2 倍)、すぐに船体から離れて外へ開く
					vx = minf(1.7 * (hull - x) / step, 0.6 * speed)
					nx = hull
				x = nx
				_pos[o + i] = Vector3(sx * x, y, z)
				_vel[o + i] = Vector3(sx * vx, w - GRAVITY * t, 0.0)
				_uv[o + i] = Vector2(speed * t, f * rise[side])
				_uv2[o + i] = Vector2(float(i) / (STEPS - 1), f)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = _pos
	arr[Mesh.ARRAY_TEX_UV] = _uv
	arr[Mesh.ARRAY_TEX_UV2] = _uv2
	arr[Mesh.ARRAY_INDEX] = _idx
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_mat.set_shader_parameter("u_travel", _travel)
	_mat.set_shader_parameter("u_size", maxf(maxf(h_port, h_stbd), 0.5))


## 膜の上の縁の点 (飛沫を出す所)。side = 0 左舷 / 1 右舷、q = 0 (船首材) 〜 1 (落ちる所)
func edge_index(side: int, q: float) -> int:
	return (side * ROWS + ROWS - 1) * STEPS + clampi(int(q * STEPS), 0, STEPS - 1)


func point(i: int) -> Vector3:
	return _pos[i]


func velocity(i: int) -> Vector3:
	return _vel[i]
