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

## スクリュー: 係留時の最大推力 [N] (ボラードプル) と直径 [m]
@export var max_thrust := 60000.0
@export var propeller_diameter := 1.0
## 舵の面積 [m²]、高さ (スパン) [m]、最大舵角 [度]
## 面積は小型作業船・漁船の目安 (L·d の 1/24〜1/38。ここでは約 1/26)
@export var rudder_area := 0.55
@export var rudder_span := 1.0
@export var max_rudder_deg := 35.0

var ocean: Ocean
## 水深と岸壁 (null なら深い海で岸壁なし)
var waterway: Waterway
## 地形 (Terrain など height_at(Vector3) を持つもの)。海岸・岸壁への衝突と座礁、浅水の水深に使う
var terrain: Object
var grounding := ShipGrounding.new()
## 損傷と浸水 (水密区画・破孔・ポンプ)
var flooding := ShipFlooding.new()
## 隔壁の設定 (ShipFlooding.cfg)。変えると修理した状態に戻る
var bulkhead_cfg := {}:
	set(v):
		bulkhead_cfg = v
		flooding.cfg = v
		flooding.comps.clear()
		if is_inside_tree():
			repair()
## 「配置」で決めた位置 (Fittings.places。船の座標): horn, engine, prop, rudder, thr_bow, thr_stern, rf, scope。無ければ自動
var place := {}
## 係留索・タグの索を取る金物 (船の座標)。空なら標準の位置
var bitts := PackedVector3Array()
## 岸壁への係留索
var mooring := ShipMooring.new()
## 風を受ける面積と係数 (_ready で船の形から決める)
var wind: WindLoad
## 機関への指令 (-0.5 〜 1) と、舵輪の指示 (-1 〜 1, 正 = 右へ曲がる)
var throttle_cmd := 0.0
var rudder_cmd := 0.0
## 実際の出力と舵角 (指令へ追いつく)
var throttle := 0.0   # -0.5 〜 1
var rudder := 0.0     # -1 〜 1 (正 = 右へ曲がる)
## 機関の出力が変わる速さ [1/秒] (ディーゼルが回転を上げ下げする時間)
@export var engine_rate := 0.25
## 全速・舵いっぱいで回る円の直径 (旋回径) を全長の何倍にするか。0 = 船の形から自動
var turn_diameter := 0.0:
	set(v):
		turn_diameter = v
		_tune_turn()
## 計算した旋回径 [全長の倍]: x = 今の設定, y = 自動のとき (0 = まだ計算していない)
var turn_result := Vector2.ZERO
signal turn_tuned
## 舵取機の速さ [度/秒]
@export var steering_gear_deg_s := 20.0
## アジポッド (旋回式の電気推進ポッド): true なら舵の代わりに推進器ごと向きを変える。
## rudder (-1 〜 1) はポッドの向き ±180° (正 = 船尾を左へ押して右へ曲がる)。
var azipod := false
## ポッドが回る速さ [度/秒] (本物は 1 分に 2 回転ほど)
@export var pod_slew_deg_s := 12.0
## この長さ [m] までの小さいボートは、舵 (ポッド・船外機) が舵輪に直結していて遅れない
const DIRECT_STEER_LENGTH := 50.0
## 船首・船尾の横向きのスクリュー (サイドスラスター) と、その設定 (SideThrusters.setup の cfg)
var thrusters := SideThrusters.new()
var thruster_cfg := {}:
	set(v):
		thruster_cfg = v
		if is_node_ready():
			thrusters.setup(self, _visual, v)
## スクリューの軸ごとの出力と、その設定 (ShipScrews.setup の cfg)
var screws := ShipScrews.new()
var screw_cfg := {}:
	set(v):
		screw_cfg = v
		if is_node_ready():
			var n := screws.total
			_setup_screws()
			if screws.total != n:
				_apply_screws()
				_tune_turn()
## 潜水艦としての動き (バラスト・潜舵) と、名前で見つけた部品 (発射管・潜望鏡・潜舵)
var sub := Submarine.new()
var sub_parts := SubParts.new()
## 潜水艦の設定 {on: bool (無ければ部品の名前から自動), max_depth [m], tubes, scope_len [m]} (0 = 自動)
var sub_cfg := {}:
	set(v):
		sub_cfg = v
		if is_node_ready():
			_setup_sub()
