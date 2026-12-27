class_name RocketSpec
extends RefCounted
## ロケット 1 機の、段ごとの数字。座標はモデルの座標 (先端 = -Z、+Z が噴射の側)。AircraftSpec.rocket に入れて Rocket が使う。

const G0 := 9.80665


class Stage:
	var name := "ロケット"
	var dry := 10000.0            # 燃料が空の重さ [kg]
	var prop := 0.0               # 燃料 [kg]
	var thrust := 0.0             # 真空での推力の合計 [N]
	var thrust_sl := 0.0          # 海面での推力の合計 [N]
	var isp := 300.0              # 真空での比推力 [s]
	var nozzles: Array = []       # {pos, dir (推力の向き), r, group (1 まわり、2 中央)}
	var plume := 1.0              # 炎の長さの倍率
	var tint := Color(0, 0, 0, 0) # 炎の色 (a = 0 なら灯油の炎)
	var gimbal := deg_to_rad(5.0)
	var min_throttle := 1.0       # 1 = 入か切だけ
	var cut_g := 0.0              # この加速度 [G] になったら中央のエンジンを止める
	var z0 := 0.0                 # 段の上の端・下の端
	var z1 := 10.0
	var r := 2.0
	var nodes := PackedStringArray()   # 見た目の部品の名前
	var retro := 0.0              # 逆噴射の推力 [N]
	var retros: Array = []        # {pos, dir, r}
	var rcs: Array = []           # 姿勢制御の噴射口 {pos, dir (噴く向き)}
	var rcs_accel := 0.03         # 姿勢制御だけで出せる角加速度 [rad/s²]
	var rcs_torque := Vector3.ZERO # 噴射口ごとの推力が分かっているときの、軸ごとのモーメント [N·m] (ZERO なら rcs_accel から)
	var capsule := false          # 底を前にして大気に入る帰還カプセル (パラシュートつき)
	var heat := false             # 大気圏に突入できる

	func flow() -> float:
		return thrust / (isp * G0) if isp > 0.0 else 0.0


var stages: Array[Stage] = []
## 途中で捨てる物 {name, node, mass, stage (この段に点火してから), after [s]}
var extras: Array = []
var endless := false              # 燃料が減らない
var vertical_landing := false     # 噴射しながら立って降りる
var orbit_alt := 185000.0         # 軌道投入のねらいの高さ [m]
var max_g := 4.0
var stand_r := 5.0                # 立っているときの、足の輪の半径
var tail := 0.0                   # いちばん下の点
var nose := -100.0
## 宇宙船の状態の名前 (打ち上げの場所の選び方に使う)
var site := ""
## 読み込んだモデルの、元の大きさでの置き方・全長・幅 (設定を替えるときに、形を調べ直さずに済ませる)
var model_base := Transform3D.IDENTITY
var model_len := 0.0
var model_width := 0.0


## 前の宇宙船シムから来た項目。0 (cog は空) なら、決めていない = 形と重さから
var cog: Array = []               # 重心 [x, y, z] (モデルの座標)
var inertia := 0.0                # 慣性モーメント (船体の箱に内接する一様な楕円体の何倍か)
var gyro := 0.0                   # 姿勢制御ジャイロの、軸ごとのモーメント [N·m]
var vcap := 0.0                   # 手で操縦するときの、地面に対する速さの上限 [m/s]
var acap := 0.0                   # エンジンで出す加速の上限 [m/s²]
var wmax := 0.0                   # 回る速さの上限 [rad/s]
var views: Array = []             # 艦内の視点 {kind, name, pos, dir}
var vitals: Array = []            # 重要区画 {kind, pos, r, group}
var lamp_w := 0.0                 # エリアライト 1 つの強さ [W] (0 = 自動)
var lamp_k := 1.0                 # 光る面の照明の強さの倍率
var silos: Array = []             # ミサイル発射サイロのふた (見た目だけ。Silos)
var dock := {}                    # 港に着ける面 {axis, u, v, tilt_u, tilt_v} (SpaceDock)。空なら重心を合わせる
var weapons := {}                 # 武装の設定 {mounts, groups} (SpaceArms)


## 重力場機関 (GravityShip): {type, accel [m/s²], vmax [m/s], turn [°/s], boundary (艦の中心から境界面の高さ) [m], ikn, compress, twist}。空なら化学ロケット
var gravity := {}
var hull := AABB()                # 船体の箱 (モデルの座標)
var model_box := AABB()           # 同じ箱の、読み込んだモデルの元の大きさでの値


func mass_above(i: int) -> float:
	var m := 0.0
	for k in range(i, stages.size()):
		m += stages[k].dry + stages[k].prop
	return m


## i 段目より上に残る ΔV [m/s] (その段を使い切るまで)
func delta_v(i: int, prop: float) -> float:
	var s := stages[i]
	if endless:
		return INF
	if s.thrust <= 0.0 or prop <= 0.0:
		return 0.0
	var m0 := mass_above(i + 1) + s.dry + prop
	return s.isp * G0 * log(m0 / (m0 - prop))


func describe() -> String:
	var t := PackedStringArray()
	if not gravity.is_empty():
		t.append("%s  全長 %.1f m  重さ %s t" % [RocketBuilder.DRIVES[gravity.type], tail - nose, _tons(mass_above(0))])
		t.append("通常航行 毎秒 %.1f km まで  加速 %.1f m/s²  旋回 毎秒 %.1f°" % [float(gravity.vmax) / 1000.0, gravity.accel, gravity.turn])
		t.append("内空航行 船速 %.0f IKn  圧縮比 ×%s" % [gravity.ikn, String.num_uint64(int(gravity.compress))])
		return "\n".join(t)
	t.append("%s  全長 %.1f m  重さ %s t  %d 段" % [("燃料は減りません" if endless else "ロケット"), stages[-1].z0 * 0.0 + tail - nose, _tons(mass_above(0)), stages.size()])
	for s in stages:
		if s.thrust > 0.0:
			t.append("%s: 推力 %s kN%s" % [s.name, _tons(s.thrust * 1000.0 / 1000.0), "" if endless else "  燃料 %s t  比推力 %d 秒" % [_tons(s.prop), roundi(s.isp)]])
		else:
			t.append("%s: %s t" % [s.name, _tons(s.dry)])
	return "\n".join(t)


static func _tons(kg: float) -> String:
	var v := kg / 1000.0
	return "%.1f" % v if v < 100.0 else "%d" % roundi(v)
