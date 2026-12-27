class_name AircraftSpec
extends RefCounted
## 飛行機 1 機の、物理に使う数字。座標は機体の座標 (機首 = -Z、右 = +X、上 = +Y、原点 = 重心)。
## 翼 (Surface) を並べて finish() を呼ぶと、短冊 (Strip) に分け、足りない数字 (抵抗・エンジンの大きさ・脚) を決める。

enum Power { PROP, JET, ROCKET }

const RHO0 := 1.225
const G := 9.80665


## 翼 1 組 (主翼・水平尾翼は左右で 1 つ、垂直尾翼は 1 枚で 1 つ)
class Surface:
	var kind := "wing"            # wing / tail / fin
	var root := Vector3.ZERO      # 付け根の、前縁から 1/4 の点 (右側)
	var half := 5.0               # 片側の長さ (fin は高さ)
	var c0 := 1.5                 # 付け根・先の弦長
	var c1 := 1.0
	var sweep := 0.0              # 先の 1/4 弦の点が後ろへずれる長さ [m]
	var dihedral := 0.0           # [rad]
	var incidence := 0.0          # 取付角 [rad]
	var alpha0 := 0.0             # 揚力 0 の迎角 [rad] (反った翼は負)
	var cl_max := 1.45
	var twist := 0.0              # 先のねじり下げ [rad]
	var cd0 := 0.0085
	## 部品で決めた翼 (PlaneConfig): 板ごとの短冊。空なら上の台形を左右に置く。
	## {q0, q1: 付け根側・先側の 1/4 弦の点, c0, c1: 弦, dev: [[種類, 範囲 0〜1 の始め, 終わり, 効き]]}
	var panels: Array = []
	var custom := false           # 舵を部品で決めた (無い舵は無いまま)
	var rud_k := 1.0

	func area() -> float:
		return (c0 + c1) * half * (0.5 if kind == "fin" else 1.0)

	func aspect() -> float:
		if kind == "fin":
			return 1.55 * half * half / maxf((c0 + c1) * 0.5 * half, 0.01)
		return 4.0 * half * half / maxf(area(), 0.01)

	func mac() -> float:
		var t := c1 / maxf(c0, 0.01)
		return 2.0 / 3.0 * c0 * (1.0 + t + t * t) / (1.0 + t)

	## 平均の弦の 1/4 の点の前後の位置
	func ac_z() -> float:
		var t := c1 / maxf(c0, 0.01)
		return root.z + sweep * (1.0 + 2.0 * t) / (3.0 * (1.0 + t))

	## 揚力の傾き [1/rad] (翼の縦横比と後退角)
	func slope() -> float:
		var ar := aspect()
		var tn := sweep / maxf(half, 0.1)
		return TAU * ar / (2.0 + sqrt(4.0 + ar * ar * (1.0 + tn * tn)))


## 翼を翼幅の方向に切った短冊
class Strip:
	var pos := Vector3.ZERO
	var fwd := Vector3.FORWARD
	var nrm := Vector3.UP
	var span := Vector3.RIGHT
	var area := 1.0
	var chord := 1.0
	var slope := 5.0
	var alpha0 := 0.0
	var cl_max := 1.4
	var k := 0.05                 # 誘導抗力 CD = k CL²
	var cd0 := 0.009
	var ail := 0.0                # 舵 1 rad あたりの迎角の変化 (補助翼・昇降舵・方向舵・フラップ)
	var ele := 0.0
	var rud := 0.0
	var flap := 0.0
	var tail := false             # 主翼の吹き下ろし・プロペラの後流を受ける
	var wash := 0.0
	var main := false
	var cos_sweep := 1.0


class Motor:
	var pos := Vector3.ZERO
	var thrust := 0.0             # 止まっているときの全開の推力 [N]
	var power := 0.0              # プロペラ: 軸の馬力 × 効率 [W]
	var prop_r := 1.0
	var kind := -1                # Power。-1 = 機体と同じ
	var dir := Vector3.FORWARD    # 推力の向き
	var fixed := false            # 推力 (thrust) を設定で決めた
	var ab := 0.0                 # アフターバーナーで増える割合 (出力 90 % から)
	var reverse := true           # 逆噴射できる
	var group := 1
	var group_v := 0.0            # このグループで出せる最高速 [m/s] (0 = 機体と同じ)
	var plume_w := 0.0            # ノズルの直径 [m] (0 = 推力から)
	var plume_len := 1.0          # 炎の長さの倍率
	var plume_scale := 1.0
	var tint := Color(0, 0, 0, 0)  # 炎の色 (a = 0 なら決まりの色)
	var boost_v := 0.0            # この速さに届くまで、抵抗の分だけ推力を足す (0 = 足さない)
	var boost_k := 0.0            # 足す推力のうち、このエンジンが受け持つ割合


