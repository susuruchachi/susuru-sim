class_name PlaceTab
extends VBoxContainer
## 乗り物の設定ページの「配置」: 前のお船シミュレーターでギズモで置けたものを、ここでまとめて置く・動かす。
## 選んだ物の取っ手 (ギズモ) が 3D に出る (VehicleEditor が giz_target / giz_apply を呼ぶ)。
## 選ぶ欄: モデルそのもの (向き・高さ)、足した物 (Fittings.KINDS)、モデルの中の明かり (エリアライトの Empty)。
## モデルの中の明かりを動かすと {kind: "empty", nodes: {道筋: 元の親から見た変換 12 個}} として記録する。

## 値が変わった (save = 保存してよい区切り)
signal changed(save: bool)
## 選んだ物・目印が変わった
signal shown

const ORIG := "fit_orig"   # モデルの明かりの元の変換を覚えておく印
const MAX_ITEMS := 200

var panel: ModelPanel
var items: Array = []
var mt := Transform3D.IDENTITY
var box := AABB(Vector3(-2, -1, -6), Vector3(4, 4, 12))
## 選んでいる物: "model" / "i:番号" / "b:番号" (旗のワイヤーの下端) / "e:道筋" / "f:モデルの中の旗"
var sel := "model"

var _pick: OptionButton
var _add: MenuButton
var _del: Button
var _copy: Button
var _deck: Button
var _grid: GridContainer
var _f := {}
var _rows := {}
var _color: ColorPickerButton
var _sym: CheckBox
var _info: Label
var _loading := false
var _keys: Array[String] = []
var _empties: Array = []   # {path, node, nodes: 同じ場所に重なった Empty の道筋}
var _tris := PackedVector3Array()
var _tris_of := 0
var _model_drag := Transform3D.IDENTITY
var _flags: Array = []   # モデルの中で見つけた旗 (ModelFlags.find)
var _flag_box: VBoxContainer
var _flag_use: Button
var _flag_img: Button
var _flag_flip: CheckBox
var _tap: Button
## 3D を押して旗を選んでいるところか (VehicleEditor が見る)
var picking := false


func _init(p: ModelPanel) -> void:
	panel = p
	add_theme_constant_override("separation", 6)
	var row := HBoxContainer.new()
	add_child(row)
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.clip_text = true
	_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick.custom_minimum_size = Vector2(0, 40)
	_pick.item_selected.connect(func(i): select(_keys[i]))
	row.add_child(_pick)
	_add = MenuButton.new()
	_add.text = "＋ 追加"
	_add.flat = false
	_add.focus_mode = Control.FOCUS_NONE
	_add.custom_minimum_size = Vector2(84, 40)
	_add.about_to_popup.connect(_fill_menu)
	_add.get_popup().id_pressed.connect(func(i):
		if i == 1000:
			add_nav_set()
		else:
			add(Fittings.KINDS.keys()[i]))
	row.add_child(_add)
	row = HBoxContainer.new()
	add_child(row)
	_copy = panel._button("複製")
	_copy.pressed.connect(_duplicate)
	row.add_child(_copy)
	_deck = panel._button("真下の甲板に載せる")
	_deck.pressed.connect(drop_to_deck)
	row.add_child(_deck)
	_del = panel._button("削除")
	_del.pressed.connect(remove)
	row.add_child(_del)

	_grid = panel._grid(self)
	for d in [["fwd", "前後 [m]\n(+ = 船首側)", -3000.0, 3000.0, 0.05], ["side", "左右 [m]\n(+ = 右舷)", -500.0, 500.0, 0.05],
			["y", "高さ [m]\n(喫水線から)", -100.0, 500.0, 0.05], ["yaw", "向き [度]\n(0 = 船首、+ = 右)", -180.0, 180.0, 1.0],
			["pitch", "上下の向き [度]\n(+ = 上)", -90.0, 90.0, 1.0], ["a", "幅 [m]", 0.05, 200.0, 0.05], ["b", "長さ [m]", 0.05, 200.0, 0.05],
			["nx", "ふたの数 (横)", 1.0, Silos.MAX_SIDE, 1.0], ["ny", "ふたの数 (縦)", 1.0, Silos.MAX_SIDE, 1.0], ["size", "大きさ [倍]\n(1 = 実物の大きさ)", 0.1, 20.0, 0.05], ["w", "明るさ [W]", 0.0, 100000.0, 5.0], ["angle", "光の広がり [度]", 5.0, 85.0, 1.0]]:
		var at := _grid.get_child_count()
		var s: SpinBox = panel._spin(_grid, d[1], d[2], d[3], d[4])
		s.value_changed.connect(func(_v): _edited())
		_f[d[0]] = s
		_rows[d[0]] = [_grid.get_child(at), s]
	var l := Label.new()
	l.text = "色"
	l.add_theme_font_size_override("font_size", 14)
	_grid.add_child(l)
	_color = ColorPickerButton.new()
	_color.focus_mode = Control.FOCUS_NONE
	_color.custom_minimum_size = Vector2(120, 36)
	_color.edit_alpha = false
	_color.color_changed.connect(func(_c): _edited(false))
	_color.popup_closed.connect(func(): _edited())
	_grid.add_child(_color)
	_rows["color"] = [l, _color]
	_sym = CheckBox.new()
	_sym.text = "反対の舷にも同じ物を付ける"
	_sym.focus_mode = Control.FOCUS_NONE
	_sym.toggled.connect(func(_on): _edited())
	add_child(_sym)
	_flag_box = VBoxContainer.new()
	add_child(_flag_box)
	_flag_img = panel._button("画像の旗にする…")
	_flag_img.pressed.connect(func(): pick_flag_image(int(sel.substr(2))))
	if OS.has_feature("web"):
		_flag_img.button_down.connect(panel._open_file_web_armed)
	_flag_box.add_child(_flag_img)
	_flag_use = panel._button("")
	_flag_use.pressed.connect(_flag_button)
	_flag_box.add_child(_flag_use)
	_flag_flip = CheckBox.new()
	_flag_flip.text = "画像の左右を逆にする (左端がワイヤー側)"
	_flag_flip.focus_mode = Control.FOCUS_NONE
	_flag_flip.toggled.connect(func(on):
		if not _loading and not current().is_empty():
			current()["flip"] = on
			_done(true))
	_flag_box.add_child(_flag_flip)
	_info = panel._note(self, "")
	_tap = panel._button("モデルの中の旗を、3D を押して選ぶ")
	_tap.toggle_mode = true
	_tap.toggled.connect(func(on):
		picking = on
		_tap.text = "3D の旗を押してください (もう一度押すとやめる)" if on else "モデルの中の旗を、3D を押して選ぶ")
	add_child(_tap)
	panel._note(self, "3D の下の「移動」「回転」「大きさ」で取っ手を切り替え、矢印や輪を引いて動かします。"
		+ "舵・スクリューの部品があるモデルは、3D の下の欄で回す軸も直せます。煙突・視点・砲・水密隔壁は、それぞれのページで動かせます。")
	_refresh()


