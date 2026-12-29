class_name Hud
extends CanvasLayer
## 計器表示と操作。画面の見た目・置き方は shipsim と同じ:
## 左下にテレグラフ (機関指令)、右下に舵輪と舵角計、右上に計器 (TELEMETRY)。
## スマホ・タブレットは指で、PC はマウスとキーボードで操作できる。
##   W/S: テレグラフを一段ずつ  X: 停止  Q: スタンバイ  E: 機関終了
##   A/D: 舵輪を回す  C: 舵中央  1〜5: 海況  T: 時刻  G: 画質
##   V: 視点 (外から / 船橋 / 足した視点)  R: 計器 (レーダー / GPS チャート / 隠す)  [ ]: レーダー・チャートの距離
##   矢印キーでも同じ (↑↓ テレグラフ、←→ 舵輪)  F11 / Alt+Enter: 全画面  F12: スクショ  H: 操作の説明を出す・隠す
## 画面の何もない所をドラッグで視点を回し、2本指でズーム。

signal sea_state_requested(level: int)
signal time_requested
signal quality_requested
signal view_requested
signal view_list_requested
signal binoc_requested
signal shot_requested

const SEA_NAMES: Array[String] = ["凪", "穏やか", "やや波", "波高い", "荒れ"]
const SHIP_HELP := "W/S・↑↓ テレグラフ  X 停止  Q スタンバイ  E 機関終了  A/D・←→ 舵輪  C 舵中央  J/L・U/O スラスター  P 自動操船  , . 針路  1〜5 海況  T 時刻  G 画質  F 汽笛  PgUp/PgDn 潜航の深さ  N 照準・潜望鏡  I 捉える  Space 撃て・魚雷  V 視点  B 双眼鏡  R 計器  [ ] 距離  M 海図  F11 全画面  F12 撮影  H 説明を隠す  - ^ 時間の速さ  |  ドラッグ: 視点  ホイール: ズーム"
const ROCKET_HELP := "Space 点火・停止   B 切り離し   ↑↓←→ (W/S/A/D) 向き   Q/E 回転   Shift/Ctrl 出力   T 向きの自動   N 逆噴射\nI 自動操縦 (軌道へ・帰還)   O 軌道を円く   K 帰還   [ ] 時間の速さ   Tab 視点   G 照準   J 次の目標   H 撃て   R もう一度   F 船に戻る"
const GRAVITY_HELP := "↑↓←→ (W/S/A/D) 船首の向き   Q/E 横回転   Shift/Ctrl 速さ   X/Z 上昇・下降   N 後進   T 水平に戻す   B 内空航行   Space 重力場 入・切\nI 自動操縦 (軌道へ・帰還)   O 軌道を円く   K 帰還   [ ] 時間の速さ   Tab 視点   G 照準   J 次の目標   H 撃て   R もう一度   F 船に戻る"
const FLIGHT_HELP := "↓/S 機首上げ  ↑/W 機首下げ  ←→・A/D 傾き  Q/E 方向舵  Shift/Ctrl 出力  V/C フラップ  G 脚  B ブレーキ  K スポイラー  N 逆噴射\nY/H・T トリム  M 操縦のしかた  O 高度維持  I 自動操縦  J ホバリング  X/Z 垂直の出力  P 駐機  L 着陸灯  U 水平器  - ^ 時間の速さ  Tab 視点  R 滑走路へ  F 船に戻る"
const ACCENT := Color(0.0, 1.0, 0.8)

var ship: Ship
var ocean: Ocean
var sea_level := 2
var telegraph: Telegraph
var wheel: HelmWheel
var nav: NavDisplay
var thruster_pad: ThrusterPad
var screw_pad: ScrewPad
var tug_pad: TugPad
var autopilot: Autopilot
## 飛行機で飛んでいる間 (flight.active) は、船の操作と計器を隠してキーも飛行機へ渡す
var flight: Flight
var waterway: Waterway
## UiScale.current() の結果 (表示用)
var ui_scale := {}

