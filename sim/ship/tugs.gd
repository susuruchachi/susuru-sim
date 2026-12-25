class_name ShipTugs
extends Node3D
## 離着岸を手伝うタグボート 2 隻 (船首寄りと船尾寄り)。自動航行の始めと終わりに Autopilot が呼ぶ。
##   berth(side): 岸壁と反対の舷に付いて押し、船を岸壁へ平行に寄せる。近づいたら係留索を取らせる
##   unberth(side): 索を放した船を、岸壁から船幅の数倍まで引き離す
## タグは船の横腹の決まった点 (前後の位置 ±0.3 L) に付いて、その点の岸壁までの隙間を見て押す力・引く力を決める
## (前と後ろで別々に決めるので、船は岸壁と平行になる)。力は本物のタグの引く力 (ボラードプル) ほどで頭打ち。
## タグは物理の物体ではなく、決まった速さで持ち場へ走ってきて、持ち場に付いてくる。

signal finished(ok: bool)

enum Job { NONE, BERTH, UNBERTH }

const STATIONS: Array[float] = [-0.3, 0.3]     # 船の前後の位置 (L の割合、- = 船首側)
const RUN_SPEED := 5.0
const UNBERTH_GAP := 2.5    # 引き離す距離 (船幅の何倍)
const BERTH_GAP := 1.5      # 押し付けるのをやめて係留する隙間 [m]

var ship: Ship
var terrain: Object
var job := Job.NONE
## 岸壁のある舷 (+1 右 / -1 左)
var side := 1.0
var status := ""

var _tugs: Array[Node3D] = []
var _lines: MeshInstance3D
var _im: ImmediateMesh
var _t := 0.0
var _gaps: Array[float] = [INF, INF]
var _gap_t := 0.0
var _attached := false
var _leave_t := 0.0


## 船の長さ 60 m 以上なら使う (小さな船はタグなしで離着岸する)
static func wanted(s: Ship) -> bool:
	return s != null and s.hull_length >= 60.0


## 重さ m [kg] の船に付くタグ 1 隻の引く力 [N]
static func bollard(m: float) -> float:
	return clampf(m * 0.004, 30000.0, 700000.0)


func _ready() -> void:
	top_level = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 2:
		var t := Node3D.new()
		var m := TrafficBuilder.build("tug", rng)
		t.add_child(m)
		t.visible = false
		add_child(t)
		_tugs.append(t)
	_im = ImmediateMesh.new()
	_lines = MeshInstance3D.new()
	_lines.mesh = _im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.85, 0.8, 0.65)
	_lines.material_override = mat
	add_child(_lines)


func berth(s: float) -> void:
	_start(Job.BERTH, s)
	status = "タグボートが来て、岸壁へ押しています"


func unberth(s: float) -> void:
	_start(Job.UNBERTH, s)
	status = "タグボートが岸壁から引き離しています"


func cancel() -> void:
	job = Job.NONE
	_attached = false
	_leave_t = 20.0


func _start(j: Job, s: float) -> void:
	job = j
	side = s
	_t = 0.0
	_attached = false
	_leave_t = 0.0
	_gaps = [INF, INF]
	# 少し離れた所から走ってくる
	var L := ship.hull_length
	for i in 2:
		var st := _station(i)
		var out := _out()
		_tugs[i].global_position = st + out * (L * 0.6) + _fwd() * (STATIONS[i] * L)
		_tugs[i].visible = true


func _scale() -> float:
	# 小さめの船には小さなタグ
	return clampf(ship.hull_length / 200.0, 0.45, 1.0)


func _fwd() -> Vector3:
	var f := -ship.global_transform.basis.z
	f.y = 0.0
	return f.normalized()


## 岸壁と反対の向き (外)
func _out() -> Vector3:
	var r := ship.global_transform.basis.x
	r.y = 0.0
	return -r.normalized() * side


## タグの持ち場 (押すときは船腹に船首を当てる、引くときは索の長さだけ離れる)
func _station(i: int) -> Vector3:
	var L := ship.hull_length
	var B := ship.hull_beam
	var tl := 32.0 * _scale()
	var dist := B * 0.5 + tl * 0.5 + (0.0 if job == Job.BERTH else 35.0)
	var p := ship.global_position + _fwd() * (-STATIONS[i] * L) + _out() * dist
	p.y = 0.0
	return p