class Wheel:
	var pos := Vector3.ZERO       # 荷重の無いときの接地点
	var share := 0.5              # 静止のときに受ける重さの割合
	var steer := false
	var brake := true


## 水に浮くための胴体 1 本 (水上機のフロート・飛行艇の艇体・翼端の補助フロート)。計算は PlaneFloats
class Floater:
	var pos := Vector3.ZERO       # ステップ (底の段) の竜骨の点。いちばん低い所
	var bow := 3.0                # ステップから船首・船尾までの長さ [m]
	var aft := 2.5
	var beam := 0.8
	var depth := 0.7              # 竜骨から甲板までの高さ
	var deadrise := 0.38          # 底の V の角度 [rad]
	var rise := 0.4               # 船首の竜骨が上がる高さ
	var after := 0.13             # ステップの後ろの竜骨が上がる角度 [rad]
	var step := 0.05              # 段の高さ
	var rudder := false           # 水上舵
	var hull := false             # 飛行艇の胴体
	var small := false            # 傾きを止めるだけの補助フロート

	func split() -> float:
		return bow / maxf(bow + aft, 0.01)

	func rudder_area() -> float:
		return 0.012 * (bow + aft) * beam


var name := "飛行機"
var mass := 1000.0
var inertia := Vector3(1000, 2000, 1500)   # ピッチ・ヨー・ロール
var length := 8.0
var span := 11.0
var height := 2.7
var power_kind := Power.PROP
var vmax := 0.0                   # 海面の最高速 [m/s] (0 = エンジンから)
var power_ratio := 0.0            # 推力重量比 (ジェット) か kW/kg (プロペラ)。0 = 自動
var surfaces: Array[Surface] = []
var strips: Array[Strip] = []
var engines: Array[Motor] = []
var wheels: Array[Wheel] = []
## 上へ押すエンジン (垂直離陸用・ローター)
var lifts: Array[Motor] = []
## 水に浮くための胴体。空なら陸上機
var floats: Array[Floater] = []
var rocket: RocketSpec = null      # ロケットなら段ごとの数字
var heli := false                 # ローターで飛ぶ (翼が無くてもよい)
var rotor_r := 0.0
## 地面・水面に当たりうる端の点: 機首・尾・翼端・腹・垂直尾翼の先
var hull: PackedVector3Array = []
var body_width := 1.2
var body_height := 1.4
var cd_body := 0.0                # 胴体などの抗力面積 [m²]
var cd_gear := 0.0
var retract := false
var flap_cl := 0.8                # フラップ全開で増える CLmax
var flap_ratio := 0.55            # フラップの付く翼幅の割合
var gear_sink := 0.15             # 脚の沈み [m] (静止のとき)
var stall_flap := 0.0             # 失速速度 [m/s] (海面。フラップ全開 / 上げ)
var stall_clean := 0.0
var v_rotate := 0.0
var v_approach := 0.0
var ceiling_hint := 0.0
var pilot := Vector3.ZERO         # 操縦席の目の位置
var tail_dragger := false
var auto_rig := true
## 読み込んだモデル → 機体の座標
var model_transform := Transform3D.IDENTITY
## 重心を、どこからどこへ決めたか (画面の説明)
var notes := PackedStringArray()
var trim0 := 0.0                  # 昇降舵の釣り合い (巡航)
var margin := 0.12                # 静的余裕 (平均翼弦に対する割合)
var spoiler_k := 1.0              # スポイラーの効き (0 = 無い)
var prop_reverse := false
var lights: Array = []            # {pos, color, blink, landing, down, spread, range, basis}
var bone_axes := {}               # ボーンの名前 → "x" / "y" / "z" (舵の回る軸)
var proxies: Array = []          # 飛行画面でも出す仮の形 {mesh, color, leg} (PlaneExtras)
var gear_bones := {}              # ボーンの名前 → {axis, deg}


