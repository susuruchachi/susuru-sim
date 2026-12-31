class_name MuseumShips
extends Node3D
## 世界の保存船 (記念艦・博物館船) を実際の場所・向きに置く。
## 位置と向き・長さは OpenStreetMap (historic=ship の外形, ODbL) から、姿は全長・幅・喫水と写真をもとに
## コードで組み立てる (無料で使える正確な 3D モデルが無いため)。1 隻 1 メッシュ・数百〜二千枚の三角形。
## 動かない障害物として自船と当たる (2D のカプセル)。近づくと名前を知らせる。

signal approached(text: String)

## hdg = 船首の向き (真方位 [度])。z の値は船首 0 〜 船尾 1 の割合。高さは主甲板 (F) からの [m]
## land = 陸や乾ドックに据え付け (喫水線を地面の高さに合わせる。ofs で上下)
## houses: [z前, z後, 高さ, 幅の割合, 窓の段数, 色]
## funnels: [z, 横幅, 前後, 高さ, 色, 帯の色 (null = なし)]、 x を ±に振った 2 本は "twin"
## model = 作り込んだモデル (水線 y 0、実寸)。model_yaw = 船首を -Z へ向ける回転 [度]。遠くではコードの形を出す。
## model_mid = 船体の真ん中の、モデルの前後の座標 [m] (無ければモデル全体の真ん中。船首の斜めの帆柱が長い船に)
## masts: [z, 高さ, 帆桁の数]、 turrets: [z, 大きさ, 砲の数, 高さ]
const SHIPS: Array[Dictionary] = [
	{id = "hikawa", name = "氷川丸", info = "1930年 日本郵船の貨客船", lat = 35.44669, lon = 139.65123, hdg = 34.0,
		model = "res://assets/museum_ships/hikawa.glb", model_yaw = 90.0,
		L = 163.3, B = 20.1, T = 8.0, F = 7.5, hull = Color(0.07, 0.07, 0.08), band = Color(0.9, 0.9, 0.88), stern = "cruiser",
		houses = [[0.32, 0.64, 8.0, 0.86, 3, null], [0.36, 0.56, 5.0, 0.7, 2, null]],
		funnels = [[0.48, 4.2, 6.5, 11.0, Color(0.08, 0.08, 0.08), Color(0.9, 0.9, 0.88), Color(0.75, 0.1, 0.1)]],
		masts = [[0.14, 26.0, 1], [0.84, 24.0, 1]]},
	{id = "mikasa", name = "記念艦 三笠", info = "1902年 日露戦争の連合艦隊旗艦", lat = 35.285179, lon = 139.674342, hdg = 8.9,
		model = "res://assets/museum_ships/mikasa.glb", model_yaw = 90.0,
		L = 131.7, B = 23.2, T = 8.3, F = 5.2, hull = Color(0.4, 0.42, 0.43), stern = "cruiser", land = true, ofs = -1.8,
		houses = [[0.24, 0.31, 5.0, 0.42, 2, null], [0.34, 0.62, 2.6, 0.7, 1, null], [0.7, 0.75, 3.2, 0.36, 1, null]],
		funnels = [[0.41, 3.0, 4.2, 11.0, Color(0.42, 0.43, 0.44), Color(0.1, 0.1, 0.1)], [0.53, 3.0, 4.2, 11.0, Color(0.42, 0.43, 0.44), Color(0.1, 0.1, 0.1)]],
		masts = [[0.29, 26.0, 2], [0.67, 24.0, 2]],
		turrets = [[0.17, 7.6, 2, 0.0, 10.0], [0.84, 7.6, 2, 0.0, 10.0]], casemates = 7},
	{id = "queenmary", name = "クイーン・メリー", info = "1936年 キュナード・ラインの大西洋航路客船", lat = 33.752888, lon = -118.189808, hdg = 294.0,
		model = "res://assets/museum_ships/queenmary.glb", model_yaw = 90.0,
		L = 310.7, B = 36.1, T = 11.8, F = 16.0, hull = Color(0.06, 0.06, 0.07), band = Color(0.92, 0.92, 0.9), stern = "cruiser",
		houses = [[0.19, 0.78, 9.0, 0.92, 3, null], [0.22, 0.72, 6.0, 0.82, 2, null], [0.2, 0.26, 18.0, 0.6, 5, null]],
		funnels = [[0.35, 7.0, 11.0, 21.0, Color(0.85, 0.32, 0.1), Color(0.05, 0.05, 0.05)],
			[0.48, 7.0, 11.0, 21.0, Color(0.85, 0.32, 0.1), Color(0.05, 0.05, 0.05)],
			[0.61, 7.0, 11.0, 19.0, Color(0.85, 0.32, 0.1), Color(0.05, 0.05, 0.05)]],
		masts = [[0.11, 42.0, 0], [0.86, 38.0, 0]]},
	{id = "rotterdam", name = "SS ロッテルダム", info = "1959年 ホーランド・アメリカ・ラインの客船", lat = 51.897768, lon = 4.473407, hdg = 111.8,
		model = "res://assets/museum_ships/rotterdam.glb", model_yaw = 90.0, model_mid = 0.0,
		L = 228.5, B = 28.7, T = 8.8, F = 12.0, hull = Color(0.16, 0.18, 0.21), band = Color(0.92, 0.92, 0.9), stern = "cruiser",
		houses = [[0.14, 0.86, 12.0, 0.94, 4, null], [0.18, 0.62, 6.0, 0.8, 2, null], [0.16, 0.22, 10.0, 0.7, 1, null]],
		funnels = [[0.72, 2.6, 4.0, 15.0, Color(0.85, 0.82, 0.72), Color(0.08, 0.08, 0.08), null, 3.2]],
		masts = [[0.2, 22.0, 0]]},
	{id = "belfast", name = "HMS ベルファスト", info = "1938年 イギリス海軍の軽巡洋艦", lat = 51.506559, lon = -0.081307, hdg = 287.0,
		model = "res://assets/museum_ships/belfast.glb", model_yaw = 90.0,
		L = 187.7, B = 19.3, T = 6.0, F = 7.5, hull = Color(0.62, 0.64, 0.66), stern = "cruiser", dazzle = true,
		houses = [[0.27, 0.4, 10.0, 0.55, 3, null], [0.4, 0.68, 3.5, 0.6, 1, null]],
		funnels = [[0.44, 4.0, 6.0, 10.0, Color(0.55, 0.57, 0.6), Color(0.1, 0.1, 0.1)], [0.6, 4.0, 6.0, 10.0, Color(0.55, 0.57, 0.6), Color(0.1, 0.1, 0.1)]],
		masts = [[0.39, 30.0, 1], [0.64, 24.0, 1]],
		turrets = [[0.16, 7.5, 3, 0.0, 9.0], [0.235, 7.5, 3, 2.5, 9.0], [0.74, 7.5, 3, 2.5, 9.0], [0.81, 7.5, 3, 0.0, 9.0]]},
	{id = "caroline", name = "HMS カロライン", info = "1914年 ユトランド沖海戦を戦った軽巡洋艦", lat = 54.613886, lon = -5.902592, hdg = 13.7,
		model = "res://assets/museum_ships/caroline.glb", model_yaw = 90.0,
		L = 136.2, B = 12.6, T = 4.4, F = 5.0, hull = Color(0.55, 0.57, 0.58), stern = "cruiser",
		houses = [[0.19, 0.26, 6.0, 0.5, 2, null], [0.28, 0.62, 2.5, 0.6, 1, null]],
		funnels = [[0.38, 2.6, 4.0, 12.0, Color(0.5, 0.52, 0.54), Color(0.1, 0.1, 0.1)], [0.5, 2.6, 4.0, 12.0, Color(0.5, 0.52, 0.54), Color(0.1, 0.1, 0.1)]],
		masts = [[0.18, 24.0, 1], [0.7, 16.0, 0]],
		turrets = [[0.08, 3.0, 1, 0.5, 6.0], [0.9, 3.0, 1, 0.5, 6.0]]},
	{id = "nomadic", name = "SS ノーマディック", info = "1911年 タイタニックへの連絡船 (ホワイト・スター・ライン)", lat = 54.606374, lon = -5.911146, hdg = 40.0,
		model = "res://assets/museum_ships/nomadic.glb", model_yaw = 90.0, model_mid = 0.0,
		L = 70.2, B = 11.3, T = 2.5, F = 4.0, hull = Color(0.06, 0.06, 0.07), band = Color(0.9, 0.9, 0.88), land = true, ofs = -3.0,
		dock = {lat = 54.606454, lon = -5.911055, hdg = 39.7, L = 140.0, W = 22.0, depth = 8.5, blocks = 1.2},
		houses = [[0.22, 0.82, 4.5, 0.96, 2, null], [0.3, 0.7, 3.0, 0.8, 1, null]],
		funnels = [[0.5, 2.4, 3.2, 10.0, Color(0.8, 0.55, 0.25), Color(0.05, 0.05, 0.05)]],
		masts = [[0.1, 15.0, 0]]},
	# ---- ほかの著名な保存船
	{id = "cuttysark", name = "カティーサーク", info = "1869年 紅茶運搬の快速帆船 (ティー・クリッパー)", lat = 51.482836, lon = -0.009559, hdg = 344.0,
		L = 64.7, B = 11.0, T = 6.1, F = 3.0, hull = Color(0.05, 0.05, 0.05), band = Color(0.8, 0.65, 0.25), land = true, ofs = 0.0, sail = true,
		masts = [[0.24, 44.0, 5], [0.48, 46.0, 6], [0.72, 38.0, 4]], bowsprit = 14.0},
	{id = "victory", name = "HMS ヴィクトリー", info = "1765年 トラファルガー海戦のネルソン提督の旗艦", lat = 50.801738, lon = -1.109569, hdg = 157.0,
		model = "res://assets/museum_ships/victory.glb", model_yaw = 90.0, model_mid = 1.3,
		dock = {lat = 50.801693, lon = -1.109539, hdg = 157.0, L = 78.0, W = 27.0, depth = 8.7, blocks = 1.2},
		L = 69.3, B = 15.8, T = 7.5, F = 9.0, hull = Color(0.07, 0.06, 0.05), band = Color(0.8, 0.6, 0.25), stripes = 3, land = true, ofs = 0.0, sail = true,
		masts = [[0.22, 55.0, 4], [0.47, 62.0, 4], [0.74, 46.0, 3]], bowsprit = 20.0},
	# 帆柱 6 本。ブリストルの造られたドックに戻り、水線の高さに張ったガラスの「海」に浮かんで見える
	{id = "greatbritain", name = "SS グレート・ブリテン", info = "1843年 ブルネルの、鉄の船体とスクリューを持つ初の大洋航路客船", lat = 51.449158, lon = -2.608394, hdg = 296.0,
		model = "res://assets/museum_ships/greatbritain.glb", model_yaw = 90.0, model_mid = 0.0,
		dock = {lat = 51.44914, lon = -2.608426, hdg = 117.0, L = 100.7, W = 26.9, depth = 7.0, blocks = 1.2, glass = 0.8},
		L = 98.0, B = 15.5, T = 5.0, F = 6.5, hull = Color(0.05, 0.05, 0.05), band = Color(0.9, 0.9, 0.88), land = true, ofs = 0.0, sail = true,
		funnels = [[0.45, 2.4, 2.4, 9.0, Color(0.05, 0.05, 0.05), Color(0.05, 0.05, 0.05)]],
		masts = [[0.17, 32.0, 0], [0.34, 36.0, 2], [0.55, 32.0, 0], [0.66, 32.0, 0], [0.78, 30.0, 0], [0.9, 28.0, 0]], bowsprit = 11.0},
	{id = "nipponmaru", name = "帆船 日本丸", info = "1930年 「太平洋の白鳥」と呼ばれた練習帆船", lat = 35.45374, lon = 139.632317, hdg = 29.0,
		L = 97.0, B = 13.0, T = 6.0, F = 3.5, hull = Color(0.93, 0.93, 0.92), stern = "cruiser", sail = true,
		houses = [[0.62, 0.8, 2.6, 0.7, 1, null]],
		masts = [[0.2, 46.0, 5], [0.38, 46.0, 5], [0.56, 46.0, 5], [0.76, 40.0, 0]], bowsprit = 12.0},
	{id = "soya", name = "宗谷", info = "1938年 初代南極観測船", lat = 35.619079, lon = 139.773699, hdg = 55.0,
		model = "res://assets/museum_ships/soya.glb", model_yaw = 90.0,
		L = 84.3, B = 12.8, T = 5.0, F = 4.0, hull = Color(0.85, 0.4, 0.13), band = Color(0.92, 0.92, 0.9), stern = "cruiser",
		houses = [[0.3, 0.6, 3.0, 0.85, 1, Color(0.92, 0.92, 0.9)], [0.32, 0.45, 3.0, 0.6, 1, Color(0.92, 0.92, 0.9)]],
		funnels = [[0.52, 3.0, 4.0, 7.0, Color(0.85, 0.4, 0.13), Color(0.1, 0.1, 0.1)]],
		masts = [[0.16, 18.0, 1], [0.72, 16.0, 1]]},
	{id = "iowa", name = "戦艦アイオワ", info = "1943年 アメリカ海軍アイオワ級戦艦", lat = 33.741989, lon = -118.277328, hdg = 197.5,
		model = "res://assets/museum_ships/iowa.glb", model_yaw = 90.0,
		L = 270.4, B = 33.0, T = 11.0, F = 9.0, hull = Color(0.45, 0.48, 0.52), stern = "cruiser",
		houses = [[0.31, 0.6, 6.0, 0.55, 2, null], [0.33, 0.42, 18.0, 0.35, 5, null]],
		funnels = [[0.46, 6.0, 8.0, 14.0, Color(0.45, 0.48, 0.52), Color(0.1, 0.1, 0.1)], [0.55, 6.0, 8.0, 12.0, Color(0.45, 0.48, 0.52), Color(0.1, 0.1, 0.1)]],
		masts = [[0.44, 42.0, 1], [0.57, 28.0, 0]],
		turrets = [[0.2, 13.0, 3, 0.0, 20.0], [0.27, 13.0, 3, 3.0, 20.0], [0.72, 13.0, 3, 0.0, 20.0]]},
	{id = "midway", name = "空母ミッドウェイ", info = "1945年 アメリカ海軍の航空母艦", lat = 32.713798, lon = -117.175238, hdg = 269.2,
		model = "res://assets/museum_ships/midway.glb", model_yaw = 90.0,
		L = 296.0, B = 41.0, T = 10.5, F = 14.0, hull = Color(0.45, 0.48, 0.52), stern = "cruiser", carrier = true},
	{id = "starofindia", name = "スター・オブ・インディア", info = "1863年 現役最古級の帆船", lat = 32.720277, lon = -117.173555, hdg = 180.5,
		model = "res://assets/museum_ships/starofindia.glb", model_yaw = 90.0, model_mid = 0.0,
		L = 68.0, B = 10.7, T = 4.9, F = 2.8, hull = Color(0.05, 0.05, 0.05), band = Color(0.9, 0.9, 0.88), sail = true,
		masts = [[0.24, 38.0, 5], [0.48, 40.0, 5], [0.72, 34.0, 0]], bowsprit = 11.0},
]

