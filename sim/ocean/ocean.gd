class_name Ocean
extends Node3D
## 波のある海。
## 深海の分散関係 ω² = g·k に従う成分波を重ねたゲルストナー波 (トロコイド波) で海面を決める。
## 水の粒子は円を描いて動くので、波頭は尖り谷は平らになる (実際の海の波の形)。
## 物理 (CPU) と描画 (シェーダー) が同じ式・同じ時刻を使うので、見た目と浮力がずれない。

const GRAVITY := 9.81
const MAX_WAVES := 8

## 海水の密度 [kg/m³]
@export var water_density := 1025.0
## 波の全体の強さ (0 = 凪)
@export var wave_scale := 1.0
## 波を付ける範囲の大きさ [m] と分割数 (外側は地平線まで平らな板 + 法線だけの波)
@export var mesh_size := 600.0
@export var mesh_subdivisions := 240
## 波頭の尖り (0 = 正弦波)。成分波の傾きの和に掛かる (Σ chop·a·k < 1 なら面が裏返らない)
@export var choppiness := 1.4

## 各波: Vector4(進む向き[度], 波長[m], 振幅[m], 位相[rad])
var waves: Array[Vector4] = []
## シミュレーション時刻 [s]。物理ステップで進める。
var time := 0.0
## 海況から決まる風速 [m/s] (海面上 19.5 m、十分発達した海)
var wind_speed := 0.0
## 風の吹いて行く向き [度] (波の進む向きと同じ角度の取り方: 0 = +X へ、90 = +Z へ)。
## 波もこの向きを中心に進む。set_wind_dir で変える。
var wind_dir_deg := 0.0
## 風速を海況と別に決める [m/s, 海面上 10 m] (負 = 海況なりの風)
var wind_override := -1.0
## 天気で風向が平均からふらつく角度 [°] と、突風の強さの倍率 (Weather が決める)
var wind_veer_deg := 0.0
var gust_scale := 1.0
## うねり (遠くの嵐から届く長い波)。風浪とは別の向きから来る。有義波高 [m] と、進んで行く向き (wind_dir_deg と同じ角度)
var swell_hs := 0.0
var swell_dir_deg := 0.0
var sea_level := 2
## 白波の面積の割合 (Monahan & O'Muircheartaigh 1980)
var whitecap_fraction := 0.0
## 画質 (0: 低, 1: 中, 2: 高)
var quality := 1

# 計算を速くするための成分波の表
## 港・川で波を弱める地図 (Shelter)。null なら弱めない
var shelter: Shelter
## 成分波ごとの振幅の倍率 (_set_mult で今の点の値にする)
var _m := PackedFloat32Array()
## これ以降の成分波はうねり
var _swell_first := 0
var _dx := PackedFloat32Array()
var _dz := PackedFloat32Array()
var _k := PackedFloat32Array()
var _w := PackedFloat32Array()
var _a := PackedFloat32Array()
var _ph := PackedFloat32Array()

var _mesh_instance: MeshInstance3D
var _far_instance: MeshInstance3D
var _material: ShaderMaterial
# 船のまわりだけの細かい海面 (船首波・喫水線の波を描く)。同じシェーダーで u_is_near = true
var _near_material: ShaderMaterial
var _foam_tex: Texture2D
var _detail_tex: Texture2D
var _near_instance: MeshInstance3D
## 噴射・風で凹む水面。blast.push() で知らせる
var blast: WaterBlast
const DENTS := 5
var _dent_near := Vector3.ZERO
var _near_target: Node3D
## 海に浮かんでいる宇宙船 (CraftWaterFx)。ある間は、船体の波の源をこちらが使う
var craft: Node3D
var _near_extent := 20.0
var _near_key := Vector2i.ZERO
var _follow: Node3D
var _foam_j := -1.0
# 同じ時刻に同じ点の高さを何度も聞かれる (船体の三角形は頂点を共有する) ので覚えておく
var _h_cache := {}
var _h_cache_time := -1.0

# 航跡
var _wake_ship: Node3D
var _wake_size := Vector2(4.0, 12.0)
var _trail: Array[Vector4] = []   # 新しい順 (x, z, 時刻, 速さ)。x, z は船体が掃いた帯の中心
## 点ごとの帯の形 (半幅, 帯の中心から見た船尾の横位置, 0, 0) [m]。横は進む向きの右が正
var _trail_band: Array[Vector2] = []
## 航跡の泡が消えきるまでの時間 [s] (シェーダーの u_wake_life と同じ)
const WAKE_LIFE := 75.0
var _last_trail_time := -1.0e9
## その点が一続きの帯の終わり (いちばん古い端) なら 1。次の (もっと古い) 点とはつながない。
## 衝突で跳ね返ったり止まったりしたら帯をそこで切り、動き出したら新しい帯を始める。
## 切らずに一本でつなぐと、折り返した線や止まった点のまわりに泡の輪や斜めの板ができていた
var _trail_end := PackedByteArray()
var _trail_live := false          # 先頭の帯が今の船につながっているか
var _wake_vel := Vector2.ZERO     # ならした速度 (速い: 動きの急変を見る)
var _wake_vel_slow := Vector2.ZERO # ならした速度 (遅い: 急変する前の進む向き)
var _wake_spd := 0.0              # 航跡に残す速さ (衝突の瞬間の急な変化をならしたもの)
var _wake_dir := 1.0              # 1 = 前進、-1 = 後進
var _wake_point_dir := Vector2.ZERO # 一つ前の点を残したときの進む向き
## 今の船の位置と向き (x, z, 船首の向き x, z) と進む向き。航跡の帯の始まりを船体の線に合わせる
var _ship_pose := Vector4(0, 0, 0, -1)
var _ship_vd := Vector2(0, -1)
var _vd_smooth := Vector2(0, -1)
## 荒れた海で両舷へ広がる砕け波 (HullWaterFx が値を入れる)
var wash := HullWash.new()


func _init() -> void:
	set_sea_state(2)


func _ready() -> void:
	_material = ShaderMaterial.new()
	_near_material = ShaderMaterial.new()
	_near_material.set_shader_parameter("u_is_near", true)
	_build_shader()
	_detail_tex = _make_detail_normal()
	_param("detail_normal", _detail_tex)
	_foam_tex = _make_foam_texture()
	_param("foam_tex", _foam_tex)
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.material_override = _material
	_mesh_instance.extra_cull_margin = 50.0
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mesh_instance)
	_far_instance = MeshInstance3D.new()
	_far_instance.material_override = _material
	_far_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_far_instance.extra_cull_margin = 100.0
	_mesh_instance.add_child(_far_instance)
	_near_instance = MeshInstance3D.new()
	_near_instance.material_override = _near_material
	_near_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_near_instance.extra_cull_margin = 20.0
	_near_instance.visible = false
	add_child(_near_instance)
	_build_meshes()
	_push_params()
	blast = WaterBlast.new()
	blast.name = "WaterBlast"
	blast.ocean = self
	add_child(blast)


