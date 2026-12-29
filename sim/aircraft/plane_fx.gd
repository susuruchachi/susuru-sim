class_name PlaneFx
extends Node3D
## 飛行機が空気に残すもの (前のフライトシムと同じ決まり): 高い空の飛行機雲、きつい旋回の翼端の雲、ロケットの煙、
## 接地したタイヤの煙、上向きの噴流が地面・海から巻き上げる煙、音速の近くの雲の円錐と、音速を超えた瞬間の衝撃波の輪、
## ジェットの後ろの陽炎。

signal boom               # 音速を超えた・割った

const POOL: Array[int] = [350, 700, 1200]
const TRAIL_FROM := 7000.0
const TRAIL_FULL := 9500.0
const NO_AIR := 0.004      # これより薄いと、雲も音も煙も生まれない [kg/m³] (地球では高さ 40 km あたり)

var puffs := PlanePuffs.new()
var _cone: MeshInstance3D
var _ring: MeshInstance3D
var _ring_t := 9.0
var _ring_v := Vector3.ZERO
var _haze: Array = []
var _emit: Array = []       # ジェット・プロペラの後ろ (左右の代表) [場所]
var _rockets: Array = []    # [Motor, 半径, 上向きか]
var _left := {}
var _last := {}             # 前のコマで煙を出した場所 (puffs から見た位置)
var _bundles: Array = []    # 近くに並ぶロケットのまとまり [Motor の並び, 真ん中, 太さ]。速いときは 1 本の帯にする
var _jets: Array = []       # 水面に当たる噴流・風 [Motor の並び, 真ん中, 半径, 上向きのエンジンか]
var _size := 10.0
var _was := false
var _tyre := 0.0
var _fast := 0.0
var _mach := 0.0
var _t := 0.0
var _tips := []             # 宇宙船: 薄い所・細い所の先 [[場所, 突き出た長さ]…]
var _seek := []             # それを探す計算の置き場: [] = まだ、[null] = 計算中、[結果]
static var _shell: ArrayMesh


func setup(a: Airplane, quality: int) -> void:
	var s := a.spec
	_size = maxf(maxf(s.length, s.span), 2.0)
	add_child(puffs)
	puffs.setup(POOL[clampi(quality, 0, 2)])
	var side := {}
	for e: AircraftSpec.Motor in s.engines + s.lifts:
		var kind := e.kind if e.kind >= 0 else int(s.power_kind)
		var up := e in s.lifts
		var r := PlaneExtras.nozzle(e.plume_w, e.thrust, _size) * (e.plume_scale if e.plume_w <= 0.0 else 1.0)
		if kind == AircraftSpec.Power.ROCKET:
			_rockets.append([e, r, up])
			_bundle(e, r)
		elif not up:
			var k := signf(snappedf(e.pos.x, 0.1))
			if not side.has(k):
				side[k] = Vector3(e.pos.x, e.pos.y, maxf(e.pos.z, 0.3 * s.length))
			if kind == AircraftSpec.Power.JET and quality > 0:
				_haze.append([e, _haze_cone(e, r)])
	_emit = side.values()
	_group_jets(s)
	_cone = _soft("cone")
	_ring = _soft("ring")
	_ring.top_level = true


## 近くに並ぶ同じ向きのエンジンを、Ocean.DENTS 本までの噴流にまとめる
func _group_jets(s: AircraftSpec) -> void:
	var near := 0.08 * _size
	while true:
		_jets.clear()
		for e: AircraftSpec.Motor in s.engines + s.lifts:
			var kind := e.kind if e.kind >= 0 else int(s.power_kind)
			var up := e in s.lifts
			# プロペラ・ローターの風は、少し離れると円板の 0.7 倍ほどに絞られる
			var r := 0.75 * (s.rotor_r if s.heli and up else e.prop_r) if kind == AircraftSpec.Power.PROP else PlaneExtras.nozzle(e.plume_w, e.thrust, _size)
			var put := false
			for j: Array in _jets:
				if j[3] == up and j[0][0].group == e.group and j[0][0].dir.dot(e.dir) > 0.95 and j[1].distance_to(e.pos) < near:
					j[1] = (j[1] * j[0].size() + e.pos) / (j[0].size() + 1.0)
					j[0].append(e)
					j[2] = sqrt(j[2] * j[2] + r * r)
					put = true
					break
			if not put:
				_jets.append([[e], e.pos, r, up])
		if _jets.size() <= Ocean.DENTS or near > _size:
			return
		near *= 1.5


