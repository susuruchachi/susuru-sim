class_name Airports
extends Node3D
## 世界中の実在の空港と滑走路 (assets/airports.json。元は OurAirports、パブリックドメイン。作り方は tools/make_airports.py)。
## - 見ている所のまわりの滑走路を、地面に沿った 1 枚の板として描く (白線・番号・夜の灯火・PAPI)
## - 地形の高さのタイルは、滑走路のまわりだけ両端の高さを結ぶ平らな面に直す (flatten)。
##   10 m 格子の標高のままでは、滑走路がでこぼこになるため。当たりも見た目も同じ高さを使う

const DATA := preload("res://assets/airports.json")
const STRIDE := 8
const SHOW_R := 25000.0
## 平らにする幅: 滑走路の縁から CORE [m] までは平ら、そこから BLEND [m] で元の地面に戻す
const CORE := 45.0
const BLEND := 110.0
const PAPI_DEG := [3.5, 3.17, 2.83, 2.5]


class Runway:
	var id := 0
	var airport := 0
	var lat1 := 0.0
	var lon1 := 0.0
	var lat2 := 0.0
	var lon2 := 0.0
	var h1 := 0.0
	var h2 := 0.0
	var width := 45.0
	var paved := true
	var lit := false
	## 着陸の始まり (末端) が滑走路の端からずれている長さ [m]
	var d1 := 0.0
	var d2 := 0.0

	## 端 e (0 / 1) から入るときの: 端の点 (高さつき)
	func end(e: int) -> Vector3:
		var p := Geo.to_world(lat1, lon1) if e == 0 else Geo.to_world(lat2, lon2)
		p.y = h1 if e == 0 else h2
		return p

	func length() -> float:
		var v := end(1) - end(0)
		return Vector2(v.x, v.z).length()

	## 端 e から入るときに進む向き (水平)
	func dir(e: int) -> Vector3:
		var v := end(1 - e) - end(e)
		v.y = 0.0
		return v.normalized()


static var _rw := PackedInt32Array()
static var _ap := PackedStringArray()
static var _lock := Mutex.new()

var terrain: Terrain
var camera: Camera3D
var _shown := {}          # 滑走路の番号 → {node, rw}
var _next := 0.0
var _seen := Vector2(INF, INF)
var _night := 0.0
static var _shader: Shader
static var _light_shader: Shader


static func _load() -> void:
	if not _rw.is_empty():
		return
	_lock.lock()
	if _rw.is_empty():
		var d: Dictionary = DATA.data
		var ap := Marshalls.base64_to_raw(d["ap"]).decompress(int(d["ap_size"]), FileAccess.COMPRESSION_DEFLATE)
		_ap = ap.get_string_from_utf8().split("\n")
		_rw = Marshalls.base64_to_raw(d["rw"]).decompress(int(d["rw_size"]), FileAccess.COMPRESSION_DEFLATE).to_int32_array()
	_lock.unlock()


static func count() -> int:
	_load()
	return _rw.size() / STRIDE


static func _s16(v: int) -> int:
	v &= 0xffff
	return v - 65536 if v >= 32768 else v


static func runway(i: int) -> Runway:
	_load()
	var o := i * STRIDE
	var r := Runway.new()
	r.id = i
	r.lat1 = _rw[o] * 1.0e-6
	r.lon1 = _rw[o + 1] * 1.0e-6
	r.lat2 = _rw[o + 2] * 1.0e-6
	r.lon2 = _rw[o + 3] * 1.0e-6
	# 海面より低い空港 (スキポールなど) は、海に沈まないよう 1 m に上げる
	r.h1 = maxf(_s16(_rw[o + 4]) * 0.2, 1.0)
	r.h2 = maxf(_s16(_rw[o + 4] >> 16) * 0.2, 1.0)
	r.width = (_rw[o + 5] & 0xffff) * 0.1
	r.paved = (_rw[o + 5] >> 16) & 1 == 1
	r.lit = (_rw[o + 5] >> 17) & 1 == 1
	r.airport = _rw[o + 6]
	r.d1 = _s16(_rw[o + 7])
	r.d2 = _s16(_rw[o + 7] >> 16)
	return r


## 空港の {icao, iata, name, size}
static func airport(i: int) -> Dictionary:
	_load()
	var p := _ap[i].split("\t")
	return {"id": i, "icao": p[0], "iata": p[1], "name": p[2], "size": int(p[3])}