var _root: Control
var _values: Array[Label] = []
const ROWS := [["Autopilot", Color(0.0, 1.0, 0.8)], ["Telegraph", Color(0.88, 0.95, 1.0)], ["Screw", Color(0.88, 0.95, 1.0)],
	["Speed", Color(0.88, 0.95, 1.0)], ["Rudder", Color(0.88, 0.95, 1.0)], ["Heading", Color(0.88, 0.95, 1.0)],
	["Roll", Color(0.67, 0.87, 1.0)], ["Pitch", Color(0.67, 0.87, 1.0)], ["Sea", Color(1.0, 0.91, 0.66)],
	["Wind", Color(0.75, 1.0, 0.85)], ["Depth", Color(0.75, 1.0, 0.85)],
	["FPS", Color(0.6, 0.7, 0.75)], ["CPU ms", Color(0.6, 0.7, 0.75)], ["Draw ms", Color(0.6, 0.7, 0.75)],
	["Memory", Color(0.6, 0.7, 0.75)], ["Build", Color(0.6, 0.7, 0.75)]]
var _body: Control
var _since_update := 1.0
var _top_box: HBoxContainer
var _telemetry: Control
var _since_top := 0.0
var _sea_button: Button
var _time_button: Button
var _fold: PanelContainer
var _fold_box: VBoxContainer
var _fold_btn: Button
## 上のボタンで開く画面 (1 つだけ開く)
var _panels: Array[Control] = []
var _view_button: Button
var _view_more: Button
var _nav_button: Button
var _binoc_button: Button
var _binoc_view: ColorRect
var _binoc_label: Label
var _scope_bar: HBoxContainer
var _help: Label
## 舵輪の左の小さなボタン (汽笛・信号)
var _side: VBoxContainer
var _toasts: Array[Label] = []
const MAX_TOASTS := 6   # お知らせを並べる段の数


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_make_binoc_view()
	_make_telemetry()
	_make_top_buttons()

	telegraph = Telegraph.new()
	telegraph.ship = ship
	_root.add_child(telegraph)
	wheel = HelmWheel.new()
	wheel.ship = ship
	_root.add_child(wheel)
	thruster_pad = ThrusterPad.new()
	thruster_pad.ship = ship
	_root.add_child(thruster_pad)
	screw_pad = ScrewPad.new()
	screw_pad.ship = ship
	screw_pad.width_changed.connect(_apply_ui_scale)
	_root.add_child(screw_pad)
	tug_pad = TugPad.new()
	tug_pad.visible = false
	tug_pad.message.connect(toast)
	_root.add_child(tug_pad)
	nav = NavDisplay.new()
	nav.ship = ship
	nav.waterway = waterway
	nav.sea_level = sea_level
	_root.add_child(nav)
	_apply_ui_scale()
	get_tree().root.size_changed.connect(_apply_ui_scale)
	add_to_group(UiScale.TOP_GROUP)
	fit_top()

	_help = Label.new()
	_help.text = SHIP_HELP
	_help.add_theme_font_size_override("font_size", 13)
	_help.add_theme_color_override("font_outline_color", Color.BLACK)
	_help.add_theme_constant_override("outline_size", 4)
	_help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help.anchor_left = 0.0
	_help.anchor_right = 1.0
	_help.anchor_top = 1.0
	_help.anchor_bottom = 1.0
	_help.offset_top = -26
	_help.offset_bottom = -6
	_help.visible = not DisplayServer.is_touchscreen_available()
	_root.add_child(_help)