# ---- 記録とのやりとり ----

func set_items(list: Array) -> void:
	items = list.duplicate(true)
	_find_empties()
	_put_empties()
	if not _keys_now().has(sel):
		sel = "model"
	_refresh()
	shown.emit()


## モデルの置き方が決まった (大きさ・向き・喫水が変わった)
func set_transform(xf: Transform3D, b: AABB) -> void:
	mt = xf
	box = b
	_model_drag = Transform3D.IDENTITY
	_find_empties()
	_refresh()
	shown.emit()


## 計算した船の諸元に、決めた重心・スクリュー・舵の位置を入れる
func apply_to_spec(s: HullSpec) -> void:
	var p := Fittings.places(items, s.model_transform)
	s.cg_offset = Vector2.ZERO
	if p.has("cg"):
		var c: Vector3 = p.cg
		# 大きくずらしすぎると浮かべたとたんに転覆するので、幅の 10%・長さの 8% まで
		s.cg_offset = Vector2(clampf(c.x, -0.1 * s.beam, 0.1 * s.beam),
			clampf(c.z - s.center_of_buoyancy.z, -0.08 * s.length, 0.08 * s.length))
	s.center_of_mass = Vector3(s.cg_offset.x, s.center_of_mass.y, s.center_of_buoyancy.z + s.cg_offset.y)


# ---- モデルの中の明かり ----

func _find_empties() -> void:
	_empties.clear()
	_flags = ModelFlags.find(panel.model, mt) if panel.model and panel.spec else []
	if panel.model == null:
		return
	for n: Node3D in VehicleLights.find_lamps(panel.model):
		var path := String(panel.model.get_path_to(n))
		var o := ShipAppendages.rel_xf(n, panel.model).origin
		var tol := 0.1 / maxf(mt.basis.get_scale().x, 1.0e-6)
		var dup := false
		for e: Dictionary in _empties:
			if ShipAppendages.rel_xf(e.node, panel.model).origin.distance_to(o) < tol:
				e.nodes.append(path)
				dup = true
				break
		if not dup:
			_empties.append({"path": path, "node": n, "nodes": [path]})


## 記録した変換をモデルの明かりに入れる (記録に無い物は元の変換に戻す)
func _put_empties() -> void:
	var want := {}
	for it: Dictionary in items:
		if it.get("kind") == "empty":
			want.merge(it.get("nodes", {}))
	for e: Dictionary in _empties:
		for path: String in e.nodes:
			var n := panel.model.get_node_or_null(path) as Node3D
			if n == null:
				continue
			if want.has(path):
				if not n.has_meta(ORIG):
					n.set_meta(ORIG, n.transform)
				n.transform = _xf_of(want[path])
			elif n.has_meta(ORIG):
				n.transform = n.get_meta(ORIG)
				n.remove_meta(ORIG)


static func _xf_of(a: Array) -> Transform3D:
	return Transform3D(Vector3(a[0], a[1], a[2]), Vector3(a[3], a[4], a[5]), Vector3(a[6], a[7], a[8]), Vector3(a[9], a[10], a[11]))


static func _xf_arr(t: Transform3D) -> Array:
	return Fittings.arr(t.basis.x) + Fittings.arr(t.basis.y) + Fittings.arr(t.basis.z) + Fittings.arr(t.origin)


func _empty() -> Dictionary:
	for e: Dictionary in _empties:
		if sel == "e:" + String(e.path):
			return e
	return {}


