class_name ModelPanel
extends PanelContainer
## 「乗り物の設定」ページ: 3D モデルのファイルを選び、全長・向き・喫水・重さ・重心を決めて浮かべる。
## 決めたものは名前をつけて保存できる (VehicleLibrary)。左に縦に並んだ見出しで
## ページ (モデル / 寸法 / 推進・舵 / … / 保存) を切り替える。名前と保存のボタンはどのページでも見える。
## いまは船だけ。飛行機などは種類を選んで同じページで設定する (種類ごとの設定は記録の kind ごとに持つ)。
## 形から計算した値 (排水量、方形係数、GM、横揺れの周期、機関の大きさ) をここに出す。
## PC はファイル選択の窓、Android は OS のファイル選択、iPad/iPhone はファイル App の選択画面、Web はブラウザのファイル選択。

## 飛行機としてモデルのファイルが選ばれた (FlightPanel の「3Dモデルを開く」)
signal plane_picked(path: String, bytes: PackedByteArray, fname: String)
## 一覧で飛行機の記録が選ばれた
signal plane_opened(record: Dictionary)
## 種類で「飛行機」を選んで「内蔵の飛行機」を押した (「飛行機」の画面を開く)
signal plane_wanted
## 保存の一覧から飛行機を消した
signal plane_deleted(id: String)
## 種類が飛行機のときに名前を書き換えた
signal plane_renamed(text: String)
## 保存した飛行機の設定が画面の外で変わった (引き継ぎ)
signal plane_updated(record: Dictionary)
## 種類を替えた
signal kind_changed(kind: String)
## 計算が終わって船を作り直すとき (model は表示用のモデル、spec が null なら内蔵の船へ戻す)
signal ship_requested(spec: HullSpec, model: Node3D)
## 喫水線と物理の船体の表示を切り替えたとき
signal debug_toggled(on: bool)
## 明かりの強さを変えた (area_w [W] 0 = 自動, emit_scale)
signal lights_changed(area_w: float, emit_scale: float)
## 窓の光らせ方を変えた (材質はもう変えてある。まわりを照らす計算をやり直す)
signal windows_changed
## 煙突の設定が変わった (funnel_tab.funnels, funnel_tab.mt)
signal funnels_changed
## 砲・艦載機の設定が変わった
signal weapons_changed(cfg: Dictionary)
## 船橋 (ブリッジ) の目の位置が変わった (bridge_eye())
signal bridge_changed
## 元に戻す・やり直しの段数が変わった (ボタンの押せる・押せないを直す)
signal history_changed
## 回る円の直径の設定を変えた [全長の倍] (0 = 自動)
signal turn_changed(diameter: float)

## サイドスラスターの設定を変えた (SideThrusters.setup の cfg)
signal thrusters_changed(cfg: Dictionary)
signal screws_changed(cfg: Dictionary)
signal bulkheads_changed(cfg: Dictionary)
signal sails_changed(cfg: Dictionary)
signal sub_changed(cfg: Dictionary)

const ACCENT := EditorSkin.ACCENT

var model: Node3D
var analyzer: HullAnalyzer
var spec: HullSpec

var _status: Label
var _result: Label
var _len: SpinBox
var _draft: SpinBox
var _mass: SpinBox
var _kg: SpinBox
var _speed: SpinBox
var _apply: Button
var _debug: CheckBox
var _task := -1
var _pending: HullSpec
## 喫水と重さのどちらで決めるか ("" = 自動, "draft", "mass")
var _weight_mode := ""
var _file_name := ""
var _js_callback: JavaScriptObject
## 次の計算で使う設定。計算中に押されたボタンもここに積み、終わったらもう一度計算する
## (計算中の analyzer を直接書き換えると、前後反転などが取りこぼされていた)
var _want := {}
var _rerun := false
## いま設定している乗り物の記録 (VehicleLibrary の形)。rev > 0 なら保存済みで、計算のたびに上書きする
var _record := VehicleLibrary.new_record()
## 開いたとき・最後に保存したときの記録 (姉妹船へ、変えた項目だけを写すため)
var _saved := {}
## 保存した乗り物を開いたとき、モデルを読み込んだあとに使う設定
var _cfg_pending := {}
## モデルを読んでから形の計算が終わるまで true
var _settling := false
## 元に戻す・やり直し: 設定 (寸法・重さ・煙突・船橋・明かり・軸) の写しを変えるたびに積む
var _hist: Array = []
var _hist_i := -1
var _hist_key := ""
var _hist_t := 0
var _hist_busy := false
var _src_path := ""
var _src_bytes := PackedByteArray()
var _name: LineEdit
var _kind: OptionButton
## 飛行機・宇宙船。船と違い、機体の 3D とページは PlaneEditor / RocketEditor が受け持つ
const CRAFT := ["plane", "spacecraft"]
var craft_box := {}       # 種類 -> 「モデル」のページの中身
var craft_use := {}       # 種類 -> 「今開いているモデルを使う」
var _ship_rows: Array[Control] = []
## 船の種類 (航法の優先順位。NavRules.CLASSES)
var _class: OptionButton
var _ice_class: OptionButton
var _parts: Label
## 旋回径 [全長の倍] (0 = 自動)
var _turn: SpinBox
var _turn_note: Label
## サイドスラスターの設定 (空 = 自動。モデルに部品があれば付く)
var thruster_cfg := {}
## 水密隔壁の設定 (ShipFlooding.cfg)。「損傷・浸水」の画面で変える
var bulkhead_cfg := {}
## 潜水艦の設定 (空 = 自動。Ship.sub_cfg)
var sub_cfg := {}
## 帆の設定 (空 = 自動。Ship.sail_cfg)
var sail_cfg := {}
var _sub_on: CheckBox
var _sub_num := {}
var _sub_note: Label
var _thr_on := {}
var _thr_kw := {}
var _thr_note: Label
## スクリューの数・1 軸ずつの操作・後進できない軸 (ShipScrews.setup の cfg)
var screw_cfg := {}
var _scr_n: SpinBox
var _scr_split: CheckBox
var _scr_na: Array[CheckBox] = []
var _scr_note: Label
var _light_w: SpinBox
var _light_emit: SpinBox
var light_note: Label
## 窓の明かり (材質ごと)
var light_page: Control
var window_card: WindowCard
var funnel_tab: FunnelTab
var room_tab: RoomTab
var place_tab: PlaceTab
var place_page: Control
var weapon_page: Control
var room_page: Control
var weapon_tab: WeaponTab
## 汽笛・テレグラフ・舵輪 (BridgeConfig を乗り物ごとに保存)
var gear_tab: BridgeTab
var sister_tab: SisterTab
var carry_tab: CarryTab
var get_ship_length := Callable()
var _light_loading := false
var _list: VBoxContainer
var _save_status: Label
var _autoload: CheckBox
var sync: VehicleSync
var _sync_status: Label
var _sync_fields := {}
const SETTINGS := "user://settings.cfg"
## 船橋の目の位置 (モデルの座標)。null = 自動 (auto_bridge)
var bridge_model: Variant = null
## 船橋のほかに足した視点。{name, pos: [x,y,z] 目の位置, dir: [x,y,z] 向き} (どちらもモデルの座標)。乗り物と一緒に保存
var views: Array = []
const MAX_VIEWS := 12
## 設定画面で直している視点 (0 = 船橋、1〜 = views[i - 1])
var view_sel := 0
var _view_pick: OptionButton
var _view_name: LineEdit
var _view_del: Button
var _view_auto: Button
var tabs: TabContainer
const RAIL_GAP := 3
var _rail: VBoxContainer
var _rail_buttons: Array[Button] = []
var _head: HBoxContainer
var _foot: HBoxContainer
var bridge_tab: Control
var _bridge_fields := {}
var _bridge_loading := false


