class_name HullSpec
extends RefCounted
## 船 (Ship) を作るための寸法・重さ・形。HullAnalyzer が 3D モデルから作る。
## 座標: 原点 = 水線長の中央・中心線上・設計喫水線の高さ。前 = -Z, 右 = +X, 上 = +Y。

## 物理で使う船体 (閉じた三角形、外向きの巻き順)
var tris := PackedVector3Array()
## 水線長、水線幅 [m]
var length := 12.0
var beam := 4.0
## 喫水 (設計喫水線から竜骨の一番低い所まで) [m]
var draft := 1.2
## 乾舷 (設計喫水線から甲板まで) [m]
var freeboard := 1.0
## 全長 (船首から船尾まで) [m]
var length_overall := 12.0
## 質量 [kg] と重心 (船体の座標)
var mass := 40000.0
var center_of_mass := Vector3.ZERO
## 重心を浮心の真上・真下から左右・前後へずらした量 [m] (x = 右舷へ, y = 船尾へ)。0 なら水平に浮く
var cg_offset := Vector2.ZERO
## 慣性モーメント (Godot の軸: X = 縦揺れ, Y = 回頭, Z = 横揺れ) [kg·m²]
var inertia := Vector3.ONE
## 推進・舵
var max_thrust := 60000.0
var propeller_diameter := 1.0
var rudder_area := 0.5
var rudder_span := 1.0
## スクリューの数・直径・位置をモデルの部品から取ったか (ShipAppendages.measure)。位置は中心線上に平均
var n_props := 1
var prop_from_model := false
var prop_center := Vector3.ZERO
## モデルのスクリュー 1 個ずつの位置 (prop_from_model のとき)
var prop_positions := PackedVector3Array()
## 舵の面積・高さ・位置をモデルの「舵」の部品から取ったか (ShipAppendages.measure)
var rudder_from_model := false
var rudder_center := Vector3.ZERO
## 直進抵抗の表 (できていれば Ship はそのまま使う)
var resistance: HullResistance
## 風を受ける面積 (モデル全体の水面より上の投影面積)
var wind: WindLoad
## 表示用: モデルの根に掛ける変換 (向き・大きさ・位置)
var model_transform := Transform3D.IDENTITY

# ---- 静水力の値 (表示・確認用) ----
var volume := 0.0                ## 排水容積 [m³]
var center_of_buoyancy := Vector3.ZERO
var block_coefficient := 0.0     ## 方形係数 Cb
var waterplane_area := 0.0       ## 水線面積 [m²]
var waterplane_coefficient := 0.0
var bm := 0.0                    ## 横メタセンタ半径 BM = I_T / V [m]
var gm := 0.0                    ## 横メタセンタ高さ GM [m]
var kg := 0.0                    ## 竜骨から重心まで [m]
var depth := 2.0                 ## 型深さ (竜骨から甲板まで) [m]
var roll_period := 0.0           ## 横揺れの固有周期 [秒]
var design_speed := 0.0          ## 機関の大きさを決めた速さ [m/s]
var speed_from_user := false     ## design_speed が画面で入れた最高速力か
var max_volume := 0.0            ## 甲板まで沈めたときの容積 [m³] (予備浮力の確認用)
var notes: PackedStringArray = []
## 甲板の面の高さの地図 (読み込んだモデルだけ)。deck_top[i * 列数 + 列] は断面 deck_top_z[i]、
## 横 deck_top_x0 + (列 + ½)·deck_top_dx での高さ [m]。面が無ければ -1e9。空なら情報なし
var deck_top := PackedFloat32Array()
var deck_top_z := PackedFloat32Array()
var deck_top_x0 := 0.0
var deck_top_dx := 1.0


## 船の座標 (x, z) での甲板の面の高さ (近くの列のうち高い方)。情報が無ければ NAN
func deck_height_at(x: float, z: float) -> float:
	var nf := deck_top_z.size()
	if nf == 0:
		return NAN
	var nx := deck_top.size() / nf
	var i := clampi(deck_top_z.bsearch(z), 0, nf - 1)
	if i > 0 and absf(deck_top_z[i - 1] - z) < absf(deck_top_z[i] - z):
		i -= 1
	var c := clampi(int((x - deck_top_x0) / deck_top_dx), 0, nx - 1)
	var y := -1.0e9
	for dc in range(-1, 2):
		y = maxf(y, deck_top[i * nx + clampi(c + dc, 0, nx - 1)])
	return y
