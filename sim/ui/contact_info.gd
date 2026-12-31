class_name ContactInfo
## 海図・星図で押した、ほかの船・飛行機・氷山・宇宙船の説明の文。1 行目 = 名前。

const NM := 1852.0
const KN := 0.514444
const CLOCK := ["正面", "右前", "右", "右後ろ", "後ろ", "左後ろ", "左", "左前"]


## 海図: n = 押した物、me = 自分の船・飛行機 (無ければ null)
static func sea(n: Node3D, me: Node3D) -> PackedStringArray:
	var out := PackedStringArray()
	var v := velocity(n)
	var kn := Vector2(v.x, v.z).length() / KN
	if n is TrafficShip:
		var s := n as TrafficShip
		out.append(s.type_name + ("（保存した船）" if s.stand else ""))
		out.append("長さ %.0f m・幅 %.0f m・喫水 %.1f m" % [s.length, s.beam, s.draft])
		out.append("%s・速さ %.1f ノット" % [_course(s.psi), kn])
		out.append(state(s))
	elif n is FleetFlyer:
		var f := n as FleetFlyer
		out.append("「%s」（保存した%s）" % [f.stand.title, "宇宙船" if f.stand.kind == "spacecraft" else "飛行機"])
		if f.phase == FleetFlyer.Phase.WAIT:
			out.append("滑走路の脇で休んでいます")
		else:
			out.append("%s・速さ %.0f ノット（%.0f km/h）" % [_course(f.psi), kn, kn * KN * 3.6])
			var what: String = {FleetFlyer.Phase.TAKEOFF: "離陸中", FleetFlyer.Phase.APPROACH: "着陸へ向けて進入中", FleetFlyer.Phase.ROLL: "着陸して減速中", FleetFlyer.Phase.TAXI: "地上を走行中"}.get(f.phase, "飛行中")
			out.append(what if f.on_ground() else "%s・高さ %.0f m" % [what, f.pos.y])
	elif n is Iceberg:
		var b := n as Iceberg
		out.append(Iceberg.KINDS.get(b.kind, "氷山"))
		out.append("長さ %.0f m・水面からの高さ %.0f m" % [b.length, b.height])
		out.append("水面の下 %.0f m" % b.draft)
	else:
		var f := -n.global_basis.z
		out.append(n.spec.name if n is Airplane else "ほかの船")
		out.append("%s・速さ %.0f ノット" % [_course(atan2(f.x, -f.z)), kn])
	if me == null or not is_instance_valid(me):
		return out
	var d := n.global_position - me.global_position
	var flat := Vector2(d.x, d.z)
	out.append("ここから %s（%03d°）へ %s" % [SavedFleet.bearing(me.global_position, n.global_position), _deg(atan2(d.x, -d.z)), length_text(flat.length())])
	if n is FleetFlyer or not me is Ship:
		return out
	var w := velocity(me)
	var c := Traffic.cpa(Vector2.ZERO, Vector2(w.x, w.z), flat, Vector2(v.x, v.z))
	if (Vector2(v.x, v.z) - Vector2(w.x, w.z)).length() < 0.1:
		out.append("間の距離は変わりません")
	elif c.y <= 0.0:
		out.append("離れていきます")
	else:
		out.append("いちばん近づくのは %s後・%s" % [span(c.y), length_text(c.x)])
		if n is TrafficShip and c.y < 900.0 and c.x < Traffic.safe_dist(me.hull_length, n.length):
			var duty := NavRules.duty(NavRules.of_ship(me), NavRules.of_traffic(n))
			out.append("ぶつかるおそれ: %s" % ("この船が避けます" if duty.give_way else "相手が避けます"))
	return out


## 船のようす
static func state(s: TrafficShip) -> String:
	if s.damage:
		if s.damage.sinking:
			return "沈没しかけています"
		if not s.damage.holes.is_empty():
			return "船体に穴があき、浸水しています"
	if s.stopped > 0.0:
		return "衝突のあと、機関を止めています"
	if s.order == TrafficShip.Order.STOP:
		return "止まって待っています" if s.u < 0.5 else "止まろうとしています"
	if s.escorting():
		var t: String = {TrafficShip.Order.ASTERN: "自分の後ろ", TrafficShip.Order.RIGHT: "自分の右", TrafficShip.Order.LEFT: "自分の左"}[s.order]
		if s.too_slow:
			return "%sへ向かっていますが、追いつけません（最高 %.0f ノット）" % [t, s.service_speed * 1.15 / KN]
		return "%sについて走っています" % t if s.station_off < maxf(s.length, 60.0) else "%sへ向かっています（あと %s）" % [t, length_text(s.station_off)]
	if s.avoid > deg_to_rad(3.0):
		return "ほかの船を避けています"
	return "操業中" if s.wander else "航行中"


## 星図: c = StarMap.others の 1 つ、b = 自分の宇宙船の向き
static func space(c: Dictionary, b: Basis) -> PackedStringArray:
	var out := PackedStringArray([c.name + ("（%s）" % c.kind if c.kind != "" else "")])
	var p: Vector3 = c.p
	var v: Vector3 = c.v
	if c.len > 0.0:
		out.append("長さ %.0f m" % c.len)
	if c.has("hp"):
		out.append("残りの耐久 %d %%" % ceili(c.hp * 100.0))
	out.append("この船の%sへ %s" % [side(b.inverse() * p), SolarView.far_text(p.length())])
	var close := -p.dot(v) / maxf(p.length(), 1.0)
	if v.length() < 0.5:
		out.append("この船に対して止まっています")
	else:
		out.append("この船に対する速さ %.0f m/s・%s" % [v.length(), "近づいています" if close > 0.0 else "離れていきます"])
		var t := -p.dot(v) / v.length_squared()
		if t > 0.0:
			out.append("いちばん近づくのは %s後・%s" % [span(t), SolarView.far_text((p + v * t).length())])
	return out


## 船から見た向き (p: 船の座標、前 = -Z)
static func side(p: Vector3) -> String:
	var up := rad_to_deg(asin(clampf(p.y / maxf(p.length(), 1.0e-3), -1.0, 1.0)))
	if absf(up) > 65.0:
		return "真上" if up > 0.0 else "真下"
	return CLOCK[wrapi(roundi(atan2(p.x, -p.z) / (PI / 4.0)), 0, 8)] + ("の上" if up > 15.0 else "の下" if up < -15.0 else "")


static func velocity(n: Node3D) -> Vector3:
	if n is TrafficShip:
		var v: Vector2 = n.velocity()
		return Vector3(v.x, 0.0, v.y)
	if n is Iceberg:
		return Vector3(n.vel.x, 0.0, n.vel.y)
	if n is FleetFlyer and n.phase == FleetFlyer.Phase.WAIT:
		return Vector3.ZERO
	return n.linear_velocity if "linear_velocity" in n else Vector3.ZERO


static func _deg(a: float) -> int:
	return wrapi(roundi(rad_to_deg(a)), 0, 360)


static func _course(a: float) -> String:
	return "針路 %03d°" % _deg(a)


static func length_text(m: float) -> String:
	return "%d m" % roundi(m) if m < 1000.0 else "%.1f 海里（%.1f km）" % [m / NM, m / 1000.0]


static func span(t: float) -> String:
	return "%d 秒" % roundi(t) if t < 90.0 else "%d 分" % roundi(t / 60.0) if t < 5400.0 else "%.1f 時間" % (t / 3600.0)