## 地図の建物 (OSM の箱・PLATEAU や各市の 3D・遠くの街並み) に入っている船を消す範囲の余裕 [m] (船の外形から)
const DROP_MARGIN := 4.0
## 標高から船を消す範囲の余裕 [m] (標高の 1 目盛りは 8 m ほど)
const FREE_MARGIN := 8.0
const NEAR_DIST := 700.0

var terrain: Object
var get_ship: Callable
## 乗っている物 (飛行機に乗っている間は飛行機)
var get_viewer: Callable
var placed: Array[Dictionary] = []   # {d, node, pos2, fwd2}
var _near := {}
var _ground_t := 0.0
var _ground_n := 0


## 長方形 r (世界の x, z) にかかる保存船の外形。r の左上からの点を掛けると、外形の中なら x, y とも ±1 に入る
static func boxes_in(r: Rect2) -> Array[Transform2D]:
	var out: Array[Transform2D] = []
	for d in SHIPS:
		var p := Geo.to_world(d.lat, d.lon)
		var c := Vector2(p.x, p.z)
		if r.grow(0.5 * d.L + DROP_MARGIN).has_point(c):
			var a := deg_to_rad(d.hdg)
			var f := Vector2(sin(a), -cos(a))
			out.append(Transform2D(f.orthogonal() * (0.5 * d.B + DROP_MARGIN), f * (0.5 * d.L + DROP_MARGIN), c - r.position).affine_inverse())
	return out