## 帆 (モデルの帆で風を受けて走る) と、その設定 {engine: 補助の機関を使うか (無ければスクリューの有無), level: 帆の量}
var sails := SailRig.new()
var sail_cfg := {}:
	set(v):
		sail_cfg = v
		if sails.on:
			sails.engine = bool(v.get("engine", spec != null and spec.prop_from_model))
			sails.level = clampi(int(v.get("level", -1)), -1, 4)
var hydro := HullHydrodynamics.new()
## 三角形ごとの水の力 (一番重い計算) で、各三角形を何ステップに 1 回計算し直すか。
## 三角形を組に分けて 1 ステップに 1 組ずつ計算するので、重さは毎ステップ均等になる。
## ブラウザ版は計算が PC の約 3 倍遅いので 3 (= 各三角形 1 秒 20 回。20 回でも全テストが合格)。
static var hydro_every := 1
## 遠くにいる (飛行中): 水の力を 3 ステップに分けて計算する
var lite := false
var _hydro_phase := 0
## 時間の早送り中で、ShipCruise が動かしている (剛体は止めてある)
var cruising := false
## 水平面の操縦運動 (MMG)。_ready で船体の寸法から係数を推定する。
var maneuver: ShipManeuvering
var hull_tris: PackedVector3Array
## 読み込んだ 3D モデルから作った船体 (HullAnalyzer)。add_child の前に入れる。null なら内蔵の船体。
var spec: HullSpec
## プロペラの最大回転 [回/秒] (max_thrust から決まる)
var max_rps := 0.0

var _visual: Node3D
## モデルの舵・スクリューの部品 (名前で見つけて動かす)
var appendages := ShipAppendages.new()
var _prop_pos: Vector3
var _rudder_pos: Vector3
var _last_thrust := 0.0
var _rps := 0.0
var _u := 0.0
var _v := 0.0
var _r := 0.0
var _volume := 0.0
var _awp := 0.0
var _depth := INF
var _squat := 0.0
var _bank := Vector2.ZERO


func _init() -> void:
	hull_tris = HullBuilder.build(hull_length, hull_beam, hull_depth, hull_freeboard)


func _ready() -> void:
	physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_ON
	if spec:
		_apply_spec()
	hydro.length = hull_length
	hydro.set_mesh_triangles(hull_tris)
	grounding.setup(hull_tris, design_waterline)

	# 設計喫水で浮く質量 = 押しのける水の重さ (アルキメデス)
	var rho := ocean.water_density if ocean else 1025.0
	var disp := HullHydrodynamics.displacement(hull_tris, design_waterline)
	mass = rho * disp[0]
	# 重心の前後位置を浮心に合わせる (合わないと船が前後に傾いて浮く = トリム)
	var cb: Vector3 = disp[1]
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var off := spec.cg_offset if spec else Vector2.ZERO
	center_of_mass = Vector3(off.x, center_of_mass_y, cb.z + off.y)
	if spec:
		inertia = spec.inertia * (mass / spec.mass)
	else:
		# 慣性モーメント: 船体を中身の詰まった箱とみなした近似
		var m := mass
		var L := hull_length
		var B := hull_beam
		var H := hull_depth + hull_freeboard
		# Godot の軸: X = 左右 (縦揺れの軸), Y = 上下 (回頭), Z = 前後 (横揺れの軸)
		inertia = Vector3(m * (L * L + H * H) / 12.0 * 0.7, m * (L * L + B * B) / 12.0 * 0.7, m * (B * B + H * H) / 12.0 * 0.8)
	# Godot の既定の減衰 (速度に比例する空気抵抗のようなもの) は使わない。
	# COMBINE のままだとプロジェクト既定の 0.1 が足されてしまう。
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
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

	if _visual == null:
		set_visual(_make_default_visual())

	var prop_y := -hull_depth * 0.64
	_prop_pos = Vector3(0.0, prop_y, hull_length * 0.5 - 0.3)
	_rudder_pos = Vector3(0.0, prop_y, hull_length * 0.5 + 0.2)
	if spec:
		# 船尾の竜骨は船首より浅いことが多いので、喫水の 55% の深さに置く
		prop_y = -hull_depth * 0.55
		_prop_pos = Vector3(0.0, prop_y, hull_length * 0.5 - 0.04 * hull_length)
		_rudder_pos = Vector3(0.0, prop_y, hull_length * 0.5 - 0.005 * hull_length)
		if spec.prop_from_model:
			_prop_pos = spec.prop_center
		if spec.rudder_from_model:
			_rudder_pos = spec.rudder_center
		if place.has("prop") and not spec.prop_from_model:
			_prop_pos = place.prop
		if place.has("rudder") and not spec.rudder_from_model:
			_rudder_pos = place.rudder
	appendages.setup(self, _visual, hull_length, hull_depth)
	thrusters.setup(self, _visual, thruster_cfg)
	if spec:
		sails.setup(self, _visual, hull_length, design_waterline, spec.prop_from_model, sail_cfg)
	_setup_screws()
	sub_parts.detect(self, _visual)
	_base_com_y = center_of_mass.y
	_setup_sub()
	_setup_maneuvering(disp[0])
	_volume = disp[0]
	# 水線面積 = 喫水線の上下で排水容積が変わる割合
	_awp = (HullHydrodynamics.displaced_volume(hull_tris, design_waterline + 0.02)
		- HullHydrodynamics.displaced_volume(hull_tris, design_waterline - 0.02)) / 0.04
	if spec and spec.wind:
		wind = spec.wind
	else:
		# 内蔵の船: 船体の水面より上と船室の箱
		var t := hull_tris.duplicate()
		t.append_array(_box_tris(Vector3(hull_beam * 0.6, 1.6, hull_length * 0.25),
			Vector3(0.0, hull_freeboard + 0.8, hull_length * 0.1)))
		wind = WindLoad.from_triangles(t, design_waterline, 0.0)