## モデルの明かりを船の座標の変換 xf (大きさ込み) に置く
func _move_empty(e: Dictionary, xf: Transform3D) -> void:
	var rec := {}
	for it: Dictionary in items:
		if it.get("kind") == "empty" and it.get("nodes", {}).has(e.path):
			rec = it
	if rec.is_empty():
		rec = {"kind": "empty", "nodes": {}}
		items.append(rec)
	var delta := xf * (mt * ShipAppendages.rel_xf(e.node, panel.model)).affine_inverse()
	for path: String in e.nodes:
		var n := panel.model.get_node_or_null(path) as Node3D
		if n == null:
			continue
		if not n.has_meta(ORIG):
			n.set_meta(ORIG, n.transform)
		var now := delta * mt * ShipAppendages.rel_xf(n, panel.model)
		var up := mt * (ShipAppendages.rel_xf(n.get_parent(), panel.model) if n.get_parent() != panel.model else Transform3D.IDENTITY)
		n.transform = up.affine_inverse() * now
		rec.nodes[path] = _xf_arr(n.transform)


# ---- 選ぶ・足す・消す ----

func current() -> Dictionary:
	if not sel.begins_with("i:") and not sel.begins_with("b:"):
		return {}
	var i := int(sel.substr(2))
	return items[i] if i < items.size() else {}


## 今の取っ手の場所 (旗のワイヤーは、選んでいる端)
func _pose(it: Dictionary) -> Transform3D:
	var xf := Fittings.pose(it, mt)
	if sel.begins_with("b:"):
		xf.origin = mt * Fittings.v3(it.get("pos2"))
	return xf


func _put(it: Dictionary, xf: Transform3D) -> void:
	if sel.begins_with("b:"):
		it["pos2"] = Fittings.arr(mt.affine_inverse() * xf.origin)
	else:
		Fittings.set_pose(it, xf, mt)


func select(key: String) -> void:
	sel = key
	_refresh()
	shown.emit()


func _keys_now() -> Array[String]:
	var out: Array[String] = ["model"]
	for i in items.size():
		if Fittings.KINDS.has(items[i].get("kind")):
			out.append("i:%d" % i)
			if items[i].kind == "halyard":
				out.append("b:%d" % i)
		elif items[i].get("kind") == "mflag" and items[i].has("box"):
			out.append("i:%d" % i)
	for e in _empties:
		out.append("e:" + String(e.path))
	for f in _flags:
		out.append("f:" + String(f.id))
	return out


func _fill_menu() -> void:
	var m := _add.get_popup()
	m.clear()
	m.add_item("航海灯を標準の位置に一式", 1000)
	var i := 0
	for k: String in Fittings.KINDS:
		if k in ["nav_side", "lamp", "bitt", "silo", "halyard", "horn", "prop", "rf", "cg"]:
			m.add_separator()
		if _usable(k):
			m.add_item(Fittings.KINDS[k].name, i)
			if Fittings.KINDS[k].get("one", false) and not Fittings.find(items, k).is_empty():
				m.set_item_disabled(m.item_count - 1, true)
		i += 1


## スクリュー・舵の部品があるモデルでは、その場所を使うので出さない
func _usable(k: String) -> bool:
	var s := panel.spec
	return s == null or not ((k == "prop" and s.prop_from_model) or (k == "rudder" and s.rudder_from_model))


## 決めていないときの場所 (船の座標)
func auto_pos(k: String) -> Vector3:
	var s := panel.spec
	if s == null:
		return Vector3.ZERO
	var L := s.length_overall
	var F := s.freeboard
	match k:
		"nav_side": return Vector3(0.5 * s.beam, F + 2.0, -0.15 * L)
		"nav_mast": return Vector3(0.0, maxf(box.end.y, F + 3.0), -0.25 * L)
		"nav_stern": return Vector3(0.0, F + 1.0, 0.48 * L)
		"lamp": return Vector3(0.3 * s.beam, F + 2.4, 0.0)
		"flood": return Vector3(0.3 * s.beam, F + 1.0, -0.05 * L)
		"panel": return Vector3(0.0, F + 3.0, 0.0)
		"bitt", "bollard", "cleat": return Vector3(0.38 * s.beam, F, -0.35 * L)
		"silo": return Vector3(0.0, F, -0.25 * L)
		"horn": return Vector3(0.0, F + 0.1 * L, 0.0)
		"engine": return Vector3(0.0, 0.0, 0.12 * s.length)
		"prop": return s.prop_center if s.prop_from_model else Vector3(0.0, -0.55 * s.draft, 0.46 * s.length)
		"rudder": return s.rudder_center if s.rudder_from_model else Vector3(0.0, -0.55 * s.draft, 0.495 * s.length)
		"thr_bow": return Vector3(0.0, -0.55 * s.draft, -0.4 * s.length)
		"thr_stern": return Vector3(0.0, -0.55 * s.draft, 0.4 * s.length)
		"rf", "scope": return Vector3(0.0, box.end.y, -0.1 * L)
		"cg": return s.center_of_mass
	return Vector3.ZERO


