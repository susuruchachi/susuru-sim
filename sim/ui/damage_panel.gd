class_name DamagePanel
extends PanelContainer
## 損傷・浸水の画面 (メニュー → 船 → 損傷): 船を横から見た区画の図 (水の深さと穴)、浸水量、
## ポンプと水密扉、修理。隔壁の数と舷側の区画は乗り物ごとに保存する。穴をあけて試すこともできる。

var get_ship: Callable
## 隔壁の設定を変えた (cfg)
var cfg_changed := Callable()

var _view: Control
var _info: Label
var _pump_b: Button
var _door_b: Button
var _wing_b: Button
var _num_b: Button
var _t := 0.0
const COL := Color(1.0, 0.6, 0.5)


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.88)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	add_child(vb)
	_view = Control.new()
	_view.custom_minimum_size = Vector2(540, 120)
	_view.draw.connect(_draw_ship)
	vb.add_child(_view)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 15)
	_info.custom_minimum_size = Vector2(540, 66)
	vb.add_child(_info)
	var g := _grid(vb, 2)
	_pump_b = _button(g, "", func(): _f().pumps_on = not _f().pumps_on)
	_door_b = _button(g, "", func(): _f().doors_open = not _f().doors_open)
	_num_b = _button(g, "", func():
		var f := _f()
		var n := int(f.cfg.get("n", 0))
		var steps := [0, 1, 4, 6, 8, 10, 12, 16, 20]
		_set_cfg({"n": steps[(steps.find(n) + 1) % steps.size()], "wings": bool(f.cfg.get("wings", false))}))
	_wing_b = _button(g, "", func():
		var f := _f()
		var c := f.cfg.duplicate(true)
		c["wings"] = not bool(c.get("wings", false))
		_set_cfg(c))
	var fix := _button(vb, "修理する (穴をふさいで水を抜く。沈んでいれば引き揚げる)", func(): get_ship.call().repair())
	fix.add_theme_color_override("font_color", Color(0.6, 1.0, 0.7))
	_label(vb, "穴をあけて試す")
	g = _grid(vb, 3)
	_button(g, "氷山 (右舷船首)", func(): _try("ice"), 176)
	_button(g, "衝突 (右舷中央)", func(): _try("ram"), 176)
	_button(g, "魚雷 (左舷中央)", func(): _try("torpedo"), 176)
	_label(vb, "衝突や座礁の勢いが強いと船体が裂けます。穴のあいた区画の水が隔壁の上を越えると隣の区画へ広がります。区画ごとの長さ・隔壁の高さ・蓋は「乗り物」の「水密区画」で決められます。区画の設定は、変えると一度修理した状態に戻ります。損傷そのものは「設定」の「船の損傷」で切れます。")


