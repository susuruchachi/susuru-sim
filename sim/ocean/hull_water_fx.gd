class_name HullWaterFx
extends Node3D
## 船体のまわりの水: 船首の盛り上がる波、喫水線に沿って立つ波と泡、飛沫、甲板に乗り上げる水 (グリーンウォーター)。
##
## 物理で使う船体の三角形 (Ship.hull_tris。読み込んだ自分のモデルでも同じ) と、波の面 (Ocean) の
## 交わる線 = 本当の喫水線を毎フレーム求め、船の中心から見た角度で区間に分ける。
## 区間ごとに「船体の面が水を押す速さ」v_n (船体の点の速度 − 水の粒子の速度 を面の外向きの向きに) を出し、
##   押す側 (v_n > 0): 水がせき止められて盛り上がる。高さはよどみ点の水頭 v_n²/2g
##   引く側 (v_n < 0): 水面が下がる (船尾・肩のくぼみ)
## として、海面のシェーダーへ渡す。水面の盛り上がり (へこみ) の分の浮力は船に返す (船首波でトリム、くぼみで沈下)。
## 縦揺れで船首が突っ込むときは、面の向きに下向きの成分があるので v_n が大きくなり、波と飛沫が強くなる。

const GRAVITY := 9.81

var ocean: Ocean
var ship: Ship
var spray: Spray
var sheet: BowSheet                     # 船首で薄く跳ね上がり、フレアで外へ開く水の膜
var _sheet_h := PackedFloat32Array([0.0, 0.0])   # 膜の上がる高さ (左舷、右舷) [m]
var _sheet_acc := 0.0
var _wash_h := PackedFloat32Array([0.0, 0.0])    # 荒れた海で外へ押し出す砕け波の高さ (左舷、右舷) [m]
var _wash_acc := 0.0

var _bins := 0
var _eta := PackedFloat32Array()      # なめらかにした盛り上がり [m]
var _foam := PackedFloat32Array()
var _ell := PackedFloat32Array()      # 船体に沿った広がり [m]
var _elln := PackedFloat32Array()     # 船体から外へ向かう広がり [m]
var _pos := PackedVector3Array()      # 区間の喫水線の中点 (世界座標)
var _nrm := PackedVector2Array()      # 外向きの水平な向き
var _emit_acc := PackedFloat32Array() # 飛沫を出す数のはした

# 甲板の縁 (船体の座標、区間ごと) と、甲板に乗った水の深さ
var _deck_local := PackedVector3Array()
var _deck_ok := PackedByteArray()
var _deck_fy := PackedFloat32Array()   ## 水の膜を張る高さ (甲板の面)
var _deck_d := PackedFloat32Array()
var _deck_prev_s := PackedFloat32Array()
var _deck_mesh: MeshInstance3D
var _deck_im: ImmediateMesh
var _frame := 0
var _settle := 0.0   # 船を置いた直後 (落ちて揺れている間) は甲板の水を出さない
var _dt_acc := 0.0
var _draft := 1.0   # 喫水 [m] (船首波の高さの式で使う)
var _zb := -6.0     # 喫水線の前後の端 (船体の座標の z。前 = -Z)
var _za := 6.0
var _flow := Vector3.ZERO   # 山を後ろへ伸ばす向きに使う船の速度 (船体の座標、ならしたもの)
var _spin := 0.0


func _ready() -> void:
	spray = Spray.new()
	spray.name = "Spray"
	add_child(spray)


func set_ship(s: Ship) -> void:
	if ship and is_instance_valid(ship):
		ship.constant_force = Vector3.ZERO
		ship.constant_torque = Vector3.ZERO
	ship = s
	_flow = Vector3.ZERO
	_spin = 0.0
	_bins = 0
	_sheet_h.fill(0.0)
	_wash_h.fill(0.0)
	if sheet and is_instance_valid(sheet):
		sheet.queue_free()
	sheet = null
	if s:
		_draft = maxf(0.3, s.hull_depth + s.design_waterline)
	if ocean and s:
		ocean.set_near_target(s, maxf(s.hull_length, s.hull_beam) * 0.75 + 6.0)


## 原点が移った: 覚えている喫水線の点も移す (残すと、遠い点に掛かる浮力のてこで船が跳ねる)
func geo_rebase(sh: Geo.Shift) -> void:
	for i in _pos.size():
		_pos[i] = sh.v3(_pos[i])


