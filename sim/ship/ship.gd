class_name Ship
extends RigidBody3D
## 船。浮力と水の抵抗は HullHydrodynamics、推進はスクリュー、操舵は舵 (揚力面)。
## 操作は throttle_cmd (機関への指令) と rudder_cmd (舵輪の指示) で行う。
## 実際の出力・舵角は、機関と舵取機の速さで指令に追いつく。

@export var hull_length := 12.0
@export var hull_beam := 4.0
@export var hull_depth := 1.8
@export var hull_freeboard := 1.2
## 設計喫水 (0 = 船体原点の高さ)。質量はこの喫水で浮くように決める。
@export var design_waterline := -0.6
## 重心の高さ (船体原点から) [m]
@export var center_of_mass_y := -0.7

## スクリューの最大推力 [N] と位置 (ローカル)
@export var max_thrust := 60000.0
@export var propeller_diameter := 1.0
## 舵の面積 [m²] と最大舵角 [度]
@export var rudder_area := 1.4
@export var max_rudder_deg := 35.0

var ocean: Ocean
## 機関への指令 (-0.5 〜 1) と、舵輪の指示 (-1 〜 1, 正 = 右へ曲がる)
var throttle_cmd := 0.0
var rudder_cmd := 0.0
## 実際の出力と舵角 (指令へ追いつく)
var throttle := 0.0   # -0.5 〜 1
var rudder := 0.0     # -1 〜 1 (正 = 右へ曲がる)
## 機関の出力が変わる速さ [1/秒] (ディーゼルが回転を上げ下げする時間)
@export var engine_rate := 0.25
## 舵取機の速さ [度/秒]
@export var steering_gear_deg_s := 20.0
var hydro := HullHydrodynamics.new()
var hull_tris: PackedVector3Array

var _visual: Node3D
var _prop_pos: Vector3
var _rudder_pos: Vector3
var _last_thrust := 0.0


func _init() -> void:
	hull_tris = HullBuilder.build(hull_length, hull_beam, hull_depth, hull_freeboard)


func _ready() -> void:
	hydro.length = hull_length
	hydro.set_mesh_triangles(hull_tris)

	# 設計喫水で浮く質量 = 押しのける水の重さ (アルキメデス)
	var rho := ocean.water_density if ocean else 1025.0
	var disp := HullHydrodynamics.displacement(hull_tris, design_waterline)
	mass = rho * disp[0]
	# 重心の前後位置を浮心に合わせる (合わないと船が前後に傾いて浮く = トリム)
	var cb: Vector3 = disp[1]
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, center_of_mass_y, cb.z)
	# 慣性モーメント: 船体を中身の詰まった箱とみなした近似
	var m := mass
	var L := hull_length
	var B := hull_beam
	var H := hull_depth + hull_freeboard
	inertia = Vector3(m * (B * B + H * H) / 12.0 * 0.8, m * (L * L + B * B) / 12.0 * 0.7, m * (L * L + H * H) / 12.0 * 0.7)
	linear_damp = 0.0
	angular_damp = 0.0
	can_sleep = false
	continuous_cd = false

	var col := CollisionShape3D.new()
	var shape := ConvexPolygonShape3D.new()
	var pts := PackedVector3Array()
	for p in hull_tris:
		pts.append(p)
	shape.points = pts
	col.shape = shape
	add_child(col)

	set_visual(_make_default_visual())

	_prop_pos = Vector3(0.0, -hull_depth * 0.6, hull_length * 0.5 - 0.3)
	_rudder_pos = Vector3(0.0, -hull_depth * 0.6, hull_length * 0.5 + 0.2)


## 見た目だけを入れ替える (読み込んだ3Dモデルなど)。物理の船体形状はそのまま。
func set_visual(node: Node3D) -> void:
	if _visual:
		_visual.queue_free()
	_visual = node
	add_child(node)


func _make_default_visual() -> Node3D:
	var root := Node3D.new()
	var hull := MeshInstance3D.new()
	hull.mesh = HullBuilder.to_mesh(hull_tris, Color(0.75, 0.2, 0.15))
	root.add_child(hull)
	var cabin := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(hull_beam * 0.6, 1.6, hull_length * 0.25)
	cabin.mesh = box
	cabin.position = Vector3(0.0, hull_freeboard + 0.8, hull_length * 0.1)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.92, 0.92, 0.9)
	cabin.material_override = mat
	root.add_child(cabin)
	return root