func wing() -> Surface:
	for s in surfaces:
		if s.kind == "wing":
			return s
	return null


func tail() -> Surface:
	for s in surfaces:
		if s.kind == "tail":
			return s
	return null


func groups() -> Array[int]:
	var l: Array[int] = []
	for e in engines:
		if not l.has(e.group):
			l.append(e.group)
	l.sort()
	return l


func wing_area() -> float:
	var a := 0.0
	for s in surfaces:
		if s.kind == "wing":
			a += s.area()
	return maxf(a, 0.1)


func wing_loading() -> float:
	return mass / wing_area()


## 主翼と尾翼の揚力の中心 (中立点) の前後の位置
func neutral_z() -> float:
	var w := wing()
	var eps := 2.0 * w.slope() / (PI * maxf(w.aspect(), 1.0))
	var sa := 0.0
	var sz := 0.0
	for s in surfaces:
		if s.kind == "fin":
			continue
		var a := s.slope() * s.area()
		if s.kind == "tail" and s.ac_z() > w.ac_z():
			a *= 0.9 * (1.0 - eps)
		sa += a
		sz += a * s.ac_z()
	# 胴体は中立点を少し前へ動かす
	return sz / maxf(sa, 0.01) - 0.04 * w.mac()


## 重心を原点に: 位置を持つものを全部ずらす
## 主脚を軸に機首を上げて、尾が地面に着く角度 [rad]
func tail_angle() -> float:
	var out := 0.6
	for w in wheels:
		if w.steer:
			continue
		for h in hull:
			if h.z > w.pos.z + 0.1 * length:
				out = minf(out, atan2(h.y - w.pos.y - gear_sink, h.z - w.pos.z))
	return maxf(out, 0.03)


## 着陸の進入の速さ。失速の 1.3 倍に加えて、尾を打たない機首の角度で重さを支えられること。
## 三角翼は、大きな迎角でやっと失速の手前の揚力になるので、失速の速さだけで決めると尾から落ちる
func set_approach() -> void:
	v_approach = 1.3 * stall_flap
	if tail_dragger or wheels.is_empty():
		return
	var w := wing()
	var a := clampf(tail_angle() + 0.02, 0.14, 0.24)
	var cl := w.slope() * (a + w.incidence - w.alpha0) + flap_cl * flap_ratio * Airplane.FLAP_SHIFT
	v_approach = maxf(v_approach, sqrt(2.0 * mass * G / (RHO0 * wing_area() * maxf(cl, 0.15))))


## フロートの浮力の、重さに対する倍率
func float_ratio() -> float:
	return PlaneFloats.capacity(floats) / maxf(mass, 1.0)


func shift(d: Vector3) -> void:
	for s in surfaces:
		s.root += d
		for p: Dictionary in s.panels:
			p.q0 += d
			p.q1 += d
	for e in engines + lifts:
		e.pos += d
	for w in wheels:
		w.pos += d
	for f in floats:
		f.pos += d
	for i in hull.size():
		hull[i] += d
	pilot += d
	model_transform.origin += d


## 数字をそろえる。翼・エンジン・脚の位置が入ったあとに呼ぶ
func finish() -> void:
	if heli:
		_finish_heli()
		return
	var w := wing()
	var S := wing_area()
	var jet := power_kind != Power.PROP
	# 抵抗: 翼の分は短冊が持つので、残りを胴体にまとめる
	if cd_body <= 0.0:
		var total := 0.0185 if jet else (0.024 if retract else 0.030)
		var wings := 0.0
		for s in surfaces:
			wings += s.area() * s.cd0
		cd_body = maxf(total * S * (1.0 + 0.25 * clampf(length / maxf(span, 1.0) - 1.0, 0.0, 2.0)) - wings, 0.004 * S)
	if cd_gear <= 0.0 and retract:
		cd_gear = 0.018 * S
	_size_engines()
	_boost_engines()
	_make_strips()
	_rig()
	if inertia.x <= 0.0:
		inertia = Vector3(mass * pow(0.18 * length, 2.0) * 1.15, mass * pow(0.22 * (length + span) * 0.5, 2.0), mass * pow(0.125 * span, 2.0))
	stall_clean = sqrt(2.0 * mass * G / (RHO0 * S * clean_clmax()))
	stall_flap = sqrt(2.0 * mass * G / (RHO0 * S * (clean_clmax() + flap_cl * flap_ratio * 1.15)))
	v_rotate = 1.12 * lerpf(stall_clean, stall_flap, 0.4)
	set_approach()
	trim0 = trim_for(minf(1.8 * stall_clean, vmax * 0.8))