## 画面の実際の大きさに合わせて全体の倍率と、テレグラフ・舵輪の大きさを決める (ui_scale.gd)。
## 窓の大きさが変わったとき・画面を回したときにも呼ぶ。
func _apply_ui_scale() -> void:
	var win := get_tree().root
	var s := UiScale.current(win)
	ui_scale = s
	if absf(win.content_scale_factor - s.text) > 0.005:
		win.content_scale_factor = s.text
	var c: float = s.control
	_place(telegraph, Vector2(0, 1), Vector2(30, -222) * c, Vector2(196, 216) * c)
	_place(wheel, Vector2(1, 1), Vector2(-218, -280) * c, Vector2(206, 274) * c)
	_place(thruster_pad, Vector2(0, 1), Vector2(30 + 196 + 14, -ThrusterPad.SIZE.y - 34 / c) * c, ThrusterPad.SIZE * c)
	_place(screw_pad, Vector2(0, 1), Vector2(30 + 196 + 14, -ScrewPad.HEIGHT - 34 / c) * c,
		Vector2(ThrusterPad.SIZE.x + 10.0 + ScrewPad.COL * ShipScrews.MAX_N, ScrewPad.HEIGHT) * c)
	# タグの画面は舵輪の左のボタンの、さらに左。スラスター・スクリューのレバーに重なる幅ならその上
	var tug_at := Vector2(-218 * c - 92 - TugPad.SIZE.x, -TugPad.SIZE.y - 30)
	var levers := screw_pad.active()
	if _root.size.x + tug_at.x < (30 + 196 + 14) * c + (screw_pad.box().end.x if levers else ThrusterPad.SIZE.x * c):
		tug_at.y = maxf(tug_at.y - (ScrewPad.HEIGHT if levers else ThrusterPad.SIZE.y) * c - 8, 62 + UiScale.top - _root.size.y)
	_place(tug_pad, Vector2(1, 1), tug_at, TugPad.SIZE)
	if flight and flight.hud:
		flight.hud.size = _root.size
		flight.hud.foot = 44.0 if _help and _help.visible else 0.0
		flight.hud.fit(c)
	if _side:
		_place(_side, Vector2(1, 1), Vector2(-218 * c - 82, -184), Vector2(74, 144))
	_place_nav.call_deferred()
	UiScale.update_top.call_deferred(win)


## 上の段のボタンと、その下に開く画面を、窓のボタンなどに隠れない高さに置く (UiScale.top)
func fit_top() -> void:
	_move_top(_top_box, 10 + UiScale.top)
	_move_top(_telemetry, 10 + UiScale.top)
	for p in _panels:
		_move_top(p, 62 + UiScale.top)
	_place_nav.call_deferred()


## 上端だけを y へ動かす。position に入れると今の大きさが最小の大きさとして残り、
## 中身が減っても (TELEMETRY を畳んでも) 枠が縮まなくなるので、offset をずらす
func _move_top(c: Control, y: float) -> void:
	var d := y - c.offset_top
	c.offset_top += d
	c.offset_bottom += d


## レーダー・チャートは左上 (上のボタンの下)。テレグラフに重ならない大きさにする
func _place_nav() -> void:
	var c: float = ui_scale.get("control", 1.0)
	var top := 64.0 + UiScale.top
	var free_h := _root.size.y - top - 222.0 * c - 12.0
	var s := clampf(minf(250.0 * c, free_h), 120.0, 250.0 * c)
	_place(nav, Vector2(0, 0), Vector2(10, top), Vector2(s, s))


func _place(c: Control, anchor: Vector2, offset: Vector2, sz: Vector2) -> void:
	c.anchor_left = anchor.x
	c.anchor_right = anchor.x
	c.anchor_top = anchor.y
	c.anchor_bottom = anchor.y
	c.offset_left = offset.x
	c.offset_top = offset.y
	c.offset_right = offset.x + sz.x
	c.offset_bottom = offset.y + sz.y


func _panel_style(border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.78)
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


