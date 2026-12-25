class_name Submarine
extends RefCounted
## 潜水艦: バラストタンク・潜舵・横舵 (横舵) による潜航と浮上。Ship.sub が持ち、Ship が毎ステップ呼ぶ。
##
## - 浮力は船体の三角形の静水圧のまま。メインタンクに入れた海水の重さを下向きの力で足す。
##   タンクの容量 = 甲板まで全部沈めたときの容積 - 水上での容積 (予備浮力)。満水で重さと浮力がつり合う。
## - 船体が波の届く高さより下にある間 (deep) は、三角形ごとの計算をやめて潜水艦の運動方程式の形で計算する:
##   一定の浮力 ρgV、体の軸に対する迎角・縦揺れの流体力 (微係数は DARPA SUBOFF 模型の値を基に、安定する
##   艦尾の舵の大きさにしたもの)、上下の横流れ抵抗、付加質量、深さとともに弱まる波の力。
## - 深さは「水上に浮いているときの喫水線が、静かな水面から何 m 下か」(水上 = 0)。

const RHO := 1025.0
const G := 9.81
const MAX_PLANE := deg_to_rad(25.0)
## 潜舵・横舵が動く速さ [rad/s]
const PLANE_RATE := deg_to_rad(7.0)
## メインタンクが満水になる時間・ふつうの排水・緊急排水にかかる時間 [s] (水面近くで)
const FLOOD_T := 40.0
const BLOW_T := 50.0
const EMERGENCY_T := 9.0
## 微調整 (釣り合い) タンク: 重さに対する割合の上限と、動かす速さ [1/s]
const TRIM_MAX := 0.015
const TRIM_RATE := 0.0015
## 海底との間に残す距離 [m]
const BOTTOM_GAP := 6.0
## 流体力の微係数 (½ρL² で割ったもの)
const Z_W := 0.0139
const M_W := 0.0060
const Z_Q := 0.0075
const M_Q := 0.0055
const Z_STERN := 0.0056
const Z_BOW := 0.0030
const CROSSFLOW_CD := 0.8

enum Mode { SURFACE, DIVE, BLOW }

signal message(text: String)

var on := false
## 安全潜航深度 [m]
var max_depth := 300.0
var mode := Mode.SURFACE
## 命じた深さ [m]
var order := 0.0
## 舵を手で動かす (潜舵・横舵とも manual_plane。正 = 浮き上がる向き、-1〜1)
var manual := false
var manual_plane := 0.0

## 今の状態
var depth := 0.0
var sink_rate := 0.0
var pitch := 0.0
var ballast := 0.0
var trim := 0.0
var bow_plane := 0.0
var stern_plane := 0.0
## 船体全部が波の届く所より下にある
var deep := false
## 海底までの水深 (分からなければ INF)
var bottom := INF

var volume := 0.0         ## 甲板まで沈めた容積 [m³]
var center := Vector3.ZERO
var tank := 0.0           ## メインタンクの容量 [kg]
var _tank_pos := Vector3.ZERO
var _trim_i := 0.0
var _top := 0.0
var _bow_z := -30.0
var _stern_z := 30.0
var _area_ratio := 1.2
var _wl := 0.0
var _dia := 6.0   # 船体の太さ (容積から)
var _wave_v := PackedVector3Array()
var _look_t := 0.0
var _ahead := INF
var _warned := false
var _bottomed := false


## 自動の判定: 潜望鏡・潜舵・発射管などの部品があるか、名前が潜水艦のモデル
static func auto_on(parts: SubParts) -> bool:
	return parts.is_submarine()