## 画質を変える (0: 低, 1: 中, 2: 高)
func set_quality(q: int, subdivisions: int) -> void:
	quality = q
	mesh_subdivisions = subdivisions
	if _material:
		_build_shader()
		_build_meshes()
		_push_params()


func _build_shader() -> void:
	var base: Shader = preload("res://sim/ocean/ocean.gdshader")
	var sh := Shader.new()
	sh.code = base.code.replace("#define QUALITY 1", "#define QUALITY %d" % quality).replace("#define ICE 0", "#define ICE %d" % int(_ice_on))
	_material.shader = sh
	_near_material.shader = sh
	_near_key = Vector2i.ZERO


## シェーダーの値を、広い海面と船のまわりの細かい海面の両方に入れる
func _param(name: String, value: Variant) -> void:
	_material.set_shader_parameter(name, value)
	if _near_material:
		_near_material.set_shader_parameter(name, value)


## 船のまわりを細かい海面にする (extent: 船の中心から細かくする範囲 [m])
func set_near_target(node: Node3D, extent: float) -> void:
	_near_target = node
	_near_extent = extent


## 船体から出る波の源 (HullWaterFx が毎フレーム計算する)。
## a[i] = (x, z, 盛り上がり[m], 広がり[m]), b[i] = (外向きの水平な向き x, z, 泡の強さ, 0)、flow = 船の水平速度
## spin = 船の回頭の角速度 (上向き軸まわり [rad/s])、center = 回る中心 (重心) の x, z。
## 旋回中は船首と船尾で水に対する速さの向きが違う (船尾は外へ滑る) ので、山を引き伸ばす向きを源ごとに変える
func set_hull_sources(a: PackedVector4Array, b: PackedVector4Array, n: int, flow: Vector2, spin := 0.0, center := Vector2.ZERO) -> void:
	if _near_material == null:
		return
	_near_material.set_shader_parameter("u_spin", spin)
	_near_material.set_shader_parameter("u_spin_center", center)
	_near_material.set_shader_parameter("u_src_a", a)
	_near_material.set_shader_parameter("u_src_b", b)
	_near_material.set_shader_parameter("u_src_n", n)
	_near_material.set_shader_parameter("u_flow", flow)


## スクリューの噴流が水面で沸き立つ所 (PropWash から)。
## a[i] = (スクリューの x, z と噴流の向き x, z), b[i] = (直径 [m], 長さ [m], 強さ 0〜1, 流れた距離 [m])
func set_prop_jets(a: PackedVector4Array, b: PackedVector4Array, n: int, box: Vector4) -> void:
	if _material == null:
		return
	_param("u_jet_a", a)
	_param("u_jet_b", b)
	_param("u_jet_n", n)
	_param("u_jet_box", box)


## 海底から巻き上がって水面まで届いた濁りの跡 (PropWash から)。p[i] = (x, z, 半径 [m], 濃さ 0〜1)、新しい順
func set_mud(p: PackedVector4Array, n: int, box: Vector4) -> void:
	if _material == null:
		return
	if n > 0:
		_param("u_mud", p)
	_param("u_mud_n", n)
	_param("u_mud_box", box)


## 画質ごとの濁りの点の数 (シェーダーの MUD_MAX と同じ)
func mud_capacity() -> int:
	return [12, 18, 24][quality]


## 噴射や風で凹んだ所 (WaterBlast から)。a = 1 か所につき 3 つ: (x, z, 半径 [m], 深さ [m]),
## (しぶきの強さ 0〜1, さざ波の高さ [m], 波数, 位相), (谷の向き x, z, 長さの半分 [m], 通り過ぎた跡の割合)。marks = 通った跡の泡 (x, z, 半径, 濃さ)。
## near = (x, 細かくする範囲 [m] (0 = 要らない), z)
func set_dents(a: Array[Vector4], marks: Array[Vector4], box: Vector4, near: Vector3) -> void:
	_dent_near = near
	if _material == null:
		return
	if not a.is_empty():
		_param("u_dent", PackedVector4Array(a))
	if not marks.is_empty():
		_param("u_dent_mark", PackedVector4Array(marks))
	_param("u_dent_n", a.size() / 3)
	_param("u_dent_mark_n", marks.size())
	_param("u_dent_box", box)
	if near.y > 0.0:
		_place()      # 速い物の谷は 1 コマで 100 m 以上動くので、細かい海面も今の場所に置き直す


## 画質ごとの、泡の跡の点の数 (シェーダーの DENT_MARKS と同じ)
func dent_marks() -> int:
	return [6, 9, 12][quality]


## 泡の模様 (甲板の水などでも使う)
func foam_texture() -> Texture2D:
	return _foam_tex


func detail_texture() -> Texture2D:
	return _detail_tex


## 画質ごとの波の源の数 (シェーダーの SRC_MAX と同じ)
func hull_source_capacity() -> int:
	return [16, 24, 32][quality]


func _build_meshes() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(mesh_size, mesh_size)
	# subdivide は「間に入れる線の数」なので、区切りの数 = mesh_subdivisions にするには 1 引く
	plane.subdivide_width = mesh_subdivisions - 1
	plane.subdivide_depth = mesh_subdivisions - 1
	_mesh_instance.mesh = plane
	_far_instance.mesh = _make_far_ring(mesh_size * 0.5, 1600000.0)  # 高い所から見た水平線 (3 km で約 200 km、100 km で約 1100 km) まで
	_param("u_patch_half", mesh_size * 0.5)


