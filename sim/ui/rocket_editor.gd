class_name RocketEditor
extends PlaneEditor
## 「乗り物」の画面で種類が宇宙船のときの中身。3D・元に戻す・保存は PlaneEditor と共通で、
## ページ (モデル・重さ・推力・噴射口・飛び方) と設定の形 (RocketBuilder.to_cfg、record.plane.rocket) が違う。
## 保存する座標は機体の座標: 先端が -Z、いちばん後ろが Z = 0、軸が X = Y = 0。画面の数字は、モデルを囲む箱の真ん中から測る (_mid)。

const GROUPS := {"engines": "主エンジン", "retros": "逆噴射", "rcs": "姿勢制御", "views": "視点", "vitals": "重要区画", "silos": "サイロ"}      # サイロだけは自分のページで選ぶ
const HUES := {"engines": Color("ff9f40"), "retros": Color("ff5577"), "rcs": Color("35d0d8"), "views": Color("ffe98a"), "vitals": Color("7cff8a"), "silos": Color("ff8060")}
const TF := 9806.65          # 1 t の力 [N]
## 向きを変えて形から作り直しても残す数字
const FIELD := "field"        # 密度境界面を選んでいるときの sel
const FIELD_TAB := "機関"
## 速さの単位: 名前、1 の速さ [m/s]、刻み、矢印で動く量
const UNITS := {"km": ["km/s", 1000.0, 0.01, 1.0], "ikn": ["IKn", GravityShip.IKN, 0.0001, 0.1], "c": ["光速", 299792458.0, 0.000001, 0.001]}
const PLACE := ["左右 m（真ん中から）", "上下 m（真ん中から）", "前後 m（真ん中から。マイナスが先端の側）"]
const KEEP := ["dry", "prop", "endless", "thrust", "isp", "retro", "gimbal", "plume", "rcs_accel", "orbit_km", "max_g", "drive", "g_accel", "g_vmax", "g_turn", "g_boundary", "g_ikn", "g_comp", "g_twist", "units", "inertia", "gyro", "vcap", "acap", "wmax", "weapons", "dock"]

var _group := "engines"
var _pick_group: OptionButton
var _count: SpinBox
var _endless: CheckBox
var _drive: OptionButton
var _units := {}
var _twist: OptionButton
var _field_cards: Array[Control] = []     # 重力場機関のときだけ出すカード
var _fuel_cards: Array[Control] = []      # 化学ロケットのときだけ出すカード
var _notes := {}
var _cog_on: CheckBox
var _rig := WeaponRig.new()          # 3D に出しているモデルの砲塔
var _guns: HFlowContainer
var _gun_box: VBoxContainer
var _gun := 0
var _dock_grid: GridContainer
var _drive_page: Control
var _nozzle_page: Control
var _field_mesh: MeshInstance3D      # 密度境界面の表示
var _field_text: Label3D
var _panes := {}             # 番号の欄・見出し・項目の欄: {false: 噴射口のページ, true: サイロのページ}
var _silo_page: Control
var _silo_view: Node3D
var _silo_key := ""
var _rcs_free: Button        # 噴射口ごとの推力をやめて、強さをまとめて決める


func _init(f: Flight, p: ModelPanel) -> void:
	super(f, p)
	name = "RocketEditor"
	kind = "spacecraft"
	part_tab = "噴射口"
	views_list = [["斜め", Vector2(0.6, -0.35)], ["横", Vector2(PI * 0.5, 0.0)], ["前", Vector2(PI, 0.0)], ["後ろ", Vector2(0.0, 0.0)], ["上", Vector2(PI * 0.5, -PI * 0.5)]]


func _make_pages() -> void:
	_make_model_page()
	_make_drive_page()
	_make_power_page()
	_make_silo_page()
	_make_nozzle_page()
	_make_flight_page()
	_make_arms_page()
	_make_window_page()


func _apply() -> void:
	await flight.edit_rocket(c)
	_place_model()      # 向きを戻したときは、計算が終わってから置き方が決まる


func _sample() -> String:
	return "saturn5"


# ---------------------------------------------------------------- 飛び始める所

func _make_foot() -> void:
	super()
	var b: Button = _foot.get_child(_foot.get_child_count() - 1)
	b.text = "この宇宙船で飛ぶ"
	for s in _from.item_selected.get_connections():
		_from.item_selected.disconnect(s.callable)
	_from.item_selected.connect(func(i):
		flight.space_from = _from.get_item_id(i)
		flight._remember())


func _fill_from() -> void:
	_from.clear()
	_from.add_item("今いる所のそばから", Flight.Space.HERE)
	for i in RocketBuilder.SITES.size():
		_from.add_item(RocketBuilder.SITES[i].name, Flight.Space.SITE + i)
	_from.add_item("軌道の上から（400 km）", Flight.Space.ORBIT)
	_from.select(maxi(_from.get_item_index(flight.space_from), 0))


# ---------------------------------------------------------------- ページ

func _make_model_page() -> void:
	var vb: VBoxContainer = panel.craft_box[kind]
	_make_open_card(vb, "宇宙船のモデル", RocketBuilder.TYPES, "細長いモデルの軸と先端は、形から見つけます。サンダーバード 3 号は名前で見分けて、噴射口を設定資料どおりに置きます。保存した宇宙船は「保存・一覧」から開けます")
	_builtin = panel._note(vb, "内蔵の宇宙船の設定は決まっています。自分の 3D モデルを開くと、大きさ・重さ・機関・噴射口の位置をここで決められます")
	var card := _card(vb, "向き")
	_note(card, "細くなっている先端が右奥を向くのが正しい向きです。下のボタンは、向きを変えて噴射口を形から作り直します")
	var row := HFlowContainer.new()
	card.add_child(row)
	for t in [["前後を逆に", Basis(Vector3.UP, PI)], ["左へ90°", Basis(Vector3.UP, PI / 2)], ["縦へ90°", Basis(Vector3.RIGHT, PI / 2)], ["軸で90°回す", Basis(Vector3.BACK, PI / 2)]]:
		_btn(row, t[0], _turn.bind(t[1]))
	card = _card(vb, "大きさ")
	var g := _grid(card)
	_all["len"] = panel._spin(g, "全長 m", 0.5, 5000.0, 0.01)
	_all.len.value_changed.connect(func(v):
		if not _busy and not c.is_empty():
			_resize(v / _length()))
	_note(card, "噴射口の位置と大きさも一緒に付いてきます。重さと推力は変わりません")
	card = _card(vb, "モデルの位置合わせ")
	_note(card, "噴射口はその場に残して、モデルだけを動かします")
	g = _grid(card)
	_field(g, "roll", "軸まわりに回す °", -360.0, 360.0, 0.5)
	for i in 3:
		_all["sh%d" % i] = _all_spin(g, ["左右 m", "上下 m", "前後 m"][i], -1000.0, 1000.0, 0.01, func(v):
			c.shift[i] = v
			_show_cog())
	card = _card(vb, "モデルの明かり")
	g = _grid(card)
	_field(g, "lamp_k", "光る面の照明の強さ（1 = 自動の明るさ）", 0.05, 100.0, 0.05)
	_field(g, "lamp_w", "エリアライト 1 つの強さ W（0 = 自動）", 0.0, 100000.0, 1.0)
	_note(card, "モデルの光る材質（航行灯・窓など）と、名前に「エリア」「Light」「ライト」「Lamp」を含む Empty が、まわりを照らします。空の暗い宇宙ではいつも点き、空気のある所では夜だけ点きます")
	card = _card(vb, "作り直す・種類")
	_btn(card, "噴射口を、モデルの形から作り直す", func(): _turn(Basis.IDENTITY))
	_btn(card, "飛行機として飛ばす", _change_kind.bind("plane"))


