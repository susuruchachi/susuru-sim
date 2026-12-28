class_name NavRules
extends RefCounted
## 2 隻が衝突しそうなとき、どちらが避けるかを決める。自船の自動操船 (CollisionAvoider) とほかの船 (Traffic) が同じ判断を使う。
## 上から順に、先に当てはまったもの:
##   1. 航路 (海上交通安全法 3 条): 航路に沿って走る船が優先。漁ろう中・作業中の船は、相手が巨大船 (200 m 以上) のときだけ避ける。
##      巨大船の優先は航路に沿っているときだけで、どこでも大きい船が優先という規則は無い
##   2. 追越し (海上衝突予防法 13 条): 追い越す船が避ける
##   3. 混み合う港の中 (港則法 18 条): 汽艇 (20 トン未満) はほかの船を、小型船 (500 トン以下、関門は 300 トン以下) は大きい船を避ける
##   4. 船の種類 (予防法 18 条): 動力船は 作業中の船・漁ろう中の船・帆船を避ける
##   5. 軍艦: 法律の優先は無い (操縦が難しい作業中なら 4 の作業中の船)。慣習として、軍艦でない船が譲る
##   6. 行会い (14 条): 両方が右へ。横切り (15 条): 相手を右舷側に見る船が避ける

const CLASSES := {"power": "一般の船", "warship": "軍艦", "fishing": "漁船 (操業中)", "sail": "帆船 (帆走中)",
	"restricted": "作業中の船 (操縦性能制限船)"}
const HUGE_LENGTH := 200.0

enum Geometry { CROSSING, HEAD_ON, OVERTAKING }

## 自船の種類 (「乗り物」画面で選ぶ。乗り物の記録に保存)
static var own_class := "power"


## 判断に使う船 1 隻
class Vessel:
	var id := 0
	var name := ""
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var psi := 0.0
	var length := 0.0
	var beam := 10.0
	var gt := 0.0
	var cls := "power"      # CLASSES のどれか。氷山は "ice"


## 規則の結果
class Duty:
	var give_way := false
	var reason := ""
	var geometry := Geometry.CROSSING


	func _init(g: bool, r: String, geo: Geometry) -> void:
		give_way = g
		reason = r
		geometry = geo


## 総トン数のおよその値 (499 トン型の内航船の寸法に合わせた、排水容積との比)
static func gross_tonnage(volume_m3: float) -> float:
	return 0.165 * volume_m3


static func of_ship(s: Ship) -> Vessel:
	var v := Vessel.new()
	v.name = "自船"
	v.pos = Vector2(s.global_position.x, s.global_position.z)
	v.vel = Vector2(s.linear_velocity.x, s.linear_velocity.z)
	var f := -s.global_transform.basis.z
	v.psi = atan2(f.x, -f.z)
	v.length = s.spec.length_overall if s.spec else s.hull_length
	v.beam = s.hull_beam
	v.gt = gross_tonnage(s.mass / 1025.0)
	v.cls = own_class
	return v


static func of_traffic(s: TrafficShip) -> Vessel:
	var v := Vessel.new()
	v.id = s.get_instance_id()
	v.name = s.type_name
	v.pos = s.pos
	v.vel = s.velocity()
	v.psi = s.psi
	v.length = s.length
	v.beam = s.beam
	v.gt = gross_tonnage(s.mass / 1025.0)
	v.cls = s.stand.ship_class if s.stand else {"fishing": "fishing", "warship": "warship"}.get(s.type, "power")
	return v


## me は o を避ける側か
static func duty(me: Vessel, o: Vessel) -> Duty:
	if o.cls == "ice":
		return Duty.new(true, "氷山は動かない", Geometry.OVERTAKING)
	var geo := geometry(me, o)
	# 1. 航路
	var ma := along_route(me)
	var oa := along_route(o)
	if ma != oa:
		var along := me if ma else o
		var other := o if ma else me
		if not other.cls in ["fishing", "restricted"]:
			return Duty.new(oa, "航路に沿う船が優先", geo)
		if along.length >= HUGE_LENGTH:
			return Duty.new(oa, "航路の巨大船が優先", geo)
	# 2. 追越し
	if geo == Geometry.OVERTAKING:
		return Duty.new(_overtakes(me, o), "追い越す船が避ける", geo)
	# 3. 港の中
	var limit := _port_limit(me.pos)
	if limit > 0.0:
		var a := _port_rank(me.gt, limit)
		var b := _port_rank(o.gt, limit)
		if a != b:
			return Duty.new(a < b, "港の中では小さい船が避ける", geo)
	# 4. 船の種類
	var ra := _class_rank(me.cls)
	var rb := _class_rank(o.cls)
	if ra != rb:
		return Duty.new(ra < rb, "%sが優先" % CLASSES[o.cls if ra < rb else me.cls], geo)
	# 5. 軍艦 (慣習)
	if (me.cls == "warship") != (o.cls == "warship"):
		return Duty.new(o.cls == "warship", "軍艦に譲る (慣習)", geo)
	# 6. 行会い・横切り
	if geo == Geometry.HEAD_ON:
		return Duty.new(true, "行会い", geo)
	var b := bearing_from(me, o)
	return Duty.new(b > 0.0 and b < deg_to_rad(112.5), "右舷に相手を見る船が避ける", geo)


