class_name RocketHud
extends Control
## 宇宙船の計器とボタン。FlightHud の中に置き、宇宙船に乗っている間だけ出す (操縦レバーは FlightHud のものを使う)。

const LINE := Color(0.88, 0.97, 1.0)
const DIM := Color(0.62, 0.75, 0.85)
const GREEN := Color(0.35, 1.0, 0.5)
const AMBER := Color(1.0, 0.8, 0.35)
const RED := Color(1.0, 0.4, 0.35)

var flight: Flight
var box: GridContainer
var _dial: Control
var _card: VoyageCard
var _map: Control
var _btns := {}
var _t := 0.0
var _e := {}
var _et := 0.0
var _scale := 1.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func make(plain: Callable) -> void:
	add_child(ArmsMarks.new(flight))
	_card = VoyageCard.new(flight)
	_dial = _canvas(_paint)
	_map = _canvas(_paint_map)
	box = GridContainer.new()
	box.add_theme_constant_override("h_separation", 6)
	box.add_theme_constant_override("v_separation", 6)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	add_child(_card)
	for it in [["fire", "点火", func(r): r.toggle_engine()], ["stage", "切り離し", func(r): r.separate()], ["retro", "逆噴射", func(r): r.toggle_retro()],
			["up", "自動で軌道へ", func(_r): flight.rocket_auto("orbit")], ["circ", "軌道を円く", func(_r): flight.rocket_auto("circle")],
			["home", "自動で帰還", func(_r): flight.rocket_auto("home")],
			["aim_dn", "向き ◀", func(r): _next_aim(r, -1)], ["aim", "向き：手動", func(r): _aim_button(r)],
			["slow", "時間 ◀", func(r): r.next_warp(-1)], ["warp", "時間 ×1", func(r): r.next_warp(1)],
			["rise", "▲ 上昇", func(_r): pass], ["sink", "▼ 下降", func(_r): pass],
			["trip", "行き先", func(_r): _trip()], ["ghost", "中へ入る", func(r): _ghost(r)],
			["arms", "兵装", func(_r): flight.main.hud.toggle_panel(flight.main.arms_panel)], ["port", "港", func(_r): flight.main.hud.toggle_panel(flight.main.dock_panel)], ["line", "定期航路", func(_r): flight.main.hud.toggle_panel(flight.main.voyage_panel)], ["lockon", "次の目標", func(_r): flight.arms.next_target()],
			["aim_gun", "照準", func(_r): flight.toggle_arms()], ["shoot", "撃て", func(_r): flight.arms.fire()],
			["view", "視点", func(_r): flight.next_view()], ["again", "もう一度", func(_r): flight.restart()]]:
		var b: Button = plain.call(it[1])
		b.pressed.connect(func():
			var r := rocket()
			if r:
				it[2].call(r))
		box.add_child(b)
		_btns[it[0]] = b
	for it in [["rise", 1.0], ["sink", -1.0]]:
		_btns[it[0]].button_down.connect(func(): flight.touch_climb = it[1])
		_btns[it[0]].button_up.connect(func(): flight.touch_climb = 0.0)


## 選んである天体へ。まだ選んでいなければ「宇宙船」の画面で選ぶ
func _trip() -> void:
	var r := rocket()
	if (r.autopilot is GravityPilot or r.autopilot is TripPilot) and r.autopilot.trip:
		flight.rocket_auto("")
		return
	flight.main.hud.toggle_panel(flight.main.rocket_panel)


## 地面をすり抜けて、天体の中へ入れるようにする
func _ghost(r: Rocket) -> void:
	r.ghost = not r.ghost
	flight.message.emit("地面をすり抜けます。「▼ 下降」で中へ" if r.ghost else "地面に当たるように戻しました")


func _aim_button(r: Rocket) -> void:
	if r is GravityShip:
		r.toggle_level()
	else:
		_next_aim(r, 1)