var _base_com_y := 0.0


func _setup_sub() -> void:
	var enabled := bool(sub_cfg.get("on", Submarine.auto_on(sub_parts)))
	center_of_mass.y = sub.lowered_com(_base_com_y, hull_tris, hull_depth) if enabled else _base_com_y
	sub.setup(self, enabled, float(sub_cfg.get("max_depth", 0.0)))
	# 浸水の計算があれば、潜っても甲板から水を入れない
	var flood: Object = get("flooding")
	if flood:
		flood.set("sealed_deck", enabled)


## 船体の寸法・排水量から MMG の係数を推定する (小型船の推定式)
func _setup_maneuvering(volume: float) -> void:
	if hull_length <= DIRECT_STEER_LENGTH:
		steering_gear_deg_s = 1.0e6
		pod_slew_deg_s = 1.0e6
	var draft := hull_depth + design_waterline
	var cb := volume / (hull_length * hull_beam * draft)
	# 竜骨線の傾き (船尾の喫水 - 船首の喫水) を「トリム」とみなす。推定式のトリムは
	# 横から見た水中の面積の前後の偏りを表す量で、船首の反り上がりも同じ働きをする。
	var keel_aft := 0.0
	var keel_fwd := 0.0
	for p in hull_tris:
		if p.z > hull_length * 0.4:
			keel_aft = maxf(keel_aft, -p.y)
		elif p.z < -hull_length * 0.4:
			keel_fwd = maxf(keel_fwd, -p.y)
	var trim := maxf(keel_aft - keel_fwd, 0.0)
	maneuver = ShipManeuvering.estimate_small_vessel(hull_length, hull_beam, draft, cb, mass, trim)
	maneuver.x_G = -center_of_mass.z
	maneuver.I_zG = inertia.y
	# 直進の抵抗: 摩擦 (ITTC-1957) + 造波 (Michell 積分) を船体の形から表にする
	var res := spec.resistance if spec and spec.resistance else HullResistance.new()
	if not res.started():
		res.build(hull_tris, design_waterline, hull_length, hull_beam)
	maneuver.resistance = res
	maneuver.x_P = -_prop_pos.z / hull_length
	maneuver.A_R = rudder_area
	maneuver.H_R = rudder_span
	_apply_screws()
	if res.is_ready:
		_tune_turn()
	else:
		res.ready_changed.connect(_tune_turn, CONNECT_ONE_SHOT)


func _setup_screws() -> void:
	var paddles := PackedFloat32Array()
	for p: Dictionary in appendages.parts:
		if p.kind == "paddle":
			paddles.append(p.pivot.x)
	screws.setup(screw_cfg, spec.prop_positions if spec and spec.prop_from_model else PackedVector3Array(),
		_prop_pos, propeller_diameter, hull_beam, paddles)
	for p: Dictionary in appendages.parts:
		p["shaft"] = screws.nearest(p.pivot.x)


