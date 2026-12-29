class_name AirGroup
extends Node3D
## 空母の艦載機: 発艦 → 上空で待つ → 目標を爆撃 → 着艦。
## 機体は「質点の飛行機」: 推力と抵抗で速さが、傾き (バンク) で曲がる速さ (g·tanφ/v) が決まる。失速より遅いと沈む。
## - 発艦: 甲板を走り、機体に当たる風 (船の速さ + 向かい風) が離陸の速さに達したら浮く。
##   甲板の端までに足りなければ沈み、海に落ちることもある (船を風上へ走らせると短く飛び立てる)
## - 着艦: 船の後ろから 3.5° で降り、着艦ワイヤーで止まる。ずれが大きければやり直す

signal message(text: String)
signal changed

enum St { ROLL, FLY, DIVE, APPROACH, TRAP, CRASH }

## len/span [m], vto = 離陸の速さ, cruise, vmax [m/s], acc = 甲板での加速 [m/s²], bomb/tnt [kg], n = 爆弾の数, dive [度], cat = カタパルト
const TYPES := {
	"zero": {"name": "零戦", "len": 9.1, "span": 12.0, "vto": 33.0, "cruise": 92.0, "vmax": 148.0, "acc": 3.4, "climb": 13.0, "bomb": 60.0, "tnt": 24.0, "n": 2, "dive": 30.0, "crew": 1},
	"val": {"name": "九九式艦爆", "len": 10.2, "span": 14.4, "vto": 34.0, "cruise": 82.0, "vmax": 107.0, "acc": 2.7, "climb": 8.0, "bomb": 250.0, "tnt": 60.0, "n": 1, "dive": 55.0, "crew": 2, "gear": true},
	"kate": {"name": "九七式艦攻", "len": 10.3, "span": 15.5, "vto": 35.0, "cruise": 72.0, "vmax": 105.0, "acc": 2.5, "climb": 6.5, "bomb": 800.0, "tnt": 180.0, "n": 1, "dive": 20.0, "crew": 3},
	"jet": {"name": "ジェット戦闘攻撃機", "len": 17.1, "span": 12.3, "vto": 70.0, "cruise": 200.0, "vmax": 300.0, "acc": 28.0, "climb": 60.0, "bomb": 450.0, "tnt": 200.0, "n": 2, "dive": 30.0, "crew": 1, "jet": true, "cat": true},
}
const G := 9.81
const GLIDE := 0.061   # 3.5°
const MODEL_NAMES := ["艦載機", "aircraft", "airplane", "aeroplane", "飛行機"]


class AirPlane:
	extends Node3D
	var type := "zero"
	var id := 0
	var st := St.ROLL
	var v := 0.0        # 対気速度 (風の中の速さ)
	var psi := 0.0      # 進む向き (北 = -Z が 0、時計回り)
	var gam := 0.0      # 上る角
	var bank := 0.0
	var deck := Vector3.ZERO   # 甲板の上の位置 (船の座標)
	var dv := 0.0       # 甲板に対する速さ
	var bombs := 0
	var target: Node3D
	var leg := 0
	var t := 0.0
	var home := false

	func dir() -> Vector3:
		return Vector3(sin(psi) * cos(gam), sin(gam), -cos(psi) * cos(gam))


var ocean: Ocean
var guns: NavalGuns
var fx: BlastFx
var ship: Ship
var planes: Array[AirPlane] = []
## 使う機種の割り振り (発艦するごとに順に回す) と機数
var types: Array[String] = ["zero"]
var total := 0
## 飛行甲板 (DeckMap.flight_deck と同じ形)
var deck := {}

var _model: Node3D
var _queue := 0
var _launched := 0
var _cool := 0.0
var _id := 0


func set_ship(s: Ship) -> void:
	for p in planes:
		p.queue_free()
	planes.clear()
	ship = s
	deck = {}
	total = 0
	_queue = 0
	_model = _find_model(s._visual) if s.spec and s._visual else null


## 設定 (weapons.air: {n: 機数 (-1 = 自動), type}) と、見つけた飛行甲板
func configure(cfg: Dictionary, flight_deck: Dictionary) -> void:
	deck = flight_deck.duplicate()
	var n := int(cfg.get("n", -1))
	if n < 0:
		n = 0 if deck.is_empty() else clampi(int(ship.hull_length / 12.0), 2, 24)
	if deck.is_empty() and n > 0:
		# 甲板が平らに見つからない船 (設定で機数を入れた): 船の一番上の甲板の高さで
		deck = {"y": ship.hull_freeboard, "z0": -0.45 * ship.hull_length, "z1": 0.45 * ship.hull_length, "half": 0.3 * ship.hull_beam}
	total = n
	var ty := String(cfg.get("type", "auto"))
	types.assign(["zero", "zero", "val", "kate"] if not TYPES.has(ty) else [ty])
	changed.emit()