func setup(ship: Ship, enabled: bool, depth_limit: float) -> void:
	on = enabled
	max_depth = depth_limit if depth_limit > 0.0 else 300.0
	if not on:
		reset()
		return
	_wl = ship.design_waterline
	var lo := ship.hull_tris[0]
	var hi := lo
	var wet := 0.0
	var all := 0.0
	for i in range(0, ship.hull_tris.size() - 2, 3):
		var a := ship.hull_tris[i]
		var b := ship.hull_tris[i + 1]
		var c := ship.hull_tris[i + 2]
		var s := 0.5 * (b - a).cross(c - a).length()
		all += s
		if (a.y + b.y + c.y) / 3.0 < _wl:
			wet += s
		for p: Vector3 in [a, b, c]:
			lo = lo.min(p)
			hi = hi.max(p)
	_area_ratio = all / maxf(wet, 1.0e-3)
	_top = hi.y
	_bow_z = lo.z
	_stern_z = hi.z
	var full := HullHydrodynamics.displacement(ship.hull_tris, _top + 0.01)
	var surf := HullHydrodynamics.displacement(ship.hull_tris, _wl)
	volume = full[0]
	center = full[1]
	_dia = sqrt(4.0 * volume / (PI * 0.8 * ship.hull_length))
	tank = maxf(RHO * volume - ship.mass, 0.0)
	# 満水のときに前後につり合う所にタンクの重さを置く
	var dv := maxf(volume - float(surf[0]), 1.0e-3)
	_tank_pos = Vector3(0.0, ship.center_of_mass.y, (volume * center.z - float(surf[0]) * (surf[1] as Vector3).z) / dv)


## 沈んでいるときの復原力のために、重心を浮心より下へ (水上だけの船の推定では上に来ることがある)
func lowered_com(com_y: float, tris: PackedVector3Array, keel: float) -> float:
	var hi := -INF
	for p in tris:
		hi = maxf(hi, p.y)
	var full := HullHydrodynamics.displacement(tris, hi + 0.01)
	return minf(com_y, (full[1] as Vector3).y - maxf(0.25, 0.04 * keel))


## すぐ水上の状態に戻す
func reset() -> void:
	mode = Mode.SURFACE
	order = 0.0
	ballast = 0.0
	trim = 0.0
	_trim_i = 0.0
	bow_plane = 0.0
	stern_plane = 0.0
	deep = false
	depth = 0.0
	sink_rate = 0.0
	_wave_v.clear()


func diving() -> bool:
	return on and mode == Mode.DIVE


## 甲板まで水の下にあるか (航跡・煙・ほかの船との衝突を止める)
func under() -> bool:
	return on and depth > _top - _wl + 0.5


## 全速・宙づりの深さの指示。水上なら潜り始める
func set_order(d: float) -> void:
	if not on:
		return
	order = clampf(d, 0.0, max_depth)
	if order < 0.5:
		surface()
		return
	if mode != Mode.DIVE:
		mode = Mode.DIVE
		message.emit("ベント開け。%.0f m へ潜航します" % order)


func surface() -> void:
	if mode == Mode.SURFACE and ballast <= 0.0:
		return
	mode = Mode.SURFACE
	order = 0.0
	message.emit("メインタンク ブロー。浮上します")


func emergency_blow() -> void:
	if not on or (ballast <= 0.0 and depth < 1.0):
		return
	mode = Mode.BLOW
	order = 0.0
	manual = false
	message.emit("緊急浮上！ メインタンク全ブロー")


