class_name RoomTab
extends VBoxContainer
## 乗り物の設定ページの「水密区画」タブ。横隔壁で区切った区画ごとに、長さ・隔壁の高さ・上の蓋を決める。
## 図か、選ぶ欄で区画を選ぶ。3D には隔壁 (水色) と蓋 (黄色) を出す (VehicleEditor が build_view を呼ぶ)。
## 設定は ShipFlooding.cfg の形で、乗り物の記録の "bulkheads" に入る。

## 値が変わった (cfg)
signal changed(cfg: Dictionary)
## 表示 (選んだ区画・隔壁) が変わった
signal shown

var panel: ModelPanel
## 今の船を返す関数
var get_ship := Callable()
var sel := 0
## 表示用の区画 (船の本物とは別。水は入らない)
var f := ShipFlooding.new()

var _view: Control
var _pick: OptionButton
var _n: SpinBox
var _wings: CheckBox
var _len: SpinBox
var _h: SpinBox
var _lid: CheckBox
var _info: Label
var _loading := false
var _ship_id := 0
var _cfg_text := ""


func _init(p: ModelPanel) -> void:
	panel = p
	add_theme_constant_override("separation", 6)
	_view = Control.new()
	_view.custom_minimum_size = Vector2(290, 110)
	_view.draw.connect(func():
		var s := _ship()
		if s:
			DamagePanel.draw_rooms(_view, f, s.design_waterline, sel))
	_view.mouse_filter = Control.MOUSE_FILTER_PASS
	_view.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			select(DamagePanel.room_at(_view, f, e.position.x)))
	add_child(_view)
	var g := GridContainer.new()
	g.columns = 2
	add_child(g)
	_n = panel._spin(g, "前後の区画の数\n(0 = 自動)", 0.0, 24.0, 1.0)
	_n.value_changed.connect(func(v):
		if not _loading:
			var c := _cfg()
			c["n"] = int(v)
			# 数を変えると位置が変わるので、長さは等分に、高さと蓋は同じ番号のものを引き継ぐ
			c.erase("cuts")
			if c.has("rooms"):
				var n := int(v) if v > 0.0 else ShipFlooding.auto_count(_ship().hull_length)
				c["rooms"] = (c["rooms"] as Array).slice(0, n)
			_put(c))
	_wings = CheckBox.new()
	_wings.text = "両舷にも縦の仕切りを入れる (軍艦など)"
	_wings.focus_mode = Control.FOCUS_NONE
	_wings.toggled.connect(func(on):
		if not _loading:
			var c := _cfg()
			c["wings"] = on
			_put(c))
	add_child(_wings)
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.custom_minimum_size = Vector2(0, 40)
	_pick.item_selected.connect(select)
	add_child(_pick)
	g = GridContainer.new()
	g.columns = 2
	add_child(g)
	_len = panel._spin(g, "区画の長さ [m]\n(隣の区画が伸び縮みする)", 0.1, 1000.0, 0.1)
	_len.value_changed.connect(func(v): if not _loading: set_length(v))
	_h = panel._spin(g, "隔壁の高さ [m]\n(船底から)", 0.1, 200.0, 0.1)
	_h.value_changed.connect(func(v): if not _loading: set_room({"h": clampf(v / _depth(), 0.02, 1.0)}))
	_lid = CheckBox.new()
	_lid.text = "上に水密の蓋 (甲板) がある"
	_lid.focus_mode = Control.FOCUS_NONE
	_lid.toggled.connect(func(on): if not _loading: set_room({"lid": on}))
	add_child(_lid)
	var row := HBoxContainer.new()
	add_child(row)
	var all := panel._button("高さと蓋を全部の区画に")
	all.pressed.connect(copy_to_all)
	row.add_child(all)
	var auto := panel._button("自動に戻す")
	auto.pressed.connect(func(): _put({}))
	row.add_child(auto)
	_info = panel._note(self, "")
	panel._note(self, "蓋が無い区画は、水が隔壁の上まで来ると隣の区画へあふれます。蓋のある区画は、水がそこで止まり、あふれません。"
		+ "蓋が甲板より低いときは、蓋の上に仕切りの無い階ができ、そこに入った水は前後へ広がります。"
		+ "隣どうしの間の隔壁は、高い方の区画に合わせます。変えると、船は修理した状態に戻ります。")