func add(k: String, at := Vector3.INF) -> void:
	if panel.spec == null:
		_info.text = "先に 3D モデルを開いてください。"
		return
	if items.size() >= MAX_ITEMS or (Fittings.KINDS[k].get("one", false) and not Fittings.find(items, k).is_empty()):
		return
	var it := {"kind": k}
	if Fittings.KINDS[k].get("sym", false):
		it["sym"] = true
	match k:
		"lamp": it["w"] = 100.0
		"flood": it.merge({"w": 80.0, "angle": 35.0})
		"panel": it.merge({"w": 200.0, "a": 1.0, "b": 2.0})
		"bitt", "bollard", "cleat": it["size"] = 1.0
		"silo": it.merge({"a": 0.7, "nx": 4, "ny": 2, "sym": false}, true)
		"halyard":
			it["size"] = 1.0
			var l := auto_halyard()
			if at.is_finite():
				l[1] += at - l[0]
				l[0] = at
			at = l[0]
			it["pos2"] = Fittings.arr(mt.affine_inverse() * l[1])
	var b := Basis.IDENTITY
	if k == "flood":
		b = Basis(Vector3.RIGHT, deg_to_rad(45.0))
	elif k in Fittings.MOOR:
		b = Basis(Vector3.UP, PI / 2.0)   # 柱を前後に並べる
	Fittings.set_pose(it, Transform3D(b, at if at.is_finite() else auto_pos(k)), mt)
	items.append(it)
	sel = "i:%d" % (items.size() - 1)
	if k in Fittings.MOOR or k in ["lamp", "flood", "panel", "silo"]:
		var y := deck_below(Fittings.pose(it, mt).origin + Vector3(0, 0.5 * box.size.y, 0))
		if not is_nan(y):
			var xf := Fittings.pose(it, mt)
			xf.origin.y = y + (0.0 if k in Fittings.MOOR or k == "silo" else 2.2)
			Fittings.set_pose(it, xf, mt)
	_done(true)


## 旗のワイヤーの初めの場所。2 本目からは反対の舷、その次は後ろへずらす
func auto_halyard() -> Array:
	var l := FlagRig.auto_line(panel.model, mt, panel.spec.beam, panel.spec.freeboard)
	var n := items.filter(func(it): return it.get("kind") == "halyard").size()
	for i in 2:
		l[i] = Vector3(l[i].x * (1.0 if n % 2 == 0 else -1.0), l[i].y, l[i].z + float(n / 2) * 0.03 * box.size.z)
	return l


## 信号旗用のワイヤーを決めていないときに使う場所 (画像の旗のワイヤーと重ならないように)
func auto_wire() -> Array:
	return auto_halyard() if panel.spec and panel.model else []


## 画像を選んで、i 本目 (items の番号) のワイヤーの旗にする。i < 0 なら新しいワイヤーに。done(text) = 結果の説明
func pick_flag_image(i: int, done := Callable()) -> void:
	panel.pick_image(func(bytes: PackedByteArray, fname: String):
		var img := FlagImage.decode(bytes)
		var s := FlagImage.pack(img) if img else ""
		var t := ""
		if s == "":
			t = "画像を読めませんでした。PNG・JPG・WebP の画像を選んでください。"
		elif panel.spec == null:
			t = "先に 3D モデルを開いてください。"
		else:
			var keep := sel
			if i < 0:
				add("halyard")
				i = items.size() - 1
				if done.is_valid():
					sel = keep
			if i < items.size() and items[i].get("kind") == "halyard":
				items[i].merge({"img": s, "up": true, "name": fname.get_basename().left(24)}, true)
				t = "「%s」を旗にしました。" % items[i].name
				_done(true)
		if done.is_valid():
			done.call(t)
		else:
			_info.text = t)


func _flag_button() -> void:
	var it := current()
	if sel.begins_with("f:"):
		var r := _flag_rec(sel.substr(2))
		r["turn"] = (int(r.get("turn", 0)) + 1) % 4
	elif it.get("kind") == "mflag":
		it["turn"] = (int(it.get("turn", 0)) + 1) % 4
	elif it.has("img"):
		for k in ["img", "up", "name", "flip"]:
			it.erase(k)
	else:
		return
	_done(true)


## モデルの中で見つけた旗についての記録 (無ければ作る)
func _flag_rec(id: String, make := true) -> Dictionary:
	for it: Dictionary in items:
		if it.get("kind") == "mflag" and it.get("id") == id:
			return it
	var r := {"kind": "mflag", "id": id}
	if make:
		items.append(r)
	return r


## 3D を押した (o・d = 船の座標の線)。押した所の旗をなびくようにする
func tap(o: Vector3, d: Vector3) -> void:
	_tap.button_pressed = false
	var r := ModelFlags.pick(panel.model, mt, o, d, panel.spec.length_overall)
	if r.has("error"):
		_info.text = r.error
		return
	items.append(r.item)
	sel = "i:%d" % (items.size() - 1)
	_done(true)


