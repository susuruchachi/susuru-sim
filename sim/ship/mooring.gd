class_name ShipMooring
extends RefCounted
## 岸壁への係留 (離着岸)。船の横 40 m 以内に岸 (地形の高さ > 0 の線) があり、ゆっくり (1 m/s 未満) なら
## 船首索・船尾索・前後のスプリングの 4 本を岸のビット (係船柱) に取り、ウインチで巻いて船を岸壁へ寄せる。
## 索は伸びたときだけ引くばね・ダンパー。張力が上限を超えるとウインチが滑って索が出ていく (切れない)。
## 防舷材 (フェンダー) との隙間 FENDER_GAP まで寄ったら巻くのをやめる。岸壁の当たり自体は ShipGrounding。

const SEARCH := 40.0
const MAX_SPEED := 1.0
const FENDER_GAP := 1.0
## ウインチの巻き取りの速さ [m/s]
const WINCH := 0.25
## 1 本の索の上限張力 = 船の質量 × この加速度 [N]
const MAX_ACC := 0.15
## 船を岸へ寄せる動きの固有振動数 [Hz] と減衰比 (4 本ぶん)
const FREQ := 0.1
const ZETA := 0.8

var moored := false
var side := 0.0
## 岸壁との隙間 [m] (船の横腹から)
var gap := INF
## 索: {fair: 船の座標の取り付け点, bitt: 世界の点, rest: 索の長さ}
var lines: Array = []

var _gap_t := 0.0
var _mesh: MeshInstance3D
var _im: ImmediateMesh


## 船の左右どちらかに係留できる岸壁があるか。{side, gap} か {} (無い)
static func find_quay(ship: Ship, ground: Object) -> Dictionary:
	if ground == null:
		return {}
	var best := {}
	for s in [-1.0, 1.0]:
		var sum := 0.0
		var ok := true
		for t in [-0.35, 0.0, 0.35]:
			var d := side_gap(ship, ground, s, t * ship.hull_length)
			if is_inf(d):
				ok = false
				break
			sum += d
		if ok and (best.is_empty() or sum / 3.0 < best.gap):
			best = {"side": s, "gap": sum / 3.0}
	return best


## 船の横腹 (左 s=-1 / 右 s=1、船首からの前後位置 z) から真横に岸までの距離 [m]。無ければ INF
static func side_gap(ship: Ship, ground: Object, s: float, z: float, search := SEARCH) -> float:
	var xf := ship.global_transform
	var half := ship.hull_beam * 0.5
	var out := (xf.basis.x * s * Vector3(1, 0, 1)).normalized()
	var o := xf * Vector3(s * half, 0.0, z)
	o.y = 0.0
	var prev := 0.0
	var d := 0.0
	while d <= search:
		var h: float = ground.height_at(o + out * d)
		if not is_nan(h) and h > 0.0:
			# 1 m の間を二分して海岸線 (高さ 0) を探す
			var a := prev
			var b := d
			for i in 5:
				var m := 0.5 * (a + b)
				var hm: float = ground.height_at(o + out * m)
				if not is_nan(hm) and hm > 0.0:
					b = m
				else:
					a = m
			return maxf(0.5 * (a + b), 0.0)
		prev = d
		d += 1.0 if d < 60.0 else 3.0
	return INF


