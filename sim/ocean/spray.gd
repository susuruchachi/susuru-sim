class_name Spray
extends MultiMeshInstance3D
## 飛沫 (しぶき)。水滴のかたまりを、重力と空気の抵抗で飛ばす簡単な粒子。
## GPU の粒子機能を使わず CPU で動かすので、Web (WebGL) でも同じように動く。

const GRAVITY := 9.81

var capacity := 300
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
var _life := PackedFloat32Array()   # 残り時間 [s]
var _life0 := PackedFloat32Array()  # 最初の寿命
var _size := PackedFloat32Array()
var _floor := PackedFloat32Array()  # この高さより下に落ちたら水に戻ったとみなす
var _next := 0
var _sun := Color(1, 1, 1)


func _init() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 30.0
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	mat.roughness = 0.6
	# 丸くぼけた水滴のかたまり (画像ファイルを使わずグラデーションで作る)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.95))
	g.set_color(1, Color(1, 1, 1, 0.0))
	g.add_point(0.45, Color(1, 1, 1, 0.6))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	mat.albedo_texture = tex
	quad.material = mat
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = quad
	multimesh.custom_aabb = AABB(Vector3(-1e5, -100, -1e5), Vector3(2e5, 400, 2e5))
	set_capacity(capacity)


func set_capacity(n: int) -> void:
	capacity = n
	for arr in [_pos, _vel, _life, _life0, _size, _floor]:
		arr.resize(n)
	_life.fill(0.0)
	multimesh.instance_count = n
	_next = 0


## 水滴を 1 つ出す
func emit(p: Vector3, v: Vector3, size: float, life: float, floor_y: float) -> void:
	var i := _next
	_next = (_next + 1) % capacity
	_pos[i] = p
	_vel[i] = v
	_life[i] = life
	_life0[i] = life
	_size[i] = size
	_floor[i] = floor_y


func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	var mm := multimesh
	var any := false
	for i in capacity:
		var l := _life[i]
		if l <= 0.0:
			mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO))
			continue
		var v := _vel[i]
		# 空気の抵抗 (小さな水滴ほど早く止まる) と重力
		v *= exp(-dt * 0.8 / maxf(_size[i], 0.05) * 0.1)
		v.y -= GRAVITY * dt
		var p := _pos[i] + v * dt
		l -= dt
		if p.y < _floor[i] and v.y < 0.0:
			l = 0.0
		_pos[i] = p
		_vel[i] = v
		_life[i] = l
		var age := 1.0 - l / _life0[i]
		# 広がりながら薄くなる
		var s := _size[i] * (0.6 + 1.4 * age)
		mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(s, s, s)), p))
		mm.set_instance_color(i, Color(0.94, 0.96, 0.98, 0.9 * (1.0 - age) * minf(1.0, age * 8.0)))
		any = true
	visible = any
