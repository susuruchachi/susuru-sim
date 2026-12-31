class_name WeaponTab
extends VBoxContainer
## 乗り物の設定ページの「砲・艦載機」タブ。見つけた砲塔ごとの口径・装填・回れる範囲と、砲の追加、艦載機の数と機種。
## cfg (記録の "weapons"): {mounts: {砲塔の名前: {cal, reload, left, right, elev, group}}, extra: [{pos (モデルの座標), yaw, cal, n}], air: {n, type}}

signal changed(cfg: Dictionary)
## 選んでいる砲が変わった
signal picked

const GROUPS := ["主砲", "副砲", "高角砲", "機銃"]

var panel: ModelPanel
var cfg := {}
var mt := Transform3D.IDENTITY
var _mounts: Array = []    # 船に付いた砲塔 (NavalGuns)
var _pick: OptionButton
var _del: Button
var _grid: GridContainer
var _own: Array[Control] = []   # 足した砲だけの欄
var _f := {}
var _group: OptionButton
var _note: Label
var _air_n: SpinBox
var _air_type: OptionButton
var _loading := false


func _init(p: ModelPanel) -> void:
	panel = p
	add_theme_constant_override("separation", 6)
	_note = panel._note(self, "")
	var row := HBoxContainer.new()
	add_child(row)
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.custom_minimum_size = Vector2(0, 40)
	_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick.clip_text = true
	_pick.item_selected.connect(func(_i): _refresh())
	row.add_child(_pick)
	var add := panel._button("＋ 砲を足す")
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
	for d in [["fwd", "前後 [m]\n(+ = 船首側)", -3000.0, 3000.0, 0.1], ["side", "左右 [m]\n(+ = 右舷)", -500.0, 500.0, 0.1],
			["y", "高さ [m]\n(喫水線から)", -100.0, 500.0, 0.1], ["yaw", "元の向き [度]\n(0 = 船首、+ = 右)", -180.0, 180.0, 1.0], ["n", "砲身の数", 1.0, 4.0, 1.0]]:
		var a := _grid.get_child_count()
		_f[d[0]] = panel._spin(_grid, d[1], d[2], d[3], d[4])
		for i in range(a, _grid.get_child_count()):
			_own.append(_grid.get_child(i))
	for d in [["cal", "口径 [mm]\n(0 = 自動)", 0.0, 1000.0, 1.0], ["reload", "装填の時間 [秒]\n(0 = 自動)", 0.0, 300.0, 0.5],
			["left", "左へ回れる角 [度]", 0.0, 180.0, 1.0], ["right", "右へ回れる角 [度]", 0.0, 180.0, 1.0], ["elev", "仰角の上限 [度]", 5.0, 90.0, 1.0]]:
		_f[d[0]] = panel._spin(_grid, d[1], d[2], d[3], d[4])
	for k in _f:
		(_f[k] as SpinBox).value_changed.connect(func(_v): _edited())
	_group = _option(_grid, "まとまり", GROUPS)
	var ag := GridContainer.new()
	ag.columns = 2
	add_child(ag)
	_air_n = panel._spin(ag, "艦載機の数\n(-1 = 自動、0 = なし)", -1.0, 100.0, 1.0)
	_air_n.value = -1.0
	_air_n.value_changed.connect(func(_v): _air_edited())
	var names: Array = ["自動 (零戦・艦爆・艦攻)"]
	for k: String in AirGroup.TYPES:
		names.append(AirGroup.TYPES[k]["name"])
	_air_type = _option(ag, "艦載機の種類", names)
	panel._note(self, "砲は部品の名前で見つけます (宇宙船シミュレーターと同じ):\n"
		+ "・「砲塔」を含む部品 → 旋回します (その部品の Y 軸まわり)\n"
		+ "・砲塔の中の「1番砲」など「〜砲」で終わる部品・ボーン → 仰角が変わります (Y 軸が砲身の向き)\n"
		+ "・「測距儀」「射撃レーダー」「方位盤」 → 狙う方へ回り、照準の視点になります\n"
		+ "・親の名前に「36cm」「127mm」などがあれば口径になります。英語の turret や「JGM049_356mm45…」も見つけます。\n"
		+ "見つからないモデルは「砲を足す」で位置を決めると、そこから撃てます。\n"
		+ "平らな飛行甲板があれば空母とみなします。「艦載機」という名前の部品があれば、その形の機が飛びます。")
	_refresh()