## 毎ステップ、力を計算する前に: 状態を測り、タンクと舵を動かす
func update(ship: Ship, delta: float) -> void:
	var xf := ship.global_transform
	depth = -(xf * Vector3(0.0, _wl, 0.0)).y
	sink_rate = -ship.linear_velocity.y
	pitch = asin(clampf(-xf.basis.z.normalized().y, -1.0, 1.0))
	var top_y := maxf((xf * Vector3(0, _top, _bow_z)).y, (xf * Vector3(0, _top, _stern_z)).y)
	var wave := ship.ocean.max_height()
	deep = top_y < -(wave + (0.1 if deep else 0.4))
	_look(ship, xf, delta)

	# メインタンク。深いほど水圧に逆らって空気を送るので排水が遅い
	var slow := 1.0 + maxf(depth, 0.0) / 100.0
	match mode:
		Mode.DIVE:
			ballast = move_toward(ballast, 1.0, delta / FLOOD_T)
		Mode.SURFACE:
			ballast = move_toward(ballast, 0.0, delta / (BLOW_T * slow))
		Mode.BLOW:
			ballast = move_toward(ballast, 0.0, delta / (EMERGENCY_T * slow))
	if mode == Mode.BLOW and ballast <= 0.0 and depth < 1.0:
		mode = Mode.SURFACE
		message.emit("浮上しました")

	# 目標の深さ → 沈む速さ → 艦の傾き・潜舵・釣り合いタンク
	var u := ship.linear_velocity.dot(-xf.basis.z)
	var au := absf(u)
	var target := 0.0
	if mode == Mode.DIVE:
		target = order
		if is_finite(bottom):
			target = minf(target, maxf(minf(bottom, _ahead) - (ship.hull_depth + _wl) - BOTTOM_GAP, 0.0))
	var err := target - depth
	var vmax := 0.35 + minf(0.17 * au, 3.0)
	var want := clampf(0.06 * err, -vmax, vmax)
	var steer := smoothstep(0.8, 2.0, au)
	var th := -asin(clampf(want / maxf(au, 2.0), -0.3, 0.3)) * steer
	if mode != Mode.DIVE:
		# 浮上: 艦首を上げて速く (緊急ならもっと急に)。潜舵は上げ舵いっぱい
		want = -INF
		th = deg_to_rad(20.0 if mode == Mode.BLOW else 6.0) * steer if depth > 3.0 else 0.0
	var q := ship.angular_velocity.dot(xf.basis.x)
	var sp := clampf(2.0 * (th - pitch) - 1.2 * ship.hull_length / maxf(au, 1.0) * q, -MAX_PLANE, MAX_PLANE)
	var bp := MAX_PLANE if want == -INF else clampf(1.5 * (sink_rate - want) / maxf(au, 1.0), -MAX_PLANE, MAX_PLANE)
	if manual:
		sp = manual_plane * MAX_PLANE
		bp = sp
	elif depth < 1.0 and mode != Mode.DIVE:
		sp = 0.0
		bp = 0.0
	# 後進では舵の効きが逆になる
	if u < -0.3 and not manual:
		sp = -sp
		bp = -bp
	stern_plane = move_toward(stern_plane, sp, PLANE_RATE * delta)
	bow_plane = move_toward(bow_plane, bp, PLANE_RATE * delta)
	var t_want := 0.0
	if mode == Mode.DIVE and ballast > 0.95 and not manual:
		var e := want - sink_rate
		if absf(_trim_i + 0.0006 * e * delta) < TRIM_MAX:
			_trim_i += 0.0006 * e * delta
		t_want = clampf(0.02 * e + _trim_i, -TRIM_MAX, TRIM_MAX)
	elif manual and mode == Mode.DIVE:
		t_want = _trim_i
	else:
		_trim_i = 0.0
	trim = move_toward(trim, t_want, TRIM_RATE * delta)

	if depth > max_depth + 3.0:
		if not _warned:
			_warned = true
			message.emit("安全潜航深度 %.0f m を超えています！ 船体がきしんでいます" % max_depth)
	elif depth < max_depth:
		_warned = false
	var hit := ship.grounding.aground and depth > 3.0
	if hit and not _bottomed:
		message.emit("海底に触れました")
	_bottomed = hit


## 進む先 (30 秒ほど) の海底の深さを 0.5 秒ごとに調べる
func _look(ship: Ship, xf: Transform3D, delta: float) -> void:
	_look_t -= delta
	if _look_t > 0.0:
		return
	_look_t = 0.5
	bottom = INF
	_ahead = INF
	if ship.waterway:
		bottom = ship.waterway.depth_at(xf.origin)
		_ahead = bottom
	if ship.terrain == null:
		return
	var v := ship.linear_velocity
	for i in 5:
		var h: float = ship.terrain.height_at(xf.origin + Vector3(v.x, 0.0, v.z) * (8.0 * i))
		if is_nan(h) or h > -0.02:
			continue
		_ahead = minf(_ahead, -h)
		if i == 0:
			bottom = minf(bottom, -h)


## タンクの水の重さ [kg]
func water_kg(mass: float) -> float:
	return tank * ballast + trim * mass


## 沈んでいるときの直進の抵抗 [N] (造波抵抗が無く、甲板の上まで濡れる)
func resistance(res: HullResistance, u: float) -> float:
	return res.friction(absf(u)) * _area_ratio * 1.1