## 噴流・プロペラの風が海面に当たる所を、海面 (WaterBlast) に知らせる
func _blow(a: Airplane, xf: Transform3D) -> void:
	if a.ocean == null or a.ocean.blast == null or a.wrecked or xf.origin.y > WaterBlast.REACH or not (a.over_water or a.on_water):
		return
	var v := a.linear_velocity - a.wind_at(xf.origin)
	var wet := func(p: Vector3) -> bool:
		var f := a._surface(p)
		return f[1] == 1 and f[0] == a.ocean.height_at(p.x, p.z)
	# 海面すれすれを飛ぶと、翼が押し下げる空気 (重さのぶん) も水面を叩く
	var low := 1.0 - a.agl / (0.5 * a.spec.span)
	if low > 0.0 and not a.on_ground and not a.spec.heli and a.aero_y > 0.0:
		a.ocean.blast.push("%d/w" % get_instance_id(), xf.origin, Vector3.DOWN, minf(a.aero_y, 2.0 * a.spec.mass * Airplane.G) * low * low, 0.4 * a.spec.span, v, wet, false)
	_skim(a, xf, v, wet)
	for i in _jets.size():
		var j: Array = _jets[i]
		if not a.group_on[clampi(j[0][0].group, 0, 4)]:
			continue
		var t := 0.0
		if j[3]:
			if a.lift == null:
				continue
			var all := 0.0
			for e: AircraftSpec.Motor in a.spec.lifts:
				all += e.thrust if a.group_on[clampi(e.group, 0, 4)] else 0.0
			for e: AircraftSpec.Motor in j[0]:
				t += e.thrust
			t *= a.lift.force(a) / maxf(all, 1.0)
		elif not a.reverse:
			for e: AircraftSpec.Motor in j[0]:
				t += a.spec.motor_thrust(e, a.airspeed, xf.origin.y, a.spool) * a.spool
		a.ocean.blast.push("%d/%d" % [get_instance_id(), i], xf * (j[1] as Vector3), -(xf.basis * j[0][0].dir).normalized(), t, j[2], v, wet)


## 海面すれすれを飛ぶ機体のまわりの気流が、水面を叩いて谷を引く
func _skim(a: Airplane, xf: Transform3D, v: Vector3, wet: Callable) -> void:
	if a.on_ground or a.on_water or a.in_water or a.spec.heli:
		return
	var f := Vector3(v.x, 0.0, v.z)
	if f.length() < 15.0:
		return
	f = f.normalized()
	var side := Vector3(-f.z, 0.0, f.x)
	var box := Vector3(a.spec.body_width, a.spec.body_height, a.spec.length)
	var craft := a as Rocket
	if craft:
		# 翼や安定板の分を引いた、おおよその胴体
		var hull: Vector3 = craft.rs.hull.size
		box = Vector3(hull.x * 0.62, hull.y * 0.62, a.spec.length)
	var b := xf.basis
	var size := Vector3.ZERO
	for i in 3:
		size += Vector3(absf(b[i].dot(f)), absf(b[i].dot(side)), absf(b[i].y)) * box[i]
	# ロケットの agl は、横倒しのときの胴体の太さを見ていない
	var low := maxf(a.agl - (0.5 * size.z if craft and not craft is GravityShip else 0.0), 0.0)
	a.ocean.blast.skim("%d/b" % get_instance_id(), Vector3(xf.origin.x, a.ground_h + low, xf.origin.z), size, v, wet)


func _bundle(e: AircraftSpec.Motor, r: float) -> void:
	for it: Array in _bundles:
		var o: AircraftSpec.Motor = it[0][0]
		if o.group == e.group and o.dir.dot(e.dir) > 0.9 and o.pos.distance_to(e.pos) < 0.2 * _size:
			it[0].append(e)
			var c := Vector3.ZERO
			for m in it[0]:
				c += m.pos / it[0].size()
			it[1] = c
			for m in it[0]:
				it[2] = maxf(it[2], 2.0 * c.distance_to(m.pos) + r * 4.0)
			return
	_bundles.append([[e], e.pos, minf(r * 5.0, _size * 0.4)])


