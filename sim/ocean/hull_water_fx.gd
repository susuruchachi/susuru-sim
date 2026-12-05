class_name HullWaterFx
extends Node3D
## 船体のまわりの水: 船首の盛り上がる波、喫水線に沿って立つ波と泡、飛沫、甲板に乗り上げる水 (グリーンウォーター)。
##
## 物理で使う船体の三角形 (Ship.hull_tris。読み込んだ自分のモデルでも同じ) と、波の面 (Ocean) の
## 交わる線 = 本当の喫水線を毎フレーム求め、船の中心から見た角度で区間に分ける。
## 区間ごとに「船体の面が水を押す速さ」v_n (船体の点の速度 − 水の粒子の速度 を面の外向きの向きに) を出し、
##   押す側 (v_n > 0): 水がせき止められて盛り上がる。高さはよどみ点の水頭 v_n²/2g
##   引く側 (v_n < 0): 水面が下がる (船尾・肩のくぼみ)
## として、海面のシェーダーへ渡す (見た目だけ。船の運動は HullHydrodynamics が別に計算している)。
## 縦揺れで船首が突っ込むときは、面の向きに下向きの成分があるので v_n が大きくなり、波と飛沫が強くなる。

const GRAVITY := 9.81

var ocean: Ocean
var ship: Ship
var spray: Spray

var _bins := 0
var _eta := PackedFloat32Array()      # なめらかにした盛り上がり [m]
var _foam := PackedFloat32Array()
var _ell := PackedFloat32Array()
var _pos := PackedVector3Array()      # 区間の喫水線の中点 (世界座標)
var _nrm := PackedVector2Array()      # 外向きの水平な向き
var _emit_acc := PackedFloat32Array() # 飛沫を出す数のはした

# 甲板の縁 (船体の座標、区間ごと) と、甲板に乗った水の深さ
var _deck_local := PackedVector3Array()
var _deck_ok := PackedByteArray()
var _deck_d := PackedFloat32Array()
var _deck_prev_s := PackedFloat32Array()
var _deck_mesh: MeshInstance3D
var _deck_im: ImmediateMesh
var _frame := 0
var _dt_acc := 0.0


func _ready() -> void:
	spray = Spray.new()
	spray.name = "Spray"
	add_child(spray)


func set_ship(s: Ship) -> void:
	ship = s
	_bins = 0
	if ocean and s:
		ocean.set_near_target(s, maxf(s.hull_length, s.hull_beam) * 0.75 + 6.0)


func _setup() -> void:
	var q := ocean.quality
	_bins = ocean.hull_source_capacity()
	for arr in [_eta, _foam, _ell, _emit_acc, _deck_d, _deck_prev_s]:
		arr.resize(_bins)
		arr.fill(0.0)
	_pos.resize(_bins)
	_nrm.resize(_bins)
	spray.set_capacity([120, 300, 600][q])
	_build_deck()


func _bin_of(lp: Vector3) -> int:
	# 船首 (-Z) を 0 とした角度
	var a := atan2(lp.x, -lp.z)
	return int(floor((a + PI) / TAU * _bins)) % _bins


## 甲板の縁: 区間ごとに、船体のいちばん高い所のうち中心から一番遠い点
func _build_deck() -> void:
	_deck_local.resize(_bins)
	_deck_ok.resize(_bins)
	_deck_ok.fill(0)
	var top := PackedFloat32Array()
	top.resize(_bins)
	top.fill(-1e9)
	var tris := ship.hull_tris
	var lo := 1e9
	var hi := -1e9
	for p in tris:
		lo = minf(lo, p.y)
		hi = maxf(hi, p.y)
	var tol := 0.08 * (hi - lo)
	for p in tris:
		var b := _bin_of(p)
		top[b] = maxf(top[b], p.y)
	for p in tris:
		var b := _bin_of(p)
		if p.y < top[b] - tol:
			continue
		var r := Vector2(p.x, p.z).length()
		if _deck_ok[b] == 0 or r > Vector2(_deck_local[b].x, _deck_local[b].z).length():
			_deck_local[b] = p
			_deck_ok[b] = 1
	if _deck_mesh:
		_deck_mesh.queue_free()
	_deck_im = ImmediateMesh.new()
	_deck_mesh = MeshInstance3D.new()
	_deck_mesh.name = "DeckWater"
	_deck_mesh.mesh = _deck_im
	_deck_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://sim/ocean/deck_water.gdshader")
	mat.set_shader_parameter("foam_tex", ocean.foam_texture())
	_deck_mesh.material_override = mat
	ship.add_child(_deck_mesh)