## 波を付ける範囲の外側から地平線までの板 (中央に穴の開いた正方形の輪を、外ほど粗く重ねる)。
## 頂点ごとに地球の丸みで下げるので、ある程度の分割が要る。
static func _make_far_ring(inner: float, outer: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 32
	var r0 := inner
	while r0 < outer:
		var r1 := minf(r0 * 1.6, outer)
		for side in 4:
			for i in seg:
				var t0 := -1.0 + 2.0 * float(i) / seg
				var t1 := -1.0 + 2.0 * float(i + 1) / seg
				var a := _ring_pt(side, t0, r0)
				var b := _ring_pt(side, t1, r0)
				var c := _ring_pt(side, t1, r1)
				var d := _ring_pt(side, t0, r1)
				for p in [a, c, b, a, d, c]:
					st.set_normal(Vector3.UP)
					st.add_vertex(p)
		r0 = r1
	return st.commit()


static func _ring_pt(side: int, t: float, r: float) -> Vector3:
	match side:
		0: return Vector3(t * r, 0.0, -r)
		1: return Vector3(r, 0.0, t * r)
		2: return Vector3(-t * r, 0.0, r)
		_: return Vector3(-r, 0.0, -t * r)


## さざ波の法線マップ (継ぎ目なく繰り返すノイズから作る。画像ファイルは使わない)
func _make_detail_normal() -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.012
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 4
	n.fractal_gain = 0.45
	var t := NoiseTexture2D.new()
	t.width = 256
	t.height = 256
	t.seamless = true
	t.as_normal_map = true
	t.bump_strength = 3.0
	t.noise = n
	return t


func _make_foam_texture() -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_CELLULAR
	n.frequency = 0.03
	n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 3
	var t := NoiseTexture2D.new()
	t.width = 256
	t.height = 256
	t.seamless = true
	t.normalize = true
	t.noise = n
	return t


## 海面メッシュをこのノード(普通はカメラ)の周りに置く
func follow(node: Node3D) -> void:
	_follow = node


## 航跡を描く船
func track_wake(ship: Node3D, beam: float, length: float) -> void:
	_wake_ship = ship
	_wake_size = Vector2(beam, length)
	_trail.clear()
	_trail_band.clear()
	_trail_end.clear()
	_trail_live = false
	_wake_vel = Vector2.ZERO
	_wake_vel_slow = Vector2.ZERO
	_wake_dir = 1.0
	wash.clear()


## 太陽の向きと、海面に届く太陽光の色 (強さ込み)
func set_lighting(sun_dir: Vector3, sun_color: Color) -> void:
	if _material:
		_param("u_sun_dir", sun_dir)
		_param("u_sun_color", Vector3(sun_color.r, sun_color.g, sun_color.b))


## 水面の裏側の見え方 (Underwater から。空の辞書 = 目は水の上)
func set_underwater(p: Dictionary) -> void:
	_param("u_under", not p.is_empty())
	for k: String in p:
		_param(k, p[k])


## 海況 0〜4 (0: 凪, 1: 穏やか, 2: やや波, 3: 波高い, 4: 荒れ)
## 有義波高 Hs から、成分波の振幅を「波の分散 σ² = Σa²/2 = (Hs/4)²」になるよう決める。
## ピーク周期は Pierson–Moskowitz スペクトルの近似 Tp ≈ 4.0·√Hs [s]。
const SEA_HS: Array[float] = [0.0, 0.3, 0.9, 1.8, 3.0]

func set_sea_state(level: int) -> void:
	sea_level = level
	waves = []
	var hs: float = SEA_HS[clampi(level, 0, SEA_HS.size() - 1)]
	# 十分発達した海の風速: Hs = 0.21·U²/g (Pierson & Moskowitz 1964)。凪でも弱い風 1.5 m/s
	wind_speed = maxf(sqrt(hs * GRAVITY / 0.21), 1.5)
	# 白波の面積の割合 W = 3.84e-6·U^3.41 (Monahan & O'Muircheartaigh 1980)
	whitecap_fraction = 3.84e-6 * pow(wind_speed, 3.41) if hs > 0.0 else 0.0
	if hs > 0.0:
		var tp := 4.0 * sqrt(hs)
		var peak_len := GRAVITY * tp * tp / TAU
		var dirs: Array[float] = [0.0, 25.0, -30.0, 60.0, -70.0, 12.0, -15.0, 95.0]
		var len_f: Array[float] = [1.0, 0.71, 0.53, 0.37, 0.29, 0.21, 0.16, 0.12]
		var weight: Array[float] = [1.0, 0.75, 0.55, 0.4, 0.3, 0.22, 0.16, 0.12]
		var sum_sq := 0.0
		for x in weight:
			sum_sq += x * x
		var scale := (hs / 4.0) * sqrt(2.0 / sum_sq)
		# うねりがあるときは、短く小さい成分波 2 つをうねりに回す (成分波の数 = 計算の重さは変えない)
		var nw := MAX_WAVES - (2 if swell_hs > 0.0 else 0)
		for i in nw:
			waves.append(Vector4(dirs[i] + wind_dir_deg, peak_len * len_f[i], weight[i] * scale, float(i) * 1.7))
	if swell_hs > 0.0:
		# うねりの周期 Tp ≈ 9 + 1.5·Hs [s] (外洋のうねり 10〜15 s)。少し向きと長さの違う 2 成分で、
		# 分散 (a1² + a2²)/2 = (Hs/4)² にする。うねりは丸く、なめらか
		var tp_s := 9.0 + 1.5 * swell_hs
		var len_s := GRAVITY * tp_s * tp_s / TAU
		var a1 := (swell_hs / 4.0) * sqrt(2.0 / (1.0 + 0.36))
		waves.append(Vector4(swell_dir_deg, len_s, a1, 0.4))
		waves.append(Vector4(swell_dir_deg + 9.0, len_s * 0.8, a1 * 0.6, 2.9))
	_rebuild_tables()
	_foam_j = _calibrate_foam()
	_push_params()


## うねりを変える (高さ [m]、進んで行く向き [°])
func set_swell(hs: float, dir_deg: float) -> void:
	swell_hs = maxf(hs, 0.0)
	swell_dir_deg = fposmod(dir_deg, 360.0)
	set_sea_state(sea_level)


## 風の向きを変える (波も同じ向きに作り直す)
func set_wind_dir(deg: float) -> void:
	wind_dir_deg = fposmod(deg, 360.0)
	set_sea_state(sea_level)


## 海面上 10 m の平均の風速 [m/s]。海況なりなら 19.5 m の風速を 1/7 乗則で 10 m へ直す。
func wind_speed_10m() -> float:
	if wind_override >= 0.0:
		return wind_override
	return wind_speed * pow(10.0 / 19.5, 1.0 / 7.0)


## 今の風の速度 (水平, ワールド座標) [m/s]。息 (突風) として、周期 5〜50 秒の揺らぎを
## 平均の ±15% ほど重ねる (海上の乱れの強さ 10% 前後)。
func wind_velocity() -> Vector3:
	var u := wind_speed_10m()
	if u <= 0.0:
		return Vector3.ZERO
	var g := 1.0 + gust_scale * (0.08 * sin(0.13 * time) + 0.05 * sin(0.47 * time + 1.3) + 0.03 * sin(1.21 * time + 2.1))
	var a := deg_to_rad(wind_dir_deg + wind_veer_deg + 6.0 * gust_scale * sin(0.09 * time + 0.7))
	return Vector3(cos(a), 0.0, sin(a)) * u * g


func _rebuild_tables() -> void:
	_h_cache.clear()
	var n := waves.size()
	for arr in [_dx, _dz, _k, _w, _a, _ph, _m]:
		arr.resize(n)
	_m.fill(1.0)
	_swell_first = n - (2 if swell_hs > 0.0 else 0)
	for i in n:
		var w := waves[i]
		var ang := deg_to_rad(w.x)
		_dx[i] = cos(ang)
		_dz[i] = sin(ang)
		_k[i] = TAU / w.y
		_w[i] = sqrt(GRAVITY * _k[i])
		_a[i] = w.z
		_ph[i] = w.w


## 白波のしきい値: 面の縮み J の分布を調べ、J がしきい値より小さい面積が白波の割合 W になる値。
func _calibrate_foam() -> float:
	if waves.is_empty() or whitecap_fraction <= 0.0:
		return -1.0
	var samples := PackedFloat32Array()
	var span := waves[0].y * 3.0
	for t in 4:
		var tt := float(t) * 3.7
		for iz in 40:
			for ix in 40:
				var r := _eval(Vector2(ix * span / 40.0 + 0.37 * iz, iz * span / 40.0), tt)
				samples.append(r[3])
	samples.sort()
	return samples[clampi(int(whitecap_fraction * samples.size()), 0, samples.size() - 1)]


## 元の位置 x0 にいた水の粒子の、時刻 t での [横の動き Vector2, 高さ, 偏微分(2x2), 面の縮み J]
## 戻り値: [disp: Vector2, h: float, jac: Vector3(∂Dx/∂x, ∂Dz/∂z, ∂Dx/∂z), j: float]
func _eval(x0: Vector2, t: float) -> Array:
	var d := Vector2.ZERO
	var h := 0.0
	var jac := Vector3.ZERO
	var s := wave_scale
	for i in _k.size():
		var th := _k[i] * (_dx[i] * x0.x + _dz[i] * x0.y) - _w[i] * t + _ph[i]
		var a := _a[i] * s
		var sn := sin(th)
		var cs := cos(th)
		h += a * sn
		var ca := choppiness * a * cs
		d.x += ca * _dx[i]
		d.y += ca * _dz[i]
		var q := choppiness * a * _k[i] * sn
		jac.x -= q * _dx[i] * _dx[i]
		jac.y -= q * _dz[i] * _dz[i]
		jac.z -= q * _dx[i] * _dz[i]
	var j := (1.0 + jac.x) * (1.0 + jac.y) - jac.z * jac.z
	return [d, h, jac, j]


## 位置 (x, z) の真上・真下にある水面の粒子の、元の位置 x0 を求める
## (x0 + D(x0) = (x, z) をニュートン法で解く。2回で十分に収束する)
func _find_x0(x: float, z: float, iterations := 2) -> Vector2:
	var x0 := Vector2(x, z)
	if choppiness <= 0.0 or _k.is_empty():
		return x0
	var sc := choppiness * wave_scale
	for it in iterations:
		# 横の動き D と、その偏微分 (配列を作らないよう直接計算する。浮力で毎ステップ何百回も呼ばれる)
		var fx := x0.x - x
		var fz := x0.y - z
		var m00 := 1.0
		var m11 := 1.0
		var m01 := 0.0
		for i in _k.size():
			var th := _k[i] * (_dx[i] * x0.x + _dz[i] * x0.y) - _w[i] * time + _ph[i]
			var ca := sc * _a[i] * _m[i] * cos(th)
			fx += ca * _dx[i]
			fz += ca * _dz[i]
			var q := sc * _a[i] * _m[i] * _k[i] * sin(th)
			m00 -= q * _dx[i] * _dx[i]
			m11 -= q * _dz[i] * _dz[i]
			m01 -= q * _dx[i] * _dz[i]
		var det := maxf(m00 * m11 - m01 * m01, 0.2)
		x0 -= Vector2(m11 * fx - m01 * fz, -m01 * fx + m00 * fz) / det
	return x0


func _physics_process(delta: float) -> void:
	time += delta * minf(TimeWarp.now, 4.0)      # 早送りが速いとき、波まで同じ速さにするとちらつくだけになる
	if _wake_ship and is_instance_valid(_wake_ship):
		_update_trail(delta)


func _update_trail(dt: float) -> void:
	# 潜航中の潜水艦は水面に航跡を残さない
	if _wake_ship is Ship and (_wake_ship as Ship).sub.under():
		if _trail_live:
			_end_trail()
		_drop_old_trail([16, 32, 48][quality])
		return
	var p := _wake_ship.global_position
	var spd := 0.0
	var vel := Vector2.ZERO
	if _wake_ship is RigidBody3D:
		var v: Vector3 = (_wake_ship as RigidBody3D).linear_velocity
		vel = Vector2(v.x, v.z)
		spd = vel.length()
	elif _wake_ship is Airplane:
		# 水上機: 浮いている間だけ航跡を引く
		var a := _wake_ship as Airplane
		if a.on_water:
			vel = Vector2(a.linear_velocity.x, a.linear_velocity.z)
			spd = vel.length()
	var cap: int = [16, 32, 48][quality]
	# 船体が水を掃く幅: 旋回中の船は横滑り (斜航) するので、船首は円の内側、船尾は外側を通り、
	# その間の水を船体が横に押しのけて進む。進む向きに直角な線へ船首・船尾を映した範囲に
	# 船の幅を足したものが航跡の幅になる (直進なら船の幅)。帯の中心を航跡の点にし、
	# 船尾 (プロペラの乱れ) がどちら寄りかも残す
	var fwd3 := -_wake_ship.global_transform.basis.z
	var fwd := Vector2(fwd3.x, fwd3.z)
	fwd = fwd.normalized() if fwd.length_squared() > 1e-6 else Vector2(0, -1)
	_wake_vel += (vel - _wake_vel) * minf(1.0, dt / 0.3)
	_wake_vel_slow += (vel - _wake_vel_slow) * minf(1.0, dt / 1.5)
	# 後進のときは船尾を前とみなす (前とみなしたままだと、帯が進む向きと逆に折り重なる)
	var along := _wake_vel.dot(fwd)
	var turned := false
	if along * _wake_dir < -0.3:
		_wake_dir = -_wake_dir
		turned = true
	fwd *= _wake_dir
	# 動き始めや止まりかけ (遅いとき) は、波や風で横に流れる速度の向きが大きくぶれ、帯が船の長さほどの
	# 幅で斜めに出ていた。遅いほど船首の向きへ寄せる (速いときの斜航はそのまま残る)
	var vb := vel + fwd * maxf(0.0, 3.0 - spd)
	var vd := vb.normalized() if vb.length() > 0.3 else fwd
	# 波に揺られた横揺れの速度や、動き始めの舵で向きが大きくぶれる。斜航の角度は大型船の旋回でも 20° ほどまでなので
	# 船首の向きから 20° までに抑え、2 秒ほどでならす (帯の幅と向きが毎フレーム暴れないように)
	var drift := clampf(fwd.angle_to(vd), -0.35, 0.35)
	vd = fwd.rotated(drift)
	var k_vd := minf(1.0, dt / 2.0)
	_vd_smooth = (_vd_smooth + (vd - _vd_smooth) * k_vd).normalized() if _vd_smooth.dot(vd) > -0.5 else vd
	vd = _vd_smooth
	var side := Vector2(-vd.y, vd.x)   # 進む向きの右
	_ship_pose = Vector4(p.x, p.z, fwd.x, fwd.y)
	_ship_vd = vd
	var half_l := 0.5 * _wake_size.y
	var ob := fwd.dot(side) * half_l    # 船首の横位置
	var os := -ob                       # 船尾の横位置
	var beam_w := 0.5 * _wake_size.x * absf(fwd.dot(vd))
	var lo := minf(ob, os) - beam_w
	var hi := maxf(ob, os) + beam_w
	var mid := 0.5 * (lo + hi)
	var band := Vector2(maxf(0.5 * (hi - lo), 0.5 * _wake_size.x), os - mid)
	var c := Vector2(p.x, p.z) + side * mid
	# 動きの急変 (衝突で向きが 45° 以上変わる、前進と後進が入れ替わる) と、止まったときに帯を切る
	var v_now := _wake_vel.length()
	if v_now > 0.5 and _wake_vel_slow.length() > 0.5 and absf(_wake_vel_slow.angle_to(_wake_vel)) > 0.8:
		turned = true
	if _trail_live and (turned or v_now < 0.3):
		_end_trail()
	if turned:
		_wake_vel_slow = _wake_vel
	if not _trail_live:
		if v_now > 0.5:
			_wake_spd = v_now
			_start_trail(Vector4(c.x, c.y, time, v_now), band)
		_drop_old_trail(cap)
		return
	_wake_spd += (spd - _wake_spd) * minf(1.0, dt / 1.5)
	var head := Vector4(c.x, c.y, time, _wake_spd)
	# 点の間隔は、点の数 (cap) で泡が消えきるまでの長さ (WAKE_LIFE 秒分) をおおえるように広げる。
	# 数が足りずに古い点を捨てると、まだ見えている泡の端が一区間ずつ消えてカクカクするため
	var spacing := maxf(maxf(1.5, _wake_size.y * 0.3), spd * WAKE_LIFE / float(cap - 2))
	var interval := WAKE_LIFE / float(cap - 2)
	# 先頭はいつも今の位置。一つ前の点から十分離れたか、時間が経ったら新しい点を残す。
	# 向きが変わったときも残す (残さないと、最後の区間が船と一緒に横へ振れて泡が水の上を滑る)
	var prev := _trail[1]
	var moved := Vector2(c.x - prev.x, c.y - prev.y).length()
	var bent := moved > 0.1 * _wake_size.y and absf(_wake_point_dir.angle_to(_wake_vel)) > 0.3
	if moved > spacing or time - _last_trail_time > interval or bent:
		_trail.insert(1, head)
		_trail_band.insert(1, band)
		_trail_end.insert(1, 0)
		_last_trail_time = time
		_wake_point_dir = _wake_vel
	_trail[0] = head
	_trail_band[0] = band
	_drop_old_trail(cap)


func _start_trail(head: Vector4, band: Vector2) -> void:
	for i in 2:
		_trail.insert(0, head)
		_trail_band.insert(0, band)
		_trail_end.insert(0, 1 - i)
	_last_trail_time = time
	_wake_point_dir = _wake_vel
	_trail_live = true


## 今の帯をここで終わりにする。波に揺られて少し動いただけの短い帯は残さない
func _end_trail() -> void:
	_trail_live = false
	var n := _trail_end.find(1) + 1
	# 跳ね返りに気づくまでのわずかな後戻りは捨てる (帯の先が折り返さないように)
	if n > 2:
		var tip := Vector2(_trail[0].x - _trail[1].x, _trail[0].y - _trail[1].y)
		if tip.dot(Vector2(_trail[1].x - _trail[2].x, _trail[1].y - _trail[2].y)) <= 0.0:
			_remove_trail_point(0)
			n -= 1
	var length := 0.0
	for i in n - 1:
		length += Vector2(_trail[i].x - _trail[i + 1].x, _trail[i].y - _trail[i + 1].y).length()
	if length < 0.5 * _wake_size.y:
		_trail = _trail.slice(n)
		_trail_band = _trail_band.slice(n)
		_trail_end = _trail_end.slice(n)


func _drop_old_trail(cap: int) -> void:
	var keep := 2 if _trail_live else 0
	# 古い点は、泡が消えきってから (WAKE_LIFE 秒を過ぎてから) 捨てる
	while _trail.size() > keep and (_trail.size() < 2 or time - _trail[_trail.size() - 2].z > WAKE_LIFE):
		_remove_trail_point(_trail.size() - 1)
	# 数が足りないときは、抜いても線の形がいちばん変わらない途中の点を抜く
	while _trail.size() > cap:
		var worst := _trail.size() - 1
		var least := INF
		for i in range(2, _trail.size() - 1):
			if _trail_end[i] == 1 or _trail_end[i - 1] == 1:
				continue
			var a := Vector2(_trail[i - 1].x, _trail[i - 1].y)
			var b := Vector2(_trail[i + 1].x, _trail[i + 1].y)
			var p := Vector2(_trail[i].x, _trail[i].y)
			var off := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) + 0.02 * a.distance_to(b)
			off *= exp((_trail[i].z - time) / 40.0)
			if off < least:
				least = off
				worst = i
		_remove_trail_point(worst)


