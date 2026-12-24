class_name UiScale
extends RefCounted
## 画面の「実際の大きさ」に合わせて計器・操作パネルの大きさを決める。
##
## project.godot は 960×540 を基準に画面いっぱいへ引き伸ばす (canvas_items)。
## そのままだと、どの機械でも舵輪が画面の高さの約半分になり、
## スマホではちょうどよいが、iPad やパソコンの大きな画面では手のひらより大きくなってしまう。
##
## そこで機械ごとの「論理ピクセル」(Android の dp、iOS の pt、Windows の表示スケール、
## ブラウザの CSS px。どれも人の目から見てほぼ同じ大きさになる単位) を使い、
##   文字・パネル: 1 基準単位 = TEXT_DP[種類] 論理ピクセル
##   テレグラフ: 高さ CONTROL_DP[種類] 論理ピクセル (舵輪も同じ倍率)
## になるように縮める。今より大きくはしない (スマホ・小さな窓は今のまま)。

enum Kind { PHONE, TABLET, DESKTOP }
const KIND_NAMES := ["スマホ", "タブレット", "パソコン"]

## 1 基準単位あたりの論理ピクセル。スマホ (Xperia 5 III) の今の大きさが約 0.76。
const TEXT_DP := [0.8, 0.9, 1.05]
## テレグラフの高さ [論理ピクセル]。スマホの今の大きさが約 165。
const CONTROL_DP := [165.0, 200.0, 185.0]
const BASE := Vector2(960, 540)
const TELEGRAPH_H := 216.0


## 1 論理ピクセルが何物理ピクセルか
## 試験用: `-- --ui-density=2.0 --ui-kind=tablet` で機械の種類を真似できる
static func density() -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ui-density="):
			return clampf(a.substr(13).to_float(), 0.75, 4.0)
	var d := 1.0
	match OS.get_name():
		"Web":
			d = _web_density()
		"iOS", "macOS":
			d = DisplayServer.screen_get_scale()
		"Android":
			d = DisplayServer.screen_get_dpi() / 160.0
		_:
			# Windows / Linux: 表示スケール込みの DPI (100% で 96)
			d = DisplayServer.screen_get_dpi() / 96.0
	return clampf(d, 0.75, 4.0)


static func kind(win_px: Vector2, dens: float) -> Kind:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ui-kind="):
			return ["phone", "tablet", "desktop"].find(a.substr(10)) as Kind
	var short_dp := minf(win_px.x, win_px.y) / dens
	# 画面の短い辺で決める。窓の大きさではなく画面の大きさを見る (パソコンの小さな窓は DESKTOP)
	var scr := Vector2(DisplayServer.screen_get_size())
	if scr.x > 0.0 and scr.y > 0.0:
		short_dp = maxf(short_dp, minf(scr.x, scr.y) / dens)
	if short_dp < 480.0:
		return Kind.PHONE
	if _has_touch() and OS.get_name() in ["Android", "iOS", "Web"]:
		return Kind.TABLET
	return Kind.DESKTOP


## {text: 画面全体 (Window.content_scale_factor) の倍率, control: テレグラフ・舵輪にさらに掛ける倍率}
static func compute(win_px: Vector2, dens: float, k: Kind) -> Dictionary:
	# 引き伸ばしで 1 基準単位が何物理ピクセルになっているか (aspect=expand なので短い方)
	var stretch := maxf(minf(win_px.x / BASE.x, win_px.y / BASE.y), 0.01)
	var text := clampf(TEXT_DP[k] * dens / stretch, 0.4, 1.0)
	var eff := stretch * text
	var control := clampf(CONTROL_DP[k] * dens / (TELEGRAPH_H * eff), 0.5, 1.0 / text)
	# 小さな窓で舵輪が画面からはみ出さないよう、高さの 55% までに抑える (舵輪の高さ = テレグラフの 1.27 倍)
	control = minf(control, 0.55 * win_px.y / (TELEGRAPH_H * 1.27 * eff))
	return {"text": text, "control": maxf(control, 0.3), "kind": k}


## 設定画面で選んだ文字・ボタンの大きさの倍率
static var user := 1.0
## 倍率を上げても、画面の高さがこれ [基準単位] より狭くならないようにする (設定などの画面が入る高さ)
const MIN_H := 460.0


static func current(win: Window) -> Dictionary:
	var px := Vector2(win.size)
	var d := density()
	var s := compute(px, d, kind(px, d))
	if user != 1.0:
		var stretch := maxf(minf(px.x / BASE.x, px.y / BASE.y), 0.01)
		var t: float = s.text
		s.text = t * minf(user, maxf(px.y / (stretch * t * MIN_H), 1.0))
		# テレグラフ・舵輪は画面の高さの 55% まで
		s.control = minf(s.control, maxf(0.55 * px.y / (TELEGRAPH_H * 1.27 * stretch * s.text), 0.3))
	return s


## 上の段のボタンを下げる量 [基準単位]。iPad を窓で使うと左上に閉じる・小さくするボタンが重なるので、その下へずらす。
## 変わったら TOP_GROUP の画面の fit_top() が呼ばれる
static var top := 0.0
const TOP_GROUP := "fit_top"
## 上の段のボタンは初めから上に 10 空いている。システムの部品との間はこれだけ空ける
const TOP_MARGIN := 10.0
const TOP_GAP := 4.0
static var _ios_window: Object


## システムの部品に隠れる高さ inset_px [物理ピクセル] から、下げる量を決める。per_unit: 1 基準単位の物理ピクセル
static func top_shift(inset_px: float, per_unit: float) -> float:
	if inset_px <= 0.0 or per_unit <= 0.0:
		return 0.0
	return maxf(inset_px / per_unit + TOP_GAP - TOP_MARGIN, 0.0)


## 上の余白を調べ直す。窓の大きさが同じでもボタンが出たり消えたりするので、hud.gd がときどき呼ぶ
static func update_top(win: Window) -> void:
	var t := top_shift(_top_inset_px(), float(win.size.y) / maxf(win.get_visible_rect().size.y, 1.0))
	if absf(t - top) > 0.5:
		top = t
		win.get_tree().call_group(TOP_GROUP, "fit_top")


## 試験用: `-- --ui-top=40` で上の余白 [論理ピクセル] を真似できる
static func _top_inset_px() -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ui-top="):
			return a.substr(9).to_float() * density()
	if OS.get_name() != "iOS":
		return 0.0
	if _ios_window == null and ClassDB.class_exists("IOSWindowInfo"):
		_ios_window = ClassDB.instantiate("IOSWindowInfo")
	if _ios_window == null:
		return float(DisplayServer.get_display_safe_area().position.y)
	return float(_ios_window.call("top_inset")) * DisplayServer.screen_get_scale()


## ブラウザ: 描いている画素数 ÷ CSS px。devicePixelRatio だけだと、ページの拡大・
## hidpi なしの描画・iPad の「デスクトップ用サイト」で合わないことがあるので実際の大きさで測る
static func _web_density() -> float:
	var css_w := float(str(JavaScriptBridge.eval("window.innerWidth||0", true)).to_float())
	var px_w := float(DisplayServer.window_get_size().x)
	if css_w > 10.0 and px_w > 10.0:
		return px_w / css_w
	return DisplayServer.screen_get_scale()


## iPad の Safari は Mac のふりをするので、ブラウザでは指で触れる点の数も見る
static func _has_touch() -> bool:
	if DisplayServer.is_touchscreen_available():
		return true
	if OS.get_name() == "Web":
		return float(str(JavaScriptBridge.eval("navigator.maxTouchPoints||0", true)).to_float()) > 0.0
	return false