func _process(delta: float) -> void:
	if ocean == null or ship == null or not is_instance_valid(ship) or not ship.is_inside_tree():
		return
	if _bins != ocean.hull_source_capacity() or _deck_mesh == null or not is_instance_valid(_deck_mesh):
		_setup()
	# 画質「低」では 2 フレームに 1 回だけ計算する (船体の三角形を全部見るので CPU を使う)
	_frame += 1
	_dt_acc += delta
	if ocean.quality == 0 and _frame % 2 == 1:
		return
	var dt := minf(_dt_acc, 0.1)
	_dt_acc = 0.0
	var xf := ship.global_transform
	var inv := xf.affine_inverse()
	var com := xf * ship.center_of_mass
	var v := ship.linear_velocity
	var w := ship.angular_velocity

	# 1) 喫水線: 水面をまたぐ三角形ごとに、水面との交わりの線分を求めて区間に足す
	var acc_p := PackedVector3Array()
	var acc_n := PackedVector3Array()
	var acc_l := PackedFloat32Array()
	acc_p.resize(_bins)
	acc_n.resize(_bins)
	acc_l.resize(_bins)
	acc_p.fill(Vector3.ZERO)
	acc_n.fill(Vector3.ZERO)
	acc_l.fill(0.0)
	var tris := ship.hull_tris
	for i in range(0, tris.size(), 3):
		var a := xf * tris[i]
		var b := xf * tris[i + 1]
		var c := xf * tris[i + 2]
		var ha := ocean.signed_height(a)
		var hb := ocean.signed_height(b)
		var hc := ocean.signed_height(c)
		var neg := int(ha < 0.0) + int(hb < 0.0) + int(hc < 0.0)
		if neg == 0 or neg == 3:
			continue
		var pts: Array[Vector3] = []
		if (ha < 0.0) != (hb < 0.0):
			pts.append(a.lerp(b, ha / (ha - hb)))
		if (hb < 0.0) != (hc < 0.0):
			pts.append(b.lerp(c, hb / (hb - hc)))
		if (hc < 0.0) != (ha < 0.0):
			pts.append(c.lerp(a, hc / (hc - ha)))
		if pts.size() < 2:
			continue
		var l := pts[0].distance_to(pts[1])
		if l < 1e-4:
			continue
		var mid := (pts[0] + pts[1]) * 0.5
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-12:
			continue
		var k := _bin_of(inv * mid)
		acc_p[k] += mid * l
		acc_n[k] += n.normalized() * l
		acc_l[k] += l

	# 2) 区間ごとの盛り上がり・広がり・泡
	var k_s := minf(1.0, dt / 0.12)
	var A := PackedVector4Array()
	var B := PackedVector4Array()
	A.resize(_bins)
	B.resize(_bins)
	var n_out := 0
	var L := ship.hull_length
	for k in _bins:
		var eta_t := 0.0
		var foam_t := 0.0
		var ell_t := 0.5
		if acc_l[k] > 0.0:
			var p := acc_p[k] / acc_l[k]
			var n3 := acc_n[k].normalized()
			var nh := Vector2(n3.x, n3.z)
			nh = nh.normalized() if nh.length_squared() > 1e-6 else Vector2.ZERO
			var vrel := v + w.cross(p - com) - ocean.water_velocity_at(p)
			var vn := vrel.dot(n3)
			var vt := (vrel - n3 * vn).length()
			var head := vn * vn / (2.0 * GRAVITY)
			eta_t = minf(1.2 * head, 0.25 * L) if vn > 0.0 else -0.5 * head
			# 船側を流れる水は速いぶん水面が下がる (ベルヌーイ)
			eta_t -= 0.12 * vt * vt / (2.0 * GRAVITY)
			# 山の広がり: 区間の長さより狭いと粒が並んだように見えるので、それ以上。速いほど波長 (U²/g) に比例して広い
			ell_t = clampf(maxf(0.6 * acc_l[k], 0.45 + 1.2 * vn * vn / GRAVITY), 0.45, 0.3 * L)
			# 泡: 押して砕ける所、船側を水がこすれる所、上下にばしゃばしゃ動く所
			foam_t = clampf(smoothstep(0.8, 2.5, vn) + 0.3 * smoothstep(1.5, 5.0, vt) + 0.4 * smoothstep(0.5, 2.0, absf(vrel.y)), 0.0, 1.0)
			_pos[k] = p
			_nrm[k] = nh
			_emit_spray(k, p, nh, vrel, vn, acc_l[k], v + w.cross(p - com), dt)
		_eta[k] += (eta_t - _eta[k]) * k_s
		_foam[k] += (foam_t - _foam[k]) * k_s
		_ell[k] += (ell_t - _ell[k]) * k_s
		if _ell[k] <= 0.0 or (absf(_eta[k]) < 0.005 and _foam[k] < 0.02):
			continue
		var p2 := _pos[k]
		A[n_out] = Vector4(p2.x, p2.z, _eta[k], maxf(_ell[k], 0.3))
		B[n_out] = Vector4(_nrm[k].x, _nrm[k].y, _foam[k], 0.0)
		n_out += 1
	ocean.set_hull_sources(A, B, n_out, Vector2(v.x, v.z))

	# 3) 甲板に乗り上げる水
	_update_deck(xf, com, v, w, dt)


