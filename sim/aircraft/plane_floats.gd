class_name PlaneFloats
extends RefCounted
## 水上機のフロートと飛行艇の艇体が、水から受ける力。
## 艇底を前後の断面 (ステーション) に分けて、断面ごとに出す:
## - 浮力: V 字の断面が沈んだ面積。止まっている間はこれで浮く
## - 滑走の力: 艇底が水を下へ押しのける運動量 (Wagner・Zarnick の付加質量の式)。速くなると浮力に代わって機体を持ち上げる。
##   着水の衝撃・ポーポイズ・機首の上げすぎでかかる抵抗も、同じ式から出てくる
## - ステップ (底の段): 速くなると段の後ろは水が離れて乾き、抵抗が減って、機首を上げられる
## - 抵抗: 摩擦、波 (滑走に移る前の「こぶ」)、横滑り。水上舵は船尾が水に浸かっている間だけ効く
## 式の係数は Savitsky の滑走板の実験式と合う大きさ (tests: test_seaplane)。

const RHO := 1025.0
const G := 9.80665
const FORE := 7
const AFT := 5
const CF := 0.0032            # 摩擦係数 (水に触れている面積に対して)


class Station:
	var p := Vector3.ZERO     # 竜骨 (いちばん低い線) の点
	var t := Vector3.FORWARD  # 竜骨に沿った前向き
	var n := Vector3.UP       # 竜骨に垂直な上向き
	var b := 0.5              # 半幅
	var tan_b := 0.4          # 艇底の傾き (デッドライズ) の正接
	var ka := 0.6
	var ds := 0.5
	var depth := 0.5
	var fore := true
	var u := 0.0              # 船首 0 → 船尾 1


var spec: AircraftSpec
var list: Array = []          # フロートごとの [Floater, [Station]]
## 重さのうち水が支えている割合、水に対する前向きの速さ [m/s]
var share := 0.0
var speed := 0.0
## 衝撃 (水の力 ÷ 重さ、ならした値) と、前へ突っ込んで沈んだ深さの割合
var shock := 0.0
var dive := 0.0
## フロートごとの、ステップの所で水に浸かっている深さ [m] (しぶき用)
var wet := PackedFloat32Array()
var _h := PackedFloat32Array()      # 水面の高さ: フロートごとに 船首・ステップ・船尾
var _rate := PackedFloat32Array()
var _v: Array[Vector3] = []


func _init(s: AircraftSpec) -> void:
	spec = s
	for f in s.floats:
		list.append([f, stations(f)])
	_h.resize(list.size() * 3)
	_h.fill(-1.0e9)
	_rate.resize(_h.size())
	wet.resize(list.size())
	_v.resize(list.size())
	_v.fill(Vector3.ZERO)


## フロート 1 本を断面に分ける (船首から船尾へ)
static func stations(f: AircraftSpec.Floater) -> Array[Station]:
	var out: Array[Station] = []
	var line := func(z: float) -> float:      # 竜骨の高さ。z: ステップから後ろへ [m]
		if z <= 0.0:
			return f.rise * pow(maxf((-z / maxf(f.bow, 0.01) - 0.4) / 0.6, 0.0), 2.2)
		return f.step + tan(f.after) * z
	for i in FORE + AFT:
		var s := Station.new()
		s.fore = i < FORE
		var q := (i + 0.5) / FORE if s.fore else (i - FORE + 0.5) / AFT
		var ln := f.bow if s.fore else f.aft
		var z := -ln * (1.0 - q) if s.fore else ln * q
		s.ds = ln / (FORE if s.fore else AFT)
		var y: float = line.call(z)
		var sl: float = (line.call(z + 0.01) - line.call(z - 0.01)) / 0.02
		s.p = f.pos + Vector3(0.0, y, z)
		s.t = Vector3(0.0, -sl, -1.0).normalized()
		s.n = Vector3(0.0, 1.0, -sl).normalized()
		var a := f.deadrise
		if s.fore:
			var k := maxf((1.0 - q) / 0.5 - 1.0, 0.0)      # 船首の側の半分で細く、V を深く
			s.b = 0.5 * f.beam * (1.0 - 0.8 * k * k)
			a += deg_to_rad(18.0) * k * k
		else:
			s.b = 0.5 * f.beam * lerpf(1.0, 0.35, q)
		s.tan_b = tan(a)
		s.ka = clampf(1.0 - 1.15 * a, 0.15, 1.0)
		s.depth = maxf(f.depth - y, 0.05)
		s.u = (f.bow + z) / maxf(f.bow + f.aft, 0.01)
		out.append(s)
	return out


