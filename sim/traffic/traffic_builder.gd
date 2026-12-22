class_name TrafficBuilder
## ほかの船 (AI 船) の見た目を、コードだけで組み立てる。船ごとに 1 つのメッシュ (描画 1 回) にまとめ、
## 色は頂点色で付ける (材質は全船で共用)。古い Intel の内蔵 GPU でも何隻も出せるよう、三角形は数百枚に抑える。
## 座標: 船首 = -Z、水線 = y 0、右舷 = +X (自船と同じ)。

## 船の種類: 名前, 全長 L [m], 幅 B, 喫水 T, 乾舷 F, 航海速力 [ノット], 方形係数 Cb
const TYPES := {
	"container": {"name": "コンテナ船", "L": 200.0, "B": 30.0, "T": 10.5, "F": 9.0, "kn": 18.0, "cb": 0.65},
	"tanker": {"name": "タンカー", "L": 240.0, "B": 42.0, "T": 13.0, "F": 7.0, "kn": 13.5, "cb": 0.82},
	"bulk": {"name": "ばら積み船", "L": 180.0, "B": 30.0, "T": 10.0, "F": 7.0, "kn": 13.0, "cb": 0.80},
	"ferry": {"name": "フェリー", "L": 160.0, "B": 26.0, "T": 6.5, "F": 9.0, "kn": 20.0, "cb": 0.58},
	"coaster": {"name": "内航貨物船", "L": 75.0, "B": 12.5, "T": 4.5, "F": 3.0, "kn": 11.5, "cb": 0.72},
	"fishing": {"name": "漁船", "L": 22.0, "B": 5.5, "T": 2.0, "F": 1.4, "kn": 9.0, "cb": 0.50},
	"tug": {"name": "タグボート", "L": 32.0, "B": 10.0, "T": 4.0, "F": 2.0, "kn": 12.0, "cb": 0.55},
	"warship": {"name": "軍艦", "L": 150.0, "B": 17.4, "T": 5.5, "F": 6.0, "kn": 20.0, "cb": 0.50},
}

const BOTTOM := Color(0.55, 0.13, 0.1)
const GREY := Color(0.42, 0.46, 0.49)
const WINDOW := Color(0.08, 0.1, 0.13)

static var _mat: StandardMaterial3D


static func material() -> StandardMaterial3D:
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.vertex_color_use_as_albedo = true
		_mat.roughness = 0.75
		# 面の向き (表裏) を気にせず両面を描く (裏から見た面は法線を裏返して照らされる)
		_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _mat