## 建物の中心 p が保存船の外形の中か (boxes は boxes_in の答え)
static func in_boxes(p: Vector2, boxes: Array[Transform2D]) -> bool:
	for b in boxes:
		var q := b * p
		if absf(q.x) < 1.0 and absf(q.y) < 1.0:
			return true
	return false


## 世界の点 (x, z) が保存船の外形の中か。別スレッドからも呼べる
static func covers(p: Vector2) -> bool:
	return in_boxes(Vector2.ZERO, boxes_in(Rect2(p, Vector2.ZERO)))


## 地理院の標高は、岸につながれた船も陸として測っている (船のまわりに土の山が見える)。
## 水に浮かぶ保存船の所を海 (値なし) に直す。at = タイル (x, y, z)
static func float_free(img: Image, at: Vector3i) -> void:
	if at.z < 12:
		return
	var n := float(1 << at.z)
	for d in SHIPS:
		if d.get("land", false):
			continue
		var c := (Vector2((d.lon + 180.0) / 360.0, (1.0 - asinh(tan(deg_to_rad(d.lat))) / PI) * 0.5) * n - Vector2(at.x, at.y)) * 256.0
		var mpp := Geo.WORLD / n / 256.0 * cos(deg_to_rad(d.lat))
		var half := Vector2(0.5 * d.B + FREE_MARGIN, 0.5 * d.L + FREE_MARGIN) / mpp
		var box := Rect2(c, Vector2.ZERO).grow(half.length() + 1.0).intersection(Rect2(0, 0, 256, 256))
		if not box.has_area():
			continue
		var f := Vector2.UP.rotated(deg_to_rad(d.hdg))
		for y in range(int(box.position.y), ceili(box.end.y)):
			for x in range(int(box.position.x), ceili(box.end.x)):
				var q := Vector2(x + 0.5, y + 0.5) - c
				if absf(q.dot(f)) < half.y and absf(q.dot(f.orthogonal())) < half.x:
					img.set_pixel(x, y, Color8(128, 0, 0))