func _make_telemetry() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style(ACCENT * Color(1, 1, 1, 0.6)))
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.offset_left = -270
	panel.offset_right = -10
	panel.offset_top = 10
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_root.add_child(panel)
	_telemetry = panel
	var vb := VBoxContainer.new()
	panel.add_child(vb)
	var head := Button.new()
	head.text = "TELEMETRY ▼"
	head.flat = true
	head.focus_mode = Control.FOCUS_NONE
	head.add_theme_color_override("font_color", ACCENT)
	head.add_theme_font_size_override("font_size", 14)
	vb.add_child(head)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", -2)
	vb.add_child(grid)
	for row in ROWS:
		var k := Label.new()
		k.text = row[0]
		k.add_theme_font_size_override("font_size", 14)
		k.add_theme_color_override("font_color", row[1])
		grid.add_child(k)
		var v := Label.new()
		v.add_theme_font_size_override("font_size", 14)
		v.add_theme_color_override("font_color", row[1])
		grid.add_child(v)
		_values.append(v)
	_body = grid
	head.pressed.connect(func():
		_body.visible = not _body.visible
		head.text = "TELEMETRY " + ("▼" if _body.visible else "▶"))


func _make_top_buttons() -> void:
	var hb := HBoxContainer.new()
	hb.position = Vector2(10, 10)
	hb.add_theme_constant_override("separation", 8)
	_root.add_child(hb)
	_fold_btn = _top_button("メニュー", Color(0.9, 0.95, 1.0))
	_fold_btn.pressed.connect(func():
		if panel_open():
			close_panels()
		else:
			toggle_panel(_fold))
	hb.add_child(_fold_btn)
	_top_box = hb
	_make_fold()
	_sea_button = add_menu_button("環境", "海況: " + SEA_NAMES[sea_level], Color(0.5, 0.8, 1.0))
	_sea_button.pressed.connect(func(): sea_state_requested.emit((sea_level + 1) % SEA_NAMES.size()))
	_time_button = add_menu_button("環境", "時刻: 昼", Color(1.0, 0.85, 0.55))
	_time_button.pressed.connect(func(): time_requested.emit())
	_view_button = _top_button("視点: 外", Color(0.85, 0.75, 1.0))
	_view_button.pressed.connect(func(): view_requested.emit())
	hb.add_child(_view_button)
	_view_more = _top_button("▼", Color(0.85, 0.75, 1.0))
	_view_more.pressed.connect(func(): view_list_requested.emit())
	hb.add_child(_view_more)
	_binoc_button = _top_button("双眼鏡", Color(1.0, 0.9, 0.6))
	_binoc_button.pressed.connect(func(): binoc_requested.emit())
	_binoc_button.visible = false
	hb.add_child(_binoc_button)
	_nav_button = _top_button("計器: レーダー", Color(0.45, 1.0, 0.55))
	_nav_button.pressed.connect(cycle_nav)
	hb.add_child(_nav_button)
	if OS.has_feature("pc") or OS.has_feature("web"):
		add_menu_button("画面", "全画面", Color(0.75, 0.8, 0.85), true).pressed.connect(toggle_fullscreen)
	if not DisplayServer.is_touchscreen_available():
		add_menu_button("画面", "キーの説明", Color(0.75, 0.8, 0.85)).pressed.connect(_toggle_help)


## 「メニュー」で開く画面。たまにしか使わないボタンは、見出しごとにここへ入れる
func _make_fold() -> void:
	_fold = PanelContainer.new()
	var sb := _panel_style(Color(0.9, 0.95, 1.0, 0.7))
	sb.bg_color.a = 0.9
	sb.set_content_margin_all(12)
	_fold.add_theme_stylebox_override("panel", sb)
	_fold_box = VBoxContainer.new()
	_fold_box.add_theme_constant_override("separation", 6)
	_fold.add_child(_fold_box)
	for g in ["環境", "船", "画面"]:
		var l := Label.new()
		l.text = g
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", Color(0.65, 0.75, 0.82))
		_fold_box.add_child(l)
		var grid := GridContainer.new()
		grid.name = g
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 8)
		_fold_box.add_child(grid)
	add_panel(_fold)


