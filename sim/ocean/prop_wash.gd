class_name PropWash
extends Node3D
## スクリューが水をかき回す様子。水の上からも水中からも見える。
##
## - 泡: 羽根の先で水圧が下がって出る泡 (キャビテーション) と、浅い羽根が水面から吸い込んだ空気。
##   水中では噴流に乗って後ろへ流れる泡のかたまり、水面では船尾の白い沸き立ち (停泊中・後進・微速でも出る)
## - レーシング: 船尾が持ち上がって羽根が水面から出ると、羽根が 1 枚ずつ水面を叩いて水を跳ね上げる。
##   もぐり直すと、抱え込んだ空気が一気に泡になる
## - 海底の巻き上げ: スクリューの噴流と、船底と海底の間の流れが砂泥を動かす速さになると、
##   海底から泥が煙のように上がり、浅ければ水面まで茶色く濁って船の通った跡に残る

const RHO := 1025.0
const MAX_JETS := 6
const BLADES := 4.0
## 水面の濁りが消えきるまでの時間 [s]
const MUD_LIFE := 160.0

var ocean: Ocean
var terrain: Terrain
var waterway: Waterway
var underwater: Underwater
var ship: Ship
## 画質の「しぶき」 0〜2
var quality := 1:
	set(v):
		quality = v
		if _mm:
			_resize()

## 水面を叩いて跳ねる水 (ほかのしぶきに押し出されないよう、専用に持つ)
var slap: Spray

var _mm: MultiMesh
var _node: MultiMeshInstance3D
var _mat: ShaderMaterial
var _next := 0
var _time := 0.0
var _dt := 0.0
## 軸ごと: {emit, slap, mud = 出す数のはした, vent = 抱え込んだ空気 0〜1, s = 水面の沸き立ち 0〜1, len [m], phase [m], a: Vector4}
var _jets: Array[Dictionary] = []
var _jets_live := false
var _bed_y := -INF
var _bed_wait := 0.0
## 今の巻き上げの強さ 0〜1 (水中で上がる泥と、水面まで届く濁り)
var stir := 0.0
var _mud_top := 0.0
var _mud_spread := 0.0
## 水面の濁りの跡 (新しい順。先頭は今の船尾): (x, z, 時刻, 濃さ) と初めの半径 [m]
var _mud: Array[Vector4] = []
var _mud_r := PackedFloat32Array()
var _mud_live := false


func _ready() -> void:
	slap = Spray.new()
	slap.name = "PropSlap"
	add_child(slap)
	slap.set_foam(ocean.foam_texture())
	slap.set_streak(1.6)
	var quad := QuadMesh.new()
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/ocean/prop_wash.gdshader")
	_mat.set_shader_parameter("foam_tex", ocean.foam_texture())
	quad.material = _mat
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.mesh = quad
	_mm.custom_aabb = AABB(Vector3(-1e5, -12000, -1e5), Vector3(2e5, 12400, 2e5))
	_node = MultiMeshInstance3D.new()
	_node.name = "Bubbles"
	_node.multimesh = _mm
	_node.top_level = true
	_node.visible = false
	_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_node)
	_resize()
	if underwater:
		underwater.add_material(_mat)


func _resize() -> void:
	slap.set_capacity([180, 360, 600][quality])
	_mm.instance_count = [350, 800, 1400][quality]
	_clear_particles()


func _clear_particles() -> void:
	for i in _mm.instance_count:
		_mm.set_instance_transform(i, Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3(-1e9, 1, 0)), Vector3.ZERO))
	_next = 0


func set_ship(s: Ship) -> void:
	ship = s
	_jets.clear()
	_bed_wait = 0.0
	_clear_mud()


func _clear_mud() -> void:
	_mud.clear()
	_mud_r.clear()
	_mud_top = 0.0
	_mud_spread = 0.0


func geo_rebase(sh: Geo.Shift) -> void:
	sh.particles(_mm, 12)
	for i in _mud.size():
		var p := sh.v3(Vector3(_mud[i].x, 0.0, _mud[i].y))
		_mud[i].x = p.x
		_mud[i].y = p.z


## 噴流の速さ [m/s]: 推力 T [N] を直径 D [m] の円板で出すとき (運動量理論。1.59 n D √K_T と同じ)
static func jet_speed(thrust: float, d: float) -> float:
	return sqrt(8.0 * absf(thrust) / (RHO * PI * d * d))