func _ready() -> void:
	_place()


## 原点 (自船の近く) から 60 km 以内の保存船を置き、遠くなったものは片づける
func _place() -> void:
	var have := {}
	for e in placed.duplicate():
		if (e.pos2 as Vector2).length() > 70000.0:
			for n in [e.node, e.get("dock_node")] + e.get("user", []):
				if n != null:
					n.queue_free()
			_user_tried.erase(e.d.id)
			_near.erase(e.d.id)
			placed.erase(e)
		else:
			have[e.d.id] = true
	for d in SHIPS:
		var p := Geo.to_world(d.lat, d.lon)
		if have.has(d.id) or Vector2(p.x, p.z).length() > 60000.0:
			continue
		_ground_n = 0
		var mi := build(d)
		mi.name = d.id
		mi.position = p
		# 船首 = -Z。方位 hdg (北 = -Z, 東 = +X) へ向ける
		mi.rotation.y = -deg_to_rad(d.hdg)
		add_child(mi)
		var a := deg_to_rad(d.hdg)
		var e := {d = d, node = mi, pos2 = Vector2(p.x, p.z), fwd2 = Vector2(sin(a), -cos(a))}
		if d.has("dock"):
			e.dock_node = _make_dock(d.dock)
			add_child(e.dock_node)
		placed.append(e)
	_set_dry()


func _physics_process(delta: float) -> void:
	if placed.is_empty():
		return
	# 陸に据えた船は地面の高さが読めてから合わせる (はじめの 1 分ほど何度か)
	_ground_t -= delta
	if terrain and _ground_n < 30 and _ground_t <= 0.0:
		_ground_t = 2.0
		_ground_n += 1
		for e in placed:
			if e.d.get("land", false):
				var hp: Vector3 = e.node.position
				if e.has("dock_node"):
					# ドックの中は地図の高さが低いので、横の岸壁の上で測る
					hp = e.dock_node.position + e.dock_node.global_transform.basis.x * e.d.dock.W
				var h: float = terrain.height_at(hp)
				if is_nan(h):
					continue
				var y := maxf(h, 0.0)
				if e.has("dock_node"):
					# ドックの縁を地面に、船は底の盤木 (blocks) の上に
					var dk: Dictionary = e.d.dock
					e.dock_node.position.y = y
					e.node.position.y = y - dk.depth + dk.blocks + e.d.T
				else:
					e.node.position.y = y + float(e.d.get("ofs", 0.0))
				for m in e.get("user", []):
					(m as Node3D).position.y = e.node.position.y
	_show_bundled()
	# 乗っている物とカメラの、近い方で決める (飛行機で来たときや、カメラだけ寄ったときにも出す)
	var eyes: Array[Vector2] = []
	var cam := get_viewport().get_camera_3d()
	for n: Node3D in [get_viewer.call() if get_viewer.is_valid() else null, cam]:
		if n:
			eyes.append(Vector2(n.global_position.x, n.global_position.z))
	_load_user_models(eyes)
	var pl: Ship = get_ship.call() if get_ship.is_valid() else null
	if pl == null:
		return
	var pp := Vector2(pl.global_position.x, pl.global_position.z)
	var pf3 := -pl.global_transform.basis.z
	var pf := Vector2(pf3.x, pf3.z).normalized()
	var pl_len: float = pl.spec.length_overall if pl.spec else pl.hull_length
	var hh := pf * maxf(0.5 * pl_len - 0.5 * pl.hull_beam, 0.0)
	var cp := [pp + hh, pp - hh, 0.5 * pl.hull_beam]
	for e in placed:
		var d: Dictionary = e.d
		var dist: float = pp.distance_to(e.pos2)
		var near := dist < NEAR_DIST
		if near and not _near.get(d.id, false):
			approached.emit("保存船「%s」— %s" % [d.name, d.info])
		_near[d.id] = near
		if dist > 0.5 * (d.L + pl_len) + 5.0 or d.get("land", false):
			continue
		var h2: Vector2 = e.fwd2 * maxf(0.5 * d.L - 0.5 * d.B, 0.0)
		var hit := Traffic._capsule_hit(cp, [e.pos2 + h2, e.pos2 - h2, 0.5 * d.B])
		if hit.is_empty():
			continue
		# 動かない相手: 自船だけを押し返し、ぶつかる向きの速さを消す
		var nrm: Vector2 = hit[0]
		var pen: float = hit[1]
		var rel3 := Vector3(hit[2].x, pl.global_position.y, hit[2].y) - pl.global_position
		var pv3 := pl.linear_velocity + pl.angular_velocity.cross(rel3)
		var vn := Vector2(pv3.x, pv3.z).dot(nrm)
		var j := pl.mass * (maxf(vn, 0.0) * 1.1 + minf(pen * 0.2 / maxf(delta, 0.01), 0.5))
		pl.apply_impulse(Vector3(-nrm.x, 0.0, -nrm.y) * j, rel3)


# ---------------------------------------------------------------- ドック