func _ready() -> void:
	_make_frame()
	var vb := _page("モデル", "model", [])
	_make_craft_boxes(vb)
	_name = LineEdit.new()
	_name.placeholder_text = "名前"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.custom_minimum_size = Vector2(0, 36)
	_name.text_changed.connect(func(t):
		if current_kind() in CRAFT:
			plane_renamed.emit(t)
		else:
			_record["name"] = t)
	_head.add_child(_name)
	if OS.has_feature("web"):
		_web_number_input(_name, "名前")
	_kind = OptionButton.new()
	_kind.focus_mode = Control.FOCUS_NONE
	for k in VehicleLibrary.KINDS:
		var ready: bool = k == "ship" or k in CRAFT
		_kind.add_item(VehicleLibrary.KINDS[k] + ("" if ready else "（準備中）"))
		_kind.set_item_disabled(_kind.item_count - 1, not ready)
	_kind.item_selected.connect(func(_i): _kind_changed())
	_head.add_child(_kind)
	var crow := HBoxContainer.new()
	vb.add_child(crow)
	var cl := Label.new()
	cl.text = "船の種類"
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	crow.add_child(cl)
	_class = OptionButton.new()
	_class.focus_mode = Control.FOCUS_NONE
	_class.custom_minimum_size = Vector2(0, 36)
	_class.tooltip_text = "自動操船とほかの船が、どちらが避けるかを決めるのに使います"
	for k in NavRules.CLASSES:
		_class.add_item(NavRules.CLASSES[k])
	_class.item_selected.connect(func(i):
		_set_class(NavRules.CLASSES.keys()[i])
		if not _settling and spec != null and int(_record.get("rev", 0)) > 0:
			_store_record())
	crow.add_child(_class)
	var irow := HBoxContainer.new()
	vb.add_child(irow)
	var il := Label.new()
	il.text = "氷への強さ"
	il.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	irow.add_child(il)
	_ice_class = OptionButton.new()
	_ice_class.focus_mode = Control.FOCUS_NONE
	_ice_class.custom_minimum_size = Vector2(0, 36)
	_ice_class.tooltip_text = "流氷や氷のかたまりに当たったときの傷み方と、氷を割って進む力が変わります"
	for k in SeaIce.CLASSES:
		_ice_class.add_item(SeaIce.CLASSES[k])
	_ice_class.item_selected.connect(func(i):
		_set_ice_class(SeaIce.CLASSES.keys()[i])
		if not _settling and spec != null and int(_record.get("rev", 0)) > 0:
			_store_record())
	irow.add_child(_ice_class)

	var card := _card(vb, "3Dモデルを開く")
	var open := _button("ファイルを開く…")
	open.theme_type_variation = "PrimaryButton"
	open.pressed.connect(_open_file)
	if OS.has_feature("web"):
		_setup_web_picker()
		open.button_down.connect(_open_file_web_armed)
	card.add_child(open)
	var swap := _button("モデルだけ差し替える…")
	swap.tooltip_text = "名前・重さ・煙突・視点・配置などの設定は残して、3D モデルのファイルだけを替えます"
	swap.pressed.connect(_swap_current)
	if OS.has_feature("web"):
		swap.button_down.connect(_open_file_web_armed)
	card.add_child(swap)
	_unswap_btn = _button("差し替える前のモデルに戻す")
	_unswap_btn.pressed.connect(func(): unswap(String(_record.get("id", ""))))
	_unswap_btn.visible = false
	card.add_child(_unswap_btn)
	var row := HBoxContainer.new()
	card.add_child(row)
	var back := _button("内蔵の船")
	back.pressed.connect(func():
		model = null
		spec = null
		_status.text = "内蔵の船に戻しました"
		_result.text = ""
		_set_class("power")
		_set_ice_class("none")
		_turn.set_value_no_signal(0.0)
		thruster_cfg = {}
		weapon_tab.set_cfg({})
		screw_cfg = {}
		bulkhead_cfg = {}
		sub_cfg = {}
		sail_cfg = {}
		place_tab.set_items([])
		ship_requested.emit(null, null))
	row.add_child(back)
	var subb := _button("内蔵の潜水艦")
	subb.pressed.connect(open_builtin_sub)
	row.add_child(subb)
	var newb := _button("新しく作る")
	newb.pressed.connect(func():
		_record = VehicleLibrary.new_record()
		_name.text = ""
		_set_class("power")
		_set_ice_class("none")
		_save_status.text = "新しい乗り物です。モデルを開いて設定し、保存してください。")
	row.add_child(newb)

	_status = _note(card, "")
	_status.text = "glb / gltf / fbx / dae (SketchUp の書き出し) / obj / stl / ply と、それを画像ごとまとめた .zip を読めます。" + (
		"" if OS.has_feature("mobile") or OS.has_feature("web") else
		"blend / 3ds / usd / abc / x3d などは Blender が入っていれば自動で変換します。")

	var skpb := _button("SketchUp の .skp で大きさを直す")
	skpb.tooltip_text = "古い SketchUp で書き出した .dae は、縮小した部品 (錨チェーンなど) が大きすぎることがあります。元の .skp を選ぶと直します"
	skpb.pressed.connect(func():
		_status.text = "元の SketchUp ファイル (.skp) を選んでください。縮小した部品 (錨チェーンなど) の大きさを直します。"
		_open_file())
	if OS.has_feature("web"):
		skpb.button_down.connect(_open_file_web_armed)
	card.add_child(skpb)

	var rcard := _card(vb, "モデルの向き")
	var rot := HBoxContainer.new()
	rcard.add_child(rot)
	var xcard := _card(vb, "書き出し")
	_ship_rows = [crow, irow, card.get_parent(), rcard.get_parent(), xcard.get_parent()]
	vb = _page("寸法・重さ", "size")
	var grid := _grid(_card(vb, "大きさと重さ"))
	_len = _spin(grid, "全長 [m]", 0.5, 500.0, 0.1)
	_len.value_changed.connect(func(_v): _set_dirty())
	_draft = _spin(grid, "喫水 [m]", 0.05, 30.0, 0.01)
	_draft.value_changed.connect(func(_v): _weight_mode = "draft"; _set_dirty())
	_mass = _spin(grid, "重さ [t]", 0.01, 500000.0, 0.1)
	_mass.value_changed.connect(func(_v): _weight_mode = "mass"; _set_dirty())
	_kg = _spin(grid, "重心の高さ KG [m]", 0.01, 50.0, 0.01)
	_kg.value_changed.connect(func(_v): _set_dirty())
	_kg.set_meta("user", false)
	_kg.value_changed.connect(func(_v): _kg.set_meta("user", true))
	_speed = _spin(grid, "最高速力 [ノット]", 0.5, 80.0, 0.1)
	_speed.value_changed.connect(func(_v): _set_dirty())
	_speed.set_meta("user", false)
	_speed.value_changed.connect(func(_v): _speed.set_meta("user", true))

	var flipb := _button("前後反転")
	flipb.pressed.connect(func():
		if analyzer:
			# 寸法・重さはそのまま、船首と船尾だけ入れ替える
			# 画面の全長・喫水などはそのまま (入れただけでまだ浮かべていない値も)
			var w := _ui_want() if spec else (_want if not _want.is_empty() else _auto_want())
			w["flip"] = not _want.get("flip", false)
			_want = w
			_run())
	for item in [["上下を回す", Basis(Vector3.RIGHT, PI * 0.5)], ["横に90°", Basis(Vector3.UP, PI * 0.5)]]:
		var b := _button(item[0])
		var r: Basis = item[1]
		b.pressed.connect(func():
			if analyzer:
				# 向きが変わると長さ・喫水の意味が変わるので自動に戻す
				_want = _auto_want(r * _want.get("rot", Basis.IDENTITY))
				_weight_mode = ""
				_kg.set_meta("user", false)
				_speed.set_meta("user", false)
				_run())
		rot.add_child(b)
	rot.add_child(flipb)
	var exp := _button("モデルと設定を書き出す")
	exp.pressed.connect(_export)
	xcard.add_child(exp)

	_apply = _button("この設定で浮かべる")
	_apply.theme_type_variation = "PrimaryButton"
	_apply.size_flags_stretch_ratio = 1.9
	_apply.pressed.connect(_apply_settings)

	_debug = CheckBox.new()
	_debug.text = "喫水線と物理の船体を表示"
	_debug.focus_mode = Control.FOCUS_NONE
	_debug.toggled.connect(func(on): debug_toggled.emit(on))
	vb.add_child(_debug)

	_result = _note(_card(vb, "形から計算した値"), "モデルを開くと、排水量や安定性がここに出ます。")

	vb = _page("推進・舵", "prop")
	card = _card(vb, "旋回")
	var tg := _grid(card)
	_turn = _spin(tg, "回る円の直径 [全長の何倍]\n(0 = 自動)", 0.0, 10.0, 0.1)
	_turn.value_changed.connect(func(_v): _turn_edited())
	_turn_note = _note(card, "")
	_make_screw_ui(_card(vb, "スクリュー"))
	_make_thruster_ui(_card(vb, "サイドスラスター"))
	_parts = _note(_card(vb, "付いている部品"), "モデルを開くと、形から決めたスクリューと舵がここに出ます。\n"
		+ "（位置・大きさをここで変えられるようにする予定です）")

	_make_sub_ui(_card(_page("潜水艦", "sub"), "潜水艦・魚雷"))

	vb = _page("水密区画", "rooms")
	room_page = vb.get_parent()
	room_tab = RoomTab.new(self)
	vb.add_child(room_tab)
	room_tab.changed.connect(set_bulkheads)

	vb = _page("明かり", "light")
	light_page = vb.get_parent()
	window_card = WindowCard.new(self, true)
	_card(vb, "窓の明かり").add_child(window_card)
	window_card.changed.connect(func():
		windows_changed.emit()
		_lights_edited())
	card = _card(vb, "モデルの明かり")
	var lg := _grid(card)
	_light_w = _spin(lg, "エリアライト 1 つの強さ [W]\n(0 = 自動)", 0.0, 100000.0, 1.0)
	_light_emit = _spin(lg, "光る面の照明の強さ [倍]\n(1 = 自動の明るさ)", 0.0, 100.0, 0.05)
	_light_emit.value = 1.0
	_light_w.value_changed.connect(func(_v): _lights_edited())
	_light_emit.value_changed.connect(func(_v): _lights_edited())
	light_note = _note(card, "名前に「エリア」「Area」「Light」「ライト」「Lamp」を含む Empty がエリアライトになります "
		+ "(Blender と同じワット数。Empty にカスタムプロパティ power を付けるとその値)。光る材質の面も照明になります。"
		+ "ここは 100% のときの強さで、乗り物と一緒に保存されます。")

	vb = _page("配置", "place")
	place_page = vb.get_parent()
	place_tab = PlaceTab.new(self)
	vb.add_child(place_tab)
	place_tab.changed.connect(_fittings_edited)

	vb = _page("煙突", "funnel")
	funnel_tab = FunnelTab.new(self)
	vb.add_child(funnel_tab)
	funnel_tab.changed.connect(_funnels_edited)

	vb = _page("砲・艦載機", "gun")
	weapon_page = vb.get_parent()
	weapon_tab = WeaponTab.new(self)
	vb.add_child(weapon_tab)
	weapon_tab.changed.connect(_weapons_edited)

	vb = _page("音・操船", "horn")
	gear_tab = BridgeTab.new()
	gear_tab.get_length = func(): return float(get_ship_length.call()) if get_ship_length.is_valid() else 50.0
	vb.add_child(gear_tab)

	vb = _page("視点", "view")
	bridge_tab = vb.get_parent()
	var vrow := HBoxContainer.new()
	vb.add_child(vrow)
	_view_pick = OptionButton.new()
	_view_pick.focus_mode = Control.FOCUS_NONE
	_view_pick.custom_minimum_size = Vector2(0, 40)
	_view_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_pick.clip_text = true
	_view_pick.item_selected.connect(func(i):
		view_sel = i
		_refresh_bridge()
		bridge_changed.emit())
	vrow.add_child(_view_pick)
	var add_v := _button("＋ 視点を追加")
	add_v.pressed.connect(func():
		if spec == null:
			_save_status.text = "先に 3D モデルを開いてください。"
			return
		# 甲板の真ん中に立った人の目から始めて、数字やギズモで動かしてもらう
		var i := add_view(Vector3(0.0, spec.freeboard + 1.7, 0.0), Vector3.FORWARD)
		if i > 0:
			view_sel = i
			_refresh_bridge()
			bridge_changed.emit())
	vrow.add_child(add_v)
	_view_name = LineEdit.new()
	_view_name.placeholder_text = "視点の名前"
	_view_name.max_length = 20
	_view_name.custom_minimum_size = Vector2(0, 36)
	_view_name.text_changed.connect(func(t): rename_view(view_sel, t))
	vb.add_child(_view_name)
	if OS.has_feature("web"):
		_web_number_input(_view_name, "視点の名前")
	var bg := _grid(vb)
	for d in [["fwd", "前後 [m]\n(+ = 船首側)"], ["side", "左右 [m]\n(+ = 右舷)"], ["y", "目の高さ [m]\n(喫水線から)"],
			["yaw", "向き [度]\n(0 = 船首、+ = 右)"]]:
		var sp := _spin(bg, d[1], -3000.0, 3000.0, 0.1)
		sp.value_changed.connect(func(_v): _bridge_spun())
		_bridge_fields[d[0]] = sp
	var auto_b := _button("自動に戻す")
	auto_b.pressed.connect(func():
		bridge_model = null
		_bridge_edited(true))
	vb.add_child(auto_b)
	_view_auto = auto_b
	_view_del = _button("この視点を削除")
	_view_del.pressed.connect(func(): remove_view(view_sel))
	vb.add_child(_view_del)
	_note(vb, "シミュレーターの「視点」ボタン・V キーで切り替える、船の上の視点の目の位置です。船橋のほかに 12 個まで足せます。"
		+ "右の 3D の水色の玉と矢印 (ギズモ) を引いても動かせます (三角が向き)。乗り物と一緒に保存されます。"
		+ "シミュレーターの「視点」の右の「▼」からは、今見えているままの視点を足せます。")
	_load_default_views()

	sister_tab = SisterTab.new(self)
	_page("姉妹船", "sister").add_child(sister_tab)
	carry_tab = CarryTab.new(self)
	_page("引き継ぎ", "carry", []).add_child(carry_tab)

	vb = _page("保存・一覧", "save", [])
	var save := _button("保存")
	save.pressed.connect(func(): _save(false))
	_foot.add_child(save)
	_foot.add_child(_apply)
	card = _card(vb, "保存した乗り物")
	var save_as := _button("今の乗り物を別の名前で保存")
	save_as.pressed.connect(func(): _save(true))
	card.add_child(save_as)
	_ship_rows.append(save_as)
	_autoload = CheckBox.new()
	_autoload.text = "起動したときに前回の乗り物を開く"
	_autoload.focus_mode = Control.FOCUS_NONE
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	_autoload.button_pressed = cf.get_value("vehicle", "autoload", false)
	_autoload.toggled.connect(func(on): _set_setting("autoload", on))
	card.add_child(_autoload)
	_list = VBoxContainer.new()
	card.add_child(_list)
	_note(card, "保存した乗り物は、開くたびに設定がそのまま戻ります。保存したあとの変更は自動で上書きします。「差し替え」は、設定を残したまま船のモデルのファイルだけを新しくします。飛行機・宇宙船は、開いてから「モデル」のページの「モデルだけ差し替える…」で替えられます。")
	# 飛行機は別の画面 (Flight) で保存するので、一覧を出すたびに読み直す
	_list.visibility_changed.connect(func():
		if _list.is_visible_in_tree():
			_refresh_list())
	card = _card(vb, "まとめて控えを取る")
	var zrow := HBoxContainer.new()
	card.add_child(zrow)
	var zout := _button("ZIP に書き出す")
	zout.pressed.connect(_export_all)
	zrow.add_child(zout)
	var zin := _button("ZIP から読み込む")
	zin.pressed.connect(_open_file)
	if OS.has_feature("web"):
		zin.button_down.connect(_open_file_web_armed)
	zrow.add_child(zin)
	_note(card, "保存した乗り物を全部、モデルごと 1 つの .zip にまとめます。控えや別のデバイスへの引っ越しに使えます。読み込むときは、このデバイスの方が新しい乗り物は上書きしません。")
	_make_sync_ui(_card(vb, "デバイス間の同期"))
	_refresh_list()
	_set_inputs_enabled(false)
	_show_pages()


## 自動の船橋の目の位置 (船の座標、前 = -Z): 前から全長の 1/4 (客船・昔の大型船の船橋の辺り。
## 短い船は真ん中寄り)、高さは甲板 + 全長に応じた分 (タイタニック級で水面から約 20 m)
static func auto_bridge(loa: float, freeboard: float) -> Vector3:
	var z := -0.25 * loa if loa > 40.0 else -0.1 * loa
	return Vector3(0.0, freeboard + clampf(0.035 * loa, 1.8, 12.0), z)


## 船橋の目の位置 (船の座標)。自動なら Vector3.INF
func bridge_eye() -> Vector3:
	if spec == null:
		return Vector3.INF
	if bridge_model == null:
		return auto_bridge(spec.length_overall, spec.freeboard)
	return spec.model_transform * (bridge_model as Vector3)


func is_bridge_auto() -> bool:
	return bridge_model == null


## モデルの座標 → 船の座標 (モデルを開いていない最初の船は同じ)
func _view_xf() -> Transform3D:
	return spec.model_transform if spec else Transform3D.IDENTITY


func view_name(i: int) -> String:
	if i <= 0 or i > views.size():
		return "船橋"
	var n := String(views[i - 1].get("name", "")).strip_edges()
	return n if n != "" else "視点 %d" % i


## i 番目の視点 (1〜) の目の位置と向き (船の座標)
func view_eye(i: int) -> Vector3:
	return _view_xf() * _v3(views[i - 1].get("pos", []), Vector3.ZERO)


func view_dir(i: int) -> Vector3:
	var d := _view_xf().basis * _v3(views[i - 1].get("dir", []), Vector3.ZERO)
	return d.normalized() if d.length() > 1e-6 else Vector3.FORWARD


static func _v3(a, def: Vector3) -> Vector3:
	return Vector3(a[0], a[1], a[2]) if a is Array and a.size() == 3 else def


## 視点を足す (船の座標)。番号 (1〜) を返す。いっぱいなら 0
func add_view(eye: Vector3, dir: Vector3) -> int:
	if views.size() >= MAX_VIEWS:
		return 0
	var used := {}
	for i in views.size():
		used[view_name(i + 1)] = true
	var n := 1
	while used.has("視点 %d" % n):
		n += 1
	views.append({"name": "視点 %d" % n})
	_put_view(views.size(), eye, dir)
	_bridge_edited(true)
	return views.size()


func set_view(i: int, eye: Vector3, dir: Vector3, save: bool) -> void:
	if i < 1 or i > views.size():
		return
	_put_view(i, eye, dir)
	_bridge_edited(save)


func _put_view(i: int, eye: Vector3, dir: Vector3) -> void:
	var inv := _view_xf().affine_inverse()
	var p := inv * eye
	var d := (inv.basis * dir).normalized()
	views[i - 1]["pos"] = [p.x, p.y, p.z]
	views[i - 1]["dir"] = [d.x, d.y, d.z]


func rename_view(i: int, text: String) -> void:
	if i < 1 or i > views.size() or String(views[i - 1].get("name", "")) == text:
		return
	views[i - 1]["name"] = text
	Glyphs.can_show(text)
	_bridge_edited(true)


func remove_view(i: int) -> void:
	if i < 1 or i > views.size():
		return
	views.remove_at(i - 1)
	if view_sel >= i:
		view_sel -= 1
	_bridge_edited(true)


## 視点が次に開いたときも残るか (保存していないモデルは残らない)
func views_kept() -> bool:
	return model == null or int(_record.get("rev", 0)) > 0


## モデルを開いていない最初の船の視点は、乗り物の記録が無いのでここに覚える
func _load_default_views() -> void:
	var cf := ConfigFile.new()
	if cf.load("user://bridge_view.cfg") == OK:
		views = cf.get_value("views", "default", [])


func _save_default_views() -> void:
	var cf := ConfigFile.new()
	cf.load("user://bridge_view.cfg")
	cf.set_value("views", "default", views)
	cf.save("user://bridge_view.cfg")


## 設定画面で選んでいる視点の目の位置・向き (船の座標)
func sel_eye() -> Vector3:
	return view_eye(view_sel) if spec and view_sel > 0 else bridge_eye()


func sel_dir() -> Vector3:
	return view_dir(view_sel) if view_sel > 0 else Vector3.FORWARD


func set_sel_eye(p: Vector3, save: bool) -> void:
	if view_sel > 0:
		set_view(view_sel, p, view_dir(view_sel), save)
	else:
		set_bridge_eye(p, save)


## 船橋の目の位置を、ギズモ・数字で動かした (船の座標)
func set_bridge_eye(p: Vector3, save: bool) -> void:
	if spec == null:
		return
	bridge_model = spec.model_transform.affine_inverse() * p
	_bridge_edited(save)


func _bridge_spun() -> void:
	if _bridge_loading:
		return
	var p := Vector3(_bridge_fields["side"].value, _bridge_fields["y"].value, -_bridge_fields["fwd"].value)
	if view_sel == 0:
		set_bridge_eye(p, true)
		return
	# 上下の向きはそのまま、左右の向きだけ数字に合わせる
	var pitch := asin(clampf(view_dir(view_sel).y, -1.0, 1.0))
	var yaw := -deg_to_rad(_bridge_fields["yaw"].value)
	set_view(view_sel, p, Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3.FORWARD, true)


