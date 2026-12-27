class_name ArmsPanel
extends PanelContainer
## 宇宙船の「兵装」の画面: 砲のグループ (手で撃つ / 自動)、演習の難しさと開始、傷んだ区画と応急修理。

const COL := Color(1.0, 0.6, 0.5)

var flight: Flight
var _text: Label
var _groups: GridContainer
var _level: OptionButton
var _play: Button
var _parts: Label
var _man: OptionButton
var _auto_fix: CheckBox
var _fix: Button
var _guns: Array[Control] = []
var _t := 0.0


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.88)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 7)
	add_child(vb)
	_guns.append(_label(vb, "砲", COL))
	_text = _label(vb, "")
	_guns.append(_text)
	_groups = GridContainer.new()
	_groups.columns = 2
	vb.add_child(_groups)
	_guns.append(_groups)
	_label(vb, "演習（敵と撃ち合います）", COL)
	var row := HBoxContainer.new()
	vb.add_child(row)
	_level = OptionButton.new()
	_level.focus_mode = Control.FOCUS_NONE
	_level.custom_minimum_size = Vector2(130, 42)
	for k: String in SpaceFoes.LEVELS:
		_level.add_item(SpaceFoes.LEVELS[k].label)
	_level.select(1)
	row.add_child(_level)
	_play = _button(row, "", func():
		var a := arms()
		if a.practice:
			a.stop_practice()
		else:
			a.start_practice(SpaceFoes.LEVELS.keys()[_level.selected])
			if a.has_guns() and not a.aiming:
				flight.toggle_arms()
		refresh())
	row = HBoxContainer.new()
	vb.add_child(row)
	_guns.append(row)
	_label(row, "自動操艦")
	_man = OptionButton.new()
	_man.focus_mode = Control.FOCUS_NONE
	_man.custom_minimum_size = Vector2(170, 42)
	for k: String in SpaceArms.MANEUVERS:
		_man.add_item(SpaceArms.MANEUVERS[k])
	_man.item_selected.connect(func(i):
		if arms():
			arms().set_maneuver(SpaceArms.MANEUVERS.keys()[i])
			refresh())
	row.add_child(_man)
	_label(vb, "被弾と応急修理", COL)
	_parts = _label(vb, "")
	row = HBoxContainer.new()
	vb.add_child(row)
	_auto_fix = CheckBox.new()
	_auto_fix.text = "自動で修理"
	_auto_fix.focus_mode = Control.FOCUS_NONE
	_auto_fix.button_pressed = true
	_auto_fix.toggled.connect(func(on):
		if arms():
			arms().auto_repair = on)
	row.add_child(_auto_fix)
	_fix = _button(row, "今すぐ修理を始める", func(): arms().repair_all())
	visibility_changed.connect(refresh)


func arms() -> SpaceArms:
	return flight.arms if flight and is_instance_valid(flight.arms) else null


func _label(p: Control, t: String, col := Color(0.85, 0.92, 1.0)) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", col)
	p.add_child(l)
	return l


func _button(p: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(170, 42)
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(func():
		if arms():
			f.call())
	p.add_child(b)
	return b


func refresh() -> void:
	var a := arms()
	if not is_visible_in_tree() or a == null:
		return
	for c in _guns:
		c.visible = a.has_guns()
	for c in _groups.get_children():
		_groups.remove_child(c)
		c.queue_free()
	for g: Dictionary in a.groups:
		if not a.rig.mounts.any(func(m): return is_same(m.g, g)):
			continue
		_label(_groups, g.name)
		var laser: bool = a.rig.mounts.any(func(m): return is_same(m.g, g) and m.laser)
		var modes := [[0, "手で撃つ"], [100, "自動"]]
		if laser:
			modes = [[0, "手で撃つ"], [25, "自動（充電 25%）"], [50, "自動（充電 50%）"], [100, "自動（充電 最大）"]]
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		o.custom_minimum_size = Vector2(190, 38)
		for i in modes.size():
			o.add_item(modes[i][1])
			if g.mode >= modes[i][0]:
				o.select(i)
		o.item_selected.connect(func(i): g.mode = modes[i][0])
		_groups.add_child(o)
	_auto_fix.set_pressed_no_signal(a.auto_repair)
	_texts()


func _process(dt: float) -> void:
	_t -= dt
	if _t <= 0.0 and is_visible_in_tree():
		_t = 0.25
		_texts()


func _texts() -> void:
	var a := arms()
	if a == null:
		visible = false
		return
	var by := {}
	for m in a.rig.mounts:
		var k := "%s %d mm" % [SpaceArms.TYPES[m.c.type][0], int(m.cal)]
		var v: Array = by.get(k, [0, 0, m.reach])
		by[k] = [v[0] + 1, v[1] + m.load.size(), v[2]]
	var t := PackedStringArray()
	for k: String in by:
		t.append("%s: %d 基 %d 門  射程 %s" % [k, by[k][0], by[k][1], RocketHud.dist(by[k][2])])
	_text.text = "\n".join(t)
	_play.text = "演習をやめる" if a.practice else "演習を始める"
	_level.disabled = a.practice
	_man.disabled = not a.practice
	_man.select(SpaceArms.MANEUVERS.keys().find(a.maneuver))
	t = PackedStringArray(["船体の耐久 %d%%" % ceili(100.0 * a.hp / a.hp_max)])
	var guns := 0
	for p in a.parts:
		if p.hp >= p.max - 1.0e-6:
			continue
		if p.kind == "turret":
			guns += 1
			continue
		t.append("%s  働き %d%%%s" % [p.label, floori(100.0 * p.hp / p.max), "  修理中" if p.fix >= 0.0 else ""])
	if guns > 0:
		t.append("傷んだ砲塔 %d 基" % guns)
	_parts.text = "\n".join(t)
	_fix.visible = not a.auto_repair
	reset_size()
