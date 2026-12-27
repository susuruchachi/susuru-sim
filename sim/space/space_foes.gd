class_name SpaceFoes
extends RefCounted
## 演習の敵の、種類ごとの性能と形。数字は前の宇宙船シム (29-weapons.js ENEMY_CLASSES・PRACTICE_DIFFICULTIES) と同じ。
## size: 長さ・幅・高さ [m]、cal: 口径 [mm]、range・standoff [m]、ikn: 最高の速さ [IKn]、rel: 近づく・回る速さ [m/s]、tau: 向きを変えるのにかかる時間 [s]

const CLASSES := {
	"bb": {"label": "戦艦", "size": [250.0, 34.0, 30.0], "color": Color("c0392b"), "hp": 900.0, "guns": 6, "cal": [356, 460], "types": ["ap", "he"], "reload": [22, 30], "range": 40000.0, "ikn": [32, 36], "rel": 600.0, "tau": 3.0, "standoff": [15000, 25000]},
	"cv": {"label": "空母", "size": [280.0, 42.0, 26.0], "color": Color("3f8cff"), "hp": 700.0, "guns": 2, "cal": [100, 130], "types": ["he", "pulse"], "reload": [5, 7], "range": 14000.0, "ikn": [32, 36], "rel": 600.0, "tau": 3.0, "standoff": [22000, 30000], "planes": 10},
	"ca": {"label": "重巡洋艦", "size": [195.0, 22.0, 20.0], "color": Color("e67e22"), "hp": 450.0, "guns": 4, "cal": [203, 254], "types": ["ap", "he", "rail"], "reload": [12, 16], "range": 30000.0, "ikn": [35, 40], "rel": 800.0, "tau": 2.5, "standoff": [10000, 18000], "missile": [70, 100, 2, 28000]},
	"cl": {"label": "軽巡洋艦", "size": [165.0, 17.0, 16.0], "color": Color("f1c40f"), "hp": 260.0, "guns": 4, "cal": [140, 155], "types": ["he", "coil", "pulse"], "reload": [7, 10], "range": 25000.0, "ikn": [38, 44], "rel": 1000.0, "tau": 2.0, "standoff": [7000, 13000], "missile": [60, 90, 1, 24000]},
	"dd": {"label": "駆逐艦", "size": [118.0, 11.0, 10.0], "color": Color("1abc9c"), "hp": 140.0, "guns": 2, "cal": [100, 130], "types": ["he", "coil", "pulse"], "reload": [4, 6], "range": 16000.0, "ikn": [42, 50], "rel": 1300.0, "tau": 1.5, "standoff": [4000, 8000], "missile": [50, 80, 1, 20000]},
	"ac": {"label": "対艦攻撃機", "size": [20.0, 15.0, 4.0], "color": Color("d35eff"), "hp": 30.0, "guns": 1, "cal": [75, 120], "types": ["rail", "xray"], "reload": [3, 5], "range": 6000.0, "ikn": [90, 110], "rel": 4000.0, "tau": 0.4, "standoff": [1000, 3000], "missile": [40, 60, 1, 9000]},
	"ms": {"label": "ミサイル", "size": [9.0, 1.2, 1.2], "color": Color("ffa040"), "hp": 14.0, "guns": 0, "cal": [0, 0], "types": ["he"], "reload": [1, 1], "range": 0.0, "ikn": [150, 150], "rel": 1800.0, "tau": 0.9, "standoff": [0, 0]},
}
const LEVELS := {
	"easy": {"label": "やさしい", "weights": {"ca": 1.0, "cl": 3.0, "dd": 5.0, "ac": 3.0}, "dmg": 0.6, "count": 30},
	"normal": {"label": "ふつう", "weights": {"bb": 1.0, "cv": 0.5, "ca": 2.0, "cl": 3.0, "dd": 4.0, "ac": 3.0}, "dmg": 1.0, "count": 45},
	"hard": {"label": "むずかしい", "weights": {"bb": 3.0, "cv": 1.2, "ca": 4.0, "cl": 3.0, "dd": 3.0, "ac": 4.0}, "dmg": 1.5, "count": 45},
	"extreme": {"label": "激戦", "weights": {"bb": 6.0, "cv": 2.5, "ca": 5.0, "cl": 3.0, "dd": 2.0, "ac": 5.0}, "dmg": 2.2, "count": 60},
}
## 艦の上の物: 箱 [前後, 長さ, 幅, 高さ]、砲塔 [前後, 高さ, 向き] (どれも船体に対する割合。前が +)
const SHAPES := {
	"bb": {"sup": [[0.06, 0.26, 0.62, 0.3], [0.1, 0.1, 0.42, 0.62], [0.11, 0.05, 0.3, 0.9], [-0.14, 0.12, 0.5, 0.26], [-0.02, 0.05, 0.14, 0.7], [-0.1, 0.05, 0.12, 0.7]], "tur": [[0.3, 0.0, 1], [0.21, 0.09, 1], [-0.26, 0.09, -1], [-0.35, 0.0, -1]], "ts": 0.5, "bl": 0.085},
	"ca": {"sup": [[0.08, 0.22, 0.6, 0.3], [0.12, 0.08, 0.4, 0.62], [-0.12, 0.1, 0.5, 0.24], [0.0, 0.05, 0.14, 0.7], [-0.07, 0.04, 0.13, 0.7]], "tur": [[0.31, 0.0, 1], [0.22, 0.1, 1], [-0.3, 0.0, -1]], "ts": 0.48, "bl": 0.07},
	"cl": {"sup": [[0.08, 0.2, 0.55, 0.28], [0.12, 0.07, 0.38, 0.56], [-0.12, 0.08, 0.45, 0.22], [0.0, 0.04, 0.14, 0.7], [-0.08, 0.04, 0.12, 0.7]], "tur": [[0.33, 0.0, 1], [0.25, 0.1, 1], [-0.27, 0.1, -1], [-0.35, 0.0, -1]], "ts": 0.4, "bl": 0.055},
	"dd": {"sup": [[0.14, 0.14, 0.6, 0.3], [0.17, 0.06, 0.42, 0.6], [0.02, 0.05, 0.16, 0.7], [-0.08, 0.05, 0.14, 0.7]], "tur": [[0.34, 0.0, 1], [-0.24, 0.1, -1], [-0.34, 0.0, -1]], "ts": 0.42, "bl": 0.06},
	"cv": {"sup": [[0.0, 0.96, 1.18, 0.08], [-0.02, 0.8, 0.9, 0.06]], "tur": [], "ts": 0.0, "bl": 0.0},
}