func _refresh_bridge() -> void:
	view_sel = clampi(view_sel, 0, views.size())
	_view_pick.clear()
	for i in views.size() + 1:
		_view_pick.add_item(view_name(i))
	_view_pick.select(view_sel)
	_view_name.visible = view_sel > 0
	if view_sel > 0 and _view_name.text != String(views[view_sel - 1].get("name", "")):
		_view_name.text = String(views[view_sel - 1].get("name", ""))
	_view_del.visible = view_sel > 0
	_view_auto.visible = view_sel == 0
	_bridge_fields["yaw"].editable = view_sel > 0
	var d := sel_dir()
	_bridge_fields["yaw"].set_value_no_signal(rad_to_deg(atan2(d.x, -d.z)))
	var e := sel_eye()
	if not e.is_finite():
		return
	_bridge_loading = true
	_bridge_fields["fwd"].set_value_no_signal(-e.z)
	_bridge_fields["side"].set_value_no_signal(e.x)
	_bridge_fields["y"].set_value_no_signal(e.y)
	_bridge_loading = false


func _bridge_record() -> Array:
	if bridge_model == null:
		return []
	var v: Vector3 = bridge_model
	return [v.x, v.y, v.z]


func _set_bridge_from(r: Dictionary) -> void:
	var a: Array = r.get("bridge", [])
	bridge_model = Vector3(a[0], a[1], a[2]) if a.size() == 3 else null
	views = r.get("views", []).duplicate(true)


func _bridge_edited(save: bool) -> void:
	_refresh_bridge()
	bridge_changed.emit()
	if save:
		_hist_push("bridge")
	if save and spec == null and model == null:
		_save_default_views()
	if save and int(_record.get("rev", 0)) > 0 and spec \
			and (_record.get("bridge", []) != _bridge_record() or _record.get("views", []) != views):
		_record["bridge"] = _bridge_record()
		_record["views"] = views.duplicate(true)
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


func light_settings() -> Dictionary:
	var d := {"area_w": _light_w.value, "emit_scale": _light_emit.value}
	d.merge(WindowCard.from_lights(window_card.cfg))
	return d


func _set_light_inputs(r: Dictionary) -> void:
	var l: Dictionary = r.get("lights", {})
	_light_loading = true
	_light_w.value = float(l.get("area_w", 0.0))
	_light_emit.value = float(l.get("emit_scale", 1.0))
	_light_loading = false
	window_card.set_model(model)
	window_card.set_cfg(l)
	if model:
		WindowGlow.apply(model, window_card.cfg)


## 設定画面のギズモで舵・スクリューの回す軸を直した: 保存済みなら保存し、シミュレーターの船にも使う
func axes_edited() -> void:
	if spec == null or model == null:
		return
	_hist_push("axes")
	if int(_record.get("rev", 0)) > 0 and _record.get("axes", {}) != ShipAppendages.overrides_to_dict(model):
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]
	ship_requested.emit(spec, model)


## 回る円の直径 (旋回径) の設定 [全長の倍]。0 = 自動
func turn_diameter() -> float:
	return _turn.value


## 船が計算した旋回径を出す
func show_turn(s: Ship) -> void:
	var t := s.turn_result
	var L := s.hull_length
	var txt := "全速で舵をいっぱいに切ったとき: 直径 %.1f 倍 = %.0f m (半径 %.0f m)" % [t.x, t.x * L, 0.5 * t.x * L]
	if s.turn_diameter > 0.0:
		txt += "\n自動なら %.1f 倍" % t.y
		if absf(t.x - s.turn_diameter) > 0.05 * s.turn_diameter:
			txt += "。この船では %.1f 倍にはできないので、いちばん近い値にしました" % s.turn_diameter
	_turn_note.text = txt


func _turn_edited() -> void:
	turn_changed.emit(_turn.value)
	_hist_push("turn")
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and float(_record.get("turn_diameter", 0.0)) != _turn.value:
		_record["turn_diameter"] = _turn.value
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## サイドスラスター: 船首・船尾それぞれ、付けるかどうかと出力
func _make_thruster_ui(vb: VBoxContainer) -> void:
	var g := _grid(vb)
	for k: String in SideThrusters.KEYS:
		var on := CheckBox.new()
		on.text = "付ける"
		on.focus_mode = Control.FOCUS_NONE
		var l := Label.new()
		l.text = SideThrusters.LABELS[k]
		l.add_theme_font_size_override("font_size", 14)
		g.add_child(l)
		g.add_child(on)
		on.toggled.connect(func(v): set_thruster(k, v))
		_thr_on[k] = on
		_thr_kw[k] = _spin(g, "　出力 [kW] (0 = 自動)", 0.0, SideThrusters.MAX_KW, 1.0)
		(_thr_kw[k] as SpinBox).value_changed.connect(func(v): _thruster_edit({k + "_kw": v}))
	_thr_note = _note(vb, "")


func set_thruster(key: String, on: bool) -> void:
	_thruster_edit({key: on})


func _thruster_edit(change: Dictionary) -> void:
	var c := {"bow_kw": _thr_kw["bow"].value, "stern_kw": _thr_kw["stern"].value}
	for k: String in SideThrusters.KEYS:
		c[k] = _thr_on[k].button_pressed
	c.merge(change, true)
	_put_thrusters(c)


func _put_thrusters(c: Dictionary) -> void:
	thruster_cfg = c
	thrusters_changed.emit(c)
	_hist_push("thrusters")
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and _record.get("thrusters", {}) != c:
		_record["thrusters"] = c
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


func set_bulkheads(c: Dictionary) -> void:
	bulkhead_cfg = c
	bulkheads_changed.emit(c)
	_hist_push("bulkheads")
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and _record.get("bulkheads", {}) != c:
		_record["bulkheads"] = c.duplicate(true)
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


func set_sails(c: Dictionary) -> void:
	sail_cfg = c
	sails_changed.emit(c)
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and _record.get("sails", {}) != c:
		_record["sails"] = c.duplicate()
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## 船に付いたスラスターを画面に出す
func show_thrusters(s: Ship) -> void:
	var r := s.thrusters.resolved(thruster_cfg)
	var txt := "自動の出力はこの船で %.0f kW です。" % s.thrusters.auto_kw
	for k: String in SideThrusters.KEYS:
		_thr_on[k].set_pressed_no_signal(r[k])
		_thr_kw[k].set_value_no_signal(r[k + "_kw"])
		var u := s.thrusters.get_unit(k)
		if u:
			txt += "\n%s: %.0f kW、横へ押す力 約 %.1f トン" % [SideThrusters.LABELS[k], u.kw, u.kw * SideThrusters.N_PER_KW / 9806.65]
	_thr_note.text = txt + "\n船が止まっているときに一番よく効き、7 ノットほどで効かなくなります。名前に「スラスター」「thruster」を含む部品があれば、その場所に付きます。"


## スクリュー: 数、1 軸ずつの操作、軸ごとに後進できるか
func _make_screw_ui(vb: VBoxContainer) -> void:
	var g := _grid(vb)
	_scr_n = _spin(g, "スクリューの軸の数 (0 = 自動)", 0.0, ShipScrews.MAX_N, 1.0)
	_scr_n.value_changed.connect(func(v): _screw_edit({"n": v}))
	_scr_split = _screw_check(vb, "1 軸ずつ操作する (テレグラフの右にレバーを出す)")
	_scr_split.toggled.connect(func(v): set_split(v))
	for i in ShipScrews.MAX_N:
		var c := _screw_check(vb, "")
		c.toggled.connect(func(_v): _screw_edit({"no_astern": _scr_na.map(func(b): return b.button_pressed)}))
		_scr_na.append(c)
	_scr_note = _note(vb, "")


func _screw_check(vb: VBoxContainer, text: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.add_theme_font_size_override("font_size", 14)
	vb.add_child(c)
	return c


func set_split(on: bool) -> void:
	_screw_edit({"split": on})


func _screw_edit(change: Dictionary) -> void:
	var c := screw_cfg.duplicate(true)
	c.merge(change, true)
	_put_screws(c)


func _put_screws(c: Dictionary) -> void:
	screw_cfg = c
	screws_changed.emit(c)
	_hist_push("screws")
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and var_to_str(_record.get("screws", {})) != var_to_str(c):
		_record["screws"] = c
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## 船に付いたスクリューの軸を画面に出す
func show_screws(s: Ship) -> void:
	var n := s.screws.units.size()
	_scr_n.set_value_no_signal(float(screw_cfg.get("n", 0)))
	_scr_split.set_pressed_no_signal(s.screws.split)
	_scr_split.disabled = n < 2
	for i in _scr_na.size():
		_scr_na[i].visible = i < n
		_scr_na[i].text = "%s後進できない" % ("" if n == 1 else ("「%s」の軸は" % ShipScrews.name_of(i, n)))
		_scr_na[i].set_pressed_no_signal(i < n and not s.screws.units[i].reverse)
	_scr_note.text = "今は %d 軸です。数を変えても、推力の合計と最高速力は変わりません。後進できない軸は、後進の指令で止まるだけになります (タービン船の中央の軸など)。" % n


## 内蔵の潜水艦で走る
func open_builtin_sub() -> void:
	var m := SubBuilder.build()
	var s := SubBuilder.analyze(m)
	if s == null:
		m.free()
		return
	model = null
	spec = null
	_status.text = "内蔵の潜水艦にしました（上の「潜水艦」で潜航・ソナー・魚雷）"
	_result.text = describe(s)
	_set_class("power")
	_set_ice_class("none")
	_turn.set_value_no_signal(0.0)
	thruster_cfg = {}
	screw_cfg = {}
	sub_cfg = {"on": true, "max_depth": 220.0}
	ship_requested.emit(s, m)


## 潜水艦として扱うか・潜れる深さ・発射管の数・潜望鏡の長さ
func _make_sub_ui(vb: VBoxContainer) -> void:
	_sub_on = CheckBox.new()
	_sub_on.text = "潜水艦として潜れるようにする"
	_sub_on.focus_mode = Control.FOCUS_NONE
	_sub_on.toggled.connect(func(v): _sub_edit({"on": v}))
	vb.add_child(_sub_on)
	var g := _grid(vb)
	_sub_num["max_depth"] = _spin(g, "安全潜航深度 [m] (0 = 300)", 0.0, 1000.0, 10.0)
	_sub_num["scope_len"] = _spin(g, "潜望鏡の伸びる長さ [m]\n(0 = 自動)", 0.0, 20.0, 0.5)
	_sub_num["tubes"] = _spin(g, "発射管の数 (0 = 自動)\n(部品があれば部品のとおり)", 0.0, 12.0, 1.0)
	for k: String in _sub_num:
		(_sub_num[k] as SpinBox).value_changed.connect(func(v): _sub_edit({k: v}))
	_sub_note = _note(vb, "")


func _sub_edit(change: Dictionary) -> void:
	var c := {"on": _sub_on.button_pressed}
	for k: String in _sub_num:
		c[k] = (_sub_num[k] as SpinBox).value
	c.merge(change, true)
	_put_sub(c)
	if change.has("on") and spec != null and analyzer != null and analyzer.submarine != bool(change.on):
		var w := _ui_want()
		w["draft"] = 0.0   # 喫水も自動で決め直す
		w["mass_t"] = 0.0
		_want = w
		_run()   # 船体とみなす範囲 (丸い船体の上まで) が変わる


func _put_sub(c: Dictionary) -> void:
	sub_cfg = c
	sub_changed.emit(c)
	_hist_push("sub")
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and _record.get("sub", {}) != c:
		_record["sub"] = c
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## 今の船の潜水艦の設定と、モデルで見つけた部品を出す
func show_sub(s: Ship) -> void:
	_sub_on.set_pressed_no_signal(s.sub.on)
	for k: String in _sub_num:
		(_sub_num[k] as SpinBox).set_value_no_signal(float(sub_cfg.get(k, 0.0)))
	var p := s.sub_parts
	var txt := "モデルから見つけた部品: 発射管 %d 本、潜望鏡 %d 本、潜舵・横舵 %d 枚" % [p.tubes.size(), p.scopes.size(), p.planes.size()]
	for t in p.tubes:
		var a := int(round(rad_to_deg(atan2(t.dir.x, -t.dir.z))))
		txt += "\n・%s（%s）" % [t.label, "前向き" if absi(a) < 15 else ("後ろ向き" if absi(a) > 165 else "%s %d°" % ["右" if a > 0 else "左", absi(a)])]
	_sub_note.text = txt + ("\n\n部品の名前で見つけます（宇宙船シミュレーターの砲と同じ決まり）。"
		+ "発射管は「1番魚雷発射管」「torpedo tube」、潜望鏡は「潜望鏡」「periscope」、舵は「潜舵」「横舵」「bow plane」「stern plane」。"
		+ "ボーンか Empty なら、その位置が管の口、ボーンの向き (+Y) が撃つ向きです。潜望鏡・潜舵・横舵があるか、名前に「潜水艦」「submarine」があると、自動で潜水艦になります。")


func _lights_edited() -> void:
	if _light_loading:
		return
	lights_changed.emit(_light_w.value, _light_emit.value)
	_hist_push("lights")
	var l := light_settings()
	if int(_record.get("rev", 0)) > 0 and spec and _record.get("lights", {}) != l:
		_record["lights"] = l
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


func _funnels_edited(save: bool) -> void:
	funnels_changed.emit()
	if save:
		_hist_push("funnel%d" % funnel_tab.sel)
	if save and int(_record.get("rev", 0)) > 0 and spec and _record.get("funnels", []) != funnel_tab.funnels:
		_record["funnels"] = funnel_tab.funnels.duplicate(true)
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## 「配置」で置いた物が変わった。船には設定の画面を閉じるときにまとめて付ける (places_dirty)
var places_dirty := false


func _fittings_edited(save: bool) -> void:
	if spec == null:
		return
	place_tab.apply_to_spec(spec)
	places_dirty = true
	if not save or _task >= 0:
		return   # 重心の高さも変えたときは、計算が終わると保存と履歴への追加をする
	_hist_push("fittings")
	if not _settling and int(_record.get("rev", 0)) > 0 and var_to_str(_record.get("fittings", [])) != var_to_str(place_tab.items):
		_record["fittings"] = place_tab.items.duplicate(true)
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## 設定の画面を閉じる: 置いた物を船に付ける
func apply_places() -> void:
	if places_dirty and spec and model and _task < 0:
		ship_requested.emit(spec, model)
	places_dirty = false


## 重心の高さ KG [m] (竜骨から) を決めて計算し直す
func set_kg(v: float) -> void:
	if analyzer == null or spec == null or absf(v - spec.kg) < 0.01:
		return
	_kg.set_value_no_signal(v)
	_kg.set_meta("user", true)
	_want = _ui_want()
	_run()


## モデルを船の座標の向き d だけ回し、up [m] だけ持ち上げる (持ち上げると喫水が減る)
func turn_model(d: Basis, up: float) -> void:
	if analyzer == null or spec == null:
		return
	var w := _ui_want()
	var ang := d.get_rotation_quaternion().get_angle()
	if ang > 0.001:
		w["rot"] = analyzer.turned_rotation(d, spec.model_transform.basis)
		if ang < deg_to_rad(20.0):
			w["keep"] = true
		else:
			# 大きく回すと長さ・喫水の意味が変わるので自動に戻す
			w = _auto_want(w["rot"])
			w["flip"] = _want.get("flip", false)
			w["rule"] = _want.get("rule", 1)
			_weight_mode = ""
			_kg.set_meta("user", false)
	if absf(up) > 0.001:
		w["draft"] = clampf(spec.draft - up, 0.02 * spec.depth, 0.98 * spec.depth)
		w["mass_t"] = 0.0
		_weight_mode = "draft"
	_want = w
	_run()


func _weapons_edited(c: Dictionary) -> void:
	weapons_changed.emit(c)
	_hist_push("weapons")
	if not _settling and int(_record.get("rev", 0)) > 0 and spec and var_to_str(_record.get("weapons", {})) != var_to_str(c):
		_record["weapons"] = c.duplicate(true)
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]