func _canvas(f: Callable) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func(): f.call(c))
	add_child(c)
	return c


func rocket() -> Rocket:
	return flight.plane as Rocket if flight and is_instance_valid(flight.plane) else null


static func _next_aim(r: Rocket, d: int) -> void:
	if r.autopilot:
		r.autopilot = null
	r.set_aim(posmod(mini(r.aim, Rocket.Aim.PILOT - 1) + d, Rocket.Aim.PILOT))


func fit(c: float, s: Vector2) -> void:
	_scale = c
	for k in _btns:
		_btns[k].custom_minimum_size = Vector2(96, 40) * c
		_btns[k].add_theme_font_size_override("font_size", int(13 * c))
	var tall := s.x < 640.0 * c
	var n := _btns.values().filter(func(b): return b.visible).size()
	box.columns = maxi(int((s.x - 20.0 * c) / (102.0 * c)), 1) if tall else 3
	var rows := ceili(float(n) / box.columns)
	var bw := (102 * box.columns - 6) * c
	box.position = Vector2((s.x - bw) * 0.5 if tall else s.x - 90 * c - bw, s.y - (16.0 + 46 * rows - 6 + (212 if tall else 0)) * c)
	box.size = Vector2.ZERO
	var left := 290.0 * c
	var right := s.x - 100.0 * c - bw
	var w := minf(right - left, 380.0 * c)
	var y := s.y - 14.0 * c
	if tall or w < 230.0 * c:
		w = minf(s.x - 20.0, 380.0 * c)
		left = 0.0
		right = s.x
		y = box.position.y - 8.0
	_dial.size = Vector2(w, w * 0.52)
	_dial.position = Vector2((left + right - w) * 0.5, y - w * 0.52)
	var m := minf(150.0 * c, s.y * 0.3)
	_map.size = Vector2(m, m)
	_map.position = Vector2(14.0 * c, s.y - 226.0 * c - m) if not tall else Vector2(10.0, _dial.position.y - m - 34.0 * c)
	_dial.queue_redraw()


func _process(dt: float) -> void:
	var r := rocket()
	if not visible or r == null:
		return
	_t -= dt
	_et -= dt
	if _t > 0.0:
		return
	_t = 1.0 / 20.0
	if _et <= 0.0:
		_et = 0.25
		if r.high:
			_e = r.orbit.elements()
		else:
			_e = {}
	var gs := r as GravityShip
	_show("fire", ("停止" if r.lit else "点火") if gs == null else ("重力場 入" if r.lit else "重力場 切"), r.lit)
	_show("retro", "逆噴射" if gs == null else "後進", r.retro)
	_show("stage", "切り離し" if gs == null else "内空航行", gs != null and gs.inner)
	var pl := r.autopilot
	_show("up", "自動で軌道へ", pl != null and pl.phase <= RocketPilot.Phase.GUIDE)
	_show("circ", "軌道を円く", pl != null and pl.phase == RocketPilot.Phase.CIRCLE)
	_show("home", "自動で帰還", pl != null and pl.phase >= RocketPilot.Phase.WAIT and (not pl is TripPilot or pl.touchdown))
	if gs:
		_show("aim", "水平に戻す", gs.level)
	else:
		_show("aim", "向き：" + Rocket.AIM_NAMES[r.aim], r.aim != Rocket.Aim.MANUAL)
	_show("warp", "時間 ×%d" % int(r.warp), r.warp > 1.0)
	var trip: Solar.Body = pl.trip if pl is GravityPilot or pl is TripPilot else null
	_show("trip", "行き先" if trip == null or trip.id == "earth" else "%sへ" % trip.name, trip != null and trip.id != "earth")
	_show("ghost", "中へ入る", r.ghost)
	var show := {"trip": r.in_space, "ghost": Solar.away() and Solar.main.solid() and r.in_space and r.height_now < 60000.0, "retro": gs != null or r.now().retro > 0.0, "stage": gs != null or r.next_stage() != null, "aim_dn": gs == null, "rise": gs != null, "sink": gs != null}
	var am := flight.arms
	var armed := am != null and am.has_guns()
	show["line"] = gs != null and flight.voyage != null
	show.merge({"port": flight.dock != null and not Solar.away() and r.height_now > 100000.0, "arms": am != null, "aim_gun": armed, "shoot": armed and am.aiming, "lockon": armed and am.aiming})
	if armed:
		_show("aim_gun", "照準やめ" if am.aiming else "照準", am.aiming)
	var moved := false
	for k: String in show:
		if _btns[k].visible != show[k]:
			_btns[k].visible = show[k]
			moved = true
	if moved:
		get_parent().fit(_scale)
	_dial.queue_redraw()
	_map.visible = (r.height_now > 60000.0 or Solar.away() and r.height_now > Orbit.R * 0.01 and not r.landed()) and r.height_now < maxf(1.0e8, Orbit.R * 8.0) and not (gs and gs.inner) and not _e.is_empty()
	if _map.visible:
		_map.queue_redraw()