## 種類 type の船の見た目。rng で色・積み荷を変える
static func build(type: String, rng: RandomNumberGenerator) -> MeshInstance3D:
	var d: Dictionary = TYPES[type]
	var L: float = d["L"]
	var B: float = d["B"]
	var T: float = d["T"]
	var F: float = d["F"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hull_col: Color = [Color(0.12, 0.16, 0.22), Color(0.1, 0.25, 0.35), Color(0.55, 0.12, 0.1),
		Color(0.15, 0.3, 0.2), Color(0.2, 0.2, 0.22)][rng.randi() % 5]
	var white := Color(0.9, 0.9, 0.88)
	var fine := 0.25 if d["cb"] < 0.7 else 0.14   # 船首の細くなる長さ (全長の割合)
	match type:
		"ferry":
			hull_col = white
		"fishing":
			hull_col = [white, Color(0.2, 0.35, 0.6), Color(0.85, 0.85, 0.7)][rng.randi() % 3]
		"warship":
			hull_col = GREY
		"tug":
			hull_col = [Color(0.1, 0.1, 0.12), Color(0.6, 0.15, 0.1)][rng.randi() % 2]
	_hull(st, L, B, T, F, fine, hull_col)
	var deck := F
	match type:
		"container":
			# 船橋は後ろから 1/4 (今の大型コンテナ船は前寄りもあるが一般的な配置)、前後に積み荷
			var zb := 0.22 * L
			_house(st, Vector3(0, deck, zb), Vector3(B * 0.9, 16.0, 12.0), white, 5)
			_box(st, Vector3(0, deck + 16.5, zb), Vector3(B, 0.6, 5.0), white)
			_box(st, Vector3(0, deck + 3.0, 0.43 * L), Vector3(4.0, 6.0, 5.0), Color(0.15, 0.15, 0.15))
			var bays := int(L * 0.62 / 13.0)
			for i in bays:
				var z := -0.38 * L + i * 13.0 + 6.5
				if absf(z - zb) < 10.0:
					continue
				var rows := int(B / 2.5) - 1
				var tiers := 2 + rng.randi() % 3
				for rw in rows:
					var h := 2.6 * (tiers + (rng.randi() % 2 if absf(rw - rows * 0.5) < rows * 0.35 else 0))
					var c := Color.from_hsv(rng.randf(), 0.55, 0.4 + 0.4 * rng.randf())
					_box(st, Vector3((rw - (rows - 1) * 0.5) * 2.5, deck + h * 0.5, z), Vector3(2.4, h, 12.2), c)
		"tanker", "bulk":
			var zb := 0.4 * L
			_house(st, Vector3(0, deck, zb), Vector3(B * 0.75, 14.0, 14.0), white, 5)
			_box(st, Vector3(0, deck + 14.5, zb), Vector3(B * 0.95, 0.6, 5.0), white)
			_funnel(st, Vector3(0, deck + 14.0, zb + 9.0), Vector2(6.0, 7.0), 8.0, Color(0.1, 0.1, 0.1))
			if type == "tanker":
				# 甲板の配管と中央の通路
				_box(st, Vector3(0, deck + 1.0, -0.05 * L), Vector3(3.0, 2.0, 0.7 * L), Color(0.65, 0.3, 0.15))
				_box(st, Vector3(0, deck + 3.0, -0.05 * L), Vector3(12.0, 1.0, 2.0), Color(0.3, 0.3, 0.3))
			else:
				for i in 5:
					_box(st, Vector3(0, deck + 1.2, -0.38 * L + i * 0.14 * L), Vector3(B * 0.7, 2.4, 0.1 * L), hull_col.darkened(0.1))
					_box(st, Vector3(0, deck + 7.0, -0.31 * L + i * 0.14 * L), Vector3(0.8, 12.0, 0.8), Color(0.75, 0.65, 0.2))
		"ferry":
			_house(st, Vector3(0, deck, -0.02 * L), Vector3(B * 0.95, 14.0, 0.72 * L), white, 5)
			_house(st, Vector3(0, deck + 14.0, -0.15 * L), Vector3(B * 0.85, 5.0, 0.3 * L), white, 1)
			_funnel(st, Vector3(0, deck + 14.0, 0.18 * L), Vector2(5.0, 9.0), 9.0, Color(0.15, 0.3, 0.7))
		"coaster":
			var zb := 0.38 * L
			_house(st, Vector3(0, deck, zb), Vector3(B * 0.85, 9.0, 9.0), white, 3)
			_box(st, Vector3(0, deck + 1.5, -0.1 * L), Vector3(B * 0.8, 3.0, 0.5 * L), Color(0.3, 0.4, 0.3))
			_funnel(st, Vector3(0, deck + 9.0, zb + 3.0), Vector2(2.0, 2.5), 3.0, Color(0.1, 0.1, 0.1))
		"warship":
			# 護衛艦ふう: 前に砲と垂直発射機、段になった艦橋、マスト、2 本の煙突、格納庫と後ろの飛行甲板
			var dark := GREY.darkened(0.25)
			_box(st, Vector3(0, deck + 1.6, -0.34 * L), Vector3(4.0, 2.6, 5.0), GREY)
			_box(st, Vector3(0, deck + 2.2, -0.34 * L - 5.5), Vector3(0.4, 0.4, 6.5), dark)
			_box(st, Vector3(0, deck + 0.4, -0.25 * L), Vector3(8.0, 0.8, 9.0), dark)
			_box(st, Vector3(0, deck + 3.5, -0.05 * L), Vector3(B * 0.9, 7.0, 0.34 * L), GREY)
			_house(st, Vector3(0, deck + 7.0, -0.15 * L), Vector3(B * 0.75, 6.0, 0.1 * L), GREY, 2)
			_box(st, Vector3(0, deck + 20.0, -0.1 * L), Vector3(1.4, 16.0, 1.4), dark)
			_box(st, Vector3(0, deck + 21.0, -0.1 * L), Vector3(11.0, 0.5, 0.5), dark)
			_funnel(st, Vector3(0, deck + 7.0, -0.03 * L), Vector2(5.0, 7.0), 6.0, GREY)
			_funnel(st, Vector3(0, deck + 7.0, 0.09 * L), Vector2(5.0, 7.0), 6.0, GREY)
			_box(st, Vector3(0, deck + 3.5, 0.22 * L), Vector3(B * 0.85, 7.0, 0.14 * L), GREY)
			_box(st, Vector3(0, deck + 0.1, 0.4 * L), Vector3(B * 0.7, 0.2, 0.16 * L), dark)
		"fishing":
			_house(st, Vector3(0, deck, -0.05 * L), Vector3(B * 0.6, 2.6, 0.25 * L), white, 1)
			_box(st, Vector3(0, deck + 5.0, -0.25 * L), Vector3(0.3, 7.0, 0.3), white)
			_box(st, Vector3(0, deck + 2.5, 0.3 * L), Vector3(0.25, 5.0, 0.25), white)
			_box(st, Vector3(0, deck + 4.5, 0.3 * L), Vector3(B * 0.8, 0.2, 0.2), white)
		"tug":
			_house(st, Vector3(0, deck, -0.1 * L), Vector3(B * 0.6, 3.0, 0.32 * L), white, 1)
			_house(st, Vector3(0, deck + 3.0, -0.15 * L), Vector3(B * 0.5, 2.6, 0.15 * L), white, 1)
			_funnel(st, Vector3(0, deck + 3.0, 0.08 * L), Vector2(1.4, 2.0), 3.0, hull_col)
			# 船体を囲む防舷材 (タイヤ)
			_box(st, Vector3(0, deck - 0.4, 0), Vector3(B + 0.6, 0.8, L * 0.85), Color(0.08, 0.08, 0.08))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = material()
	# 遠くは描かない (水平線の手前。全長に応じて)
	mi.visibility_range_end = clampf(L * 60.0, 2500.0, 14000.0)
	return mi


## 船体: 断面を前後に並べて張る。船首は細く尖り、船尾は少し細くなって平らな面 (トランサム) で終わる。
static func _hull(st: SurfaceTool, L: float, B: float, T: float, F: float, fine: float, col: Color) -> void:
	var n := 14
	var rings: Array[PackedVector3Array] = []
	for i in n + 1:
		var s := float(i) / n   # 0 = 船首, 1 = 船尾
		var w := 1.0
		if s < fine:
			w = pow(sin(0.5 * PI * s / fine), 0.8)
		elif s > 0.82:
			w = lerpf(1.0, 0.72, (s - 0.82) / 0.18)
		var hb := maxf(0.5 * B * w, 0.05)
		# 船首は竜骨が上がり (前に出た船首)、甲板は少し反り上がる
		var keel := -T * (1.0 if s > 0.06 else lerpf(0.35, 1.0, s / 0.06))
		if s > 0.9:
			keel = lerpf(-T, -0.35 * T, (s - 0.9) / 0.1)
		var top := F + (0.35 * F * pow(1.0 - s / 0.3, 2.0) if s < 0.3 else 0.0)
		var z := (s - 0.5) * L
		var bilge := 0.12 * B * (1.0 if s > fine else s / fine)
		var r := PackedVector3Array()
		# 竜骨 → ビルジ → 喫水線 → 甲板の縁 (右舷のみ。左舷は鏡写し)
		r.append(Vector3(0.0, keel, z))
		r.append(Vector3(maxf(hb - bilge, 0.02), keel, z))
		r.append(Vector3(hb - bilge * 0.3, keel + bilge * 0.7, z))
		r.append(Vector3(hb, keel + bilge, z))
		r.append(Vector3(hb, 0.0, z))
		r.append(Vector3(hb, top, z))
		rings.append(r)
	for i in n:
		var a := rings[i]
		var b := rings[i + 1]
		for k in a.size() - 1:
			var c := BOTTOM if k < 4 else col
			for sx in [1.0, -1.0]:
				var m := Vector3(sx, 1.0, 1.0)
				_quad(st, a[k] * m, b[k] * m, b[k + 1] * m, a[k + 1] * m, c, sx < 0.0)
		# 甲板
		var dk := Color(0.4, 0.38, 0.35) if col != Color(0.9, 0.9, 0.88) else Color(0.55, 0.55, 0.5)
		var m2 := Vector3(-1, 1, 1)
		_quad(st, a[5] * m2, b[5] * m2, b[5], a[5], dk, false)
	# 船尾の平らな面
	var e := rings[n]
	for k in e.size() - 1:
		var c := BOTTOM if k < 4 else col
		var m := Vector3(-1, 1, 1)
		_quad(st, e[k], e[k + 1], e[k + 1] * m, e[k] * m, c, false)


## 四角形 (a→b→c→d)。flip で裏返す (左舷側の鏡写し)
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, flip: bool) -> void:
	st.set_color(col)
	if flip:
		for p in [a, c, b, a, d, c]:
			st.add_vertex(p)
	else:
		for p in [a, b, c, a, c, d]:
			st.add_vertex(p)