func _option(g: GridContainer, label: String, items: Array) -> OptionButton:
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 14)
	g.add_child(l)
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size = Vector2(120, 36)
	for i in items:
		o.add_item(i)
	o.item_selected.connect(func(_i): _air_edited() if o == _air_type else _edited())
	g.add_child(o)
	return o


func set_cfg(c: Dictionary) -> void:
	cfg = c.duplicate(true)
	_refresh()


## 船に付いた砲を画面に出す
func show_ship(g: NavalGuns, air: AirGroup, xf: Transform3D) -> void:
	_mounts = g.rig.mounts.duplicate()
	# 口径の大きい順
	_mounts.sort_custom(func(a, b): return a.key.naturalnocasecmp_to(b.key) < 0 if a.cal == b.cal else a.cal > b.cal)
	mt = xf
	var n := _mounts.filter(func(m): return not m.get("virtual", false)).size()
	var t := "モデルから砲塔 %d 基・射撃指揮装置 %d 個を見つけました。" % [n, g.rig.directors.size()] if n > 0 else "名前で見つかる砲塔はありませんでした。"
	if air.total > 0:
		t += "\n艦載機 %d 機" % air.total + ("（飛行甲板 長さ %.0f m・高さ %.1f m）" % [float(air.deck.z1) - float(air.deck.z0), float(air.deck.y)])
	_note.text = t
	var keep := _pick.selected
	_pick.clear()
	for m in _mounts:
		_pick.add_item("%s（%d mm × %d）" % [m.key, int(m.cal), (m.muzzles as PackedVector3Array).size()])
	if _mounts.is_empty():
		_pick.add_item("砲はありません")
	_pick.disabled = _mounts.is_empty()
	_pick.select(clampi(keep, 0, _pick.item_count - 1))
	_refresh()


func _current() -> Dictionary:
	return _mounts[_pick.selected] if _pick.selected >= 0 and _pick.selected < _mounts.size() else {}


## 足した砲の番号 (記録の extra の何番目か)。モデルの砲なら -1
func _extra_index() -> int:
	var m := _current()
	if not m.get("virtual", false):
		return -1
	return int(String(m.key).get_slice(" ", 1)) - 1


func _refresh() -> void:
	_loading = true
	var m := _current()
	_grid.visible = not m.is_empty()
	var x := _extra_index()
	_del.disabled = x < 0
	for c in _own:
		c.visible = x >= 0
	if not m.is_empty():
		var c: Dictionary = cfg.get("mounts", {}).get(m.key, {})
		_f.cal.set_value_no_signal(float(c.get("cal", 0.0)))
		_f.reload.set_value_no_signal(float(c.get("reload", 0.0)))
		_f.left.set_value_no_signal(float(c.get("left", m.dflt.left)))
		_f.right.set_value_no_signal(float(c.get("right", m.dflt.right)))
		_f.elev.set_value_no_signal(float(c.get("elev", m.dflt.elev)))
		_group.select(maxi(GROUPS.find(m.group), 0))
	var ex: Array = cfg.get("extra", [])
	if x >= 0 and x < ex.size():
		var e: Dictionary = ex[x]
		var p := mt * Vector3(e.pos[0], e.pos[1], e.pos[2])
		_f.fwd.set_value_no_signal(-p.z)
		_f.side.set_value_no_signal(p.x)
		_f.y.set_value_no_signal(p.y)
		_f.yaw.set_value_no_signal(float(e.get("yaw", 0.0)))
		_f.n.set_value_no_signal(float(e.get("n", 2)))
		_f.cal.set_value_no_signal(float(e.get("cal", 127.0)))
	var a: Dictionary = cfg.get("air", {})
	_air_n.set_value_no_signal(float(a.get("n", -1)))
	_air_type.select(AirGroup.TYPES.keys().find(String(a.get("type", "auto"))) + 1)
	_loading = false
	picked.emit()