func _make_drive_page() -> void:
	var vb := panel._page(FIELD_TAB, "field", [kind])
	_drive_page = vb.get_parent()
	var card := _card(vb, "機関の種類")
	_drive = _choice(card, RocketBuilder.DRIVES.values(), func(i): _set_drive(RocketBuilder.DRIVES.keys()[i]))
	_notes["drive"] = _note(card, "")
	card = _card(vb, "通常航行")
	_field_cards.append(card.get_parent())
	var g := _grid(card)
	_speed_field(g, "g_vmax", "最高速", 1.0, 50.0, 1.0e8)
	_field(g, "g_accel", "加速 m/s²", 1.0, 10000.0, 0.5)
	_field(g, "g_turn", "旋回 °/秒", 0.5, 180.0, 0.5)
	_notes["vmax"] = _note(card, "")
	_note(card, "艦ごと場に包んで動かすので、強く加速しても中の人は重さを感じません")
	card = _card(vb, "密度境界面")
	_field_cards.append(card.get_parent())
	g = _grid(card)
	_field(g, "g_boundary", "面の高さ m（モデルの真ん中から）", -2000.0, 2000.0, 0.1)
	_note(card, "艦が浮かぶ「水面」の高さです。3D の水色の面がそれで、緑の矢印を引くと上下に動かせます。艦はこの高さを中心に回り、引き波もここに立ちます。海に浮かぶときは、ここまで水につかります")
	card = _card(vb, "内空航行")
	_field_cards.append(card.get_parent())
	g = _grid(card)
	_speed_field(g, "g_ikn", "船速の最大", GravityShip.IKN, GravityShip.IKN * 0.1, GravityShip.IKN * 1.0e4)
	_field(g, "g_comp", "圧縮比の最大（倍）", 1.0, 1.0e9, 1.0)
	_notes["inner"] = _note(card, "")
	card = _card(vb, "噴流の螺旋")
	_twist = _choice(card, ["右巻き", "左巻き"], func(i):
		c["g_twist"] = 1 if i == 0 else -1
		_changed())
	_field_cards.append(card.get_parent())
	_note(card, "左の機関は、右の機関と反対向きに回ります")


func _choice(card: Control, items: Array, f: Callable) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size.y = 40
	for t: String in items:
		o.add_item(t)
	o.item_selected.connect(func(i):
		if not c.is_empty():
			f.call(i))
	card.add_child(o)
	return o


func _set_drive(t: String) -> void:
	c["drive"] = t
	for n: Dictionary in c.engines + c.retros:
		n.erase("type")
	if RocketBuilder.INNER.has(t):
		c["g_ikn"] = RocketBuilder.INNER[t][0]
		c["g_comp"] = RocketBuilder.INNER[t][1]
	_changed()
	_refresh_all()
	_show_live()
	_draw_marks()


func _make_power_page() -> void:
	var vb := panel._page("重さ・推力", "size", [kind])
	var card := _card(vb, "重さ")
	var g := _grid(card)
	_field(g, "dry", "燃料なしの重さ t", 0.001, 10000000.0, 0.001, 1000.0)
	card = _card(vb, "重心と回りやすさ")
	_cog_on = CheckBox.new()
	_cog_on.text = "重心を自分で決める"
	_cog_on.focus_mode = Control.FOCUS_NONE
	_cog_on.toggled.connect(func(on):
		if not _busy and not c.is_empty():
			c["cog"] = [0.0, 0.0, -0.5 * _length()] if on else []
			_changed()
			_refresh_all()
			_draw_marks())
	card.add_child(_cog_on)
	g = _grid(card)
	for i in 3:
		_all["cg%d" % i] = _all_spin(g, PLACE[i], -5000.0, 5000.0, 0.01, func(v):
			if not c.cog.is_empty():
				c.cog[i] = v + _mid()[i]
				_draw_marks())
	_note(card, "数字は 3D モデルの真ん中（全体を囲む箱の中心）からの距離です。3D の白い十字が重心です。主エンジンの間に重心がないと、噴射で機首が振れます")
	_field(_grid(card), "inertia", "慣性の係数（0 = 自動）", 0.0, 2.0, 0.001)
	_note(card, "1 は、重さが船体に一様に詰まっているとき。小さいほど軽々と回ります")
	card = _card(vb, "燃料")
	_fuel_cards.append(card.get_parent())
	_endless = CheckBox.new()
	_endless.text = "燃料が減らない"
	_endless.focus_mode = Control.FOCUS_NONE
	_endless.toggled.connect(func(on):
		if not _busy and not c.is_empty():
			c["endless"] = on
			_changed()
			_refresh_all())
	card.add_child(_endless)
	g = _grid(card)
	_field(g, "prop", "燃料 t", 0.0, 10000000.0, 0.001, 1000.0)
	_field(g, "isp", "比推力 秒", 1.0, 1000000.0, 1.0)
	_notes["fuel"] = _note(card, "")
	card = _card(vb, "推力（全部の噴射口の合計）")
	_fuel_cards.append(card.get_parent())
	g = _grid(card)
	_field(g, "thrust", "主エンジン t", 0.0, 100000000.0, 0.01, TF)
	_field(g, "retro", "逆噴射 t", 0.0, 100000000.0, 0.01, TF)
	_notes["twr"] = _note(card, "")
	var row := HFlowContainer.new()
	card.add_child(row)
	for m in [0.5, 0.9, 1.1, 2.0]:
		_btn(row, "×%s" % m, func():
			c["thrust"] = float(c.thrust) * m
			_changed()
			_refresh_all())
	card = panel._card(vb, "性能")
	_perf = panel._note(card, "")


func _make_nozzle_page() -> void:
	var vb := panel._page("噴射口", "nozzle", [kind])
	_nozzle_page = vb.get_parent()
	var card := _card(vb, "噴射口（押して選ぶ。3D の点を押しても選べます）")
	_pick_group = OptionButton.new()
	_pick_group.focus_mode = Control.FOCUS_NONE
	_pick_group.custom_minimum_size.y = 40
	for k: String in GROUPS.keys().filter(func(x): return x != "silos"):
		_pick_group.add_item(GROUPS[k])
	_pick_group.item_selected.connect(func(i):
		_group = GROUPS.keys()[i]
		select("%s:0" % _group)
		_fill_list())
	card.add_child(_pick_group)
	_list = HFlowContainer.new()
	card.add_child(_list)
	var row := HFlowContainer.new()
	card.add_child(row)
	_btn(row, "足す", _add_part)
	_btn(row, "左右反対に写す", _mirror)
	_btn(row, "削除", _delete)
	card = _card(vb, "選んだ噴射口")
	_title = card.get_child(0)
	_fields = VBoxContainer.new()
	card.add_child(_fields)
	_panes[false] = [_list, _title, _fields]
	card = _card(vb, "輪に並べる")
	_note(card, "選んだ噴射口を、機体の軸のまわりに同じ間かくで並べます")
	row = HFlowContainer.new()
	card.add_child(row)
	_count = panel._spin(_grid(row), "全部で（個）", 2, 48, 1)
	_count.value = 3
	_btn(row, "並べる", _ring)