func _remove_trail_point(i: int) -> void:
	_trail.remove_at(i)
	_trail_band.remove_at(i)
	_trail_end.remove_at(i)
	if i > 0 and i == _trail.size():
		_trail_end[i - 1] = 1

func _process(_delta: float) -> void:
	_place()
	if _material:
		_param("u_time", time)
		_param("u_scale", wave_scale)
		_push_trail()


## 広い海面と細かい海面を、カメラと船 (凹んだ所) に合わせて置く
func _place() -> void:
	if _follow:
		# 頂点が泳がないよう、格子の間隔でスナップする
		var step := mesh_size / mesh_subdivisions
		var p := _follow.global_position
		# 大きな船を遠くから見ると、船がカメラから波を付ける範囲 (中心から 0.72 倍) より遠くなり、
		# 船のまわりが平らな遠景になってしまう。カメラと船の両方が範囲に入るよう、中心を船の方へ寄せる
		# (寄せるのは船が中心から 0.55 倍より遠いときだけ、最大でカメラと船の中点まで)
		var ship := _near_target != null and is_instance_valid(_near_target) and _near_target.is_inside_tree()
		if ship or _dent_near.y > 0.0:
			var to := (_near_target.global_position if ship else Vector3.ZERO) - p
			if _dent_focus(ship):
				to = _dent_near - p
			to.y = 0.0
			var d := to.length()
			var shift := _shift_to_target(d)
			if d > 1e-3 and shift > 0.0:
				p += to / d * shift
		_mesh_instance.global_position = Vector3(snappedf(p.x, step), 0.0, snappedf(p.z, step))
		_param("u_main_center", Vector2(_mesh_instance.global_position.x, _mesh_instance.global_position.z))
	if _material:
		_update_near()