## 滑走路の名前 (端 e から入るとき。"34L" など)
static func runway_name(r: Runway, e: int) -> String:
	_load()
	var names := _ap[r.airport].split("\t")[4].split("/")
	var i := r.id
	while i > 0 and _rw[(i - 1) * STRIDE + 6] == r.airport:
		i -= 1
	var two := names[r.id - i].split(",") if r.id - i < names.size() else PackedStringArray(["", ""])
	return two[e]


## 緯度経度の箱の中の滑走路の番号
static func in_box(lat0: float, lat1: float, lon0: float, lon1: float) -> PackedInt32Array:
	_load()
	var out := PackedInt32Array()
	var a0 := int(lat0 * 1e6)
	var a1 := int(lat1 * 1e6)
	var o0 := int(lon0 * 1e6)
	var o1 := int(lon1 * 1e6)
	# 空港は 1 本目の滑走路の緯度の順に並ぶ。空港の中のずれ (0.1°) を足して二分探索
	var lo := 0
	var hi := count()
	while lo < hi:
		var m := (lo + hi) / 2
		if _rw[m * STRIDE] < a0 - 200000:
			lo = m + 1
		else:
			hi = m
	for i in range(lo, count()):
		var o := i * STRIDE
		var la := _rw[o]
		if la > a1 + 200000:
			break
		if maxi(la, _rw[o + 2]) >= a0 and mini(la, _rw[o + 2]) <= a1 and maxi(_rw[o + 1], _rw[o + 3]) >= o0 and mini(_rw[o + 1], _rw[o + 3]) <= o1:
			out.append(i)
	return out


## 世界の点のまわり r [m] の滑走路
static func near(p: Vector3, r: float) -> Array[Runway]:
	var ll := Geo.to_latlon(p)
	var dla := r / 111000.0
	var dlo := dla / maxf(cos(deg_to_rad(ll.x)), 0.1)
	var out: Array[Runway] = []
	for i in in_box(ll.x - dla, ll.x + dla, ll.y - dlo, ll.y + dlo):
		out.append(runway(i))
	return out


## 近い空港の一覧 (近い順): [{id, icao, iata, name, size, dist, runways: [Runway]}]
static func nearest_airports(p: Vector3, r: float, limit := 12) -> Array:
	var by := {}
	for rw in near(p, r):
		if not by.has(rw.airport):
			var a := airport(rw.airport)
			a["runways"] = []
			a["dist"] = Vector2(rw.end(0).x - p.x, rw.end(0).z - p.z).length()
			by[rw.airport] = a
		by[rw.airport]["runways"].append(rw)
	var l := by.values()
	l.sort_custom(func(a, b): return a["dist"] < b["dist"])
	return l.slice(0, limit)


## 名前・ICAO・IATA で探す (世界中)
static func search(text: String, limit := 30) -> Array:
	_load()
	var out := []
	var s := text.strip_edges().to_lower()
	if s.length() < 2:
		return out
	for i in _ap.size():
		var l := _ap[i].to_lower()
		if not l.contains(s):
			continue
		var a := airport(i)
		var rank := 3 - int(a["size"])
		if a["icao"].to_lower() == s or a["iata"].to_lower() == s:
			rank = -1
		elif not String(a["name"]).to_lower().contains(s) and not String(a["icao"]).to_lower().contains(s):
			continue
		a["rank"] = rank
		out.append(a)
	out.sort_custom(func(a, b): return a["rank"] < b["rank"])
	return out.slice(0, limit)


## 空港の滑走路 (長い順)
static func runways_of(ap: int) -> Array[Runway]:
	_load()
	var out: Array[Runway] = []
	for i in count():
		if _rw[i * STRIDE + 6] == ap:
			out.append(runway(i))
	out.sort_custom(func(a, b): return a.length() > b.length())
	return out