func _setup() -> void:
	var q := fx_quality
	_setup_q = q
	_bins = ocean.hull_source_capacity()
	for arr in [_eta, _foam, _ell, _elln, _emit_acc, _deck_d, _deck_prev_s]:
		arr.resize(_bins)
		arr.fill(0.0)
	_pos.resize(_bins)
	_nrm.resize(_bins)
	spray.set_capacity([240, 600, 1200][q])
	# 喫水線の前後の端
	_zb = 1.0e9
	_za = -1.0e9
	var wl := ship.design_waterline
	var t := ship.hull_tris
	for i in range(0, t.size(), 3):
		for e in 3:
			var pa := t[i + e]
			var pb := t[i + (e + 1) % 3]
			if (pa.y - wl) * (pb.y - wl) <= 0.0 and absf(pa.y - pb.y) > 1.0e-6:
				var z := lerpf(pa.z, pb.z, (wl - pa.y) / (pb.y - pa.y))
				_zb = minf(_zb, z)
				_za = maxf(_za, z)
	if _zb >= _za:
		_zb = -0.5 * ship.hull_length
		_za = 0.5 * ship.hull_length
	ocean.wash.setup(ship.hull_length, _draft, -_zb, _bins * 3 / 2)
	if sheet and is_instance_valid(sheet):
		sheet.queue_free()
	sheet = BowSheet.new()
	ship.add_child(sheet)
	sheet.build(ship.hull_tris, wl, ship.hull_length, ocean.foam_texture())
	spray.set_foam(ocean.foam_texture())
	_build_deck()


## 喫水線の区間: 左舷・右舷に半分ずつ、前後の位置で区切る (船首ほど細かい)。
## 前は「船の中心から見た角度」で区切っていたが、細長い船では船首側の 3 分の 1 ほどが
## 左右 1 つずつの区間にまとまり、波の山と飛沫が船首から少し後ろの 1 か所に集まって、
## 山が船体に沿って船首より前へはみ出していた
func _bin_of(lp: Vector3) -> int:
	var half := _bins / 2
	var s := clampf((lp.z - _zb) / maxf(_za - _zb, 1.0e-3), 0.0, 1.0)
	var i := mini(int(pow(s, 0.65) * half), half - 1)
	return i if lp.x < 0.0 else _bins - 1 - i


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
		rmax[b] = maxf(rmax[b], absf(p.x))
	for p in tris:
		var b := _bin_of(p)
		if absf(p.x) < 0.9 * rmax[b]:
			continue
		if _deck_ok[b] == 0 or p.y > _deck_local[b].y:
			_deck_local[b] = p
			_deck_ok[b] = 1
	# 喫水線のすぐ上にしかない縁 (船尾の端など) は、静かな海でも水につかるので甲板とみなさない
	var wl := ship.design_waterline
	for b in _bins:
		if _deck_ok[b] and _deck_local[b].y < wl + maxf(0.3, 0.25 * (hi - wl)):
			_deck_ok[b] = 0
	# 読み込んだモデル: 水の膜は縁の高さではなく、縁の内側にある本当の甲板の高さに張る。
	# 甲板の無いボート (内側が縁よりずっと低い) では膜を張らない (宙に浮いた板に見えるので)
	_deck_fy.resize(_bins)
	for b in _bins:
		_deck_fy[b] = _deck_local[b].y
	var sp: HullSpec = ship.spec
	if sp != null and not sp.deck_top.is_empty():
		var width := minf(4.0, 0.3 * ship.hull_beam)
		var n_cand := 0
		var n_open := 0
		for b in _bins:
			if not _deck_ok[b]:
				continue
			n_cand += 1
			var e := _deck_local[b]
			# 膜の帯の真ん中と内側の端の両方に甲板があること (片方だけなら腰掛けや箱の上)
			var y := 1.0e9
			for f in [0.5, 1.0]:
				var q := _inward(e, width * f)
				y = minf(y, sp.deck_height_at(q.x, q.z))
			# 小さなボートの床 (縁から 0.3 m ほど下) も甲板とはみなさない: 縁から波をかぶったときに
			# 床の高さの膜と縁の高さの膜が斜めにつながって、宙に浮いた板に見えていた
			if y < e.y - maxf(0.25, 0.35 * (e.y - wl)):
				_deck_ok[b] = 0
				n_open += 1
			else:
				_deck_fy[b] = minf(e.y, y)
		# 縁の半分以上の内側に甲板が無い船は甲板の無いボート: 残りの所 (腰掛けや船尾の箱の上) にも張らない
		if n_open * 2 > n_cand:
			_deck_ok.fill(0)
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


