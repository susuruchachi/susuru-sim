class_name Telegraph
extends Control
## 機関指令のテレグラフ。デザインは shipsim と同じ 7 種類 (BridgeConfig.TELEGRAPHS):
##   olympic / queenmary: 真鍮の丸型 (文字盤の両端が STAND BY と FINISHED WITH ENGINES)
##   warship: 軍艦のメーター型、modern: 押しボタン式、rotary: 回転つまみ、tilt: 左右に倒すレバー、fore: 前後に倒すレバー
## ハンドル (針・レバー) を指でドラッグするか、文字・ボタンの所をタップして指令する。
## 指令すると船橋のベルが鳴り、少しして機関室が応答のベルを鳴らして応答の針が追いつき、それから機関が回転を変える。
## 機関終了のあとに速度を指令すると、機関を起こすのに時間がかかるので応答が遅れる。

signal order_changed(order: int)

const STANDBY := 4
const FWE := -4
## 応答までの時間 [秒]。機関終了のあとはこの倍数だけ遅れる
const ANSWER_DELAY := 1.3
const FWE_WAKE := 4.0
## 指令ごとの機関出力 (前進 1〜3, 後進 -1〜-3)
const THROTTLE := {3: 1.0, 2: 0.6, 1: 0.3, 0: 0.0, -1: -0.15, -2: -0.3, -3: -0.5, 4: 0.0, -4: 0.0}
const LABEL := {3: "FULL", 2: "HALF", 1: "SLOW", 0: "STOP", -1: "SLOW", -2: "HALF", -3: "FULL",
	4: "STAND BY", -4: "FINISHED"}
const SHORT := {4: "S/B", -4: "F.W.E."}
const JP := {3: "全速前進", 2: "半速前進", 1: "微速前進", 0: "停止", -1: "微速後進", -2: "半速後進",
	-3: "全速後進", 4: "スタンバイ", -4: "機関終了"}
## 1 段の角度 (上 = 0、時計回りが正)
const STEP := {"olympic": -33.0, "queenmary": -31.0, "warship": 36.0, "rotary": 40.0, "tilt": 13.0}

const BRASS := Color(0.78, 0.6, 0.24)
const BRASS_LIGHT := Color(0.95, 0.82, 0.48)
const BRASS_DARK := Color(0.42, 0.3, 0.08)
const CHROME := Color(0.78, 0.81, 0.85)
const CHROME_DARK := Color(0.36, 0.4, 0.44)
const RED := Color(0.75, 0.08, 0.06)
const LAMP := Color(1.0, 0.23, 0.19)
const ORANGE := Color(1.0, 0.62, 0.1)

var ship: Ship
var design := "olympic"
## 船橋の指令と、機関室の応答
var order := 0
var answer := 0
var _answer_at := -1.0
var _was_fwe := false
var _handle_v := 0.0       # ハンドルの見た目の位置 (段、小数つき。ドラッグ中は指に付いてくる)
var _answer_v := 0.0
var _drag := -2            # ドラッグ中の指 (-1 = マウス, -2 = なし)
var _time := 0.0
var _player: AudioStreamPlayer
var _S := 1.0
var _o := Vector2.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(60, 60)
	BridgeConfig.load_cfg()
	design = BridgeConfig.telegraph
	ShipSounds.prepare_bells()
	_player = AudioStreamPlayer.new()
	_player.max_polyphony = 3
	add_child(_player)


func set_design(d: String) -> void:
	design = d
	_handle_v = _pos(order)
	queue_redraw()


func _dial() -> bool:
	return design == "olympic" or design == "queenmary"


## 指令の、ハンドルの位置 (丸型では特別な指令は両端。ほかの形式は STOP の位置)
func _pos(o: int) -> float:
	if absi(o) == 4 and not _dial():
		return 0.0
	return float(o)


func set_order(o: int) -> void:
	o = clampi(o, FWE, STANDBY)
	_handle_v = _pos(o)
	if o == order:
		if ship and _answer_at < 0.0:
			ship.screws.follow_all()
		queue_redraw()
		return
	var steps := absi(o - order)
	order = o
	var delay := ANSWER_DELAY * (FWE_WAKE if _was_fwe and o != FWE else 1.0)
	_answer_at = _time + delay
	_ring(false, steps)
	order_changed.emit(o)
	queue_redraw()


