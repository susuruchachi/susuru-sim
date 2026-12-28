class_name FlameLight
extends Node3D
## ロケット・アフターバーナーの炎が出す光。機体・滑走路・地面・海を照らす。
## 炎は細長い光る棒なので、軸の上に点の光を並べて表す。影は付けない (影の無い点光源は描き直しが増えず軽い)。
## 光る点が多すぎるときは、近いもの同士を強さの重みでまとめる。

## 画質「船の明かり」(少・中・多) ごとの、1 機の光の数の上限
const MAX_LIGHTS: Array[int] = [2, 4, 6]
## 炎 1 本を代表する点: [根元からの位置 (炎の長さの割合), 強さの割合]
const POINTS := [[0.3, 0.55], [0.7, 0.45]]
## この明るさまで届くとみなす (日差しは真昼で 3 くらい)
const E_MIN := 0.01
const MAX_RANGE := 300.0

var _lamps: Array = []     # [OmniLight3D, {炎の番号: 強さ}]


## flames: [{pos, dir (噴く向き), len, r, glow (炎の表面の明るさ), color}]
func setup(flames: Array, quality: int) -> void:
	var pts := []
	for i in flames.size():
		var f: Dictionary = flames[i]
		# 横から見た炎の面積 × 明るさ = 光の強さ (1 m 離れた所の照度)
		var power: float = f.glow * 2.0 * f.r * f.len
		for p: Array in POINTS:
			pts.append({"pos": f.pos + f.dir * (f.len * p[0]), "color": f.color, "w": power * p[1], "by": {i: power * p[1]}})
	for p in merge(pts, MAX_LIGHTS[clampi(quality, 0, 2)]):
		var l := OmniLight3D.new()
		l.position = p.pos
		l.light_color = p.color
		l.omni_attenuation = 2.0
		l.omni_range = clampf(sqrt(p.w / E_MIN), 5.0, MAX_RANGE)
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_lamps.append([l, p.by])


## 近いもの同士をまとめて n 個以下にする (強さの合計は変えない)
static func merge(pts: Array, n: int) -> Array:
	var out := pts.duplicate()
	while out.size() > maxi(n, 1):
		var best := INF
		var bi := 0
		var bj := 1
		for i in out.size():
			for j in range(i + 1, out.size()):
				var d: float = out[i].pos.distance_squared_to(out[j].pos)
				if d < best:
					best = d
					bi = i
					bj = j
		var a: Dictionary = out[bi]
		var b: Dictionary = out[bj]
		var t: float = b.w / maxf(a.w + b.w, 1e-6)
		var by: Dictionary = a.by.duplicate()
		for k in b.by:
			by[k] = by.get(k, 0.0) + b.by[k]
		out[bi] = {"pos": a.pos.lerp(b.pos, t), "color": a.color.lerp(b.color, t), "w": a.w + b.w, "by": by}
		out.remove_at(bj)
	return out


## power: 炎ごとの今の強さ (0〜1、ゆらぎ込み)
func update(power: PackedFloat32Array) -> void:
	var k := eye(self)
	for it: Array in _lamps:
		var l: OmniLight3D = it[0]
		var e := 0.0
		for i: int in it[1]:
			e += it[1][i] * power[i]
		l.light_energy = e * k
		l.visible = e > 0.001


## 暗い所では目 (露出) が慣れて明るく写る。炎を見ている間はそこまで慣れないので、真昼 (0.5) から上がった分を少し戻す
static func eye(n: Node3D) -> float:
	if n.is_inside_tree():
		var w := n.get_world_3d()
		var env := w.environment if w.environment else w.fallback_environment
		if env:
			return pow(clampf(env.tonemap_exposure / 0.5, 1.0, 8.0), -0.5)
	return 1.0


## 炎の色が変わったとき、全部の光の色を合わせる
func tint(c: Color) -> void:
	for it: Array in _lamps:
		(it[0] as OmniLight3D).light_color = c