## モデルの範囲 (船の座標)
## 汽笛・テレグラフ・舵輪が変わった: 保存してある乗り物なら記録し直す
func gear_changed() -> void:
	if gear_tab:
		gear_tab.refresh()
	if _settling or spec == null or int(_record.get("rev", 0)) <= 0:
		return
	if _record.get("gear", {}) != BridgeConfig.to_dict():
		_store_record()


func model_box() -> AABB:
	var box := AABB()
	var first := true
	if model and spec:
		for mi in model.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh == null:
				continue
			var b: AABB = spec.model_transform * _to_root(model, mi) * mi.mesh.get_aabb()
			box = b if first else box.merge(b)
			first = false
	return box if not first else AABB(Vector3(-2, -1, -6), Vector3(4, 4, 12))


## 画面の枠: 左に見出し、右に上から 名前と種類 / ページ / お知らせと保存のボタン
func _make_frame() -> void:
	theme = EditorSkin.theme()
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 8)
	add_child(cols)
	var rs := ScrollContainer.new()
	rs.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rs.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	rs.scroll_deadzone = 8
	cols.add_child(rs)
	_rail = VBoxContainer.new()
	_rail.custom_minimum_size.x = 104
	_rail.add_theme_constant_override("separation", RAIL_GAP)
	rs.add_child(_rail)
	rs.resized.connect(_fit_rail)
	cols.add_child(VSeparator.new())
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 7)
	cols.add_child(body)
	_head = HBoxContainer.new()
	body.add_child(_head)
	tabs = TabContainer.new()
	tabs.tabs_visible = false
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.tab_changed.connect(_mark_rail)
	body.add_child(tabs)
	_save_status = _note(body, "まだ保存していません。")
	_save_status.max_lines_visible = 3
	_save_status.add_theme_color_override("font_color", ACCENT)
	_foot = HBoxContainer.new()
	body.add_child(_foot)


## 見出しとページを 1 つ足す。kinds: このページを出す乗り物の種類 (VehicleLibrary.KINDS のキー。空 = どの種類でも)。
## content はページいっぱいに広がるので、長いものは自分でスクロールさせる
func add_page(title: String, icon: String, content: Control, kinds: Array = ["ship"]) -> void:
	content.set_meta("kinds", kinds)
	var b := Button.new()
	b.text = title
	b.icon = EditorSkin.icon(icon)
	b.theme_type_variation = "NavButton"
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	b.pressed.connect(func():
		tabs.current_tab = content.get_index()
		_mark_rail(tabs.current_tab))  # 開いているページの見出しをもう一度押しても、選ばれたままにする
	_rail.add_child(b)
	_rail_buttons.append(b)
	# 最初のページを足すと tab_changed がすぐ出るので、ボタンを先に用意しておく
	tabs.add_child(content)
	_mark_rail(tabs.current_tab)
	_show_pages()


func _mark_rail(cur: int) -> void:
	for i in _rail_buttons.size():
		_rail_buttons[i].set_pressed_no_signal(i == cur)


## 今選んでいる乗り物の種類 ("ship", "plane"…)
func current_kind() -> String:
	return VehicleLibrary.KINDS.keys()[maxi(_kind.selected, 0)] if _kind else "ship"


## 種類に合うページの見出しだけを出す。開いていたページが消えたら先頭へ移る
func _show_pages() -> void:
	var k := current_kind()
	var first := -1
	for i in _rail_buttons.size():
		var ks: Array = tabs.get_tab_control(i).get_meta("kinds", [])
		_rail_buttons[i].visible = ks.is_empty() or k in ks
		if first < 0 and _rail_buttons[i].visible:
			first = i
	if first >= 0 and not _rail_buttons[tabs.current_tab].visible:
		tabs.current_tab = first
	_fit_rail()


## 見出しの高さ: 全部が一度に見えるように縮める (指で押せる大きさまで。それでも入らなければスクロール)
func _fit_rail() -> void:
	var n := _rail_buttons.filter(func(b): return b.visible).size()
	if n == 0:
		return
	var h := (_rail.get_parent() as Control).size.y
	var bh := clampf(floorf((h + RAIL_GAP) / n) - RAIL_GAP, 34.0, 46.0)
	for b in _rail_buttons:
		b.custom_minimum_size.y = bh


## スクロールするページを足し、中身を入れる箱を返す
func _page(title: String, icon: String, kinds: Array = ["ship"]) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.scroll_deadzone = 8
	scroll.get_v_scroll_bar().custom_minimum_size.x = 16  # 指でつかめる太さ
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 8)
	scroll.add_child(vb)
	add_page(title, icon, scroll, kinds)
	return vb


## 見出し付きの囲み。中身を入れる箱を返す (囲みごと隠すときは get_parent())
func _card(vb: Control, title: String) -> VBoxContainer:
	var pc := PanelContainer.new()
	pc.theme_type_variation = "CardPanel"
	pc.mouse_filter = Control.MOUSE_FILTER_PASS
	vb.add_child(pc)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	pc.add_child(v)
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", ACCENT)
	v.add_child(l)
	return v


func _grid(vb: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 8)
	g.add_theme_constant_override("v_separation", 6)
	vb.add_child(g)
	return g


func _note(vb: Container, text: String) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(180, 0)
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.74, 0.83, 0.9))
	l.text = text
	vb.add_child(l)
	return l


## デバイス間の同期 (Supabase)。ログインは 1 度だけ (覚えておく)。
func _make_sync_ui(vb: VBoxContainer) -> void:
	sync = VehicleSync.new()
	add_child(sync)
	_sync_status = _note(vb, "")
	sync.status_changed.connect(func(x): if x != "": _sync_status.text = x)
	sync.library_changed.connect(_refresh_list)
	var c := sync.client
	for item in [["url", "Supabase の URL", c.url, SupabaseClient.BUILTIN_URL == ""],
			["key", "公開キー (anon / publishable)", c.key, SupabaseClient.BUILTIN_KEY == ""],
			["email", "メール", c.email, true], ["password", "パスワード", "", true]]:
		if not item[3]:
			continue
		var le := LineEdit.new()
		le.placeholder_text = item[1]
		le.text = item[2]
		le.secret = item[0] == "password"
		le.custom_minimum_size = Vector2(0, 36)
		vb.add_child(le)
		if OS.has_feature("web"):
			_web_number_input(le, item[1])
		_sync_fields[item[0]] = le
	var row := HBoxContainer.new()
	vb.add_child(row)
	for b in [["ログイン", false], ["新規登録", true]]:
		var btn := _button(b[0])
		var up: bool = b[1]
		btn.pressed.connect(func(): _login(up))
		row.add_child(btn)
	var now := _button("今すぐ同期")
	now.pressed.connect(sync.sync)
	row.add_child(now)
	_update_sync_label()
	# 起動直後は読み込みで忙しいので、少し待ってから同期する
	get_tree().create_timer(8.0, true).timeout.connect(sync.sync)


func _update_sync_label() -> void:
	var c := sync.client
	if not c.configured():
		_sync_status.text = "Supabase の URL と公開キーを入れ、メールとパスワードで登録すると、ほかのデバイスと保存した乗り物が同じになります。"
	elif c.logged_in():
		_sync_status.text = "%s でログイン中。保存すると自動で同期します。" % c.email
	else:
		_sync_status.text = "メールとパスワードでログイン (初めてなら新規登録) してください。"


func _login(sign_up: bool) -> void:
	var c := sync.client
	if _sync_fields.has("url"):
		c.url = _sync_fields["url"].text.strip_edges().trim_suffix("/")
	if _sync_fields.has("key"):
		c.key = _sync_fields["key"].text.strip_edges()
	c.save_settings()
	if not c.configured():
		_update_sync_label()
		return
	_sync_status.text = "ログイン中…"
	var err := await c.login(_sync_fields["email"].text.strip_edges(), _sync_fields["password"].text, sign_up)
	_sync_fields["password"].text = ""
	if err != "":
		_sync_status.text = err
		return
	_update_sync_label()
	sync.sync()


static func _auto_want(rot := Basis.IDENTITY) -> Dictionary:
	return {"rot": rot, "flip": false, "rule": HullAnalyzer.RULE, "length": 0.0, "draft": 0.0, "mass_t": 0.0, "kg": 0.0, "speed_kn": 0.0}


# ======================================================================
# 保存した乗り物
# ======================================================================

static func _basis_to_array(b: Basis) -> Array:
	return [b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z]


static func _array_to_basis(a) -> Basis:
	if not (a is Array) or a.size() != 9:
		return Basis.IDENTITY
	return Basis(Vector3(a[0], a[1], a[2]), Vector3(a[3], a[4], a[5]), Vector3(a[6], a[7], a[8]))


## 画面の設定を記録の形に (自動のものは 0 = 自動のまま残す)
## 船の種類を決める (_record に入り、保存で残る)
func _set_class(c: String) -> void:
	if not NavRules.CLASSES.has(c):
		c = "power"
	_record["ship_class"] = c
	NavRules.own_class = c
	_class.select(NavRules.CLASSES.keys().find(c))


## 氷への強さを決める (SeaIce.CLASSES。_record に入り、保存で残る)
func _set_ice_class(c: String) -> void:
	if not SeaIce.CLASSES.has(c):
		c = "none"
	_record["ice_class"] = c
	SeaIce.own_class = c
	_ice_class.select(SeaIce.CLASSES.keys().find(c))


func _ship_settings() -> Dictionary:
	var w := _want if not _want.is_empty() else _auto_want()
	return {"rotation": _basis_to_array(w["rot"]), "flip_bow": w.get("flip", false), "rule": w.get("rule", 1), "length_m": w["length"], "draft_m": w["draft"],
		"mass_t": w["mass_t"], "kg_m": w["kg"], "max_speed_kn": w["speed_kn"], "weight_mode": _weight_mode}


static func want_from_record(r: Dictionary) -> Dictionary:
	var s: Dictionary = r.get("ship", {})
	return {"rot": _array_to_basis(s.get("rotation")), "flip": bool(s.get("flip_bow", false)),
		"rule": int(s.get("rule", 1 if s.has("rotation") or int(r.get("rev", 0)) > 0 else HullAnalyzer.RULE)), "length": float(s.get("length_m", 0.0)),
		"draft": float(s.get("draft_m", 0.0)), "mass_t": float(s.get("mass_t", 0.0)),
		"kg": float(s.get("kg_m", 0.0)), "speed_kn": float(s.get("max_speed_kn", 0.0))}


# ======================================================================
# 書き出し: モデル (glb、海面の板を除く) と設定 (vehicle.json) を 1 つの .zip に。
# この .zip を「ファイルを開く」で読むと、名前・設定ごと戻る (別の端末やほかの人に渡せる)。
# ======================================================================

func _export() -> void:
	if model == null or spec == null:
		_status.text = "先にモデルを開いてください。"
		return
	var nm := _name.text.strip_edges()
	if nm == "":
		nm = _file_name.get_basename()
	_status.text = "書き出しています…"
	await get_tree().process_frame
	var dup: Node3D = model.duplicate()
	dup.transform = Transform3D.IDENTITY
	var removed := remove_sea_planes(dup)
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var glb := PackedByteArray()
	# 昼に書き出しても、窓や電球の光る強さが消えないように
	GlowMaterials.restore_lights(dup)
	var made: Array[PackedByteArray] = []
	WindowGlow.restore(model)   # 窓の光らせ方は設定 (lights) の方に入る
	GlowMaterials.with_original(func():
		if doc.append_from_scene(dup, st) == OK:
			made.append(doc.generate_buffer(st)))
	WindowGlow.apply(model, window_card.cfg)
	if not made.is_empty():
		glb = made[0]
	dup.free()
	if glb.is_empty():
		_status.text = "書き出せませんでした (glb を作れません)"
		return
	var rec := {"format": VehicleLibrary.FORMAT, "name": nm, "kind": "ship",
		"ship_class": NavRules.own_class, "ice_class": SeaIce.own_class, "ship": _ship_settings(), "turn_diameter": _turn.value, "thrusters": thruster_cfg, "screws": screw_cfg, "sub": sub_cfg, "sails": sail_cfg, "bulkheads": bulkhead_cfg, "fittings": place_tab.items, "parts": _record.get("parts", []), "lights": light_settings(),
		"axes": ShipAppendages.overrides_to_dict(model),
		"funnels": funnel_tab.funnels, "weapons": weapon_tab.cfg, "bridge": _bridge_record(), "views": views, "gear": BridgeConfig.to_dict()}
	var fname := nm.validate_filename() + ".zip"
	DirAccess.make_dir_recursive_absolute("user://export")
	var out := "user://export/" + fname
	var zp := ZIPPacker.new()
	if zp.open(out) != OK:
		_status.text = "書き出せませんでした (ファイルを作れません)"
		return
	zp.start_file(nm.validate_filename() + ".glb")
	zp.write_file(glb)
	zp.close_file()
	zp.start_file("vehicle.json")
	zp.write_file(JSON.stringify(rec, "\t").to_utf8_buffer())
	zp.close_file()
	zp.close()
	var mb := FileAccess.get_size(out) / 1048576.0
	var note := "（海面の板 %d 枚を除きました）" % removed if removed > 0 else ""
	_deliver(out, "(%.1f MB)%s" % [mb, note], func(t): _status.text = t)


