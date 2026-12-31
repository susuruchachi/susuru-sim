class_name IceShelf
extends RefCounted
## 南極の棚氷 (海に浮いた厚い氷。縁は高さ数十 m の崖で、船は入れない) の範囲。海図に描くのと、
## 棚氷の中で始まった船を外の海へ出すのに使う。形は tools/make_ice_shelves.py (OpenStreetMap の海岸線)。
## 船の当たりは地形の高さ (Terrain) の方なので、縁は海図と 1 km ほどずれることがある

const PATH := "res://sim/terrain/ice_shelves.json"

static var _list: Array[Dictionary] = []


## [{name, pts: 緯度経度 (x = 経度, y = 緯度), box, mesh, line, at, w}]
static func list() -> Array[Dictionary]:
	if _list.is_empty():
		var d = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		for e: Dictionary in (d.shelves if d is Dictionary else []):
			var pts := PackedVector2Array()
			for i in range(0, e.pts.size(), 2):
				pts.append(Vector2(e.pts[i], e.pts[i + 1]))
			var box := Rect2(pts[0], Vector2.ZERO)
			for p in pts:
				box = box.expand(p)
			_list.append({"name": e.name, "pts": pts, "box": box})
	return _list


static func inside(lat: float, lon: float) -> bool:
	if lat > -60.0:
		return false
	var p := Vector2(wrapf(lon, -180.0, 180.0), lat)
	for e in list():
		if (e.box as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, e.pts):
			return true
	return false


## 棚氷の中の点から、真北の外の海の緯度 (棚氷の外に最後に出た所から 10 km ほど先)
static func way_out(lat: float, lon: float) -> float:
	var out := lat
	var y := lat
	while y < -60.0:
		if inside(y, lon):
			out = y
		y += 0.02
	return out + 0.1


## 海図に描く形。座標は世界地図を 1 とした大きさで、at (範囲の真ん中) から測る (大きく拡大しても粗くならない)
static func shape(e: Dictionary) -> Dictionary:
	if e.has("mesh"):
		return e
	var t := PackedVector2Array()
	for p: Vector2 in e.pts:
		t.append(Vector2((p.x + 180.0) / 360.0, (1.0 - asinh(tan(deg_to_rad(p.y))) / PI) * 0.5))
	var box := Rect2(t[0], Vector2.ZERO)
	for p in t:
		box = box.expand(p)
	e.at = box.get_center()
	e.half = box.size * 0.5
	var v := PackedVector3Array()
	for p in t:
		var q: Vector2 = p - e.at
		v.append(Vector3(q.x, q.y, 0.0))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	# 三角形に分ける計算は、小さな座標では細かい形をつぶすので大きくして渡す
	arr[Mesh.ARRAY_INDEX] = Geometry2D.triangulate_polygon(Transform2D.IDENTITY.scaled(Vector2.ONE * 1.0e6) * PackedVector2Array(Array(v).map(func(q): return Vector2(q.x, q.y))))
	e.mesh = ArrayMesh.new()
	if not (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
		e.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	# 縁。日付変更線で切った所には線を引かない
	var idx := PackedInt32Array()
	for i in v.size():
		var k := (i + 1) % v.size()
		if absf(e.pts[i].x) < 179.95 or absf(e.pts[k].x) < 179.95:
			idx.append(i)
			idx.append(k)
	arr[Mesh.ARRAY_INDEX] = idx
	e.line = ArrayMesh.new()
	e.line.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arr)
	return e