## スクリューの数と大きさを操縦運動の計算に渡す
func _apply_screws() -> void:
	# 数を設定で変えたときは、羽根の面積の合計が同じになる直径にする (推力と速さの関係は変わらない)
	var n0 := spec.n_props if spec else 1
	maneuver.n_props = screws.total
	maneuver.D_p = propeller_diameter * sqrt(float(n0) / screws.total)
	# 係留推力 T = ρ n² D⁴ K_T(0) から最大回転を決める
	max_rps = sqrt(max_thrust / (maneuver.RHO * maneuver.k0 * pow(maneuver.D_p, 4.0) * maneuver.n_props))


## 旋回径の設定に合わせて舵の効きを決める (抵抗の表ができてから)
func _tune_turn() -> void:
	if maneuver == null or not maneuver.resistance.is_ready:
		return
	turn_result = maneuver.tune_turn(turn_diameter, max_rps, deg_to_rad(max_rudder_deg), deg_to_rad(steering_gear_deg_s))
	turn_tuned.emit()


## 自動のときに比べて何倍大きく回るか (自動操船の舵の加減に使う)
func turn_ratio() -> float:
	return turn_result.x / turn_result.y if turn_diameter > 0.0 and turn_result.y > 0.0 else 1.0


## 読み込んだモデルの船体の寸法・重さ・機関を使う
func _apply_spec() -> void:
	hull_tris = spec.tris
	hull_length = spec.length
	hull_beam = spec.beam
	hull_depth = spec.draft
	hull_freeboard = spec.freeboard
	design_waterline = 0.0
	center_of_mass_y = spec.center_of_mass.y
	max_thrust = spec.max_thrust
	propeller_diameter = spec.propeller_diameter
	rudder_area = spec.rudder_area
	rudder_span = spec.rudder_span


## 標準の取り付け点 p にいちばん近い、同じ舷 (side: -1 左, 1 右, 0 どちらでも) の金物。無ければ p
func bitt_near(p: Vector3, side: float, reach: float) -> Vector3:
	var best := p
	var d := reach
	for b in bitts:
		if side != 0.0 and b.x * side < -0.05 * hull_beam:
			continue
		var e := absf(b.z - p.z)
		if e < d:
			d = e
			best = b
	return best


## 見た目だけを入れ替える (読み込んだ3Dモデルなど)。物理の船体形状はそのまま。
func set_visual(node: Node3D) -> void:
	if _visual:
		_visual.queue_free()
	_visual = node
	add_child(node)


## 喫水線 (水色の線) と、物理で使っている船体 (半透明) を表示する
func show_hull_debug(on: bool) -> void:
	var old := get_node_or_null("HullDebug")
	if old:
		old.queue_free()
	if not on:
		return
	var root := Node3D.new()
	root.name = "HullDebug"
	var hull := MeshInstance3D.new()
	hull.mesh = HullBuilder.to_mesh(hull_tris, Color(1.0, 0.5, 0.1))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.55, 0.1, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 模型の面と同じ位置に重なるとちらついて「まだら」に見えるので、少し外側に膨らませ、奥行きも書かない
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.grow = true
	mat.grow_amount = clampf(0.004 * hull_length, 0.03, 0.6)
	hull.material_override = mat
	root.add_child(hull)
	var tmp := HullSpec.new()
	tmp.tris = hull_tris
	if not is_zero_approx(design_waterline):
		tmp.tris = Transform3D(Basis.IDENTITY, Vector3(0, -design_waterline, 0)) * hull_tris
	var pts := HullAnalyzer.waterline_points(tmp)
	if pts.size() > 2:
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for p in pts:
			im.surface_add_vertex(Vector3(p.x * 1.01, p.y + design_waterline + 0.01, p.z * 1.002))
		im.surface_end()
		var line := MeshInstance3D.new()
		line.mesh = im
		var lm := StandardMaterial3D.new()
		lm.albedo_color = Color(0.2, 1.0, 1.0)
		lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		lm.no_depth_test = true
		line.material_override = lm
		root.add_child(line)
	add_child(root)