## 噴流が海底を流れる速さ [m/s] (Fuehrer & Römisch: 0.71 U0 D / h)。h = 軸から海底までの高さ [m]
static func bed_speed(u0: float, d: float, h: float) -> float:
	return u0 * minf(0.71 * d / maxf(h, 0.1), 1.0)


## 船底と海底の間を抜ける流れの速さ [m/s]。すき間が喫水に比べて狭いほど速い
static func hull_bed_speed(speed: float, draft: float, depth: float) -> float:
	return absf(speed) * 0.6 * exp(-2.5 * maxf(depth - draft, 0.0) / maxf(draft, 0.1))


## 海底の流れの速さ → 巻き上げの強さ 0〜1 (細かい砂や泥は 0.3 m/s ほどで動き始める)
static func stir_of(ub: float) -> float:
	return smoothstep(0.3, 2.2, ub)


## 羽根の先の速さ [m/s] と軸の深さ [m] → 泡の出やすさ 0〜1。
## キャビテーション数 σ = (水圧 - 蒸気圧) / (ρ V²/2) が小さいほど泡が出る。深いほど出にくい
static func cavitation(tip: float, depth: float) -> float:
	var sigma := (99000.0 + RHO * 9.81 * maxf(depth, 0.0)) / maxf(0.5 * RHO * tip * tip, 1.0)
	return 1.0 - smoothstep(0.35, 2.2, sigma)


## 羽根の円のうち、水面より上に出た高さの割合 0〜1 (depth = 軸の深さ [m])
static func exposed(depth: float, d: float) -> float:
	return clampf(0.5 - depth / d, 0.0, 1.0)


## 外輪船にはスクリューが無い
func _has_screw() -> bool:
	for p: Dictionary in ship.appendages.parts:
		if p.kind == "paddle":
			return false
	return true


func _process(delta: float) -> void:
	var dt := minf(delta, 0.1)
	_dt = dt
	_time += dt
	_node.visible = underwater != null and underwater.active
	if _node.visible:
		_mat.set_shader_parameter("u_time", _time)
	if ship == null or not is_instance_valid(ship) or not ship.is_inside_tree() or ship.maneuver == null:
		return
	var xf := ship.get_global_transform_interpolated()
	_update_bed_y(xf, dt)
	var units: Array[Dictionary] = ship.screws.units
	while _jets.size() < units.size():
		_jets.append({"emit": 0.0, "slap": 0.0, "mud": 0.0, "vent": 0.0, "s": 0.0, "len": 0.0, "phase": 0.0, "a": Vector4.ZERO, "d": 1.0})
	_jets.resize(units.size())
	var ub := 0.0
	var on := _has_screw() and not ship.flooding.sunk
	for i in units.size():
		ub = maxf(ub, _update_shaft(units[i], _jets[i], xf, dt, on))
	_push_jets()
	_update_mud(xf, ub, dt)


## 船尾の下の海底の高さ (1 秒に数回調べれば足りる)
func _update_bed_y(xf: Transform3D, dt: float) -> void:
	_bed_wait -= dt
	if _bed_wait > 0.0:
		return
	_bed_wait = 0.3
	var p := xf * (ship.screws.units[0].pos as Vector3) if not ship.screws.units.is_empty() else xf.origin
	_bed_y = -waterway.depth_at(p) if waterway else -INF
	if terrain:
		var h: float = terrain.height_at(p)
		if h < -0.02:
			_bed_y = maxf(_bed_y, h)