func _make_silo_page() -> void:
	var vb := panel._page("サイロ", "silo", [kind])
	_silo_page = vb.get_parent()
	var card := _card(vb, "ミサイル発射サイロ（押して選ぶ）")
	_note(card, "ふたが並んだ見た目だけの部品です。撃つことはできません。3D の「移動」「回転」でも動かせます")
	_list = HFlowContainer.new()
	card.add_child(_list)
	var row := HFlowContainer.new()
	card.add_child(row)
	_btn(row, "足す", _add_part)
	_btn(row, "左右反対に写す", _mirror)
	_btn(row, "船体に載せる", func():
		if _group == "silos" and not _item().is_empty():
			_land(_item())
			_changed()
			select(sel))
	_btn(row, "削除", _delete)
	card = _card(vb, "選んだサイロ")
	_title = card.get_child(0)
	_fields = VBoxContainer.new()
	card.add_child(_fields)
	_panes[true] = [_list, _title, _fields]


func _make_flight_page() -> void:
	var vb := panel._page("飛び方", "orbit", [kind])
	var card := _card(vb, "自動の操縦")
	var g := _grid(card)
	_field(g, "orbit_km", "軌道の高さ km", 120.0, 2000.0, 1.0)
	_field(g, "max_g", "加速の上限 G", 1.3, 100.0, 0.1)
	_note(card, "「自動で軌道へ」が目ざす高さと、出してよい加速です。帰りは、噴射しながら立って降ります")
	card = _card(vb, "向きの変え方")
	_fuel_cards.append(card.get_parent())
	g = _grid(card)
	_notes["rcs"] = _note(card, "")
	_rcs_free = _btn(card, "強さをまとめて決める", func():
		for n: Dictionary in c.rcs:
			n.erase("t")
		_changed()
		_refresh_all())
	_field(g, "gyro", "姿勢制御ジャイロ kN·m", 0.0, 1.0e9, 0.1, 1000.0)
	_field(g, "wmax", "回る速さの上限 °/秒（0 = 自動）", 0.0, 360.0, 0.1)
	_field(g, "gimbal", "主エンジンの首振り °", 0.0, 30.0, 0.5)
	_field(g, "rcs_accel", "姿勢制御の強さ °/秒²", 0.1, 180.0, 0.1, PI / 180.0)
	card = _card(vb, "港に着ける面")
	_dock_grid = _grid(card)
	_note(card, "入港したとき、この面の真ん中が港の点に重なり、面が港の奥を向きます。「決めない」なら、艦の重心と船首を合わせます")
	card = _card(vb, "速さと加速の上限（0 = なし）")
	_fuel_cards.append(card.get_parent())
	g = _grid(card)
	_field(g, "vcap", "手で操縦するときの最高速 m/s", 0.0, 100000.0, 1.0)
	_field(g, "acap", "エンジンの加速の上限 m/s²", 0.0, 10000.0, 0.1)
	_note(card, "最高速は高さ 100 km より下で、地面に対する速さです。自動の操縦と軌道の上では効きません")
	card = _card(vb, "形")
	g = _grid(card)
	_field(g, "stand_r", "立つ足の半径 m", 0.2, 500.0, 0.01)
	_field(g, "r", "胴の半径 m", 0.1, 500.0, 0.01)
	_field(g, "plume", "炎の長さ（倍）", 0.1, 20.0, 0.1)


## 設定 key の欄。unit: 欄の 1 が、設定ではいくつか
func _field(g: GridContainer, key: String, t: String, lo: float, hi: float, step: float, unit := 1.0) -> void:
	var s := _all_spin(g, t, lo, hi, step, func(v): c[key] = v * float(_all[key].get_meta("unit")))
	s.set_meta("unit", unit)
	_all[key] = s


## 単位を選べる速さの欄。base: 保存している値 1 の速さ [m/s]、lo・hi [m/s]
func _speed_field(g: GridContainer, key: String, t: String, base: float, lo: float, hi: float) -> void:
	_field(g, key, t, 0.0, 1.0, 0.01)
	var l := Label.new()
	l.text = t + "の単位"
	l.add_theme_font_size_override("font_size", 14)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	g.add_child(l)
	_units[key] = {"box": _choice(g, UNITS.values().map(func(u): return u[0]), func(i):
		var all: Dictionary = c.get("units", {})
		all[key] = UNITS.keys()[i]
		c["units"] = all
		_changed()
		_refresh_all()), "base": base, "lo": lo, "hi": hi}


## 選んだ単位を、欄の範囲と刻みに
func _set_unit(key: String) -> void:
	var u: Dictionary = _units[key]
	var k := String((c.get("units", {}) as Dictionary).get(key, "ikn" if key == "g_ikn" else "km"))
	k = k if UNITS.has(k) else "km"
	u.box.select(UNITS.keys().find(k))
	var s: SpinBox = _all[key]
	s.set_meta("unit", float(UNITS[k][1]) / float(u.base))
	s.step = UNITS[k][2]
	s.custom_arrow_step = UNITS[k][3]
	s.min_value = snappedf(maxf(u.lo / UNITS[k][1], s.step), s.step)
	s.max_value = u.hi / UNITS[k][1]


# ---------------------------------------------------------------- 機体が替わった

func _flight_changed() -> void:
	if not active or _loading or not _mine():
		return
	var own := flight.type == "" and is_instance_valid(flight._model)
	var key := [flight.type, flight._model.get_instance_id() if own else 0, flight.record.get("id", "")]
	if key == _key:
		_show_perf()
		return
	if flight.type == "" and (not own or flight.busy):
		_msg.text = "モデルを読み込んでいます…"
		if not own and not flight.busy and not flight.record.is_empty():
			flight.choose_record(flight.record)
		return
	_key = key
	_show_windows()
	_msg.text = ""
	c = _read() if own else {}
	own = not c.is_empty()
	if flight.type == "" and not own:
		_msg.text = "この形は宇宙船として読めませんでした"
	for n in _own:
		n.visible = own
	_builtin.visible = not own
	_undo.clear()
	_redo.clear()
	_last = JSON.stringify(c)
	history_changed.emit()
	sel = "%s:0" % _group
	panel._name.text = flight.craft_name()
	panel._name.editable = own
	_refresh()
	_cam.distance = 1.5 * maxf(_length(), 3.0)
	_cam.yaw = 0.6
	_cam.pitch = -0.35


## 今の機体の設定。まだ直していなければ、形から決めたもの
func _read() -> Dictionary:
	if flight._spec == null or flight._spec.rocket == null:
		return {}
	var d: Dictionary = flight.record.get("plane", {})
	var made := RocketBuilder.to_cfg(flight._spec.rocket)
	var out: Dictionary = (d.get("rocket", {}) as Dictionary).duplicate(true)
	if made.isp >= 1.0e5:      # 3 号の燃料は、組み立てるときと同じに直す
		out = RocketBuilder.nuclear(out, "tb3")
	for k in made:
		if not out.has(k):
			out[k] = made[k]
	out["rot"] = ModelPanel._basis_to_array(Flight.cfg_from(d)["rotation"])
	return out