## 書き出した user://export のファイルを、端末ごとの方法で渡す
func _deliver(out: String, note: String, say: Callable) -> void:
	var fname := out.get_file()
	if OS.has_feature("web"):
		JavaScriptBridge.download_buffer(FileAccess.get_file_as_bytes(out), fname, "application/zip")
		DirAccess.remove_absolute(out)
		say.call("%s を書き出しました %s" % [fname, note])
	elif OS.get_name() == "iOS":
		say.call("ファイル App の「このiPad内 › SusuruSim › export」に %s を書き出しました %s" % [fname, note])
	elif DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		DisplayServer.file_dialog_show("書き出す場所", "", fname, false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
			PackedStringArray(["*.zip;乗り物 (.zip)"]), func(ok: bool, paths: PackedStringArray, _f: int):
				if ok and paths.size() > 0:
					var err := DirAccess.copy_absolute(out, paths[0])
					say.call(("%s に書き出しました %s" % [paths[0], note]) if err == OK else "書き出せませんでした (%s)" % error_string(err))
				else:
					say.call("書き出しをやめました。")
				DirAccess.remove_absolute(out))
	else:
		say.call("%s に書き出しました %s" % [ProjectSettings.globalize_path(out), note])


# ======================================================================
# 保存した乗り物を全部まとめた .zip (VehicleBundle)
# ======================================================================

var _bundling := false


func _export_all() -> void:
	if _bundling:
		return
	var recs := VehicleLibrary.list()
	if recs.is_empty():
		_save_status.text = "保存した乗り物がまだありません。"
		return
	_bundling = true
	DirAccess.make_dir_recursive_absolute("user://export")
	var out := "user://export/susuru-vehicles-%s.zip" % Time.get_date_string_from_system()
	var b := VehicleBundle.new()
	var ok := b.begin_write(out, sync.client.user_id, recs.size())
	for i in recs.size():
		if not ok:
			break
		var r: Dictionary = recs[i]
		_save_status.text = "ZIP にまとめています… %d / %d「%s」" % [i + 1, recs.size(), r.get("name", "")]
		if VehicleLibrary.model_path(r.get("model", {})) == "":
			# 同期で設定だけ届いていて、まだ開いていない乗り物: モデルを受け取ってから入れる
			var p := await sync.download_model(r.get("model", {}))
			if p != "":
				r["model"]["copy"] = p
		ok = await sync.threaded(func(): return b.write_vehicle(r))
	ok = b.end_write() and ok
	_bundling = false
	if not ok:
		DirAccess.remove_absolute(out)
		_save_status.text = "書き出せませんでした。空き容量を確かめてください。"
		return
	_deliver(out, "(%d 台、%.1f MB)%s" % [recs.size(), FileAccess.get_size(out) / 1048576.0, b.missing_note()],
		func(t): _save_status.text = t)


func _import_all(path: String) -> void:
	if _bundling:
		return
	_bundling = true
	var say := func(t: String):
		_status.text = t
		_save_status.text = t
	var b := VehicleBundle.new()
	var entries := b.begin_read(path, sync.client.user_id)
	for i in entries.size():
		say.call("ZIP から読み込んでいます… %d / %d" % [i + 1, entries.size()])
		await sync.threaded(func(): b.read_vehicle(entries[i]))
	b.end_read()
	_bundling = false
	if entries.is_empty():
		say.call("この .zip は読めませんでした。乗り物が入っていないか、新しい版のアプリで書き出したものです。")
		return
	say.call(b.summary())
	_refresh_list()
	sync.sync()
	# 開いている (開こうとしていた) 乗り物が新しくなったら開き直す。そのままだと次の自動保存が古い画面の内容で上書きする
	var cur := String((_cfg_pending if not _cfg_pending.is_empty() else _record).get("id", ""))
	if b.ids.has(cur):
		open_record(VehicleLibrary.load_record(cur))


## 船全体を覆う大きな平らな板 (海面) を取り除く。取り除いた数
static func remove_sea_planes(root: Node3D) -> int:
	var parts := []
	var all := AABB()
	var first := true
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var box := _to_root(root, mi) * mi.mesh.get_aabb()
		parts.append([mi, box])
	var removed := 0
	for p in parts:
		var b: AABB = p[1]
		var horiz := maxf(b.size.x, b.size.z)
		if b.size.y > 0.01 * horiz:
			continue
		var others := AABB()
		first = true
		for q in parts:
			if q != p:
				others = q[1] if first else others.merge(q[1])
				first = false
		if not first and b.size.x > 1.2 * others.size.x and b.size.z > 1.2 * others.size.z:
			p[0].get_parent().remove_child(p[0])
			p[0].free()
			removed += 1
	return removed