## ヘリコプター: 速さは、ローターを 20° 前へ倒したときの力と胴体の抵抗がつり合う所。設定の最高速に合わせて抵抗を決める
func _finish_heli() -> void:
	_make_strips()
	if vmax <= 0.0:
		vmax = 70.0
	if cd_body <= 0.0:
		cd_body = mass * G * tan(deg_to_rad(20.0)) / (0.5 * RHO0 * vmax * vmax)
	power_kind = Power.PROP
	power_ratio = 0.0
	for e in engines:
		var A := PI * e.prop_r * e.prop_r
		e.power = 0.8 * sqrt(pow(e.thrust / 0.72, 3.0) / (2.0 * RHO0 * A)) if e.kind == Power.PROP else 0.0
	if inertia.x <= 0.0:
		inertia = Vector3(mass * pow(0.2 * length, 2.0), mass * pow(0.22 * length, 2.0), mass * pow(0.28 * maxf(body_width, body_height), 2.0) * 1.5)
	# 翼で飛ばないので、失速も引き起こしの速さも無い
	stall_clean = 1.0
	stall_flap = 1.0
	v_rotate = 1.0
	v_approach = 1.0
	trim0 = 0.0


## 上向きの推力の合計 [N] (海面、止まっているとき)
func lift_thrust() -> float:
	return lifts.reduce(func(t, e): return t + e.thrust, 0.0)


func clean_clmax() -> float:
	return wing().cl_max * 0.92


## 設定した最高速 [m/s] (0 = 決めていない)
var _want := 0.0
var _drag_tab := PackedFloat32Array()   # 海面での抵抗。0〜_drag_top を 128 に分けた表
var _drag_top := 1.0
## 止まっているときの推力はこの倍 (重さに対して) までにする。これより要る分は速さに応じて足す
const MAX_TW := 3.0


## 最高速に上限は無い。とても速い機体は、最高速での抵抗に見合う推力を初めから出すと加速で手に負えなくなるので、
## 静止の推力はほどほどにして、速くなるほど抵抗の分だけ推力を足す。だから決めた最高速には、海面でも必ず届く
func _boost_engines() -> void:
	var groups_t := {}
	for e in engines:
		e.boost_v = 0.0
		var top := e.group_v if e.group_v > 0.0 else _want
		if not e.fixed and e.thrust * engines.size() > MAX_TW * mass * G:
			e.thrust = MAX_TW * mass * G / engines.size()
		elif top < 340.0:
			continue
		e.boost_v = top
		groups_t[top] = groups_t.get(top, 0.0) + e.thrust
	if groups_t.is_empty():
		return
	if power_kind != Power.PROP and not engines[0].fixed:
		power_ratio = engines.reduce(func(t, e): return t + e.thrust, 0.0) / mass / G
	_drag_top = groups_t.keys().max()
	_drag_tab.resize(129)
	var lo := stall_guess()
	for i in 129:
		_drag_tab[i] = drag_at(maxf(_drag_top * i / 128.0, lo), 0.0)
	for top: float in groups_t:
		var natural := 0.0
		for e in engines:
			if e.boost_v == top:
				e.boost_v = 0.0
				natural += motor_thrust(e, top, 0.0, 1.0)
				e.boost_v = top
		for e in engines:
			if e.boost_v == top:
				e.boost_k = e.thrust / maxf(groups_t[top], 1.0)
				if natural >= drag_at(top, 0.0) * 0.98:
					e.boost_v = 0.0
	if engines.any(func(e): return e.boost_v > 0.0):
		vmax = maxf(vmax, _drag_top)


func _sea_drag(v: float) -> float:
	var x := clampf(v / _drag_top, 0.0, 1.0) * 128.0
	var i := mini(int(x), 127)
	return lerpf(_drag_tab[i], _drag_tab[i + 1], x - i)