## モデルの向きを変えて、噴射口を形から作り直す。重さや推力は残す
func _turn(r: Basis) -> void:
	if flight.busy or flight.type != "" or c.is_empty():
		return
	var keep := {}
	for k in KEEP:
		if c.has(k):
			keep[k] = c[k]
	var old := c
	var d: Dictionary = flight.record.get("plane", {})
	d["rotation"] = ModelPanel._basis_to_array(r * (Flight.cfg_from(d)["rotation"] as Basis))
	d.erase("rocket")
	flight.record["plane"] = d
	_wait = -1.0
	_loading = true
	await flight._analyze()
	_loading = false
	c = _read()
	if c.is_empty():
		c = old
		_msg.text = "この向きでは宇宙船として読めませんでした"
	elif r != Basis.IDENTITY:
		c.merge(keep, true)
	select("%s:0" % _group)
	_changed()
	_refresh()


func _length() -> float:
	if not c.is_empty():
		return maxf(float(c.len), 0.01)
	return 111.0


## 3D モデルの真ん中 (全体を囲む箱の中心)。画面の位置の数字は、ここが 0
func _mid() -> Vector3:
	if c.is_empty() or flight._spec == null or flight._spec.rocket == null:
		return Vector3(0, 0, -0.5 * _length())
	return RocketBuilder.hull_of(flight._spec.rocket, c).get_center()


func _size() -> float:
	return _length()


## 大きさを k 倍に。位置と口の大きさも付いてくる
func _resize(k: float) -> void:
	for key in ["len", "r", "stand_r", "g_boundary"]:
		c[key] = float(c[key]) * k
	if not c.cog.is_empty():
		c["cog"] = RocketBuilder._arr(RocketBuilder.vec(c.cog) * k)
	c["shift"] = RocketBuilder._arr(RocketBuilder.vec(c.shift) * k)
	for g: String in GROUPS:
		for n: Dictionary in c[g]:
			n["p"] = RocketBuilder._arr(RocketBuilder.vec(n.p) * k)
			n["r"] = float(n.r) * k
	_changed()
	_refresh()
	_cam.distance *= k


## 戻す・やり直しで大きさが変わったら、カメラの遠さも合わせる
func _step(from: Array[String], to: Array[String]) -> void:
	var was := _length()
	super(from, to)
	_cam.distance *= _length() / was


# ---------------------------------------------------------------- 選ぶ・動かす

func _item(id := sel) -> Dictionary:
	var k := id.split(":")
	if c.is_empty() or k.size() != 2 or not GROUPS.has(k[0]) or int(k[1]) >= (c[k[0]] as Array).size():
		return {}
	return c[k[0]][int(k[1])]


func _spots() -> Array:
	var out := []
	for g: String in GROUPS:
		for i in c[g].size():
			out.append(["%s:%d" % [g, i], RocketBuilder.vec(c[g][i].p)])
	if _has_field():
		out.append([FIELD, _field_at()])
	return out


func _tab_of(id: String) -> String:
	return FIELD_TAB if id == FIELD else "サイロ" if id.begins_with("silos:") else super(id)


# ---------------------------------------------------------------- 密度境界面

func _has_field() -> bool:
	return not c.is_empty() and String(c.drive) != "" and flight._spec != null and flight._spec.rocket != null


## 船体より少し広い面の、置き場所と広さ [中心, 横の半分, 前後の半分]
func _field_box() -> Array:
	var h := flight._spec.rocket.hull
	var L := maxf(h.size.z, 0.1)
	var o := h.get_center()
	return [Vector3(o.x, o.y + float(c.g_boundary), o.z), maxf(h.size.x * 0.5 + L * 0.06, L * 0.16), L * 0.56]


## 取っ手の場所: 船首の少し先 (船体に隠れない)
func _field_at() -> Vector3:
	var b := _field_box()
	return b[0] - Vector3(0, 0, b[2])


## 面・ふちの太い線・船体の中心からの寸法線・高さの文字
func _draw_field() -> void:
	if _field_mesh == null:
		_field_mesh = MeshInstance3D.new()
		_field_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_world.add_child(_field_mesh)
		_field_text = Label3D.new()
		_field_text.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_field_text.no_depth_test = true
		_field_text.fixed_size = true
		_field_text.pixel_size = 0.0011
		_field_text.font_size = 30
		_field_text.outline_size = 10
		_field_text.modulate = Color(0.75, 0.93, 1.0)
		_field_text.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_field_text.render_priority = 11
		_field_text.outline_render_priority = 10
		_world.add_child(_field_text)
	var on := _has_field()
	_field_mesh.visible = on
	_field_text.visible = on and sel == FIELD
	if not on:
		return
	var b := _field_box()
	var o: Vector3 = b[0]
	var x: float = b[1]
	var z: float = b[2]
	var m := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in [Vector3(-x, 0, -z), Vector3(x, 0, -z), Vector3(x, 0, z), Vector3(-x, 0, -z), Vector3(x, 0, z), Vector3(-x, 0, z)]:
		st.add_vertex(o + v)
	st.commit(m)
	# ふち: 真横から見ても消えないように、厚みのある棒にする
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := z * (0.009 if sel == FIELD else 0.005)
	var bar := func(at: Vector3, size: Vector3) -> void:
		var q := BoxMesh.new()
		q.size = size
		st.append_from(q, 0, Transform3D(Basis.IDENTITY, at))
	for k in [-1.0, 1.0]:
		bar.call(o + Vector3(x * k, 0, 0), Vector3(w, w, z * 2.0 + w))
		bar.call(o + Vector3(0, 0, z * k), Vector3(x * 2.0 + w, w, w))
	if sel == FIELD:
		var up := -float(c.g_boundary)
		bar.call(o + Vector3(0, up * 0.5, -z), Vector3(w, absf(up), w) * Vector3(0.6, 1, 0.6))
		bar.call(o + Vector3(0, up, -z), Vector3(z * 0.12, w * 0.6, w * 0.6))
	st.commit(m)
	var s := ShaderMaterial.new()
	s.shader = preload("res://sim/ui/field_plane.gdshader")
	s.set_shader_parameter("cell", z * 0.1)
	s.set_shader_parameter("strong", 1.0 if sel == FIELD else 0.55)
	m.surface_set_material(0, s)
	var e := StandardMaterial3D.new()
	e.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	e.albedo_color = Color(0.35, 0.85, 1.0) if sel == FIELD else Color(0.3, 0.65, 0.85)
	m.surface_set_material(1, e)
	_field_mesh.mesh = m
	_field_text.position = _field_at()
	_field_text.offset = Vector2(0, -28)
	_field_text.text = "密度境界面\nモデルの真ん中から %+.1f m・船底から %.1f m" % [float(c.g_boundary), o.y - flight._spec.rocket.hull.position.y]


static func _aim(d: Vector3) -> Basis:
	return Basis.looking_at(d, Vector3.UP if absf(d.normalized().y) < 0.95 else Vector3.BACK)


func _place_gizmo() -> void:
	var n := _item()
	var field := sel == FIELD and _has_field()
	_gizmo.visible = field or not n.is_empty()
	_gizmo.set_only(Vector3i(0, 1, 0) if field else Vector3i.ONE, not field)
	if field:
		_gizmo.global_transform = Transform3D(Basis.IDENTITY, _field_at())
		return
	if n.is_empty():
		return
	_gizmo.global_transform = Silos.pose(n) if _group == "silos" else Transform3D(_aim(RocketBuilder.vec(n.d, Vector3.BACK)), RocketBuilder.vec(n.p))