## しぶきの量 (0: 少, 1: 中, 2: 多)
var fx_quality := 1
var _setup_q := -1


func _process(delta: float) -> void:
	if ocean == null or ship == null or not is_instance_valid(ship) or not ship.is_inside_tree():
		return
	if _bins != ocean.hull_source_capacity() or _setup_q != fx_quality or _deck_mesh == null or not is_instance_valid(_deck_mesh):
		_setup()
	# 画質「低」では 2 フレームに 1 回だけ計算する (船体の三角形を全部見るので CPU を使う)
	_frame += 1
	_dt_acc += delta
	if fx_quality == 0 and _frame % 2 == 1:
		return
	var dt := minf(_dt_acc, 0.1)
	_dt_acc = 0.0
	var xf := ship.get_global_transform_interpolated()  # 見た目の船体 (物理補間後) に合わせる
	var inv := xf.affine_inverse()
	var com := xf * ship.center_of_mass
	_paddle_spray(xf, ship.linear_velocity, dt)
	_thruster_wash(xf, dt)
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
	# 区間の喫水線の前と後ろの端 (飛沫を区間の中のばらばらな所から出すため)
	var lo_p := PackedVector3Array()
	var hi_p := PackedVector3Array()
	var lo_z := PackedFloat32Array()
	var hi_z := PackedFloat32Array()
	lo_p.resize(_bins)
	hi_p.resize(_bins)
	lo_z.resize(_bins)
	hi_z.resize(_bins)
	lo_z.fill(1.0e9)
	hi_z.fill(-1.0e9)
	var tris := ship.hull_tris
	# 水面の高さは、浮力の計算 (物理の 1 ステップごと) が頂点ごとに求めた値を使い回す。
	# ここで三角形の角ごとに求め直すと、古い PC では 1 回 40 ms ほどかかっていた
	var hy := ship.hydro
	var reuse := hy._idx.size() == tris.size() and hy._eta.size() == hy._pv.size() and hy._known.size() == hy._pv.size() and hy._wp.size() == hy._pv.size()
	var wp := hy._wp
	var eta := hy._eta
	var need := hy._known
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
		var lm := inv * mid
		var k := _bin_of(lm)
		if lm.z < lo_z[k]:
			lo_z[k] = lm.z
			lo_p[k] = mid
		if lm.z > hi_z[k]:
			hi_z[k] = lm.z
			hi_p[k] = mid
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
	var rho_g := ocean.water_density * GRAVITY
	var f_sum := 0.0
	var t_sum := Vector3.ZERO
	var sheet_t := PackedFloat32Array([0.0, 0.0])
	var plunge := PackedFloat32Array([0.0, 0.0])   # 船首が水面へ突っ込む速さ (左舷、右舷) [m/s]
	# 盛り上がった水 (海面の形) の高さの上限。船首が押しのける水の厚みは喫水で決まるので、速さを上げても
	# 山は喫水の 4 割ほどで頭打ちになり、残りの勢いは薄い膜 (BowSheet) としぶきになって外へ飛ぶ。
	# (上限が無いと、大型船の 80 kn で高さ 16 m の水の壁と、船側の深さ 10 m の溝ができた)
	var cap_up := 0.4 * _draft
	var cap_dn := 0.35 * _draft
	for k in _bins:
		var eta_t := 0.0
		var foam_t := 0.0
		var ell_t := 0.5
		var elln_t := 0.5
		if acc_l[k] > 0.0:
			var p := acc_p[k] / acc_l[k]
			var n3 := acc_n[k].normalized()
			var nh := Vector2(n3.x, n3.z)
			nh = nh.normalized() if nh.length_squared() > 1e-6 else Vector2.ZERO
			var vrel := v + w.cross(p - com) - ocean.water_velocity_at(p)
			var vn := vrel.dot(n3)
			var vt := (vrel - n3 * vn).length()
			# 船首の細い所 (刃のような船首材) は面がほとんど真横を向くので、面の向きだけでは水を押す
			# 速さが小さく出る。区間の喫水線の前の端から後ろの端へ広がる角 (入射角) からも求め、大きい方にする
			var a_lo := inv * lo_p[k]
			var a_hi := inv * hi_p[k]
			var dzl := a_hi.z - a_lo.z
			var fwd_part := 0.0
			if dzl > 1.0e-3 and absf(a_hi.x) > absf(a_lo.x):
				var sn := (absf(a_hi.x) - absf(a_lo.x)) / Vector2(absf(a_hi.x) - absf(a_lo.x), dzl).length()
				var vf := -(inv.basis * vrel).z   # 船の前向きの水の速さ
				if vf > 0.0 and vf * sn > vn:
					vt = sqrt(maxf(vt * vt + vn * vn - vf * vf * sn * sn, 0.0))
					vn = vf * sn
			# 船首側 (喫水線の前 15%) は水がよどむ所で、船側を流れる速い水による水面の下がりはまだ無い
			var sfrac := clampf(((inv * p).z - _zb) / maxf(_za - _zb, 1.0e-3), 0.0, 1.0)
			fwd_part = 1.0 - smoothstep(0.08, 0.2, sfrac)
			var head := vn * vn / (2.0 * GRAVITY)
			# 船首波の高さ: よどみ点の水頭 v_n²/2g だけだと、大きな船の細い船首 (v_n が船速の 2 割ほど) では
			# 数十 cm にしかならない。実際の船首波は Noblesse ら (2008, JFM 600) の関係
			#   z_b ≈ 2.2 · U · U tanα / g / (1 + F_D)   (F_D = U/√(g·喫水), U tanα ≈ v_n)
			# に従い、200 m 級の客船が 22 kn で 3 m ほどになる。大きい方を使う
			var uf := Vector2(vrel.x, vrel.z).length()
			var bow := 2.2 * uf * vn / GRAVITY / (1.0 + uf / sqrt(GRAVITY * _draft)) if vn > 0.0 else 0.0
			eta_t = minf(maxf(1.2 * head, bow), minf(0.25 * L, 0.6 * uf * uf / GRAVITY)) if vn > 0.0 else -0.5 * head
			# 船側を流れる水は速いぶん水面が下がる (ベルヌーイ)
			eta_t -= 0.12 * vt * vt / (2.0 * GRAVITY) * (1.0 - fwd_part)
			if sfrac < 0.15 and eta_t > 0.0:
				var sd := 0 if k < _bins / 2 else 1
				sheet_t[sd] = maxf(sheet_t[sd], eta_t)
				plunge[sd] = maxf(plunge[sd], -vrel.y)
			eta_t = cap_up * tanh(eta_t / cap_up) if eta_t > 0.0 else cap_dn * tanh(eta_t / cap_dn)
			# 山の広がり: 区間の長さより狭いと粒が並んだように見えるので、それ以上。速いほど波長 (U²/g) に比例して広い
			# 船体から外へ向かう広がり: 速いほど波長 (U²/g) に比例して広く、船首波の山は高さの 1.3 倍ほど (太く見えないように)
			# (船体の横を流れる乱れた水の帯は、大きな船ほど幅が広い: 船の長さの 0.7% ほど)
			# (小さな船は船首波の山も船体に比べて小さいので、高さによる広がりは船の長さの 2% まで)
			elln_t = clampf(maxf(maxf(0.35 + 0.6 * vn * vn / GRAVITY, minf(1.3 * maxf(eta_t, 0.0), 0.02 * L)), 0.007 * L), 0.35, 0.12 * L)
			# 船体に沿った広がり: 区間の長さより狭いと粒が並んだように見えるので、それ以上
			ell_t = clampf(maxf(0.6 * acc_l[k], elln_t), 0.45, 0.2 * L)
			# 泡: 押して砕ける所、船側を水がこすれる所、上下にばしゃばしゃ動く所
			# 大きな船首波は頂が崩れて白くなる。船側をこする泡は、船が速いほど (船の長さに比べて) 強い
			# 止まっていても、荒れた海では波が船体に当たって (水が船体へ向かって動く・上下に打ちつける) 白く砕ける
			foam_t = clampf(smoothstep(0.8, 2.5, vn) + 0.5 * smoothstep(0.3, 1.2, vn) + 0.3 * smoothstep(1.5, 5.0, vt) + 0.7 * smoothstep(0.3, 1.2, absf(vrel.y))
				+ smoothstep(0.6, 2.0, eta_t), 0.0, 1.0)
			_pos[k] = p
			_nrm[k] = nh
			_emit_spray(k, lo_p[k], hi_p[k], nh, vrel, vn, acc_l[k], v + w.cross(p - com), dt, maxf(eta_t, 0.0))
		_eta[k] += (eta_t - _eta[k]) * k_s
		_foam[k] += (foam_t - _foam[k]) * k_s
		_ell[k] += (ell_t - _ell[k]) * k_s
		_elln[k] += (elln_t - _elln[k]) * k_s
		if _ell[k] <= 0.0 or (absf(_eta[k]) < 0.005 and _foam[k] < 0.02):
			continue
		var p2 := _pos[k]
		# 自分の波で水面が船体に沿って上がった (下がった) 分の浮力: 区間の喫水線から船の中心線までの
		# 帯 (長さ × 半幅) の上に水が eta だけ乗ったとして ρ g η × 面積。船首波で船首が持ち上がり、
		# 肩・船尾のくぼみで沈む (トリム・沈下)。物理で使う水面は波だけなので二重にはならない
		if acc_l[k] > 0.0:
			var yb := minf(absf((inv * p2).x), 0.5 * ship.hull_beam)
			var fz := rho_g * _eta[k] * acc_l[k] * yb
			f_sum += fz
			t_sum += (p2 - com).cross(Vector3(0.0, fz, 0.0))
		# 上ほど外へ張り出した船首 (フレア) では、山の頂は喫水線より外の、その高さの船体の面の所に立つ
		if _eta[k] > 0.0 and acc_l[k] > 0.0:
			var lq := inv * p2
			var fl_out := sheet.half_breadth(lq.z, lq.y + _eta[k]) - sheet.half_breadth(lq.z, lq.y)
			var o2 := _nrm[k] * clampf(fl_out, 0.0, 1.5 * _eta[k])
			p2 += Vector3(o2.x, 0.0, o2.y)
		A[n_out] = Vector4(p2.x, p2.z, _eta[k], maxf(_ell[k], 0.3))
		B[n_out] = Vector4(_nrm[k].x, _nrm[k].y, _foam[k], maxf(_elln[k], 0.3))
		n_out += 1
	# 衝突で速度の向きが急に変わると、船体のまわりの山と泡の伸びる向きが一瞬で反対へ飛んだので 0.5 秒ほどでならす
	# (船体の座標でならすので、ふつうの旋回では遅れない)
	var k_f := minf(1.0, dt / 0.5)
	_flow += (inv.basis * v - _flow) * k_f
	_spin += (w.y - _spin) * k_f
	var fl := xf.basis * _flow
	if not is_instance_valid(ocean.craft):
		ocean.set_hull_sources(A, B, n_out, Vector2(fl.x, fl.z), _spin, Vector2(com.x, com.z))
	# 自分の波による力は、次の描画まで物理の毎ステップに同じだけ掛ける (重心まわり)
	# 船首波の高さは船体に当たった所の頂の値で、船の下の圧力はそれより小さい (外へ広がって下がる) ので 3 割。
	# 横傾斜 (左右の差) は風・斜航で片側だけ大きくなりやすく、実際より大きく傾いたので、縦の傾き (トリム) と沈下だけ
	var ax := xf.basis.x.normalized()
	ship.constant_force = Vector3(0.0, 0.3 * f_sum, 0.0)
	ship.constant_torque = ax * (0.3 * t_sum.dot(ax))

	_update_wash(xf, com, v, w, k_s, dt)
	_update_sheet(xf, inv, v, lo_p, acc_l, sheet_t, plunge, k_s, dt)

	# 3) 甲板に乗り上げる水
	_update_deck(xf, com, v, w, dt)