## 1 本の軸。戻り値 = 噴流が海底を流れる速さ [m/s]
func _update_shaft(u: Dictionary, j: Dictionary, xf: Transform3D, dt: float, on: bool) -> float:
	var D: float = maxf(ship.maneuver.D_p, 0.05)
	var c: Vector3 = xf * (u.pos as Vector3)
	var surf := ocean.height_at(c.x, c.z)
	var depth := surf - c.y
	var out: float = u.out if on else 0.0
	var tip := absf(out) * ship.max_rps * PI * D
	var u0 := minf(jet_speed(float(u.thrust) / maxi(u.count, 1), D), 0.6 * tip)
	var aft := xf.basis.z
	if ship.azipod:
		aft = aft.rotated(xf.basis.y.normalized(), PI * ship.rudder)
	var dir := (aft * (1.0 if out >= 0.0 else -1.0)).normalized()
	var dry := exposed(depth, D)
	var spin := smoothstep(0.5, 6.0, tip)

	# 羽根が水面を叩く
	if dry > 0.0 and dry < 1.0 and spin > 0.0:
		_slap(j, xf, c, surf, depth, D, tip, u0, dir, signf(out) * (1.0 if u.pos.x >= 0.0 else -1.0), dt)
	# 水面から出た羽根は空気を抱え込む。もぐり直した後 2 秒ほどで泡になって抜ける
	if dry > 0.0:
		j.vent = maxf(j.vent, minf(dry * 3.0, 1.0) * spin)
	else:
		j.vent = move_toward(j.vent, 0.0, dt * 0.5)

	# 泡の量: 泡の出やすさ + 水面から吸い込む空気 (羽根の先が水面に近いほど) + 抱え込んだ空気
	var near_surf := 1.0 - smoothstep(0.6, 2.2, depth / D)
	var load := smoothstep(0.3, 5.0, u0)
	var gas := clampf(cavitation(tip, depth) + (0.15 + 0.35 * near_surf) * load + float(j.vent), 0.0, 1.0)
	if dry >= 1.0 or absf(out) < 0.02:
		gas = 0.0
	if gas > 0.01:
		_emit_bubbles(j, xf, c, surf, D, tip, u0, dir, gas, dt)

	# 水面の沸き立ち: 噴流は広がりながら進むので、軸が深いほど水面には届きにくい
	var want := maxf(load, float(j.vent)) * exp(-0.45 * maxf(depth / D - 0.6, 0.0)) if gas > 0.0 else 0.0
	j.s = lerpf(j.s, want, 1.0 - exp(-dt / (1.2 if want > j.s else 5.0)))
	if gas > 0.0:
		j.len = lerpf(j.len, D * (3.0 + 11.0 * load), 1.0 - exp(-dt / 2.5))
	j.phase = fmod(float(j.phase) + 0.45 * u0 * dt, 4096.0)
	var h := Vector2(dir.x, dir.z).normalized()
	j.a = Vector4(c.x, c.z, h.x, h.y) if absf(out) >= 0.02 or j.a == Vector4.ZERO else Vector4(c.x, c.z, j.a.z, j.a.w)
	j.d = D
	return bed_speed(u0, D, c.y - _bed_y) if dry < 1.0 and absf(out) >= 0.02 else 0.0


func _emit(p: Vector3, v: Vector3, size: float, life: float, top: float, k: float, rise: float) -> void:
	# 出した時刻をコマの間でばらす (コマごとの塊にならないように)
	var t0 := _time - randf() * _dt
	_mm.set_instance_transform(_next, Transform3D(Basis(v, Vector3(size, life, top), Vector3(t0, k, rise)), p))
	_next = (_next + 1) % _mm.instance_count


func _emit_bubbles(j: Dictionary, xf: Transform3D, c: Vector3, surf: float, D: float, tip: float, u0: float, dir: Vector3, gas: float, dt: float) -> void:
	var acc: float = j.emit + dt * gas * 45.0 * (1 + quality) / sqrt(float(_jets.size()))
	var n := int(acc)
	j.emit = acc - n
	var right := xf.basis.x.normalized()
	var up := xf.basis.y.normalized()
	# 船と一緒に動いていた分は、水にすぐ止められる
	var drag := ship.linear_velocity * 0.15
	# 空回りで推力が無くても、羽根は水を後ろへかき出す
	var push := maxf(u0, 0.15 * tip)
	for i in n:
		# 泡は羽根の先の渦に多い
		var a := randf() * TAU
		var r := 0.5 * D * sqrt(randf_range(0.35, 1.0))
		var q := right * cos(a) + up * sin(a)
		var p := c + q * r + dir * randf_range(0.0, 0.3) * D
		if p.y > surf - 0.03 * D:
			continue
		var swirl := (right * -sin(a) + up * cos(a)) * tip * 0.04
		var v := drag + dir * push * randf_range(0.6, 1.1) + swirl
		_emit(p, v, D * randf_range(0.3, 0.6), randf_range(3.0, 7.0) * (0.6 + 0.4 * gas), surf, maxf(push, 0.5) / (9.0 * D), randf_range(0.1, 0.3))


