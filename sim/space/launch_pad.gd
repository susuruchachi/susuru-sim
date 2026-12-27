class_name LaunchPad
extends Node3D
## 発射台: 台 (炎を逃がす穴つき) と整備塔。海の上では脚で立つ。地形が届いたら、その高さに合わせて上げ下げする。

var lat := 0.0
var lon := 0.0
var terrain: Object
var radius := 30.0
var _h := 6.0                 # 台の厚み
var _y := 0.0
var _t := 0.0


func setup(r: RocketSpec, la: float, lo: float, ground: float) -> void:
	lat = la
	lon = lo
	var tall := r.tail - r.nose
	radius = maxf(r.stand_r * 3.2, 16.0)
	_y = ground
	var steel := Color(0.42, 0.44, 0.46)
	var red := Color(0.62, 0.13, 0.08)
	AircraftBuilder._part(self, "deck", func(st):
		var w := radius * 0.95
		var hole := r.stand_r * 0.8
		var c := (w + hole) * 0.5
		var s := w - hole
		for q in [[Vector3(c, 0, 0), Vector3(s, 1, w * 2)], [Vector3(-c, 0, 0), Vector3(s, 1, w * 2)], [Vector3(0, 0, c), Vector3(hole * 2, 1, s)], [Vector3(0, 0, -c), Vector3(hole * 2, 1, s)]]:
			AircraftBuilder._slab(st, q[0] + Vector3(0, -_h * 0.25, 0), Vector3(q[1].x, _h * 0.5, q[1].z), steel)
		for x in [-1.0, 1.0]:
			for z in [-1.0, 1.0]:
				AircraftBuilder._slab(st, Vector3(x * w * 0.8, -_h * 0.5 - 12.0, z * w * 0.8), Vector3(3, 24, 3), Color(0.55, 0.55, 0.53)))
	AircraftBuilder._part(self, "tower", func(st):
		var x := -(r.stand_r + 9.0)
		var a := 4.5
		var top := tall * 0.98
		for sx in [-a, a]:
			for sz in [-a, a]:
				AircraftBuilder._rod(st, Vector3(x + sx, 0, sz), Vector3(x + sx, top, sz), 0.45, red)
		var n := maxi(int(top / 9.0), 3)
		for i in n:
			var y0 := top * i / n
			var y1 := top * (i + 1) / n
			AircraftBuilder._slab(st, Vector3(x, y1, 0), Vector3(a * 2, 0.3, a * 2), red)
			for sg in [-1.0, 1.0]:
				AircraftBuilder._rod(st, Vector3(x - a, y0, a * sg), Vector3(x + a, y1, a * sg), 0.22, red)
				AircraftBuilder._rod(st, Vector3(x + a * sg, y0, -a), Vector3(x + a * sg, y1, a), 0.22, red)
		for i in 4:
			var y := tall * (0.28 + 0.17 * i)
			AircraftBuilder._slab(st, Vector3(x + a + 1.2, y, 0), Vector3(4.4, 1.6, 1.6), steel)
		AircraftBuilder._slab(st, Vector3(x, top + 2.0, 0), Vector3(1.2, 4.0, 1.2), red))
	place()


func top() -> float:
	return _y + _h


func place() -> void:
	var p := Geo.to_world(lat, lon)
	position = Vector3(p.x, top(), p.z)


func _process(dt: float) -> void:
	_t -= dt
	if _t > 0.0 or terrain == null or not visible:
		return
	_t = 1.0
	var h: float = terrain.height_at(Vector3(position.x, 1000.0, position.z))
	if is_nan(h):
		return
	# 台の下でいちばん高い所に合わせる
	for k in 6:
		var q := Vector3(position.x + cos(TAU * k / 6.0) * radius, 1000.0, position.z + sin(TAU * k / 6.0) * radius)
		var g: float = terrain.height_at(q)
		if not is_nan(g):
			h = maxf(h, g)
	_y = maxf(h, 0.0)
	place()


func geo_rebase(_sh: Geo.Shift) -> void:
	place()