## 箱の三角形 (風の面積を測るため)
static func _box_tris(size: Vector3, center: Vector3) -> PackedVector3Array:
	var bm := BoxMesh.new()
	bm.size = size
	var arr := bm.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var out := PackedVector3Array()
	for i in idx:
		out.append(v[i] + center)
	return out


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


func _process(delta: float) -> void:
	# 外輪の水かきは船の速さの 1.3 倍ほど (滑り) で回す
	var tip := (spec.design_speed if spec else 5.0) * 1.3
	var outs := PackedFloat32Array()
	for u in screws.units:
		outs.append(u.out)
	appendages.update(delta, max_rps, deg_to_rad(max_rudder_deg) * rudder, tip, outs)
	if sub.on:
		sub_parts.move_planes(sub.bow_plane, sub.stern_plane)
	sails.draw(delta)
	mooring.draw(self)


func _physics_process(delta: float) -> void:
	if cruising:
		return
	_follow_commands(delta)
	if ocean == null:
		return
	_guard_state()
	if sub.on:
		sub.update(self, delta)
	_apply_water_forces(delta)
	flooding.step(self, delta)
	if flooding.sunk and global_position.y < -SUNK_STOP:
		# 水深の分からない海で沈み続けないように
		freeze = true
	if terrain:
		grounding.apply(self, terrain, delta)
	if IceField.active:
		IceField.active.apply(self, delta)
	if terrain or IceField.active:
		_tear_hull()
	mooring.apply(self, terrain, delta)


const SUNK_STOP := 600.0


## 魚雷・機雷・至近弾: 世界の点 world_pos で TNT tnt_kg [kg] ぶんの爆発
func apply_blast(world_pos: Vector3, tnt_kg: float) -> void:
	if GameSettings.damage_on():
		flooding.blast(self, to_local(world_pos), tnt_kg)


## 砲弾: dir = 弾の進む向き (世界)、calibre_m = 口径 [m]、he_kg = 炸薬 [kg]
func apply_shell(world_pos: Vector3, _dir: Vector3, calibre_m: float, he_kg: float) -> void:
	if GameSettings.damage_on():
		flooding.shell(self, to_local(world_pos), calibre_m, he_kg)


## 衝突: energy = つぶれて失われるエネルギー [J]
func apply_collision(world_pos: Vector3, energy: float) -> void:
	if GameSettings.damage_on():
		flooding.collide(self, to_local(world_pos), energy)


## 座礁・岸壁でこすった所が、外板の耐えられるエネルギーを超えたら裂ける
func _tear_hull() -> void:
	var i := grounding.worst
	if i < 0 or grounding.strain[i] < 0.5 * ShipFlooding.tear_energy(hull_length) or flooding.sunk:
		return
	if GameSettings.damage_on():
		flooding.scrape(self, grounding.points[i], grounding.strain[i])
	grounding.strain[i] = 0.0


## 穴をふさぎ、水を抜く。沈んでいれば引き揚げる
func repair() -> void:
	var up := flooding.sunk or global_transform.basis.y.y < 0.5
	flooding.repair()
	if up and sub.on:
		sub.reset()
	grounding.strain.fill(0.0)
	freeze = false
	if not up:
		return
	var xf := Transform3D(Basis(Vector3.UP, global_rotation.y), global_position)
	xf.origin.y = (ocean.height_at(xf.origin.x, xf.origin.z) if ocean else 0.0) + 0.2
	global_transform = xf
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_physics_interpolation()


## 力が発散して速度・位置が異常な値になったら、最後の正常な状態へ戻す
## (そのままだと遠くの地形タイルを大量に求めたりして落ちる)
var _last_ok := Transform3D()
var _has_ok := false


func _guard_state() -> void:
	var v := linear_velocity
	var w := angular_velocity
	var o := global_position
	var ok := v.is_finite() and w.is_finite() and o.is_finite() and v.length() < 80.0 and w.length() < 6.0
	if ok:
		_last_ok = global_transform
		_has_ok = true
		return
	push_warning("Ship: 異常な速度・位置 (v=%s w=%s) を検出、直前の状態に戻す" % [v, w])
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	if _has_ok:
		global_transform = _last_ok
		reset_physics_interpolation()
	elif not o.is_finite():
		global_position = Vector3(0, 0, 0)