func _moved(xf: Transform3D) -> void:
	if sel == FIELD:
		c["g_boundary"] = clampf(snappedf(xf.origin.y - flight._spec.rocket.hull.get_center().y, 0.1), -2000.0, 2000.0)
		_busy = true
		_all.g_boundary.value = c.g_boundary
		_busy = false
		_draw_field()
		return
	var n := _item()
	if n.is_empty():
		return
	n["p"] = RocketBuilder._arr(xf.origin.snappedf(0.001))
	if Gizmo3D.edit_mode == "rotate" and _group == "silos":
		n["d"] = RocketBuilder._arr(xf.basis.y.normalized())
		n["roll"] = snappedf(Silos.roll_of(xf.basis.orthonormalized()), 0.1)
	elif Gizmo3D.edit_mode == "rotate":
		n["d"] = RocketBuilder._arr((xf.basis * Vector3.FORWARD).normalized())
	_draw_marks()


func select(id: String) -> void:
	sel = id
	var g := id.get_slice(":", 0)
	if g != _group and GROUPS.has(g):
		_group = g
		_use_pane()
		if g != "silos":
			_pick_group.select(GROUPS.keys().find(g))
		_fill_list()
	for b in _list.get_children().filter(func(x): return x is Button):      # 空のときは説明の文だけ
		b.modulate = Color(1, 1, 1) if b.get_meta("id", "") == sel else Color(0.75, 0.75, 0.75)
		b.flat = b.get_meta("id", "") != sel
	_place_gizmo()
	_draw_marks()
	_show_fields()


## 選んでいる物の欄を、噴射口のページとサイロのページで切り替える
func _use_pane() -> void:
	var p: Array = _panes[_group == "silos"]
	_list = p[0]
	_title = p[1]
	_fields = p[2]


func _fill_list() -> void:
	for k in _list.get_children():
		_list.remove_child(k)
		k.queue_free()
	if c.is_empty():
		return
	for i in c[_group].size():
		var id := "%s:%d" % [_group, i]
		var b := _btn(_list, "%d" % (i + 1), select.bind(id))
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", (HUES[_group] as Color).lightened(0.25))
		b.custom_minimum_size = Vector2(38, 34)
		b.set_meta("id", id)
		b.flat = id != sel
	if c[_group].is_empty():
		_note(_list, "%sはありません。「足す」で付けられます" % GROUPS[_group])


func _add_part() -> void:
	var L := _length()
	var n: Dictionary = _item().duplicate(true)
	if n.is_empty() or sel.get_slice(":", 0) != _group:
		n = {"engines": {"p": [0.0, 0.0, 0.0], "d": [0.0, 0.0, 1.0], "r": float(c.r) * 0.4},
			"retros": {"p": [float(c.r), 0.0, -L * 0.1], "d": [0.3, 0.0, -1.0], "r": float(c.r) * 0.12},
			"rcs": {"p": [float(c.r), 0.0, -L * 0.8], "d": [1.0, 0.0, 0.0], "r": float(c.r) * 0.03},
			"views": {"p": [0.0, float(c.r) * 1.2, -L * 0.7], "d": [0.0, 0.0, -1.0], "r": L * 0.004, "kind": "bridge", "name": ""},
			"vitals": {"p": [0.0, 0.0, -L * 0.5], "d": [0.0, 1.0, 0.0], "r": maxf(1.0, L * 0.04), "kind": "engine", "group": ""},
			"silos": {"p": [0.0, _top(), -L * 0.6], "d": [0.0, 1.0, 0.0], "r": maxf(L * 0.005, 0.05), "nx": 4, "ny": 2, "roll": 0.0}}[_group].duplicate(true)
	elif _group == "silos":      # 縦の列の続きに置く
		var q := Silos.pose(n)
		n["p"] = RocketBuilder._arr(q * Vector3(0, 0, (Silos.side(n.ny) + 0.5) * Silos.STEP * float(n.r) * 2.0))
	else:
		n["p"][0] = float(n.p[0]) + maxf(float(n.r) * 3.0, L * 0.01)
	if _group == "silos":
		_land(n)
	c[_group].append(n)
	_after_list()


## 船体のいちばん上
func _top() -> float:
	return flight._spec.rocket.hull.end.y if flight._spec and flight._spec.rocket else float(c.r)


## サイロを、開く向きの外から見て最初に当たる船体の面に付ける
func _land(n: Dictionary) -> void:
	if _shown == null:
		return
	var d := RocketBuilder.vec(n.d, Vector3.UP).normalized()
	var o := RocketBuilder.vec(n.p) + d * _length() * 2.0
	var best := INF
	for m: MeshInstance3D in _shown.find_children("*", "MeshInstance3D", true, false):
		if m.mesh == null or not m.is_visible_in_tree():
			continue
		var inv := (_world.global_transform.affine_inverse() * m.global_transform).affine_inverse()
		var t := m.mesh.generate_triangle_mesh()
		var h := t.intersect_ray(inv * o, (inv.basis * d * -1.0).normalized()) if t else {}
		if not h.is_empty():
			best = minf(best, o.distance_to(inv.affine_inverse() * (h.position as Vector3)))
	if best < INF:
		n["p"] = RocketBuilder._arr((o - d * best).snappedf(0.001))


func _mirror() -> void:
	var n: Dictionary = _item().duplicate(true)
	if n.is_empty():
		return
	n["p"][0] = -float(n.p[0])
	n["d"][0] = -float(n.d[0])
	if n.has("roll"):
		n["roll"] = -float(n.roll)
	c[_group].append(n)
	_after_list()


func _delete() -> void:
	if _item().is_empty():
		return
	c[_group].remove_at(int(sel.get_slice(":", 1)))
	_after_list(maxi(int(sel.get_slice(":", 1)) - 1, 0))


## 選んだ噴射口を、軸のまわりに n 個並べる
func _ring() -> void:
	var o := _item()
	if o.is_empty():
		return
	var at := RocketBuilder.vec(o.p)
	if Vector2(at.x, at.y).length() < 0.01:
		_msg.text = "軸の真ん中にある噴射口は、輪に並べられません。先に外へ動かしてください"
		return
	var n := int(_count.value)
	for k in range(1, n):
		var b := Basis(Vector3.BACK, TAU * k / n)
		var m := o.duplicate(true)
		m["p"] = RocketBuilder._arr(b * at)
		m["d"] = RocketBuilder._arr(b * RocketBuilder.vec(o.d))
		c[_group].append(m)
	_after_list(int(sel.get_slice(":", 1)))


func _after_list(i := -1) -> void:
	sel = "%s:%d" % [_group, i if i >= 0 else c[_group].size() - 1]
	_changed()
	_fill_list()
	select(sel)


# ---------------------------------------------------------------- 出す

func _show_live() -> void:
	# 「機関」のページを開いている間は、密度境界面の取っ手を出す
	var on := active and _has_field() and panel.tabs.get_current_tab_control() == _drive_page
	if on != (sel == FIELD):
		select(FIELD if on else "%s:0" % _group)
	# 開いたページに合わせて、選ぶ物をサイロと噴射口で切り替える
	var page := panel.tabs.get_current_tab_control() if active else null
	if page and not c.is_empty() and (page == _silo_page and _group != "silos" or page == _nozzle_page and _group == "silos"):
		select("silos:0" if page == _silo_page else "engines:0")


