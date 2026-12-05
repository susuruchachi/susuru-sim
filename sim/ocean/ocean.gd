class_name Ocean
extends Node3D
## 波のある海。
## 深海の分散関係 ω² = g·k に従う正弦波の重ね合わせで海面の高さを決める。
## 物理(CPU)と描画(シェーダー)が同じ式・同じ時刻を使うので、見た目と浮力がずれない。

const GRAVITY := 9.81
const MAX_WAVES := 8

## 海水の密度 [kg/m³]
@export var water_density := 1025.0
## 波の全体の強さ (0 = 凪)
@export var wave_scale := 1.0
## 描画する海面の大きさ [m] と分割数
@export var mesh_size := 600.0
@export var mesh_subdivisions := 240

## 各波: Vector4(進む向き[度], 波長[m], 振幅[m], 位相[rad])
var waves: Array[Vector4] = []
## シミュレーション時刻 [s]。物理ステップで進める。
var time := 0.0

var _mesh_instance: MeshInstance3D
var _material: ShaderMaterial
var _follow: Node3D


func _init() -> void:
	set_sea_state(2)


func _ready() -> void:
	_material = ShaderMaterial.new()
	_material.shader = preload("res://sim/ocean/ocean.gdshader")
	var plane := PlaneMesh.new()
	plane.size = Vector2(mesh_size, mesh_size)
	plane.subdivide_width = mesh_subdivisions
	plane.subdivide_depth = mesh_subdivisions
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = plane
	_mesh_instance.material_override = _material
	_mesh_instance.extra_cull_margin = 50.0
	add_child(_mesh_instance)
	_push_params()


## 海面メッシュをこのノード(普通はカメラ)の周りに置く
func follow(node: Node3D) -> void:
	_follow = node


## 海況 0〜4 (0: 凪, 1: 穏やか, 2: やや波, 3: 波高い, 4: 荒れ)
## 有義波高 Hs から、成分波の振幅を「波の分散 σ² = Σa²/2 = (Hs/4)²」になるよう決める。
## ピーク周期は Pierson–Moskowitz スペクトルの近似 Tp ≈ 4.0·√Hs [s]。
const SEA_HS: Array[float] = [0.0, 0.3, 0.9, 1.8, 3.0]

func set_sea_state(level: int) -> void:
	waves = []
	var hs: float = SEA_HS[clampi(level, 0, SEA_HS.size() - 1)]
	if hs <= 0.0:
		_push_params()
		return
	var tp := 4.0 * sqrt(hs)
	var peak_len := GRAVITY * tp * tp / TAU
	var dirs: Array[float] = [0.0, 25.0, -30.0, 60.0, -70.0, 12.0, -15.0, 95.0]
	var len_f: Array[float] = [1.0, 0.71, 0.53, 0.37, 0.29, 0.21, 0.16, 0.12]
	var weight: Array[float] = [1.0, 0.75, 0.55, 0.4, 0.3, 0.22, 0.16, 0.12]
	var sum_sq := 0.0
	for x in weight:
		sum_sq += x * x
	var scale := (hs / 4.0) * sqrt(2.0 / sum_sq)
	for i in MAX_WAVES:
		waves.append(Vector4(dirs[i], peak_len * len_f[i], weight[i] * scale, float(i) * 1.7))
	_push_params()


func _physics_process(delta: float) -> void:
	time += delta


func _process(_delta: float) -> void:
	if _follow:
		# 頂点が泳がないよう、格子の間隔でスナップする
		var step := mesh_size / mesh_subdivisions
		var p := _follow.global_position
		_mesh_instance.global_position = Vector3(snappedf(p.x, step), 0.0, snappedf(p.z, step))
	if _material:
		_material.set_shader_parameter("u_time", time)
		_material.set_shader_parameter("u_scale", wave_scale)


func _push_params() -> void:
	if _material == null:
		return
	var data := PackedVector4Array()
	data.resize(MAX_WAVES)
	for i in waves.size():
		var w := waves[i]
		var a := deg_to_rad(w.x)
		var k := TAU / w.y
		# (dir.x, dir.z, k, amp) と、位相は別配列
		data[i] = Vector4(cos(a), sin(a), k, w.z)
	var phases := PackedFloat32Array()
	phases.resize(MAX_WAVES)
	for i in waves.size():
		phases[i] = waves[i].w
	_material.set_shader_parameter("u_waves", data)
	_material.set_shader_parameter("u_phases", phases)
	_material.set_shader_parameter("u_count", waves.size())


## 位置 (x, z) の海面の高さ [m]
func height_at(x: float, z: float) -> float:
	var h := 0.0
	for w in waves:
		var a := deg_to_rad(w.x)
		var k := TAU / w.y
		var omega := sqrt(GRAVITY * k)
		h += w.z * sin(k * (cos(a) * x + sin(a) * z) - omega * time + w.w)
	return h * wave_scale


## 点 p の「水面からの高さ」。負なら水中で、その絶対値が深さ。
func signed_height(p: Vector3) -> float:
	return p.y - height_at(p.x, p.z)


## 位置 (x, z) での水の粒子の速度 (深海の線形波理論、水面近似)
func water_velocity_at(p: Vector3) -> Vector3:
	var v := Vector3.ZERO
	var depth := maxf(0.0, -signed_height(p))
	for w in waves:
		var a := deg_to_rad(w.x)
		var k := TAU / w.y
		var omega := sqrt(GRAVITY * k)
		var ph := k * (cos(a) * p.x + sin(a) * p.z) - omega * time + w.w
		var decay := exp(-k * depth)
		var amp := w.z * wave_scale * omega * decay
		v.x += amp * cos(a) * sin(ph)
		v.z += amp * sin(a) * sin(ph)
		v.y += -amp * cos(ph)
	return v