func _follow_commands(delta: float) -> void:
	throttle_cmd = clampf(throttle_cmd, -0.5, 1.0)
	rudder_cmd = clampf(rudder_cmd, -1.0, 1.0)
	throttle = move_toward(throttle, 0.0 if flooding.engine_dead or sails.sail_only() else throttle_cmd, engine_rate * delta)
	# 舵取機: 舵輪の指示へ一定の速さで追いつく (ポッドは旋回の速さで)
	var rate := pod_slew_deg_s / 180.0 if azipod else steering_gear_deg_s / max_rudder_deg
	rudder = move_toward(rudder, rudder_cmd, rate * delta)
	screws.follow(throttle, engine_rate * delta)
	thrusters.follow(delta)


## 舵角 (またはポッドの向き) [度]
func rudder_angle_deg() -> float:
	return rudder * (180.0 if azipod else max_rudder_deg)


## 舵のうち水に入っている割合 (静かに浮いているとき = 1)。h: 舵の中心の水面からの高さ
func _rudder_wet(h: float) -> float:
	var rest := clampf(0.5 - (_rudder_pos.y - design_waterline) / rudder_span, 0.05, 1.0)
	return clampf((0.5 - h / rudder_span) / rest, 0.0, 1.0)


## 水の力をまとめて加える。
## - 浮力・前後の抵抗・上下/横揺れ/縦揺れ・波の力: HullHydrodynamics (三角形ごと)
## - 横流れ・回頭による船体の力、プロペラ、舵: ShipManeuvering (MMG)
## - 付加質量: 水平面の運動方程式 (m+m_x)u̇ - (m+m_y)vr = X など を、
##   剛体 (質量 m) に加える力へ書き換えて加える (加速度を使わないので安定)。
func _apply_water_forces(dt: float) -> void:
	var xf := global_transform
	var com := xf * center_of_mass
	var up := Vector3.UP
	var fwd := -xf.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 1.0e-6:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var right := fwd.cross(up)
	var lv := linear_velocity
	var w := angular_velocity

	# 重心での前後・横速度と回頭角速度 (MMG: r は右回頭が正)
	var u_g := lv.dot(fwd)
	var v_g := lv.dot(right)
	var r := -w.dot(up)
	# 船体中央 (MMG の基準点) での速度
	var mid := xf * Vector3(0.0, center_of_mass.y, 0.0)
	var vm := lv + w.cross(mid - com)
	var u := vm.dot(fwd)
	var v := vm.dot(right)
	_u = u
	_v = v
	_r = r

	# 1) 三角形ごとの力 (横流れと回頭の分は除く)
	var fp: Vector3
	var tp: Vector3
	var deep := sub.on and sub.deep
	if deep:
		# 波の届かない深さの潜水艦: 三角形ごとの計算は要らない (浮力は一定)
		var hf := sub.hull_forces(self, xf, com, dt)
		fp = hf[0]
		tp = hf[1]
		hydro.set_dry()
	else:
		var groups := maxi(hydro_every, 3 if lite else 1)
		_hydro_phase = (_hydro_phase + 1) % groups
		hydro.compute(self, ocean, lv - up * lv.dot(up), w.dot(up), _hydro_phase, groups)
		fp = hydro.last_force
		tp = hydro.last_torque
	if sub.on:
		var cf := sub.control_forces(self, xf, com)
		fp += cf[0]
		tp += cf[1]

	# 2) MMG: 船体・プロペラ・舵
	var m := maneuver
	var hull := m.hull_forces(u, v, r)
	if deep and m.resistance:
		hull.x += signf(u) * (m.resistance.total(u) - sub.resistance(m.resistance, u))
	var rud_world := xf * _rudder_pos
	_rps = screws.mean() * max_rps
	var delta := 0.0 if azipod else deg_to_rad(max_rudder_deg) * rudder
	var sc := screws.forces(m, xf, ocean, max_rps, u, v, r, delta)
	var x_p: float = sc.xp
	_last_thrust = sc.thrust
	# 左右の軸の推力の差で回る力
	var n_screw: float = sc.mx
	# アジポッド: 推力の向きを変える (横の力は船尾で効いて回頭させる)。ポッドの支柱は舵 0° の板として働く
	var y_pod := 0.0
	var n_pod := 0.0
	if azipod:
		var th := PI * rudder
		y_pod = -x_p * sin(th) * minf(m.turn_gain, 2.0)
		x_p *= cos(th)
		n_screw *= cos(th)
		n_pod = -_prop_pos.z * y_pod
	var rud: Vector3 = sc.rudder * _rudder_wet(ocean.signed_height(rud_world))
	rud += Vector3(0.0, y_pod, n_pod)
	var side := thrusters.forces(xf, ocean, u)

	# 船体中央まわり → 重心まわり (x_G = 重心の前方へのずれ)
	# 4) 浅い水・岸壁・風
	var env := _environment_forces(xf, mid, u, v, m)
	var wnd: Vector3 = env[0]
	var bank: Vector2 = env[1]
	var sail := _sail_forces(dt, fwd, right, u, v, r, w.dot(fwd))
	var X := hull.x + rud.x + x_p + fp.dot(fwd) + wnd.x + sail.x
	var Y := hull.y + rud.y + side.x + fp.dot(right) + wnd.y + bank.x + sail.y
	var N := hull.z + rud.z + n_screw + side.y - m.x_G * (hull.y + rud.y + side.x + wnd.y + bank.x + sail.y) - tp.dot(up) + wnd.z + bank.y + sail.z

	# 3) 付加質量を含めた水平面の運動方程式を剛体の力へ
	var M := mass
	var mx := m.m_x()
	var my := m.m_y()
	var Fx := M * (X + (my - mx) * v_g * r) / (M + mx)
	var Fy := M * (Y + (my - mx) * u_g * r) / (M + my)
	var Iz := inertia.y
	var Nz := N * Iz / (Iz + m.J_z())

	# スクワット: 浅い水で速く走ると船体のまわりの流れが速くなって水圧が下がり、沈み込む
	var f_up := fp.dot(up) - maneuver.RHO * 9.81 * _awp * _squat
	if deep:
		# 推力と抵抗は艦の軸の向き (上り下りの傾きの分だけ上下にも)
		f_up += (x_p + hull.x) * tan(clampf(sub.pitch, -0.8, 0.8))
		var am := sub.with_added_mass(self, f_up, tp, right)
		f_up = am[0]
		tp = am[1]
	var force := fwd * Fx + right * Fy + up * f_up
	var torque := -up * Nz + (tp - up * tp.dot(up))
	# 力の高さによる横揺れ・縦揺れのモーメント (旋回中に外側へ傾く、推力で船首が上がる)
	var body_up := xf.basis.y
	var z_hull := design_waterline - 0.5 * (hull_depth + design_waterline)
	var lever := Vector3.ZERO
	lever += (body_up * (z_hull - center_of_mass.y)).cross(right * hull.y)
	lever += (body_up * (_rudder_pos.y - center_of_mass.y)).cross(right * rud.y + fwd * rud.x)
	lever += (body_up * (_prop_pos.y - center_of_mass.y)).cross(fwd * x_p)
	lever += body_up.cross(right) * (side.z - center_of_mass.y * side.x)
	# 風は水面より上の影の中心のあたりを押す (風下へ傾く)
	lever += (body_up * (design_waterline + wind.heel_lever() - center_of_mass.y)).cross(right * wnd.y + fwd * wnd.x)
	if sails.on:
		var arm := design_waterline - center_of_mass.y
		lever += up.cross(right * (sails.last_h.y + arm * sail.y) + fwd * (sails.last_h.x + arm * sail.x))
	torque += lever - up * lever.dot(up)
	apply_central_force(force)
	apply_torque(torque)