static func _find_model(n: Node) -> Node3D:
	for c in n.get_children():
		if c is Node3D:
			var nm := String(c.name).to_lower()
			if MODEL_NAMES.any(func(w): return nm.contains(w)):
				return c
			var r := _find_model(c)
			if r:
				return r
	return null


func flying() -> int:
	return planes.size()


func on_deck() -> int:
	return maxi(total - planes.size() - _queue, 0)


func launch(n: int) -> void:
	n = mini(n, on_deck())
	if n <= 0:
		message.emit("甲板に出せる機がありません")
		return
	_queue += n
	message.emit("艦載機 %d 機、発艦！" % n)
	changed.emit()


func recall() -> void:
	_queue = 0
	for p in planes:
		p.home = true
		p.target = null
		if p.st == St.DIVE:
			p.st = St.FLY
	message.emit("全機、着艦せよ" if not planes.is_empty() else "飛んでいる機はありません")
	changed.emit()


func attack(t: Node3D) -> void:
	var n := 0
	for p in planes:
		if p.bombs > 0 and not p.home and p.st in [St.FLY, St.ROLL]:
			p.target = t
			n += 1
	message.emit("%d 機で%sを攻撃" % [n, NavalGuns.target_name(t)] if n > 0 else "爆弾を持って飛んでいる機がありません (着艦すると積み直します)")
	changed.emit()


## 甲板の上の、滑走の始まりと着艦の点 (船の座標の z)
func _z_start() -> float:
	return lerpf(float(deck.z0), float(deck.z1), 0.8)


func _z_touch() -> float:
	return lerpf(float(deck.z0), float(deck.z1), 0.82)


func _spawn() -> void:
	var p := AirPlane.new()
	_id += 1
	p.id = _id
	p.type = types[_launched % types.size()]
	_launched += 1
	var d: Dictionary = TYPES[p.type]
	if _model and is_instance_valid(_model):
		var m := _model.duplicate() as Node3D
		m.transform = ShipAppendages.rel_xf(_model, ship)
		m.position = Vector3.ZERO
		p.add_child(m)
	else:
		var mi := MeshInstance3D.new()
		mi.mesh = PlaneBuilder.build(p.type)
		mi.position.y = 0.17 * float(d.len)
		p.add_child(mi)
	p.bombs = d.n
	p.deck = Vector3(0, deck.y, _z_start())
	planes.append(p)
	add_child(p)
	changed.emit()


func _process(delta: float) -> void:
	if ship == null or not is_instance_valid(ship) or deck.is_empty():
		return
	var dt := minf(delta, 0.1)
	_cool -= dt
	if _queue > 0 and _cool <= 0.0 and not planes.any(func(p): return p.st in [St.ROLL, St.TRAP, St.APPROACH] and (p.st != St.APPROACH or p.leg > 0)):
		_queue -= 1
		_cool = 2.0
		_spawn()
	if planes.is_empty():
		return
	var xf := ship.get_global_transform_interpolated()
	var f := -xf.basis.z
	var sp := atan2(f.x, -f.z)   # 船の向き (北 = 0、時計回り)
	var wind := ocean.wind_velocity() if ocean else Vector3.ZERO
	wind.y = 0.0
	for p: AirPlane in planes.duplicate():
		_step(p, xf, sp, wind, dt)