## 水を抜いたドック (dock = {lat, lon, hdg, L, W, depth}) の穴の網。縁 = y 0 (あとで地面の高さへ)。
## 壁は石の段 (古い乾ドックの階段状の壁)、入口の側は扉船 (ケーソン)
static func _make_dock(dk: Dictionary) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var L: float = dk.L
	var W: float = dk.W
	var D: float = dk.depth
	var stone := Color(0.5, 0.48, 0.44)
	var steps := 5
	var floor_w := W * 0.55
	for i in steps:
		# 上から i 段目: 縁の幅 w0 → w1 へ、高さ y0 → y1 へ
		var w0 := lerpf(W, floor_w, float(i) / steps) * 0.5
		var w1 := lerpf(W, floor_w, float(i + 1) / steps) * 0.5
		var y0 := -D * float(i) / steps
		var y1 := -D * float(i + 1) / steps
		var l0 := 0.5 * L - (W * 0.5 - w0)
		var l1 := 0.5 * L - (W * 0.5 - w1)
		var c := stone.darkened(0.05 * i)
		for sx in [1.0, -1.0]:
			# 横の壁 (立ち上がり) と段の踏み面
			TrafficBuilder._quad(st, Vector3(sx * w0, y0, -l0), Vector3(sx * w0, y0, l0), Vector3(sx * w0, y1, l0), Vector3(sx * w0, y1, -l0), c, sx < 0.0)
			TrafficBuilder._quad(st, Vector3(sx * w0, y1, -l0), Vector3(sx * w0, y1, l0), Vector3(sx * w1, y1, l1), Vector3(sx * w1, y1, -l1), c.lightened(0.05), sx < 0.0)
		# 奥の壁 (-Z) と入口 (+Z)
		for sz in [1.0, -1.0]:
			TrafficBuilder._quad(st, Vector3(-w0, y0, sz * l0), Vector3(w0, y0, sz * l0), Vector3(w0, y1, sz * l0), Vector3(-w0, y1, sz * l0), c, sz < 0.0)
			TrafficBuilder._quad(st, Vector3(-w0, y1, sz * l0), Vector3(w0, y1, sz * l0), Vector3(w1, y1, sz * l1), Vector3(-w1, y1, sz * l1), c.lightened(0.05), sz < 0.0)
	var fl := 0.5 * L - (W * 0.5 - floor_w * 0.5)
	TrafficBuilder._quad(st, Vector3(-floor_w * 0.5, -D, -fl), Vector3(floor_w * 0.5, -D, -fl), Vector3(floor_w * 0.5, -D, fl), Vector3(-floor_w * 0.5, -D, fl), Color(0.36, 0.35, 0.33), false)
	# 扉船 (入口をふさぐ鉄の箱。海側に水)、盤木 (船を載せる台)
	TrafficBuilder._box(st, Vector3(0, -D * 0.5 + 0.3, 0.5 * L - 2.0), Vector3(W, D + 0.6, 4.0), Color(0.22, 0.24, 0.26))
	for i in 12:
		TrafficBuilder._box(st, Vector3(0, -D + 0.6, -0.35 * L + i * 0.06 * L), Vector3(2.0, 1.2, 1.2), Color(0.3, 0.22, 0.15))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	if dk.has("glass"):
		# 水線の高さに張った、水の色のガラス
		var g := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(W - 0.4, L - 4.4)
		var gm := StandardMaterial3D.new()
		gm.albedo_color = Color(0.1, 0.32, 0.36, 0.55)
		gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		gm.roughness = 0.08
		pm.material = gm
		g.mesh = pm
		g.position = Vector3(0.0, -float(dk.glass), -2.0)
		g.visibility_range_end = 3000.0
		mi.add_child(g)
	mi.mesh = st.commit()
	mi.material_override = TrafficBuilder.material()
	mi.position = Geo.to_world(dk.lat, dk.lon)
	mi.rotation.y = -deg_to_rad(dk.hdg)
	mi.visibility_range_end = 3000.0
	return mi


## 海面と地形に、ドックの穴の中を描かせない (近い順に 2 つまで)
func _set_dry() -> void:
	var docks: Array = []
	for e in placed:
		if e.d.has("dock"):
			docks.append(e.d.dock)
	docks.sort_custom(func(a, b): return Geo.to_world(a.lat, a.lon).length() < Geo.to_world(b.lat, b.lon).length())
	for i in 2:
		var va := Vector4.ZERO
		var vb := Vector4.ZERO
		if i < docks.size():
			var dk: Dictionary = docks[i]
			var p := Geo.to_world(dk.lat, dk.lon)
			var a := deg_to_rad(dk.hdg)
			va = Vector4(p.x, p.z, sin(a), -cos(a))
			vb = Vector4(0.5 * dk.L - 0.3, 0.5 * dk.W - 0.3, 0, 0)
		RenderingServer.global_shader_parameter_set("dry_a%d" % i, va)
		RenderingServer.global_shader_parameter_set("dry_b%d" % i, vb)


# ---------------------------------------------------------------- 自作モデル

## 自分で作ったモデルに差し替える: user://museum_ships/<id>.glb (ほか読める形式・.zip も) を置くと、
## 近づいた時 (USER_LOAD_DIST 以内) に読み込み、実物の全長に合わせて置く。
## 重いモデルでも USER_NEAR より遠くでは軽いコードの形に切り替える (近くでだけ細かいモデルを描く)
const USER_DIR := "user://museum_ships"
const USER_LOAD_DIST := 4000.0
const USER_NEAR := 1200.0
## アプリに入っているモデルは軽いので、もう少し遠くまで
const MODEL_NEAR := 3000.0


## モデルを出す距離: 大きい船ほど遠くから (全長 311 m のクイーン・メリーで 7.8 km)
static func near_of(d: Dictionary) -> float:
	return maxf(MODEL_NEAR, 25.0 * d.L)


var _user_tried := {}


static func user_model_path(id: String) -> String:
	if not DirAccess.dir_exists_absolute(USER_DIR):
		DirAccess.make_dir_recursive_absolute(USER_DIR)
		return ""
	for ext in ["zip"] + Array(ModelLoader.supported_extensions()):
		var p := "%s/%s.%s" % [USER_DIR, id, ext]
		if FileAccess.file_exists(p):
			return p
	return ""


## 読み込み中の、アプリに入っているモデル (SHIPS の model)
var _bundled: Array[Dictionary] = []