func _push_trail() -> void:
	var n := _trail.size()
	var arr := PackedVector4Array()
	arr.resize([16, 32, 48][quality])
	var arr_b := PackedVector4Array()
	arr_b.resize(arr.size())
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	# 砕け波は船の中心より前 (船首) から始まり、横へも広く出る
	var wash_max := 0.0
	for w in wash.samples:
		wash_max = maxf(wash_max, maxf(w.x, w.y))
	var wash_pad := 0.0
	if wash_max > 0.05:
		wash_pad = 0.2 * _wake_size.y + 1.5 * wash.reach(wash_max, 1.0e3) + 4.0
		if time - wash.last > 0.5:
			wash.push(time, 0.0, 0.0)   # 船が動いていない・潜った: 新しい塊は出さず、残りだけ流す
		var ws := wash.samples.duplicate()
		ws.resize([24, 32, 48][quality])
		_param("u_wash", ws)
		_param("u_wash_k", Vector4(maxf(time - wash._t1, 0.01), wash.dt, wash.tau, wash.draft))
		_param("u_wash_bow", wash.bow)
	_param("u_wash_on", wash_max > 0.05)
	var path := 0.0   # 帯の新しい端 (船) から帯に沿って測った距離
	for i in mini(n, arr.size()):
		var t := _trail[i]
		arr[i] = t
		var bd := _trail_band[i]
		if i > 0:
			path = 0.0 if _trail_end[i - 1] == 1 else path + Vector2(t.x - _trail[i - 1].x, t.y - _trail[i - 1].y).length()
		arr_b[i] = Vector4(bd.x, bd.y, path, float(_trail_end[i]))
		# 泡が見えなくなるまでの広がり (船首波の泡の線は 19.47° で広がる) を見込んだ範囲
		var age := time - t.z
		var r := bd.x + 0.5 * _wake_size.x + (t.w * minf(age, 40.0) + _wake_size.y) * 0.4 + 4.0 + wash_pad
		lo = Vector2(minf(lo.x, t.x - r), minf(lo.y, t.y - r))
		hi = Vector2(maxf(hi.x, t.x + r), maxf(hi.y, t.y + r))
	_param("u_trail", arr)
	_param("u_trail_band", arr_b)
	_param("u_trail_live", _trail_live)
	_param("u_trail_n", mini(n, arr.size()))
	_param("u_wake_life", WAKE_LIFE)
	_param("u_wake_box", Vector4(lo.x, lo.y, hi.x, hi.y))
	_param("u_ship_size", _wake_size)
	_param("u_ship_pose", _ship_pose)
	_param("u_ship_vd", _ship_vd)