## 船首が水を強く押す所から飛沫を出す。数は押す速さの 2 乗と喫水線の長さに比例
func _emit_spray(k: int, p: Vector3, nh: Vector2, vrel: Vector3, vn: float, len: float, v_hull: Vector3, dt: float) -> void:
	if vn < 1.4:
		return
	var rate: float = 35.0 * pow(vn - 1.4, 2.0) * len * [0.4, 1.0, 1.8][ocean.quality]
	_emit_acc[k] += rate * dt
	var floor_y := p.y - 0.2
	while _emit_acc[k] >= 1.0:
		_emit_acc[k] -= 1.0
		var out := Vector3(nh.x, 0.0, nh.y)
		# 船体に沿って上へめくれ上がり、外へ飛ぶ
		var vel := v_hull * 0.85 + out * vn * randf_range(0.3, 1.0) + Vector3.UP * vn * randf_range(0.6, 1.5)
		spray.emit(p + out * 0.45 + Vector3.UP * 0.15, vel, randf_range(0.2, 0.5) * clampf(vn / 3.0, 0.7, 2.5),
			randf_range(0.7, 1.5), floor_y)
		# 強く押すときは、細かい霧になった大きな飛沫も
		if vn > 2.5 and randf() < 0.3:
			spray.emit(p + out * 0.6 + Vector3.UP * 0.3, vel * 0.7, randf_range(0.8, 1.5), randf_range(0.8, 1.4), floor_y)


func _update_deck(xf: Transform3D, com: Vector3, v: Vector3, w: Vector3, dt: float) -> void:
	var any := false
	for k in _bins:
		if _deck_ok[k] == 0:
			continue
		var p := xf * _deck_local[k]
		# 甲板の縁が水面より下 = 水が乗り上げる
		var s := ocean.height_at(p.x, p.z) - p.y
		var rising := s - _deck_prev_s[k]
		_deck_prev_s[k] = s
		if s > 0.0:
			_deck_d[k] = maxf(_deck_d[k], minf(s * 0.8, 1.5))
			if rising > 0.0:
				# 乗り上げた瞬間の水しぶき
				var out := (p - com)
				out.y = 0.0
				out = out.normalized()
				var n := int(ceil(minf(rising * 120.0, 20.0) * float([0.4, 1.0, 1.6][ocean.quality])))
				var vh := v + w.cross(p - com)
				for i in n:
					spray.emit(p + Vector3(randf_range(-0.4, 0.4), 0.05, randf_range(-0.4, 0.4)),
						vh + Vector3.UP * randf_range(1.5, 4.5) + out * randf_range(-0.5, 1.5),
						randf_range(0.25, 0.6), randf_range(0.8, 1.6), p.y - 1.0)
		# 甲板の水は排水口・舷側から流れ落ちて減る (1 秒あまりで抜ける)
		_deck_d[k] *= exp(-dt / 1.3)
		if _deck_d[k] > 0.003:
			any = true
	# となりの区間へ少し広がる (甲板の上を流れる)
	if any:
		var nd := _deck_d.duplicate()
		for k in _bins:
			var a := _deck_d[(k + _bins - 1) % _bins]
			var b := _deck_d[(k + 1) % _bins]
			var target := 0.5 * maxf(a, b)
			if target > _deck_d[k]:
				nd[k] = _deck_d[k] + (target - _deck_d[k]) * (1.0 - exp(-dt / 0.3))
		_deck_d = nd
	_deck_mesh.visible = any
	if not any:
		return
	# 甲板の縁を結んだ多角形 (中心から扇形) に、深さに応じた水の膜を張る
	_deck_im.clear_surfaces()
	var center := Vector3.ZERO
	var cnt := 0
	var dsum := 0.0
	for k in _bins:
		if _deck_ok[k]:
			center += _deck_local[k]
			dsum += _deck_d[k]
			cnt += 1
	center /= maxf(cnt, 1)
	var dc := dsum / maxf(cnt, 1)
	_deck_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev := -1
	var first := -1
	for k in _bins + 1:
		var kk := k % _bins
		if not _deck_ok[kk]:
			continue
		if prev >= 0 and prev != kk:
			_deck_tri(center, dc, prev, kk)
		if first < 0:
			first = kk
		prev = kk
	_deck_im.surface_end()


func _deck_tri(center: Vector3, dc: float, a: int, b: int) -> void:
	for item in [[center, dc], [_deck_local[a], _deck_d[a]], [_deck_local[b], _deck_d[b]]]:
		var p: Vector3 = item[0]
		var d: float = item[1]
		var q := center.lerp(p, 0.96)
		q.y = p.y + 0.04 + d * 0.5
		_deck_im.surface_set_color(Color(1, 1, 1, clampf(d / 0.06, 0.0, 1.0)))
		_deck_im.surface_set_normal(Vector3.UP)
		_deck_im.surface_add_vertex(q)
