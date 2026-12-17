class_name FunnelTab
extends VBoxContainer
## 乗り物の設定ページの「煙突」タブ。煙突を好きな数だけ置き、付け根・高さ・太さ・傾き・煙の種類を決める。
## 位置と傾きは設定画面の 3D のギズモ (VehicleEditor) でも動かせる。値は船の座標で見せる
## (前後 + = 船首側, 左右 + = 右舷, 高さ = 喫水線から)。記録にはモデルの座標で入れる (FunnelSmoke)。

## 値が変わった (save = 保存してよい区切り。ギズモを引いている途中は false)
signal changed(save: bool)
## 選んでいる煙突が変わった
signal selected(i: int)

var panel: ModelPanel
var funnels: Array = []
var sel := 0
var mt := Transform3D.IDENTITY
## モデルの大きさ (船の座標の AABB)。新しい煙突の置き場所の目安
var model_box := AABB(Vector3(-2, -1, -6), Vector3(4, 4, 12))

var _pick: OptionButton
var _del: Button
var _fields := {}
var _type: OptionButton
var _draw: CheckBox
var _grid: GridContainer
var _loading := false


func _init(p: ModelPanel) -> void:
	panel = p
	add_theme_constant_override("separation", 6)
	var row := HBoxContainer.new()
	add_child(row)
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick.custom_minimum_size = Vector2(0, 40)
	_pick.item_selected.connect(func(i): select(i))
	row.add_child(_pick)
	var add := panel._button("＋ 追加")
	add.size_flags_horizontal = Control.SIZE_SHRINK_END
	add.pressed.connect(_add)
	row.add_child(add)
	_del = panel._button("削除")
	_del.size_flags_horizontal = Control.SIZE_SHRINK_END
	_del.pressed.connect(_remove)
	row.add_child(_del)

	_grid = GridContainer.new()
	_grid.columns = 2
	add_child(_grid)
	for d in [["fwd", "付け根 前後 [m]\n(+ = 船首側)", -3000.0, 3000.0, 0.05],
			["side", "付け根 左右 [m]\n(+ = 右舷)", -500.0, 500.0, 0.05],
			["y", "付け根の高さ [m]\n(喫水線から)", -100.0, 500.0, 0.05],
			["height", "煙突の高さ [m]", 0.1, 300.0, 0.05],
			["diameter", "煙突の太さ (直径) [m]", 0.05, 50.0, 0.05],
			["rake", "前後の傾き [度]\n(+ = 上が船尾へ)", -60.0, 60.0, 0.5],
			["list", "左右の傾き [度]\n(+ = 上が右舷へ)", -60.0, 60.0, 0.5]]:
		var s: SpinBox = panel._spin(_grid, d[1], d[2], d[3], d[4])
		s.value_changed.connect(func(_v): _edited())
		_fields[d[0]] = s
	var l := Label.new()
	l.text = "煙の種類"
	l.add_theme_font_size_override("font_size", 14)
	_grid.add_child(l)
	_type = OptionButton.new()
	_type.focus_mode = Control.FOCUS_NONE
	_type.custom_minimum_size = Vector2(120, 36)
	for k in FunnelSmoke.TYPE_KEYS:
		_type.add_item(FunnelSmoke.TYPES[k]["name"])
	_type.item_selected.connect(func(_i): _edited())
	_grid.add_child(_type)
	for d in [["amount", "煙の量 [倍]", 0.0, 5.0, 0.05], ["density", "煙の濃さ [倍]", 0.0, 3.0, 0.05],
			["exit", "出る勢い [m/s]", 0.0, 40.0, 0.5]]:
		var s: SpinBox = panel._spin(_grid, d[1], d[2], d[3], d[4])
		s.value_changed.connect(func(_v): _edited())
		_fields[d[0]] = s
	_draw = CheckBox.new()
	_draw.text = "煙突の筒を描く (モデルに煙突が無いとき)"
	_draw.focus_mode = Control.FOCUS_NONE
	_draw.toggled.connect(func(_on): _edited())
	add_child(_draw)
	panel._note(self, "右の 3D でもギズモで動かせます: 赤・緑・青の矢印を引くと位置、オレンジの輪で前後の傾き、"
		+ "水色の輪で左右の傾き、黄色の玉で高さ。煙は風と船の速さで流れ、機関を上げるほど多く出ます。"
		+ "モデルの煙突の口に合わせて置くと、そこから煙が出ます。")
	_refresh()