func _ship() -> Ship:
	if not get_ship.is_valid():
		return null
	var s = get_ship.call()
	return s if is_instance_valid(s) else null


func _depth() -> float:
	return maxf(f.deck_y - f._keel, 0.1)


func _cfg() -> Dictionary:
	return panel.bulkhead_cfg.duplicate(true)


func _process(_dt: float) -> void:
	if not is_visible_in_tree():
		return
	var s := _ship()
	if s == null or not s.is_node_ready():
		return
	var t := var_to_str(panel.bulkhead_cfg)
	if s.get_instance_id() != _ship_id or t != _cfg_text:
		_ship_id = s.get_instance_id()
		_cfg_text = t
		rebuild()


## 船か設定が変わったので作り直す
func rebuild() -> void:
	f.cfg = _cfg()
	f.build(_ship())
	_loading = true
	_n.value = int(f.cfg.get("n", 0))
	_wings.button_pressed = bool(f.cfg.get("wings", false))
	_pick.clear()
	for i in f.rooms.size():
		_pick.add_item("第%d区画%s" % [i + 1, " (船首)" if i == 0 else (" (船尾)" if i == f.rooms.size() - 1 else "")])
	_loading = false
	select(sel)


func select(i: int) -> void:
	if f.rooms.is_empty():
		return
	sel = clampi(i, 0, f.rooms.size() - 1)
	var r := f.rooms[sel]
	_loading = true
	_pick.select(sel)
	_len.max_value = f.rooms[-1].z1 - f.rooms[0].z0
	_len.value = r.z1 - r.z0
	_len.editable = f.rooms.size() > 1
	_h.max_value = _depth()
	_h.value = r.h - f._keel
	_lid.button_pressed = r.lid
	_loading = false
	var cap := 0.0
	for c in f.comps:
		if c.index - 1 == sel and not c.upper:
			cap += c.cap
	_info.text = "この区画に入る水: %.0f トン (船が沈むまでの余裕は全部で %.0f トン)\n船底から甲板まで %.1f m、喫水線は %.1f m" % [
		cap * 1.025, f.reserve * 1.025, r.deck - f._keel, _ship().design_waterline - f._keel]
	_view.queue_redraw()
	shown.emit()


## 選んだ区画の高さ・蓋を変える
func set_room(change: Dictionary) -> void:
	var c := _cfg()
	var list := _rooms_of(c)
	(list[sel] as Dictionary).merge(change, true)
	_put(c)


## 全部の区画の設定を c に書き出し、数も今の数に決める
func _rooms_of(c: Dictionary) -> Array:
	var n := f.rooms.size()
	var list: Array = []
	for i in n:
		list.append(ShipFlooding.room_cfg(c, i).duplicate())
	c["n"] = n
	c["rooms"] = list
	return list


## 選んだ区画の長さ [m] を変える。後ろの隔壁を動かす (一番後ろの区画では前の隔壁)
func set_length(m: float) -> void:
	var n := f.rooms.size()
	if n < 2:
		return
	var z0: float = f.rooms[0].z0
	var total: float = f.rooms[-1].z1 - z0
	var cuts: Array = []
	for i in range(1, n):
		cuts.append((f.rooms[i].z0 - z0) / total)
	var least := 0.01
	if sel < n - 1:
		var a: float = cuts[sel - 1] if sel > 0 else 0.0
		var b: float = cuts[sel + 1] if sel + 1 < n - 1 else 1.0
		cuts[sel] = clampf(a + m / total, a + least, maxf(b - least, a + least))
	else:
		var a: float = cuts[sel - 2] if sel > 1 else 0.0
		cuts[sel - 1] = clampf(1.0 - m / total, a + least, 1.0 - least)
	var c := _cfg()
	c["n"] = n
	c["cuts"] = cuts
	_put(c)