## 着陸の案内 (ILS のような表示): p から、向き fwd の先にある滑走路のうち、いちばん正面のもの。
## {rw, e, name, airport, dist (末端まで m), loc (横のずれ [度]、右にずれている = 正), gs (降りる角 [度])}
static func approach(p: Vector3, fwd: Vector3, r := 25000.0) -> Dictionary:
	var best := {}
	var score := 1.0e9
	for rw in near(p, r):
		if rw.length() < 500.0:
			continue
		for e in 2:
			var d := rw.dir(e)
			if d.dot(Vector3(fwd.x, 0.0, fwd.z).normalized()) < 0.6:
				continue
			var aim := rw.end(e) + d * ((rw.d1 if e == 0 else rw.d2) + 300.0)
			var v := aim - p
			var along := v.x * d.x + v.z * d.z
			if along < 60.0:
				continue
			var side := -(v.x * -d.z + v.z * d.x)
			var loc := rad_to_deg(atan2(side, along))
			if absf(loc) > 35.0:
				continue
			var sc := along + absf(side) * 6.0
			if sc < score:
				score = sc
				best = {"rw": rw, "e": e, "dist": along - 300.0, "loc": loc, "gs": rad_to_deg(atan2(-v.y, along))}
	if not best.is_empty():
		best["name"] = runway_name(best["rw"], best["e"])
		best["airport"] = airport(best["rw"].airport)
	return best


# ---------------------------------------------------------------- 地面を平らにする

## 高さのタイルの画像を、滑走路のまわりだけ平らにする。gsi: 地理院の形 (0.01 m)、false: Terrarium。直したら true
static func flatten(img: Image, z: int, tx: int, ty: int, gsi: bool) -> bool:
	if z < 10:
		return false
	var n := float(1 << z)
	var lon0 := tx / n * 360.0 - 180.0
	var lon1 := (tx + 1) / n * 360.0 - 180.0
	var lat1 := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * ty / n))))
	var lat0 := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (ty + 1) / n))))
	var list := in_box(lat0 - 0.004, lat1 + 0.004, lon0 - 0.006, lon1 + 0.006)
	if list.is_empty():
		return false
	var mpp := 40075016.7 * cos(deg_to_rad((lat0 + lat1) * 0.5)) / n / 256.0
	var data := img.get_data()
	# 重みつき平均: 交わる滑走路どうしは近い方を強く
	var sum := {}
	for i in list:
		var r := runway(i)
		var a := _pix(r.lat1, r.lon1, n, tx, ty)
		var b := _pix(r.lat2, r.lon2, n, tx, ty)
		var L := a.distance_to(b)
		if L < 0.5:
			continue
		var d := (b - a) / L
		var core := (r.width * 0.5 + CORE) / mpp
		var reach := core + BLEND / mpp
		var lo := a.min(b) - Vector2.ONE * reach
		var hi := a.max(b) + Vector2.ONE * reach
		for y in range(maxi(int(lo.y), 0), mini(int(hi.y) + 1, 255) + 1):
			for x in range(maxi(int(lo.x), 0), mini(int(hi.x) + 1, 255) + 1):
				var q := Vector2(x + 0.5, y + 0.5) - a
				var t := q.dot(d)
				var out := Vector2(maxf(maxf(-t, t - L), 0.0), maxf(absf(q.cross(d)) - r.width * 0.5 / mpp, 0.0)).length() - CORE / mpp
				if out > reach - core:
					continue
				var k := 1.0 - smoothstep(0.0, reach - core, out)
				var h := lerpf(r.h1, r.h2, clampf(t / L, 0.0, 1.0))
				var w := k / (1.0 + q.cross(d) * q.cross(d))
				var key := y * 256 + x
				var s: Vector3 = sum.get(key, Vector3.ZERO)
				sum[key] = Vector3(s.x + h * w, s.y + w, maxf(s.z, k))
	if sum.is_empty():
		return false
	for key: int in sum:
		var s: Vector3 = sum[key]
		if s.y < 1.0e-9 or s.z <= 0.001:
			continue
		var h := s.x / s.y
		var o := key * 3
		if gsi:
			var v := data[o] << 16 | data[o + 1] << 8 | data[o + 2]
			if v >= 1 << 23:
				if s.z < 0.999:
					continue   # 海・川はそのまま (滑走路のすぐまわりだけ陸にする)
			else:
				h = lerpf(v * 0.01, h, s.z)
			var c := maxi(roundi(maxf(h, 1.0) * 100.0), 1)
			data[o] = c >> 16 & 255
			data[o + 1] = c >> 8 & 255
			data[o + 2] = c & 255
		else:
			var old := data[o] * 256.0 + data[o + 1] + data[o + 2] / 256.0 - 32768.0
			if old <= 0.0 and s.z < 0.999:
				continue
			var c := roundi((lerpf(old, h, s.z) + 32768.0) * 256.0)
			data[o] = c >> 16 & 255
			data[o + 1] = c >> 8 & 255
			data[o + 2] = c & 255
	img.set_data(256, 256, false, Image.FORMAT_RGB8, data)
	return true


