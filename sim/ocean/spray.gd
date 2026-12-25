class_name Spray
extends MultiMeshInstance3D
## 飛沫 (しぶき)。水滴のかたまりを、重力と空気の抵抗で飛ばす粒子。
## 動きは GPU (spray.gdshader) で計算する: 出した時に初めの位置・速さ・時刻を 1 回書くだけで、
## 毎コマの CPU の仕事は時刻を渡すことだけ。WebGL (Web 版) でも動く。

const GRAVITY := 9.81

var capacity := 300
var _next := 0
var _time := 0.0
var _last_emit := -1.0e9
var _max_life := 0.0
var _mat: ShaderMaterial


func _init() -> void:
	top_level = true
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 30.0
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/ocean/spray.gdshader")
	quad.material = _mat
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = quad
	multimesh.custom_aabb = AABB(Vector3(-1e5, -100, -1e5), Vector3(2e5, 400, 2e5))
	set_capacity(capacity)


## しぶきのかたまりをちぎれた形にする模様
func set_foam(tex: Texture2D) -> void:
	_mat.set_shader_parameter("foam_tex", tex)


## 粒を飛ぶ向きに伸ばす (0 = 丸いかたまり)
func set_streak(v: float) -> void:
	_mat.set_shader_parameter("u_streak", v)


func set_capacity(n: int) -> void:
	capacity = n
	multimesh.instance_count = n
	for i in n:
		# 寿命 0 = 出ていない
		multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3(-1e9, 0, 0)), Vector3.ZERO))
	_next = 0


## 水滴を 1 つ出す
func emit(p: Vector3, v: Vector3, size: float, life: float, floor_y: float) -> void:
	var i := _next
	_next = (_next + 1) % capacity
	multimesh.set_instance_transform(i, Transform3D(Basis(v, Vector3(size, life, floor_y), Vector3(_time, 0, 0)), p))
	_last_emit = _time
	_max_life = maxf(_max_life, life)
	visible = true


func _process(delta: float) -> void:
	_time += minf(delta, 0.1)
	_mat.set_shader_parameter("u_time", _time)
	# しばらく何も出していなければ描かない
	if _time - _last_emit > _max_life + 0.5:
		visible = false


func geo_rebase(sh: Geo.Shift) -> void:
	if visible:
		sh.particles(multimesh, 12)