## メニューの中にボタンを足す (group = 環境・船・画面)。close: 押したらメニューを閉じる
func add_menu_button(group: String, text: String, col: Color, close := false) -> Button:
	var b := _top_button(text, col)
	b.custom_minimum_size = Vector2(150, 44)
	_fold_box.get_node(group).add_child(b)
	if close:
		b.pressed.connect(close_panels)
	return b


## 上のボタンで開く画面を足す (上のボタンの下、左寄せ)
func add_panel(p: Control) -> void:
	p.visible = false
	p.position = Vector2(10, 62 + UiScale.top)
	add_child(p)
	_panels.append(p)


## p を開く・閉じる。ほかの画面は閉じる
func toggle_panel(p: Control) -> void:
	var on := not p.visible
	close_panels()
	p.visible = on
	_fold_btn.text = "閉じる" if on else "メニュー"


func close_panels() -> void:
	for p in _panels:
		p.visible = false
	_fold_btn.text = "メニュー"


func panel_open() -> bool:
	return _panels.any(func(p): return p.visible)


## レーダー → GPS → 海図 → レーダー+海図 → 気象 → 隠す → レーダー
func cycle_nav() -> void:
	if flight and flight.hud._rk.cycle_map():
		return
	if not nav.visible:
		nav.visible = true
		nav.mode = NavDisplay.Mode.RADAR
	elif nav.mode == NavDisplay.Mode.WEATHER:
		nav.visible = false
	else:
		nav.mode = (nav.mode + 1) as NavDisplay.Mode
	name_nav("")
	nav.queue_redraw()


## 「計器」のボタンの字。t: 宇宙船の計器の名前 (空なら地上の計器)
func name_nav(t: String) -> void:
	if t == "":
		t = "なし" if not nav.visible else ["レーダー", "GPS", "海図", "重ね", "気象"][nav.mode]
	if _nav_button.text != "計器: " + t:
		_nav_button.text = "計器: " + t


## text: 視点の名前 (長い名前は、上のボタンの列があふれないよう縮める)。aboard: 船の上の視点
func set_view_name(text: String, aboard: bool) -> void:
	_view_button.text = "視点: " + (text if text.length() <= 6 else text.left(5) + "…")
	_binoc_button.visible = aboard