## 海上衝突予防法のとおりに一式。50 m 以上の船はマスト灯が 2 つ (後ろが高い)
func add_nav_set() -> void:
	if panel.spec == null:
		_info.text = "先に 3D モデルを開いてください。"
		return
	items = items.filter(func(it): return not String(it.get("kind")).begins_with("nav_"))
	var L := panel.spec.length_overall
	var y := panel.spec.freeboard + clampf(0.09 * L, 4.0, 22.0)
	for d in [["nav_mast", Vector3(0, y, -0.3 * L)], ["nav_mast", Vector3(0, y + 5.0, 0.2 * L)], ["nav_stern", Vector3.INF], ["nav_side", Vector3.INF]]:
		if d[1].z > 0.0 and d[0] == "nav_mast" and L <= 50.0:
			continue
		var it := {"kind": d[0]}
		Fittings.set_pose(it, Transform3D(Basis.IDENTITY, d[1] if d[1].is_finite() else auto_pos(d[0])), mt)
		items.append(it)
	sel = "i:%d" % (items.size() - 1)
	_done(true)


func _duplicate() -> void:
	var it := current()
	if it.is_empty() or not Fittings.KINDS.has(it.kind) or Fittings.KINDS[it.kind].get("one", false) or items.size() >= MAX_ITEMS:
		return
	var c := it.duplicate(true)
	var xf := Fittings.pose(c, mt)
	xf.origin.z += 0.03 * box.size.z
	Fittings.set_pose(c, xf, mt)
	if c.has("pos2"):
		c["pos2"] = Fittings.arr(mt.affine_inverse() * (mt * Fittings.v3(c.pos2) + Vector3(0, 0, 0.03 * box.size.z)))
	items.append(c)
	sel = "i:%d" % (items.size() - 1)
	_done(true)


## 足した物は消す (1 つだけの物は自動の位置に戻る)。モデルの明かりは元に戻す
func remove() -> void:
	if sel.begins_with("e:"):
		var path := sel.substr(2)
		items = items.filter(func(it): return not (it.get("kind") == "empty" and it.get("nodes", {}).has(path)))
		_put_empties()
	elif sel.begins_with("f:"):
		var r := _flag_rec(sel.substr(2))
		r["off"] = not r.get("off", false)
	elif current().is_empty():
		return
	else:
		items.remove_at(int(sel.substr(2)))
		sel = "model"
	_done(true)


func _done(save: bool) -> void:
	_refresh()
	shown.emit()
	changed.emit(save)


## 船の座標の点 p の真下 (p より少し上から) の面の高さ。無ければ NAN
func deck_below(p: Vector3) -> float:
	if panel.model == null:
		return NAN
	if _tris_of != panel.model.get_instance_id():
		_tris_of = panel.model.get_instance_id()
		_tris = ModelLoader.collect_triangles(panel.model)
	var inv := mt.affine_inverse()
	var o := inv * p
	var d := (inv.basis * Vector3.DOWN).normalized()
	var best := INF
	for i in range(0, _tris.size() - 2, 3):
		var h = Geometry3D.ray_intersects_triangle(o, d, _tris[i], _tris[i + 1], _tris[i + 2])
		if h != null:
			best = minf(best, o.distance_squared_to(h))
	return NAN if is_inf(best) else p.y - sqrt(best) * mt.basis.get_scale().x


func drop_to_deck() -> void:
	var it := current()
	if it.is_empty():
		return
	var xf := _pose(it)
	var y := deck_below(xf.origin + Vector3(0, 0.3, 0))
	if is_nan(y):
		_info.text = "真下に甲板が見つかりませんでした。"
		return
	xf.origin.y = y
	_put(it, xf)
	_done(true)


# ---- ギズモ ----

## 取っ手の置き場所と、使える軸: {xf, move, rotate, scale, local}。無ければ空
func giz_target() -> Dictionary:
	if panel.spec == null or panel.model == null:
		return {}
	if sel == "model":
		return {"xf": Transform3D.IDENTITY, "move": Vector3i(0, 1, 0), "rotate": Vector3i.ONE, "scale": Vector3i.ZERO, "local": false}
	var e := _empty()
	if not e.is_empty():
		var t := mt * ShipAppendages.rel_xf(e.node, panel.model)
		return {"xf": Transform3D(t.basis.orthonormalized(), t.origin), "move": Vector3i.ONE, "rotate": Vector3i.ONE, "scale": Vector3i.ONE, "local": false}
	var it := current()
	if it.is_empty() or not Fittings.KINDS.has(it.kind):
		return {}
	var k: Dictionary = Fittings.KINDS[it.kind]
	var xf := _pose(it)
	if it.kind == "cg":
		xf.origin = panel.spec.center_of_mass
	return {"xf": xf, "move": Vector3i.ONE, "rotate": k.rot, "scale": k.get("scale", Vector3i.ZERO), "local": false}


var _start := {}
var _start_e := Transform3D.IDENTITY


## ギズモを引いた。xf = 今の取っ手、f = 大きさの倍率 (引き始めから)。save = 離した
func giz_apply(xf: Transform3D, f: Vector3, save: bool) -> void:
	if sel == "model":
		_model_drag = Transform3D(xf.basis.orthonormalized(), xf.origin)
		shown.emit()
		if save:
			var d := _model_drag
			if d.is_equal_approx(Transform3D.IDENTITY):
				return
			panel.turn_model(d.basis, d.origin.y)
		return
	var e := _empty()
	if not e.is_empty():
		if _start.is_empty():
			_start = {"e": true}
			_start_e = mt * ShipAppendages.rel_xf(e.node, panel.model)
		var s := _start_e.basis.get_scale()
		_move_empty(e, Transform3D(xf.basis.orthonormalized() * Basis.from_scale(s * f), xf.origin))
	else:
		var it := current()
		if it.is_empty():
			return
		if _start.is_empty():
			_start = it.duplicate(true)
		_put(it, xf)
		if it.has("size"):
			it["size"] = clampf(float(_start.get("size", 1.0)) * f.x * f.y * f.z, 0.1, 20.0)
		if it.has("a"):
			it["a"] = clampf(float(_start.get("a", 1.0)) * f.x, 0.05, 200.0)
			if it.has("b"):
				it["b"] = clampf(float(_start.get("b", 1.0)) * f.z, 0.05, 200.0)
		if it.kind == "cg":
			_cg_moved(xf.origin, save)
	if save:
		_start = {}
	_done(save)