static var _mesh := {}


static func mesh(cls: String) -> ArrayMesh:
	if _mesh.has(cls):
		return _mesh[cls]
	var c: Dictionary = CLASSES[cls]
	var L: float = c.size[0]
	var W: float = c.size[1]
	var H: float = c.size[2]
	var col := Color(0.49, 0.53, 0.58).lerp(c.color, 0.3)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)      # 角ばった面のまま
	if cls == "ms":
		AircraftBuilder._rod(st, Vector3(0, 0, L * 0.5), Vector3(0, 0, -L * 0.5), W * 0.5, col)
		AircraftBuilder._slab(st, Vector3(0, 0, L * 0.42), Vector3(W * 2.4, W * 0.15, L * 0.14), col)
		AircraftBuilder._slab(st, Vector3(0, 0, L * 0.42), Vector3(W * 0.15, W * 2.4, L * 0.14), col)
	elif cls == "ac":
		_hull(st, W * 0.16, H * 0.55, L, col)
		for sx in [-1.0, 1.0]:
			for y in [-1.0, 1.0]:
				var o := Vector3(0, y * H * 0.04, 0)
				AircraftBuilder._quad(st, [o + Vector3(0, 0, -L * 0.18), o + Vector3(sx * W * 0.5, 0, L * 0.28), o + Vector3(sx * W * 0.5, 0, L * 0.36), o + Vector3(0, 0, L * 0.4)], col)
		AircraftBuilder._slab(st, Vector3(0, H * 0.45, L * 0.38), Vector3(W * 0.03, H * 0.9, L * 0.2), col)
	else:
		_hull(st, W, H * 0.42, L, col)
		var deck := H * 0.21
		var s: Dictionary = SHAPES[cls]
		for b: Array in s.sup:
			AircraftBuilder._slab(st, Vector3(0, deck + H * b[3] * 0.5, -L * b[0]), Vector3(W * b[2], H * b[3], L * b[1]), col * 1.08)
		if cls == "cv":
			AircraftBuilder._slab(st, Vector3(W * 0.5, deck + H * 0.3, -L * 0.08), Vector3(W * 0.16, H * 0.5, L * 0.14), col * 1.1)
			AircraftBuilder._slab(st, Vector3(W * 0.5, deck + H * 0.65, -L * 0.1), Vector3(W * 0.1, H * 0.3, L * 0.05), col * 1.1)
		var w: float = W * s.ts
		for t: Array in s.tur:
			var o := Vector3(0, deck + H * t[1], -L * t[0])
			AircraftBuilder._slab(st, o + Vector3(0, w * 0.2, 0), Vector3(w, w * 0.4, w * 1.2), col * 0.9)
			for x in [-0.22, 0.22]:
				var a := o + Vector3(x * w, w * 0.25, -t[2] * w * 0.5)
				AircraftBuilder._rod(st, a, a + Vector3(0, w * 0.05, -t[2] * L * s.bl), w * 0.05, col * 0.7)
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = 0.7
	m.metallic = 0.2
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.emission_enabled = true
	m.emission = (c.color as Color) * 0.2
	st.generate_normals()
	st.set_material(m)
	_mesh[cls] = st.commit()
	return _mesh[cls]


## 船の形の胴 (前が -Z で、先が細い)
static func _hull(st: SurfaceTool, W: float, H: float, L: float, col: Color) -> void:
	var secs := []
	for s in [[-0.5, 0.03, 0.75], [-0.38, 0.5, 0.95], [-0.2, 0.92, 1.0], [0.1, 1.0, 1.0], [0.38, 0.9, 1.0], [0.5, 0.62, 0.8]]:
		var x: float = W * 0.5 * s[1]
		var y: float = H * 0.5
		var z: float = L * s[0]
		secs.append([Vector3(-x, y, z), Vector3(x, y, z), Vector3(x * 0.6, -y * s[2], z), Vector3(-x * 0.6, -y * s[2], z)])
	for i in secs.size() - 1:
		for k in 4:
			var j := (k + 1) % 4
			AircraftBuilder._quad(st, [secs[i][k], secs[i][j], secs[i + 1][j], secs[i + 1][k]], col)
	AircraftBuilder._quad(st, secs[0], col)
	AircraftBuilder._quad(st, secs[-1], col * 0.4)


## 重み weights で種類を 1 つ選ぶ
static func pick(weights: Dictionary) -> String:
	var r: float = randf() * weights.values().reduce(func(a, b): return a + b, 0.0)
	for k: String in weights:
		r -= weights[k]
		if r <= 0.0:
			return k
	return "dd"