## 羽根が 1 枚ずつ水面を叩く。入る側は横へ小さく、出る側は上へ高く、水を後ろへ飛ばす
func _slap(j: Dictionary, xf: Transform3D, c: Vector3, surf: float, depth: float, D: float, tip: float, u0: float, dir: Vector3, turn: float, dt: float) -> void:
	var rate := minf(BLADES * tip / (PI * D), 14.0)
	var acc: float = j.slap + dt * rate
	var hits := int(acc)
	j.slap = acc - hits
	if hits == 0:
		return
	var right := xf.basis.x
	right.y = 0.0
	right = right.normalized()
	var R := 0.5 * D
	var half := sqrt(maxf(R * R - depth * depth, 0.0))
	# 跳ね上がる高さはスクリューの直径の 2.5 倍ほどまで
	var vmax := sqrt(2.0 * 9.81 * 2.5 * D)
	var power := smoothstep(1.0, 12.0, tip)
	for h in mini(hits, 3):
		for i in 8 + 7 * quality:
			var leave := i % 3 != 0
			var side := turn if leave else -turn
			var p := c + right * side * half * randf_range(0.55, 1.05) + dir * randf_range(-0.1, 0.5) * D
			p.y = ocean.height_at(p.x, p.z) + 0.03 * D
			var up := minf(tip * randf_range(0.25, 0.6), vmax) * (1.0 if leave else 0.55)
			var v := ship.linear_velocity * 0.5 + Vector3.UP * up + right * side * up * randf_range(0.1, 0.6) + dir * minf(u0 + 0.15 * tip, vmax) * randf_range(0.2, 0.7)
			slap.emit(p, v, D * randf_range(0.06, 0.2) * (0.6 + 0.4 * power), randf_range(0.7, 1.3) * sqrt(maxf(D, 0.6)), surf - 0.1 * D)


## 水面の沸き立ちを海面のシェーダーへ
func _push_jets() -> void:
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	a.resize(MAX_JETS)
	b.resize(MAX_JETS)
	var n := 0
	var lo := Vector2(1e9, 1e9)
	var hi := -lo
	for j in _jets:
		if j.s < 0.02 or n >= MAX_JETS:
			continue
		a[n] = j.a
		b[n] = Vector4(j.d, j.len, j.s, j.phase)
		n += 1
		var p := Vector2(j.a.x, j.a.y)
		var r: float = 1.6 * j.len + 3.0 * j.d
		lo = lo.min(p - Vector2(r, r))
		hi = hi.max(p + Vector2(r, r))
	if n == 0 and not _jets_live:
		return
	_jets_live = n > 0
	ocean.set_prop_jets(a, b, n, Vector4(lo.x, lo.y, hi.x, hi.y))


func _mud_cap() -> int:
	return ocean.mud_capacity()


func _update_mud(xf: Transform3D, ub_prop: float, dt: float) -> void:
	var units: Array[Dictionary] = ship.screws.units
	if units.is_empty():
		return
	var draft := ship.hull_depth + ship.design_waterline
	var v := ship.linear_velocity
	v.y = 0.0
	var spd := v.length()
	var depth := -_bed_y
	var ub := ub_prop
	if is_finite(depth) and not ship.sub.deep:
		ub = sqrt(ub * ub + pow(hull_bed_speed(spd, draft, depth), 2.0))
	stir = stir_of(ub) if is_finite(depth) else 0.0
	var mid := Vector3.ZERO
	var x0 := INF
	var x1 := -INF
	for u in units:
		mid += u.pos / units.size()
		x0 = minf(x0, u.pos.x)
		x1 = maxf(x1, u.pos.x)
	var c := xf * mid
	var dir3 := xf.basis.z
	if not _jets.is_empty() and ub_prop > 0.0:
		dir3 = Vector3(_jets[0].a.z, 0.0, _jets[0].a.w)
	dir3.y = 0.0
	dir3 = dir3.normalized()
	var clear := clampf(c.y - _bed_y, 0.3, 60.0) if is_finite(depth) else 1.0
	if stir > 0.01:
		_emit_mud(c, dir3, xf.basis.x.normalized(), 0.5 * (x1 - x0), ub, clear, dt)
	# 水面まで届く濁り: 船が水を底から混ぜるのは、喫水の 2 倍ほどの深さまで
	var want := stir * exp(-maxf(depth - 2.0 * draft, 0.0) / maxf(draft, 0.5)) if stir > 0.0 else 0.0
	_mud_top = lerpf(_mud_top, want, 1.0 - exp(-dt / (5.0 if want > _mud_top else 12.0)))
	# 止まったまま回し続けると、その場で広がっていく
	_mud_spread = clampf(_mud_spread + dt * (0.03 * want if spd < 0.7 else -0.2), 0.0, 0.8)
	var r0 := 0.85 * maxf(ship.hull_beam, x1 - x0) + 0.6 * clear
	var head := c + dir3 * (1.0 + _mud_spread) * r0
	_track_mud(Vector2(head.x, head.z), r0 * (1.0 + _mud_spread), spd)
	_push_mud()