func _step(p: AirPlane, xf: Transform3D, sp: float, wind: Vector3, dt: float) -> void:
	var d: Dictionary = TYPES[p.type]
	p.t += dt
	match p.st:
		St.ROLL:
			_roll(p, d, xf, sp, wind, dt)
			return
		St.TRAP:
			# 着艦ワイヤー: 約 45 m で止まり、しばらくして格納庫へ
			p.dv = maxf(p.dv - 22.0 * dt, 0.0)
			p.deck.z -= p.dv * dt
			_on_deck(p, xf)
			if p.dv <= 0.0 and p.t > 5.0:
				_remove(p)
			return
		St.CRASH:
			_remove(p)
			return
	var pos := p.position
	var want_psi := p.psi
	var want_gam := 0.0
	var want_v: float = d.cruise
	var c := xf.origin
	if p.target and not is_instance_valid(p.target):
		p.target = null
	if p.st == St.FLY and p.home and planes.all(func(q): return q == p or q.st != St.APPROACH):
		p.st = St.APPROACH
		p.leg = 0
	elif p.st == St.FLY and p.target and p.bombs <= 0:
		p.target = null
	match p.st:
		St.FLY:
			var alt := 350.0 + 60.0 * (p.id % 5)
			if p.target:
				# 目標の上空へ。高さは急降下の角度に合わせる
				alt = 1500.0 if float(d.dive) > 45.0 else 900.0
				var g := p.target.global_position + NavalGuns.target_velocity(p.target) * 10.0
				var to := g - pos
				var h := Vector2(to.x, to.z).length()
				want_psi = atan2(to.x, -to.z)
				if pos.y > 0.75 * alt and h < pos.y / tan(deg_to_rad(d.dive)) * 1.1 + 100.0 and absf(wrapf(want_psi - p.psi, -PI, PI)) < 0.3:
					p.st = St.DIVE
					p.t = 0.0
				elif h < 900.0 and absf(wrapf(want_psi - p.psi, -PI, PI)) > 1.0:
					want_psi = p.psi   # 近すぎて回れない: いったん離れる
			else:
				# 船のまわりを左回りに回って待つ
				var R := maxf(1100.0, 3.0 * p.v * p.v / G) + 90.0 * (p.id % 5)
				var q := Vector2(pos.x - c.x, pos.z - c.z)
				var out := atan2(q.x, -q.y)
				want_psi = out - PI * 0.5 - clampf((q.length() - R) / R, -0.9, 0.9)
			want_gam = clampf((alt - pos.y) / 400.0, -0.2, 0.3)
		St.DIVE:
			_dive(p, d, dt)
			want_v = d.vmax
			if p.st != St.DIVE:
				want_gam = 0.4
			else:
				var g := _aim_point(p)
				var to := g - pos
				want_psi = atan2(to.x, -to.z)
				want_gam = atan2(to.y, Vector2(to.x, to.z).length())
		St.APPROACH:
			var r := _approach(p, d, xf, sp, wind)
			if p.st == St.TRAP:
				return
			want_psi = r[0]
			want_gam = r[1]
			want_v = r[2]
	# 曲がる: 傾きの上限 60° (爆撃・着艦は小さく)、横に傾く速さ 70°/秒
	var e := wrapf(want_psi - p.psi, -PI, PI)
	var lim := 1.05 if p.st != St.APPROACH else 0.6
	p.bank = move_toward(p.bank, clampf(e * 2.0 * minf(p.v / 40.0, 2.0), -lim, lim), 1.2 * dt)
	p.psi = wrapf(p.psi + G * tan(p.bank) / maxf(p.v, 15.0) * dt, -PI, PI)
	# 上り下り: 上る速さの上限と、失速
	var vmin := 0.85 * float(d.vto)
	if want_gam > 0.0:
		want_gam = minf(want_gam, float(d.climb) / maxf(p.v, 1.0) * 1.3)
	if p.v < vmin:
		want_gam = minf(want_gam, -0.5 * (vmin - p.v) / vmin * 2.0)
	p.gam = move_toward(p.gam, want_gam, 2.5 * G / maxf(p.v, 20.0) * dt * (0.5 if p.v < vmin else 1.0))
	var acc := clampf((want_v - p.v) * 0.6, -4.0, float(d.acc) if not d.has("cat") else 8.0) - G * sin(p.gam) * (0.55 if p.st == St.DIVE else 0.25)
	p.v = clampf(p.v + acc * dt, 5.0, float(d.vmax) * 1.15)
	p.position = pos + (p.dir() * p.v + wind) * dt
	_pose(p)
	var sea := ocean.height_at(p.position.x, p.position.z) if ocean and p.position.y < 10.0 else -1.0
	if p.position.y < sea:
		var wet := guns == null or Terrain.wet(guns.terrain, p.position)
		if fx and wet:
			fx.splash(Vector3(p.position.x, sea, p.position.z), 150.0)
		elif fx:
			fx.explosion(p.position, 30.0)
		message.emit("%sが%sに落ちました%s" % [d.name, "海" if wet else "地面", "（船を風上へ向けて速く走ると、短く飛び立てます）" if p.t < 15.0 and p.leg == 0 else ""])
		total = maxi(total - 1, 0)
		p.st = St.CRASH


func _pose(p: AirPlane) -> void:
	p.basis = Basis(Vector3.UP, -p.psi) * Basis(Vector3.RIGHT, p.gam + 0.03) * Basis(Vector3.BACK, -p.bank)


func _on_deck(p: AirPlane, xf: Transform3D) -> void:
	p.position = xf * p.deck
	p.basis = xf.basis.orthonormalized()


func _roll(p: AirPlane, d: Dictionary, xf: Transform3D, sp: float, wind: Vector3, dt: float) -> void:
	var f := -xf.basis.z
	var head := ship.linear_velocity.dot(f) - wind.dot(f)   # 甲板に吹く向かい風
	p.v = p.dv + head
	p.dv += float(d.acc) * maxf(1.0 - pow(maxf(p.v, 0.0) / float(d.vmax), 2.0), 0.2) * dt
	p.deck.z -= p.dv * dt
	_on_deck(p, xf)
	p.psi = sp
	var off: bool = p.deck.z < float(deck.z0)
	if p.v >= float(d.vto) * 1.03 or off:
		p.st = St.FLY
		p.t = 0.0
		p.gam = 0.06 if p.v >= float(d.vto) else 0.0
		p.v = maxf(p.v, 5.0)
		p.set_meta("ran", _z_start() - p.deck.z)
		changed.emit()