static func _pix(lat: float, lon: float, n: float, tx: int, ty: int) -> Vector2:
	var fx := (lon + 180.0) / 360.0 * n - tx
	var fy := (1.0 - log(tan(PI * 0.25 + deg_to_rad(lat) * 0.5)) / PI) * 0.5 * n - ty
	return Vector2(fx, fy) * 256.0


# ---------------------------------------------------------------- 描く

func set_night(v: float) -> void:
	_night = v
	for k in _shown:
		_shade(_shown[k])


func _shade(s: Dictionary) -> void:
	if s.node:
		for c in s.node.get_children():
			if c is GeometryInstance3D and c.material_override is ShaderMaterial:
				c.material_override.set_shader_parameter("night", _night)


func _process(delta: float) -> void:
	_next -= delta
	if camera == null or terrain == null or _next > 0.0:
		return
	_next = 0.2
	var c := camera.global_position
	if Vector2(c.x, c.z).distance_to(_seen) > 1500.0:
		_seen = Vector2(c.x, c.z)
		var want := {}
		for r in near(c, SHOW_R):
			want[r.id] = r
		for id in _shown.keys():
			if not want.has(id):
				if _shown[id].node:
					_shown[id].node.queue_free()
				_shown.erase(id)
		var ids := want.keys()
		ids.sort_custom(func(x, y): return (want[x] as Runway).end(0).distance_squared_to(c) < (want[y] as Runway).end(0).distance_squared_to(c))
		for id in ids:
			if not _shown.has(id):
				_shown[id] = {"node": null, "rw": want[id]}
	# 高さは滑走路の両端のデータで決まる (地面の方を flatten が合わせる) ので、地形を待たずに出す (1 回に 3 本)
	var left := 3
	for id in _shown:
		var s: Dictionary = _shown[id]
		if s.node == null and left > 0:
			left -= 1
			s.node = _build(s.rw)
			add_child(s.node)
			_shade(s)
	_update_papi(c)


