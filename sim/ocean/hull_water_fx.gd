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
var _settle := 0.0   # 船を置いた直後 (落ちて揺れている間) は甲板の水を出さない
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
	# 甲板の縁 = 区間ごとに、外側 (中心からの距離が区間の最大の 9 割以上) の点のうち一番高い点。
	# 内側の高い所 (船室・煙突など) は甲板の縁ではないので選ばない。
	var rmax := PackedFloat32Array()
	rmax.resize(_bins)
	rmax.fill(0.0)
	for p in tris:
		var b := _bin_of(p)
		rmax[b] = maxf(rmax[b], Vector2(p.x, p.z).length())
	for p in tris:
		var b := _bin_of(p)
		if Vector2(p.x, p.z).length() < 0.9 * rmax[b]:
			continue
		if _deck_ok[b] == 0 or p.y > _deck_local[b].y:
			_deck_local[b] = p
			_deck_ok[b] = 1
	# 喫水線のすぐ上にしかない縁 (船尾の端など) は、静かな海でも水につかるので甲板とみなさない
	var wl := ship.design_waterline
	for b in _bins:
		if _deck_ok[b] and _deck_local[b].y < wl + maxf(0.3, 0.25 * (hi - wl)):
			_deck_ok[b] = 0
	_deck_d.fill(0.0)
	_deck_prev_s.fill(0.0)
	_settle = 2.0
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
	# 水面の高さは、浮力の計算 (物理の 1 ステップごと) が頂点ごとに求めた値を使い回す。
	# ここで三角形の角ごとに求め直すと、古い PC では 1 回 40 ms ほどかかっていた
	var hy := ship.hydro
	var reuse := hy._idx.size() == tris.size() and hy._eta.size() == hy._pv.size() and hy._wp.size() == hy._pv.size()
	var wp := hy._wp
	var eta := hy._eta
	var need := hy._need
	var idx := hy._idx
	for i in range(0, tris.size(), 3):
		var a: Vector3
		var b: Vector3
		var c: Vector3
		var ha: float
		var hb: float
		var hc: float
		if reuse:
			var ia := idx[i]
			var ib := idx[i + 1]
			var ic := idx[i + 2]
			# 波の最も高い所より上の頂点は求めていない (必ず水の外)
			if need[ia] == 0 and need[ib] == 0 and need[ic] == 0:
				continue
			a = wp[ia]
			b = wp[ib]
			c = wp[ic]
			ha = a.y - eta[ia] if need[ia] == 1 else 1.0
			hb = b.y - eta[ib] if need[ib] == 1 else 1.0
			hc = c.y - eta[ic] if need[ic] == 1 else 1.0
		else:
			a = xf * tris[i]
			b = xf * tris[i + 1]
			c = xf * tris[i + 2]
			ha = ocean.signed_height(a)
			hb = ocean.signed_height(b)
			hc = ocean.signed_height(c)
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
	_settle -= dt
	for k in _bins:
		if _deck_ok[k] == 0:
			continue
		var p := xf * _deck_local[k]
		# 甲板の縁が水面より下 = 水が乗り上げる
		var s := ocean.height_at(p.x, p.z) - p.y
		var rising := s - _deck_prev_s[k]
		_deck_prev_s[k] = s
		if s > 0.03 and _settle <= 0.0:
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
	# 甲板の縁に沿って、内側へ幅 (船幅の 3 割、最大 4 m) の水の帯を張る。高さはどこも縁の高さ
	# (中心へ向けた扇形にすると、甲板の高さが場所で違う船では斜めの板が浮いて見える)
	_deck_im.clear_surfaces()
	var width := minf(4.0, 0.3 * ship.hull_beam)
	_deck_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in _bins:
		var k2 := (k + 1) % _bins
		if not _deck_ok[k] or not _deck_ok[k2]:
			continue
		if _deck_d[k] < 0.003 and _deck_d[k2] < 0.003:
			continue
		var a := _deck_local[k]
		var b := _deck_local[k2]
		# 区間をまたいで縁が大きく跳ぶ所 (段差) はつながない
		if absf(a.y - b.y) > 0.6:
			continue
		var ai := _inward(a, width)
		var bi := _inward(b, width)
		_deck_vert(a, _deck_d[k])
		_deck_vert(b, _deck_d[k2])
		_deck_vert(bi, _deck_d[k2] * 0.6)
		_deck_vert(a, _deck_d[k])
		_deck_vert(bi, _deck_d[k2] * 0.6)
		_deck_vert(ai, _deck_d[k] * 0.6)
	_deck_im.surface_end()


func _inward(p: Vector3, width: float) -> Vector3:
	var h := Vector2(p.x, p.z)
	var r := h.length()
	if r < 1e-3:
		return p
	var q := h * maxf(r - width, 0.0) / r
	return Vector3(q.x, p.y, q.y)


func _deck_vert(p: Vector3, d: float) -> void:
	_deck_im.surface_set_color(Color(1, 1, 1, clampf(d / 0.08, 0.0, 1.0)))
	_deck_im.surface_set_normal(Vector3.UP)
	_deck_im.surface_add_vertex(Vector3(p.x, p.y + 0.04 + d * 0.4, p.z))
