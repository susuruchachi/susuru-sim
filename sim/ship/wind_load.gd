class_name WindLoad
extends RefCounted
## 風が船の水面より上の部分を押す力。
##
## 面積: 船の 3D モデル (船体の水面より上・船室・マスト・煙突など全部) を横と正面から見た影
## (投影面積) を、格子に塗って測る。横から見た面積 A_L、正面から見た面積 A_F、横から見た影の
## 中心の前後位置 s_L (船体中央から前が正) と水面からの高さ s_H。
##
## 力: Blendermann (1994) "Parameter identification of wind loads on ships",
## J. Wind Eng. Ind. Aerodyn. 51 の式 (Fossen, Handbook of Marine Craft Hydrodynamics and Motion
## Control の MSS blendermann94 と同じ形)。γ = 相対風の向き (0 = 船首から, 右舷からが負):
##   den = 1 - δ/2 (1 - CDl/CDt) sin²2γ,  CDl = CDl_AF · A_F/A_L
##   C_X = -CDl_AF cos γ / den,  C_Y = CDt sin γ / den
##   C_N = (s_L/L_oa - 0.18 (|γ| - π/2)) C_Y,  横揺れ: 横力が水面から κ s_H の高さに働く
##   X = q C_X A_F,  Y = q C_Y A_L,  N = q C_N A_L L_oa,  q = ½ ρ_air V_r²
## 係数は表の 17 種の船の中ほど (CDt 0.9, CDl_AF 0.55/0.60, δ 0.6, κ 1.2)。
## 止まっている船は横へ流され、船室が後ろにある船は船首が風上を向く (風見効果)。
## 走っているときの風上への切り上がり・落とされは、横流れで生じる船体の力 (MMG) と合わせて出る。

const RHO_AIR := 1.225

var area_lateral := 0.0   ## A_L [m²]
var area_front := 0.0     ## A_F [m²]
var length_overall := 1.0 ## L_oa [m]
var s_L := 0.0            ## 横の影の中心: 船体中央より前が正 [m]
var s_H := 0.0            ## 横の影の中心の水面からの高さ [m]
var CDt := 0.9
var CDl_bow := 0.55       ## 向かい風
var CDl_stern := 0.60     ## 追い風
var delta := 0.6
var kappa := 1.2

## 直近の結果 (表示・テスト用)
var last := Vector3.ZERO
var last_gamma := 0.0
var last_speed := 0.0


## 相対風 (船に対する空気の流れではなく「船から見た風の速度」の逆: u_rw = u - u_w) から [X, Y, N]。
## 座標は MMG と同じ (x 前、y 右舷、N 右回頭が正)。
func forces(u_rw: float, v_rw: float) -> Vector3:
	var V2 := u_rw * u_rw + v_rw * v_rw
	last_speed = sqrt(V2)
	if V2 < 1.0e-6 or area_lateral <= 0.0:
		last = Vector3.ZERO
		return last
	var gam := -atan2(v_rw, u_rw)
	last_gamma = gam
	var cdl_af := CDl_bow if absf(gam) <= 0.5 * PI else CDl_stern
	var cdl := cdl_af * area_front / area_lateral
	var s2 := sin(2.0 * gam)
	var den := 1.0 - 0.5 * delta * (1.0 - cdl / CDt) * s2 * s2
	var cx := -cdl_af * cos(gam) / den
	var cy := CDt * sin(gam) / den
	var cn := (s_L / length_overall - 0.18 * (absf(gam) - 0.5 * PI)) * cy
	var q := 0.5 * RHO_AIR * V2
	last = Vector3(q * cx * area_front, q * cy * area_lateral, q * cn * area_lateral * length_overall)
	return last


## 横力の作用する高さ (水面から) [m]
func heel_lever() -> float:
	return kappa * s_H


## 船の座標の三角形 (前 = -Z, 右 = +X, 上 = +Y) から面積を測る。waterline_y: 水面の高さ。
## mid_z: 船体中央の z。三角形ごとに影の格子の中心が入るかを調べる (細かいモデルでも格子は粗くてよい)。
static func from_triangles(tris: PackedVector3Array, waterline_y := 0.0, mid_z := 0.0) -> WindLoad:
	var wl := WindLoad.new()
	if tris.size() < 3:
		return wl
	var bmin := tris[0]
	var bmax := tris[0]
	for p in tris:
		bmin = bmin.min(p)
		bmax = bmax.max(p)
	wl.length_overall = maxf(bmax.z - bmin.z, 0.1)
	if bmax.y <= waterline_y:
		return wl
	# 横から (z, y) と正面から (x, y)
	var lat := _shadow(tris, 2, bmin.z, bmax.z, 160, waterline_y, bmax.y, 64)
	var fro := _shadow(tris, 0, bmin.x, bmax.x, 64, waterline_y, bmax.y, 64)
	wl.area_lateral = lat[0]
	wl.area_front = fro[0]
	if lat[0] > 0.0:
		wl.s_L = -(lat[1] - mid_z)
		wl.s_H = lat[2] - waterline_y
	return wl


## 三角形を軸 axis (0 = x, 2 = z) と y の面へ映した影の [面積, 影の中心の axis 座標, 中心の y]
static func _shadow(tris: PackedVector3Array, axis: int, a0: float, a1: float, na: int,
		y0: float, y1: float, ny: int) -> Array:
	var da := maxf(a1 - a0, 1.0e-6) / na
	var dy := maxf(y1 - y0, 1.0e-6) / ny
	var grid := PackedByteArray()
	grid.resize(na * ny)
	for t in range(0, tris.size() - 2, 3):
		var p := tris[t]
		var q := tris[t + 1]
		var r := tris[t + 2]
		if p.y < y0 and q.y < y0 and r.y < y0:
			continue
		var ax := p[axis]
		var bx := q[axis]
		var cx := r[axis]
		# 格子の中心の番号の範囲
		var i0 := maxi(int(ceil((minf(ax, minf(bx, cx)) - a0) / da - 0.5)), 0)
		var i1 := mini(int(floor((maxf(ax, maxf(bx, cx)) - a0) / da - 0.5)), na - 1)
		var j0 := maxi(int(ceil((minf(p.y, minf(q.y, r.y)) - y0) / dy - 0.5)), 0)
		var j1 := mini(int(floor((maxf(p.y, maxf(q.y, r.y)) - y0) / dy - 0.5)), ny - 1)
		if i0 > i1 or j0 > j1:
			continue
		var e1x := bx - ax
		var e1y := q.y - p.y
		var e2x := cx - ax
		var e2y := r.y - p.y
		var det := e1x * e2y - e2x * e1y
		if absf(det) < 1.0e-12:
			continue
		var inv := 1.0 / det
		for j in range(j0, j1 + 1):
			var yy := y0 + (j + 0.5) * dy - p.y
			for i in range(i0, i1 + 1):
				var k := j * na + i
				if grid[k] != 0:
					continue
				var xx := a0 + (i + 0.5) * da - ax
				var s := (xx * e2y - e2x * yy) * inv
				var tt := (e1x * yy - xx * e1y) * inv
				if s >= 0.0 and tt >= 0.0 and s + tt <= 1.0:
					grid[k] = 1
	var n := 0
	var sa := 0.0
	var sy := 0.0
	for j in ny:
		for i in na:
			if grid[j * na + i] != 0:
				n += 1
				sa += a0 + (i + 0.5) * da
				sy += y0 + (j + 0.5) * dy
	if n == 0:
		return [0.0, 0.0, 0.0]
	return [n * da * dy, sa / n, sy / n]