## 一段ずつ (キーボードの W/S)
func step(d: int) -> void:
	var o := order
	if o == STANDBY or o == FWE:
		o = 0
	set_order(clampi(o + d, -3, 3))


func _ring(ans: bool, _steps := 1) -> void:
	if ShipSounds.muted or _player == null:
		return
	var w := ShipSounds.bell(BridgeConfig.bell_kind(), ans)
	if w:
		_player.stream = w
		_player.play()


func _process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	_time += delta
	if _answer_at >= 0.0 and _time >= _answer_at:
		_answer_at = -1.0
		answer = order
		_was_fwe = answer == FWE
		_ring(true)
		if ship:
			ship.throttle_cmd = THROTTLE[answer]
			ship.screws.follow_all()
	var target := _pos(answer)
	if not is_equal_approx(_answer_v, target):
		_answer_v = move_toward(_answer_v, target, 8.0 * delta)
		queue_redraw()


# ---------------------------------------------------------------- 座標 (shipsim と同じく S × S の正方形の中の割合)

func _layout() -> void:
	_S = minf(size.x, size.y)
	_o = (size - Vector2(_S, _S)) * 0.5


func _p(x: float, y: float) -> Vector2:
	return _o + Vector2(x, y) * _S


func _ang(v: float) -> float:
	return deg_to_rad(v * STEP.get(design, 0.0))


static func _dir(a: float) -> Vector2:
	return Vector2(sin(a), -cos(a))


## 丸型以外の、スタンバイ・機関終了の小さなボタン
func _special_rects() -> Dictionary:
	if design == "modern":
		var x0 := 0.14
		var w := 0.72
		var bh := 0.9 / 8.6
		var bw := (w - 0.1) / 2.0 - 0.01
		return {STANDBY: Rect2(_p(x0 + 0.05, 0.08), Vector2(bw, bh * 0.82) * _S),
			FWE: Rect2(_p(x0 + w / 2.0 + 0.01, 0.08), Vector2(bw, bh * 0.82) * _S)}
	return {STANDBY: Rect2(_p(0.03, 0.02), Vector2(0.25, 0.1) * _S), FWE: Rect2(_p(0.72, 0.02), Vector2(0.25, 0.1) * _S)}


func _modern_row(v: int) -> Rect2:
	var bh := 0.9 / 8.6
	var k := 3 - v
	return Rect2(_p(0.19, 0.08 + (k + 1) * bh), Vector2(0.62, bh * 0.82) * _S)


# ---------------------------------------------------------------- 操作

func _gui_input(event: InputEvent) -> void:
	var pos := Vector2.INF
	var pressed := false
	var released := false
	var idx := -2
	if event is InputEventScreenTouch:
		idx = event.index
		pos = event.position
		pressed = event.pressed
		released = not event.pressed
	elif event is InputEventScreenDrag:
		idx = event.index
		pos = event.position
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
			and event.device != InputEvent.DEVICE_ID_EMULATION:
		idx = -1
		pos = event.position
		pressed = event.pressed
		released = not event.pressed
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		idx = -1
		pos = event.position
	else:
		return
	_layout()
	if pressed:
		if not Rect2(_o, Vector2(_S, _S)).grow(_S * 0.1).has_point(pos):
			return
		accept_event()
		if not _dial():
			var rs := _special_rects()
			for k in rs:
				if rs[k].has_point(pos):
					set_order(k)
					return
		if design == "modern":
			for v in range(-3, 4):
				if _modern_row(v).grow(_S * 0.01).has_point(pos):
					set_order(v)
			return
		_drag = idx
		_follow(pos)
	elif idx == _drag:
		accept_event()
		if released:
			_drag = -2
			set_order(roundi(_handle_v))
		else:
			_follow(pos)