static func geometry(me: Vessel, o: Vessel) -> Geometry:
	if _overtakes(me, o) or _overtakes(o, me):
		return Geometry.OVERTAKING
	if absf(bearing_from(me, o)) < deg_to_rad(12.0) and absf(wrapf(o.psi - me.psi - PI, -PI, PI)) < deg_to_rad(25.0):
		return Geometry.HEAD_ON
	return Geometry.CROSSING


## a から見た b の方向 (船首から。右舷が正) [rad]
static func bearing_from(a: Vessel, b: Vessel) -> float:
	var d := b.pos - a.pos
	return wrapf(atan2(d.x, -d.y) - a.psi, -PI, PI)


## a が b を追い越している: b の正横より 22.5° 以上後ろにいて、b より速い
static func _overtakes(a: Vessel, b: Vessel) -> bool:
	return absf(bearing_from(b, a)) > deg_to_rad(112.5) and a.vel.length() > b.vel.length()


static func _class_rank(c: String) -> int:
	return {"sail": 1, "fishing": 2, "restricted": 3}.get(c, 0)


static func _port_rank(gt: float, limit: float) -> int:
	return 0 if gt < 20.0 else (1 if gt <= limit else 2)


## 港則法施行規則 8 条の 3 の「船舶交通が著しく混雑する特定港」。港の区域はおよその円 [緯度, 経度, 半径 m, 小型船のトン数]
const PORTS := [
	[35.58, 139.80, 7000.0, 500.0],    # 京浜港 (東京)
	[35.49, 139.75, 5000.0, 500.0],    # 京浜港 (川崎)
	[35.44, 139.67, 5000.0, 500.0],    # 京浜港 (横浜)
	[35.57, 140.07, 7000.0, 500.0],    # 千葉港
	[35.04, 136.85, 6000.0, 500.0],    # 名古屋港
	[34.95, 136.65, 4000.0, 500.0],    # 四日市港
	[34.67, 135.22, 6000.0, 500.0],    # 阪神港 (神戸)
	[34.64, 135.41, 5000.0, 500.0],    # 阪神港 (大阪)
	[33.94, 130.93, 6000.0, 300.0],    # 関門港
]


## 混み合う港の中なら小型船のトン数の上限、外なら 0
static func _port_limit(p: Vector2) -> float:
	for q in PORTS:
		var c := Geo.to_world(q[0], q[1])
		if p.distance_squared_to(Vector2(c.x, c.z)) < q[2] * q[2]:
			return q[3]
	return 0.0


## 海上交通安全法の航路 (施行令 別表第一。幅 700 m の一方通行) の中心線 [経度, 緯度, …]。sea_routes.json と同じ線
## (あちらは世界の航路網ごと読むので重い。ここは走っている間に何度も見る)。今は東京湾だけ
const LAW_ROUTES := [
	[139.78102, 35.21194, 139.78059, 35.25611, 139.72096, 35.3257],    # 浦賀水道航路 (北航)
	[139.71072, 35.32783, 139.77212, 35.25611, 139.77255, 35.21194],    # 浦賀水道航路 (南航)
	[139.73046, 35.32086, 139.74504, 35.34666, 139.77346, 35.40705],    # 中ノ瀬航路
]
static var _law: Array[PackedVector2Array] = []
static var _law_origin := Vector2(INF, INF)


## 海上交通安全法の航路に沿って、決まった向きに走っているか
static func along_route(v: Vessel) -> bool:
	if v.vel.length() < 0.5:
		return false
	var o := Vector2(Geo.origin_lat, Geo.origin_lon)
	if o != _law_origin:
		_law_origin = o
		_law.clear()
		for l in LAW_ROUTES:
			var pts := PackedVector2Array()
			for i in range(0, l.size(), 2):
				var w := Geo.to_world(l[i + 1], l[i])
				pts.append(Vector2(w.x, w.z))
			_law.append(pts)
	for pts in _law:
		for i in pts.size() - 1:
			var q := Geometry2D.get_closest_point_to_segment(v.pos, pts[i], pts[i + 1])
			if q.distance_to(v.pos) < 350.0 and absf(v.vel.angle_to(pts[i + 1] - pts[i])) < deg_to_rad(35.0):
				return true
	return false
