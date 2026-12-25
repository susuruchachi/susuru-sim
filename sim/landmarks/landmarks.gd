class_name Landmarks
extends Node3D
## 形に特徴のある名所を、作り込んだ 3D モデルで実際の場所に置く。
## 形は tools/make_landmarks.py が作る assets/landmarks/<id>.glb (x = 東, y = 上, z = 南、原点 = 地面)。
## その場所の地図の建物 (OSM の箱・遠くの街並み・各市の 3D データ) は covers() で除く。

signal approached(text: String)

## clear = 地図の建物を除く半径 [m] (建物の中心で判定)。near = 近づいたと知らせる距離 [m] (0 = 知らせない)
const LIST: Array[Dictionary] = [
	{id = "liberty", name = "自由の女神像", info = "1886年 フランスから贈られた銅像。台座からたいまつの先まで 93 m", lat = 40.689253, lon = -74.044532, clear = 58.0, near = 1500.0},
	{id = "royal_liver", name = "ロイヤル・リバー・ビルディング", info = "1911年 2 羽のライバー・バードがとまる時計塔", lat = 53.405837, lon = -2.995896, clear = 50.0, near = 700.0},
	{id = "cunard", name = "キュナード・ビルディング", info = "1917年 キュナード・ラインの本社だった建物", lat = 53.405131, lon = -2.995602, clear = 33.0, near = 0.0},
	{id = "port_of_liverpool", name = "ポート・オブ・リバプール・ビルディング", info = "1907年 港湾局の本部だった、大きな丸屋根の建物", lat = 53.404395, lon = -2.994916, clear = 46.0, near = 0.0},
	{id = "titanic_belfast", name = "タイタニック・ベルファスト", info = "2012年 タイタニックを造った船台のそばに建つ、船首の形の博物館", lat = 54.608130, lon = -5.909927, clear = 38.0, near = 1200.0},
]
## 遠くの街並み (Skyline) と同じ所まで見せる
const RANGE := 60000.0

var terrain: Object
var get_ship: Callable
var sky: SkyTime
var material: ShaderMaterial
var placed := {}   # id → MeshInstance3D
var _near := {}
var _t := 0.0


## 世界の点 (x, z) が名所の足元か。別スレッドからも呼べる
static func covers(p: Vector2) -> bool:
	for d in LIST:
		var c := Geo.to_world(d.lat, d.lon)
		if p.distance_squared_to(Vector2(c.x, c.z)) < d.clear * d.clear:
			return true
	return false


## 長方形 r (世界の x, z) にかかる名所の [中心 x, z, 半径] (r の左上から)
static func clears_in(r: Rect2) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for d in LIST:
		var c := Geo.to_world(d.lat, d.lon)
		if r.grow(d.clear).has_point(Vector2(c.x, c.z)):
			out.append(Vector3(c.x - r.position.x, c.z - r.position.y, d.clear))
	return out


static func cleared(p: Vector2, clears: Array[Vector3]) -> bool:
	for c in clears:
		if p.distance_squared_to(Vector2(c.x, c.y)) < c.z * c.z:
			return true
	return false


func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = load("res://sim/landmarks/landmark.gdshader")
	_place()


func set_night(n: float) -> void:
	material.set_shader_parameter("night", n)


func _place() -> void:
	for d in LIST:
		var p := Geo.to_world(d.lat, d.lon)
		var dist := Vector2(p.x, p.z).length()
		if placed.has(d.id):
			if dist > RANGE + 10000.0:
				placed[d.id].queue_free()
				placed.erase(d.id)
				_near.erase(d.id)
		elif dist < RANGE:
			var mi := MeshInstance3D.new()
			mi.name = d.id
			mi.mesh = _mesh(d.id)
			mi.material_override = material
			mi.position = p
			# 地球の丸みで下げるのはシェーダーなので、見える範囲の判定を広めに
			mi.extra_cull_margin = 300.0
			add_child(mi)
			placed[d.id] = mi


static func _mesh(id: String) -> Mesh:
	var s: Node = (load("res://assets/landmarks/%s.glb" % id) as PackedScene).instantiate()
	var m: Mesh = (s.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
	s.free()
	return m


func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0 or placed.is_empty():
		return
	_t = 1.0
	if sky:
		material.set_shader_parameter("hour", sky.hour)
	var pl: Node3D = get_ship.call() if get_ship.is_valid() else null
	for d in LIST:
		var mi: MeshInstance3D = placed.get(d.id)
		if mi == null:
			continue
		# 地面の高さ (細かい標高が読み込まれるにつれて直す)
		if terrain:
			var h := _ground(mi.position, d.clear)
			if h > 0.0:
				mi.position.y = h
		if pl == null or d.near <= 0.0:
			continue
		var near: bool = Vector2(pl.global_position.x - mi.position.x, pl.global_position.z - mi.position.z).length() < d.near
		if near and not _near.get(d.id, false):
			approached.emit("「%s」— %s" % [d.name, d.info])
		_near[d.id] = near


## 足元の地面の高さ。外国の標高は建物の屋根を含むことがあるので、まわりも測って低い方から 1/3 の値にする (0 = まだ読めない)
func _ground(p: Vector3, r: float) -> float:
	var hs: Array[float] = []
	for i in 9:
		var q := p if i == 8 else p + Vector3(cos(TAU * i / 8.0), 0.0, sin(TAU * i / 8.0)) * r
		var h: float = terrain.elev_at(q)
		if not is_nan(h) and h > 0.5:
			hs.append(h)
	if hs.is_empty():
		return 0.0
	hs.sort()
	return hs[hs.size() / 3]


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for mi in placed.values():
		sh.move(mi)
	_place()
