class_name FleetRig
extends Node3D
## 自動で動く乗り物 (FleetStand) の、動く部品と炎: スクリュー・外輪・舵・プロペラ・ローター・脚・噴射。
## FleetStand の見た目 (体の網) と同じ座標に置く

const LOOKS := {"rocket": PlaneExtras.ROCKET, "burner": PlaneExtras.BURNER}

var _parts: Array = []     # [部品, 節]
var _discs: Array[MeshInstance3D] = []
var _jets: Array = []      # [口, 節]
var _t := 0.0
var _prop := 0.0


## far: 体の見える距離 [m]
func setup(f: FleetStand, far: float) -> void:
	for p: Dictionary in f.parts:
		var mi := MeshInstance3D.new()
		mi.mesh = p.mesh
		mi.visibility_range_end = minf(far, maxf(p.mesh.get_aabb().size.length() * 500.0, 300.0))
		add_child(mi)
		_parts.append([p, mi])
	for d: Dictionary in f.discs:
		var mi := PlaneParts.disc(d.size)
		mi.transform = d.xf
		mi.visibility_range_end = far
		add_child(mi)
		_discs.append(mi)
	for j: Dictionary in f.jets:
		var n: Node3D
		if LOOKS.has(j.look):
			n = PlaneExtras.flame(LOOKS[j.look], j.pos, j.dir, j.tint)
			n.visible = false
		else:
			n = GravityFx.flame(j.look, j.twist)
			n.transform = Transform3D(GravityFx._aim(-(j.dir as Vector3)) * Basis.from_scale(Vector3.ONE * float(j.r) * 2.0), j.pos)
		add_child(n)
		_jets.append([j, n])


static func _turn(p: Dictionary, n: Node3D, ang: float) -> void:
	var b := Basis(p.axis, ang)
	n.transform = Transform3D(b, p.pivot - b * p.pivot)


## 飛行機・宇宙船。spool: エンジンの回り方 0〜1、gear: 脚 (1 = 下りている)、flame: 噴射 0〜1、burner: 再燃焼装置を使う
func update(dt: float, spool: float, gear: float, flame: float, burner: bool) -> void:
	_t = fmod(_t + dt, 1000.0)
	_prop = fmod(_prop + dt * TAU * lerpf(4.0, 20.0, spool) * clampf(spool * 10.0, 0.0, 1.0), TAU)
	for it: Array in _parts:
		var p: Dictionary = it[0]
		if p.kind == "gear":
			it[1].visible = gear > 0.02 or not p.hide
			_turn(p, it[1], (1.0 - gear) * deg_to_rad(p.deg))
		else:
			_turn(p, it[1], _prop * p.dir)
	for d in _discs:
		d.material_override.set_shader_parameter("amount", clampf(spool * 3.0, 0.0, 1.0))
	var flick := 1.0 + 0.14 * sin(fmod(_t, 10.0) * 17.0 * TAU)
	for it: Array in _jets:
		var j: Dictionary = it[0]
		if not LOOKS.has(j.look):
			GravityFx.play(it[1], flame, _t)
			continue
		var k := flame if j.look == "rocket" else (1.0 if burner else 0.0)
		it[1].visible = k > 0.01
		if it[1].visible:
			PlaneExtras.burn(it[1], LOOKS[j.look], j.r, j.len, k, j.tint, flick)


## 船。u: 前へ進む速さ [m/s]、rudder: 舵角 [rad] (正 = 右へ曲がる)
func sail(dt: float, u: float, rudder: float, size: float) -> void:
	_prop = fmod(_prop + dt * TAU * screw_rps(u, size), TAU)
	_t = fmod(_t + dt * u, 1.0e5)
	for it: Array in _parts:
		var p: Dictionary = it[0]
		match p.kind:
			"prop":
				_turn(p, it[1], _prop * p.dir)
			"paddle":
				_turn(p, it[1], -fmod(_t * 1.25 / maxf(p.radius, 0.1), TAU))   # 水かきは船より 25 % ほど速く水をかく
			"rudder":
				_turn(p, it[1], rudder)


## スクリューの回転 [回/秒]。直径を喫水から決め (size)、ピッチ = 直径、すべり 20 % とした。毎秒 4 回転まで (速すぎると止まって見える)
static func screw_rps(u: float, size: float) -> float:
	return clampf(u * 1.25 / maxf(size, 0.3), -4.0, 4.0)