func _push_params() -> void:
	if _material == null:
		return
	var data := PackedVector4Array()
	data.resize(MAX_WAVES)
	var phases := PackedFloat32Array()
	phases.resize(MAX_WAVES)
	for i in waves.size():
		# (dir.x, dir.z, k, amp) と、位相は別配列
		data[i] = Vector4(_dx[i], _dz[i], _k[i], _a[i])
		phases[i] = _ph[i]
	_param("u_waves", data)
	_param("u_phases", phases)
	_param("u_count", waves.size())
	_param("u_swell_first", _swell_first)
	_param("u_k_peak", _k[0] if _k.size() > 0 else 1.0)
	_param("u_chop", choppiness)
	_param("u_foam_j", _foam_j)
	# 海面の傾きの分散 (Cox & Munk 1954): σ² = 0.003 + 0.00512·U。成分波で表した分を引いた残りがさざ波
	var resolved := 0.0
	for i in waves.size():
		resolved += 0.5 * pow(_a[i] * _k[i], 2.0)
	var total := 0.003 + 0.00512 * wind_speed
	_param("u_ripple_var", maxf(total - resolved, 0.002))
	# 風の向き (さざ波の向き)
	var wd := Vector2.from_angle(deg_to_rad(wind_dir_deg))
	_param("u_wind_dir", wd)


## カメラから d [m] の船の方へ、海面の中心を寄せる距離 [m]。船が遠すぎるとき (飛行機で離れたとき) は寄せない:
## 寄せたままだと海面の板ごとカメラから離れ、丸みの分だけ沈んで、数百 km では海が見えなくなる
func _shift_to_target(d: float) -> float:
	return minf(0.5 * d, maxf(0.0, d - 0.55 * mesh_size * 0.5)) * (1.0 - smoothstep(4.0 * mesh_size, 8.0 * mesh_size, d))


## 噴射・気流で凹んだ所が船 (細かい海面の相手) から離れていて、船よりカメラに近ければ真。細かい海面はそちらに使う
func _dent_focus(ship: bool) -> bool:
	if _dent_near.y <= 0.0:
		return false
	if not ship:
		return true
	var dp := Vector3(_dent_near.x, 0.0, _dent_near.z)
	var tp := _near_target.global_position
	var eye := _follow.global_position if _follow else dp
	return Vector2(tp.x - dp.x, tp.z - dp.z).length() > _near_extent and eye.distance_to(dp) < eye.distance_to(tp)


## 船のまわりの細かい海面を置く。広い海面の格子の線にそろえて置き、広い海面はその四角の中を描かない。
## 境目では細かい海面の形を広い海面の格子に合わせて変形するので、すき間ができない。
func _update_near() -> void:
	var step := mesh_size / mesh_subdivisions
	var center := _mesh_instance.global_position
	var ok := _near_target != null and is_instance_valid(_near_target) and _near_target.is_inside_tree()
	var tp := Vector3.ZERO
	if ok:
		tp = _near_target.global_position
		# 細かい四角は、広い海面の外 (平らな遠景) にはみ出してもよい: 波を弱める範囲を広い海面と同じに
		# しているので、はみ出した所は遠景と同じく平らになる。船があまりに遠いときだけ出さない
		var lim := 8.0 * mesh_size
		ok = absf(tp.x - center.x) < lim and absf(tp.z - center.z) < lim
	var extent := _near_extent
	var fine: int = [3, 5, 8][quality]
	var most := 180
	if _dent_focus(ok):
		var dp := Vector3(_dent_near.x, 0.0, _dent_near.z)
		ok = absf(dp.x - center.x) < mesh_size and absf(dp.z - center.z) < mesh_size
		tp = dp
		extent = _dent_near.y
		fine = 12
		most = [90, 130, 180][quality]
	if not ok:
		_near_instance.visible = false
		_param("u_near_rect", Vector4.ZERO)
		return
	var cells := int(ceil(extent * 2.0 / step))
	cells += cells % 2
	var r := maxi(1, mini(fine, most / cells))
	var key := Vector2i(cells, r)
	if key != _near_key:
		_near_key = key
		var plane := PlaneMesh.new()
		plane.size = Vector2(cells * step, cells * step)
		plane.subdivide_width = cells * r - 1
		plane.subdivide_depth = cells * r - 1
		_near_instance.mesh = plane
	var c := Vector3(snappedf(tp.x, step), 0.0, snappedf(tp.z, step))
	_param("u_near_cell", step / float(r))
	_near_instance.global_position = c
	_near_instance.visible = true
	var h := cells * step * 0.5
	_param("u_near_rect", Vector4(c.x - h, c.z - h, c.x + h, c.z + h))
	_param("u_coarse_step", step)