## 断面が d [m] 沈んだときの面積 [m²]
static func section(s: Station, d: float) -> float:
	d = minf(d, s.depth)
	var c := d / s.tan_b
	return c * d if c <= s.b else s.b * (2.0 * d - s.b * s.tan_b)


## 全部沈めたときの浮力 [kg]
static func capacity(fs: Array) -> float:
	var m := 0.0
	for f: AircraftSpec.Floater in fs:
		for s in stations(f):
			m += section(s, s.depth) * s.ds * RHO
	return m


## 静かな水に浮いたときの [竜骨の点 (重心) の高さ, 機首の角度]。重さと前後のつり合いから
func rest() -> Vector2:
	var y := 0.0
	var th := 0.0
	var W := spec.mass
	for it in 200:
		var m := 0.0
		var mz := 0.0
		var aw := 0.0
		var iw := 0.0
		for l: Array in list:
			for s: Station in l[1]:
				var py := y + s.p.y * cos(th) - s.p.z * sin(th)
				var pz := s.p.z * cos(th) + s.p.y * sin(th)
				var d := -py
				if d <= 0.0:
					continue
				var k := section(s, d) * s.ds * RHO
				var a := 2.0 * minf(d / s.tan_b, s.b) * s.ds * RHO * (1.0 if d < s.depth else 0.05)
				m += k
				mz += k * pz
				aw += a
				iw += a * pz * pz
		if aw <= 0.0:
			y -= 0.05
			continue
		y += clampf((m - W) / aw * 0.5, -0.2, 0.2)
		th += clampf(-mz / maxf(iw, 1.0) * 0.5, -0.02, 0.02)
		th = clampf(th, -0.3, 0.3)
	return Vector2(y, th)


## 水面の高さを調べ直す (1 刻みに 1 回)。間は、変わる速さで補う
func sample(a: Airplane, dt: float) -> void:
	var xf := a.global_transform
	for i in list.size():
		var f: AircraftSpec.Floater = list[i][0]
		var pts := [f.pos + Vector3(0.0, 0.0, -f.bow), f.pos, f.pos + Vector3(0.0, 0.0, f.aft)]
		for k in 3:
			var p: Vector3 = xf * pts[k]
			var sf := a._surface(p + Vector3(0.0, 1.0, 0.0))
			var h: float = sf[0] if sf[1] == 1 else -1.0e9
			var j := i * 3 + k
			_rate[j] = clampf((h - _h[j]) / dt, -15.0, 15.0) if dt > 0.0 and h > -1.0e8 and _h[j] > -1.0e8 else 0.0
			_h[j] = h
		_v[i] = a.ocean.water_velocity_at(xf * f.pos) if a.ocean and _h[i * 3 + 1] > -1.0e8 and _h[i * 3 + 1] - (xf * f.pos).y > -2.0 else Vector3.ZERO