## 荒れた海で船首が左右へ押し出す砕け波の強さを決め、砕けている先端からしぶきを飛ばす
func _update_wash(xf: Transform3D, com: Vector3, v: Vector3, w: Vector3, k_s: float, dt: float) -> void:
	var wash := ocean.wash
	var fwd := -xf.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var speed := v.dot(fwd)
	var hs := 0.0 if ship.sub.under() else ocean.local_hs(xf.origin.x, xf.origin.z)
	for i in 2:
		var h := 0.0
		if hs > 0.05 and speed > 0.5:
			# 船首の少し後ろの舷側で、水面が静水の喫水線からどれだけ上がり、どれだけの速さで突っ込んでいるか
			var z := _zb + 0.06 * (_za - _zb)
			var x := maxf(sheet.half_breadth(z, ship.design_waterline), 0.02 * ship.hull_beam)
			var p := xf * Vector3(-x if i == 0 else x, ship.design_waterline, z)
			var plunge := maxf(ocean.water_velocity_at(p).y - (v + w.cross(p - com)).y, 0.0)
			h = HullWash.throw_height(hs, ocean.height_at(p.x, p.z) - p.y, plunge, speed, ship.hull_length, _draft)
		_wash_h[i] += (h - _wash_h[i]) * minf(1.0, k_s * 0.5)
	wash.push(ocean.time, _wash_h[0], _wash_h[1])
	if speed < 1.0:
		return
	# 先端が巻いて砕ける所のしぶき (船首が通ってから数秒の間)
	var side := Vector3(-fwd.z, 0.0, fwd.x)
	_wash_acc += dt * float([12.0, 45.0, 100.0][fx_quality]) * smoothstep(0.08, 0.3, maxf(_wash_h[0], _wash_h[1]) / _draft)
	while _wash_acc >= 1.0:
		_wash_acc -= 1.0
		var t := randf_range(0.05, 0.7) * wash.tau
		var hh := wash.at(t)
		var sx := -1.0 if randf() * (hh.x + hh.y) < hh.x else 1.0
		var h := (hh.x if sx < 0.0 else hh.y) * exp(-t / wash.tau)
		if h < 0.04 * _draft:
			continue
		var s := t * speed
		var hb := 0.5 * ship.hull_beam * (1.0 - pow(1.0 - minf(s / (0.3 * ship.hull_length), 1.0), 2.0))
		var p := xf.origin + fwd * (wash.bow - s) + side * sx * (hb + wash.reach(h, t) * randf_range(0.7, 1.05))
		p.y = ocean.height_at(p.x, p.z) + 0.4 * h
		var up := sqrt(2.0 * GRAVITY * h)
		var vel := side * sx * up * randf_range(0.3, 0.9) + Vector3.UP * up * randf_range(0.3, 0.8) + ocean.wind_velocity() * 0.15
		spray.emit(p, vel, randf_range(0.3, 0.9) * clampf(h, 0.3, 2.5), randf_range(0.7, 1.4) * sqrt(clampf(h, 0.3, 3.0)), p.y - 0.6 * h)