func _show_bundled() -> void:
	for e: Dictionary in _bundled.duplicate():
		var st := ResourceLoader.load_threaded_get_status(e.d.model)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_bundled.erase(e)
		if st != ResourceLoader.THREAD_LOAD_LOADED or not is_instance_valid(e.node):
			continue
		var holder := bundled_model(e.d, ResourceLoader.load_threaded_get(e.d.model))
		holder.name = e.d.id + "_model"
		holder.position = e.node.position
		holder.rotation = e.node.rotation
		add_child(holder)
		_set_range(holder, 0.0, near_of(e.d))
		(e.node as MeshInstance3D).visibility_range_begin = near_of(e.d)
		e.user = [holder]


## アプリに入っているモデルを、船首 -Z・全長の真ん中が原点になるように向ける
static func bundled_model(d: Dictionary, scene: PackedScene) -> Node3D:
	var holder := Node3D.new()
	var m: Node3D = scene.instantiate()
	m.rotation.y = deg_to_rad(d.get("model_yaw", 0.0))
	holder.add_child(m)
	WindowGlow.apply(m, {})
	GlowMaterials.register(m)
	var bb := model_box(m)
	m.position.z -= -float(d.model_mid) if d.has("model_mid") else bb.get_center().z
	var nav := NavLamps.make(NavLamps.find(m, m.transform))
	if nav:
		holder.add_child(nav)
	return holder


## 親から見た、モデル全体の箱
static func model_box(m: Node3D) -> AABB:
	var bb := AABB()
	for mi: MeshInstance3D in m.find_children("*", "MeshInstance3D", true, false):
		var xf := mi.transform
		var n := mi.get_parent()
		while n != m.get_parent():
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b := xf * mi.get_aabb()
		bb = b if bb.size == Vector3.ZERO else bb.merge(b)
	return bb


func _load_user_models(eyes: Array[Vector2]) -> void:
	for e in placed:
		var id: String = e.d.id
		if _user_tried.has(id):
			continue
		var dist := INF
		for p in eyes:
			dist = minf(dist, p.distance_to(e.pos2))
		if dist > (near_of(e.d) + 1500.0 if e.d.has("model") else USER_LOAD_DIST):
			continue
		_user_tried[id] = true
		var path := user_model_path(id)
		if path == "":
			if e.d.has("model"):
				_bundled.append(e)
				ResourceLoader.load_threaded_request(e.d.model)
			continue
		var model := ModelLoader.load_model(path)
		if model == null:
			approached.emit("%s のモデルを読めませんでした: %s" % [e.d.name, ModelLoader.last_error])
			continue
		var an := HullAnalyzer.from_model(model)
		var spec := an.analyze(false)
		if spec == null:
			model.queue_free()
			continue
		# 船首 -Z・水線 y 0 に向けた上で、実物の全長に合わせる
		var k: float = e.d.L / maxf(spec.length_overall, 0.1)
		var holder := Node3D.new()
		holder.name = id + "_model"
		holder.position = e.node.position
		holder.rotation = e.node.rotation
		holder.scale = Vector3.ONE * k
		model.transform = spec.model_transform
		WindowFinder.split(model, spec.model_transform)
		WindowGlow.apply(model, {})
		GlowMaterials.register(model)
		holder.add_child(model)
		var nav := NavLamps.make(NavLamps.find(model, model.transform))
		if nav:
			model.add_sibling(nav)
		add_child(holder)
		_set_range(holder, 0.0, USER_NEAR)
		(e.node as MeshInstance3D).visibility_range_begin = USER_NEAR
		e.user = [holder]
		approached.emit("%s を自作モデルに差し替えました" % e.d.name)


static func _set_range(n: Node, begin: float, end: float) -> void:
	if n is GeometryInstance3D:
		(n as GeometryInstance3D).visibility_range_begin = begin
		(n as GeometryInstance3D).visibility_range_end = end
	for c in n.get_children():
		_set_range(c, begin, end)


# ---------------------------------------------------------------- 組み立て