func _build(r: Runway) -> Node3D:
	var root := Node3D.new()
	var a := r.end(0)
	var d := r.dir(0)
	var right := Vector3(-d.z, 0.0, d.x)
	var L := r.length()
	root.position = Vector3(a.x, 0.0, a.z)
	var n := maxi(int(L / 40.0), 2)
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var hs := PackedFloat32Array()
	for i in n + 1:
		var t := L * i / n
		var h := lerpf(r.h1, r.h2, t / L)
		hs.append(h)
		for s in [-0.5, 0.5]:
			var q: Vector3 = d * t + right * (s * r.width)
			v.append(Vector3(q.x, h + 0.06, q.z))
			uv.append(Vector2(s * r.width, t))
		if i > 0:
			var b := i * 2
			idx.append_array([b - 2, b, b - 1, b - 1, b, b + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = mesh.get_aabb().grow(120.0)
	if _shader == null:
		_shader = preload("res://sim/aircraft/runway.gdshader")
		_light_shader = preload("res://sim/aircraft/runway_lights.gdshader")
	var m := ShaderMaterial.new()
	m.shader = _shader
	m.set_shader_parameter("size", Vector2(r.width, L))
	m.set_shader_parameter("displaced", Vector2(r.d1, r.d2))
	m.set_shader_parameter("paved", 1.0 if r.paved else 0.0)
	mi.material_override = m
	root.add_child(mi)
	var at := func(t: float) -> float:
		var f := clampf(t / L * n, 0.0, n - 0.001)
		return lerpf(hs[int(f)], hs[int(f) + 1], f - int(f))
	if r.paved:
		for e in 2:
			var disp := r.d1 if e == 0 else r.d2
			var t0 := disp + 42.0 if e == 0 else L - disp - 42.0
			var lb := Label3D.new()
			var nm := runway_name(r, e)
			var tail := nm.right(1)
			lb.text = nm if tail >= "0" and tail <= "9" else nm.left(-1) + "\n" + tail
			lb.font_size = 128
			lb.outline_size = 0
			lb.line_spacing = -20
			lb.modulate = Color(0.85, 0.85, 0.83)
			lb.pixel_size = 9.0 / 128.0
			lb.shaded = true
			lb.double_sided = false
			lb.visibility_range_end = 2500.0
			var fw := d if e == 0 else -d
			lb.transform = Transform3D(Basis(fw.cross(Vector3.UP), fw, Vector3.UP), d * t0 + Vector3(0.0, at.call(t0) + 0.12, 0.0))
			root.add_child(lb)
	if r.lit:
		root.add_child(_lights(r, L, d, right, at))
	return root


## 滑走路灯 (白、終わり 600 m は橙)、末端灯 (緑・赤)、進入灯 (白)、PAPI (4 つ。色は _update_papi)
func _lights(r: Runway, L: float, d: Vector3, right: Vector3, at: Callable) -> MultiMeshInstance3D:
	var pts: Array = []   # [点, 色 (1 から見たとき), 色 (2 から見たとき)]
	var white := Color(1.0, 0.95, 0.82)
	var amber := Color(1.0, 0.6, 0.15)
	var green := Color(0.15, 1.0, 0.45)
	var red := Color(1.0, 0.08, 0.05)
	var put := func(t: float, s: float, c1: Color, c2: Color):
		var q := d * t + right * s
		pts.append([Vector3(q.x, float(at.call(t)) + 0.5, q.z), c1, c2])
	var n := int(L / 60.0)
	for i in n + 1:
		var t := L * i / n
		for s in [-1.0, 1.0]:
			put.call(t, s * (r.width * 0.5 + 1.5), white if t < L - 600.0 else amber, white if t > 600.0 else amber)
	for i in 9:
		var s := (i / 8.0 - 0.5) * r.width
		put.call(-1.0, s, green, red)
		put.call(L + 1.0, s, red, green)
	if L > 1500.0:
		for i in range(1, 15):
			for w in ([-6.0, -3.0, 0.0, 3.0, 6.0] if i == 5 or i == 10 else [-1.0, 1.0]):
				put.call(-i * 60.0, w, white, Color.BLACK)
				put.call(L + i * 60.0, w, Color.BLACK, white)
	var papi := pts.size()
	for e in 2:
		var t := (r.d1 if e == 0 else r.d2) + 300.0
		for k in 4:
			# 進む向きの左。滑走路に近い方ほど急な角度で赤に変わる
			var s := r.width * 0.5 + 15.0 + 9.0 * k
			put.call(t if e == 0 else L - t, -s if e == 0 else s, white if e == 0 else Color.BLACK, Color.BLACK if e == 0 else white)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = QuadMesh.new()
	mm.instance_count = pts.size()
	for i in pts.size():
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, pts[i][0]))
		mm.set_instance_color(i, pts[i][1])
		mm.set_instance_custom_data(i, pts[i][2])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = _light_shader
	m.set_shader_parameter("dir1", d)
	mi.material_override = m
	mi.set_meta("papi", papi)
	mi.name = "Lights"
	return mi


## PAPI: 見る角度で白・赤に変わる。4 つのうち 2 つずつなら 3° の降り方
func _update_papi(cam: Vector3) -> void:
	for id in _shown:
		var node: Node3D = _shown[id].node
		if node == null or not node.has_node("Lights"):
			continue
		var mi: MultiMeshInstance3D = node.get_node("Lights")
		var k0: int = mi.get_meta("papi")
		for e in 2:
			var p := node.position + mi.multimesh.get_instance_transform(k0 + e * 4).origin
			var v := cam - p
			var dist := Vector2(v.x, v.z).length()
			if dist > 15000.0:
				continue
			var el := rad_to_deg(atan2(v.y, maxf(dist, 1.0)))
			for k in 4:
				var c: Color = Color(1.0, 0.95, 0.85) if el > PAPI_DEG[k] else Color(1.0, 0.05, 0.03)
				var i := k0 + e * 4 + k
				if e == 0:
					mi.multimesh.set_instance_color(i, c)
				else:
					mi.multimesh.set_instance_custom_data(i, c)


func geo_rebase(sh: Geo.Shift) -> void:
	_seen = sh.v2(_seen) if _seen.is_finite() else _seen
	for id in _shown:
		if _shown[id].node:
			sh.tile(_shown[id].node)