## 記録の煙突を入れる (mt = モデルを船の座標に置く変換)
func set_funnels(list: Array, xf: Transform3D) -> void:
	funnels = list.duplicate(true)
	mt = xf
	sel = clampi(sel, 0, maxi(funnels.size() - 1, 0))
	_refresh()


## モデルの置き方が変わった (大きさ・前後反転)
func set_transform(xf: Transform3D, box: AABB) -> void:
	mt = xf
	model_box = box
	_refresh()


func current() -> Dictionary:
	return funnels[sel] if sel < funnels.size() else {}


func select(i: int) -> void:
	sel = clampi(i, 0, maxi(funnels.size() - 1, 0))
	_refresh()
	selected.emit(sel)


## ギズモで動かした (付け根は船の座標)
func set_pose(base: Vector3, rake: float, list: float, height: float, save: bool) -> void:
	var f := current()
	if f.is_empty():
		return
	FunnelSmoke.set_base_ship(f, base, mt)
	f["rake"] = clampf(rake, -60.0, 60.0)
	f["list"] = clampf(list, -60.0, 60.0)
	f["height"] = clampf(height, 0.1, 300.0)
	_refresh()
	changed.emit(save)


func _add() -> void:
	var f := FunnelSmoke.new_funnel()
	var b := model_box
	var L := maxf(b.size.z, 1.0)
	var top := b.end.y
	var z := b.get_center().z - 0.05 * L
	if not funnels.is_empty():
		z = FunnelSmoke.base_ship(funnels[-1], mt).z + 0.12 * L  # 前の煙突の後ろ
		f = funnels[-1].duplicate(true)
	f["height"] = f.get("height", 10.0) if funnels.size() > 0 else maxf(0.35 * top, 0.04 * L)
	f["diameter"] = f.get("diameter", 3.0) if funnels.size() > 0 else clampf(0.025 * L, 0.2, 12.0)
	FunnelSmoke.set_base_ship(f, Vector3(0.0, maxf(top - f["height"], 0.3 * top), z), mt)
	funnels.append(f)
	select(funnels.size() - 1)
	changed.emit(true)


func _remove() -> void:
	if funnels.is_empty():
		return
	funnels.remove_at(sel)
	select(sel)
	changed.emit(true)


func _edited() -> void:
	if _loading:
		return
	var f := current()
	if f.is_empty():
		return
	FunnelSmoke.set_base_ship(f, Vector3(_fields["side"].value, _fields["y"].value, -_fields["fwd"].value), mt)
	for k in ["height", "diameter", "rake", "list", "amount", "density", "exit"]:
		f[k] = _fields[k].value
	f["type"] = FunnelSmoke.TYPE_KEYS[_type.selected]
	f["draw"] = _draw.button_pressed
	changed.emit(true)


func _refresh() -> void:
	_loading = true
	_pick.clear()
	for i in funnels.size():
		_pick.add_item("煙突 %d" % (i + 1))
	if funnels.is_empty():
		_pick.add_item("煙突はまだありません")
		_pick.disabled = true
	else:
		_pick.disabled = false
		_pick.select(sel)
	_del.disabled = funnels.is_empty()
	_grid.visible = not funnels.is_empty()
	_draw.visible = not funnels.is_empty()
	var f := current()
	if not f.is_empty():
		var b := FunnelSmoke.base_ship(f, mt)
		_fields["fwd"].set_value_no_signal(-b.z)
		_fields["side"].set_value_no_signal(b.x)
		_fields["y"].set_value_no_signal(b.y)
		for k in ["height", "diameter", "rake", "list", "amount", "density", "exit"]:
			_fields[k].set_value_no_signal(float(f.get(k, FunnelSmoke.new_funnel()[k])))
		_type.select(maxi(FunnelSmoke.TYPE_KEYS.find(String(f.get("type", "coal"))), 0))
		_draw.set_pressed_no_signal(bool(f.get("draw", false)))
	_loading = false