static func build(d: Dictionary) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var L: float = d.L
	var B: float = d.B
	var F: float = d.F
	var white := Color(0.9, 0.9, 0.88)
	_hull(st, d)
	var deck := F
	if d.get("carrier", false):
		# 飛行甲板 (船体より広く張り出す)、右舷の艦橋 (アイランド) と煙突
		_box(st, Vector3(3.0, deck + 1.0, 0.0), Vector3(B * 1.75, 2.0, L * 1.02), Color(0.28, 0.3, 0.32))
		_box(st, Vector3(3.0, deck + 2.05, 0.0), Vector3(1.0, 0.1, L * 0.95), Color(0.8, 0.8, 0.75))
		_box(st, Vector3(-B * 0.2, deck + 2.05, 0.05 * L), Vector3(0.8, 0.1, L * 0.5), Color(0.8, 0.75, 0.3))
		_house(st, Vector3(B * 0.75, deck + 2.0, -0.02 * L), Vector3(7.0, 14.0, 0.14 * L), d.hull, 4)
		_ocyl(st, Vector3(B * 0.75, deck + 16.0, 0.0), 3.5, 5.0, 8.0, 0.0, d.hull, Color(0.1, 0.1, 0.1), null)
		_ocyl(st, Vector3(B * 0.75, deck + 16.0, -0.05 * L), 0.5, 0.5, 18.0, 0.0, d.hull, null, null)
		for i in 6:
			var z := -0.35 * L + i * 0.12 * L
			_plane(st, Vector3(-B * 0.1 + (i % 2) * 10.0, deck + 2.1, z), 15.0, 12.0)
	for h in d.get("houses", []):
		var z0: float = (h[0] - 0.5) * L
		var z1: float = (h[1] - 0.5) * L
		# 軍艦の上部構造は船体と同じ灰色
		var col: Color = (d.hull.lightened(0.05) if d.has("turrets") else white) if h[5] == null else h[5]
		var y0 := deck if h[3] > 0.7 or h[2] < 5.0 else deck + 0.0
		# 細い (幅の割合が小さい) 上の段は、下の段の上に重ねる
		for g in d.houses:
			if g != h and g[3] > h[3] and g[0] <= h[0] + 0.01 and g[1] >= h[1] - 0.01:
				y0 = maxf(y0, deck + g[2])
		_house(st, Vector3(0, y0, 0.5 * (z0 + z1)), Vector3(B * h[3], h[2], z1 - z0), col, h[4])
	var top := deck
	for h in d.get("houses", []):
		top = maxf(top, deck + h[2])
	for f in d.get("funnels", []):
		var z: float = (f[0] - 0.5) * L
		var base := _top_at(d, f[0])
		var bands: Array = [f[5]] if f.size() < 7 or f[6] == null else [f[5], f[6]]
		var xs := [0.0] if f.size() < 8 else [-f[7], f[7]]
		for x in xs:
			_ocyl(st, Vector3(x, base, z), 0.5 * f[1], 0.5 * f[2], f[3], 0.12, f[4], bands[0], bands[1] if bands.size() > 1 else null)
	for t in d.get("turrets", []):
		var z: float = (t[0] - 0.5) * L
		var s: float = t[1]
		var y: float = deck + t[3]
		var grey: Color = d.hull.darkened(0.08)
		if t[3] > 0.0:
			_box(st, Vector3(0, deck + t[3] * 0.5, z), Vector3(s * 0.9, t[3], s * 0.9), grey)
		_box(st, Vector3(0, y + s * 0.22, z), Vector3(s, s * 0.44, s * 1.1), grey)
		var dir := -1.0 if t[0] < 0.5 else 1.0
		for g in t[2]:
			var gx: float = (g - (t[2] - 1) * 0.5) * s * 0.28
			_box(st, Vector3(gx, y + s * 0.25, z + dir * (0.55 * s + 0.5 * t[4])), Vector3(0.45, 0.45, t[4]), grey.darkened(0.2))
	for i in d.get("casemates", 0):
		var z: float = (0.3 + 0.07 * i - 0.5) * L
		for sx in [1.0, -1.0]:
			_box(st, Vector3(sx * 0.5 * B, deck - 1.5, z), Vector3(5.0, 0.3, 0.3), Color(0.15, 0.15, 0.15))
	var sail: bool = d.get("sail", false)
	for m in d.get("masts", []):
		var z: float = (m[0] - 0.5) * L
		var base := deck if sail else _top_at(d, m[0])
		var mh: float = m[1] - (base - deck)
		var wood: Color = Color(0.55, 0.42, 0.28) if sail else Color(0.85, 0.75, 0.55) if d.get("band", null) != null else d.hull.darkened(0.1)
		_ocyl(st, Vector3(0, base, z), 0.35 + 0.004 * m[1], 0.35 + 0.004 * m[1], mh, 0.0, wood, null, null)
		# 帆桁 (帆船は畳んだ帆を載せる)
		for k in m[2]:
			var y: float = deck + m[1] * (0.3 + 0.62 * k / maxf(m[2], 1.0))
			var w: float = B * (1.7 - 0.22 * k) if sail else B * 0.4
			_box(st, Vector3(0, y, z), Vector3(w, 0.35, 0.35), Color(0.12, 0.1, 0.08) if sail else wood)
			if sail:
				_box(st, Vector3(0, y + 0.45, z), Vector3(w * 0.9, 0.55, 0.55), Color(0.92, 0.9, 0.84))
		if sail:
			# 支索 (横の索) を細い板で
			for sx in [1.0, -1.0]:
				_strut(st, Vector3(sx * 0.5 * B, deck, z + 2.0), Vector3(0, deck + m[1] * 0.85, z), Color(0.1, 0.09, 0.08))
	if d.has("bowsprit"):
		var bz := -0.5 * L
		_strut(st, Vector3(0, deck + 1.5, bz + 3.0), Vector3(0, deck + 1.5 + 0.35 * d.bowsprit, bz - d.bowsprit), Color(0.55, 0.42, 0.28), 0.5)
		# 前の帆 (三角帆) を畳んだ索
		_strut(st, Vector3(0, deck + 1.5 + 0.35 * d.bowsprit, bz - d.bowsprit), Vector3(0, deck + d.masts[0][1] * 0.8, (d.masts[0][0] - 0.5) * L), Color(0.1, 0.09, 0.08))
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = TrafficBuilder.material()
	mi.visibility_range_end = clampf(L * 70.0, 4000.0, 16000.0)
	return mi


## 船の z (割合) の所で一番上の構造の高さ (煙突やマストを載せる)
static func _top_at(d: Dictionary, zf: float) -> float:
	var y: float = d.F
	for h in d.get("houses", []):
		if zf >= h[0] - 0.01 and zf <= h[1] + 0.01:
			var y0: float = d.F
			for g in d.houses:
				if g != h and g[3] > h[3] and g[0] <= h[0] + 0.01 and g[1] >= h[1] - 0.01:
					y0 = maxf(y0, d.F + g[2])
			y = maxf(y, y0 + h[2])
	return y