func _track_mud(p: Vector2, r: float, spd: float) -> void:
	var now := Vector4(p.x, p.y, _time, _mud_top)
	if not _mud.is_empty() and Vector2(_mud[0].x, _mud[0].y).distance_to(p) > 200.0:
		_clear_mud()   # 場所を移した
		now.w = 0.0
	if _mud.size() < 2:
		if _mud_top < 0.01:
			return
		# 濃さ 0 の端から始める
		_mud = [now, Vector4(p.x, p.y, _time, 0.0)]
		_mud_r = PackedFloat32Array([r, r])
		return
	_mud[0] = now
	_mud_r[0] = r
	var gap := maxf(0.7 * r, spd * MUD_LIFE / (_mud_cap() - 4))
	# 濃さが変わっている間は細かく残す (海面では点ごとの濃さで描く)
	if absf(_mud_top - _mud[1].w) > 0.12:
		gap = minf(gap, 0.3 * r)
	if Vector2(_mud[1].x, _mud[1].y).distance_to(p) > gap and (_mud_top > 0.005 or _mud[1].w > 0.005):
		_mud.insert(1, now)
		_mud_r.insert(1, r)
	while _mud.size() > 2 and (_mud.size() > _mud_cap() or _time - _mud[-1].z > MUD_LIFE):
		_mud.remove_at(_mud.size() - 1)
		_mud_r.remove_at(_mud_r.size() - 1)
	if _mud.size() == 2 and _mud_top < 0.005 and _time - _mud[1].z > MUD_LIFE:
		_clear_mud()


func _push_mud() -> void:
	var n := _mud.size()
	if n < 2:
		if _mud_live:
			_mud_live = false
			ocean.set_mud(PackedVector4Array(), 0, Vector4.ZERO)
		return
	_mud_live = true
	var arr := PackedVector4Array()
	arr.resize(_mud_cap())
	var lo := Vector2(1e9, 1e9)
	var hi := -lo
	for i in mini(n, arr.size()):
		var m := _mud[i]
		var age := maxf(_time - m.z, 0.0)   # Vector4 は単精度なので、丸めでわずかに負になる
		var r := _mud_r[i] * (1.0 + 0.12 * sqrt(age))
		# 泥は沈み、まわりの水と混ざって薄くなる
		var s := m.w * exp(-age / 60.0) * (1.0 - smoothstep(0.7 * MUD_LIFE, MUD_LIFE, age))
		arr[i] = Vector4(m.x, m.y, r, s)
		lo = lo.min(Vector2(m.x - 1.5 * r, m.y - 1.5 * r))
		hi = hi.max(Vector2(m.x + 1.5 * r, m.y + 1.5 * r))
	ocean.set_mud(arr, mini(n, arr.size()), Vector4(lo.x, lo.y, hi.x, hi.y))


## 海底から煙のように上がる泥 (水中で見える)
func _emit_mud(c: Vector3, dir: Vector3, right: Vector3, half: float, ub: float, clear: float, dt: float) -> void:
	if _jets.is_empty():
		return
	var j := _jets[0]
	var acc: float = j.mud + dt * stir * 10.0 * (1 + quality)
	var n := int(acc)
	j.mud = acc - n
	var sz := clampf(0.45 * clear, 0.3, 14.0)
	for i in n:
		# 噴流は軸の高さの 1〜5 倍ほど後ろで海底に当たる
		var p := c + dir * randf_range(0.5, 4.0) * clear + right * randf_range(-1.0, 1.0) * (half + 0.6 * clear)
		p.y = _bed_y + 0.25 * sz
		var v := dir * ub * randf_range(0.2, 0.7) + right * randf_range(-0.25, 0.25) * ub + Vector3.UP * ub * randf_range(0.08, 0.35)
		_emit(p, v, sz * randf_range(0.7, 1.3), randf_range(12.0, 24.0), 0.0, 0.25, -1.0)