func _follow(pos: Vector2) -> void:
	var lim := 4.0 if _dial() else 3.0
	var v := _handle_v
	if design == "fore":
		v = (_S * 0.57 + _o.y - pos.y) / (_S * 0.1)
	else:
		var piv := _p(0.5, 0.86) if design == "tilt" else _p(0.5, 0.54)
		var d := pos - piv
		if d.length() < _S * 0.04:
			return
		v = rad_to_deg(atan2(d.x, -d.y)) / STEP[design]
	_handle_v = clampf(v, -lim, lim)
	queue_redraw()


# ---------------------------------------------------------------- 描画

func _draw() -> void:
	_layout()
	match design:
		"olympic", "queenmary":
			_draw_round(design == "queenmary")
		"warship":
			_draw_warship()
		"modern":
			_draw_modern()
		"rotary":
			_draw_rotary()
		"tilt":
			_draw_tilt()
		"fore":
			_draw_fore()


func _draw_round(deco: bool) -> void:
	var c := _p(0.5, 0.54)
	var R := _S * 0.44
	var font := get_theme_default_font()
	var dark := deco
	# 胴 (ケース) と影
	draw_circle(c + Vector2(0, _S * 0.02), R * 1.02, Color(0, 0, 0, 0.35))
	draw_circle(c, R, BRASS_DARK if deco else BRASS)
	draw_arc(c, R * 0.95, PI * 1.05, PI * 1.8, 32, Color(BRASS_LIGHT, 0.8 if not deco else 0.4), R * 0.06, true)
	draw_arc(c, R * 0.905, 0, TAU, 64, Color(0.08, 0.05, 0.01, 0.5), R * 0.09, true)
	for i in 6:
		var a := deg_to_rad(30 + i * 60)
		_screw(c + _dir(a) * R * 0.905, _S * 0.012)
	# 文字盤
	draw_circle(c, R * 0.84, Color(0.06, 0.05, 0.035) if dark else Color(0.97, 0.95, 0.88))
	draw_circle(c + Vector2(-R * 0.15, -R * 0.2), R * 0.5, Color(1, 1, 1, 0.03) if dark else Color(1, 1, 0.97, 0.5))
	if deco:
		# アールデコの放射線 (サンバースト)
		for i in range(-12, 13):
			var a := deg_to_rad(i * 7.5)
			draw_line(c + _dir(a) * R * 0.2, c + _dir(a) * R * 0.8, Color(0.83, 0.69, 0.35, 0.25), 1.0, true)
		draw_arc(c, R * 0.81, 0, TAU, 64, Color(0.79, 0.64, 0.3), R * 0.02, true)
	var step: float = STEP[design]
	var line_col := Color(0.79, 0.64, 0.3, 0.7) if dark else Color(0, 0, 0, 0.45)
	# 指令中の区画をうっすら強調
	var sel := _ang(order)
	_wedge(c, R * 0.83, sel - deg_to_rad(absf(step) * 0.5), sel + deg_to_rad(absf(step) * 0.5),
		(Color(0.63, 0.78, 0.9, 0.18) if absi(order) == 4 else Color(0.83, 0.69, 0.35, 0.18)) if dark else
		(Color(0.24, 0.47, 0.86, 0.18) if absi(order) == 4 else Color(1.0, 0.78, 0.24, 0.3)))
	for v in range(-3, 4):
		var col := (Color(0.88, 0.4, 0.29) if v < 0 else (Color(0.95, 0.9, 0.75) if v == 0 else Color(0.85, 0.71, 0.35))) if dark \
			else (Color(0.7, 0.08, 0.06) if v < 0 else Color(0.06, 0.06, 0.06))
		_arc_text(font, LABEL[v], c, R * 0.68, _ang(v), int(_S * (0.052 if v == 0 else 0.046)), col, false)
	for k in range(-4, 4):
		var b := _ang(k + 0.5)
		draw_line(c + _dir(b) * R * 0.5, c + _dir(b) * R * 0.83, line_col, 1.0, true)
	# 両端: スタンバイ (前進側) と機関終了 (後進側)。下側なので文字は内向き
	var sc := Color(0.62, 0.76, 0.85) if dark else Color(0.11, 0.25, 0.45)
	_arc_text(font, "STAND BY", c, R * 0.7, _ang(4), int(_S * 0.036), sc, true)
	_arc_text(font, "FINISHED", c, R * 0.7, _ang(-4), int(_S * 0.036), sc, true)
	var fs := int(_S * 0.042)
	_text_c(font, "AHEAD", c + Vector2(-R * 0.33, -R * 0.22), fs, Color(0.85, 0.71, 0.35) if dark else Color(0.06, 0.06, 0.06))
	_text_c(font, "ASTERN", c + Vector2(R * 0.33, -R * 0.22), fs, Color(0.88, 0.4, 0.29) if dark else Color(0.7, 0.08, 0.06))
	var plate := Color(0.79, 0.64, 0.3) if dark else Color(0.23, 0.17, 0.06)
	_text_c(font, "ENGINE ORDER" if deco else "ENGINE ROOM", c + Vector2(0, R * 0.42), int(_S * 0.045), plate)
	_text_c(font, JP[order], c + Vector2(0, R * 0.58), int(_S * 0.04), plate)
	# 応答の針 (赤・内側) と、指令の針
	_needle(c, _ang(_answer_v), R * 0.42, _S * 0.018, Color(0.75, 0.13, 0.1))
	_needle(c, _ang(_handle_v), R * 0.8, _S * 0.03, BRASS if dark else Color(0.16, 0.16, 0.16))
	draw_circle(c, R * 0.09, BRASS)
	draw_circle(c + Vector2(-1, -1) * R * 0.025, R * 0.035, BRASS_LIGHT)
	# ガラスの映り込み
	draw_arc(c, R * 0.7, PI * 1.1, PI * 1.45, 24, Color(1, 1, 1, 0.12), R * 0.2, true)
	# 外のハンドル (ケースの外まで伸びる把手)
	var hd := _dir(_ang(_handle_v))
	draw_line(c + hd * R * 0.88, c + hd * R * 1.1, BRASS, _S * 0.032, true)
	draw_circle(c + hd * R * 1.14, _S * 0.045, Color(0.1, 0.1, 0.1) if deco else Color(0.36, 0.17, 0.07))
	draw_circle(c + hd * R * 1.14 + Vector2(-1, -1) * _S * 0.012, _S * 0.014, Color(1, 1, 1, 0.25))


