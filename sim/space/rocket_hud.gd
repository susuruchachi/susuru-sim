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
var _dial: SpaceConsole
var _lines: Control
var _marks: ArmsMarks
var _card: VoyageCard
## 小さい星図・3D レーダー (地上のレーダーと同じ所に、宇宙にいる間だけ)
var map: StarMap
var _btns := {}
var _t := 0.0
var _e := {}
var _et := 0.0
var _scale := 1.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func make(plain: Callable) -> void:
	_marks = ArmsMarks.new(flight)
	add_child(_marks)
	_card = VoyageCard.new(flight)
	_dial = SpaceConsole.new()
	add_child(_dial)
	_lines = _canvas(_paint_lines)
	map = StarMap.new(flight, true)
	map.visible = false
	map.opened.connect(func(): flight.main.star_map.open())
	add_child(map)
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
		SpaceConsole.skin(b)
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
	var w := minf(right - left, 440.0 * c)
	var y := s.y - 14.0 * c
	if tall or w < 230.0 * c:
		w = minf(s.x - 20.0, 440.0 * c)
		left = 0.0
		right = s.x
		y = box.position.y - 8.0
	var h := w * SpaceConsole.HIGH / SpaceConsole.WIDE
	_dial.size = Vector2(w, h)
	_dial.position = Vector2((left + right - w) * 0.5, y - h)
	_lines.size = _dial.size
	_lines.position = _dial.position
	_t = 0.0


func _process(dt: float) -> void:
	var r := rocket()
	if not visible or r == null:
		return
	_show_map(r)
	_t -= dt
	_et -= dt
	if _t > 0.0:
		return
	_t = 1.0 / 30.0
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
	_fill(r)
	_lines.queue_redraw()


## 計器のボタン: 星図 → 3D レーダー → なし。宇宙にいなければ false
func cycle_map() -> bool:
	var r := rocket()
	if r == null or not is_visible_in_tree() or not r.in_space:
		return false
	map.mode = (map.mode + 1) % 3
	return true


func _show_map(r: Rocket) -> void:
	var hud: Node = flight.main.hud
	map.visible = r.in_space and map.mode != StarMap.Mode.OFF
	var nav: Control = hud.nav
	map.position = nav.position
	map.size = Vector2.ONE * minf(nav.size.x, nav.size.y)
	_marks.left = map.position.x + map.size.x + 8.0 if map.visible else 0.0
	_marks.low = map.position.y + map.size.y - 4.0 if map.visible else 0.0
	hud.name_nav(["星図", "3D レーダー", "なし"][map.mode] if r.in_space else "")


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


## 計器盤に今の値を入れる
func _fill(r: Rocket) -> void:
	var d := _dial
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
	d.set_text("l0h", head)
	d.set_text("l0", speed)
	d.set_text("l1h", "上下")
	d.set_text("l1", "%+d m/s" % roundi(r.linear_velocity.y))
	var deep: bool = r is GravityShip and r.dive
	d.set_text("r0h", "深さ" if deep else "高さ")
	d.set_text("r0", "%d m" % roundi(maxf(-r.global_position.y - r.boundary(), 0.0)) if deep else dist(r.height_now if r.height_now > 5000.0 or r.agl > 1.0e8 or r.ghost else r.agl))
	d.set_text("r1h", "加速")
	d.set_text("r1", "%.1f G" % r.accel_g)
	if not _e.is_empty() and (r.height_now > 40000.0 or Solar.away() and r.agl > 3000.0 and r.agl < 1.0e8) and not (r is GravityShip and r.lit):
		d.set_text("r2", "遠地点 " + dist(_e.apo), LINE)
		d.set_text("r3", "近地点 " + dist(_e.peri), GREEN if float(_e.peri) > _safe() else AMBER)
	elif Rocket.density(r.height_now) < PlaneFx.NO_AIR:
		d.set_text("r2", "空気なし", DIM)
		d.set_text("r3", "")
	else:
		d.set_text("r2", "マッハ %.1f" % (r.airspeed / Rocket.sound(r.height_now)), LINE)
		d.set_text("r3", "風圧 %d kPa" % roundi(r.q_dyn / 1000.0), LINE)
	d.set_text("l2", "T%s" % ("−" if r.met < 0.0 else "+" + RocketPilot.clock(r.met)))
	if r.heat > 300.0:
		d.set_text("l3", "表面 %d ℃" % roundi(r.heat), AMBER if r.heat < 1500.0 else RED)
	else:
		d.set_text("l3", "")
	# ---- 段と燃料 ----
	var fuel := -1.0
	var col := GREEN
	var t := r.now().name
	if r.rs.endless:
		t += "　出力 %d%%" % roundi(r.spool * 100.0)
	elif r.now().prop > 0.0:
		fuel = r.prop / r.now().prop
		col = GREEN.lerp(RED, 1.0 - clampf(fuel * 4.0, 0.0, 1.0))
		t += "　燃料 %d%%%s" % [ceili(fuel * 100.0), "・%d 時間" % floori(r.prop / r.now().flow() / 3600.0) if r.now().isp > 1.0e5 else ""]
	elif r.now().capsule:
		t += "　" + ["パラシュート 待機", "減速用パラシュート", "主パラシュート"][r.chute]
	d.set_text("b", t)
	# ---- 球 ----
	var v := r.orbit.inertial_velocity() if r.high and r.height_now > 100000.0 else r.linear_velocity
	var dirs := {}
	if v.length() > 5.0:
		dirs = {"fore": v, "aft": -v}
	var pl := r.autopilot
	if r.high and (pl is GravityPilot or pl is TripPilot) and pl.trip and pl.trip != Solar.main:
		var p := Solar.ship(r.orbit)
		var b: Solar.Body = pl.trip
		Solar.refresh(b)
		dirs.goal = Solar.world_from_j2000(r.orbit) * Vector3(b.x - p[0], b.y - p[1], b.z - p[2]).normalized()
	if is_instance_valid(flight.arms) and flight.arms.aiming and flight.arms.alive(flight.arms.lock):
		dirs.foe = flight.arms.lock.p
	d.aim(r.global_basis.orthonormalized().inverse(), dirs, r.spool, fuel, col, clampf(r.height_now / (Orbit.R * 6.0) - 0.5, 0.0, 1.0))
	d.redraw()