## 重心: 左右・前後は船を傾ける。高さは「重心の高さ KG」と同じ値
func _cg_moved(p: Vector3, save: bool) -> void:
	var s := panel.spec
	apply_to_spec(s)
	if save:
		panel.set_kg(p.y + s.draft)
	else:
		s.center_of_mass.y = p.y


## 3D の目印を作る (設定の画面用)
func build_view() -> Node3D:
	var root := Node3D.new()
	if panel.spec == null:
		return root
	var r := maxf(0.0035 * panel.spec.length_overall, 0.06)
	var cur := current()
	for it: Dictionary in items:
		var K: Dictionary = Fittings.KINDS.get(it.get("kind"), {})
		if K.is_empty():
			continue
		var hot := is_same(it, cur)
		for xf in Fittings.poses(it, mt):
			var p: Vector3 = xf.origin if it.kind != "cg" else panel.spec.center_of_mass
			var c: Color = K.col
			if it.kind == "nav_side" and p.x < 0.0:
				c = Color(1.0, 0.25, 0.2)
			if it.kind == "halyard":
				_wire(root, it, r, hot)
				continue
			if it.kind in Fittings.MOOR:
				root.add_child(Fittings.moor_mesh(it.kind, xf, float(it.get("size", 1.0)), Fittings.color(it)))
			if it.kind == "silo":
				root.add_child(Fittings.silo(it, xf))
				_beam(root, it, xf, 10.0 * r)
			if it.kind == "panel":
				var m := PlaneMesh.new()
				m.size = Vector2(it.a, it.b)
				root.add_child(_mark(m, xf, Color(Fittings.color(it), 0.7)))
			if it.kind in ["panel", "flood"]:
				_beam(root, it, xf, 10.0 * r)
			var s := SphereMesh.new()
			s.radius = r * (1.5 if hot else 1.0)
			s.height = 2.0 * s.radius
			s.radial_segments = 12
			s.rings = 6
			root.add_child(_mark(s, Transform3D(Basis.IDENTITY, p), Color(c, 0.95 if hot else 0.7)))
	if items.any(func(i): return i.get("kind") == "halyard"):
		# 旗は、ここでも前からの風になびかせて見せる。信号旗のワイヤーには見本の旗を揚げる
		var rig := FlagRig.new()
		rig.get_wind = PREVIEW_WIND
		root.add_child(rig)
		rig.setup(items, mt, panel.spec.length_overall)
		rig.set_code("UW1", true)
	for e: Dictionary in _empties:
		var bm := BoxMesh.new()
		var hot := sel == "e:" + String(e.path)
		root.add_child(_mark(bm, mt * ShipAppendages.rel_xf(e.node, panel.model), Color(1.0, 0.85, 0.35, 0.6 if hot else 0.25)))
	return root


## 設定の画面に出ているモデルの写し (VehicleEditor が入れる)。モデルの中の旗は、こちらの面を抜いて作る
var shown_model: Node3D
var PREVIEW_WIND := func() -> Vector3: return Vector3(1.5, 0, 7.0)


## 設定の画面で、モデルの中の旗をなびかせて見せる (on = 「配置」のページ)。旗の設定が変わったときだけ作り直す
func show_model_flags(on: bool) -> void:
	if shown_model == null or not is_instance_valid(shown_model):
		return
	var key := ""
	if on and panel.spec:
		key = var_to_str(items.filter(func(i): return i.get("kind") == "mflag")) + str(mt)
	if shown_model.get_meta("flag_key", "") == key:
		return
	shown_model.set_meta("flag_key", key)
	var old = shown_model.get_meta("flag_rig") if shown_model.has_meta("flag_rig") else null
	if old and is_instance_valid(old):
		old.queue_free()
		shown_model.remove_meta("flag_rig")
	ModelFlags.restore(shown_model)
	if key == "":
		return
	var rig := FlagRig.new()
	rig.get_wind = PREVIEW_WIND
	shown_model.get_parent().add_child(rig)
	rig.setup(items.filter(func(i): return i.get("kind") == "mflag"), mt, panel.spec.length_overall, Callable(), shown_model)
	shown_model.set_meta("flag_rig", rig)