## 選んだ区画の後ろ (一番後ろの区画では前) の隔壁を動かす取っ手: 青 = 前後、緑 = 高さ
func giz_target() -> Dictionary:
	if f.rooms.size() < 2 or _ship() == null:
		return {}
	var r := f.rooms[sel]
	return {"xf": Transform3D(Basis.IDENTITY, Vector3(0.0, r.h, r.z1 if sel < f.rooms.size() - 1 else r.z0)),
		"move": Vector3i(0, 1, 1), "rotate": Vector3i.ZERO, "scale": Vector3i.ZERO, "local": false}


func giz_apply(xf: Transform3D, _scale: Vector3, save: bool) -> void:
	var r := f.rooms[sel]
	var last := sel == f.rooms.size() - 1
	var m: float = r.z1 - xf.origin.z if last else xf.origin.z - r.z0
	var h := clampf((xf.origin.y - f._keel) / _depth(), 0.02, 1.0)
	_loading = true
	_len.value = m
	_h.value = h * _depth()
	_loading = false
	if not save:
		return
	if absf(m - (r.z1 - r.z0)) > 0.02:
		set_length(m)
	if absf(xf.origin.y - r.h) > 0.02:
		set_room({"h": h})


func copy_to_all() -> void:
	if f.rooms.is_empty():
		return
	var c := _cfg()
	var list := _rooms_of(c)
	for i in list.size():
		list[i] = {"h": (f.rooms[sel].h - f._keel) / _depth(), "lid": f.rooms[sel].lid}
	_put(c)


func _put(c: Dictionary) -> void:
	if _ship() == null:
		return
	changed.emit(c)
	_cfg_text = var_to_str(panel.bulkhead_cfg)
	rebuild()


## 3D に出す隔壁 (水色) と蓋 (黄色)。選んだ区画は濃く
func build_view() -> Node3D:
	var root := Node3D.new()
	for i in f.rooms.size():
		var r := f.rooms[i]
		var hot := i == sel
		for z: float in ([r.z0, r.z1] if hot else ([r.z0] if i > 0 else [])):
			var top: float = r.h
			if not hot:
				top = minf(maxf(f.rooms[i - 1].h, r.h), minf(f.rooms[i - 1].deck, r.deck))
			_strips(root, _wall(clampf(z, f.rooms[0].z0 + 0.002 * f._len, f.rooms[-1].z1 - 0.002 * f._len), top),
				Color(0.3, 0.85, 1.0, 0.5 if hot else 0.22))
		if r.lid:
			var pts := PackedVector3Array()
			for k in 5:
				var z := lerpf(r.z0, r.z1, clampf(k / 4.0, 0.02, 0.98))
				var hb := ShipFlooding._breadth(f._section(z), r.h - 0.01)
				pts.append(Vector3(-hb, r.h, z))
				pts.append(Vector3(hb, r.h, z))
			_strips(root, pts, Color(1.0, 0.8, 0.2, 0.55 if hot else 0.3))
	return root


func _wall(z: float, top: float) -> PackedVector3Array:
	var seg := f._section(z)
	var lo := INF
	for q in seg:
		lo = minf(lo, q.y)
	var pts := PackedVector3Array()
	if top <= lo:
		return pts
	for k in 13:
		var y := lerpf(lo, top, k / 12.0)
		var hb := ShipFlooding._breadth(seg, clampf(y, lo + 0.005 * (top - lo), top - 0.005 * (top - lo)))
		pts.append(Vector3(-hb, y, z))
		pts.append(Vector3(hb, y, z))
	return pts


static func _strips(root: Node3D, pts: PackedVector3Array, col: Color) -> void:
	if pts.size() < 4:
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, arr)
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 船体の中にあるので、外板を透かして見せる
	m.no_depth_test = true
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	root.add_child(mi)