func _show_perf() -> void:
	if flight.type == "":
		_perf.text = "計算しています…" if flight.busy else (flight._spec.rocket.describe() if flight._spec and flight._spec.rocket else "")


func _refresh() -> void:
	if _shown:
		_shown.queue_free()
		_shown = null
	_marks.visible = not c.is_empty()
	_cam.target.position = Vector3(0, 0, -_length() * 0.5)
	if c.is_empty():
		_gizmo.visible = false
		if RocketBuilder.TYPES.has(flight.type):
			var r := RocketBuilder.build(flight.type)
			_shown = r[0]
			_world.add_child(_shown)
			_perf.text = r[1].rocket.describe()
		return
	_refresh_all()
	if is_instance_valid(flight._model) and flight._spec:
		_shown = flight._model.duplicate()
		_world.add_child(_shown)
		_place_model()
	_find_guns()
	_show_dock()
	_fill_list()
	select(sel)
	_show_perf()


func _place_model() -> void:
	if _shown and not c.is_empty() and flight._spec and flight._spec.rocket:
		_shown.transform = RocketBuilder.placed(flight._spec.rocket, c)


func _after() -> void:
	super()
	_place_model()


## 重心の欄。モデルを動かすと真ん中が変わるので、数字も変わる (実際の場所はそのまま)
func _show_cog() -> void:
	var was := _busy
	_busy = true
	var p := RocketBuilder.vec(c.cog, Vector3(0, 0, -0.5 * _length())) - _mid()
	for i in 3:
		_all["cg%d" % i].value = p[i]
	_busy = was


func _refresh_all() -> void:
	if c.is_empty():
		return
	_busy = true
	for k: String in _units:
		_set_unit(k)
	for k: String in _all:
		var s: SpinBox = _all[k]
		if k.begins_with("sh"):
			s.value = float(c.shift[int(k[2])])
		elif k.begins_with("cg"):
			s.editable = not c.cog.is_empty()
			s.value = (RocketBuilder.vec(c.cog, Vector3(0, 0, -0.5 * _length())) - _mid())[int(k[2])]
		else:
			s.value = float(c[k]) / float(s.get_meta("unit", 1.0))
	_endless.button_pressed = bool(c.endless)
	_cog_on.button_pressed = not c.cog.is_empty()
	var each: bool = c.rcs.any(func(n): return n.has("t"))
	_all.rcs_accel.editable = not each
	_rcs_free.visible = each
	_notes.rcs.text = "姿勢制御の強さは、噴射口 1 つずつの推力と重心からの距離で決まっています" if each else ""
	_notes.rcs.visible = each
	var drive := String(c.drive)
	_drive.select(RocketBuilder.DRIVES.keys().find(drive))
	_twist.select(0 if int(c.g_twist) > 0 else 1)
	for n in _field_cards:
		n.visible = drive != ""
	_twist.get_parent().get_parent().visible = drive == "gwave"
	for n in _fuel_cards:
		n.visible = drive == ""
	_notes.drive.text = {"": "燃料を燃やして進みます。重さと推力は「重さ・推力」のページで決めます",
		"gravity3": "重力場を 3 段に圧縮して推力にします。鋭い噴流と 3 つの輪が出ます。止まったまま空にも宇宙にも浮いていられます",
		"gwave": "重力波を共振させます。長い噴流に 3 本の螺旋が巻き付きます。内空航行がいちばん速い機関です"}[drive]
	_notes.vmax.text = "%s = 毎秒 %s km。1 IKn= 毎秒 525 km" % [GravityShip.ikn(float(c.g_vmax)), String.num(float(c.g_vmax) / 1000.0, 2)]
	_notes.inner.text = "実効の速さは最大で光速の %d 倍。1 IKn = 毎秒 525 km" % roundi(float(c.g_ikn) * GravityShip.IKN * float(c.g_comp) / 299792458.0)
	_busy = false
	var dry := float(c.dry)
	var full := dry + (0.0 if c.endless else float(c.prop))
	var twr := float(c.thrust) * RocketBuilder.SEA / (full * RocketSpec.G0)
	_notes.twr.text = "打ち上げのときの推力は、重さの %.2f 倍です。%s" % [twr, "1 倍より大きくないと上がれません" if twr <= 1.0 else "軽々と上がれます" if twr > 1.5 else "上がれますが、1.2 倍より大きいと安心です" if twr < 1.2 else "ふつうのロケットと同じくらいです"]
	for k in ["prop", "isp"]:
		_all[k].editable = not c.endless
	if c.endless:
		_notes.fuel.text = "燃料を気にせず、どこまでも飛べます"
	else:
		var dv := float(c.isp) * RocketSpec.G0 * log(full / dry)
		_notes.fuel.text = "燃料で出せる速さは %.1f km/s。高さ 200 km の軌道へは約 10.4 km/s、帰って立って降りるにはさらに 0.7 km/s ほど要ります%s" % [dv / 1000.0, "" if dv > 10400.0 else "。今のままでは軌道に届きません"]
		if dv > 1.0e6:
			_notes.fuel.text = "全力で %d 時間噴射でき、出せる速さは合わせて毎秒 %d km です。燃料を気にせず、太陽系のどこへでも行って帰れます" % [roundi(float(c.prop) * float(c.isp) * RocketSpec.G0 / maxf(float(c.thrust), 1.0) / 3600.0), roundi(dv / 1000.0)]


func _show_fields() -> void:
	for k in _fields.get_children():
		_fields.remove_child(k)
		k.queue_free()
	var n := _item()
	if n.is_empty():
		_title.text = "選んだサイロ" if _group == "silos" else "選んだ噴射口"
		_note(_fields, "「足す」で置くか、番号を押してください" if _group == "silos" else "上の番号か、3D の点を押してください")
		return
	_title.text = "%s %d" % [GROUPS[_group], int(sel.get_slice(":", 1)) + 1]
	var g := _grid(_fields)
	for i in 3:
		_num_field(g, PLACE[i], float(n.p[i]) - _mid()[i], -5000.0, 5000.0, 0.01, func(v): n["p"][i] = v + _mid()[i])
	if _group == "silos":
		_silo_fields(g, n)
		return
	if _group == "views":
		_pick(g, "種類", RocketBuilder.VIEWS, String(n.get("kind", "normal")), func(k): n["kind"] = k)
		var e := LineEdit.new()
		e.text = String(n.get("name", ""))
		e.placeholder_text = "名前（空なら種類の名前）"
		e.max_length = 20
		e.text_changed.connect(func(t):
			n["name"] = t
			_changed())
		_fields.add_child(e)
		_note(_fields, "飛んでいるときに「視点」を押すと、操縦席の代わりにここから外を見ます。見る向きは下のボタンか、3D の「回転」で変えられます")
	elif _group == "vitals":
		_pick(g, "種類", SpaceArms.VITALS, String(n.get("kind", "engine")), func(k): n["kind"] = k)
		_num_field(g, "大きさ（半径 m）", float(n.r), 0.1, 1000.0, 0.1, func(v): n["r"] = v)
		if n.get("kind") == "fcs":
			var names := {"": "全部の砲"}
			for w: Dictionary in (c.weapons as Dictionary).get("groups", []):
				names[w.id] = w.name
			_pick(g, "受け持つ砲", names, String(n.get("group", "")), func(k): n["group"] = k)
		_note(_fields, {"bridge": "傷むと、操作が遅れて弱くなります", "defense": "傷むと、受けるダメージが増えます", "engine": "傷むと、速さと加速・レーザーの充電が落ちます", "fcs": "傷むと、受け持つ砲の狙いが散ります"}.get(n.get("kind"), "") + "。演習で弾が当たると傷み、応急修理で直ります")
		return
	else:
		_num_field(g, "口の半径 m", float(n.r), 0.005, 200.0, 0.005, func(v): n["r"] = v)
		_engine_fields(g, n)
		_note(_fields, "噴く向き。3D の「回転」でも変えられます")
	var row := HFlowContainer.new()
	_fields.add_child(row)
	var at := RocketBuilder.vec(n.p)
	var out := Vector3(at.x, at.y, 0.0)
	out = out.normalized() if out.length() > 0.01 else Vector3.UP
	for it in [["後ろへ", Vector3.BACK], ["前へ", Vector3.FORWARD], ["外へ", out], ["右回りの横へ", Vector3(-out.y, out.x, 0.0)], ["左回りの横へ", Vector3(out.y, -out.x, 0.0)]]:
		_btn(row, it[0], func():
			n["d"] = RocketBuilder._arr(it[1])
			_changed())