## 箱 (center = 中心, size = 大きさ)
static func _box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var p := func(x: float, y: float, z: float) -> Vector3: return center + Vector3(x * h.x, y * h.y, z * h.z)
	# 6 面 (外向き)
	_quad(st, p.call(-1, -1, 1), p.call(1, -1, 1), p.call(1, 1, 1), p.call(-1, 1, 1), col, true)
	_quad(st, p.call(1, -1, -1), p.call(-1, -1, -1), p.call(-1, 1, -1), p.call(1, 1, -1), col, true)
	_quad(st, p.call(1, -1, 1), p.call(1, -1, -1), p.call(1, 1, -1), p.call(1, 1, 1), col, true)
	_quad(st, p.call(-1, -1, -1), p.call(-1, -1, 1), p.call(-1, 1, 1), p.call(-1, 1, -1), col, true)
	_quad(st, p.call(-1, 1, 1), p.call(1, 1, 1), p.call(1, 1, -1), p.call(-1, 1, -1), col, true)


## 船室・船橋 (base = 底の中心)。decks 段の窓の帯を付ける
static func _house(st: SurfaceTool, base: Vector3, size: Vector3, col: Color, decks: int) -> void:
	_box(st, base + Vector3(0, size.y * 0.5, 0), size, col)
	var dh := size.y / decks
	for i in decks:
		var y := base.y + dh * (i + 0.6)
		_box(st, Vector3(base.x, y, base.z), Vector3(size.x + 0.1, minf(dh * 0.3, 1.2), size.z + 0.1), WINDOW)


## 煙突 (base = 底の中心, r = 幅と奥行き, h = 高さ)。上の端を黒く
static func _funnel(st: SurfaceTool, base: Vector3, r: Vector2, h: float, col: Color) -> void:
	_box(st, base + Vector3(0, h * 0.45, 0), Vector3(r.x, h * 0.9, r.y), col)
	_box(st, base + Vector3(0, h * 0.95, 0), Vector3(r.x + 0.05, h * 0.1, r.y + 0.05), Color(0.05, 0.05, 0.05))