## 水の力とモーメント (世界の座標、重心まわり)。ahead: sample から進んだ時間
func force(a: Airplane, xf: Transform3D, ahead: float) -> Array:
	var F := Vector3.ZERO
	var M := Vector3.ZERO
	var b := xf.basis
	var W := spec.mass * G
	share = 0.0
	dive = 0.0
	speed = 0.0
	for i in list.size():
		var f: AircraftSpec.Floater = list[i][0]
		var h0 := _h[i * 3] + _rate[i * 3] * ahead
		var h1 := _h[i * 3 + 1] + _rate[i * 3 + 1] * ahead
		var h2 := _h[i * 3 + 2] + _rate[i * 3 + 2] * ahead
		var ks := b * f.pos
		var sy := xf.origin.y + ks.y       # ステップの高さ
		wet[i] = 0.0
		if maxf(h0, maxf(h1, h2)) < minf(sy, minf(xf.origin.y + (b * (f.pos + Vector3(0, f.rise, -f.bow))).y, xf.origin.y + (b * (f.pos + Vector3(0, f.step, f.aft))).y)) - 0.02:
			continue
		var vw := _v[i]
		var vk := a.linear_velocity + a.angular_velocity.cross(ks) - vw
		var fw := Vector3(-b.z.x, 0.0, -b.z.z).normalized()
		var U := vk.dot(fw)
		var cv := absf(U) / sqrt(G * f.beam)
		var vent := smoothstep(1.3, 3.2, cv) * (1.0 if U > 0.0 else 0.0)      # 段の後ろが乾いている割合
		var m0 := 0.0
		var lift := 0.0
		var was := true
		var bow_d := 0.0
		for s: Station in list[i][1]:
			var r := b * s.p
			var hw := lerpf(h0, h1, s.u / f.split()) if s.fore else lerpf(h1, h2, (s.u - f.split()) / maxf(1.0 - f.split(), 0.01))
			if was and not s.fore:
				m0 = 0.0         # ステップで水が離れるので、後ろは数え直し
			was = s.fore
			if not s.fore and vent > 0.0:
				hw = lerpf(hw, minf(hw, sy + 0.06 * (s.p.z - f.pos.z)), vent)
			var d := hw - (xf.origin.y + r.y)
			if d <= 0.0:
				if s.fore:
					m0 = 0.0
				continue
			if s.u < 0.2:
				bow_d = maxf(bow_d, d / s.depth)
			d = minf(d, s.depth * 1.3)
			var v := a.linear_velocity + a.angular_velocity.cross(r) - vw
			var n := b * s.n
			var t := b * s.t
			var A := section(s, d)
			var c := minf(d / s.tan_b, s.b)                    # 静かな水面での半幅
			var cw := minf(1.4 * d / s.tan_b, s.b)             # はね上がった水も入れた半幅
			var into := -v.dot(n)                              # 艇底が水へ押し込む速さ
			var along := v.dot(t)
			var m1 := s.ka * RHO * PI * 0.5 * cw * cw          # 長さ 1 m あたりの付加質量
			var push := 0.0
			if along > 0.0:
				push += maxf(into, 0.0) * along * maxf(m1 - m0, 0.0)
			m0 = maxf(m0, m1) if s.fore else m1
			if v.y < 0.0 and cw < s.b:
				push += maxf(into, 0.0) * 2.0 * m1 / maxf(d, 0.02) * -v.y * s.ds      # 沈み込みで広がる分 (衝撃)
			push += 0.5 * RHO * 0.9 * 2.0 * cw * s.ds * into * absf(into)
			var buoy := RHO * G * A * s.ds
			push += buoy / G * into * 1.3                      # 波を作って逃げる分の減衰
			push = maxf(push, -buoy * 0.8)
			var up := Vector3.UP.lerp(n, vent * 0.9)
			# 横揺れを戻す力: 断面のメタセンターに力をかける
			var arm := minf(0.55 * d + 0.667 * c * c * c / maxf(A, 1.0e-4), 1.2 * f.beam)
			var f1 := up * buoy + n * push
			var side := v.dot(b.x)
			var wa := 2.0 * c * sqrt(1.0 + s.tan_b * s.tan_b) + 2.0 * maxf(d - c * s.tan_b, 0.0)      # 水に触れる長さ
			f1 -= t * (0.5 * RHO * (CF * wa * s.ds) * along * absf(along))
			f1 -= b.x * (RHO * d * s.ds * side * (0.45 * absf(side) + 0.35 * absf(along)))
			F += f1
			M += (r + b.y * arm).cross(f1)
			lift += buoy
			share += maxf(f1.y, 0.0) / W
			if s.fore:
				wet[i] = maxf(wet[i], d)
		dive = maxf(dive, bow_d)
		if lift <= 0.0:
			continue
		speed = maxf(speed, U)
		# 波の抵抗: 滑走に移る手前がいちばん大きい
		var x := log(maxf(cv, 0.05) / 2.4) / 0.55
		var drag := fw * -signf(U) * (lift * 0.13 * exp(-x * x) + 0.5 * RHO * 0.15 * (1.0 - vent) * f.beam * minf(wet[i] * 0.7, f.depth) * U * U)
		F += drag
		M += (ks + b.y * 0.3 * f.depth).cross(drag)
		if f.rudder:
			var rr := b * (f.pos + Vector3(0.0, f.step + tan(f.after) * f.aft - 0.25 * f.beam, f.aft))
			var dep := h2 - (xf.origin.y + rr.y)
			if dep > 0.0:
				var vr := a.linear_velocity + a.angular_velocity.cross(rr) - vw
				var va := vr.dot(fw)
				var ang := clampf(a.pedal + (a.rudder * 0.4 if a.assist or a.cmd_on else 0.0), -1.0, 1.0) * 0.55 * signf(va + 0.01) - atan2(-vr.dot(b.x), maxf(absf(va), 0.5))
				# 正のペダル = 右へ: 船尾を左へ押す
				var fr := b.x * (-0.5 * RHO * f.rudder_area() * minf(dep / (0.25 * f.beam), 1.0) * 2.6 * clampf(ang, -0.45, 0.45) * va * va)
				F += fr
				M += rr.cross(fr)
	if share > 0.0:
		var w := b.inverse() * a.angular_velocity
		M -= b * (w * spec.inertia * 0.5 * minf(share, 1.0))
	shock = lerpf(shock, F.y / W, 0.25)
	return [F, M]


