class_name WxFrame
extends RefCounted
## ある時刻の、船のまわりの天気の格子 (緯度・経度に等間隔)。

enum { RAIN, CLOUD, WIND_E, WIND_N }

## 時刻 [UNIX 秒、UTC]
var time := 0.0
## 格子の始め (北西の角) と間隔 [度]。dlat は負 (北から南へ)
var lat0 := 0.0
var lon0 := 0.0
var dlat := -0.25
var dlon := 0.25
var nlat := 0
var nlon := 0
## 雨 [mm/h]、雲の量 0〜1、東向き・北向きの風 [m/s]
var data: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]


## 4 点からの直線補間。範囲の外は端の値
func at(what: int, lat: float, lon: float) -> float:
	var y := clampf((lat - lat0) / dlat, 0.0, nlat - 1.001)
	var x := clampf(wrapf(lon - lon0, -180.0, 180.0) / dlon, 0.0, nlon - 1.001)
	var i := int(y)
	var j := int(x)
	var fx := x - j
	var d := data[what]
	var k := i * nlon + j
	return lerpf(lerpf(d[k], d[k + 1], fx), lerpf(d[k + nlon], d[k + nlon + 1], fx), y - i)