func _show(k: String, text: String, on: bool) -> void:
	var b: Button = _btns[k]
	if b.text != text:
		b.text = text
	b.modulate = Color(0.6, 1.0, 0.7) if on else Color.WHITE


static func dist(m: float) -> String:
	if not is_finite(m):
		return "∞"
	if absf(m) < 10000.0:
		return "%d m" % roundi(m)
	if absf(m) >= 1.0e8 and absf(m) < 1.0e11:
		return "%.1f 万km" % (m / 1.0e7)
	if absf(m) >= 1.0e11:
		return "%.2f 億km" % (m / 1.0e11)
	return "%.1f km" % (m / 1000.0) if absf(m) < 1.0e6 else "%d km" % roundi(m / 1000.0)


static func _fast(v: float) -> String:
	var c := v / 299792458.0
	return "光速の %s 倍" % (("%.2f" if c < 10.0 else "%.0f") % c) if c >= 0.1 else "毎秒 %d km" % roundi(v / 1000.0)


func _back(c: Control) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.07, 0.12, 0.72)
	sb.set_corner_radius_all(8)
	c.draw_style_box(sb, Rect2(Vector2.ZERO, c.size))


func _paint(c: Control) -> void:
	var r := rocket()
	if r == null:
		return
	_back(c)
	var s := c.size
	var f := get_theme_default_font()
	var fs := int(s.y * 0.088)
	var big := int(s.y * 0.155)
	var o := Vector2(s.x * 0.5, s.y * 0.43)
	var rad := s.y * 0.27
	_ball(c, r, o, rad)
	var vi := r.orbit.inertial_velocity().length() if r.high else r.linear_velocity.length()
	if r is GravityShip and r.lit and not r.inner:
		vi = r.rel_velocity().length()
	elif r is GravityShip and r.inner:
		vi = r.ship_v
	var fast := r.high and (r.height_now > 60000.0 or Solar.away() and r.agl > 20000.0)
	var head := "軌道の速さ" if fast else "速さ"
	var speed := ("%.3f km/s" if vi < 1.0e5 else "%.0f km/s") % (vi / 1000.0) if vi > 1500.0 else "%d m/s" % roundi(vi)
	if r is GravityShip and vi >= 1000.0:      # 重力場機関の艦には IKn を添える。速いときは IKn を大きく
		head = "船速" if r.inner else "速さ"
		if vi >= GravityShip.IKN * 0.1:
			head += "（%s）" % speed
			speed = GravityShip.ikn(vi)
		else:
			head += "（%s）" % GravityShip.ikn(vi)
	_cell(c, f, 0.02, 0.0, head, speed, big, fs)
	_cell(c, f, 0.02, 0.3, "上下", "%+d m/s" % roundi(r.linear_velocity.y), int(big * 0.8), fs)
	_cell(c, f, 0.69, 0.0, "高さ", dist(r.height_now if r.height_now > 5000.0 or r.agl > 1.0e8 or r.ghost else r.agl), big, fs)
	_cell(c, f, 0.69, 0.3, "加速", "%.1f G" % r.accel_g, int(big * 0.8), fs)
	if not _e.is_empty() and (r.height_now > 40000.0 or Solar.away() and r.agl > 3000.0 and r.agl < 1.0e8) and not (r is GravityShip and r.lit):
		_fit(c, f, Vector2(s.x * 0.69, s.y * 0.66), "遠地点 " + dist(_e.apo), s.x * 0.3, fs, LINE)
		_fit(c, f, Vector2(s.x * 0.69, s.y * 0.76), "近地点 " + dist(_e.peri), s.x * 0.3, fs, GREEN if float(_e.peri) > _safe() else AMBER)
	elif Rocket.density(r.height_now) < PlaneFx.NO_AIR:
		_fit(c, f, Vector2(s.x * 0.69, s.y * 0.66), "空気なし", s.x * 0.3, fs, DIM)
	else:
		_fit(c, f, Vector2(s.x * 0.69, s.y * 0.66), "マッハ %.1f" % (r.airspeed / Rocket.sound(r.height_now)), s.x * 0.3, fs, LINE)
		_fit(c, f, Vector2(s.x * 0.69, s.y * 0.76), "風圧 %d kPa" % roundi(r.q_dyn / 1000.0), s.x * 0.3, fs, LINE)
	_fit(c, f, Vector2(s.x * 0.02, s.y * 0.66), "T%s" % ("−" if r.met < 0.0 else "+" + RocketPilot.clock(r.met)), s.x * 0.28, fs, LINE)
	if r.heat > 300.0:
		_fit(c, f, Vector2(s.x * 0.02, s.y * 0.76), "表面 %d ℃" % roundi(r.heat), s.x * 0.3, fs, AMBER if r.heat < 1500.0 else RED)
	# ---- 段と燃料 ----
	var y := s.y * 0.83
	_fit(c, f, Vector2(s.x * 0.02, y + fs * 0.95), r.now().name, s.x * 0.36, fs, DIM)
	var bar := Rect2(s.x * 0.4, y + fs * 0.25, s.x * 0.36, fs * 0.7)
	c.draw_rect(bar, Color(1, 1, 1, 0.12))
	if r.rs.endless:
		_fit(c, f, Vector2(bar.position.x, y + fs * 0.95), "出力 %d%%" % roundi(r.spool * 100.0), bar.size.x, fs, LINE)
		c.draw_rect(Rect2(bar.position + Vector2(0, bar.size.y + 2), Vector2(bar.size.x * r.spool, 3)), GREEN)
	elif r.now().prop > 0.0:
		var k := r.prop / r.now().prop
		c.draw_rect(Rect2(bar.position, Vector2(bar.size.x * k, bar.size.y)), GREEN.lerp(RED, 1.0 - clampf(k * 4.0, 0.0, 1.0)) * Color(1, 1, 1, 0.75))
		_fit(c, f, Vector2(s.x * 0.78, y + fs * 0.95), "燃料 %d%%%s" % [ceili(k * 100.0), "・%d 時間" % floori(r.prop / r.now().flow() / 3600.0) if r.now().isp > 1.0e5 else ""], s.x * 0.21, fs, LINE)
	elif r.now().capsule:
		_fit(c, f, Vector2(bar.position.x, y + fs * 0.95), ["パラシュート 待機", "減速用パラシュート", "主パラシュート"][r.chute], s.x * 0.55, fs, LINE)
	var line := ""
	if r.autopilot:
		line = r.autopilot.status()
	elif r is GravityShip and r.inner:
		line = "内空航行  船速 %s・圧縮比 ×%d・実効 %s" % [GravityShip.ikn(r.ship_v), roundi(r.compress_ratio), _fast(r.eff)]
	elif r is GravityShip and not r.lit:
		line = "重力場を止めています（重力だけで動きます）"
	elif r.clamped:
		line = "「自動で軌道へ」か「点火」で打ち上げ"
	elif r.landed():
		line = "着水しています" if r.splashed else "着陸しています"
	if line != "":
		_line(c, f, -fs * 0.5, line, fs, GREEN)
	if Solar.away():
		_line(c, f, -fs * 2.0, _where(r), fs, LINE)
	var v := flight.voyage
	if v and not v.trip.is_empty():
		var late: float = v.trip.t - v.trip.sched
		_line(c, f, -fs * 3.5, "航海 %sへ　%s ／ ダイヤ %s　乗り心地 %d%s" % [SpaceVoyage.label(v.trip.dest), SpaceVoyage.clock(v.trip.t), SpaceVoyage.clock(v.trip.sched), roundi(v.trip.comfort),
			"　足止め %d 秒" % ceili(v.trip.hold) if v.trip.hold > 0.0 else ""], fs, LINE if late <= 0.0 else AMBER)
	if r.wrecked:
		_line(c, f, -fs * 5.0, "機体が壊れました", int(fs * 1.3), RED)