static func _to_root(root: Node3D, n: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var c: Node = n
	while c != null and c != root:
		if c is Node3D:
			t = c.transform * t
		c = c.get_parent()
	return t


static func _same_settings(a: Dictionary, b: Dictionary) -> bool:
	var wa := want_from_record({"ship": a})
	var wb := want_from_record({"ship": b})
	if String(a.get("weight_mode", "")) != String(b.get("weight_mode", "")):
		return false
	if not (wa["rot"] as Basis).is_equal_approx(wb["rot"]) or wa["flip"] != wb["flip"] or wa["rule"] != wb["rule"]:
		return false
	for k in ["length", "draft", "mass_t", "kg", "speed_kn"]:
		if absf(wa[k] - wb[k]) > 1.0e-4 * maxf(1.0, absf(wa[k])):
			return false
	return true


## 保存した記録を画面の外から書き換えた (引き継ぎ)。開いている乗り物なら開き直す:
## そのままだと、次の自動保存が古い画面の内容で上書きする
func records_changed(ids: Array) -> void:
	var cur := String((_cfg_pending if not _cfg_pending.is_empty() else _record).get("id", ""))
	if cur in ids:
		var r := VehicleLibrary.load_record(cur)
		if r.get("deleted", false):
			_record["rev"] = 0
		elif String(r.get("kind", "ship")) == "ship":
			open_record(r)
	for id: String in ids:
		var r := VehicleLibrary.load_record(id)
		if r.get("kind", "") in CRAFT:
			if r.get("deleted", false):
				plane_deleted.emit(id)
			else:
				plane_updated.emit(r)


func _save(as_new: bool) -> void:
	if model == null or spec == null:
		_save_status.text = "先にモデルを開いて浮かべてください。"
		return
	if _settling:
		_save_status.text = "船の形を計算中です。終わってから保存してください。"
		return
	if as_new:
		var old := _record
		_record = VehicleLibrary.new_record(old.get("kind", "ship"))
		_record["model"] = old.get("model", {})
		if _name.text.strip_edges() == old.get("name", ""):
			_name.text = old.get("name", "") + " (2)"
	if _name.text.strip_edges() == "":
		_name.text = _file_name.get_basename()
	_save_status.text = "保存しています…"
	await _store_record()
	_save_status.text = "「%s」を保存しました。" % _record["name"] if _record["rev"] > 0 else "保存できませんでした。"
	_refresh_list()


func _store_record() -> void:
	if _settling:
		return  # 読み込み中: 画面の値 (spec・煙突の置き方) が前のモデルと混ざっている
	_record["name"] = _name.text.strip_edges()
	_record["kind"] = "ship"   # 飛行機は Flight.save_model が保存する
	_record["ship_class"] = NavRules.own_class
	_record["ice_class"] = SeaIce.own_class
	_fill_record()
	var rec := _record
	if String(rec.get("model", {}).get("sha256", "")) == "":
		# 大きいモデルの sha256 とコピーは別スレッドで (スマホで画面が止まって落ちないように)
		var fn := _file_name
		var sp := _src_path
		var sb := _src_bytes
		var m: Dictionary = await sync.threaded(func(): return VehicleLibrary.store_model(fn, sp, sb))
		rec["model"] = m
		if is_same(rec, _record) and not _settling:
			_fill_record()  # 待っている間に変えた設定も入れる。別の乗り物が開かれていたら、写しておいた分だけを保存する
	if VehicleLibrary.save_record(rec):
		var here := is_same(rec, _record)
		if here:
			_set_setting("last", rec["id"])
			if _saved.get("id", "") == rec["id"]:
				SisterShips.push(_saved, rec)
			_saved = SisterShips.norm(rec)
		if sync:
			sync.sync()


## 画面の設定を _record へ写す
func _fill_record() -> void:
	_record["ship"] = _ship_settings()
	_record["lights"] = light_settings()
	_record["turn_diameter"] = _turn.value
	_record["thrusters"] = thruster_cfg.duplicate()
	_record["screws"] = screw_cfg.duplicate(true)
	_record["bulkheads"] = bulkhead_cfg.duplicate(true)
	_record["fittings"] = place_tab.items.duplicate(true)
	_record["sub"] = sub_cfg.duplicate()
	_record["sails"] = sail_cfg.duplicate()
	_record["axes"] = ShipAppendages.overrides_to_dict(model)
	_record["funnels"] = funnel_tab.funnels.duplicate(true)
	_record["weapons"] = weapon_tab.cfg.duplicate(true)
	_record["bridge"] = _bridge_record()
	_record["views"] = views.duplicate(true)
	_record["gear"] = BridgeConfig.to_dict()
	_record["parts"] = [
		{"type": "propeller", "auto": true, "diameter_m": spec.propeller_diameter},
		{"type": "rudder", "auto": true, "area_m2": spec.rudder_area},
	]
	_record["frame"] = current_frame()


# ======================================================================
# モデルの差し替え: 設定は残して、3D モデルのファイルだけを替える。
# 保存した記録は、新しいモデルの形の計算が終わるまで書き換えない (読めないファイルなら元のまま)
# ======================================================================

## 差し替えで変わるもの。差し替える前の分を記録の before_swap に残し、戻せるようにする
const SWAP_KEYS := ["model", "ship", "frame", "bridge", "views", "funnels", "weapons", "fittings", "axes", "dae_scale_fix"]
## 次に選ばれるファイルで差し替える記録
var _swap := {}
## 差し替え中の、元の記録。計算が終わるまで持つ
var _swap_from := {}
var _swap_tried := false
var _swap_prev := []
var _unswap_btn: Button


func _swap_current() -> void:
	if model == null or spec == null:
		_status.text = "先に、差し替える船を「保存・一覧」から開いてください。"
	elif _settling:
		_status.text = "船の形を計算中です。終わってから差し替えてください。"
	else:
		_pick_swap(_record)


func _pick_swap(r: Dictionary) -> void:
	_for_plane = false
	_status.text = "「%s」の新しいモデルのファイルを選んでください。設定は残ります。" % r.get("name", "")
	_save_status.text = _status.text
	_pick_file(Callable(), r)


## 読み込む直前: 差し替えなら、元の記録の設定を次のモデルに使う
func _begin_swap(r: Dictionary) -> void:
	_swap_from = {}
	if r.is_empty():
		return
	var old := VehicleLibrary.load_record(String(r.get("id", ""))) if int(r.get("rev", 0)) > 0 else {}
	if old.is_empty() or old.get("deleted", false):
		if r.get("id") == _record.get("id") and model != null and spec != null and not _settling:
			_fill_record()  # まだ保存していない船: 画面の設定を使う
		old = SisterShips.norm(r)
	if not SisterShips.has_frame(old):
		_status.text = "元のモデルの形を調べています…"
		old["frame"] = await frame_of(old)
	reset_kind()
	_swap_prev = [_file_name, _src_path, _src_bytes]
	_swap_tried = false
	_swap_from = old
	_cfg_pending = old.duplicate(true)
	_cfg_pending["model"] = {}


## 差し替えのファイルが読めなかった: 開いている船に戻す
func _drop_swap() -> void:
	if _swap_from.is_empty():
		return
	_swap_from = {}
	_cfg_pending = {}
	_file_name = _swap_prev[0]
	_src_path = _swap_prev[1]
	_src_bytes = _swap_prev[2]


## 新しいモデルの向きと縮尺を、元のモデルに合わせる。計算し直すなら true
func _fit_swap(s: HullSpec) -> bool:
	if _swap_from.is_empty() or _swap_tried or not SisterShips.has_frame(_swap_from):
		return false
	_swap_tried = true
	var again := false
	var was := SisterShips.xf_of(_swap_from["frame"]).basis
	var now := s.model_transform.basis
	# 形が変わって船首の見分けが逆になった: 元の向きのままにする
	var e := (_want["rot"] as Basis).orthonormalized()
	var turn := e.inverse() * now.orthonormalized() * was.orthonormalized().inverse() * e
	if _near(turn, Basis(Vector3.UP, PI)):
		_want["flip"] = not _want.get("flip", false)
		again = true
	# 同じ縮尺で作り直したモデルなら、船首などを伸ばしても縮尺を変えない。単位が違うモデルなら全長を合わせる
	var loa: float = _swap_from["frame"]["loa"]
	var same := s.length_overall * was.get_scale().x / now.get_scale().x
	var want := same if same > loa * 0.8 and same < loa * 1.25 else loa
	if absf(want - s.length_overall) > 1.0e-3 * want:
		_want["length"] = want
		again = true
	# 自動の喫水はモデルの原点からも決まる。原点が違うモデルでも、浮く深さは変えない
	var d: float = _swap_from["frame"]["draft"]
	if _want["draft"] <= 0.0 and _want["mass_t"] <= 0.0 and absf(s.draft - d) > 0.01 * d:
		_want["draft"] = d
		again = true
	return again


static func _near(a: Basis, b: Basis) -> bool:
	return (a.x - b.x).length() < 0.02 and (a.y - b.y).length() < 0.02 and (a.z - b.z).length() < 0.02


## 新しいモデルの座標が元と同じか。同じなら視点や煙突の位置はそのまま使える
static func same_place(a: Dictionary, b: Dictionary) -> bool:
	var p := SisterShips.xf_of(a)
	var q := SisterShips.xf_of(b)
	var k := p.basis.get_scale().x
	if not _near(p.basis / k, q.basis / k):
		return false
	var d := q.origin - p.origin
	d.y += float(b["draft"]) - float(a["draft"])
	return d.length() < 0.06 * float(a["loa"])


## 計算が終わった: 位置を新しいモデルに合わせ、元のモデルを記録に残す
func _finish_swap() -> void:
	var old := _swap_from
	_swap_from = {}
	if SisterShips.has_frame(old) and not same_place(old["frame"], current_frame()):
		var r := SisterShips.norm(old)
		r["frame"] = current_frame()
		SisterShips.copy_parts(old, r, ["views", "funnels", "weapons", "fittings"])
		funnel_tab.set_funnels(r.get("funnels", []), funnel_tab.mt)
		place_tab.set_items(r.get("fittings", []))
		weapon_tab.set_cfg(r.get("weapons", {}))
		_set_bridge_from(r)
	if String(old.get("model", {}).get("sha256", "")) != "":
		_record["before_swap"] = _swap_part(old)
	_fill_record()
	_saved = SisterShips.norm(_record)  # 位置の合わせ直しは、姉妹船へ写さない


static func _swap_part(r: Dictionary) -> Dictionary:
	var out := {}
	for k: String in SWAP_KEYS:
		if r.has(k):
			out[k] = r[k]
	return SisterShips.norm(out)


## 差し替える前のモデルと位置に戻す。もう一度押すと新しい方に戻る
func unswap(id: String) -> void:
	if _settling:
		return
	var b = VehicleLibrary.load_record(id).get("before_swap")
	if not b is Dictionary:
		return
	var p := VehicleLibrary.model_path(b.get("model", {}))
	if p == "" and sync:
		p = await sync.download_model(b.get("model", {}))
	if p == "":
		_status.text = "前のモデル %s がこのデバイスに見つかりません。" % b.get("model", {}).get("name", "")
		return
	var r := VehicleLibrary.load_record(id)  # 待っている間の変更も残す
	var now := _swap_part(r)
	for k: String in SWAP_KEYS:
		if b.has(k):
			r[k] = b[k]
		else:
			r.erase(k)
	r["before_swap"] = now
	if VehicleLibrary.save_record(r):
		if sync:
			sync.sync()
		_refresh_list()
		await open_record(r)


## 開いている船の、モデル → 船の座標と大きさ (姉妹船で位置を合わせるため)
func current_frame() -> Dictionary:
	return SisterShips.make_frame(spec.model_transform, spec.length_overall, spec.draft)


## 開いていない記録の frame。モデルを読んで形を計算する。できなければ {}
func frame_of(r: Dictionary) -> Dictionary:
	var m: Dictionary = r.get("model", {})
	var p := VehicleLibrary.model_path(m)
	if p == "":
		p = await sync.download_model(m)
	if p == "":
		return {}
	await get_tree().process_frame
	ColladaLoader.scale_fix = r.get("dae_scale_fix", [])
	var node := ModelLoader.load_model(p)
	ModelLoader.last_vehicle = {}
	if node == null:
		return {}
	remove_sea_planes(node)
	var a := HullAnalyzer.from_model(node)
	_set_analyzer(a, want_from_record(r))
	a.submarine = bool(r.get("sub", {}).get("on", SubParts.model_is_submarine(node)))
	var s: HullSpec = await sync.threaded(func(): return a.analyze())
	node.free()
	return SisterShips.make_frame(s.model_transform, s.length_overall, s.draft) if s else {}


static func _set_analyzer(a: HullAnalyzer, w: Dictionary) -> void:
	a.extra_rotation = w["rot"]
	a.flip_bow = w.get("flip", false)
	a.rule = w.get("rule", 1)
	a.keep_scale = w.get("keep", false)
	a.length_overall = w["length"]
	a.draft = w["draft"]
	a.mass_t = w["mass_t"]
	a.kg = w["kg"]
	a.max_speed_kn = w["speed_kn"]


func _set_setting(key: String, v) -> void:
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	cf.set_value("vehicle", key, v)
	cf.save(SETTINGS)


func _refresh_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	var recs := VehicleLibrary.list()
	if recs.is_empty():
		_note(_list, "保存した乗り物はまだありません。")
	# 種類ごとにまとめる。見出しを押すと開く・たたむ
	for k: String in VehicleLibrary.KINDS:
		var mine := recs.filter(func(r): return Flight.kind_of(r) == k)
		if mine.is_empty():
			continue
		# 多い種類は初めはたたんでおき、ほかの種類の見出しが下へ押し流されないようにする
		var open: bool = _open_kinds.get(k, mine.size() <= 8)
		var head := _button("")
		head.alignment = HORIZONTAL_ALIGNMENT_LEFT
		head.theme_type_variation = "FlatButton"
		head.add_theme_color_override("font_color", ACCENT)
		_list.add_child(head)
		var box := VBoxContainer.new()
		_list.add_child(box)
		var show := func(on: bool):
			box.visible = on
			head.text = "%s %s（%d）" % ["▼" if on else "▶", VehicleLibrary.KINDS[k], mine.size()]
		show.call(open)
		head.pressed.connect(func():
			_open_kinds[k] = not box.visible
			show.call(_open_kinds[k]))
		for r: Dictionary in mine:
			_list_row(box, r)


var _open_kinds := {}


func _list_row(box: Control, r: Dictionary) -> void:
	Glyphs.can_show(String(r.get("name", "")))
	var row := HBoxContainer.new()
	box.add_child(row)
	var b := _button(String(r.get("name", "?")))
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.pressed.connect(open_record.bind(r))
	row.add_child(b)
	if not r.get("kind", "ship") in CRAFT:
		var sw := Button.new()
		sw.text = "差し替え"
		sw.tooltip_text = "設定は残して、3D モデルのファイルだけを替えます"
		sw.focus_mode = Control.FOCUS_NONE
		sw.custom_minimum_size = Vector2(76, 40)
		sw.mouse_filter = Control.MOUSE_FILTER_PASS
		sw.pressed.connect(func():
			if OS.has_feature("web"):
				_open_file_web_armed()  # 一覧は指で送るので、押し下げではなく押し終えてから開く
			_pick_swap(r))
		row.add_child(sw)
	var del := Button.new()
	del.text = "削除"
	del.focus_mode = Control.FOCUS_NONE
	del.custom_minimum_size = Vector2(56, 40)
	del.mouse_filter = Control.MOUSE_FILTER_PASS
	var armed := [false]
	del.pressed.connect(func():
		if not armed[0]:  # 押し間違い防止: 2 回押して消す
			armed[0] = true
			del.text = "本当に?"
			return
		VehicleLibrary.delete_record(r["id"])
		sync.sync()
		if _record.get("id") == r["id"]:
			_record["rev"] = 0  # 画面の内容は残すが、もう上書きしない
		if r.get("kind", "") in CRAFT:
			plane_deleted.emit(r["id"])
		_refresh_list())
	row.add_child(del)


## 保存した乗り物を開く (モデルが見つからなければ、同じファイルを開いてもらう)
func open_record(r: Dictionary) -> void:
	if r.get("kind", "ship") in CRAFT:
		plane_opened.emit(r)
		return
	reset_kind()
	# _record・名前はモデルを読み終えてから入れ替える (_model_loaded)。
	# 先に入れ替えると、読み込み・計算の間に前の船の保存が走り、前の船の煙突や設定でこの船を上書きしてしまう
	var pend := r.duplicate(true)
	_cfg_pending = pend
	var m: Dictionary = pend.get("model", {})
	var p := VehicleLibrary.model_path(m)
	if p == "" and sync:
		p = await sync.download_model(m)
		if _cfg_pending != pend:
			return  # 待っている間に別の乗り物・ファイルが開かれた
		if p != "":
			pend["model"]["copy"] = p
	if p == "":
		_save_status.text = "「%s」のモデル %s がこのデバイスに見つかりません。同じファイルを開くと、保存した設定で浮かべます。" % [r.get("name", ""), m.get("name", "")]
		if sync and sync.why != "":
			_save_status.text += "\n" + sync.why
		_status.text = _save_status.text
		return
	_save_status.text = "「%s」を開いています…" % r.get("name", "")
	await _load_path(p, String(m.get("name", p.get_file())))


## 起動時: 前回の乗り物を開く設定なら開く
func autoload_last() -> void:
	if not _autoload.button_pressed:
		return
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	var r := VehicleLibrary.load_record(String(cf.get_value("vehicle", "last", "")))
	if not r.is_empty():
		await open_record(r)


## 開いたモデルの形をまだ計算しているか
func settling() -> bool:
	return _settling


func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# ボタンの上でもドラッグ・ホイールで一覧を送れるように (押したのはボタンに届く)
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	return b


func _spin(grid: GridContainer, label: String, lo: float, hi: float, step: float) -> SpinBox:
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.custom_minimum_size = Vector2(90, 0)
	grid.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(136, 38)
	s.select_all_on_focus = true
	grid.add_child(s)
	if OS.has_feature("web"):
		_web_number_input(s, label)
	return s


## Web 版 (とくに iPad) では Godot の入力欄にキーボードが出ないので、数字の所を触ると
## ブラウザの入力窓 (prompt) を出す。ファイル選択と同じく、指を離した瞬間にブラウザ側で開く。
var _web_spins: Array[Control] = []
var _js_prompt_cb: JavaScriptObject


func _web_number_input(s: Control, label: String) -> void:
	if _js_prompt_cb == null:
		_js_prompt_cb = JavaScriptBridge.create_callback(func(args):
			var idx := int(args[0])
			var text = args[1]
			if text == null or idx < 0 or idx >= _web_spins.size() or not is_instance_valid(_web_spins[idx]):
				return
			var c := _web_spins[idx]
			if c is LineEdit:
				c.text = str(text)
				c.text_changed.emit(c.text)
				return
			var t := str(text).strip_edges().replace(",", ".").replace("，", ".")
			if t.is_valid_float():
				_web_spins[idx].value = t.to_float())  # value_changed が出るので手で入れたのと同じ
		JavaScriptBridge.get_interface("window").susuruPromptDone = _js_prompt_cb
		JavaScriptBridge.eval("""
			(function () {
				if (window.susuruPromptArm) return;
				var pending = null;
				var fire = function () {
					if (!pending) return;
					var p = pending;
					pending = null;
					var r = window.prompt(p.label, p.value);
					window.susuruPromptDone(p.idx, r);
				};
				var lastUp = -1e9;
				['pointerup', 'touchend', 'mouseup'].forEach(function (t) {
					window.addEventListener(t, function () { lastUp = performance.now(); setTimeout(fire, 0); }, true);
				});
				window.susuruPromptArm = function (idx, label, value) {
					pending = {idx: idx, label: label, value: value};
					// 短いタップで指がもう離れていたら、すぐ出す
					if (!window.susuruDown && performance.now() - lastUp < 1000) setTimeout(fire, 0);
				};
			})();
		""", true)
	var idx := _web_spins.size()
	_web_spins.append(s)
	var le: LineEdit = s if s is LineEdit else s.get_line_edit()
	le.editable = false
	le.mouse_filter = Control.MOUSE_FILTER_STOP
	le.gui_input.connect(func(ev: InputEvent):
		var down: bool = (ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT) \
			or (ev is InputEventScreenTouch and ev.pressed)
		if down and (s is LineEdit or s.editable):
			var v: String = s.text if s is LineEdit else str(s.value)
			JavaScriptBridge.eval("window.susuruPromptArm(%d, %s, %s);" % [idx, JSON.stringify(label), JSON.stringify(v)], true))


func _set_inputs_enabled(on: bool) -> void:
	for c in [_len, _draft, _mass, _kg, _speed]:
		c.editable = on
	_apply.disabled = not on


func _set_dirty() -> void:
	_apply.text = "この設定で浮かべる ●"


# ======================================================================
# ファイル選択
# ======================================================================

## 次に選ばれるファイルを船ではなく飛行機として渡す
var _for_plane := false


## 種類で飛行機・宇宙船を選んだときに、船のボタンの代わりに出すもの (中身は PlaneEditor・RocketEditor が入れる)
func _make_craft_boxes(vb: VBoxContainer) -> void:
	for k: String in CRAFT:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 8)
		box.visible = false
		vb.add_child(box)
		craft_box[k] = box


func _kind_changed() -> void:
	var on := current_kind() in CRAFT
	for k: String in CRAFT:
		craft_box[k].visible = current_kind() == k
	for k: String in craft_use:
		craft_use[k].visible = model != null and (_src_path != "" or not _src_bytes.is_empty())
	for c in _ship_rows:
		c.visible = not on
	_foot.visible = not on
	_name.editable = true
	if not on:
		_name.text = String(_record.get("name", ""))
	_show_pages()
	kind_changed.emit(current_kind())


## 種類の選択を船に戻す (この画面で直すのは船)
func reset_kind(k := "ship") -> void:
	if current_kind() == k:
		return
	_kind.select(VehicleLibrary.KINDS.keys().find(k))
	_kind_changed()


func pick_plane() -> void:
	_for_plane = true
	_pick_file()


func _take_plane(path: String, bytes: PackedByteArray, fname: String) -> bool:
	if not _for_plane:
		return false
	_for_plane = false
	plane_picked.emit(path, bytes, fname)
	return true


func _open_file() -> void:
	_for_plane = false
	_pick_file()


## 画像を選んでもらい、cb(中身, 名前) を呼ぶ (旗の画像)
func pick_image(cb: Callable) -> void:
	_pick_file(cb)


var _image_cb := Callable()


## 画像を待っているなら渡す。渡したら true
func _take_image(path: String, bytes: PackedByteArray, fname: String) -> bool:
	if not _image_cb.is_valid():
		return false
	var cb := _image_cb
	_image_cb = Callable()
	cb.call(bytes if path == "" else FileAccess.get_file_as_bytes(path), fname)
	return true


func _pick_file(image := Callable(), swap := {}) -> void:
	_image_cb = image
	_swap = swap  # 前に選ばずに閉じた差し替えは忘れる
	if OS.has_feature("web"):
		_open_file_web()
		return
	if OS.get_name() == "iOS" and _open_file_ios():
		return
	var filters := PackedStringArray()
	var exts: Array = ModelLoader.NATIVE if OS.has_feature("mobile") else ModelLoader.supported_extensions()
	var pats := PackedStringArray()
	for e in exts:
		pats.append("*." + e)
	pats.append("*.skp")  # 読み込んだ .dae の縮尺直し用
	pats.append("*.json")  # 前のお船シム・フライトシムの設定
	filters.append(", ".join(pats) + ";3D モデル")
	var title := "3D モデルを選ぶ"
	if image.is_valid():
		title = "旗にする画像を選ぶ"
		filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.bmp;画像"])
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		DisplayServer.file_dialog_show(title, "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
			filters if not OS.has_feature("mobile") else PackedStringArray(),
			func(ok: bool, paths: PackedStringArray, _f: int):
				if ok and paths.size() > 0:
					_load_path.call_deferred(paths[0]))
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.filters = filters
	fd.use_native_dialog = false
	fd.title = title
	if OS.get_name() == "iOS":
		# アプリの中身のフォルダではなく、ファイル App の「このiPad内 › SusuruSim」から始める
		fd.current_dir = OS.get_user_data_dir()
		_status.text = "ファイル App の「このiPad内 › SusuruSim」に入れたファイルがここに出ます。"
	fd.file_selected.connect(func(p):
		fd.queue_free()
		_load_path(p))
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	if image.is_valid() and not is_visible_in_tree():
		fd.reparent(get_tree().root)   # 走っている画面から開いたとき
	fd.popup_centered_ratio(0.8)


