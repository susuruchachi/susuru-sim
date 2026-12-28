class_name ArmsLight
extends Node3D
## 砲の光が船体を照らす: 発射中のレーザー、砲口の炎、船体に当たった光線と爆発。影は付けない。
## 点の光をいくつか使い回し、多すぎるときは近いもの同士をまとめる。

## 画質「船の明かり」(少・中・多) ごとの光の数: [光線の分, 炎の分]
const COUNT := [[2, 1], [4, 1], [6, 2]]
const BEAM_GLOW := 30.0      # 光線の表面の明るさ (日差しは真昼で 3 くらい)
const FIRE_GLOW := 8.0       # 砲口の炎・爆発の明るさ
const NEAR := 0.06           # この近さ (船の長さに対して) の光は、同じ砲塔のものとして先にまとめる
const MOST := 14             # そのあとの数の上限 (強い順)

var _beam: Array[OmniLight3D] = []
var _fire: Array[OmniLight3D] = []


func _init(quality := 2) -> void:
	var n: Array = COUNT[clampi(quality, 0, 2)]
	for i in n[0] + n[1]:
		var l := OmniLight3D.new()
		l.shadow_enabled = false
		l.visible = false
		# 光線は長い棒なので、明るさは距離に反比例する。炎は 2 乗に反比例
		l.omni_attenuation = 1.0 if i < n[0] else 2.0
		add_child(l)
		(_beam if i < n[0] else _fire).append(l)


## beams, sparks: SpaceArms の光線と火花。size = 船の長さ、eye = 目の慣れ (FlameLight.eye)
func update(beams: Array[Dictionary], sparks: Array[Dictionary], size: float, eye: float) -> void:
	var lines := []
	var fires := []
	for b in beams:
		var k := 1.0 - pow(b.t / b.life, 2.0)
		if b.tip != null:
			# 砲口の少し先。甲板や艦橋から見える所
			_put(lines, b.p + b.d * minf(2.0 + 0.03 * size, b.len * 0.5), b.col, BEAM_GLOW * b.w * k, size)
		elif b.hit:
			_put(fires, b.p + b.d * (b.len - 2.0 - b.w * 3.0), b.col, FIRE_GLOW * 4.0 * k * maxf(b.w * b.w * 4.0, 1.0), size)
	for s in sparks:
		if s.lit > 0.0 and s.p.length() < size * 1.5:
			_put(fires, s.p, s.glow, FIRE_GLOW * 0.5 * s.lit * s.lit * pow(1.0 - s.t / s.life, 2.0), size)
	_show(_beam, lines, eye, size)
	_show(_fire, fires, eye, size)


static func _put(to: Array, p: Vector3, c: Color, w: float, size: float) -> void:
	if w <= 0.001:
		return
	for i in to.size():
		if p.distance_to(to[i].pos) < NEAR * size:
			var t: float = w / (to[i].w + w)
			to[i].pos = (to[i].pos as Vector3).lerp(p, t)
			to[i].color = (to[i].color as Color).lerp(c, t)
			to[i].w += w
			return
	to.append({"pos": p, "color": c, "w": w, "by": {}})


static func _show(lamps: Array[OmniLight3D], pts: Array, eye: float, size: float) -> void:
	if pts.size() > MOST:
		pts.sort_custom(func(a, b): return a.w > b.w)
		pts.resize(MOST)
	if not pts.is_empty():
		pts = FlameLight.merge(pts, lamps.size())
	for i in lamps.size():
		var l := lamps[i]
		l.visible = i < pts.size()
		if l.visible:
			l.position = pts[i].pos
			l.light_color = pts[i].color
			l.light_energy = pts[i].w * eye
			l.omni_range = clampf(size * 0.6, 20.0, FlameLight.MAX_RANGE)