## 潜舵・横舵とタンクの水による [力, モーメント] (世界座標、重心まわり)
func control_forces(ship: Ship, xf: Transform3D, com: Vector3) -> Array:
	var up := Vector3(0.0, -water_kg(ship.mass) * G, 0.0)
	var f := up
	var t := (xf * _tank_pos - com).cross(up)
	var fw := -xf.basis.z.normalized()
	if mode == Mode.BLOW and depth > 2.0:
		# 緊急浮上では艦首のタンクから先に吹くので、艦首が上がる
		t += fw.cross(Vector3.UP).normalized() * (tank * (1.0 - ballast) * G * 0.03 * ship.hull_length)
	var u := ship.linear_velocity.dot(fw)
	var k := 0.5 * RHO * ship.hull_length * ship.hull_length * _scale(ship) * u * absf(u)
	var pup := _pitch_up(fw)
	# 横舵: 正 (艦首を上げる向き) では艦尾を下へ押す。潜舵: 正では艦首を上へ押す
	var wet_s := clampf(1.0 - (xf * Vector3(0, _wl - 0.4 * (_top - _wl) - 1.0, _stern_z)).y, 0.0, 1.0)
	var wet_b := clampf(1.0 - (xf * Vector3(0, _wl, 0.75 * _bow_z)).y, 0.0, 1.0)
	var fs := -pup * (k * Z_STERN * stern_plane * wet_s)
	var fb := pup * (k * Z_BOW * bow_plane * wet_b)
	f += fs + fb
	t += (xf * Vector3(0, 0, 0.9 * _stern_z) - com).cross(fs) + (xf * Vector3(0, 0, 0.75 * _bow_z) - com).cross(fb)
	return [f, t]


## 微係数は細長比 8.6 の模型の値なので、太さ (排水容積 / L³) に比例させる
func _scale(ship: Ship) -> float:
	return volume / pow(ship.hull_length, 3.0) / 0.0091


static func _pitch_up(fw: Vector3) -> Vector3:
	var right := fw.cross(Vector3.UP).normalized()
	return right.cross(fw).normalized()


## 波の届かない深さでの、船体の [力, モーメント] (世界座標、重心まわり)。浮力・上下と縦揺れの流体力・波の力
func hull_forces(ship: Ship, xf: Transform3D, com: Vector3, delta: float) -> Array:
	var L := ship.hull_length
	var fw := -xf.basis.z.normalized()
	var pup := _pitch_up(fw)
	var right := fw.cross(pup)
	var cb := xf * center
	var f := Vector3.UP * (RHO * G * volume)
	var t := (cb - com).cross(f)

	# 波の水の動き (深いほど小さい): 船首・中央・船尾の水の加速度
	var vs := PackedVector3Array()
	for z: float in [0.35 * L, 0.0, -0.35 * L]:
		vs.append(ship.ocean.water_velocity_at(cb + fw * z))
	if _wave_v.size() == 3 and delta > 0.0:
		var m := RHO * volume
		var a0 := ((vs[0] - _wave_v[0]) / delta).limit_length(3.0)
		var a1 := ((vs[1] - _wave_v[1]) / delta).limit_length(3.0)
		var a2 := ((vs[2] - _wave_v[2]) / delta).limit_length(3.0)
		var mean := (a0 + a1 + a2) / 3.0
		f += Vector3(mean.x, 2.0 * mean.y, mean.z) * m
		t += right * ((a0.y - a2.y) * m * L / 7.0)
	_wave_v = vs

	var v := ship.linear_velocity - vs[1]
	var u := v.dot(fw)
	var w := v.dot(pup)                          # 体の上向き
	var q := ship.angular_velocity.dot(right)    # 正 = 艦首が上がる
	var k := 0.5 * RHO * L * L * _scale(ship)
	var lift := -k * Z_W * absf(u) * w + k * Z_Q * L * u * q
	lift -= 0.5 * RHO * CROSSFLOW_CD * L * _dia * absf(w) * w
	var mom := -k * L * M_W * u * w - k * L * L * M_Q * absf(u) * q
	mom -= 0.5 * RHO * CROSSFLOW_CD * _dia * pow(L, 4.0) / 32.0 * absf(q) * q
	f += pup * lift
	t += right * mom
	# 横揺れの減衰 (司令塔やひれが水をかく): 臨界減衰の 15 %
	var p := ship.angular_velocity.dot(fw)
	var bg := maxf(center.y - ship.center_of_mass.y, 0.05)
	t -= fw * (p * 2.0 * 0.15 * sqrt(RHO * G * volume * bg * ship.inertia.z))
	return [f, t]


## 上下・縦揺れの付加質量を入れる: 剛体 (質量 m) に加える力へ書き換える
func with_added_mass(ship: Ship, f_up: float, torque: Vector3, right: Vector3) -> Array:
	var m := ship.mass
	var net := f_up - m * G
	var total := m + water_kg(m) + 0.9 * RHO * volume
	var tp := torque.dot(right)
	return [m * G + net * m / total, torque - right * tp * 0.4]