## 船首の水の膜: 高さは船首波の勢い (水頭) から。速さによる分は喫水の半分で頭打ちにする
## (それより上はしぶきにほどける)。荒れた海で船首が波へ突っ込むときは、突っ込む速さの水頭を足すので大きく開いた膜が上がる
func _update_sheet(xf: Transform3D, inv: Transform3D, v: Vector3, lo_p: PackedVector3Array, acc_l: PackedFloat32Array, target: PackedFloat32Array, plunge: PackedFloat32Array, k_s: float, dt: float) -> void:
	var cap := 0.5 * _draft
	for i in 2:
		var slam := minf(1.5 * plunge[i] * plunge[i] / (2.0 * GRAVITY) + 0.8 * _wash_h[i], 1.3 * _draft)
		_sheet_h[i] += (cap * tanh(0.9 * target[i] / cap) + slam - _sheet_h[i]) * k_s
	# 船首材と水面の交わる点 = 左右の喫水線のうち一番前の点
	var stem := Vector3(0.0, 0.0, 1.0e9)
	for k: int in [0, 1, _bins - 2, _bins - 1]:
		if acc_l[k] > 0.0:
			var q := inv * lo_p[k]
			if q.z < stem.z:
				stem = q
	var speed := -(inv.basis * v).z
	if stem.z > 1.0e8:
		sheet.visible = false
		return
	stem.x = 0.0
	# 膜は盛り上がった水の頂から立ち上がる
	stem.y += 0.75 * maxf(maxf(_eta[0], _eta[_bins - 1]), 0.0)
	sheet.update(stem, speed, _sheet_h[0], _sheet_h[1], dt)
	if not sheet.visible:
		return
	# 膜の上の縁がちぎれて飛ぶしぶき: 縁の水の速さ (上・外) をそのまま受けつぎ、前後にはほぼ止まっている
	var h := maxf(_sheet_h[0], _sheet_h[1])
	var bs := clampf(h * 0.5, 0.3, 3.0)
	_sheet_acc += dt * float([25.0, 90.0, 200.0][fx_quality]) * smoothstep(0.4, 2.5, h)
	while _sheet_acc >= 1.0:
		_sheet_acc -= 1.0
		var side := 0 if randf() * (_sheet_h[0] + _sheet_h[1]) < _sheet_h[0] else 1
		var i := sheet.edge_index(side, randf_range(0.1, 0.75))
		var p := xf * sheet.point(i).lerp(sheet.point(i + 1), randf())
		var ve := sheet.velocity(i)
		var vel := v * 0.12 + xf.basis * Vector3(ve.x * randf_range(0.8, 1.3), ve.y + randf_range(-0.1, 0.25) * sqrt(2.0 * GRAVITY * h), 0.0)
		spray.emit(p, vel, randf_range(0.3, 1.0) * bs, randf_range(0.6, 1.3) * sqrt(maxf(h, 1.0)) * 0.7, p.y - h - 1.0)