func _palette() -> Dictionary:
	return {"panel": Color(0.125, 0.145, 0.17), "ahead": Color(0.56, 0.94, 0.68), "astern": Color(1.0, 0.54, 0.45),
		"stop": Color(0.95, 0.95, 0.95), "tick": Color(0.42, 0.46, 0.5), "sel": Color(1.0, 0.82, 0.24),
		"off": Color(0.15, 0.17, 0.19), "edge": Color(0.23, 0.25, 0.28), "sub": Color(0.6, 0.64, 0.68)}


func _vcol(P: Dictionary, v: int) -> Color:
	return P.ahead if v > 0 else (P.astern if v < 0 else P.stop)


func _draw_warship() -> void:
	var P := _palette()
	var c := _p(0.5, 0.54)
	var R := _S * 0.44
	var font := get_theme_default_font()
	draw_circle(c + Vector2(0, _S * 0.015), R * 1.01, Color(0, 0, 0, 0.4))
	draw_circle(c, R, CHROME)
	draw_arc(c, R * 0.95, PI * 1.05, PI * 1.8, 32, Color(1, 1, 1, 0.6), R * 0.05, true)
	draw_circle(c, R * 0.9, Color(0.05, 0.06, 0.06))
	draw_arc(c, R * 0.74, deg_to_rad(4) - PI * 0.5, deg_to_rad(126) - PI * 0.5, 32, Color(0.12, 0.54, 0.23), _S * 0.035)
	draw_arc(c, R * 0.74, deg_to_rad(-126) - PI * 0.5, deg_to_rad(-4) - PI * 0.5, 32, Color(0.65, 0.11, 0.11), _S * 0.035)
	for i in range(-30, 31):
		var deg := i * 3.6 * 1.166
		if absf(deg) > 126.0:
			continue
		var a := deg_to_rad(deg)
		var r0 := R * (0.62 if i % 10 == 0 else (0.66 if i % 5 == 0 else 0.69))
		draw_line(c + _dir(a) * r0, c + _dir(a) * R * 0.8, Color(0.85, 0.87, 0.88), 2.0 if i % 10 == 0 else 1.0, true)
	for v in range(-3, 4):
		_text_c(font, "STOP" if v == 0 else str(absi(v) * 33 + (1 if absi(v) == 3 else 0)), c + _dir(_ang(v)) * R * 0.5, int(_S * 0.05), _vcol(P, v))
	_text_c(font, "AHEAD", c + Vector2(R * 0.34, R * 0.42), int(_S * 0.042), P.ahead)
	_text_c(font, "ASTERN", c + Vector2(-R * 0.34, R * 0.42), int(_S * 0.042), P.astern)
	_text_c(font, "REVOLUTIONS %", c + Vector2(0, R * 0.26), int(_S * 0.034), P.sub)
	# 小窓: 指令 (デジタル)
	draw_rect(Rect2(c + Vector2(-R * 0.33, R * 0.5), Vector2(R * 0.66, R * 0.2)), Color(0.01, 0.1, 0.03))
	var txt: String = SHORT[order] if absi(order) == 4 else ("%s %s" % ["AH" if order > 0 else ("AS" if order < 0 else ""), LABEL[order]]).strip_edges()
	_text_c(font, txt, c + Vector2(0, R * 0.6), int(_S * 0.05), Color(1.0, 0.42, 0.38) if order < 0 else Color(0.36, 1.0, 0.54))
	_needle(c, _ang(_answer_v), R * 0.55, _S * 0.016, LAMP)
	_needle(c, _ang(_handle_v), R * 0.8, _S * 0.025, Color(0.96, 0.94, 0.88))
	draw_circle(c, R * 0.08, CHROME)
	_draw_special(P)


