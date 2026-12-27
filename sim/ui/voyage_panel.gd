class_name VoyagePanel
extends PanelContainer
## 宇宙の「定期航路」の画面: 行き先の一覧 (ダイヤと最高点)、着いたときの成績、これまでの合計。

const COL := Color(1.0, 0.82, 0.45)
const RANKS := {"S": Color(1.0, 0.85, 0.3), "A": Color(0.5, 1.0, 0.6), "B": Color(0.5, 0.85, 1.0), "C": Color(0.85, 0.85, 0.85), "D": Color(1.0, 0.55, 0.45)}

var flight: Flight
var _head: Label
var _note: Label
var _list: VBoxContainer
var _scroll: ScrollContainer
var _stop: Button
var _total: Label


func _ready() -> void:
	add_theme_stylebox_override("panel", box(COL))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 7)
	add_child(vb)
	_head = label(vb, "定期航路", COL, 16)
	_note = label(vb, "", Color(0.85, 0.92, 1.0), 14)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size.x = 340
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(340, 300)
	vb.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_list)
	_stop = button(vb, "航海をやめる", func():
		if voyage():
			voyage().abort())
	_total = label(vb, "", Color(0.62, 0.75, 0.85), 13)
	visibility_changed.connect(refresh)


static func box(col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.9)
	sb.border_color = col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	return sb


static func label(p: Control, t: String, col: Color, fs: int) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", col)
	p.add_child(l)
	return l


static func button(p: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(f)
	p.add_child(b)
	return b


func voyage() -> SpaceVoyage:
	return flight.voyage if flight and is_instance_valid(flight.voyage) else null


func refresh() -> void:
	if not is_visible_in_tree():
		return
	var v := voyage()
	if v == null:
		visible = false
		return
	for k in _list.get_children():
		_list.remove_child(k)
		k.queue_free()
	var going := not v.trip.is_empty()
	_stop.visible = going
	_scroll.visible = not going and v.r != null
	var saved: Dictionary = SpacePorts.data().voyage
	_total.text = "" if int(saved.get("count", 0)) <= 0 else "航海 %d 回・運賃の合計 %s" % [int(saved.count), SpacePorts._comma(int(saved.income))]
	if v.r == null:
		_head.text = "定期航路"
		_note.text = "定期航路に出られるのは、重力場機関の宇宙船（宇宙巡洋艦など）だけです。"
		var got := SpacePorts.voyage_text()
		_total.text = got
	elif going:
		_head.text = "航海中: %s → %s" % [SpaceVoyage.label(v.trip.from), SpaceVoyage.label(v.trip.dest)]
		_note.text = "ダイヤどおりに、揺らさずに着くほど高い成績になります。手で操縦しても続きます。"
	else:
		_note.text = "行き先を選ぶと、乗客を乗せて自動で出発します。途中の出来事では、どうするかを選んでください。"
		_head.text = "定期航路　出発: %s・乗客 %s 名" % [SpaceVoyage.label(v.here()), SpacePorts._comma(v.passengers())]
		if not v.result.is_empty():
			_show_result(v.result)
		for key: String in v.destinations():
			var best: Dictionary = saved.get("best", {}).get("%s>%s" % [v.here(), key], {})
			var b := button(_list, "%s　%s・ダイヤ %s%s" % [SpaceVoyage.label(key), RocketHud.dist(v.distance(key)), SpaceVoyage.clock(SpaceVoyage.schedule(v.estimate(key))),
				"" if best.is_empty() else "　最高 %s %d 点" % [best.rank, int(best.score)]], func(): flight.start_voyage(key))
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			if not best.is_empty():
				b.add_theme_color_override("font_color", RANKS.get(best.rank, Color.WHITE))
		var far := PackedStringArray()      # 前のシムの、まだ無い行き先の成績
		for k: String in saved.get("best", {}):
			if SpacePorts.FAR.has(k.get_slice(">", 0)) or SpacePorts.FAR.has(k.get_slice(">", 1)):
				far.append("%s → %s　%s %d 点" % [SpacePorts.PLACES.get(k.get_slice(">", 0), "?"), SpacePorts.PLACES.get(k.get_slice(">", 1), "?"), saved.best[k].rank, int(saved.best[k].score)])
		if not far.is_empty():
			label(_list, "ほかの星系の成績（行き先はまだありません）\n" + "\n".join(far), Color(0.62, 0.75, 0.85), 13)
	_total.visible = _total.text != ""
	reset_size()
	_scroll.scroll_vertical = 0
	reset_size.call_deferred()      # 折り返した文の高さが決まってから、もう一度


func _show_result(s: Dictionary) -> void:
	var col: Color = RANKS[s.rank]
	label(_list, "到着: %s → %s" % [SpaceVoyage.label(s.from), SpaceVoyage.label(s.dest)], COL, 14)
	label(_list, "%s　%d 点%s" % [s.rank, s.score, "（この航路の最高記録）" if s.best else "（最高 %d 点）" % int(s.prev.score)], col, 20)
	var t := "定時性 %d/40　%s で到着（ダイヤ %s）" % [roundi(s.punctual), SpaceVoyage.clock(s.t), SpaceVoyage.clock(s.sched)]
	t += "\n乗り心地 %d/40\nもてなし %d/20" % [roundi(s.comfort40), roundi(s.service)]
	for e: String in s.log:
		t += "\n　" + e
	t += "\n運賃 %s（乗客 %s 名）" % [SpacePorts._comma(s.fare), SpacePorts._comma(s.pax)]
	label(_list, t, Color(0.85, 0.92, 1.0), 14)
	_list.add_child(HSeparator.new())