## 計器盤の上に重ねる文 (自動操縦・いる所・航海)
func _paint_lines(c: Control) -> void:
	var r := rocket()
	if r == null:
		return
	var f := get_theme_default_font()
	var fs := int(c.size.y * 0.075)
	var line := ""
	var kn := Vector2(r.linear_velocity.x, r.linear_velocity.z).length() * 1.94384
	if r.standing:
		line = "打ち上げ: 尾部に注水して、機体を立てています"
	elif r.autopilot:
		line = r.autopilot.status()
	elif r is GravityShip and r.inner:
		line = "内空航行  船速 %s・圧縮比 ×%d・実効 %s" % [GravityShip.ikn(r.ship_v), roundi(r.compress_ratio), _fast(r.eff)]
	elif r is GravityShip and not r.lit:
		line = "重力場を止めています（重力だけで動きます）"
	elif r.clamped:
		line = "「自動で軌道へ」か「点火」で打ち上げ"
	elif r is GravityShip and r.dive and not r.on_ground:
		line = "潜航中  深さ %d m  %d ノット" % [roundi(maxf(-r.global_position.y - r.boundary(), 0.0)), roundi(kn)]
	elif r.landed() or r.splashed:
		line = "海に浮かんでいます  %d ノット" % roundi(kn) if r.splashed else "海底に降りています" if r is GravityShip and r.dive else "着陸しています"
		if r is GravityShip and r.splashed and r.afloat:
			line += "（▼ 下降で潜る）"
	if line != "":
		_line(c, f, -fs * 0.5, line, fs, GREEN)
	if Solar.away():
		_line(c, f, -fs * 2.3, _where(r), fs, LINE)
	var v := flight.voyage
	if v and not v.trip.is_empty():
		var late: float = v.trip.t - v.trip.sched
		_line(c, f, -fs * 4.1, "航海 %sへ　%s ／ ダイヤ %s　乗り心地 %d%s" % [SpaceVoyage.label(v.trip.dest), SpaceVoyage.clock(v.trip.t), SpaceVoyage.clock(v.trip.sched), roundi(v.trip.comfort),
			"　足止め %d 秒" % ceili(v.trip.hold) if v.trip.hold > 0.0 else ""], fs, LINE if late <= 0.0 else AMBER)
	if r.wrecked:
		_line(c, f, -fs * 5.9, "機体が壊れました", int(fs * 1.3), RED)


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


func _line(c: Control, f: Font, y: float, t: String, fs: int, col: Color) -> void:
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var x := (c.size.x - w) * 0.5
	var sb := SpaceConsole.glass(0.7)
	sb.set_corner_radius_all(5)
	c.draw_style_box(sb, Rect2(x - 9, y - fs * 1.1, w + 18, fs * 1.5))
	c.draw_string(f, Vector2(x, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