func _aim_point(p: AirPlane) -> Vector3:
	var h := maxf(p.position.y, 0.0)
	var fall := h / maxf(-p.dir().y * p.v, 20.0)
	return p.target.global_position + NavalGuns.target_velocity(p.target) * minf(fall, 12.0) + Vector3(0, 0.12 * h, 0) if p.target else p.position + p.dir() * 1000.0


## 急降下: 今落としたら当たる所を計算し、目標を越える瞬間に落とす
func _dive(p: AirPlane, d: Dictionary, _dt: float) -> void:
	if p.target == null or p.position.y < 250.0:
		p.st = St.FLY
		p.t = 100.0
		return
	if p.position.y > 900.0:
		return
	var v := p.dir() * p.v
	var q := p.position
	var time := 0.0
	while q.y > 2.0 and time < 20.0:
		var n := Ballistics.step(q, v, NavalGuns.BOMB_K, 0.1)
		q = n[0]
		v = n[1]
		time += 0.1
	var g := p.target.global_position + NavalGuns.target_velocity(p.target) * time
	var fwd := Vector3(sin(p.psi), 0, -cos(p.psi))
	var ahead := (g - q).dot(fwd)
	if ahead > 0.0 and p.position.y > 320.0:
		return
	if absf(ahead) < 150.0:
		for i in p.bombs:
			var side := fwd.cross(Vector3.UP) * (float(i) - 0.5 * float(p.bombs - 1)) * 5.0
			guns.add_bomb(p.position + side, p.dir() * p.v + Vector3(randfn(0.0, 1.0), 0, randfn(0.0, 1.0)), d.bomb, d.tnt)
		p.bombs = 0
	p.st = St.FLY
	p.t = 100.0


## 着艦: [向き, 上る角, 速さ]
func _approach(p: AirPlane, d: Dictionary, xf: Transform3D, sp: float, wind: Vector3) -> Array:
	var f := Vector3(sin(sp), 0, -cos(sp))
	var side := f.cross(Vector3.UP)
	var touch := xf * Vector3(0, deck.y, _z_touch())
	var rel := p.position - touch
	var back := -rel.dot(f)      # 着艦する点までの前後の距離 (後ろが正)
	var lat := rel.dot(side)     # 右へのずれ
	var va: float = d.vto * 1.25
	var far := maxf(1800.0, 25.0 * va)
	if p.leg == 0:
		# 船の後ろ far の点へ回り込む
		var g := touch - f * far * 1.35
		var to := g - p.position
		if (Vector2(to.x, to.z).length() < maxf(350.0, 4.0 * p.v) or (back > far * 0.8 and absf(lat) < 200.0)) and back > far * 0.6:
			p.leg = 1
		return [atan2(to.x, -to.z), clampf((touch.y + far * GLIDE - p.position.y) / 300.0, -0.15, 0.2), lerpf(d.cruise, va, 0.5)]
	# 船と一緒に動く中心線の上に乗る。横風の分は機首を振って打ち消す
	var v2 := Vector2(maxf(p.v, 20.0), 0)
	var cross := (wind - ship.linear_velocity).dot(side)
	var psi := sp + clampf(-lat / maxf(0.35 * back, 90.0), -0.5, 0.5) - asin(clampf(cross / v2.x, -0.5, 0.5))
	var closing := maxf(p.v + (wind - ship.linear_velocity).dot(f), 5.0)
	var want_y := touch.y + maxf(back, 0.0) * GLIDE
	var gam := clampf((-GLIDE * closing + (want_y - p.position.y) * 0.5) / maxf(p.v, 1.0), -0.2, 0.12)
	if back < 6.0:
		if absf(lat) < maxf(float(deck.half), 6.0) and absf(p.position.y - touch.y) < 4.0:
			p.st = St.TRAP
			p.t = 0.0
			p.dv = closing
			p.deck = xf.affine_inverse() * p.position
			p.deck.y = deck.y
			message.emit("%s、着艦しました" % d.name)
		elif back < -40.0:
			p.leg = 0   # やり直し
			message.emit("%s、着艦やり直し" % d.name)
		return [sp, 0.1, d.cruise]
	return [psi, gam, va]


func _remove(p: AirPlane) -> void:
	planes.erase(p)
	p.queue_free()
	changed.emit()


func geo_rebase(sh: Geo.Shift) -> void:
	for p in planes:
		p.position = sh.v3(p.position)