## 港・川の波を弱める地図を使う (Shelter が作るたびに呼ぶ)。rect = (北西の x, z, 1/幅, 有効)
func set_shelter(sh: Shelter, tex: Texture2D, rect: Vector4) -> void:
	shelter = sh
	_param("u_shelter", tex)
	_param("u_shelter_rect", rect)
	_h_cache.clear()


## 点 (x, z) の有義波高 [m] (風浪とうねり。港・運河・氷での弱まりを含む)
func local_hs(x: float, z: float) -> float:
	var m := shelter_at(x, z) * _calm * _ice_calm
	return Vector2(SEA_HS[clampi(sea_level, 0, SEA_HS.size() - 1)] * m.x, swell_hs * m.y).length()


## 運河の閘室・湖での弱まり (風浪, うねり)
var _calm := Vector2.ONE


func set_calm(c: Vector2) -> void:
	if c == _calm:
		return
	_calm = c
	_param("u_calm", _calm * _ice_calm)
	_h_cache.clear()


## 流氷 (IceFloes): params = シェーダーへ渡す値 (空なら氷なし)、calm = 氷の下での波の弱まり (風浪, うねり)。
## 氷のない海では、氷を描く式ごとシェーダーから外しておく
var _ice_on := false
var _ice_calm := Vector2.ONE


func set_ice(params: Dictionary, calm: Vector2) -> void:
	if params.is_empty() == _ice_on:
		_ice_on = not params.is_empty()
		if _material:
			_build_shader()
	for k in params:
		_param(k, params[k])
	if not calm.is_equal_approx(_ice_calm):
		_ice_calm = calm
		_param("u_calm", _calm * _ice_calm)
		_h_cache.clear()


func detail_normal() -> Texture2D:
	return _material.get_shader_parameter("detail_normal") if _material else null


## 成分波ごとの振幅の倍率を点 (x, z) の値にする (ocean.gdshader の shelter_mult と同じ式)。
## 風浪: 吹送距離が短いと高さ R 倍で周期も短くなるので、ピークより長い成分ほど弱める (倍率 R/√(長さの比))。うねり: G 倍
func _set_mult(x: float, z: float) -> void:
	var n := _k.size()
	if shelter == null and _calm == Vector2.ONE and _ice_calm == Vector2.ONE:
		_m.fill(1.0)
		return
	var rg := (shelter.at(x, z) if shelter else Vector2.ONE) * _calm * _ice_calm
	for i in n:
		_m[i] = rg.y if i >= _swell_first else minf(1.0, rg.x * sqrt(_k[i] / _k[0]))


## 点 (x, z) の波の弱まり (R: 風浪, G: うねり。1 = 外海と同じ)
func shelter_at(x: float, z: float) -> Vector2:
	return shelter.at(x, z) if shelter else Vector2.ONE


## 位置 (x, z) の海面の高さ [m]
func height_at(x: float, z: float) -> float:
	if _k.is_empty():
		return 0.0
	if _h_cache_time != time:
		_h_cache.clear()
		_h_cache_time = time
	var key := Vector2(x, z)
	if _h_cache.has(key):
		return _h_cache[key]
	_set_mult(x, z)
	var x0 := _find_x0(x, z)
	var h := 0.0
	for i in _k.size():
		h += _a[i] * _m[i] * sin(_k[i] * (_dx[i] * x0.x + _dz[i] * x0.y) - _w[i] * time + _ph[i])
	h *= wave_scale
	_h_cache[key] = h
	return h


## 点 p の「水面からの高さ」。負なら水中で、その絶対値が深さ。
func signed_height(p: Vector3) -> float:
	return p.y - height_at(p.x, p.z)


## 位置 (x, z) での水の粒子の速度 (深海の線形波理論、水面近似)。
## その位置の水面の粒子の元の位置 x0 での位相を使う (速度はなめらかなので、x0 はニュートン法 1 回で十分)。
func water_velocity_at(p: Vector3) -> Vector3:
	var v := Vector3.ZERO
	if _k.is_empty():
		return v
	_set_mult(p.x, p.z)
	var x0 := _find_x0(p.x, p.z, 1)
	var h := 0.0
	for i in _k.size():
		h += _a[i] * _m[i] * sin(_k[i] * (_dx[i] * x0.x + _dz[i] * x0.y) - _w[i] * time + _ph[i])
	var depth := maxf(0.0, h * wave_scale - p.y)
	for i in _k.size():
		var ph := _k[i] * (_dx[i] * x0.x + _dz[i] * x0.y) - _w[i] * time + _ph[i]
		var amp := _a[i] * _m[i] * wave_scale * _w[i] * exp(-_k[i] * depth)
		var sn := sin(ph)
		v.x += amp * _dx[i] * sn
		v.z += amp * _dz[i] * sn
		v.y += -amp * cos(ph)
	return v


## 波の高さの上限 [m] (成分波の振幅の和)。これより高い点は必ず水の外。
func max_height() -> float:
	var s := 0.0
	for a in _a:
		s += absf(a)
	return s * wave_scale