## 船体。断面 (右舷) を前後に並べて張り、左舷は鏡写し。stern = "cruiser" は丸い巡洋艦型の船尾、
## それ以外は帆船・古い船の平らな船尾。band = 舷側の上の帯の色、 stripes = 帯を何本も (戦列艦)、 dazzle = 迷彩
static func _hull(st: SurfaceTool, d: Dictionary) -> void:
	var L: float = d.L
	var B: float = d.B
	var T: float = d.T
	var F: float = d.F
	var cruiser: bool = d.get("stern", "") == "cruiser"
	var col: Color = d.hull
	var band = d.get("band", null)
	var stripes: int = d.get("stripes", 0)
	var dazzle: bool = d.get("dazzle", false)
	var fine := 0.22 if not d.get("sail", false) else 0.3
	var n := 24
	var rings: Array[PackedVector3Array] = []
	var ss: Array[float] = []
	for i in n + 1:
		var s := float(i) / n
		ss.append(s)
		var w := 1.0
		if s < fine:
			w = pow(sin(0.5 * PI * s / fine), 0.75)
		elif s > 0.7:
			var u := (s - 0.7) / 0.3
			w = sqrt(maxf(1.0 - u * u, 0.0)) if cruiser else lerpf(1.0, 0.6, u * u)
		var hb := maxf(0.5 * B * w, 0.05)
		var keel := -T * (1.0 if s > 0.05 else lerpf(0.3, 1.0, s / 0.05))
		if s > 0.82:
			keel = lerpf(-T, -0.1 * T if cruiser else -0.5 * T, (s - 0.82) / 0.18)
		# 甲板の反り (前と後ろが上がる)
		var top := F + 0.25 * F * pow(1.0 - s / 0.35, 2.0) * float(s < 0.35) + 0.1 * F * pow((s - 0.75) / 0.25, 2.0) * float(s > 0.75)
		var z := (s - 0.5) * L
		var bilge := 0.12 * B * (1.0 if s > fine else s / fine)
		var r := PackedVector3Array()
		r.append(Vector3(0.0, keel, z))
		r.append(Vector3(maxf(hb - bilge, 0.02), keel, z))
		r.append(Vector3(hb - bilge * 0.3, keel + bilge * 0.7, z))
		r.append(Vector3(hb, keel + bilge, z))
		r.append(Vector3(hb, 0.0, z))
		if stripes > 0:
			for k in stripes * 2:
				r.append(Vector3(hb * (1.0 - 0.06 * (k + 1) / (stripes * 2)), top * (k + 1) / (stripes * 2 + 1), z))
		elif band != null:
			r.append(Vector3(hb, top - minf(2.2, 0.3 * F), z))
		r.append(Vector3(hb * (0.94 if stripes > 0 else 1.0), top, z))
		rings.append(r)
	var dk := Color(0.62, 0.5, 0.36) if band != null or d.get("sail", false) else col.darkened(0.15)
	for i in n:
		var a := rings[i]
		var b := rings[i + 1]
		for k in a.size() - 1:
			var c := TrafficBuilder.BOTTOM if k < 4 else col
			if stripes > 0 and k >= 4:
				c = band if (k - 4) % 2 == 1 else col
			elif band != null and k == a.size() - 2:
				c = band
			if dazzle and k >= 4:
				# 第二次大戦の英艦の迷彩: 区画ごとに濃さの違う灰色の斜めの模様
				var pat := [0, 1, 1, 0, 2, 2, 0, 1, 0, 2, 2, 1, 0, 0, 1, 2, 2, 0, 1, 1, 0, 2, 0, 0]
				c = [col, Color(0.28, 0.31, 0.36), Color(0.45, 0.5, 0.55)][pat[i % pat.size()]]
			for sx in [1.0, -1.0]:
				var m := Vector3(sx, 1.0, 1.0)
				TrafficBuilder._quad(st, a[k] * m, b[k] * m, b[k + 1] * m, a[k + 1] * m, c, sx < 0.0)
		var m2 := Vector3(-1, 1, 1)
		var t := a.size() - 1
		TrafficBuilder._quad(st, a[t] * m2, b[t] * m2, b[t], a[t], dk, false)
	var e := rings[n]
	for k in e.size() - 1:
		var m := Vector3(-1, 1, 1)
		TrafficBuilder._quad(st, e[k], e[k + 1], e[k + 1] * m, e[k] * m, TrafficBuilder.BOTTOM if k < 4 else col, false)


static func _box(st: SurfaceTool, c: Vector3, s: Vector3, col: Color) -> void:
	TrafficBuilder._box(st, c, s, col)


static func _house(st: SurfaceTool, base: Vector3, s: Vector3, col: Color, decks: int) -> void:
	TrafficBuilder._house(st, base, s, col, decks)


## 楕円の筒 (煙突・マスト)。rake = 後ろへの傾き (高さあたり)。band1 = 上の端の色、 band2 = その下の帯
static func _ocyl(st: SurfaceTool, base: Vector3, rx: float, rz: float, h: float, rake: float, col: Color, band1, band2) -> void:
	var seg := 10
	var levels: Array = [[0.0, col]]
	if band2 != null:
		levels.append_array([[0.62, band2], [0.7, col], [0.76, band2], [0.84, col]])
	if band1 != null:
		levels.append([0.86, band1])
	levels.append([1.0, null])
	for li in levels.size() - 1:
		var y0: float = levels[li][0] * h
		var y1: float = levels[li + 1][0] * h
		var c: Color = levels[li][1]
		for k in seg:
			var a0 := TAU * k / seg
			var a1 := TAU * (k + 1) / seg
			var p := func(a: float, y: float) -> Vector3: return base + Vector3(rx * cos(a), y, rz * sin(a) + rake * y)
			TrafficBuilder._quad(st, p.call(a0, y0), p.call(a1, y0), p.call(a1, y1), p.call(a0, y1), c, true)
	# 上のふた (黒い穴)
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var top := base + Vector3(0, h * 0.97, rake * h)
		st.set_color(Color(0.03, 0.03, 0.03))
		for p in [top, top + Vector3(rx * cos(a1), 0, rz * sin(a1)), top + Vector3(rx * cos(a0), 0, rz * sin(a0))]:
			st.add_vertex(p)


## 2 点を結ぶ細い棒 (索・斜檣)
static func _strut(st: SurfaceTool, a: Vector3, b: Vector3, col: Color, w := 0.12) -> void:
	var dir := (b - a).normalized()
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized() * w
	var up := side.cross(dir).normalized() * w
	TrafficBuilder._quad(st, a - side, b - side, b + side, a + side, col, false)
	TrafficBuilder._quad(st, a - up, b - up, b + up, a + up, col, false)


## 甲板に置いた飛行機 (上から見た十字形)
static func _plane(st: SurfaceTool, c: Vector3, span: float, length: float) -> void:
	var g := Color(0.35, 0.4, 0.45)
	_box(st, c + Vector3(0, 0.6, 0), Vector3(1.6, 1.2, length), g)
	_box(st, c + Vector3(0, 0.6, -0.1 * length), Vector3(span, 0.25, 2.6), g)
	_box(st, c + Vector3(0, 0.8, 0.42 * length), Vector3(span * 0.35, 0.2, 1.2), g)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for e in placed:
		for n in [e.node, e.get("dock_node")] + e.get("user", []):
			if n != null:
				sh.move(n)
		e.pos2 = sh.v2(e.pos2)
	# 木をたどっている途中 (propagate_call) は子を足せないので、あとで
	_place.call_deferred()