## 帆の力 [X, Y, N] (MMG の座標、船体中央まわり)。p = 横揺れの速さ (右へ傾く向きが正)
func _sail_forces(dt: float, fwd: Vector3, right: Vector3, u: float, v: float, r: float, p: float) -> Vector3:
	if not sails.on:
		return Vector3.ZERO
	if flooding.sunk or (sub.on and sub.under()):
		sails.last = Vector3.ZERO
		sails.last_h = Vector2.ZERO
		return Vector3.ZERO
	sails.helm = rudder
	sails.moored = mooring.moored
	return sails.step(dt, ocean.wind_velocity(), fwd, right, u, v, r, p, -asin(clampf(global_basis.x.y, -1.0, 1.0)))


## 風 [X, Y, N] と岸壁の力 [Y, N] (MMG の座標、船体中央まわり)。浅水の係数もここで切り替える。
func _environment_forces(xf: Transform3D, mid: Vector3, u: float, v: float, m: ShipManeuvering) -> Array:
	var fwd := -xf.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP)
	# 風: 船から見た風 (相対風)。u_rw = 船の速度 - 風の速度 (船の座標)
	var wv := ocean.wind_velocity()
	var wnd := wind.forces(u - wv.dot(fwd), v - wv.dot(right))
	if flooding.sunk:
		wnd = Vector3.ZERO
	if sub.on and sub.depth > 0.0:
		wnd *= clampf(1.0 - sub.depth / maxf(2.0 * hull_freeboard, 1.0), 0.0, 1.0)
	# 水深
	_depth = waterway.depth_at(mid) if waterway else INF
	if terrain:
		var th: float = terrain.height_at(mid)
		if th < -0.02:
			_depth = minf(_depth, -th)
	if sub.on and sub.deep:
		_depth = INF   # 水面近くの船の浅水影響の式は使わない
	m.set_water_depth(_depth)
	_squat = RestrictedWater.squat(_volume, hull_length, sqrt(u * u + v * v), _depth) if is_finite(_depth) else 0.0
	# 岸壁
	var bank := Vector2.ZERO
	if waterway:
		var p := Vector2(mid.x, mid.z)
		var f2 := Vector2(fwd.x, fwd.z)
		var r2 := Vector2(right.x, right.z)
		for w in waterway.walls:
			var a: Vector2 = w.a
			var b: Vector2 = w.b
			var n: Vector2 = w.n
			var dist := (p - a).dot(n)
			if dist <= 0.0:
				continue
			var span := a.distance_to(b)
			var dir := (b - a) / span
			var along := (p - a).dot(dir)
			# 岸壁の端から先は船長の半分で弱まる
			var outside := maxf(maxf(-along, along - span), 0.0)
			var weight := clampf(1.0 - outside / (0.5 * hull_length), 0.0, 1.0)
			var align := f2.dot(dir)
			weight *= align * align
			var side := signf(r2.dot(-n))
			bank += RestrictedWater.bank_force(side, dist - 0.5 * hull_beam, u, hull_length, hull_beam, m.d, _depth, weight)
	_bank = bank
	return [wnd, bank]