func _size_engines() -> void:
	var S := wing_area()
	var ws := mass / S
	var kind := power_kind
	if engines.is_empty():
		var e0 := Motor.new()
		e0.pos = Vector3(0.0, 0.0, -length * 0.45)
		engines.append(e0)
	var n := float(engines.size())
	if engines[0].fixed:
		_fixed_engines()
		return
	_want = vmax
	if kind == Power.PROP:
		var pm := power_ratio * 1000.0
		if pm <= 0.0:
			# 軽飛行機 120 W/kg、単発の戦闘機 300 W/kg、双発・四発の大きな機体 160 W/kg ほど
			pm = clampf(120.0 + (ws - 68.0) * 6.0, 90.0, 160.0 if span > 16.0 else 320.0)
		var P := pm * mass
		if vmax > 0.0:
			P = drag_at(vmax, 0.0) * vmax / 0.8
		else:
			vmax = _solve_vmax(func(v): return P * 0.8 / v)
		power_ratio = P / mass / 1000.0
		for e in engines:
			e.power = P * 0.8 / n
			e.prop_r = maxf(e.prop_r, 0.25)
			var A := PI * e.prop_r * e.prop_r
			# 運動量理論の静止推力 × 0.72 (実際のプロペラ)
			e.thrust = 0.72 * pow(2.0 * RHO0 * A * pow(P / n, 2.0), 1.0 / 3.0)
	else:
		var tw := power_ratio
		if tw <= 0.0:
			tw = 0.29 if span > 24.0 else (0.38 if span > 14.0 else 0.6)
		var T := tw * mass * G
		if vmax > 0.0:
			# 最高速を決めたら、その速さで釣り合う推力。離陸できる大きさは残す
			T = maxf(drag_at(vmax, 0.0) / (1.0 if kind == Power.ROCKET else ram(vmax / 340.0)), 0.18 * mass * G)
		else:
			vmax = _solve_vmax(func(v): return T * (1.0 if kind == Power.ROCKET else ram(v / 340.0)))
		power_ratio = T / mass / G
		for e in engines:
			e.thrust = T / n


## 推力を部品で決めたエンジン。決めた最高速が出るように、胴体の抵抗のほうを合わせる
func _fixed_engines() -> void:
	var total := 0.0
	for e in engines:
		total += e.thrust * (1.0 + e.ab)
		var A := PI * e.prop_r * e.prop_r
		e.power = 0.8 * sqrt(pow(e.thrust / 0.72, 3.0) / (2.0 * RHO0 * A)) if e.kind == Power.PROP else 0.0
	var want := vmax
	_want = want
	if want > 0.0 and total > 0.0:
		# 速い機体の最高速は空の高い所で出すもの: 動圧 18 kPa になる高さで合わせる
		var h := 0.0
		while h < 24000.0 and 0.5 * Airplane.density(h) * want * want > 18000.0:
			h += 250.0
		var t := 0.0
		for e in engines:
			t += motor_thrust(e, want, h, 1.0) * maxf(e.dir.dot(Vector3.FORWARD), 0.0)
		var q := 0.5 * Airplane.density(h) * want * want
		cd_body = clampf(cd_body + (t - drag_at(want, h)) / q, 0.35 * cd_body, 4.0 * cd_body)
	vmax = _solve_vmax(func(v):
		var t := 0.0
		for e in engines:
			t += motor_thrust(e, v, 0.0, 1.0) * maxf(e.dir.dot(Vector3.FORWARD), 0.0)
		return t)
	power_ratio = total / mass / G
	if power_kind == Power.PROP:
		power_ratio = 0.0
		for e in engines:
			power_ratio += e.power / 0.8 / mass / 1000.0


## エンジン 1 発の推力 [N]。v: 前へ進む速さ、h: 高さ、lever: 出力 (0〜1、アフターバーナーだけに使う)
func motor_thrust(e: Motor, v: float, h: float, lever := 0.0) -> float:
	var s := Airplane.density(h) / RHO0
	var kind := e.kind if e.kind >= 0 else int(power_kind)
	var t := e.thrust
	if kind == Power.PROP:
		var t0 := e.thrust * pow(s, 0.67)
		# 馬力 ÷ 速さと、静止推力をなめらかにつなぐ
		var pv := e.power * s / maxf(v, 0.1)
		t = t0 * pv / pow(pow(t0, 4.0) + pow(pv, 4.0), 0.25)
	elif kind == Power.JET:
		t *= pow(s, 0.8) * ram(v / Airplane.sound(h)) * (1.0 + e.ab * clampf((lever - 0.9) * 10.0, 0.0, 1.0))
	if e.boost_v > 0.0:
		var x := minf(v / e.boost_v, 1.0)
		t = maxf(t, t * (1.0 - x * x) + _sea_drag(minf(v, e.boost_v)) * 1.05 * e.boost_k * s)
		if e.group_v > 0.0:
			t *= clampf((1.08 * e.group_v - v) / (0.08 * e.group_v), 0.0, 1.0)
	elif e.group_v > 0.0:
		t *= clampf((1.08 * e.group_v - v) / (0.16 * e.group_v), 0.0, 1.0)
	return t