## 船首が水を強く押す所から飛沫を出す。数は押す速さの 2 乗と喫水線の長さに比例。
## 船首波が高い (大きな船) ほど、しぶきのかたまりは大きく、高く上がる。
## かたまりを大きくした分だけ数を減らす (水の量はほぼ同じ、CPU の仕事は増やさない)
## 外輪の水かきが水から出る所 (後ろ側) で上・後ろへ水を跳ね上げ、入る所 (前側) で小さく跳ねる。
## 1 秒に出す水滴は水かきの速さに比例 (画質で上限が変わる飛沫の数の中で回す)
func _paddle_spray(xf: Transform3D, v_hull: Vector3, dt: float) -> void:
	for p: Dictionary in ship.appendages.parts:
		if p.kind != "paddle" or absf(float(p.w)) < 0.05:
			continue
		var R: float = p.radius
		var w: float = p.w
		var c: Vector3 = xf * (p.pivot as Vector3)
		var h := ocean.height_at(c.x, c.z) - c.y   # 外輪の中心から見た水面の高さ (負 = 下)
		if h <= -R or h >= R * 0.9:
			continue
		var dz := sqrt(R * R - h * h)
		var tip := absf(w) * R
		var acc: float = p.get("emit", 0.0) + dt * clampf(tip / 4.0, 0.2, 2.0) * 60.0 * (1 + fx_quality)
		var n := int(acc)
		p["emit"] = acc - n
		var sc := clampf(R / 3.0, 0.4, 2.0)
		for i in n:
			var exit := (i % 3) != 0   # 2/3 は出口、1/3 は入口
			var z := dz if exit == (w > 0.0) else -dz  # 前進なら後ろ側 (+Z) が出口
			var x: float = (p.pivot as Vector3).x + randf_range(-1.0, 1.0) * float(p.half_width)
			var lp := Vector3(x, (p.pivot as Vector3).y + h, (p.pivot as Vector3).z + z)
			# 回る水かきの速さ: ω = (-w, 0, 0) として v = ω × r
			var vt := Vector3(0.0, w * z, -w * h)
			if not exit:
				vt.y = absf(vt.y)  # 入る所は水面で跳ね返る
			var k := 0.8 if exit else 0.35
			var vel := v_hull + xf.basis * (vt * k) + Vector3(randf_range(-0.5, 0.5), randf_range(0.0, 1.0), randf_range(-0.5, 0.5)) * sc
			var wp := xf * lp
			spray.emit(wp, vel, randf_range(0.25, 0.6) * sc * (1.0 if exit else 0.6), randf_range(0.8, 1.5) * sqrt(sc), ocean.height_at(wp.x, wp.z))