func speed_knots() -> float:
	return linear_velocity.length() * 1.943844


func info() -> Dictionary:
	var e := global_transform.basis.get_euler()
	return {
		"speed_kn": speed_knots(),
		"heading_deg": fposmod(-rad_to_deg(e.y), 360.0),
		"roll_deg": rad_to_deg(e.z),
		"pitch_deg": rad_to_deg(e.x),
		"throttle": screws.mean(),
		"rudder": rudder,
		"rudder_deg": rudder_angle_deg(),
		"throttle_cmd": throttle_cmd,
		"thrust_kN": _last_thrust / 1000.0,
		"rpm": _rps * 60.0,
		"drift_deg": rad_to_deg(atan2(-_v, _u)) if absf(_u) + absf(_v) > 0.05 else 0.0,
		"rot_deg_min": rad_to_deg(_r) * 60.0,
		"mass_t": mass / 1000.0,
		"wetted": hydro.last_wetted_ratio,
		"depth": _depth,
		"ukc": _depth - (hull_depth + design_waterline) - _squat,
		"squat": _squat,
		"wind_rel_kn": wind.last_speed * 1.943844 if wind else 0.0,
		"wind_rel_deg": -rad_to_deg(wind.last_gamma) if wind else 0.0,
		"wind_kN": Vector2(wind.last.x, wind.last.y).length() / 1000.0 if wind else 0.0,
		"bank_kN": _bank.x / 1000.0,
		"sub_depth": sub.depth if sub.on else 0.0,
		"sub_bottom": sub.bottom,
		"aground": grounding.aground,
		"ashore": grounding.ashore,
		"flood_t": flooding.water_total * 1.025,
		"sunk": flooding.sunk,
		"contact_kN": grounding.contact_force / 1000.0,
	}


## 原点が移った: 速さ・向きはそのままで位置だけ直す
func geo_rebase(sh: Geo.Shift) -> void:
	var xf := global_transform
	xf.origin = sh.v3(xf.origin)
	global_transform = xf
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	reset_physics_interpolation()
	_last_ok.origin = sh.v3(_last_ok.origin)
	for l in mooring.lines:
		l.bitt = sh.v3(l.bitt)