## 円錐と輪: ふちで薄くなる白い膜
func _soft(kind: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = shell() if kind == "cone" else _ring_mesh()
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/aircraft/vapor.gdshader")
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF if kind == "ring" else Node.PHYSICS_INTERPOLATION_MODE_INHERIT
	mi.visible = false
	add_child(mi)
	return mi


func _haze_cone(e: AircraftSpec.Motor, r: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = shell()
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/aircraft/heat_haze.gdshader")
	m.render_priority = -2       # 画面の写しには炎も煙も写らない。先に描かないと、写しが炎の真ん中を消して二股に見える
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = Transform3D(Basis.from_scale(Vector3(r * 1.6, r * 1.6, r * 22.0)), e.pos)
	mi.visible = false
	add_child(mi)
	return mi


## 先 (z = 0) の半径 1、後ろ (z = 1) へ広がる筒。UV.y = 前後の位置
static func shell() -> ArrayMesh:
	if _shell == null:
		_shell = _tube([[0.0, 0.0], [0.15, 0.45], [0.4, 0.8], [0.7, 0.95], [1.0, 1.0]])
	return _shell


static func _ring_mesh() -> ArrayMesh:
	return _tube([[0.0, 0.86], [0.02, 0.93], [0.03, 1.0], [0.02, 1.07], [0.0, 1.14]])


static func _tube(rows: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in rows.size() - 1:
		for j in 40:
			for c in [[i, j], [i + 1, j], [i + 1, j + 1], [i, j], [i + 1, j + 1], [i, j + 1]]:
				var d := Vector2.from_angle(TAU * c[1] / 40.0)
				var r: float = rows[c[0]][1]
				st.set_uv(Vector2(c[1] / 40.0, float(c[0]) / (rows.size() - 1)))
				st.set_normal(Vector3(d.x, d.y, 0.0))
				st.add_vertex(Vector3(d.x * r, d.y * r, rows[c[0]][0]))
	return st.commit()


## wet: 空気の湿り 0〜1 (雲・雨が多いほど大きい)
func update(dt: float, a: Airplane, wet: float, at_xf: Variant = null) -> void:
	_t += dt
	puffs.advance(dt)
	var xf: Transform3D = a.get_global_transform_interpolated() if at_xf == null else at_xf
	var b := xf.basis
	var v := a.linear_velocity
	var h := a.alt()
	var go := v.length() * dt
	# 宇宙船はほかの天体も飛ぶ。空気の濃さと音の速さはその天体のもの
	var craft := a as Rocket
	var away := craft != null and Solar.away()
	var rho := Rocket.density(h) if craft else Airplane.density(h)
	var air := rho > NO_AIR
	var mach := a.airspeed / (Rocket.sound(h) if craft else Airplane.sound(h))
	if away:
		wet = 0.0
	# ---- 飛行機雲 ----
	var k := clampf((h - TRAIL_FROM) / (TRAIL_FULL - TRAIL_FROM), 0.0, 1.0) * clampf(0.35 + wet, 0.0, 1.0) * clampf(a.spool * 2.0, 0.0, 1.0)
	if k > 0.02 and not a.wrecked and not away:
		for i in _emit.size():
			_along("t%d" % i, xf * (_emit[i] as Vector3), v, go, dt, 0.25 * a.spec.span, 0.14 * a.spec.span, func(p, age, seg):
				puffs.puff(p, Vector3.ZERO, 0.14 * a.spec.span, 0.9 * a.spec.span, 16.0, Color(1, 1, 1, 0.5 * k), 1.0, 0.0, age, seg))
	# ---- 翼端の雲 ----
	var g := clampf((absf(a.load_factor) - (3.4 - 1.6 * wet)) / 2.5, 0.0, 1.0) * clampf((a.ias - a.spec.stall_clean * 1.1) / 40.0, 0.0, 1.0)
	if g > 0.05 and air and not a.on_ground and not a.spec.heli:
		if a is Rocket:
			_craft_tips(dt, a, xf, v, go, g)
		else:
			var w := a.spec.wing()
			for sx in [-1.0, 1.0]:
				var tip := Vector3(sx * w.half, w.root.y + tan(w.dihedral) * w.half, w.root.z + w.sweep + w.c1 * 0.5)
				_along("w%d" % sx, xf * tip, v, go, dt, 0.035 * a.spec.span, 0.03 * a.spec.span, func(p, age, seg):
					puffs.puff(p, Vector3.ZERO, 0.03 * a.spec.span, 0.09 * a.spec.span, 0.9, Color(1, 1, 1, 0.55 * g), 1.0, 0.0, age, seg))
	_blow(a, xf)
	var sea := a.over_water and a.ocean != null and (xf.origin.y >= 60.0 or a.ground_h == a.ocean.height_at(a.global_position.x, a.global_position.z))
	# ---- ロケットの煙・地面からの巻き上げ ----
	if not air:
		_dust(dt, a, xf)
	for i in _rockets.size() if air else 0:
		var e: AircraftSpec.Motor = _rockets[i][0]
		var out := 0.0 if a.wrecked or not a.group_on[e.group] else (sqrt(a.lift.spool) if _rockets[i][2] and a.lift else a.spool)
		if out < 0.03:
			continue
		var r: float = _rockets[i][1]
		var dir := -(b * e.dir)
		var at := xf * e.pos + dir * r * 6.0
		var from := minf(r * 5.0, _size * 0.4)
		var to := minf(r * 34.0, _size * 2.2)
		var flow := v - dir * from * 6.0      # 煙から見た、噴き出し口の動き
		if go > from * 2.0:
			_last.erase("r%d" % i)
			continue                          # 速いときは下で 1 本の帯に
		_along("r%d" % i, at, flow, flow.length() * dt, dt, from * 0.55, INF, func(p, age, seg):
			var q: Vector3 = p + _rand() * r
			var vel := v * 0.12 + dir * from * 5.0 + a.wind_at(p)
			var gy := a.ground_h
			if p.y + dir.y * from * 3.0 < gy + from:
				# 面に当たって、外へ広がる
				var side := Vector3(randf() - 0.5, 0.0, randf() - 0.5).normalized()
				vel = side * from * randf_range(3.0, 7.0) + a.wind_at(p)
				q.y = gy + from * 0.45
			# 海へ吹きつけている間は、凹みとしぶきが煙に隠れないように薄く
			puffs.puff(q, vel, from, to, randf_range(4.0, 7.0), Color(0.93, 0.94, 0.96, (0.09 if sea and a.agl < _size * 1.5 and dir.y < -0.5 else 0.42) * minf(out * 2.0, 1.0)), 0.9, from * 0.12, age))
	for i in _bundles.size() if air else 0:
		var e: AircraftSpec.Motor = _bundles[i][0][0]
		var from: float = _bundles[i][2]
		var out := 0.0 if a.wrecked or not a.group_on[e.group] else (sqrt(a.lift.spool) if e in a.spec.lifts and a.lift else a.spool)
		var one := minf(PlaneExtras.nozzle(e.plume_w, e.thrust, _size) * (e.plume_scale if e.plume_w <= 0.0 else 1.0) * 5.0, _size * 0.4)
		if out < 0.03 or go <= one * 2.0:
			_last.erase("b%d" % i)
			continue
		_along("b%d" % i, xf * _bundles[i][1] - b * e.dir * (one * 1.2 + from * 0.5), v, go, dt, from, 0.0, func(p, age, seg):
			puffs.puff(p, a.wind_at(p), from, maxf(from * 3.0, minf(from * 7.0, _size * 2.2)), 5.5, Color(0.93, 0.94, 0.96, 0.85 * minf(out * 2.0, 1.0)), 0.9, from * 0.12, age, seg))
	if a.lift and a.lift.share > 0.3 and a.agl < _size * 1.3 and not sea:
		# 上向きの力の吹き下ろし: 砂ぼこりか、湖のしぶき (海のしぶきは WaterBlast)
		var near := (1.0 - a.agl / (_size * 1.3)) * minf(a.lift.share, 1.0)
		_every("dust", dt, 0.05, func():
			var c := Vector2.from_angle(randf() * TAU)
			var out := Vector3(c.x, 0.0, c.y)
			var p := Vector3(xf.origin.x, a.ground_h + 0.3, xf.origin.z) + out * _size * randf_range(0.2, 0.55)
			puffs.puff(p, out * randf_range(7.0, 13.0) + a.wind_at(p) * 0.5, _size * 0.1, _size * 0.45, randf_range(1.2, 2.2), Color(0.9, 0.95, 1.0, 0.3 * near) if a.over_water else Color(0.62, 0.56, 0.47, 0.22 * near), 1.2, 0.5))
	# ---- タイヤの煙 ----
	if a.on_water and a.floats:
		_spray(dt, a, xf)
	if a.on_ground and not a.on_water and not _was and v.length() > 12.0 and _fast > 0.5 and not a.spec.heli:
		_tyre = clampf(v.length() / 70.0, 0.2, 1.0) * 0.8
	_fast = 0.0 if a.on_ground else _fast + dt
	_was = a.on_ground
	if _tyre > 0.0:
		_tyre -= dt
		_every("tyre", dt, 0.03, func():
			for w in a.spec.wheels:
				if not w.steer or w.share > 0.3:
					puffs.puff(xf * w.pos + Vector3(0, 0.3, 0), v * 0.25 + _rand() * 1.5, 0.6, 3.5, 2.2, Color(0.8, 0.8, 0.78, 0.5), 1.4, 1.2))
	_sonic(dt, a, xf, mach if air else 0.0, wet, clampf(rho * 4.0, 0.0, 1.0))
	var eye := get_viewport().get_camera_3d()
	var near := air and eye != null and eye.global_position.distance_to(xf.origin) < _size * 6.0 + 40.0      # 画面の写しを取るので、近くだけ
	for it: Array in _haze:
		var on: bool = near and a.spool > 0.25 and not a.wrecked and not a.reverse and a.group_on[it[0].group]
		it[1].visible = on
		if on:
			it[1].material_override.set_shader_parameter("power", clampf(a.spool, 0.0, 1.0))


## 宇宙船には決まった翼がないので、形から見つけたマストや安定翼の先に雲を引く。見つからなければ出さない
func _craft_tips(dt: float, r: Rocket, xf: Transform3D, v: Vector3, go: float, g: float) -> void:
	if _seek.is_empty():
		var out := [null]
		_seek = out
		var hold := RocketFx.hull(r)
		var n: int = [6, 10, 12][clampi(GraphicsQuality.value("spray"), 0, 2)]
		BgJobs.fire(func(): out[0] = ThinTips.find(DeckMap.join(hold), n))
	if _seek[0] == null:
		return
	_tips = _seek[0]
	for i in _tips.size():
		var w := clampf(_tips[i][1] * 0.05, 0.12, _size * 0.006 + 0.12)
		_along("w%d" % i, xf * (_tips[i][0] as Vector3), v, go, dt, w * 1.2, w, func(p, age, seg):
			puffs.puff(p, Vector3.ZERO, w, w * 3.0, 0.9, Color(1, 1, 1, 0.55 * g), 1.0, 0.0, age, seg))


## 空気のない所の噴射: 煙は残らない。地面の近くでは、砂が渦を巻かずに低くまっすぐ飛び散る
func _dust(dt: float, a: Airplane, xf: Transform3D) -> void:
	if a.wrecked or a.agl > _size * 2.0 or not Solar.main.solid():
		return
	var out := 0.0
	for it: Array in _rockets:
		var e: AircraftSpec.Motor = it[0]
		if a.group_on[e.group] and (xf.basis * e.dir).y > 0.5:
			out = maxf(out, a.spool)
	var k := minf(out * 2.0, 1.0) * (1.0 - a.agl / (_size * 2.0))
	if k < 0.03:
		return
	var tint := Color(0.6, 0.58, 0.55) * Color(Solar.main.tint, 1.0)
	_every("dust", dt, 0.02, func():
		var c := Vector2.from_angle(randf() * TAU)
		var side := Vector3(c.x, 0.0, c.y)
		var p := Vector3(xf.origin.x, a.ground_h + 0.2, xf.origin.z) + side * _size * randf_range(0.03, 0.2)
		puffs.puff(p, side * randf_range(25.0, 60.0) + Vector3.UP * randf_range(1.0, 5.0), _size * 0.03, _size * 0.2, randf_range(0.7, 1.3), Color(tint, 0.3 * k), 0.0, -1.5))


## フロート・艇体が切る水: 段の両脇から外へ開くしぶきと、段の後ろに立つ水の尾
func _spray(dt: float, a: Airplane, xf: Transform3D) -> void:
	var U := a.floats.speed
	if U < 3.0 or a.wrecked:
		return
	var b := xf.basis
	var v := a.linear_velocity
	var hit := clampf(a.floats.shock - 1.2, 0.0, 2.0)       # 着水や波に当たったときに大きく
	for i in a.spec.floats.size():
		var d := a.floats.wet[i]
		if d < 0.02:
			continue
		var f := a.spec.floats[i]
		var k := clampf(U / 14.0, 0.0, 1.0) * clampf(d / (0.25 * f.beam), 0.3, 1.0)
		var w := f.beam
		_every("spray%d" % i, dt, 0.035 if not f.small else 0.06, func():
			for sx in [-1.0, 1.0]:
				var z := randf_range(-0.45, 0.0) * f.bow
				var p := xf * (f.pos + Vector3(sx * w * 0.5, d * 0.8, z))
				var out: Vector3 = b.x * sx * U * randf_range(0.16, 0.3) + Vector3.UP * (U * randf_range(0.08, 0.17) + 1.0 + hit * 2.0)
				puffs.puff(p, v * 0.45 + out, w * 0.3, w * (1.0 + 0.6 * hit) + 0.035 * U, randf_range(0.55, 0.95), Color(0.93, 0.97, 1.0, 0.5 * k), 1.3, -2.6)
			if U > 9.0:
				var p := xf * (f.pos + Vector3(0.0, 0.0, f.aft * randf_range(0.3, 1.1)))
				p.y = a.ground_h + 0.1
				puffs.puff(p, v * 0.3 + Vector3.UP * U * 0.07, w * 0.5, w * 1.3 + 0.04 * U, randf_range(0.6, 1.1), Color(0.93, 0.97, 1.0, 0.42 * k), 1.6, -1.6))


func _sonic(dt: float, a: Airplane, xf: Transform3D, mach: float, wet: float, thick: float) -> void:
	var s := a.spec
	var amt := clampf((mach - 0.92) / 0.07, 0.0, 1.0) * clampf((1.12 - mach) / 0.1, 0.0, 1.0) * clampf(wet * 1.3 + 0.15, 0.0, 1.0) * clampf(1.0 - xf.origin.y / 12000.0, 0.1, 1.0)
	_cone.visible = amt > 0.02
	if _cone.visible:
		var r := 0.36 * s.span
		_cone.transform = Transform3D(Basis.from_scale(Vector3(r, r, 0.6 * s.span)), Vector3(0.0, 0.0, s.wing().ac_z() - 0.2 * s.span))
		_cone.material_override.set_shader_parameter("amount", 0.85 * amt * (0.85 + 0.15 * sin(_t * 31.0)))
	if _mach > 0.0 and mach > 0.0 and (_mach < 1.0) != (mach < 1.0) and _ring_t > 1.5:
		_ring_t = 0.0
		_ring_v = a.linear_velocity * 0.75
		_ring.global_transform = Transform3D(xf.basis, xf.origin)
		boom.emit()
	_mach = mach
	_ring_t += dt
	_ring.visible = _ring_t < 1.1
	if _ring.visible:
		var u := _ring_t / 1.1
		var r := s.span * lerpf(0.5, 3.0, sqrt(u))
		_ring.global_transform = Transform3D(_ring.global_basis.orthonormalized() * Basis.from_scale(Vector3(r, r, r)), _ring.global_position + _ring_v * dt)
		_ring.material_override.set_shader_parameter("amount", 0.45 * thick * (1.0 - u) * (1.0 - u))


static func _rand() -> Vector3:
	return Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 2.0


## 進んだ道に沿って、step [m] ごとに粒を置く。1 コマで太さ size の 2 倍より進む速さでは、丸い粒だと間が空いて
## 横から見えなくなるので、前のコマの場所からここまでを 1 本の帯にする。f(場所, 出てからの時間, 帯の向きと長さ)
func _along(key: String, p: Vector3, v: Vector3, go: float, dt: float, step: float, size: float, f: Callable) -> void:
	var here := p - puffs.position
	var was: Vector3 = _last.get(key, here)
	_last[key] = here
	if go > size * 2.0:
		_left[key] = 0.0
		var seg := here - was
		if seg.length() > 0.01 and seg.length() < go * 4.0 + 20.0:
			f.call(p - seg * 0.5, dt * 0.5, seg)
		return
	var left: float = _left.get(key, 0.0) + go
	var n := mini(int(left / step), 24)
	var d := v.normalized()
	for i in n:
		var back := left - step * (i + 1)
		f.call(p - d * minf(back, go), minf(back / maxf(go, 0.001), 1.0) * dt, Vector3.ZERO)
	_left[key] = fmod(left, step)


func _every(key: String, dt: float, gap: float, f: Callable) -> void:
	var t: float = _left.get(key, 0.0) + dt
	for i in mini(int(t / gap), 4):
		f.call()
	_left[key] = fmod(t, gap)


func geo_rebase(sh: Geo.Shift) -> void:
	_ring.global_position = sh.v3(_ring.global_position)
