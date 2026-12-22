class_name FunnelSmoke
extends Node3D
## 煙突と、そこから出る煙。乗り物の設定 (記録の "funnels") から作る。
## 置き場所: 船の見た目のノード (船の座標: y = 0 が喫水線、前 = -Z) の子。煙の粒はワールドに残る (top_level)。
## 煙突 1 本の設定 (Dictionary):
##   base: [x, y, z]  付け根。モデルの座標 (前後反転・大きさを変えても煙突がついてくる)
##   height [m], diameter [m], rake [度] (+ = 上が船尾へ傾く), list [度] (+ = 上が右舷へ傾く)
##   type: TYPES のキー, amount [倍] (量), density [倍] (濃さ), exit [m/s] (出る勢い), draw (筒を描く)
## 煙: 出る時の船の速さを受け継ぎ、空気の抵抗で風に乗り、熱で上がり、乱れで広がって薄くなる (smoke.gdshader)。
## 機関を上げるほど多く出る。

## 煙の種類: 色 (明るさ)、濃さ、浮力 F [m^4/s^3]、寿命 [s]、太くなる速さ [m/s]、消える速さ [1/s]、茶色み、出る数 [/s]
const TYPES := {
	"coal": {"name": "石炭 (黒い煙)", "gray": 0.07, "opacity": 0.85, "F": 60.0, "life": 40.0, "grow": 0.55, "evap": 0.0, "brown": 0.3, "rate": 8.0},
	"coal_light": {"name": "石炭 (よく燃えた灰色の煙)", "gray": 0.3, "opacity": 0.6, "F": 50.0, "life": 32.0, "grow": 0.5, "evap": 0.01, "brown": 0.2, "rate": 7.0},
	"oil": {"name": "重油 (茶色がかった煙)", "gray": 0.18, "opacity": 0.55, "F": 40.0, "life": 30.0, "grow": 0.45, "evap": 0.01, "brown": 0.8, "rate": 7.0},
	"diesel": {"name": "ディーゼル (うすい排気)", "gray": 0.35, "opacity": 0.25, "F": 15.0, "life": 18.0, "grow": 0.35, "evap": 0.04, "brown": 0.4, "rate": 5.0},
	"steam": {"name": "蒸気 (白い湯気)", "gray": 0.92, "opacity": 0.75, "F": 25.0, "life": 12.0, "grow": 0.4, "evap": 0.18, "brown": 0.0, "rate": 8.0},
	"none": {"name": "煙なし", "gray": 0.5, "opacity": 0.0, "F": 0.0, "life": 1.0, "grow": 0.0, "evap": 0.0, "brown": 0.0, "rate": 0.0},
}
const TYPE_KEYS := ["coal", "coal_light", "oil", "diesel", "steam", "none"]

## 風 (ワールド, m/s)、船の速さ (ワールド, m/s)、機関の出力 (0..1) を返す関数
var get_wind := func() -> Vector3: return Vector3.ZERO
var get_velocity := func() -> Vector3: return Vector3.ZERO
var get_power := func() -> float: return 0.5

var funnels: Array = []
var model_xf := Transform3D.IDENTITY
var quality := 1

var _mm: MultiMeshInstance3D
var _mat: ShaderMaterial
var _capacity := 0
var _next := 0
var _time := 0.0
var _acc: Array[float] = []
var _wind := Vector3.ZERO
var _stacks: Node3D


func _init() -> void:
	name = "FunnelSmoke"
	_mm = MultiMeshInstance3D.new()
	_mm.top_level = true
	_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/vehicle/smoke.gdshader")
	quad.material = _mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.custom_aabb = AABB(Vector3(-1e5, -100, -1e5), Vector3(2e5, 3000, 2e5))
	_mm.multimesh = mm
	add_child(_mm)
	_stacks = Node3D.new()
	add_child(_stacks)


func _ready() -> void:
	_mm.global_transform = Transform3D.IDENTITY


## 設定を入れ直す (煙突の筒も作り直す。出ている煙はそのまま流れる)
func setup(list: Array, mt: Transform3D, q: int) -> void:
	funnels = list.duplicate(true)
	model_xf = mt
	if q != quality or _capacity == 0:
		quality = q
		_set_capacity([300, 600, 1000][clampi(q, 0, 2)])
	_mat.set_shader_parameter("u_octaves", [2, 3, 4][clampi(q, 0, 2)])
	_acc.resize(funnels.size())
	_acc.fill(0.0)
	for c in _stacks.get_children():
		c.queue_free()
	for f in funnels:
		if f.get("draw", false):
			_stacks.add_child(make_stack(f, mt))


func _set_capacity(n: int) -> void:
	_capacity = n
	_next = 0
	_mm.multimesh.instance_count = n
	for i in n:
		_mm.multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3(-1e9, 0, 0)), Vector3.ZERO))


static func new_funnel() -> Dictionary:
	return {"base": [0.0, 0.0, 0.0], "height": 10.0, "diameter": 3.0, "rake": 0.0, "list": 0.0,
		"type": "coal", "amount": 1.0, "density": 1.0, "exit": 4.0, "draw": false}