## ジェットの推力の、速さ (マッハ数) による変わり方
func ram(m: float) -> float:
	return maxf(1.0 - 0.55 * m + 0.45 * m * m, 0.6) if m < 1.6 else 1.27


## 動かしているグループだけで出せる最高速 [m/s] (海面)
func vmax_with(on: Array) -> float:
	return _solve_vmax(func(v): return engines.reduce(func(t, e): return t + (motor_thrust(e, v, 0.0, 1.0) if on[e.group] else 0.0), 0.0))


func _solve_vmax(thrust: Callable) -> float:
	var v := stall_guess() * 1.2
	while v < 1.0e5 and float(thrust.call(v)) > drag_at(v, 0.0):
		v += maxf(1.0, 0.002 * v)
	return v


func stall_guess() -> float:
	return sqrt(2.0 * mass * G / (RHO0 * wing_area() * clean_clmax()))


## 水平に飛ぶときの抵抗 [N] (高さ h の空気)
func drag_at(v: float, h: float) -> float:
	var rho := Airplane.density(h)
	var S := wing_area()
	var q := 0.5 * rho * v * v
	var cl := mass * G / (q * S)
	var w := wing()
	var cd := cl * cl / (PI * maxf(w.aspect(), 0.8) * 0.8) + wave_drag(v / Airplane.sound(h))
	var f := cd_body
	for s in surfaces:
		f += s.area() * s.cd0
	return q * (cd * S + f)


## 音速に近づくと増える抵抗 (翼の面積に対する係数)。後退角が大きいほど遅れて始まり、小さい
func wave_drag(m: float) -> float:
	var w := wing()
	var c := cos(atan(w.sweep / maxf(w.half, 0.1)))
	var slim := clampf(length / maxf(body_width, 0.3) / 12.0, 0.6, 1.4)
	var mc := clampf(0.74 / pow(c, 0.6), 0.7, 0.95)
	if m <= mc:
		return 0.0
	var peak := 0.035 * c / slim
	var x := (m - mc) / 0.22
	if m < 1.1:
		return peak * minf(x * x, 1.0)
	return peak / sqrt(maxf(m * m - 0.21, 1.0))


func _make_strips() -> void:
	strips.clear()
	var w := wing()
	var has_tail := tail() != null
	for s in surfaces:
		var n := 6 if s.kind == "wing" else (2 if s.kind == "tail" else 3)
		var ar := s.aspect()
		var a := s.slope()
		var k := 1.0 / (PI * maxf(ar, 0.8) * 0.8)
		var behind := s != w and s.ac_z() > w.ac_z() + 0.3 * w.mac()
		if not s.panels.is_empty():
			_panel_strips(s, a, k, behind, has_tail)
			continue
		for side in ([0.0] if s.kind == "fin" else [1.0, -1.0]):
			var sp := Vector3.UP if s.kind == "fin" else Vector3(side * cos(s.dihedral), sin(s.dihedral), 0.0)
			for i in n:
				var f0 := float(i) / n
				var f1 := float(i + 1) / n
				var f := (f0 + f1) * 0.5
				var c := lerpf(s.c0, s.c1, f)
				var st := Strip.new()
				var r := s.root
				if side < 0.0:
					r.x = -r.x
				st.pos = r + sp * (s.half * f) + Vector3(0.0, 0.0, s.sweep * f)
				st.span = sp
				var inc := s.incidence - s.twist * f
				st.fwd = Vector3(0.0, sin(inc), -cos(inc)) if s.kind != "fin" else Vector3.FORWARD
				if s.kind == "fin":
					st.nrm = Vector3.RIGHT
				else:
					st.nrm = Vector3(-side * sin(s.dihedral), cos(s.dihedral), 0.0)
					st.nrm = (st.nrm - st.fwd * st.nrm.dot(st.fwd)).normalized()
				st.area = c * s.half / n
				st.chord = c
				st.slope = a
				st.alpha0 = s.alpha0
				st.cl_max = s.cl_max * (1.0 if s.kind != "wing" else 1.0 - 0.06 * f)
				st.k = k
				st.cd0 = s.cd0
				st.cos_sweep = cos(atan(s.sweep / maxf(s.half, 0.1)))
				st.tail = behind
				st.main = s.kind == "wing"
				match s.kind:
					"wing":
						if f0 >= 0.55:
							st.ail = -side * 0.42
						if f1 <= flap_ratio + 0.05:
							st.flap = 1.0
						if not has_tail:
							# 尾翼の無い機体 (デルタ翼など): 後ろの方の翼の舵が昇降舵を兼ねる (エレボン)
							st.ele = -0.38
							st.flap = 0.0
					"tail":
						st.ele = -0.55 if behind else 0.55
						if behind:
							st.wash = 1.0
					"fin":
						st.rud = -0.5 * s.rud_k
				strips.append(st)