func _draw_modern() -> void:
	var P := _palette()
	var font := get_theme_default_font()
	_round_rect(Rect2(_p(0.14, 0.05), Vector2(0.72, 0.9) * _S), _S * 0.04, Color(0.086, 0.1, 0.114))
	_round_rect_line(Rect2(_p(0.14, 0.05), Vector2(0.72, 0.9) * _S), _S * 0.04, P.edge, 2.0)
	for v in range(-3, 4):
		var r := _modern_row(v)
		var on := v == order
		var col: Color = (Color(1.0, 0.35, 0.24) if v < 0 else (Color(1.0, 0.82, 0.24) if v == 0 else Color(0.27, 0.88, 0.48))) if on else P.off
		_round_rect(r, _S * 0.02, col)
		if v == roundi(_answer_v) and absi(answer) != 4 and not on:
			_round_rect_line(r, _S * 0.02, P.sel, 2.0)
		var t := "STOP" if v == 0 else "%s %s" % [LABEL[v], "AHEAD" if v > 0 else "ASTERN"]
		_text_c(font, t, r.get_center(), int(_S * 0.052), Color(0.06, 0.06, 0.06) if on else _vcol(P, v))
	_draw_special(P)


func _draw_rotary() -> void:
	var P := _palette()
	var c := _p(0.5, 0.54)
	var R := _S * 0.44
	var font := get_theme_default_font()
	_round_rect(Rect2(_p(0.05, 0.08), Vector2(0.9, 0.86) * _S), _S * 0.06, P.panel)
	for v in range(-3, 4):
		var a := _ang(v)
		_text_c(font, "STOP" if v == 0 else LABEL[v], c + _dir(a) * R * 0.8, int(_S * 0.048), P.sel if v == order else _vcol(P, v))
		draw_rect(Rect2(c + _dir(a) * R * 0.62 - Vector2(2, 2), Vector2(4, 4)), _vcol(P, v))
	_text_c(font, "AHEAD ▶", c + Vector2(R * 0.5, R * 0.72), int(_S * 0.048), P.ahead)
	_text_c(font, "◀ ASTERN", c + Vector2(-R * 0.5, R * 0.72), int(_S * 0.048), P.astern)
	# つまみ (ギザギザの縁)
	var rot := _ang(_handle_v)
	var pts := PackedVector2Array()
	for i in 40:
		var a := rot + TAU * i / 40.0
		pts.append(c + _dir(a) * R * (0.5 if i % 2 else 0.53))
	draw_colored_polygon(pts, Color(0.05, 0.06, 0.07))
	draw_circle(c, R * 0.42, CHROME)
	draw_circle(c + Vector2(-R * 0.1, -R * 0.12), R * 0.22, Color(1, 1, 1, 0.25))
	var hd := _dir(rot)
	draw_line(c + hd * R * 0.2, c + hd * R * 0.5, ORANGE, _S * 0.024)
	# 応答ランプ
	draw_circle(c + _dir(_ang(_answer_v)) * R * 0.95, _S * 0.014, LAMP)
	_draw_special(P)