## 旗のワイヤーの目印: 両端の玉と、間の線
func _wire(root: Node3D, it: Dictionary, r: float, hot: bool) -> void:
	var a := mt * Fittings.v3(it.pos)
	var b := mt * Fittings.v3(it.get("pos2"))
	var col: Color = Fittings.KINDS.halyard.col
	for p in [a, b]:
		var on: bool = hot and (sel.begins_with("b:") == (p == b))
		var s := SphereMesh.new()
		s.radius = r * (1.3 if on else 0.8)
		s.height = 2.0 * s.radius
		s.radial_segments = 12
		s.rings = 6
		root.add_child(_mark(s, Transform3D(Basis.IDENTITY, p), Color(col, 0.95 if on else 0.6)))
	if a.distance_to(b) > 0.01:
		var c := CylinderMesh.new()
		c.top_radius = r * 0.15
		c.bottom_radius = r * 0.15
		c.height = a.distance_to(b)
		c.radial_segments = 6
		root.add_child(_mark(c, Transform3D(Basis(Quaternion(Vector3.UP, (a - b).normalized())), (a + b) * 0.5), Color(col, 0.8 if hot else 0.4)))


## モデルそのものを引いている間の、仮の置き方
func model_drag() -> Transform3D:
	return _model_drag


## 光の向き: 投光器は -Z、エリアライトは -Y へ照らす
func _beam(root: Node3D, it: Dictionary, xf: Transform3D, len: float) -> void:
	var c := CylinderMesh.new()
	c.bottom_radius = 0.0
	c.height = len
	c.top_radius = len * tan(deg_to_rad(minf(float(it.get("angle", 20.0)), 60.0)))
	c.radial_segments = 16
	c.rings = 1
	var b := Basis(Vector3.RIGHT, -PI / 2.0) if it.kind == "flood" else Basis.IDENTITY if it.kind == "silo" else Basis(Vector3.RIGHT, PI)
	root.add_child(_mark(c, xf * Transform3D(b, b.y * len * 0.5), Color(1.0, 0.85, 0.4, 0.18)))