func _label(p: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(540, 0)
	p.add_child(l)


func _grid(p: Control, n: int) -> GridContainer:
	var g := GridContainer.new()
	g.columns = n
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	p.add_child(g)
	return g


func _button(p: Control, t: String, cb: Callable, w := 267) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(w, 44)
	b.add_theme_font_size_override("font_size", 16)
	b.clip_text = true
	b.pressed.connect(func():
		cb.call()
		_refresh())
	p.add_child(b)
	return b


func _f() -> ShipFlooding:
	return (get_ship.call() as Ship).flooding


func _set_cfg(c: Dictionary) -> void:
	cfg_changed.call(c)


func _try(kind: String) -> void:
	var s: Ship = get_ship.call()
	var l := s.hull_length
	var b := 0.5 * s.hull_beam
	var wl := s.design_waterline
	var d := s.hull_depth + wl
	match kind:
		"ice":
			# タイタニック: 右舷の前から 6 区画にわたる細い裂け目、開口は合計 1.1 m² ほど (全長 269 m)
			var a := 1.1 * pow(l / 269.0, 2.0)
			for i in 5:
				s.flooding.breach(s, Vector3(b, wl - 0.6 * d, (-0.44 + 0.06 * i) * l), a / 5.0, Vector2(0.03 * l, 0.012 * d), "gash")
		"ram":
			s.flooding.breach(s, Vector3(b, wl - 0.25 * d, 0.02 * l), 0.12 * d * d, Vector2(0.15 * d, 0.4 * d), "gash")
		"torpedo":
			s.flooding.blast(s, Vector3(-b, wl - 0.5 * d, -0.1 * l), minf(300.0, 300.0 * pow(l / 100.0, 3.0)))


func _process(delta: float) -> void:
	if not visible:
		return
	_t -= delta
	if _t <= 0.0:
		_t = 0.25
		_refresh()


func _refresh() -> void:
	var s: Ship = get_ship.call()
	if s == null:
		return
	var f := s.flooding
	if f.comps.is_empty():
		f.build(s)
	_pump_b.text = "排水ポンプ: %s (毎時 %.0f トン)" % ["動" if f.pumps_on else "停", f.pump_capacity * 3600.0 * 1.025 * (0.33 if f.engine_dead else 1.0)]
	_door_b.text = "水密扉: " + ("開いている" if f.doors_open else "閉まっている")
	var n := int(f.cfg.get("n", 0))
	_num_b.text = "横の区画: " + ("自動 (%d)" % ShipFlooding.auto_count(s.hull_length) if n == 0 else str(n)) + (" 個別に設定" if f.cfg.has("rooms") or f.cfg.has("cuts") else "")
	_wing_b.text = "舷側の区画: " + ("あり (軍艦など)" if f.cfg.get("wings", false) else "なし")
	var t := "無傷です"
	var c := Color(0.6, 1.0, 0.7)
	if f.sunk:
		t = "沈没しました"
		c = Color(1.0, 0.45, 0.4)
	elif f.active:
		var bad := f.doomed()
		var over := 0.0
		for l in f.spills():
			over += absf(l.flow)
		var spread := f.comps.any(func(k): return not k.holed and k.ratio() > 0.02)
		t = "このままでは沈みます" if bad else ("水が隔壁を乗り越えて、隣の区画へ広がっています (毎時 %s トン)" % _ton(over * 3600.0) if over > 0.0 else "水が隣の区画へ広がっています" if spread else "穴のあいた区画だけに収まっていて、浮いていられます")
		bad = bad or spread
		c = Color(1.0, 0.45, 0.4) if bad else Color(1.0, 0.9, 0.5)
	var i := s.info()
	_info.text = "%s\n浸水 %s トン (沈むまでの余裕 %s トン)  流入 毎時 %s トン\n横傾斜 %.1f°  縦傾斜 %.1f°%s" % [t, _ton(f.water_total), _ton(maxf(f.reserve - f.water_total, 0.0)),
		_ton(maxf(f.inflow, 0.0) * 3600.0), absf(i.roll_deg), absf(i.pitch_deg), "  機関停止" if f.engine_dead else ""]
	_info.add_theme_color_override("font_color", c)
	_view.queue_redraw()


static func _ton(m3: float) -> String:
	var t := m3 * 1.025
	return "%.1f" % t if t < 100.0 else "%.0f" % t


func _draw_ship() -> void:
	var s: Ship = get_ship.call()
	if s:
		draw_rooms(_view, s.flooding, s.design_waterline, -1)


## 横から見た図 (左 = 船首)。水の高さは区画の中の水の割合、赤い点が穴、黄色い太線が蓋、
## 縦の太線が隔壁 (高さまで)。sel: 選んでいる区画 (0〜、-1 = なし)。図の中の x → 船の z は room_at
static func draw_rooms(view: Control, f: ShipFlooding, wl_y: float, sel: int) -> void:
	if f.comps.is_empty():
		return
	var a := f.comps[0]
	var b := f.comps[-1]
	var lo := INF
	var hi := -INF
	for c in f.comps:
		lo = minf(lo, c.bottom)
		hi = maxf(hi, c.top)
	var w := view.size.x - 8.0
	var kx := w / (b.z1 - a.z0)
	var ky := (view.size.y - 8.0) / (hi - lo)
	var pt := func(z: float, y: float) -> Vector2: return Vector2(4.0 + (z - a.z0) * kx, 4.0 + (hi - y) * ky)
	for c in f.comps:
		# 舷側の区画があるときは、左舷・中央・右舷を上・中・下の 3 段に分けて描く
		var y0 := c.bottom
		var y1 := c.top
		if f.cfg.get("wings", false) and not c.upper:
			var h := (y1 - y0) / 3.0
			y0 += h * (1 - c.side)
			y1 = y0 + h
		var r := Rect2(pt.call(c.z0, y1), Vector2((c.z1 - c.z0) * kx, (y1 - y0) * ky))
		view.draw_rect(r, Color(0.2, 0.36, 0.46) if c.index - 1 == sel else Color(0.12, 0.2, 0.27))
		var k := c.ratio()
		if k > 0.0:
			view.draw_rect(Rect2(r.position + Vector2(0, r.size.y * (1.0 - k)), Vector2(r.size.x, r.size.y * k)), Color(0.15, 0.55, 0.95))
		view.draw_rect(r, COL if c.holed else Color(0.45, 0.57, 0.66, 0.6), false, 2.0 if c.holed else 1.0)
	for i in f.rooms.size():
		var r := f.rooms[i]
		if i > 0:
			var q := f.rooms[i - 1]
			var top := minf(maxf(q.h, r.h), minf(q.deck, r.deck))
			view.draw_line(pt.call(r.z0, lo), pt.call(r.z0, top), Color(0.85, 0.95, 1.0), 2.5)
		if r.lid:
			view.draw_line(pt.call(r.z0, r.h), pt.call(r.z1, r.h), Color(1.0, 0.85, 0.3), 3.5)
	# 隔壁を乗り越えている水: 越える向きの矢印
	for l in f.spills():
		var p: Vector2 = pt.call(l.pos.z, l.pos.y)
		var d := 11.0 * signf(l.flow)
		view.draw_polyline(PackedVector2Array([p + Vector2(-d, -5), p + Vector2(0, -8), p + Vector2(d, -2)]), Color(0.5, 0.9, 1.0), 3.0)
		view.draw_colored_polygon(PackedVector2Array([p + Vector2(d * 1.5, 3), p + Vector2(d * 0.6, 1), p + Vector2(d * 1.3, -7)]), Color(0.5, 0.9, 1.0))
	var wl: Vector2 = pt.call(a.z0, wl_y)
	view.draw_dashed_line(wl, wl + Vector2(w, 0), Color(0.5, 0.9, 1.0, 0.7), 1.0, 6.0)
	for h in f.holes:
		view.draw_circle(pt.call(h.pos.z, h.pos.y), 4.0, Color(1.0, 0.25, 0.2))


## 図の中の横の位置 x にある区画 (0〜)
static func room_at(view: Control, f: ShipFlooding, x: float) -> int:
	if f.rooms.is_empty():
		return -1
	var z := lerpf(f.rooms[0].z0, f.rooms[-1].z1, clampf((x - 4.0) / (view.size.x - 8.0), 0.0, 1.0))
	for i in f.rooms.size():
		if z <= f.rooms[i].z1:
			return i
	return f.rooms.size() - 1