func _draw_tilt() -> void:
	var P := _palette()
	var font := get_theme_default_font()
	var pv := _p(0.5, 0.86)
	_round_rect(Rect2(_p(0.05, 0.05), Vector2(0.9, 0.9) * _S), _S * 0.06, Color(0.137, 0.157, 0.18))
	var L := _S * 0.56
	for v in range(-3, 4):
		var a := _ang(v)
		var on := v == order
		draw_line(pv + _dir(a) * L * 0.9, pv + _dir(a) * L * 0.97, P.sel if on else P.tick, 2.0, true)
		draw_set_transform(pv + _dir(a) * L * 1.08, a)
		var fs := int(_S * 0.045)
		var t: String = "STOP" if v == 0 else LABEL[v]
		var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, Vector2(-w * 0.5, fs * 0.35), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.sel if on else _vcol(P, v))
		draw_set_transform(Vector2.ZERO)
	_text_c(font, "AHEAD", _p(0.8, 0.9), int(_S * 0.045), P.ahead)
	_text_c(font, "ASTERN", _p(0.2, 0.9), int(_S * 0.045), P.astern)
	draw_circle(pv + _dir(_ang(_answer_v)) * _S * 0.49, _S * 0.014, LAMP)
	# 溝とレバー
	_wedge(pv, _S * 0.12, -PI * 0.5, PI * 0.5, Color(0.04, 0.05, 0.06))
	var hd := _dir(_ang(_handle_v))
	draw_line(pv, pv + hd * _S * 0.39, CHROME, _S * 0.036)
	draw_line(pv + hd * _S * 0.02, pv + hd * _S * 0.37, Color(1, 1, 1, 0.35), _S * 0.01)
	draw_circle(pv + hd * _S * 0.42, _S * 0.052, Color(0.07, 0.07, 0.07))
	draw_circle(pv + hd * _S * 0.42 + Vector2(-0.014, -0.016) * _S, _S * 0.018, Color(1, 1, 1, 0.25))
	_draw_special(P)


func _draw_fore() -> void:
	var P := _palette()
	var font := get_theme_default_font()
	var cx := _o.x + _S * 0.5
	var yc := _o.y + _S * 0.57
	var st := _S * 0.1
	var piv := _o.y + _S * 0.93
	_round_rect(Rect2(_p(0.05, 0.14), Vector2(0.9, 0.82) * _S), _S * 0.06, Color(0.137, 0.157, 0.18))
	draw_colored_polygon(PackedVector2Array([Vector2(cx - _S * 0.018, yc - 3.3 * st), Vector2(cx + _S * 0.018, yc - 3.3 * st),
		Vector2(cx + _S * 0.03, yc + 3.3 * st), Vector2(cx - _S * 0.03, yc + 3.3 * st)]), Color(0.04, 0.05, 0.06))
	var fs := int(_S * 0.045)
	for v in range(-3, 4):
		var y := yc - v * st
		var on := v == order
		var tc: Color = P.sel if on else P.tick
		draw_line(Vector2(cx - _S * 0.1, y), Vector2(cx - _S * 0.055, y), tc, 2.0)
		draw_line(Vector2(cx + _S * 0.055, y), Vector2(cx + _S * 0.1, y), tc, 2.0)
		var t: String = "STOP" if v == 0 else LABEL[v]
		var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, Vector2(cx - _S * 0.12 - w, y + fs * 0.35), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, P.sel if on else _vcol(P, v))
	_text_c(font, "▲ AHEAD", Vector2(cx + _S * 0.27, yc - 2 * st), fs, P.ahead)
	_text_c(font, "▼ ASTERN", Vector2(cx + _S * 0.27, yc + 2 * st), fs, P.astern)
	draw_circle(Vector2(cx + _S * 0.13, yc - _answer_v * st), _S * 0.014, LAMP)
	# レバー: 根元から握りまで。手前に引くほど握りが大きく見える
	var ky := yc - _handle_v * st
	var near := (3.3 - _handle_v) / 6.6
	var kr := _S * (0.042 + 0.022 * near)
	draw_colored_polygon(PackedVector2Array([Vector2(cx - _S * 0.016, piv), Vector2(cx + _S * 0.016, piv),
		Vector2(cx + kr * 0.35, ky), Vector2(cx - kr * 0.35, ky)]), CHROME)
	draw_set_transform(Vector2(cx, ky), 0.0, Vector2(1.0, 0.85))
	draw_circle(Vector2.ZERO, kr, Color(0.07, 0.07, 0.07))
	draw_circle(Vector2(-kr * 0.3, -kr * 0.35), kr * 0.3, Color(1, 1, 1, 0.25))
	draw_set_transform(Vector2.ZERO)
	_draw_special(P)