func _physics_process(delta: float) -> void:
	if ship == null or not is_instance_valid(ship):
		return
	if job == Job.NONE:
		_leave(delta)
		return
	_t += delta
	var m := ship.mass
	# 1 隻の力の上限: 大型船のタグは 50 t (約 500 kN) ほど。船の大きさに合わせて
	var fmax := bollard(m)
	_gap_t -= delta
	if _gap_t <= 0.0 and terrain:
		_gap_t = 0.5
		for i in 2:
			_gaps[i] = ShipMooring.side_gap(ship, terrain, side, STATIONS[i] * ship.hull_length, 250.0)
	# 持ち場へ走る
	var all_in := true
	for i in 2:
		var st := _station(i)
		var t := _tugs[i]
		var p := t.global_position
		p.y = 0.0
		var d := st - p
		var face: Vector3 = -_out() if job == Job.BERTH else _out()
		if d.length() > 2.0 and not _attached:
			all_in = false
			p += d.limit_length(RUN_SPEED * 3.0 * delta)
			face = d.normalized()
		else:
			p = st
		t.global_position = Vector3(p.x, 0.0, p.z)
		t.global_transform.basis = Basis.looking_at(face, Vector3.UP).scaled(Vector3.ONE * _scale())
	if not all_in and not _attached:
		_draw_lines()
		if _t > 90.0:
			_attached = true
		return
	_attached = true
	# 力: 持ち場の点の岸壁への隙間を目標に近づける (PD)。押す (BERTH) か引く (UNBERTH)
	var xf := ship.global_transform
	var target := BERTH_GAP if job == Job.BERTH else ship.hull_beam * UNBERTH_GAP
	var done := true
	for i in 2:
		var hp := xf.origin + _fwd() * (-STATIONS[i] * ship.hull_length)
		var v := ship.linear_velocity + ship.angular_velocity.cross(hp - xf.origin)
		var v_in := v.dot(-_out())          # 岸壁へ向かう速さ
		var g := _gaps[i]
		if is_inf(g):
			g = 250.0
		var err := g - target                # + = まだ遠い
		# ゆっくり寄せる: 岸壁へ向かう速さの目標は隙間に比例 (最大 0.5 m/s)
		var v_want := clampf(err * 0.04, -0.5, 0.5)
		var f := clampf((v_want - v_in) * m * 0.25, -fmax, fmax)
		if job == Job.BERTH:
			f = maxf(f, -fmax * 0.3)   # 押すのが主。少しは引いて止める
		else:
			f = minf(f, fmax * 0.3)
		ship.apply_force(-_out() * f, hp - xf.origin)
		if absf(err) > (1.0 if job == Job.BERTH else ship.hull_beam * 0.4) or absf(v_in) > 0.15:
			done = false
	_draw_lines()
	if job == Job.BERTH:
		if not ship.mooring.moored and _gaps[0] < ShipMooring.SEARCH and _gaps[1] < ShipMooring.SEARCH \
				and ship.linear_velocity.length() < ShipMooring.MAX_SPEED:
			ship.mooring.moor(ship, terrain)
		if ship.mooring.moored and (done or ship.mooring.gap <= ShipMooring.FENDER_GAP + 0.5):
			_finish(true, "着岸しました (係留索を取りました)")
	elif done:
		_finish(true, "岸壁から離れました。タグボートを放します")
	if _t > 600.0:
		_finish(false, "タグボートで寄せきれませんでした")


func _finish(ok: bool, msg: String) -> void:
	status = msg
	job = Job.NONE
	_attached = false
	_leave_t = 25.0
	finished.emit(ok)


## 仕事のあと、外へ離れていって消える
func _leave(delta: float) -> void:
	if _leave_t <= 0.0:
		return
	_leave_t -= delta
	for t in _tugs:
		if not t.visible:
			continue
		var d := t.global_position - ship.global_position
		d.y = 0.0
		var dir := d.normalized()
		t.global_position += dir * RUN_SPEED * delta
		t.global_transform.basis = Basis.looking_at(dir, Vector3.UP).scaled(Vector3.ONE * _scale())
		if _leave_t <= 0.0:
			t.visible = false
	_im.clear_surfaces()


## 引くときの索 (タグの船尾から船の舷側へ)
func _draw_lines() -> void:
	_im.clear_surfaces()
	if job != Job.UNBERTH or not _attached:
		return
	_im.surface_begin(Mesh.PRIMITIVE_LINES)
	var xf := ship.global_transform
	for i in 2:
		var a := xf.origin + _fwd() * (-STATIONS[i] * ship.hull_length) + _out() * ship.hull_beam * 0.45
		a.y = xf.origin.y + ship.hull_freeboard
		var b := _tugs[i].global_position - _out() * 14.0 * _scale()
		b.y = 1.5
		_im.surface_add_vertex(a)
		_im.surface_add_vertex(b)
	_im.surface_end()


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tugs:
		sh.move(t)