## 付け根 (船の座標)
static func base_ship(f: Dictionary, mt: Transform3D) -> Vector3:
	var b: Array = f.get("base", [0.0, 0.0, 0.0])
	return mt * Vector3(float(b[0]), float(b[1]), float(b[2]))


## 船の座標の付け根をモデルの座標にして記録に入れる
static func set_base_ship(f: Dictionary, p: Vector3, mt: Transform3D) -> void:
	var m := mt.affine_inverse() * p
	f["base"] = [m.x, m.y, m.z]


## 煙突の向き (付け根から上へ。船の座標)
static func axis(f: Dictionary) -> Vector3:
	return tilt_basis(f) * Vector3.UP


static func tilt_basis(f: Dictionary) -> Basis:
	# rake: X 軸まわり (+ で上が +Z = 船尾へ)。list: Z 軸まわり (+ で上が +X = 右舷へ)
	return Basis(Vector3.RIGHT, deg_to_rad(float(f.get("rake", 0.0)))) * Basis(Vector3.BACK, -deg_to_rad(float(f.get("list", 0.0))))


static func top_ship(f: Dictionary, mt: Transform3D) -> Vector3:
	return base_ship(f, mt) + axis(f) * float(f.get("height", 10.0))


## 煙突の筒 (上の 15% は黒い帯)
static func make_stack(f: Dictionary, mt: Transform3D, guide := false) -> Node3D:
	var n := Node3D.new()
	var h := float(f.get("height", 10.0))
	var r := float(f.get("diameter", 3.0)) * 0.5
	n.transform = Transform3D(tilt_basis(f), base_ship(f, mt))
	for part in [[0.0, 0.85, Color(0.78, 0.5, 0.22)], [0.85, 1.0, Color(0.05, 0.05, 0.05)]]:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = r
		cm.bottom_radius = r
		cm.height = h * (part[1] - part[0])
		cm.radial_segments = 24
		cm.rings = 1
		mi.mesh = cm
		mi.position = Vector3(0.0, h * (part[0] + part[1]) * 0.5, 0.0)
		var m := StandardMaterial3D.new()
		m.albedo_color = part[2]
		m.roughness = 0.6
		if guide:
			m.albedo_color = Color(1.0, 0.6, 0.2, 0.35)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mi.material_override = m
		n.add_child(mi)
	return n


func _process(delta: float) -> void:
	var dt := minf(delta, 0.1)
	_time += dt
	# 風は数秒かけて追う (突風の揺らぎで煙全体がぴくぴく動かないように)
	_wind = _wind.lerp(get_wind.call(), minf(1.0, dt / 3.0))
	_mat.set_shader_parameter("u_time", _time)
	_mat.set_shader_parameter("u_wind", _wind)
	if funnels.is_empty() or _capacity == 0:
		return
	var power := clampf(absf(get_power.call()), 0.0, 1.0)
	var vel: Vector3 = get_velocity.call()
	var xf := get_global_transform_interpolated()
	var mm := _mm.multimesh
	for i in funnels.size():
		var f: Dictionary = funnels[i]
		var ty: Dictionary = TYPES.get(String(f.get("type", "coal")), TYPES["coal"])
		var amount := float(f.get("amount", 1.0))
		var life: float = ty["life"] * [0.6, 0.8, 1.0][clampi(quality, 0, 2)]
		var rate: float = ty["rate"] * amount * (0.25 + 0.75 * power)
		# 1 本あたりの数の上限 (粒が足りなくなって煙の途中が切れないように)
		rate = minf(rate, _capacity / (life * funnels.size()))
		if rate <= 0.0:
			continue
		_acc[i] += rate * dt
		var d := float(f.get("diameter", 3.0))
		var ax := xf.basis * axis(f)
		var top := xf * top_ship(f, model_xf)
		var dens := float(f.get("density", 1.0))
		var exit_v := float(f.get("exit", 4.0)) * (0.4 + 0.6 * power)
		while _acc[i] >= 1.0:
			_acc[i] -= 1.0
			var j := _next
			_next = (_next + 1) % _capacity
			var off := Vector3(randf() - 0.5, 0.0, randf() - 0.5) * d * 0.5
			var p := top + xf.basis * (tilt_basis(f) * off)
			var v := vel + ax * exit_v * randf_range(0.8, 1.2) + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.4
			# 粒の時刻を少しずらして、1 コマに出た粒が同じ所に重ならないように
			var t0 := _time - randf() * dt
			mm.set_instance_transform(j, Transform3D(
				Basis(v, Vector3(d * 0.6, life * randf_range(0.8, 1.1), ty["grow"]),
					Vector3(t0, minf(1.0, ty["opacity"] * dens), ty["evap"])), p))
			mm.set_instance_custom_data(j, Color(ty["gray"], pow(ty["F"] * amount * (0.3 + 0.7 * power), 1.0 / 3.0), ty["brown"], randf()))


func geo_rebase(sh: Geo.Shift) -> void:
	sh.particles(_mm.multimesh, 16)