func _silo_fields(g: GridContainer, n: Dictionary) -> void:
	var a := Silos.angles(RocketBuilder.vec(n.d, Vector3.UP))
	var turn := [a.x, a.y]
	for it in [[1, "開く向き 上下 °（90 = 真上、0 = 横、-90 = 真下）", 90.0], [0, "開く向き 左右 °（0 = 船首、+ = 右）", 180.0]]:
		_num_field(g, it[1], turn[it[0]], -it[2], it[2], 1.0, func(v):
			turn[it[0]] = v
			n["d"] = RocketBuilder._arr(Silos.aim(turn[0], turn[1]).y))
	_num_field(g, "並びを回す °", float(n.get("roll", 0.0)), -180.0, 180.0, 1.0, func(v): n["roll"] = v)
	_num_field(g, "ふた 1 枚の幅 m", float(n.r) * 2.0, 0.05, 200.0, 0.05, func(v): n["r"] = v * 0.5)
	_num_field(g, "ふたの数（横）", Silos.side(n.get("nx", 1)), 1, Silos.MAX_SIDE, 1, func(v): n["nx"] = int(v))
	_num_field(g, "ふたの数（縦）", Silos.side(n.get("ny", 1)), 1, Silos.MAX_SIDE, 1, func(v): n["ny"] = int(v))
	var row := HFlowContainer.new()
	_fields.add_child(row)
	for it in [["上へ", Vector3.UP], ["下へ", Vector3.DOWN], ["前へ", Vector3.FORWARD], ["後ろへ", Vector3.BACK], ["右へ", Vector3.RIGHT], ["左へ", Vector3.LEFT]]:
		_btn(row, it[0], func():
			n["d"] = RocketBuilder._arr(it[1])
			_changed()
			select(sel))


## 3D に出すサイロ。中身が変わったときだけ作り直す
func _draw_silos() -> void:
	var list: Array = c.get("silos", [])
	var key := var_to_str(list)
	if key == _silo_key:
		return
	_silo_key = key
	if _silo_view:
		_silo_view.queue_free()
	_silo_view = Silos.build(list)
	_world.add_child(_silo_view)


func _show_dock() -> void:
	for k in _dock_grid.get_children():
		_dock_grid.remove_child(k)
		k.queue_free()
	var f: Dictionary = c.get("dock", {})
	_pick(_dock_grid, "面", {"": "決めない", "nz": "船首", "pz": "船尾", "nx": "左舷", "px": "右舷", "py": "上", "ny": "下"}, String(f.get("axis", "")), func(k):
		if k == "":
			c["dock"] = {}
		else:
			var d: Dictionary = c.get("dock", {})
			d["axis"] = k
			c["dock"] = d
		_changed()
		_show_dock())
	if String(f.get("axis", "")) == "":
		return
	for it in [["u", "面の中で横へ m", 1.0e4], ["v", "面の中で縦へ m", 1.0e4], ["tilt_u", "傾き（横の軸）°", 180.0], ["tilt_v", "傾き（縦の軸）°", 180.0]]:
		_num_field(_dock_grid, it[1], float(f.get(it[0], 0.0)), -it[2], it[2], 0.1, func(v): c.dock[it[0]] = v)


# ---------------------------------------------------------------- 砲

func _make_arms_page() -> void:
	var vb := panel._page("砲", "gun", [kind])
	var card := _card(vb, "砲塔（番号を押して選ぶ）")
	_guns = HFlowContainer.new()
	card.add_child(_guns)
	_notes["guns"] = _note(card, "")
	_gun_box = VBoxContainer.new()
	vb.add_child(_gun_box)


func _find_guns() -> void:
	_rig = WeaponRig.new()
	if _shown and not c.is_empty():
		_rig.setup(_world, _shown)
	_gun = clampi(_gun, 0, maxi(_rig.mounts.size() - 1, 0))
	_show_guns()


## 選んだ砲塔の設定 (無ければ作る)
func _gun_set(k: String, v: Variant) -> void:
	var w: Dictionary = c.weapons
	if not w.has("mounts"):
		w["mounts"] = {}
	var key: String = _rig.mounts[_gun].key
	if not w.mounts.has(key):
		w.mounts[key] = SpaceArms.own_cfg(w, _rig.mounts[_gun]).duplicate()
	w.mounts[key][k] = v
	_changed()


func _gun_group(m: Dictionary) -> Dictionary:
	var id := String(SpaceArms.mount_cfg(c.weapons, m).group)
	for g: Dictionary in (c.weapons as Dictionary).get("groups", []):
		if g.id == id and id != "":
			return g
	return {}