func _draw_special(P: Dictionary) -> void:
	var font := get_theme_default_font()
	var rs := _special_rects()
	for k in rs:
		var r: Rect2 = rs[k]
		var on: bool = order == k
		_round_rect(r, _S * 0.02, (ORANGE if k == STANDBY else Color(0.29, 0.64, 1.0)) if on else P.off)
		_round_rect_line(r, _S * 0.02, P.sel if answer == k else P.edge, 2.0 if answer == k else 1.0)
		_text_c(font, SHORT[k], r.get_center(), int(_S * 0.042),
			Color(0.06, 0.06, 0.06) if on else (Color(1.0, 0.78, 0.38) if k == STANDBY else Color(0.55, 0.78, 1.0)))


# ---------------------------------------------------------------- 描く道具

func _needle(c: Vector2, ang: float, length: float, w: float, col: Color) -> void:
	var d := _dir(ang)
	var s := Vector2(-d.y, d.x)
	var tail := length * 0.18
	draw_colored_polygon(PackedVector2Array([c + d * length, c + s * w, c - d * tail + s * w * 0.6,
		c - d * tail - s * w * 0.6, c - s * w]), col)


func _screw(p: Vector2, r: float) -> void:
	draw_circle(p, r, BRASS_DARK)
	draw_line(p - Vector2(r * 0.7, 0), p + Vector2(r * 0.7, 0), Color(0, 0, 0, 0.6), r * 0.3)


func _wedge(c: Vector2, r: float, a0: float, a1: float, col: Color) -> void:
	var pts := PackedVector2Array([c])
	for i in 13:
		pts.append(c + _dir(lerpf(a0, a1, i / 12.0)) * r)
	draw_colored_polygon(pts, col)


func _round_rect(r: Rect2, rad: float, col: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(rad))
	sb.anti_aliasing = true
	draw_style_box(sb, r)


func _round_rect_line(r: Rect2, rad: float, col: Color, w: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.border_color = col
	sb.set_border_width_all(int(maxf(1.0, w)))
	sb.set_corner_radius_all(int(rad))
	draw_style_box(sb, r)


## 円に沿って文字を並べる (中心の角度 a)。flip: 円の下側で逆さにならないよう内向きに
func _arc_text(font: Font, text: String, c: Vector2, radius: float, a: float, fs: int, col: Color, flip: bool) -> void:
	var widths: Array[float] = []
	var total := 0.0
	for ch in text:
		var w := font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		widths.append(w)
		total += w
	var d := -1.0 if flip else 1.0
	var t := a - d * total / radius * 0.5
	for i in text.length():
		var am := t + d * widths[i] / radius * 0.5
		draw_set_transform(c + _dir(am) * radius, am + (PI if flip else 0.0))
		draw_string(font, Vector2(-widths[i] * 0.5, fs * 0.35), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		t += d * widths[i] / radius
	draw_set_transform(Vector2.ZERO)


func _text_c(font: Font, text: String, p: Vector2, fs: int, col: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, p + Vector2(-w * 0.5, fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