## 落ちてこない軌道の、いちばん低い高さ [m]
static func _safe() -> float:
	return 120000.0 if not Solar.away() else maxf(Solar.main.top(), Solar.main.r * 0.004)


## いる天体と、大気や中のようす
func _where(r: Rocket) -> String:
	var b := Solar.main
	var w: Dictionary = flight.main.space.view.where
	var t := b.name
	if w.is_empty() or r.height_now > maxf(b.top(), 1.0e5) and b.up:
		return t + ("" if r.height_now < b.r * 3.0 or b.up == null else "のまわり")
	if String(w.get("name", "")) != "":
		t += "・" + w.name
	var c := float(w.T) - 273.15
	t += "　%s ℃" % (String.num(roundf(c)) if absf(c) < 10000.0 else "%d万" % roundi(c / 10000.0))
	var p := float(w.p)
	t += "・%s 気圧" % ("%.3f" % p if p < 0.1 else "%.1f" % p if p < 100.0 else "%d" % roundi(p) if p < 1.0e4 else "%d万" % roundi(p / 1.0e4) if p < 1.0e8 else "%d億" % roundi(p / 1.0e8))
	if p > 1000.0 or c > 1500.0:
		t += "（本物の船なら耐えられません）"
	return t


func _cell(c: Control, f: Font, x: float, y: float, head: String, v: String, big: int, fs: int) -> void:
	var s := c.size
	_fit(c, f, Vector2(s.x * x, s.y * y + fs * 1.1), head, s.x * 0.29, fs, DIM)
	_fit(c, f, Vector2(s.x * x, s.y * y + fs * 1.1 + big), v, s.x * 0.29, big, LINE)