## 部品で決めた翼の板を短冊に。舵の効きは、板のうち舵が覆う範囲から
func _panel_strips(s: Surface, slope: float, k: float, behind: bool, has_tail: bool) -> void:
	for p: Dictionary in s.panels:
		var d: Vector3 = p.q1 - p.q0
		var flat := Vector3(d.x, d.y, 0.0)
		var ln := flat.length()
		var sp := flat / maxf(ln, 1.0e-6)
		var n := clampi(ceili(6.0 * ln / maxf(s.half, 0.1)), 2, 6) if s.kind == "wing" else 2
		for i in n:
			var f0 := float(i) / n
			var f1 := float(i + 1) / n
			var f := (f0 + f1) * 0.5
			var st := Strip.new()
			st.pos = p.q0 + d * f
			st.span = sp
			var side := signf(st.pos.x) if absf(st.pos.x) > 0.02 * s.half else 0.0
			var out := clampf(absf(st.pos.x) / maxf(s.half, 0.1), 0.0, 1.0)
			var inc := s.incidence - s.twist * out
			st.fwd = Vector3(0.0, sin(inc), -cos(inc))
			st.nrm = Vector3(-sp.y, sp.x, 0.0)
			if st.nrm.y < 0.0:
				st.nrm = -st.nrm
			st.nrm = (st.nrm - st.fwd * st.nrm.dot(st.fwd)).normalized()
			var c := lerpf(p.c0, p.c1, f)
			st.area = c * ln / n
			st.chord = c
			st.slope = slope
			st.alpha0 = s.alpha0
			st.cl_max = s.cl_max * (1.0 if s.kind != "wing" else 1.0 - 0.06 * out)
			st.k = k
			st.cd0 = s.cd0
			st.cos_sweep = cos(atan(s.sweep / maxf(s.half, 0.1)))
			st.tail = behind
			st.main = s.kind == "wing"
			if s.kind == "tail" and behind:
				st.wash = 1.0
			for dv: Array in p.dev:
				var cover := maxf(minf(f1, dv[2]) - maxf(f0, dv[1]), 0.0) * n
				match String(dv[0]):
					"aileron":
						st.ail += -side * cover * dv[3] / Airplane.AIL_MAX
					"elevator":
						st.ele += (-1.0 if behind or st.main else 1.0) * cover * dv[3] / Airplane.ELE_MAX
					"flap":
						st.flap = minf(st.flap + cover * dv[3], 1.6)
			st.ail = clampf(st.ail, -0.9, 0.9)
			st.ele = clampf(st.ele, -0.9, 0.9)
			if not s.custom and st.main:
				if f0 >= 0.55:
					st.ail = -side * 0.42
				if f1 <= 0.6 and has_tail:
					st.flap = 1.0
			strips.append(st)


## 主翼の取付角 = 巡航で胴体が水平になる角、尾翼の取付角 = 巡航で昇降舵 0 で釣り合う角
func _rig() -> void:
	if not auto_rig:
		return
	var v := maxf(0.65 * vmax if power_kind == Power.PROP else 0.55 * vmax, 1.5 * stall_guess())
	var cl := 2.0 * mass * G / (RHO0 * v * v * wing_area())
	var w := wing()
	for s in surfaces:
		if s.kind == "wing":
			s.incidence = clampf(cl / w.slope() + w.alpha0, 0.0, deg_to_rad(4.0))
	var t := tail()
	if t == null:
		_make_strips()
		return
	var lo := deg_to_rad(-9.0)
	var hi := deg_to_rad(6.0)
	var a := cl / w.slope() + w.alpha0 - w.incidence
	var sgn := 1.0 if t.ac_z() > w.ac_z() else -1.0
	for i in 16:
		t.incidence = (lo + hi) * 0.5
		_make_strips()
		if _pitch_moment(a, 0.0) * sgn > 0.0:
			lo = t.incidence
		else:
			hi = t.incidence