## サイドスラスターの噴流: 押す向きと反対の舷から水が吹き出し、水面が白く泡立って外へ流れる
func _thruster_wash(xf: Transform3D, dt: float) -> void:
	for u in ship.thrusters.units:
		var s := absf(float(u.force)) / (float(u.kw) * SideThrusters.N_PER_KW)
		if s < 0.05:
			continue
		var sc := clampf(float(u.dia), 0.35, 3.0)
		var acc: float = u.get("emit", 0.0) + dt * s * 20.0 * (1 + fx_quality)
		var n := int(acc)
		u["emit"] = acc - n
		var side := -signf(float(u.force))
		var out := xf.basis.x * side
		out.y = 0.0
		out = out.normalized()
		var along := xf.basis.z
		for i in n:
			var d := sc * randf_range(0.1, 5.0)   # 舷からの距離。遠いほど広がって弱い
			var p := xf * Vector3(side * float(u.half_beam), 0.0, (u.pos as Vector3).z) + out * d + along * randf_range(-0.4, 0.4) * (sc + 0.5 * d)
			var y := ocean.height_at(p.x, p.z)
			p.y = y + 0.05 * sc
			var vel := out * randf_range(0.8, 2.0) * sqrt(sc) * s + Vector3.UP * randf_range(0.5, 1.4) * sqrt(sc) * s
			spray.emit(p, vel, randf_range(0.5, 1.1) * sc, randf_range(0.6, 1.2) * sqrt(sc), y - 0.3 * sc)