func _fit(c: Control, f: Font, at: Vector2, t: String, w: float, fs: int, col: Color) -> void:
	c.draw_string(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, FlightHud.fit_size(f, t, w, fs), col)


func _line(c: Control, f: Font, y: float, t: String, fs: int, col: Color) -> void:
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var x := (c.size.x - w) * 0.5
	c.draw_rect(Rect2(x - 8, y - fs * 1.05, w + 16, fs * 1.4), Color(0.03, 0.07, 0.12, 0.72))
	c.draw_string(f, Vector2(x, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


## 姿勢の球: 機首の向く方を真ん中に、空と地面、進む向き (緑の丸) とその逆 (橙の×)
func _ball(c: Control, r: Rocket, o: Vector2, rad: float) -> void:
	var bi := r.global_basis.orthonormalized().inverse()
	var up := bi * Vector3.UP
	# 地面の側を塗る: 画面の上で「上」の向きに直線で分ける
	c.draw_circle(o, rad, Color(0.16, 0.36, 0.6))
	var k := clampf(-(-up.z), -1.0, 1.0)      # 機首が真上なら -1 (空だけ)
	var n := Vector2(up.x, -up.y)
	n = n.normalized() if n.length() > 0.01 else Vector2.UP
	var pts := PackedVector2Array()
	var h := -k                                # 地平線の位置 (球の半径に対して、上が正)
	for i in 49:
		var a := TAU * i / 48.0
		var p := Vector2(cos(a), sin(a))
		if p.dot(n) <= -h + 0.0001 or absf(h) > 0.999 and h < 0.0:
			pts.append(o + p * rad)
	if pts.size() > 2:
		c.draw_colored_polygon(Geometry2D.convex_hull(pts).slice(1), Color(0.42, 0.3, 0.18))
	c.draw_arc(o, rad, 0, TAU, 48, Color(1, 1, 1, 0.6), 1.5, true)
	c.draw_line(o + Vector2(-rad * 0.35, 0), o + Vector2(-rad * 0.1, 0), AMBER, 2.0)
	c.draw_line(o + Vector2(rad * 0.1, 0), o + Vector2(rad * 0.35, 0), AMBER, 2.0)
	c.draw_circle(o, 2.0, AMBER)
	var v := r.orbit.inertial_velocity() if r.high and r.height_now > 100000.0 else r.linear_velocity
	if v.length() > 5.0:
		var d := bi * v.normalized()
		var q := o + Vector2(d.x, -d.y) * rad * 0.92
		if d.z < 0.0:
			c.draw_arc(q, 5.0, 0, TAU, 16, GREEN, 2.0, true)
		else:
			for sg in [-1.0, 1.0]:
				c.draw_line(q + Vector2(-5, -5 * sg), q + Vector2(5, 5 * sg), Color(1.0, 0.6, 0.3), 2.0)


## 軌道の形 (真横から): 地球・軌道の楕円・今の場所
func _paint_map(c: Control) -> void:
	var r := rocket()
	if r == null or _e.is_empty():
		return
	_back(c)
	var s := c.size
	var o := s * 0.5
	var ecc := float(_e.ecc)
	var rp := Orbit.R + float(_e.peri)
	var ra := Orbit.R + (float(_e.apo) if is_finite(float(_e.apo)) else 6.0 * Orbit.R)
	var k := s.x * 0.36 / maxf(ra, Orbit.R)
	c.draw_circle(o, Orbit.R * k, Color(0.12, 0.33, 0.55) if not Solar.away() else Color(0.34, 0.31, 0.28) * Color(Solar.main.tint, 1.0))
	c.draw_arc(o, Orbit.R * k, 0, TAU, 64, Color(0.5, 0.75, 1.0), 1.0, true)
	var nu0 := float(_e.nu)
	var p := rp * (1.0 + ecc)
	var pts := PackedVector2Array()
	for i in 97:
		var a := TAU * i / 96.0
		var q := 1.0 + ecc * cos(a)
		if q < 0.05:
			continue
		var d := p / q
		if d > ra * 1.05:
			continue
		pts.append(o + Vector2(cos(a), -sin(a)) * d * k)
	if pts.size() > 1:
		c.draw_polyline(pts, GREEN if float(_e.peri) > _safe() else AMBER, 1.5, true)
	c.draw_circle(o + Vector2(cos(nu0), -sin(nu0)) * r.orbit.radius() * k, 4.0, Color.WHITE)
	var f := get_theme_default_font()
	var fs := int(s.y * 0.075)
	_fit(c, f, Vector2(6, fs * 1.2), "傾き %.1f°" % float(_e.inc), s.x * 0.5, fs, DIM)
	_fit(c, f, Vector2(6, s.y - 6), "1 周 " + RocketPilot.clock(float(_e.period)), s.x - 12, fs, DIM)