## 水平に速さ v で飛ぶときの釣り合いの昇降舵 (-1〜1)。主翼の取付角の影響も含めて、モーメントが 0 になる所を探す
func trim_for(v: float) -> float:
	var S := wing_area()
	var cl := clampf(2.0 * mass * G / (RHO0 * v * v * S), 0.1, 1.2)
	var w := wing()
	var best := 0.0
	var lo := -1.0
	var hi := 1.0
	for i in 24:
		best = (lo + hi) * 0.5
		if _pitch_moment(cl / w.slope() + w.alpha0 - w.incidence, best) > 0.0:
			hi = best
		else:
			lo = best
	return best


## 迎角 a (胴体)、昇降舵 e のピッチのモーメント (上向きが正、比べるだけの値)
func _pitch_moment(a: float, e: float) -> float:
	var w := wing()
	var clw := w.slope() * (a + w.incidence - w.alpha0)
	var eps := 2.0 * clw / (PI * maxf(w.aspect(), 1.0))
	var m := 0.0
	for s in strips:
		if absf(s.nrm.x) > 0.8:
			continue
		var al := a + asin(clampf(s.fwd.y, -1.0, 1.0)) - s.alpha0 - (eps * 0.9 if s.wash > 0.0 else 0.0) + s.ele * e * Airplane.ELE_MAX
		var l := s.slope * al * s.area
		var arm := -s.pos.z
		if s.ele != 0.0 and s.main:
			# エレボンで増えた揚力は翼の後ろの方にかかる
			var le := s.slope * s.ele * e * Airplane.ELE_MAX * s.area
			m += le * -(0.3 * s.chord)
		m += l * arm
	return m


func describe() -> String:
	if rocket:
		return rocket.describe()
	var kn := 1.943844
	if heli:
		var h := PackedStringArray(["全長 %.1f m　ローターの直径 %.1f m" % [length, rotor_r * 2.0], "重さ %.2f t　ローターの推力は重さの %.2f 倍" % [mass / 1000.0, lift_thrust() / mass / G],
			"最高速 %.0f ノット" % (vmax * kn)])
		for n in notes:
			h.append("・" + n)
		return "\n".join(h)
	var w := wing()
	var l := PackedStringArray([
		"全長 %.1f m　翼幅 %.1f m　翼の面積 %.1f m²　縦横比 %.1f" % [length, span, wing_area(), w.aspect()],
		"重さ %.2f t　翼面荷重 %.0f kg/m²" % [mass / 1000.0, wing_loading()],
		("プロペラ %d 発、合わせて %.0f kW" % [engines.size(), power_ratio * mass]) if power_kind == Power.PROP
			else ("%s %d 発、推力 %.0f kN（推力重量比 %.2f）" % ["ジェット" if power_kind == Power.JET else "ロケット", engines.size(), power_ratio * mass * G / 1000.0, power_ratio]),
		"最高速（低空）%.0f ノット" % (vmax * kn),
		"失速 %.0f ノット（フラップ全開 %.0f）　引き起こし %.0f　着陸の進入 %.0f ノット" % [stall_clean * kn, stall_flap * kn, v_rotate * kn, v_approach * kn],
	])
	if not lifts.is_empty():
		l.append("上向きの推力は重さの %.2f 倍%s" % [lift_thrust() / mass / G, "（垂直に離着陸できます）" if lift_thrust() > 1.05 * mass * G else "（足りないので、垂直には浮けません）"])
	if not floats.is_empty():
		l.append("水に浮けます（フロート・艇体 %d、全部沈めたときの浮力は重さの %.1f 倍）%s" % [floats.size(), float_ratio(), "　陸の滑走路でも離着陸できます" if not wheels.is_empty() else "　車輪が無いので、水面から飛びます"])
	for n in notes:
		l.append("・" + n)
	return "\n".join(l)