static func _mark(m: Mesh, xf: Transform3D, c: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.transform = xf
	var mat := StandardMaterial3D.new()
	mat.albedo_color = c
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mi.material_override = mat
	return mi


# ---- 欄 ----

func _edited(save := true) -> void:
	var it := current()
	if _loading or it.is_empty() or not Fittings.KINDS.has(it.kind):
		return
	var xf := Transform3D(Fittings.pose(it, mt).basis, Vector3(_f.side.value, _f.y.value, -_f.fwd.value))
	if it.kind == "flood":
		xf.basis = Basis(Vector3.UP, -deg_to_rad(_f.yaw.value)) * Basis(Vector3.RIGHT, deg_to_rad(_f.pitch.value))
	elif it.kind == "silo":
		var was := Silos.angles(xf.basis.y)
		if absf(was.x - _f.yaw.value) > 0.51 or absf(was.y - _f.pitch.value) > 0.51:      # 数字を変えていなければ、輪で回した並びの向きを残す
			xf.basis = Silos.aim(_f.yaw.value, _f.pitch.value)
	elif it.kind in Fittings.MOOR:
		xf.basis = Basis(Vector3.UP, -deg_to_rad(_f.yaw.value))
	_put(it, xf)
	for k in ["a", "b", "nx", "ny", "size", "w", "angle"]:
		if it.has(k):
			it[k] = _f[k].value
	if it.kind in Fittings.LIGHTS or it.kind in Fittings.MOOR or it.kind == "silo":
		it["color"] = _color.color.to_html(false)
	if it.has("sym"):
		it["sym"] = _sym.button_pressed
	if it.kind == "cg":
		_cg_moved(xf.origin, save)
	_done(save)


func _refresh() -> void:
	_loading = true
	_pick.clear()
	_keys = _keys_now()
	var count := {}
	for key in _keys:
		if key == "model":
			_pick.add_item("モデルの向き・高さ")
		elif key.begins_with("e:"):
			var path := key.substr(2)
			var edited := items.any(func(it): return it.get("kind") == "empty" and it.get("nodes", {}).has(path))
			_pick.add_item("モデルの明かり: %s%s" % [path.get_file(), " (直した)" if edited else ""])
		elif key.begins_with("f:"):
			var f: Dictionary = _flags[_flags.find_custom(func(x): return x.id == key.substr(2))]
			_pick.add_item("モデルの旗: %s%s" % [f.name, " (動かさない)" if _flag_rec(f.id, false).get("off", false) else ""])
		else:
			var it: Dictionary = items[int(key.substr(2))]
			if it.kind == "mflag":
				count["mflag"] = count.get("mflag", 0) + 1
				_pick.add_item("選んだ旗 %d" % count.mflag)
				continue
			var K: Dictionary = Fittings.KINDS[it.kind]
			if it.kind == "halyard":
				count["halyard"] = count.get("halyard", 0) + int(key.begins_with("i:"))
				_pick.add_item("旗のワイヤー %d %s%s" % [count.halyard, "上端" if key.begins_with("i:") else "下端", " (%s)" % it.name if it.has("img") else ""])
				continue
			count[it.kind] = count.get(it.kind, 0) + 1
			_pick.add_item(K.name if K.get("one", false) else "%s %d" % [K.name, count[it.kind]])
	_pick.select(maxi(_keys.find(sel), 0))
	var it := current()
	var k := String(it.get("kind", ""))
	var K: Dictionary = Fittings.KINDS.get(k, {})
	_grid.visible = not K.is_empty()
	var mf := k == "mflag" or sel.begins_with("f:")
	_flag_box.visible = mf or k == "halyard"
	_flag_img.visible = k == "halyard"
	_flag_img.text = "画像を選び直す…" if it.has("img") else "画像の旗にする…"
	_flag_use.visible = mf or it.has("img")
	_flag_use.text = "竿側の辺を変える (90°ずつ)" if mf else "信号旗用に戻す"
	_flag_flip.visible = it.has("img")
	_flag_flip.set_pressed_no_signal(it.get("flip", false))
	_deck.visible = k == "halyard" or k in Fittings.MOOR or k in Fittings.LIGHTS or k == "silo"
	_copy.visible = not K.is_empty() and not K.get("one", false)
	_del.visible = sel != "model"
	if sel.begins_with("f:"):
		_del.text = "なびかせる" if _flag_rec(sel.substr(2), false).get("off", false) else "動かさない (元の形のまま)"
	else:
		_del.text = "元に戻す" if sel.begins_with("e:") else ("自動の位置に戻す" if K.get("one", false) and not k.begins_with("nav_") else "削除")
	_sym.visible = it.has("sym")
	_sym.set_pressed_no_signal(it.get("sym", false))
	for r in _rows:
		var on: bool = r in ["fwd", "side", "y"] or it.has(r) or (r == "yaw" and (k in ["flood", "silo"] or k in Fittings.MOOR)) \
			or (r == "pitch" and k in ["flood", "silo"]) or (r == "color" and (k in Fittings.LIGHTS or k in Fittings.MOOR or k == "silo"))
		for c: Control in _rows[r]:
			c.visible = on
	if not K.is_empty():
		var xf := _pose(it)
		if k == "cg" and panel.spec:
			xf.origin = panel.spec.center_of_mass
		_f.fwd.set_value_no_signal(-xf.origin.z)
		_f.side.set_value_no_signal(xf.origin.x)
		_f.y.set_value_no_signal(xf.origin.y)
		var d := -xf.basis.z
		_f.yaw.set_value_no_signal(rad_to_deg(atan2(d.x, -d.z)))
		_f.pitch.set_value_no_signal(rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
		if k == "silo":
			var t := Silos.angles(xf.basis.y)
			_f.yaw.set_value_no_signal(t.x)
			_f.pitch.set_value_no_signal(t.y)
		for n in ["a", "b", "nx", "ny", "size", "w", "angle"]:
			if it.has(n):
				_f[n].set_value_no_signal(float(it[n]))
		_color.color = Fittings.color(it)
	_info.text = _about(k)
	_loading = false


func _about(k: String) -> String:
	if sel == "model":
		return "緑の矢印でモデルを上げ下げすると喫水が変わり、輪で傾きを直せます。90°ずつ回す・前後反転は「モデル」のページにあります。"
	if sel.begins_with("f:"):
		return "名前で見つけた、モデルの中の旗です。風になびきます。竿に付いている辺が違うときは、上のボタンで直せます。"
	if sel.begins_with("e:"):
		return "モデルに入っている明かり (Empty) です。動かす・回す・大きさを変えることができます。"
	match k:
		"nav_side", "nav_mast", "nav_stern": return "夜になると点きます。見える向きの範囲も決まりどおりです。"
		"lamp": return "夜になると点き、まわりの甲板や壁を照らします。"
		"flood": return "三角の向きへ照らします。輪で向きを変えられます。"
		"panel": return "面の下へ照らします。「大きさ」で幅と長さを変えられます。"
		"bitt", "bollard", "cleat": return "岸壁への係留索と、タグボートに引いてもらう索を、いちばん近い金物から取ります。"
		"silo": return "ふたが並んだ見た目だけの部品です (撃つことはできません)。上下の向きが 90° なら真上、0° なら真横に開く形になります。幅は、ふた 1 枚の幅です。"
		"mflag": return "モデルに入っていた旗を、風になびかせます。竿に付いている辺が違うときは、上のボタンで直せます。"
		"halyard": return "旗を揚げるワイヤーです。上の欄で「上端」「下端」を選んで、それぞれ動かします。信号旗は、メニューの「旗」で意味を選んで揚げます。" \
			+ "画像の旗にすると、その旗だけを揚げます (透明な所は旗の形として抜けます)。"
		"horn": return "汽笛がここから聞こえます (離れると小さく、横にあればその向きから)。"
		"engine": return "機関の音がここから聞こえます。"
		"prop": return "推力がここに働きます。モデルにスクリューの部品があるときは、その場所を使います。"
		"rudder": return "舵の力がここに働きます。モデルに舵の部品があるときは、その場所を使います。"
		"thr_bow", "thr_stern": return "スラスターを付けるかどうかと出力は「推進・舵」のページで決めます。"
		"rf": return "砲で狙うときの目の位置です。"
		"scope": return "潜水艦の潜望鏡を下げたときの頭の位置です。"
		"cg":
			var s := panel.spec
			if s == null:
				return ""
			var t := "GM %.2f m。" % s.gm
			if absf(s.cg_offset.x) > 0.001 and s.gm > 0.0:
				t += "左右のずれで約 %.1f° 傾いて浮きます。" % rad_to_deg(atan(absf(s.cg_offset.x) / s.gm))
			return t + "前後へずらすと、その側が沈みます (左右は幅の 10%、前後は長さの 8% まで)。"
	return ""