func _edited() -> void:
	var m := _current()
	if _loading or m.is_empty():
		return
	var x := _extra_index()
	var c := {"reload": _f.reload.value, "left": _f.left.value, "right": _f.right.value, "elev": _f.elev.value, "group": GROUPS[_group.selected]}
	if x < 0:
		c["cal"] = _f.cal.value
	else:
		var p := mt.affine_inverse() * Vector3(_f.side.value, _f.y.value, -_f.fwd.value)
		cfg.extra[x] = {"pos": [p.x, p.y, p.z], "yaw": _f.yaw.value, "cal": maxf(_f.cal.value, 20.0), "n": int(_f.n.value)}
	if not cfg.has("mounts"):
		cfg["mounts"] = {}
	cfg.mounts[m.key] = c
	changed.emit(cfg)


func _air_edited() -> void:
	if _loading:
		return
	cfg["air"] = {"n": int(_air_n.value), "type": "auto" if _air_type.selected <= 0 else AirGroup.TYPES.keys()[_air_type.selected - 1]}
	changed.emit(cfg)


func _add() -> void:
	if panel.spec == null:
		return
	if not cfg.has("extra"):
		cfg["extra"] = []
	var ex: Array = cfg.extra
	var l := panel.spec.length
	var e := {"yaw": 0.0, "cal": 127.0, "n": 2}
	var p := Vector3(0.0, panel.spec.freeboard + 2.0, -0.3 * l)
	if not ex.is_empty():
		e = ex[-1].duplicate(true)
		p = mt * Vector3(e.pos[0], e.pos[1], e.pos[2]) + Vector3(0, 0, 0.08 * l)   # 前の砲の後ろ
	var q := mt.affine_inverse() * p
	e["pos"] = [q.x, q.y, q.z]
	ex.append(e)
	changed.emit(cfg)
	_pick.select(_pick.item_count - 1)
	_refresh()


## 足した砲を動かす取っ手 (VehicleEditor が使う)
func giz_target() -> Dictionary:
	var x := _extra_index()
	if x < 0 or x >= cfg.get("extra", []).size() or panel.spec == null:
		return {}
	return {"xf": Transform3D(Basis(Vector3.UP, -deg_to_rad(_f.yaw.value)), Vector3(_f.side.value, _f.y.value, -_f.fwd.value)),
		"move": Vector3i.ONE, "rotate": Vector3i(0, 1, 0), "scale": Vector3i.ZERO, "local": false}


func giz_apply(xf: Transform3D, _scale: Vector3, save: bool) -> void:
	_loading = true
	_f.fwd.value = -xf.origin.z
	_f.side.value = xf.origin.x
	_f.y.value = xf.origin.y
	_f.yaw.value = rad_to_deg(atan2(-xf.basis.z.x, xf.basis.z.z))
	_loading = false
	if save:
		_edited()


func _remove() -> void:
	var x := _extra_index()
	if x < 0:
		return
	(cfg.extra as Array).remove_at(x)
	# 後ろの番号が 1 つずつ詰まる
	var ms: Dictionary = cfg.get("mounts", {})
	for i in range(x, (cfg.extra as Array).size() + 1):
		var next := "追加の砲 %d" % (i + 2)
		if ms.has(next):
			ms["追加の砲 %d" % (i + 1)] = ms[next]
		else:
			ms.erase("追加の砲 %d" % (i + 1))
	changed.emit(cfg)