## 係留する。できなければ理由の文字列、できたら ""
func moor(ship: Ship, ground: Object) -> String:
	if ship.linear_velocity.length() > MAX_SPEED:
		return "速すぎます (1 m/s = 約 2 ノット 未満に落としてください)"
	var q := find_quay(ship, ground)
	if q.is_empty():
		return "近くに岸壁がありません (船の横 %d m 以内に寄せてください)" % int(SEARCH)
	side = q.side
	gap = q.gap
	lines.clear()
	var L := ship.hull_length
	var B := ship.hull_beam
	var deck := ship.hull_freeboard
	var xf := ship.global_transform
	var out := (xf.basis.x * side * Vector3(1, 0, 1)).normalized()
	# 取り付け点 (船の座標, 前 = -Z) と、ビットを取る前後位置
	for pair in [[-0.45, -0.75], [-0.15, 0.05], [0.15, -0.05], [0.45, 0.75]]:
		var fair := Vector3(side * B * 0.4, deck, pair[0] * L)
		fair = ship.bitt_near(fair, side, 0.2 * L)
		var bz: float = pair[1] * L
		var d := side_gap(ship, ground, side, bz)
		if is_inf(d):
			d = gap
		var bitt := xf * Vector3(side * B * 0.5, 0.0, bz)
		bitt.y = 0.0
		bitt += out * (d + 1.5)
		var hb: float = ground.height_at(bitt)
		bitt.y = clampf(hb if not is_nan(hb) else 2.0, 1.0, 6.0) + 0.6
		var len := (xf * fair).distance_to(bitt)
		lines.append({"fair": fair, "bitt": bitt, "rest": len + 0.5})
	moored = true
	_gap_t = 0.0
	_ensure_mesh(ship)
	return ""


func release() -> void:
	moored = false
	lines.clear()
	if _mesh and is_instance_valid(_mesh):
		_mesh.queue_free()
	_mesh = null


## 毎ステップ呼ぶ
func apply(ship: Ship, ground: Object, delta: float) -> void:
	if not moored:
		return
	_gap_t -= delta
	if _gap_t <= 0.0 and ground:
		_gap_t = 0.5
		var g := INF
		for t in [-0.35, 0.0, 0.35]:
			g = minf(g, side_gap(ship, ground, side, t * ship.hull_length))
		gap = g
	var m := ship.mass
	var k := m * pow(TAU * FREQ, 2.0) / 4.0
	var c := 2.0 * ZETA * sqrt(k * m / 4.0)
	var fmax := m * MAX_ACC
	var xf := ship.global_transform
	var haul := gap > FENDER_GAP
	for l in lines:
		var p: Vector3 = xf * l.fair
		var dv: Vector3 = l.bitt - p
		var dist := dv.length()
		if dist < 0.01:
			continue
		var u := dv / dist
		var vel := ship.linear_velocity + ship.angular_velocity.cross(p - xf.origin)
		var stretch: float = dist - l.rest
		if haul:
			l.rest = maxf(l.rest - WINCH * delta, 2.0)
		if stretch <= 0.0:
			continue
		var f := k * stretch - c * vel.dot(u)
		if f > fmax:
			# ウインチが滑って索が出ていく
			l.rest += (f - fmax) / k
			f = fmax
		if f > 0.0:
			ship.apply_force(u * f, p - xf.origin)


## 索を線で描く (毎フレーム)
func draw(ship: Ship) -> void:
	if not moored or _im == null:
		return
	_im.clear_surfaces()
	_im.surface_begin(Mesh.PRIMITIVE_LINES)
	var xf := ship.global_transform
	for l in lines:
		var a: Vector3 = xf * l.fair
		var b: Vector3 = l.bitt
		# 少し垂れた線 (3 区間)
		var sag := 0.03 * a.distance_to(b)
		var prev := a
		for i in range(1, 4):
			var t := i / 3.0
			var q := a.lerp(b, t) - Vector3(0, sag * 4.0 * t * (1.0 - t), 0)
			_im.surface_add_vertex(prev)
			_im.surface_add_vertex(q)
			prev = q
		# ビット (短い縦線)
		_im.surface_add_vertex(b)
		_im.surface_add_vertex(b - Vector3(0, 0.8, 0))
	_im.surface_end()


func _ensure_mesh(ship: Ship) -> void:
	if _mesh and is_instance_valid(_mesh):
		return
	_im = ImmediateMesh.new()
	_mesh = MeshInstance3D.new()
	_mesh.name = "MooringLines"
	_mesh.mesh = _im
	_mesh.top_level = true
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.85, 0.75, 0.5)
	_mesh.material_override = mat
	ship.add_child(_mesh)
	_mesh.global_transform = Transform3D.IDENTITY