## iPad / iPhone: ファイル App の選択画面 (iCloud Drive、このiPad内 など) を出す。
## CI が作る小さな部品 (native/ios_file_picker) が入っていないときは false を返し、アプリ内の画面を使う。
## OBJ は .mtl や画像も一緒に選べば同じフォルダに並ぶので、色も読める。
var _ios_picker: RefCounted


func _open_file_ios() -> bool:
	if _ios_picker == null:
		if not ClassDB.class_exists("IOSFilePicker"):
			return false
		_ios_picker = ClassDB.instantiate("IOSFilePicker")
		_ios_picker.connect("files_picked", _on_ios_files_picked)
	return _ios_picker.call("pick", true)


func _on_ios_files_picked(paths: PackedStringArray) -> void:
	if not paths.is_empty() and _take_image(paths[0], PackedByteArray(), paths[0].get_file()):
		return
	var path := pick_model_file(paths)
	if path == "":
		_status.text = "3D モデルのファイルが選ばれていません (glb / gltf / fbx / dae / zip / obj / stl / ply)"
		return
	_load_path(path)


## いっしょに選ばれた .mtl や画像の中から、モデル本体を選ぶ (glb を一番に)。
var _info := ""


static func pick_model_file(paths: PackedStringArray) -> String:
	for e: String in ModelLoader.NATIVE + ["skp", "json"]:
		for p in paths:
			if p.get_extension().to_lower() == e:
				return p
	return ""


## Web 版のファイル選択の準備。
## iPad (Safari も Chrome も中身は WebKit) では、ファイル選択は指を離したその瞬間の処理の中で
## 開かないと黙って無視される。Godot のボタンは次の描画のときに処理されるので間に合わない。
## そこで、ボタンを押し下げた時点で「開きたい」印を付け、ブラウザ側で指を離した瞬間に開く。
## また iPad は accept に知らない拡張子 (.glb など) があるとファイルを選べなくなるので付けない。
func _setup_web_picker() -> void:
	_js_callback = JavaScriptBridge.create_callback(func(args):
		var name: String = args[0]
		var buf = args[1]
		var bytes: PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(buf) if buf else PackedByteArray()
		_load_bytes.call_deferred(bytes, name))
	var win := JavaScriptBridge.get_interface("window")
	win.susuruModelPicked = _js_callback
	JavaScriptBridge.eval("""
		(function () {
			if (window.susuruPicker) return;
			var input = document.createElement('input');
			input.type = 'file';
			input.style.position = 'fixed';
			input.style.left = '-1000px';
			input.style.opacity = '0';
			document.body.appendChild(input);
			input.addEventListener('change', function () {
				var f = input.files && input.files[0];
				if (!f) return;
				f.arrayBuffer().then(function (buf) { window.susuruModelPicked(f.name, buf); });
			});
			window.susuruPicker = input;
			window.susuruWantFile = false;
			var open = function () {
				if (!window.susuruWantFile) return;
				window.susuruWantFile = false;
				input.value = '';
				input.click();
			};
			['pointerup', 'touchend', 'mouseup'].forEach(function (t) {
				window.addEventListener(t, function () { window.susuruLastUp = performance.now(); window.susuruDown = false; open(); }, true);
			});
			['pointerdown', 'touchstart', 'mousedown'].forEach(function (t) {
				window.addEventListener(t, function () { window.susuruDown = true; }, true);
			});
			window.susuruOpenPicker = function () { window.susuruWantFile = true; open(); };
			// とても短いタップで、Godot が押し下げを処理する前に指が離れていたら、すぐ開く
			// (指を離してから 1 秒以内ならブラウザはまだ操作の続きとみなす)
			window.susuruArmPicker = function () {
				window.susuruWantFile = true;
				if (!window.susuruDown && performance.now() - (window.susuruLastUp || -1e9) < 1000) open();
			};
		})();
	""", true)


func _open_file_web_armed() -> void:
	# ボタンを押し下げた: 指を離した瞬間にブラウザ側で開く
	JavaScriptBridge.eval("window.susuruArmPicker();", true)


func _open_file_web() -> void:
	# 指を離した瞬間に開けなかったとき (PC のブラウザなど) はここで開く
	JavaScriptBridge.eval("if (window.susuruWantFile) window.susuruOpenPicker();", true)


func _load_path(path: String, display := "") -> void:
	if display == "" and path.begins_with("content://") and not (FlightSimPack.is_pack(path) or VehicleBundle.is_bundle(path)):
		# Android で選んだファイル: この場所はあとで開けなくなることがあり、名前に拡張子も無い (msf%3A123 など)。
		# そのまま記録すると、コピーも同期もできず「名前だけの船」になるので、中身と本当の名前で読む
		var bytes := FileAccess.get_file_as_bytes(path)
		if bytes.is_empty():
			_status.text = "選んだファイルを読めませんでした。もう一度選んでください。"
			return
		await _load_bytes(bytes, picked_name(_android_name(path), path, bytes))
		return
	if display == "" and _take_image(path, PackedByteArray(), path.get_file()):
		return
	if display == "" and carry_tab.take(path, PackedByteArray(), path.get_file()):
		return
	if display == "" and _take_plane(path, PackedByteArray(), path.get_file()):
		return
	var swap := _swap if display == "" else {}
	_swap = {}
	if path.get_extension().to_lower() == "skp" and not swap.is_empty():
		_status.text = ".skp には差し替えられません。.dae・.zip・.glb などに書き出してから選んでください。"
		return
	if path.get_extension().to_lower() == "skp" and display == "":
		_apply_skp(FileAccess.get_file_as_bytes(path))
		return
	if display == "" and path.get_extension().to_lower() in ["zip", ""] and FlightSimPack.is_pack(path):
		plane_picked.emit(path, PackedByteArray(), path.get_file())
		return
	if display == "" and VehicleBundle.is_bundle(path):
		_import_all(path)
		return
	await _begin_swap(swap)
	ColladaLoader.scale_fix = _cfg_pending.get("dae_scale_fix", []) if not _cfg_pending.is_empty() else []
	var prev := [_file_name, _src_path, _src_bytes]
	_file_name = display if display != "" else path.get_file()
	Glyphs.can_show(_file_name)
	_src_path = path
	_src_bytes = PackedByteArray()
	_status.text = "読み込み中… " + _file_name
	await get_tree().process_frame
	await get_tree().process_frame
	var m := ModelLoader.load_model(path)
	if m == null and not ModelLoader.last_error.contains("Blender"):
		# スマホの content:// などはパスでは開けないことがあるので、中身を読んで試す
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			var name := _file_name
			if name.get_extension() == "":
				name += "." + _guess_ext(bytes)
			if name.get_extension() == "skp":
				# 拡張子の無いパス (スマホの content://) で選ばれた .skp: 開いているモデルはそのまま
				_drop_swap()
				_file_name = prev[0]; _src_path = prev[1]; _src_bytes = prev[2]
				_apply_skp(bytes)
				return
			m = ModelLoader.load_from_buffer(bytes, name, path.get_base_dir())
	_model_loaded(m)


func _load_bytes(bytes: PackedByteArray, name: String) -> void:
	if _take_image("", bytes, name):
		return
	if carry_tab.take("", bytes, name):
		return
	if _take_plane("", bytes, name):
		return
	var swap := _swap
	_swap = {}
	if name.get_extension().to_lower() == "skp" and not swap.is_empty():
		_status.text = ".skp には差し替えられません。.dae・.zip・.glb などに書き出してから選んでください。"
		return
	if name.get_extension().to_lower() == "skp":
		_apply_skp(bytes)
		return
	if name.get_extension().to_lower() == "zip":
		# ZIPReader はファイルからしか読めないので、一度書いてから確かめる
		var tmp := "user://import_bundle.zip"
		var f := FileAccess.open(tmp, FileAccess.WRITE)
		if f:
			f.store_buffer(bytes)
			f.close()
			if FlightSimPack.is_pack(tmp):
				DirAccess.remove_absolute(tmp)
				plane_picked.emit("", bytes, name)
				return
			var bundle := VehicleBundle.is_bundle(tmp)
			if bundle:
				bytes = PackedByteArray()
				await _import_all(tmp)
			DirAccess.remove_absolute(tmp)
			if bundle:
				return
	await _begin_swap(swap)
	ColladaLoader.scale_fix = _cfg_pending.get("dae_scale_fix", []) if not _cfg_pending.is_empty() else []
	_file_name = name
	_src_path = ""
	_src_bytes = bytes
	_status.text = "読み込み中… " + name
	await get_tree().process_frame
	_model_loaded(ModelLoader.load_from_buffer(bytes, name))


## 古い SketchUp の .dae 書き出しが捨てた縮尺を、元の .skp から読んで直す。
## 読んだ一覧は乗り物の記録 (dae_scale_fix) に入れて保存・同期するので、一度やれば他のデバイスでも直る
func _apply_skp(bytes: PackedByteArray) -> void:
	if model == null or String(model.get_meta("source_format", "")) != "dae":
		_status.text = ".skp は、そこから書き出した .dae (.zip) を先に開いてから選んでください (.skp だけではまだ読めません)。"
		return
	if bytes.is_empty():
		_status.text = ".skp を読めませんでした。"
		return
	_status.text = ".skp を調べています…"
	await get_tree().process_frame
	var list: Array = []
	if sync:
		list = await sync.threaded(func(): return SkpScale.read(bytes))
	else:
		list = SkpScale.read(bytes)
	if list.is_empty():
		_status.text = SkpScale.last_error if SkpScale.last_error != "" else "この .skp には縮小された部品がありませんでした (直すところはありません)。"
		return
	_record["dae_scale_fix"] = list
	if spec:
		_record["ship"] = _ship_settings()
	if int(_record.get("rev", 0)) > 0 and spec:
		await _store_record()  # 保存済みの乗り物なら、直した情報も保存・同期する
	_cfg_pending = _record
	if _src_path != "":
		_load_path(_src_path, _file_name)
	else:
		_load_bytes(_src_bytes, _file_name)


## 選んだファイルの名前。拡張子が分からなければ中身から付ける
static func picked_name(shown: String, path: String, bytes: PackedByteArray) -> String:
	var n := shown if shown != "" else path.uri_decode().get_file().get_slice(":", path.uri_decode().get_file().get_slice_count(":") - 1)
	if n.get_extension() == "" or n.get_extension().length() > 5 or n.get_extension().contains(" "):
		n += "." + _guess_ext(bytes)
	return n


## Android の content:// の、画面に出ている方のファイル名。分からなければ ""
static func _android_name(uri: String) -> String:
	var rt = Engine.get_singleton("AndroidRuntime") if Engine.has_singleton("AndroidRuntime") else null
	if rt == null:
		return ""
	var Uri = JavaClassWrapper.wrap("android.net.Uri")
	var cur = rt.getApplicationContext().getContentResolver().query(Uri.parse(uri), PackedStringArray(["_display_name"]), "", PackedStringArray(), "")
	if JavaClassWrapper.get_exception() != null or cur == null:
		return ""
	var out := ""
	if cur.moveToFirst():
		var s = cur.getString(0)
		if s is String:
			out = s
	cur.close()
	return out if JavaClassWrapper.get_exception() == null else ""


static func _guess_ext(bytes: PackedByteArray) -> String:
	if bytes.size() >= 4 and bytes.slice(0, 4).get_string_from_ascii() == "glTF":
		return "glb"
	if bytes.size() >= 3 and bytes.slice(0, 3).get_string_from_ascii() == "ply":
		return "ply"
	if bytes.size() >= 18 and bytes.slice(0, 18).get_string_from_ascii() == "Kaydara FBX Binary":
		return "fbx"
	if bytes.size() >= 4 and bytes[0] == 0x50 and bytes[1] == 0x4B and bytes[2] == 3 and bytes[3] == 4:
		return "zip"
	if bytes.size() >= 4 and bytes[0] == 0xFF and bytes[1] == 0xFE and bytes[2] == 0xFF:
		return "skp"
	var head0 := bytes.slice(0, mini(bytes.size(), 2048)).get_string_from_ascii()
	if head0.contains("<COLLADA"):
		return "dae"
	var head := bytes.slice(0, mini(bytes.size(), 512)).get_string_from_ascii()
	if head.begins_with("solid") or bytes.size() >= 84 and 84 + bytes.decode_u32(80) * 50 == bytes.size():
		return "stl"
	return "obj"


