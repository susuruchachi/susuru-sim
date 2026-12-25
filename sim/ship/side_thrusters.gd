class_name SideThrusters
extends RefCounted
## サイドスラスター: 船体を左右に貫くトンネルの中のスクリューで、船首 (バウ)・船尾 (スターン) を横へ押す。
## - 推力は出力 1 kW あたり約 120 N (トンネル式の実績で 100〜130 N/kW)
## - 船が走るとトンネルの出口の噴流が流されて効かなくなる。ここでは速さに比例して弱まり、約 7 ノットで 0
## - トンネルが水面から出ると、出た分だけ効かなくなる

const N_PER_KW := 120.0
## 効かなくなる速さ [m/s]
const FADE_SPEED := 3.5
## 止まった状態から全力になるまで 2 秒
const RATE := 0.5
const MAX_KW := 10000.0
const KEYS := ["bow", "stern"]
const LABELS := {"bow": "バウスラスター (船首)", "stern": "スターンスラスター (船尾)"}
const _WORDS := ["thruster", "スラスタ"]

## 付いているスラスター: {key, kw, pos (船の座標), dia, half_beam, cmd, key_cmd, out, force}
##   cmd = レバーの指示 (-1〜1、正 = 船のその端を右へ押す)、key_cmd = キーを押している間だけの指示 (NAN = なし)、
##   out = 実際の出力 (cmd に追いつく)、force = 今出ている横の力 [N]
var units: Array[Dictionary] = []
## 自動の出力 [kW]
var auto_kw := 0.0


## 自動の出力: 0.04·L² [kW] (全長 100 m で 400 kW、200 m で 1600 kW ほど)。ただし主機の推力の 2 割まで
static func default_kw(length: float, max_thrust: float) -> float:
	return clampf(minf(0.04 * length * length, 0.2 * max_thrust / N_PER_KW), 4.0, 5000.0)


## 名前にスラスターを含む部品の真ん中を、前後それぞれ集める: {"bow": Vector3, "stern": Vector3} (船の座標)
static func find_parts(ship: Node3D, visual: Node3D) -> Dictionary:
	var box := {}
	if visual:
		_find(visual, ship, box)
	var out := {}
	for k: String in box:
		out[k] = (box[k] as AABB).get_center()
	return out


static func _find(n: Node, ship: Node3D, box: Dictionary) -> void:
	for c in n.get_children():
		if not c is Node3D:
			continue
		var nm := String(c.name).to_lower()
		if not _WORDS.any(func(w): return nm.contains(w)):
			_find(c, ship, box)
			continue
		var tris := ShipAppendages.rel_xf(c, ship) * ModelLoader.collect_triangles(c)
		if tris.is_empty():
			continue
		var bb := AABB(tris[0], Vector3.ZERO)
		for p in tris:
			bb = bb.expand(p)
		var k := "bow" if bb.get_center().z < 0.0 else "stern"
		box[k] = (box[k] as AABB).merge(bb) if box.has(k) else bb


## cfg: {bow: bool, stern: bool, bow_kw, stern_kw} (kW は 0 = 自動)。
## 空なら自動: モデルにスラスターの部品があればその場所に付ける。内蔵の船は船首に付ける
func setup(ship: Ship, visual: Node3D, cfg: Dictionary) -> void:
	var old := units
	units = []
	auto_kw = default_kw(ship.hull_length, ship.max_thrust)
	var parts := find_parts(ship, visual) if ship.spec else {"bow": null}
	var draft := ship.hull_depth + ship.design_waterline
	for k: String in KEYS:
		if not bool(cfg.get(k, parts.has(k))):
			continue
		var kw := float(cfg.get(k + "_kw", 0.0))
		if kw <= 0.0:
			kw = auto_kw
		var pos := Vector3(0.0, ship.design_waterline - 0.55 * draft, (-0.4 if k == "bow" else 0.4) * ship.hull_length)
		var part = parts.get(k)
		# 部品が水面より上なら (操作盤など) 場所には使わない
		if part is Vector3 and part.y < ship.design_waterline and absf(part.z) < 0.6 * ship.hull_length:
			pos = Vector3(0.0, part.y, part.z)
		if ship.place.has("thr_" + k):
			pos = ship.place["thr_" + k]
		var u := {"key": k, "kw": kw, "pos": pos, "dia": clampf(2.0 * sqrt(kw / 1000.0), 0.1, 0.5 * draft),
			"half_beam": half_beam(ship, pos.z), "cmd": 0.0, "key_cmd": NAN, "out": 0.0, "force": 0.0}
		for o in old:
			if o.key == k:
				u.cmd = o.cmd
				u.out = o.out
		units.append(u)


## 前後の位置 z での、水面より下の船体の幅の半分
static func half_beam(ship: Ship, z: float) -> float:
	var x := 0.0
	var t := ship.hull_tris
	for i in range(0, t.size() - 2, 3):
		for e in 3:
			var a := t[i + e]
			var b := t[i + (e + 1) % 3]
			if (a.z - z) * (b.z - z) > 0.0 or is_equal_approx(a.z, b.z):
				continue
			var p := a.lerp(b, (z - a.z) / (b.z - a.z))
			if p.y <= ship.design_waterline + 0.05:
				x = maxf(x, absf(p.x))
	return x if x > 0.0 else 0.5 * ship.hull_beam


## 今の設定を全部の項目で返す (画面に出すため)
func resolved(cfg: Dictionary) -> Dictionary:
	var out := {"bow_kw": float(cfg.get("bow_kw", 0.0)), "stern_kw": float(cfg.get("stern_kw", 0.0))}
	for k: String in KEYS:
		out[k] = get_unit(k).size() > 0
	return out


## 付いていなければ空
func get_unit(key: String) -> Dictionary:
	for u in units:
		if u.key == key:
			return u
	return {}


func follow(delta: float) -> void:
	for u in units:
		var want: float = u.cmd if is_nan(u.key_cmd) else u.key_cmd
		u.out = move_toward(u.out, clampf(want, -1.0, 1.0), RATE * delta)


## 前後の速さ u_fwd [m/s] で走っているときの効き (1 = 止まっているとき)
static func speed_factor(u_fwd: float) -> float:
	return clampf(1.0 - absf(u_fwd) / FADE_SPEED, 0.0, 1.0)


## 横の力 Y [N] と回頭モーメント N [N·m] (MMG の座標、船体中央まわり。右・右回頭が正)、z に Y×高さ [N·m]
func forces(xf: Transform3D, ocean: Ocean, u_fwd: float) -> Vector3:
	var out := Vector3.ZERO
	var k := speed_factor(u_fwd)
	for u in units:
		u.force = 0.0
		if absf(u.out) < 1.0e-3 or k <= 0.0:
			continue
		var pos: Vector3 = u.pos
		var wet := clampf(0.5 - ocean.signed_height(xf * pos) / float(u.dia), 0.0, 1.0)
		var f: float = u.out * u.kw * N_PER_KW * k * wet
		u.force = f
		out += Vector3(f, -pos.z * f, pos.y * f)
	return out