func _physics_process(delta: float) -> void:
	_follow_commands(delta)
	if ocean == null:
		return
	hydro.apply(self, ocean)
	_apply_propulsion()


func _follow_commands(delta: float) -> void:
	throttle_cmd = clampf(throttle_cmd, -0.5, 1.0)
	rudder_cmd = clampf(rudder_cmd, -1.0, 1.0)
	throttle = move_toward(throttle, throttle_cmd, engine_rate * delta)
	# 舵取機: 舵輪の指示へ一定の速さで追いつく
	rudder = move_toward(rudder, rudder_cmd, steering_gear_deg_s / max_rudder_deg * delta)


func _apply_propulsion() -> void:
	var rho := ocean.water_density
	var xf := global_transform
	var fwd := -xf.basis.z
	var com := xf * center_of_mass

	# スクリュー: 水中にあるときだけ推力が出る。前進速度が上がると推力は落ちる。
	var prop_world := xf * _prop_pos
	var v_fwd := linear_velocity.dot(fwd)
	var thrust := 0.0
	if ocean.signed_height(prop_world) < 0.0:
		var advance := clampf(1.0 - v_fwd / 9.0, 0.2, 1.0) if throttle > 0.0 else 1.0
		thrust = throttle * max_thrust * advance
		var f := fwd * thrust
		apply_force(f, prop_world - xf.origin)
	_last_thrust = thrust

	# 舵: 揚力面。スクリューの後流 (運動量理論) で低速でも効く。
	var rud_world := xf * _rudder_pos
	if ocean.signed_height(rud_world) < 0.0:
		var r := rud_world - com
		var v := linear_velocity + angular_velocity.cross(r) - ocean.water_velocity_at(rud_world)
		var v_local := xf.basis.inverse() * v
		# 舵が受ける水の流れ (ローカル XZ)。前進中は +Z (後ろ) 向きに流れる。
		var flow := Vector2(-v_local.x, -v_local.z)
		if thrust > 0.0:
			# スクリューの後流 (運動量理論): 低速でも舵が効く
			var disk := PI * pow(propeller_diameter * 0.5, 2.0)
			var wash2 := 2.0 * thrust / (rho * disk)
			flow.y = sqrt(maxf(flow.y, 0.0) ** 2 + wash2)
		var speed2 := flow.length_squared()
		if speed2 > 1.0e-4:
			var f := flow / sqrt(speed2)
			var d := deg_to_rad(max_rudder_deg) * rudder
			var chord := Vector2(sin(d), cos(d))  # 前縁→後縁
			var aoa := atan2(f.y * chord.x - f.x * chord.y, f.dot(chord))
			# 揚力係数: 失速 (~25度) までは低アスペクト比翼の傾き、その先は平板
			var ar := 1.5
			var slope := TAU * ar / (ar + 2.0)
			var stall := deg_to_rad(25.0)
			var cl := slope * aoa if absf(aoa) < stall else slope * stall * sin(2.0 * aoa) / sin(2.0 * stall)
			var cd := 0.02 + 1.2 * sin(aoa) * sin(aoa)
			var q := 0.5 * rho * speed2 * rudder_area
			var lift_dir := Vector3(-f.y, 0.0, f.x)
			var drag_dir := Vector3(f.x, 0.0, f.y)
			# 舵を右(正)に切る → 船尾が左へ押される → 船首が右を向く
			var f_world := xf.basis * (lift_dir * q * cl + drag_dir * q * cd)
			apply_force(f_world, rud_world - xf.origin)


func speed_knots() -> float:
	return linear_velocity.length() * 1.943844


func info() -> Dictionary:
	var e := global_transform.basis.get_euler()
	return {
		"speed_kn": speed_knots(),
		"heading_deg": fposmod(-rad_to_deg(e.y), 360.0),
		"roll_deg": rad_to_deg(e.z),
		"pitch_deg": rad_to_deg(e.x),
		"throttle": throttle,
		"rudder": rudder,
		"rudder_deg": rudder * max_rudder_deg,
		"throttle_cmd": throttle_cmd,
		"thrust_kN": _last_thrust / 1000.0,
		"mass_t": mass / 1000.0,
		"wetted": hydro.last_wetted_ratio,
	}