func _emit_spray(k: int, p0: Vector3, p1: Vector3, nh: Vector2, vrel: Vector3, vn: float, len: float, v_hull: Vector3, dt: float, eta: float) -> void:
	# 波の頂が崩れるほど高い船首波 (大きな船) は、押す速さが小さくても砕けて飛沫を上げる
	var push := maxf(vn - 1.4, 0.0) + 0.6 * maxf(eta - 0.5, 0.0)
	if push <= 0.0:
		return
	# かたまりの大きさ: 船首波の高さに比例 (船の長さ 25 m ごとに 1 倍まで。小さな船は今までどおり)
	var sc := clampf(minf(eta / 0.35, ship.hull_length / 25.0), 1.0, 8.0)
	var rate: float = 23.0 * push * push * len * [0.4, 1.0, 1.8][fx_quality] / minf(sc, 3.0)
	rate = minf(rate, [90.0, 220.0, 450.0][fx_quality] / float(_bins) * 6.0)
	# 船首材のまわりは膜 (BowSheet) の縁からしぶきが出るので、ここからは少しだけ
	if k < 3 or k >= _bins - 3:
		rate *= 0.3
	_emit_acc[k] += rate * dt
	var floor_y := minf(p0.y, p1.y) - 0.2 * sc
	# 船首波の頂まで上がる速さ √(2 g η)
	var up := maxf(vn, sqrt(2.0 * GRAVITY * eta))
	while _emit_acc[k] >= 1.0:
		_emit_acc[k] -= 1.0
		var out := Vector3(nh.x, 0.0, nh.y)
		# 区間の喫水線の上のばらばらな所から (区間の真ん中 1 点に集まらないように)
		var p := p0.lerp(p1, randf())
		# 船体に沿って上へめくれ上がり、外へ飛ぶ。しぶきは船首波の水 (ほぼ止まっている) から飛ぶので、
		# 船の速さはわずかしか持たず、船から見ると船速で後ろへ流れていく
		var vel := v_hull * 0.25 + out * up * randf_range(0.3, 1.0) + Vector3.UP * up * randf_range(0.4, 1.0)
		# 1 つのかたまりの大きさは大きな船でも数 m まで (それより大きな飛沫は、かたまりの数で表す)
		var bs := minf(sc, 3.0)
		spray.emit(p + out * 0.45 * sc + Vector3.UP * 0.15 * sc, vel, randf_range(0.2, 0.5) * clampf(vn / 3.0, 0.7, 2.0) * bs,
			randf_range(0.7, 1.5) * sqrt(sc), floor_y)
		# 船体と波がぶつかる所 (船首波が船体に当たって駆け上がる線) からも: 船体に沿ってほぼ真上へ。
		# 水面に近い所から低く、小さめを 2 つずつ (塊の間が空かないように)
		for _m in 2:
			p = p0.lerp(p1, randf())
			var vh := v_hull * 0.3 + out * up * randf_range(0.05, 0.25) + Vector3.UP * up * randf_range(0.25, 0.6)
			spray.emit(p + out * (0.2 * sc + 0.3) + Vector3.UP * (0.35 * eta + 0.05 * sc), vh, randf_range(0.12, 0.3) * clampf(vn / 3.0, 0.7, 2.0) * bs,
				randf_range(0.4, 0.9) * sqrt(sc), floor_y)
		# 強く押すときは、細かい霧になった大きな飛沫も
		if up > 2.5 and randf() < 0.45:
			p = p0.lerp(p1, randf())
			spray.emit(p + out * 0.6 * sc + Vector3.UP * 0.3 * sc, vel * 0.7, randf_range(0.6, 1.1) * bs, randf_range(0.8, 1.4) * sqrt(sc), floor_y)


func _update_deck(xf: Transform3D, com: Vector3, v: Vector3, w: Vector3, dt: float) -> void:
	var any := false
	if ship.sub.under():
		_settle = 0.5
		_deck_d.fill(0.0)
		_deck_mesh.visible = false
		return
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
				var n := int(ceil(minf(rising * 120.0, 20.0) * float([0.4, 1.0, 1.6][fx_quality])))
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
		a.y = _deck_fy[k]
		b.y = _deck_fy[k2]
		# 区間をまたいで縁が大きく跳ぶ所 (段差) はつながない
		# (甲板の傾き (舷弧) は 5 % ほどまでなので、それより急な所は段差)
		if absf(a.y - b.y) > maxf(0.2, 0.05 * Vector2(a.x - b.x, a.z - b.z).length()):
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