func _model_loaded(m: Node3D) -> void:
	if m == null:
		_status.text = "読み込めませんでした: " + ModelLoader.last_error
		if not _swap_from.is_empty():
			_status.text += "\n「%s」は元のモデルのままです。" % _swap_from.get("name", "")
			_save_status.text = _status.text
			_drop_swap()
		return
	if not _swap_from.is_empty():
		ModelLoader.last_vehicle = {}  # 書き出した .zip に差し替えたとき: 中の設定は使わない
	model = m
	_info = ModelLoader.last_info
	var sea := remove_sea_planes(m)  # glb など、どの形式でも海面の板は船の形の計算を狂わせる
	if sea > 0:
		_info += ("\n" if _info != "" else "") + "モデルに入っていた海面 (大きな平らな板) を %d 枚取り除きました" % sea
	# 色の画像から法線マップを作って凹凸を浮き出させる (スマホは画像を小さめに)
	var nm := ModelLoader.add_auto_normal_maps(m, 512 if OS.has_feature("mobile") or OS.has_feature("web") else 1024)
	if nm > 0:
		_info += ("\n" if _info != "" else "") + "色の画像から凹凸 (法線マップ) を %d 個の材質に作りました" % nm
	analyzer = HullAnalyzer.from_model(m)
	_settling = true  # 新しいモデルの形が出るまで保存しない (spec はまだ前のモデルのもの)
	_hist.clear()  # 別のモデル: 前のモデルの設定には戻さない
	_hist_i = -1
	history_changed.emit()
	_weight_mode = ""
	if _cfg_pending.is_empty() and not ModelLoader.last_vehicle.is_empty():
		# 書き出した乗り物 (.zip に vehicle.json) を読んだ: 名前と設定ごと、新しい乗り物として
		var v: Dictionary = ModelLoader.last_vehicle
		ModelLoader.last_vehicle = {}
		_record = VehicleLibrary.new_record(String(v.get("kind", "ship")))
		_record["name"] = String(v.get("name", ""))
		_record["ship"] = v.get("ship", {})
		_record["lights"] = v.get("lights", {})
		_record["axes"] = v.get("axes", {})
		_record["funnels"] = v.get("funnels", [])
		_record["weapons"] = v.get("weapons", {})
		_record["bridge"] = v.get("bridge", [])
		_record["views"] = v.get("views", [])
		_record["ship_class"] = v.get("ship_class", "power")
		_record["ice_class"] = v.get("ice_class", "none")
		_record["gear"] = v.get("gear", {})
		_record["turn_diameter"] = v.get("turn_diameter", 0.0)
		_record["thrusters"] = v.get("thrusters", {})
		_record["screws"] = v.get("screws", {})
		_record["bulkheads"] = v.get("bulkheads", {})
		_record["fittings"] = v.get("fittings", [])
		_record["sub"] = v.get("sub", {})
		_record["sails"] = v.get("sails", {})
		_name.text = _record["name"]
		Glyphs.can_show(_name.text)
		_cfg_pending = _record
	if not _cfg_pending.is_empty():
		_record = _cfg_pending
		_saved = SisterShips.norm(_record)
		_name.text = String(_record.get("name", ""))
		_want = want_from_record(_cfg_pending)
		if SisterShips.has_frame(_swap_from) and (_want["rot"] as Basis).is_equal_approx(Basis.IDENTITY):
			_want["rule"] = HullAnalyzer.RULE  # 手で回していない船: 新しいモデルの向きは今の規則で (前後・喫水は _fit_swap が元に合わせる)
		_weight_mode = String(_cfg_pending.get("ship", {}).get("weight_mode", ""))
		_set_light_inputs(_cfg_pending)
		_turn.set_value_no_signal(float(_cfg_pending.get("turn_diameter", 0.0)))
		thruster_cfg = (_cfg_pending.get("thrusters", {}) as Dictionary).duplicate()
		screw_cfg = (_cfg_pending.get("screws", {}) as Dictionary).duplicate(true)
		bulkhead_cfg = (_cfg_pending.get("bulkheads", {}) as Dictionary).duplicate(true)
		sub_cfg = (_cfg_pending.get("sub", {}) as Dictionary).duplicate()
		sail_cfg = (_cfg_pending.get("sails", {}) as Dictionary).duplicate()
		ShipAppendages.overrides_from_dict(m, _cfg_pending.get("axes", {}))
		funnel_tab.set_funnels(_cfg_pending.get("funnels", []), funnel_tab.mt)
		place_tab.set_items(_cfg_pending.get("fittings", []))
		weapon_tab.set_cfg(_cfg_pending.get("weapons", {}))
		_set_bridge_from(_cfg_pending)
		_set_class(String(_record.get("ship_class", "power")))
		_set_ice_class(String(_record.get("ice_class", "none")))
		BridgeConfig.from_dict(_cfg_pending.get("gear", {}))
		var m0: Dictionary = _record.get("model", {})
		if _src_bytes.is_empty() and m0.get("sha256", "") != "" and FileAccess.file_exists(_src_path) \
				and VehicleLibrary.model_path(m0) == "":
			_record["model"] = {}  # 見つからなかったモデルを開き直した: 記録し直す
		_cfg_pending = {}
	else:
		_want = _auto_want()
		if _record.get("rev", 0) > 0 or String(_record.get("model", {}).get("sha256", "")) != "":
			_record = VehicleLibrary.new_record()  # 別のモデル = 別の乗り物
			_name.text = ""
			_set_class("power")
			_set_ice_class("none")
		_set_light_inputs({})
		_turn.set_value_no_signal(0.0)
		thruster_cfg = {}
		screw_cfg = {}
		bulkhead_cfg = {}
		sub_cfg = {}
		sail_cfg = {}
		funnel_tab.set_funnels([], funnel_tab.mt)
		place_tab.set_items([])
		weapon_tab.set_cfg({})
		bridge_model = null
		views = []
	_kg.set_meta("user", _want["kg"] > 0.0)
	_speed.set_meta("user", _want["speed_kn"] > 0.0)
	_status.text = "%s (%d 三角形) の形を計算中…" % [_file_name, analyzer.raw_tris.size() / 3]
	_run()


# ======================================================================
# 計算 (別スレッド)
# ======================================================================

func _apply_settings() -> void:
	if analyzer == null:
		return
	_want = _ui_want()
	_run()


## 画面に出ている値 (全長・喫水か重さ・重心・速力) を次の計算の設定にする
func _ui_want() -> Dictionary:
	var w := _auto_want(_want.get("rot", Basis.IDENTITY))
	w["flip"] = _want.get("flip", false)
	w["rule"] = _want.get("rule", HullAnalyzer.RULE)
	w["length"] = _len.value
	if _weight_mode == "draft":
		w["draft"] = _draft.value
	elif _weight_mode == "mass":
		w["mass_t"] = _mass.value
	elif spec:
		w["draft"] = spec.draft  # 自動で決めた喫水のまま、長さだけ変える
		if absf(_len.value - spec.length_overall) > 1.0e-3:
			w["draft"] = spec.draft * _len.value / spec.length_overall
	w["kg"] = _kg.value if _kg.get_meta("user") else 0.0
	w["speed_kn"] = _speed.value if _speed.get_meta("user") else 0.0
	return w


func _run() -> void:
	if _task >= 0:
		_rerun = true  # 計算が終わったら、いまの設定でもう一度
		return
	_set_inputs_enabled(false)
	_status.text = "%s の形を計算中…" % _file_name
	var a := analyzer
	var w := _want if not _want.is_empty() else _auto_want()
	_set_analyzer(a, w)
	a.submarine = bool(sub_cfg.get("on", SubParts.model_is_submarine(model)))
	_task = WorkerThreadPool.add_task(func():
		_pending = a.analyze()
		_finished.call_deferred(), true, "船体の形の計算")   # 画面で待っているので、地形などの裏の仕事より先に


func _finished() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if _rerun:
		_rerun = false
		_pending = null
		_run()
		return
	_set_inputs_enabled(true)
	_apply.text = "この設定で浮かべる"
	var s := _pending
	_pending = null
	if s == null:
		_status.text = "船体の形が作れませんでした (水に浮く部分が見つかりません)"
		if not _swap_from.is_empty():
			_status.text += "\n保存した「%s」はまだ元のモデルのままです。" % _swap_from.get("name", "")
		return
	if _fit_swap(s):
		_run()
		return
	spec = s
	_settling = false
	var swapped := not _swap_from.is_empty()
	if swapped:
		_finish_swap()
	ShipAppendages.measure(model, s)
	if _want.get("keep", false):
		_want.erase("keep")
		_want["length"] = s.length_overall
	funnel_tab.set_transform(s.model_transform, model_box())
	place_tab.apply_to_spec(s)
	place_tab.set_transform(s.model_transform, funnel_tab.model_box)
	_refresh_bridge()
	bridge_changed.emit()
	_len.set_value_no_signal(s.length_overall)
	_draft.set_value_no_signal(s.draft)
	_mass.set_value_no_signal(s.mass / 1000.0)
	_kg.set_value_no_signal(s.kg)
	_speed.set_value_no_signal(s.design_speed * 1.943844)
	_status.text = _file_name + (("\n" + _info) if _info != "" else "")
	_result.text = describe(s)
	var found := ShipAppendages.find_nodes(model)
	var n_prop := found.filter(func(it): return it[1] == "prop").size()
	var n_rud := found.size() - n_prop
	_parts.text = "スクリュー: 直径 %.2f m（%s）%s\n舵: 面積 %.2f m²（%s）\n\n「舵」「rudder」「スクリュー」「propeller」などの名前の部品は、舵角・回転に合わせて動きます。" % [
		s.propeller_diameter, ("モデルの %d 個から" % s.n_props) if s.prop_from_model else "形と速さから自動",
		("　モデルの部品 %d 個が回ります" % n_prop) if n_prop > 0 else "",
		s.rudder_area, "モデルの舵 %d 枚から" % n_rud if s.rudder_from_model else "自動"]
	# 保存済みの乗り物は、変えた設定をすぐ上書き。ただし開いただけ (設定が同じ) なら書かない:
	# 古い設定のまま新しい時刻で保存すると、同期で別の端末の新しい設定 (前後反転など) を上書きしてしまう
	_unswap_btn.visible = _record.has("before_swap") and int(_record.get("rev", 0)) > 0
	if swapped:
		var t := "「%s」のモデルを %s に差し替えました。設定はそのままです。" % [_name.text, _file_name]
		if int(_record.get("rev", 0)) > 0:
			await _store_record()
			VehicleLibrary._gc_models()  # 2 つ前のモデルのコピーを消す
			_refresh_list()
		else:
			t += "「保存」を押すと残ります。"
		_status.text += "\n" + t
		_save_status.text = t
	elif int(_record.get("rev", 0)) > 0 and not _same_settings(_record.get("ship", {}), _ship_settings()):
		await _store_record()
		_save_status.text = "「%s」に保存しました。" % _record["name"]
		_refresh_list()
	elif int(_record.get("rev", 0)) > 0 and _record.has("frame") and not SisterShips.same_frame(_record["frame"], current_frame()):
		# 向きを変えた計算の途中で保存された記録など。設定は変えていないので rev / updated は進めない
		_record["frame"] = current_frame()
		VehicleLibrary.write_raw(_record)
	_hist_push("")
	ship_requested.emit(s, model)


# ======================================================================
# 元に戻す・やり直し
# ======================================================================

func _snapshot() -> Dictionary:
	return {"ship": _ship_settings(), "turn": _turn.value, "thrusters": thruster_cfg.duplicate(), "screws": screw_cfg.duplicate(true), "sub": sub_cfg.duplicate(), "bulkheads": bulkhead_cfg.duplicate(true), "fittings": place_tab.items.duplicate(true), "lights": light_settings(), "axes": ShipAppendages.overrides_to_dict(model),
		"funnels": funnel_tab.funnels.duplicate(true), "weapons": weapon_tab.cfg.duplicate(true), "bridge": _bridge_record(), "views": views.duplicate(true)}


## いまの設定を積む。key が同じ変更が続けて来たら (スライダーを動かしている間など) 1 段にまとめる
func _hist_push(key: String) -> void:
	if _hist_busy or spec == null or model == null:
		return
	var s := _snapshot()
	if _hist_i >= 0 and var_to_str(_hist[_hist_i]) == var_to_str(s):
		return
	var now := Time.get_ticks_msec()
	_hist.resize(_hist_i + 1)  # 戻したあとに変えたら、やり直しの分は捨てる
	if key != "" and key == _hist_key and now - _hist_t < 700 and _hist_i > 0:
		_hist[_hist_i] = s
	else:
		_hist.append(s)
		_hist_i += 1
		if _hist.size() > 100:
			_hist.pop_front()
			_hist_i -= 1
	_hist_key = key
	_hist_t = now
	history_changed.emit()


func can_undo() -> bool:
	return _hist_i > 0


func can_redo() -> bool:
	return _hist_i + 1 < _hist.size()


func undo() -> void:
	_hist_go(-1)


func redo() -> void:
	_hist_go(1)


func _hist_go(d: int) -> void:
	var j := _hist_i + d
	if j < 0 or j >= _hist.size() or model == null or spec == null:
		return
	var cur: Dictionary = _hist[_hist_i]
	var s: Dictionary = _hist[j]
	_hist_i = j
	_hist_key = ""
	_hist_busy = true
	if var_to_str(cur["lights"]) != var_to_str(s["lights"]):
		_set_light_inputs(s)
		windows_changed.emit()
		_lights_edited()
	if cur["turn"] != s["turn"]:
		_turn.value = s["turn"]
	if cur["thrusters"] != s["thrusters"]:
		_put_thrusters(s["thrusters"].duplicate())
	if var_to_str(cur["screws"]) != var_to_str(s["screws"]):
		_put_screws(s["screws"].duplicate(true))
	if var_to_str(cur["bulkheads"]) != var_to_str(s["bulkheads"]):
		set_bulkheads(s["bulkheads"].duplicate(true))
	if var_to_str(cur["fittings"]) != var_to_str(s["fittings"]):
		place_tab.set_items(s["fittings"])
		_fittings_edited(true)
	if cur["sub"] != s["sub"]:
		_put_sub(s["sub"].duplicate())
	if var_to_str(cur["funnels"]) != var_to_str(s["funnels"]):
		funnel_tab.set_funnels(s["funnels"], funnel_tab.mt)
		_funnels_edited(true)
	if var_to_str(cur["weapons"]) != var_to_str(s["weapons"]):
		weapon_tab.set_cfg(s["weapons"])
		_weapons_edited(weapon_tab.cfg)
	if var_to_str([cur["bridge"], cur["views"]]) != var_to_str([s["bridge"], s["views"]]):
		_set_bridge_from(s)
		_bridge_edited(true)
	var ship_changed := not _same_settings(cur["ship"], s["ship"])
	if var_to_str(cur["axes"]) != var_to_str(s["axes"]):
		ShipAppendages.overrides_from_dict(model, s["axes"])
		if not ship_changed:
			axes_edited()
	if ship_changed:
		_want = want_from_record(s)
		_weight_mode = String(s["ship"].get("weight_mode", ""))
		_kg.set_meta("user", _want["kg"] > 0.0)
		_speed.set_meta("user", _want["speed_kn"] > 0.0)
		_run()  # 計算が終わると保存・船の作り直しもされる
	_hist_busy = false
	history_changed.emit()


static func describe(s: HullSpec) -> String:
	var g := 9.81
	var lines := PackedStringArray([
		"全長 %.2f m　水線長 %.2f m　幅 %.2f m" % [s.length_overall, s.length, s.beam],
		"喫水 %.2f m　型深さ %.2f m　乾舷 %.2f m" % [s.draft, s.depth, s.freeboard],
		"排水量 %.1f t（容積 %.1f m³）　方形係数 Cb %.2f" % [s.mass / 1000.0, s.volume, s.block_coefficient],
		"甲板まで沈めたときの浮力 %.1f t（予備浮力 %d%%）" % [s.max_volume * 1.025, int(100.0 * (s.max_volume / maxf(s.volume, 1.0e-6) - 1.0))],
		"浮心 KB %.2f m　BM %.2f m　重心 KG %.2f m" % [s.center_of_buoyancy.y + s.draft, s.bm, s.kg],
		"GM %.2f m　横揺れの周期 %.1f 秒" % [s.gm, s.roll_period],
		("機関: 係留推力 %.1f kN（静かな海で全速 %.1f ノットになる大きさ）" if s.speed_from_user else
			"機関: 係留推力 %.1f kN（%.1f ノットで走れる大きさ。最高速力を入れると変えられます）") % [s.max_thrust / 1000.0, s.design_speed * 1.943844],
		"プロペラ直径 %.2f m × %d 個　舵面積 %.2f m²" % [s.propeller_diameter, s.n_props, s.rudder_area],
	])
	for n in s.notes:
		lines.append("・" + n)
	return "\n".join(lines)