## 多くの点の水面の高さをまとめて求める (船体の浮力用。height_at を点ごとに呼ぶより数倍速い)。
## pos: 点 (世界座標)。need[i] が 0 の点は飛ばす。
## x0: 各点の真上の水の粒子の元の位置。warm[i] が 0 でなければ入っている値 (前のステップの答え + 動いた分) を
##   ニュートン法の出発点にして反復 1 回、0 なら (x, z) から 2 回反復する。答えを書き戻す。
## out_h: 水面の高さ
func sample_heights(pos: PackedVector3Array, need: PackedByteArray, x0: PackedVector2Array,
		warm: PackedByteArray, out_h: PackedFloat64Array) -> void:
	var n := pos.size()
	var nw := _k.size()
	if nw == 0:
		for i in n:
			out_h[i] = 0.0
			x0[i] = Vector2(pos[i].x, pos[i].z)
		return
	# 成分波ごとの定数を先にかけておく (GDScript は演算 1 つごとに時間がかかるので)
	var kx := PackedFloat64Array()
	var kz := PackedFloat64Array()
	var ph := PackedFloat64Array()
	var ah := PackedFloat64Array()   # 振幅
	var cx := PackedFloat64Array()   # 横の動き: chop·a·dir
	var cz := PackedFloat64Array()
	var qxx := PackedFloat64Array()  # 横の動きの偏微分: chop·a·k·dir·dir
	var qzz := PackedFloat64Array()
	var qxz := PackedFloat64Array()
	var gxs := PackedFloat64Array()  # 高さの傾き: a·k·dir
	var gzs := PackedFloat64Array()
	for arr in [kx, kz, ph, ah, cx, cz, qxx, qzz, qxz, gxs, gzs]:
		arr.resize(nw)
	var chop := maxf(choppiness, 0.0)
	_set_mult_center(pos, need)
	for j in nw:
		var a := _a[j] * _m[j] * wave_scale
		kx[j] = _k[j] * _dx[j]
		kz[j] = _k[j] * _dz[j]
		ph[j] = _ph[j] - _w[j] * time
		ah[j] = a
		cx[j] = chop * a * _dx[j]
		cz[j] = chop * a * _dz[j]
		qxx[j] = chop * a * _k[j] * _dx[j] * _dx[j]
		qzz[j] = chop * a * _k[j] * _dz[j] * _dz[j]
		qxz[j] = chop * a * _k[j] * _dx[j] * _dz[j]
		gxs[j] = a * _k[j] * _dx[j]
		gzs[j] = a * _k[j] * _dz[j]
	for i in n:
		if need[i] == 0:
			continue
		var p := pos[i]
		var wm := warm[i] > 0
		var gx: float = x0[i].x if wm else p.x
		var gz: float = x0[i].y if wm else p.z
		# ニュートン法: x0 + D(x0) = (x, z)。前のステップの答えから始めたときは 1 回、
		# そうでなければ 2 回。同じ sin・cos で高さとその傾きも足し、最後に更新した分 Δx0 だけ
		# 傾きで直す (Δx0 は小さいので誤差は Δx0² の程度。height_at との差は 1 mm 未満)
		var h := 0.0
		for it in (1 if wm else 2):
			var fx := gx - p.x
			var fz := gz - p.z
			var m00 := 1.0
			var m11 := 1.0
			var m01 := 0.0
			var hh := 0.0
			var hx := 0.0
			var hz := 0.0
			for j in nw:
				var th := kx[j] * gx + kz[j] * gz + ph[j]
				var sn := sin(th)
				var cs := cos(th)
				fx += cx[j] * cs
				fz += cz[j] * cs
				m00 -= qxx[j] * sn
				m11 -= qzz[j] * sn
				m01 -= qxz[j] * sn
				hh += ah[j] * sn
				hx += gxs[j] * cs
				hz += gzs[j] * cs
			var det := maxf(m00 * m11 - m01 * m01, 0.2)
			var ux := (m01 * fz - m11 * fx) / det
			var uz := (m01 * fx - m00 * fz) / det
			gx += ux
			gz += uz
			h = hh + hx * ux + hz * uz
		x0[i] = Vector2(gx, gz)
		out_h[i] = h


## sample_heights で求めた点の、水の粒子の速度 (water_velocity_at と同じ式。水面より上の点は水面の値)
func sample_velocities(pos: PackedVector3Array, need: PackedByteArray, x0: PackedVector2Array,
		eta: PackedFloat64Array, out_v: PackedVector3Array) -> void:
	var nw := _k.size()
	if nw == 0:
		for i in pos.size():
			out_v[i] = Vector3.ZERO
		return
	var kk := _k
	var kx := PackedFloat64Array()
	var kz := PackedFloat64Array()
	var ph := PackedFloat64Array()
	var ax := PackedFloat64Array()
	var az := PackedFloat64Array()
	var ay := PackedFloat64Array()
	for arr in [kx, kz, ph, ax, az, ay]:
		arr.resize(nw)
	_set_mult_center(pos, need)
	for j in nw:
		var a := _a[j] * _m[j] * wave_scale * _w[j]
		kx[j] = _k[j] * _dx[j]
		kz[j] = _k[j] * _dz[j]
		ph[j] = _ph[j] - _w[j] * time
		ax[j] = a * _dx[j]
		az[j] = a * _dz[j]
		ay[j] = a
	for i in pos.size():
		if need[i] == 0:
			continue
		var g := x0[i]
		var depth := maxf(0.0, eta[i] - pos[i].y)
		var vx := 0.0
		var vy := 0.0
		var vz := 0.0
		for j in nw:
			var th := kx[j] * g.x + kz[j] * g.y + ph[j]
			var e := exp(-kk[j] * depth)
			var sn := sin(th) * e
			vx += ax[j] * sn
			vz += az[j] * sn
			vy -= ay[j] * e * cos(th)
		out_v[i] = Vector3(vx, vy, vz)


## 点の集まり (船体) の真ん中で倍率を決める (船の長さより地図はゆっくり変わる)
func _set_mult_center(pos: PackedVector3Array, need: PackedByteArray) -> void:
	if shelter == null and _calm == Vector2.ONE and _ice_calm == Vector2.ONE:
		_m.fill(1.0)
		return
	var c := Vector3.ZERO
	var n := 0
	for i in pos.size():
		if need[i] != 0:
			c += pos[i]
			n += 1
	if n > 0:
		c /= n
	_set_mult(c.x, c.z)


## 原点が移った分の合計を模様の周期 (7・17・23・2.6 m の公倍数) で割った余り
var _tex_off := Vector2.ZERO
const TEX_PERIOD := 35581.0
## 風の向きの軸で測った分 (周期 6・18・2.3・4.5 m)
var _tex_off_r := Vector2.ZERO
const TEX_PERIOD_R := 414.0


## 原点が移った: 波の位相・航跡・模様を、同じ場所で同じ形に見えるように直す
func geo_rebase(sh: Geo.Shift) -> void:
	for i in _k.size():
		_ph[i] = fposmod(_ph[i] + _k[i] * (_dx[i] * sh.cx + _dz[i] * sh.cz), TAU)
	_h_cache.clear()
	_h_cache_time = -1.0
	for i in _trail.size():
		var t := _trail[i]
		var p := sh.v2(Vector2(t.x, t.y))
		_trail[i] = Vector4(p.x, p.y, t.z, t.w)
	var sp := sh.v2(Vector2(_ship_pose.x, _ship_pose.y))
	_ship_pose = Vector4(sp.x, sp.y, _ship_pose.z, _ship_pose.w)
	_tex_off = Vector2(fposmod(_tex_off.x + sh.cx, TEX_PERIOD), fposmod(_tex_off.y + sh.cz, TEX_PERIOD))
	var a := deg_to_rad(wind_dir_deg)
	_tex_off_r = Vector2(fposmod(_tex_off_r.x + cos(a) * sh.cx + sin(a) * sh.cz, TEX_PERIOD_R),
		fposmod(_tex_off_r.y - sin(a) * sh.cx + cos(a) * sh.cz, TEX_PERIOD_R))
	_param("u_tex_off_r", _tex_off_r)
	_param("u_tex_off", _tex_off)
	_push_params()
