class_name HullLine
extends RefCounted
## 氷との当たりに使う、水線のあたりの船体の形: 前後の位置 z ごとの半幅。

const N := 32
var half := PackedFloat32Array()   # 船首から船尾まで N 区間の真ん中での半幅
var z0 := 0.0
var z1 := 1.0
var beam := 1.0       # 一番広い所の半幅
var entrance := 0.4   # 船首の水線の開き (片側) [rad]


func _init(tris: PackedVector3Array, waterline: float, keel: float) -> void:
	half.resize(N)
	half.fill(0.0)
	z0 = INF
	z1 = -INF
	var segs := PackedVector2Array()
	for y in [waterline, lerpf(waterline, keel, 0.25)]:
		for i in range(0, tris.size() - 2, 3):
			var hit := PackedVector2Array()
			for k in 3:
				var a := tris[i + k]
				var b := tris[i + (k + 1) % 3]
				if (a.y < y) != (b.y < y):
					var p := a.lerp(b, (y - a.y) / (b.y - a.y))
					hit.append(Vector2(p.z, absf(p.x)))
			if hit.size() == 2:
				segs.append_array(hit)
				z0 = minf(z0, minf(hit[0].x, hit[1].x))
				z1 = maxf(z1, maxf(hit[0].x, hit[1].x))
	if segs.is_empty():
		z0 = 0.0
		z1 = 1.0
		return
	var dz := (z1 - z0) / N
	for i in range(0, segs.size(), 2):
		var a := segs[i]
		var b := segs[i + 1]
		if a.x > b.x:
			var t := a
			a = b
			b = t
		for j in range(clampi(int((a.x - z0) / dz), 0, N - 1), clampi(int((b.x - z0) / dz), 0, N - 1) + 1):
			var z := clampf(z0 + (j + 0.5) * dz, a.x, b.x)
			var x := lerpf(a.y, b.y, (z - a.x) / maxf(b.x - a.x, 1e-6))
			half[j] = maxf(half[j], x)
	for x in half:
		beam = maxf(beam, x)
	# 船首から 2 割の所までの開き
	entrance = clampf(atan(at(z0 + 0.15 * (z1 - z0)) / (0.15 * (z1 - z0))), 0.17, 1.2)


## z での半幅 (船首・船尾の外は 0)
func at(z: float) -> float:
	var t := (z - z0) / (z1 - z0) * N - 0.5
	if t < -0.5 or t > N - 0.5:
		return 0.0
	var i := clampi(floori(t), 0, N - 2)
	return maxf(lerpf(half[i], half[i + 1], t - i), 0.0)


## z、舷 side (右 1、左 -1) での外向きの向き (船の x, z)
func normal(z: float, side: float) -> Vector2:
	var e := (z1 - z0) / N
	return Vector2(side, -(at(z + e) - at(z - e)) / (2.0 * e)).normalized()