## 双眼鏡で覗いた形 (2 つの丸、外は黒) と倍率
func _make_binoc_view() -> void:
	_binoc_view = ColorRect.new()
	_binoc_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_binoc_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_binoc_view.visible = false
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform bool u_scope = false;   // 潜望鏡: 丸 1 つと十字の目盛り
void fragment() {
	vec2 px = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 p = (UV - 0.5) * px / px.y;   // 縦 = 1
	float r = 0.47;
	float dx = min(0.27, 0.5 * px.x / px.y - r);
	float d = min(length(p - vec2(-dx, 0.0)), length(p - vec2(dx, 0.0)));
	float a = smoothstep(r - 0.03, r, d);
	// 縁を少し暗く (レンズの周辺減光)
	a = max(a, smoothstep(r - 0.25, r, d) * 0.35);
	if (u_scope) {
		float rs = length(p);
		a = max(smoothstep(r - 0.006, r, rs), smoothstep(r - 0.12, r, rs) * 0.3);
		float w = 1.0 / px.y;
		vec2 q = abs(p);
		float tick = step(abs(fract(q.x / 0.05 + 0.5) - 0.5) * 0.05, w * 0.7) * step(q.y, 0.012) + step(abs(fract(q.y / 0.05 + 0.5) - 0.5) * 0.05, w * 0.7) * step(q.x, 0.012);
		float line = step(min(q.x, q.y), w * 0.7) * step(0.02, max(q.x, q.y));
		a = max(a, 0.75 * clamp(line + tick, 0.0, 1.0) * step(rs, r));
	}
	COLOR = vec4(0.0, 0.0, 0.0, a);
}"""
	var m := ShaderMaterial.new()
	m.shader = sh
	_binoc_view.material = m
	_root.add_child(_binoc_view)
	_binoc_label = Label.new()
	_binoc_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_binoc_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_binoc_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_binoc_label.position.y -= 90
	_binoc_label.add_theme_font_size_override("font_size", 20)
	_binoc_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.6))
	_binoc_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_binoc_view.add_child(_binoc_label)
	_scope_bar = HBoxContainer.new()
	_scope_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_scope_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_scope_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_scope_bar.position.y -= 34
	_scope_bar.add_theme_constant_override("separation", 8)
	_scope_bar.visible = false
	_binoc_view.add_child(_scope_bar)


## 潜望鏡を覗いているときに下に出すボタンを足す
func add_scope_button(text: String, col: Color) -> Button:
	var b := _top_button(text, col)
	_scope_bar.add_child(b)
	return b


func set_scope_text(text: String) -> void:
	_binoc_label.text = text


func set_binoc(on: bool, zoom: float, is_scope := false) -> void:
	_binoc_view.visible = on
	(_binoc_view.material as ShaderMaterial).set_shader_parameter("u_scope", is_scope)
	_scope_bar.visible = on and is_scope
	if is_scope:
		_binoc_button.text = "双眼鏡"
		return
	_binoc_label.text = "%.0f×  (ホイール・2 本指で倍率)" % zoom
	_binoc_button.text = "双眼鏡 %.0f×" % zoom if on else "双眼鏡"


## 上の段にボタンを足す (よく使うものだけ。ほかは add_menu_button)
func add_top_button(text: String, col: Color) -> Button:
	var b := _top_button(text, col)
	_top_box.add_child(b)
	return b


## 舵輪の左にボタンを足す (汽笛など、操船中にすぐ押すもの)
func add_side_button(text: String, col: Color) -> Button:
	if _side == null:
		_side = VBoxContainer.new()
		_side.add_theme_constant_override("separation", 8)
		_side.alignment = BoxContainer.ALIGNMENT_END   # 数が少なければ下に詰める
		_side.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(_side)
		_apply_ui_scale()
	var b := _top_button(text, col)
	_side.add_child(b)
	return b


## 船を入れ替えたとき
func set_ship(s: Ship) -> void:
	ship = s
	telegraph.ship = s
	wheel.ship = s
	wheel.set_design(wheel.design)
	thruster_pad.ship = s
	screw_pad.ship = s
	nav.set_ship(s)


func _top_button(text: String, col: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", 17)
	b.add_theme_color_override("font_color", col)
	b.add_theme_color_override("font_hover_color", col.lightened(0.3))
	b.add_theme_color_override("font_pressed_color", col.lightened(0.3))
	for s in ["normal", "hover", "pressed"]:
		var sb := _panel_style(col)
		if s == "pressed":
			sb.bg_color = Color(0.1, 0.2, 0.3, 0.9)
		b.add_theme_stylebox_override(s, sb)
	return b


func set_sea_level(level: int) -> void:
	sea_level = level
	if nav:
		nav.sea_level = level
	if _sea_button:
		_sea_button.text = "海況: " + SEA_NAMES[level]


func set_time_name(n: String) -> void:
	if _time_button:
		_time_button.text = "時刻: " + n


## 撮影した合図に、画面を一瞬だけ白くする
func flash() -> void:
	var r := ColorRect.new()
	r.color = Color(1, 1, 1, 0.55)
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(r)
	var tw := r.create_tween()
	tw.tween_property(r, "color:a", 0.0, 0.25)
	tw.tween_callback(r.queue_free)


## 画面の上の方に少しのあいだ出すお知らせ。
## 同じ key のお知らせがまだ出ていれば、行を増やさずその文を書き換えて時間を延ばす (key を省くと文が同じもの)
func toast(text: String, sec := 6.0, key := "") -> void:
	if key == "":
		key = text
	var row := -1
	for i in _toasts.size():
		if is_instance_valid(_toasts[i]) and _toasts[i].get_meta("key") == key:
			var old := _toasts[i]
			old.text = text
			old.modulate.a = 1.0
			_fade_toast(old, sec)
			return
		if row < 0 and not is_instance_valid(_toasts[i]):
			row = i
	# 前のお知らせがまだ出ていれば、その下の空いた段に出す。段がいっぱいなら一番古いものと入れ替える
	if row < 0 and _toasts.size() < MAX_TOASTS:
		row = _toasts.size()
		_toasts.append(null)
	elif row < 0:
		row = 0
		for i in _toasts.size():
			if int(_toasts[i].get_meta("at")) < int(_toasts[row].get_meta("at")):
				row = i
		_toasts[row].queue_free()
	var l := Label.new()
	l.set_meta("key", key)
	l.text = text
	l.add_theme_font_size_override("font_size", 16)
	l.add_theme_color_override("font_color", Color(1.0, 0.92, 0.6))
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 5)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.anchor_right = 1.0
	_toasts[row] = l
	l.offset_top = 64 + UiScale.top + 24 * row
	_root.add_child(l)
	_fade_toast(l, sec)


func _fade_toast(l: Label, sec: float) -> void:
	l.set_meta("at", Time.get_ticks_usec())
	if l.has_meta("tween"):
		(l.get_meta("tween") as Tween).kill()
	var tw := l.create_tween()
	l.set_meta("tween", tw)
	tw.tween_interval(sec)
	tw.tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


## 船から見た風 (相対風): 速さと、船首から右舷・左舷へ何度の向きから吹いてくるか
func _wind_text(i: Dictionary) -> String:
	if i.wind_rel_kn < 0.5:
		return "—"
	var a: float = i.wind_rel_deg
	var side := "正面" if absf(a) < 5.0 else ("右" if a > 0.0 else "左")
	if absf(a) > 175.0:
		side = "真後ろ"
	return "%.0f kn %s%s  %.1f kN" % [i.wind_rel_kn, side, ("" if side in ["正面", "真後ろ"] else " %.0f°" % absf(a)), i.wind_kN]


func _depth_text(i: Dictionary) -> String:
	if i.sub_depth > 1.0:
		return "潜航 %.1f m  水深 %s" % [i.sub_depth, "%.0f m" % i.sub_bottom if is_finite(i.sub_bottom) else "不明"]
	var t := "深い"
	if is_finite(i.depth):
		t = "%.1f m  余裕 %.2f m" % [i.depth, i.ukc]
		if i.squat > 0.02:
			t += "  沈下 %.2f" % i.squat
	if i.get("aground", false):
		t += "  座礁!"
	if i.get("ashore", false):
		t += "  陸に衝突!"
	return t


static func toggle_fullscreen() -> void:
	if DisplayServer.window_get_mode() in [DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.keycode == KEY_F11 or (event.keycode == KEY_ENTER and event.alt_pressed):
		toggle_fullscreen()
		get_viewport().set_input_as_handled()
		return
	if flight and flight.active and flight.key(event.keycode):
		get_viewport().set_input_as_handled()
		return
	match event.keycode:
		KEY_W, KEY_UP: telegraph.step(1)
		KEY_S, KEY_DOWN: telegraph.step(-1)
		KEY_X: telegraph.set_order(0)
		KEY_Q: telegraph.set_order(Telegraph.STANDBY)
		KEY_E: telegraph.set_order(Telegraph.FWE)
		KEY_C: wheel.midships()
		KEY_T: time_requested.emit()
		KEY_G: quality_requested.emit()
		KEY_V: view_requested.emit()
		KEY_B: binoc_requested.emit()
		KEY_F12: shot_requested.emit()
		KEY_R: cycle_nav()
		KEY_BRACKETLEFT: nav.cycle_range(-1)
		KEY_BRACKETRIGHT: nav.cycle_range(1)
		KEY_H: _toggle_help()
		KEY_ESCAPE:
			if panel_open():
				close_panels()
			elif DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
		_:
			var k: int = event.keycode
			if k >= KEY_1 and k <= KEY_5:
				sea_state_requested.emit(k - KEY_1)
			return
	get_viewport().set_input_as_handled()


func _toggle_help() -> void:
	_help.visible = not _help.visible
	_apply_ui_scale()


## 飛行機に乗る・船に戻る: 船のテレグラフ・舵輪などを隠して、飛行機の計器を出す
func set_flying(on: bool) -> void:
	for c: Control in [telegraph, wheel, thruster_pad, screw_pad, tug_pad]:
		if on:
			if c.process_mode != Node.PROCESS_MODE_DISABLED:
				c.set_meta("was", c.visible)
			c.process_mode = Node.PROCESS_MODE_DISABLED
			c.visible = false
		else:
			c.process_mode = Node.PROCESS_MODE_INHERIT
			c.visible = c.get_meta("was", true)
	if _side:
		_side.visible = not on
	_view_more.visible = not on
	# 船の数字の行 (海況と、動きの重さは残す)
	for n in _values.size():
		if n < 11 and ROWS[n][0] != "Sea":
			_values[n].visible = not on
			_body.get_child(n * 2).visible = not on
	_help.text = (GRAVITY_HELP if flight.plane is GravityShip else ROCKET_HELP if flight.plane is Rocket else FLIGHT_HELP) if on else SHIP_HELP
	_help.offset_top = -46 if on else -26
	flight.hud.visible = on
	name_nav.call_deferred("")
	if not on:
		_binoc_button.visible = false
	_apply_ui_scale()


func _process(delta: float) -> void:
	_since_top += delta
	if _since_top > 0.5:
		_since_top = 0.0
		UiScale.update_top(get_tree().root)
	if ship == null:
		return
	var flying := flight != null and flight.active
	if flying:
		pass
	elif Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		wheel.turn_by_key(-1.0, delta)
	if not flying and (Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT)):
		wheel.turn_by_key(1.0, delta)
	if not _body.visible:
		return
	# 数字の表示は 1 秒に 10 回で十分 (文字を作り直すのは、スマホではそれなりに重い)
	_since_update += delta
	if _since_update < 0.1:
		return
	_since_update = 0.0
	var i := ship.info()
	var vals := [
		autopilot.mode_name() if autopilot else "—",
		Telegraph.JP[telegraph.order] + ("" if telegraph.answer == telegraph.order else "（応答待ち）"),
		"%+d%%   %.1f kN" % [int(i.throttle * 100.0), i.thrust_kN],
		"%.1f kn" % i.speed_kn,
		"%+.1f°" % i.rudder_deg,
		"%03d°" % int(i.heading_deg),
		"%+.1f°" % i.roll_deg,
		"%+.1f°" % i.pitch_deg,
		SEA_NAMES[sea_level],
		_wind_text(i),
		_depth_text(i),
		"%d  (3D %dx%d)" % [Engine.get_frames_per_second(), GraphicsQuality.render_size(get_viewport()).x, GraphicsQuality.render_size(get_viewport()).y],
		"処理 %.1f  物理 %.1f" % [Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0],
		"CPU %.1f  GPU %s  %s" % [RenderingServer.viewport_get_measured_render_time_cpu(get_viewport().get_viewport_rid()) + RenderingServer.get_frame_setup_time_cpu(),
			_gpu_text(), "GL" if GraphicsQuality.is_compat() else "VK"],
		"%d MB  画像 %d MB" % [OS.get_static_memory_usage() >> 20, int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) >> 20],
		("%d" % BuildInfo.BUILD) if BuildInfo.BUILD > 0 else "手元の版",
	]
	for n in vals.size():
		_values[n].text = vals[n]


## GPU の時間。Web・Windows の GL 版や iPad では Godot が GPU の時間を測れず 0 が返る
## (描画は GPU でしているが、時間が分からない) ので「—」と出す
func _gpu_text() -> String:
	var g := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	return "—" if g <= 0.0 else "%.1f" % g