## フロートのいちばん低い点の、重心からの高さ
func lowest(b: Basis) -> float:
	var y := 1.0e9
	for l: Array in list:
		var f: AircraftSpec.Floater = l[0]
		y = minf(y, minf((b * f.pos).y, (b * (f.pos + Vector3(0.0, f.step + tan(f.after) * f.aft, f.aft))).y))
	return y


# ---------------------------------------------------------------- 見た目

## フロートの形を st に描く (機体の座標)。底は V 字、段つき、上は丸い。low: 水に浸かる側の色
static func draw(st: SurfaceTool, f: AircraftSpec.Floater, top: Color, low: Color) -> void:
	var rows := []
	var cut := -1
	var line := stations(f)
	# 船首の先
	rows.append(_ring(f.pos + Vector3(0.0, f.rise * 1.05, -f.bow), 0.04 * f.beam, 0.0, maxf(f.depth - f.rise, 0.2 * f.depth) * 0.55))
	for i in line.size():
		var s := line[i]
		if i == FORE:
			# 段: 前の断面をステップまで延ばし、同じ所から一段高く始める
			var a := line[FORE - 1]
			rows.append(_ring(f.pos, a.b, a.b * a.tan_b, f.depth))
			cut = rows.size()
			rows.append(_ring(f.pos + Vector3(0.0, f.step, 0.0), s.b, s.b * s.tan_b, f.depth - f.step))
		var k := clampf(s.u / 0.25, 0.0, 1.0) if s.fore else 1.0 - 0.25 * (s.u - f.split()) / maxf(1.0 - f.split(), 0.01)
		rows.append(_ring(s.p, s.b, minf(s.b * s.tan_b, s.depth * 0.6), s.depth * lerpf(0.75, 1.0, k)))
	var z := f.pos + Vector3(0.0, f.step + tan(f.after) * f.aft, f.aft)
	rows.append(_ring(z, 0.12 * f.beam, 0.02, maxf(f.depth * 0.75 - (z.y - f.pos.y), 0.1)))
	for i in rows.size() - 1:
		var a: Array = rows[i]
		var b: Array = rows[i + 1]
		for j in a.size():
			var j1 := (j + 1) % a.size()
			AircraftBuilder._quad(st, [a[j], b[j], b[j1], a[j1]], low if j == 0 or j == a.size() - 1 or i == cut - 1 else top)
	for r: Array in [rows[0], rows[-1]]:
		for j in range(1, r.size() - 1):
			AircraftBuilder._tri(st, r[0], r[j], r[j + 1], top)


## 断面の輪: 竜骨、右の角、右の舷、甲板…の順。w: 半幅、v: 竜骨から角までの高さ、h: 竜骨から甲板まで
static func _ring(k: Vector3, w: float, v: float, h: float) -> Array:
	h = maxf(h, v + 0.02)
	var side := lerpf(v, h, 0.6)
	return [k, k + Vector3(w, v, 0), k + Vector3(w, side, 0), k + Vector3(0.6 * w, h * 0.97, 0), k + Vector3(0, h, 0), k + Vector3(-0.6 * w, h * 0.97, 0), k + Vector3(-w, side, 0), k + Vector3(-w, v, 0)]