func _show_guns() -> void:
	for b in [_guns, _gun_box]:
		for k in b.get_children():
			b.remove_child(k)
			k.queue_free()
	var n := _rig.mounts.size()
	_notes.guns.text = "砲塔が %d 基、射撃レーダー・測距儀が %d 基見つかりました" % [n, _rig.directors.size()] if n > 0 else "砲塔が見つかりませんでした。Blender などで、回る部品の名前に「砲塔」、その中の砲身の名前の終わりに「砲」、照準の装置に「射撃レーダー」「測距儀」を付けると、ここに出ます"
	if n == 0:
		return
	for i in n:
		var b := _btn(_guns, str(i + 1), func():
			_gun = i
			_show_guns())
		b.custom_minimum_size = Vector2(38, 34)
		b.flat = i != _gun
	var m := _rig.mounts[_gun]
	var s := SpaceArms.mount_cfg(c.weapons, m)
	var card := _card(_gun_box, "%d: %s" % [_gun + 1, m.label])
	var g := _grid(card)
	_pick(g, "砲", SpaceArms.KINDS, s.kind, func(k):
		_gun_set("kind", k)
		_gun_set("type", "pulse" if k == "laser" else "ap")
		_show_guns())
	var types := {}
	for t: String in SpaceArms.TYPES:
		if (t in SpaceArms.LASERS) == (s.kind == "laser"):
			types[t] = SpaceArms.TYPES[t][0]
	_pick(g, "種類", types, s.type, func(k):
		_gun_set("type", k)
		_show_guns())
	_num_field(g, "口径 mm", s.caliber, 1.0, 5000.0, 1.0, func(v): _gun_set("caliber", v))
	_num_field(g, "装填 秒（0 = 目安の %.1f）" % SpaceArms.reload_of(s.merged({"reload": 0.0}, true)), SpaceArms.num(s, "reload"), 0.0, 600.0, 0.1, func(v): _gun_set("reload", v))
	_num_field(g, "射程 km（0 = 目安の %d）" % roundi(SpaceArms.range_of(s.merged({"range": 0.0}, true)) / 1000.0), SpaceArms.num(s, "range") / 1000.0, 0.0, 1.0e12, 0.1, func(v): _gun_set("range", v * 1000.0))
	for it in [["yawMax", "左へ回る °", -180, 180], ["yawMin", "右へ回る °（マイナスで）", -180, 180], ["elevMax", "上へ °", -90, 90], ["elevMin", "下へ °（マイナスで）", -90, 90]]:
		_num_field(g, it[1], s[it[0]], it[2], it[3], 1.0, func(v): _gun_set(it[0], v))
	_num_field(g, "旋回 °/秒（0 = 目安）", SpaceArms.num(s, "traverseRate"), 0.0, 360.0, 0.5, func(v): _gun_set("traverseRate", v))
	_num_field(g, "上下 °/秒（0 = 目安）", SpaceArms.num(s, "elevRate"), 0.0, 360.0, 0.5, func(v): _gun_set("elevRate", v))
	if s.kind == "laser":
		var l := Label.new()
		l.text = "光の色"
		g.add_child(l)
		var pick := ColorPickerButton.new()
		pick.color = Color.from_string(String(s.color), Color.RED)
		pick.edit_alpha = false
		pick.custom_minimum_size = Vector2(120, 36)
		pick.color_changed.connect(func(v): _gun_set("color", "#" + v.to_html(false)))
		g.add_child(pick)
	_btn(card, "同じ口径の砲塔に、この設定を写す", func():
		for x in _rig.mounts:
			if x != m and absf(float(SpaceArms.mount_cfg(c.weapons, x).caliber) - s.caliber) < 0.5:
				var q: Dictionary = SpaceArms.mount_cfg(c.weapons, m)
				q["group"] = SpaceArms.mount_cfg(c.weapons, x).group
				c.weapons.get_or_add("mounts", {})[x.key] = q
		_changed()
		_msg.text = "写しました")
	card = _card(_gun_box, "グループ")
	var own := _gun_group(m)
	var e := LineEdit.new()
	e.text = String(own.get("name", SpaceArms.group_name(m.label)))
	e.max_length = 20
	e.text_submitted.connect(func(t): _set_weapon_group(t))
	e.focus_exited.connect(func():
		if e.is_inside_tree() and e.text != String(_gun_group(m).get("name", SpaceArms.group_name(m.label))):
			_set_weapon_group(e.text))
	card.add_child(e)
	_note(card, "同じ名前の砲がひとまとまりになり、手で撃つか自動で撃つかを一緒に選べます")
	g = _grid(card)
	_pick(g, "飛び始めたとき", {"0": "手で撃つ", "25": "自動（レーザーは充電 25%）", "50": "自動（レーザーは充電 50%）", "100": "自動（レーザーは充電 最大）"},
		str([0, 25, 50, 100].filter(func(x): return x <= (int(own.get("autoPower", 50)) if own.get("autoFire", false) else 0)).back()), func(k):
			if own.is_empty():
				_set_weapon_group(e.text, false)
			var w := _gun_group(m)
			w["autoFire"] = k != "0"
			w["autoPower"] = maxf(float(k), 1.0) if k != "0" else 50.0)


func _set_weapon_group(nm: String, show := true) -> void:
	nm = nm.strip_edges()
	if nm == "" or _rig.mounts.is_empty():
		return
	var list: Array = c.weapons.get_or_add("groups", [])
	var id := ""
	for g: Dictionary in list:
		if g.name == nm:
			id = g.id
	if id == "":
		var k := 1
		while list.any(func(g): return g.id == "g%d" % k):
			k += 1
		id = "g%d" % k
		list.append({"id": id, "name": nm, "autoFire": false, "autoPower": 50.0, "parent": ""})
	_gun_set("group", id)
	if show:
		_show_guns()


## 口ごとの推力と機関の種類
func _engine_fields(g: GridContainer, n: Dictionary) -> void:
	var i := int(sel.get_slice(":", 1))
	if _group == "engines":
		var v := float(c.thrust) * RocketBuilder.shares(c.engines)[i]
		_num_field(g, "推力 t", v / TF, 0.0, 100000000.0, 0.01, func(x):
			var s := RocketBuilder.shares(c.engines)
			for k in s.size():
				c.engines[k]["t"] = float(c.thrust) * s[k]
			n["t"] = x * TF
			c["thrust"] = c.engines.reduce(func(a, e): return a + float(e.t), 0.0)
			_refresh_all())
	elif _group == "rcs" and n.has("t"):
		_num_field(g, "推力 kN", float(n.t) / 1000.0, 0.0, 1.0e7, 0.001, func(x): n["t"] = x * 1000.0)
	if _group != "rcs":
		_pick(g, "機関", RocketBuilder.ENGINES if String(c.drive) != "" else {"": RocketBuilder.ENGINES[""], "nuclear": RocketBuilder.ENGINES.nuclear},
			String(n.get("type", c.drive)), func(k): n["type"] = k)
		if String(n.get("type", c.drive)) == "gwave":
			_pick(g, "螺旋", {"0": "自動", "1": "右巻き", "-1": "左巻き"}, str(int(n.get("twist", 0))), func(k): n["twist"] = int(k))


## 噴射口の印: 口の輪と、噴く向きの円すい
func _draw_marks() -> void:
	_draw_field()
	_draw_silos()
	if c.is_empty():
		_marks.mesh = null
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var L := _length()
	for g: String in GROUPS:
		for i in c[g].size():
			var n: Dictionary = c[g][i]
			var on: bool = "%s:%d" % [g, i] == sel
			var r := maxf(float(n.r), L * 0.0035)
			var b := _aim(RocketBuilder.vec(n.d, Vector3.BACK))
			var o := RocketBuilder.vec(n.p)
			var tip := o - b.z * r * (5.0 if g == "rcs" else 3.5)
			var col := Color(HUES[g], 0.95 if on else 0.5)
			if on:
				r *= 1.4
			for k in 10:
				var p := o + b * Vector3(cos(TAU * k / 10.0), sin(TAU * k / 10.0), 0.0) * r
				var q := o + b * Vector3(cos(TAU * (k + 1) / 10.0), sin(TAU * (k + 1) / 10.0), 0.0) * r
				for v in [[p, col], [q, col], [tip, Color(col, 0.15)], [p, col], [q, col], [o, col]]:
					st.set_color(v[1])
					st.add_vertex(v[0])
	if not c.cog.is_empty():
		var o := RocketBuilder.vec(c.cog)
		for i in 3:
			for j in 3:
				if i == j:
					continue
				var a := Vector3.ZERO
				var b := Vector3.ZERO
				a[i] = L * 0.03
				b[j] = L * 0.0025
				for v in [-a - b, a - b, a + b, -a - b, a + b, -a + b]:
					st.set_color(Color(1, 1, 1, 0.95))
					st.add_vertex(o + v)
	_marks.mesh = st.commit()
