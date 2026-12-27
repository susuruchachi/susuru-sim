class_name CraftWaterFx
extends Node3D
## 宇宙船が海に触れている所の見た目: 船体のまわりの盛り上がる波と泡、しぶき。
## 船の HullWaterFx と同じ考え方 (水を押す速さ v_n → よどみ点の水頭 → 波の高さ) だが、宇宙船はどんな姿勢でも浮くので、
## 喫水線は船体の表面の点 (CraftHydro.skin) のうち水面のそばにあるものから、少しずつ調べ直す。

const ROUND := 12                  # 何コマで船体を 1 周調べるか
const G := 9.81

var spray := Spray.new()
var quality := 1
var _n := 0
var _i := 0
var _live := false
# 区間ごと: [機体の座標の点の和, 外向きの和, 数]
var _sum: Array = []
var _bins: Array = []              # 調べ終わった区間 {p, n (機体の座標), len} か null
var _eta := PackedFloat32Array()
var _foam := PackedFloat32Array()
var _acc := PackedFloat32Array()
var _hit := 0.0


func _ready() -> void:
	add_child(spray)


func update(dt: float, r: Rocket) -> void:
	var o := r.ocean
	if o == null:
		return
	if not r.on_water or not r.hydro.ready():
		if _live:
			_live = false
			o.craft = null
			o.set_hull_sources(_none(), _none(), 0, Vector2.ZERO)
			_n = 0
		return
	_live = true
	o.craft = r
	var cap := o.hull_source_capacity()
	if _n != cap:
		_n = cap
		quality = clampi(GraphicsQuality.value("spray"), 0, 2)
		spray.set_capacity([240, 600, 1200][quality])
		spray.set_foam(o.foam_texture())
		_sum = _fresh()
		_bins.resize(cap)
		_bins.fill(null)
		for a in [_eta, _foam, _acc]:
			a.resize(cap)
			a.fill(0.0)
	var h := r.hydro
	var xf := r.get_global_transform_interpolated()
	var b := xf.basis
	var m := h.skin.size()
	var from := _i * m / ROUND
	_i += 1
	var mid := xf * h.box.get_center()
	for k in range(from, _i * m / ROUND):
		var p := xf * h.skin[k]
		if absf(p.y - h.height(p)) > h.cell * 1.2:
			continue
		var d := p - mid
		var t := clampf(d.dot(h.e1) / h.half1 * 0.5 + 0.5, 0.0, 0.9999)
		var at := int(t * (cap / 2)) + (cap / 2 if d.dot(h.e2) > 0.0 else 0)
		_sum[at][0] += h.skin[k]
		_sum[at][1] += h.skin_n[k]
		_sum[at][2] += 1.0
	if _i >= ROUND:
		_i = 0
		for k in cap:
			var it: Array = _sum[k]
			_bins[k] = [it[0] / it[2], (it[1] as Vector3).normalized()] if it[2] > 0.0 else null
		_sum = _fresh()
	var L := 2.0 * h.half1
	var seg := L / (cap / 2)
	var v := r.linear_velocity
	var draft := clampf(h.sunk / maxf(L * h.half2 * 1.4, 1.0), 0.3, 40.0)
	var A := PackedVector4Array()
	var B := PackedVector4Array()
	A.resize(cap)
	B.resize(cap)
	var n := 0
	var ks := minf(1.0, dt / 0.15)
	for k in cap:
		var eta := 0.0
		var foam := 0.0
		var p := Vector3.ZERO
		var nh := Vector2.ZERO
		if _bins[k] != null:
			p = xf * (_bins[k][0] as Vector3)
			var nw: Vector3 = b * (_bins[k][1] as Vector3)
			nh = Vector2(nw.x, nw.z)
			if nh.length() > 0.05:
				nh = nh.normalized()
			p.y = h.height(p)
			var vr := v + r.angular_velocity.cross(p - xf.origin) - h._vw[1]
			var vn := vr.dot(nw)
			var go := Vector2(vr.x, vr.z).length()
			var head := vn * vn / (2.0 * G)
			if vn > 0.0:
				eta = minf(maxf(1.2 * head, 2.2 * go * vn / G / (1.0 + go / sqrt(G * draft))), 0.6 * go * go / G + head)
				eta = 0.5 * draft * tanh(eta / (0.5 * draft))
			else:
				eta = -0.3 * draft * tanh(0.5 * head / (0.3 * draft))
			foam = clampf(smoothstep(0.6, 2.5, vn) + 0.35 * smoothstep(1.5, 6.0, go) + 0.7 * smoothstep(0.3, 1.2, absf(vr.y)) + smoothstep(0.6, 2.0, eta), 0.0, 1.0)
			_splash(k, p, nh, vn, eta, seg, v, dt, L)
		_eta[k] += (eta - _eta[k]) * ks
		_foam[k] += (foam - _foam[k]) * ks
		if _bins[k] == null or absf(_eta[k]) < 0.005 and _foam[k] < 0.02:
			continue
		A[n] = Vector4(p.x, p.z, _eta[k], maxf(0.7 * seg, 0.4))
		B[n] = Vector4(nh.x, nh.y, _foam[k], clampf(maxf(0.4 + 1.3 * absf(_eta[k]), 0.01 * L), 0.35, 0.12 * L))
		n += 1
	o.set_hull_sources(A, B, n, Vector2(v.x, v.z), r.angular_velocity.y, Vector2(xf.origin.x, xf.origin.z))


func _splash(k: int, p: Vector3, nh: Vector2, vn: float, eta: float, seg: float, v: Vector3, dt: float, L: float) -> void:
	var push := maxf(vn - 1.4, 0.0) + 0.6 * maxf(eta - 0.5, 0.0)
	if push <= 0.0:
		return
	var sc := clampf(minf(eta / 0.35, L / 25.0), 1.0, 8.0)
	var most: float = [90.0, 220.0, 450.0][quality] / _n * 5.0
	_acc[k] = minf(_acc[k] + minf(23.0 * push * push * seg * [0.4, 1.0, 1.8][quality] / minf(sc, 3.0), most) * dt, 6.0)
	var up := minf(maxf(vn, sqrt(2.0 * G * maxf(eta, 0.0))), 30.0)
	var out := Vector3(nh.x, 0.0, nh.y)
	var along := Vector3(-nh.y, 0.0, nh.x)
	while _acc[k] >= 1.0:
		_acc[k] -= 1.0
		spray.emit(p + along * randf_range(-0.5, 0.5) * seg + out * 0.4 * sc, v * 0.25 + out * up * randf_range(0.2, 0.9) + Vector3.UP * up * randf_range(0.35, 1.0),
			randf_range(0.2, 0.6) * clampf(vn / 3.0, 0.7, 2.0) * minf(sc, 3.0), randf_range(0.7, 1.5) * sqrt(sc), p.y - 0.3 * sc)


func _fresh() -> Array:
	var a := []
	for i in _n:
		a.append([Vector3.ZERO, Vector3.ZERO, 0.0])
	return a


func _none() -> PackedVector4Array:
	var a := PackedVector4Array()
	a.resize(_n)
	return a


func _exit_tree() -> void:
	var r := get_parent() as Rocket
	if _live and r and is_instance_valid(r.ocean) and r.ocean.craft == r:
		r.ocean.craft = null
		r.ocean.set_hull_sources(_none(), _none(), 0, Vector2.ZERO)
