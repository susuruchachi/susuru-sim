class_name WeaponPanel
extends PanelContainer
## 「兵装」の画面 (舵輪の左の「兵装」ボタン): 砲の照準・自動射撃・使う砲と、艦載機の発艦・攻撃・着艦。

signal aim_toggled
signal follow_pressed

const COL := Color(1.0, 0.6, 0.5)

var guns: NavalGuns
var air: AirGroup
var _gun_box: VBoxContainer
var _air_box: VBoxContainer
var _gun_text: Label
var _air_text: Label
var _aim: Button
var _auto: Button
var _groups: GridContainer
var _follow: Button
var _t := 0.0


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.86)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	add_child(vb)
	_gun_box = _box(vb, "砲")
	_gun_text = _label(_gun_box)
	var g := _grid(_gun_box)
	_aim = _button(g, "照準", func(): aim_toggled.emit())
	_button(g, "目標を捉える", func(): guns.lock_next())
	_button(g, "撃て", func(): guns.fire())
	_auto = _button(g, "", func():
		guns.auto_fire = not guns.auto_fire
		if guns.auto_fire and guns.lock == null:
			guns.lock_next()
		refresh())
	_groups = _grid(_gun_box)
	_air_box = _box(vb, "艦載機")
	_air_text = _label(_air_box)
	g = _grid(_air_box)
	_button(g, "1 機発艦", func(): air.launch(1))
	_button(g, "4 機発艦", func(): air.launch(4))
	_button(g, "目標を攻撃", func():
		if guns.lock == null:
			guns.lock_next()
			guns.aiming = guns.aiming and guns.has_guns()
		if guns.lock:
			air.attack(guns.lock))
	_button(g, "全機着艦", func(): air.recall())
	_follow = _button(g, "機を追って見る", func(): follow_pressed.emit())
	guns.changed.connect(refresh)
	air.changed.connect(refresh)
	refresh()


func _box(parent: Control, title: String) -> VBoxContainer:
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", 6)
	parent.add_child(b)
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", COL)
	b.add_child(l)
	return b


func _label(parent: Control) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", 14)
	parent.add_child(l)
	return l


func _grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	parent.add_child(g)
	return g


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(180, 42)
	b.add_theme_font_size_override("font_size", 15)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0 or not is_visible_in_tree():
		return
	_t = 0.25
	_texts()


func _texts() -> void:
	var by := {}
	for m in guns.rig.mounts:
		var k := "%s %d mm" % [m.group, int(m.cal)]
		if not by.has(k):
			by[k] = [0, 0, m]
		by[k][0] += 1
		by[k][1] += (m.muzzles as PackedVector3Array).size()
	var lines := PackedStringArray()
	for k: String in by:
		lines.append("%s: %d 基 %d 門  射程 %.1f km" % [k, by[k][0], by[k][1], Ballistics.max_range(by[k][2].table) / 1000.0])
	_gun_text.text = "\n".join(lines)
	var armed := air.planes.filter(func(p): return p.bombs > 0).size()
	_air_text.text = "艦上 %d 機　飛行中 %d 機（爆弾あり %d 機）" % [air.on_deck(), air.flying(), armed]


func refresh() -> void:
	_gun_box.visible = guns.has_guns()
	_air_box.visible = air.total > 0 or air.flying() > 0
	_aim.text = "照準やめ" if guns.aiming else "照準"
	_auto.text = "自動射撃: " + ("入" if guns.auto_fire else "切")
	_follow.disabled = air.planes.is_empty()
	for c in _groups.get_children():
		c.queue_free()
	var seen := {}
	for m in guns.rig.mounts:
		seen[m.group] = true
	if seen.size() > 1:
		for k: String in seen:
			_button(_groups, "%s: %s" % [k, "入" if guns.groups.get(k, false) else "切"], func():
				guns.groups[k] = not guns.groups.get(k, false)
				refresh())
	_texts()
