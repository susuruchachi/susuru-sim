class_name EnvPanel
extends PanelContainer
## 風と水深・岸壁を変える小さな画面 (「メニュー」の「天候・海」で開く)。
## 押すたびに次の値へ切り替わるボタンを並べる (スマホでも押しやすいように)。

signal lights_changed

var ocean: Ocean
var waterway: Waterway
## 今の船を返す (船を読み込み直すと変わるので関数で)
var get_ship: Callable
var sky: SkyTime
var weather: Weather
var traffic: Traffic
var fleet: SavedFleet
var ice: IceField

const COMPASS: Array[String] = ["北", "北東", "東", "南東", "南", "南西", "西", "北西"]
## 風速 [m/s]。-1 = 海況なり
const WIND_SPEEDS: Array[float] = [-1.0, 0.0, 5.0, 10.0, 15.0, 20.0, 25.0]
## 水深 = 喫水の何倍か (INF = 深い海)
const DEPTH_RATIOS: Array[float] = [INF, 3.0, 2.0, 1.5, 1.2]
## うねりの有義波高 [m]
const SWELL_HS: Array[float] = [0.0, 1.0, 2.0, 3.0, 4.5]

var wind_from := 6      # COMPASS の番号 (風の吹いてくる方位)。既定は西風
var wind_speed_i := 0
var depth_i := 0
var quay_i := 0         # 0 なし, 1 右舷, 2 左舷
var swell_i := 0
var swell_from := 4     # うねりの来る方位 (既定は南から)

var _dir_b: Button
var _speed_b: Button
var _depth_b: Button
var _quay_b: Button
var _light_b: Button
var _moon_b: Button
var _water_b: Button
var _date_b: Button
var _aurora_b: Button
var _note: Label
var _weather_b: Button
var _auto_b: Button
var _swell_b: Button
var _swell_dir_b: Button
var _sound_b: Button
var _thunder_b: Button
var _traffic_b: Button
var _fleet_b: Button
var _ice_b: Button


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.86)
	sb.border_color = Color(0.6, 0.95, 0.75)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	add_child(outer)
	# 2 列に並べる (縦に長いとスマホの横向きで画面に入らない)
	var vb := GridContainer.new()
	vb.columns = 2
	vb.add_theme_constant_override("h_separation", 6)
	vb.add_theme_constant_override("v_separation", 6)
	outer.add_child(vb)
	_weather_b = _button(vb, func():
		weather.set_preset(weather.preset + 1)
		_refresh())
	_auto_b = _button(vb, func():
		weather.set_auto(not weather.auto_change)
		_refresh())
	_swell_b = _button(vb, func(): _set_swell(swell_i + 1, swell_from))
	_swell_dir_b = _button(vb, func(): _set_swell(swell_i, swell_from + 1))
	_dir_b = _button(vb, func(): _set_wind_dir(wind_from + 1))
	_speed_b = _button(vb, func(): _set_wind_speed(wind_speed_i + 1))
	_depth_b = _button(vb, func(): _set_depth(depth_i + 1))
	_quay_b = _button(vb, func(): _set_quay(quay_i + 1))
	_light_b = _button(vb, func():
		VehicleLights.next_brightness()
		lights_changed.emit()
		_refresh())
	_moon_b = _button(vb, func():
		sky.next_moon_phase()
		_refresh())
	_water_b = _button(vb, func():
		Underwater.next_clarity()
		_refresh())
	_date_b = _button(vb, func():
		sky.next_date()
		_refresh())
	_aurora_b = _button(vb, func():
		sky.next_aurora()
		_refresh())
	_traffic_b = _button(vb, func():
		var i := Traffic.COUNTS.find(traffic.count)
		traffic.set_count(Traffic.COUNTS[(i + 1) % Traffic.COUNTS.size()])
		_refresh())
	_fleet_b = _button(vb, func():
		if fleet and SavedFleet.works():
			fleet.set_mode((fleet.mode + 1) % SavedFleet.MODES.size())
		_refresh())
	_ice_b = _button(vb, func():
		ice.next_mode()
		_refresh())
	_sound_b = _button(vb, func():
		weather.set_sound(not weather.sound_on)
		_refresh())
	_thunder_b = _button(vb, func():
		weather.lightning.next_mode()
		_refresh())
	var horn_b := _button(vb, func(): pass)
	horn_b.text = "汽笛を鳴らす (押している間・F キー)"
	horn_b.button_down.connect(func(): weather.horn(true))
	horn_b.button_up.connect(func(): weather.horn(false))
	_note = Label.new()
	_note.add_theme_font_size_override("font_size", 13)
	_note.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(300, 0)
	_note.text = "霧で視程が 2 km より悪いと、霧中信号として 2 分ごとに汽笛を自動で鳴らします。浅いと舵が効きにくく、旋回が大きくなり、速く走ると船体が沈み込みます。岸壁の近くでは船尾が岸壁へ吸い寄せられ、船首は離れます。ほかの船は海上衝突予防法に沿って右へ避けます（夜は航海灯が点きます）。「保存した乗り物の自動航行」では、保存した船・飛行機・宇宙船のうち、モデルがこのデバイスにあるものが、乗っていない間もまわりを走り・飛びます。\n星: Yale Bright Star Catalogue、天の川: NASA/Goddard SVS (ESA/Gaia/DPAC)、街明かり: NASA Earth Observatory、海氷: NOAA OISST (1991-2020 年の平年値)"
	outer.add_child(_note)
	ocean.wind_dir_deg = _dir_deg(wind_from)
	_refresh()


func _button(parent: Control, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(270, 44)
	b.add_theme_font_size_override("font_size", 16)
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## 方位 (北 = 0, 東 = 90) から吹いてくる風の、吹いて行く向き (Ocean の角度: 0 = +X = 東へ)
static func _dir_deg(from_i: int) -> float:
	var from_compass := 45.0 * from_i
	# 北 = -Z, 東 = +X。吹いて行く方位 = from + 180。方位 c の向き (sin c, -cos c) = (cos θ, sin θ) → θ = c - 90
	return fposmod(from_compass + 180.0 - 90.0, 360.0)


func _set_wind_dir(i: int) -> void:
	wind_from = i % COMPASS.size()
	ocean.set_wind_dir(_dir_deg(wind_from))
	_refresh()


func _set_wind_speed(i: int) -> void:
	wind_speed_i = i % WIND_SPEEDS.size()
	ocean.wind_override = WIND_SPEEDS[wind_speed_i]
	_refresh()


func _set_swell(i: int, from_i: int) -> void:
	swell_i = i % SWELL_HS.size()
	swell_from = from_i % COMPASS.size()
	ocean.set_swell(SWELL_HS[swell_i], _dir_deg(swell_from))
	_refresh()


func _set_depth(i: int) -> void:
	depth_i = i % DEPTH_RATIOS.size()
	apply_depth()
	_refresh()


## 水深を今の船の喫水に合わせて決め直す (船を読み込み直したときにも呼ぶ)
func apply_depth() -> void:
	var r := DEPTH_RATIOS[depth_i]
	var ship: Ship = get_ship.call()
	if not is_finite(r) or ship == null:
		waterway.set_depth(INF)
	else:
		waterway.set_depth(r * (ship.hull_depth + ship.design_waterline))


func _set_quay(i: int) -> void:
	quay_i = i % 3
	var ship: Ship = get_ship.call()
	if quay_i == 0 or ship == null:
		waterway.clear_walls()
	else:
		# 船側から岸壁まで船幅ほど空けて、船と平行に置く
		waterway.place_wall_beside(ship, ship.hull_beam, ship.hull_length, 1.0 if quay_i == 1 else -1.0,
			maxf(ship.hull_beam, 3.0))
	_refresh()


func _refresh() -> void:
	_weather_b.text = "天気: %s" % (weather.preset_name() if weather.past.is_empty() else "過去の再現中 (押すとやめる)")
	_auto_b.text = "天気の変化: %s" % ("自動で移り変わる" if weather.auto_change else "変えない")
	var sh := SWELL_HS[swell_i]
	_swell_b.text = "うねり: なし" if sh <= 0.0 else "うねり: 高さ %.1f m (周期 %.0f 秒)" % [sh, 9.0 + 1.5 * sh]
	_swell_dir_b.text = "うねりの来る方位: %s" % COMPASS[swell_from]
	_sound_b.text = "音 (雨・風・汽笛・機関): %s" % ("入" if weather.sound_on else "切")
	_thunder_b.text = "雷: %s" % Lightning.MODES[weather.lightning.mode]
	_dir_b.text = "風向: %sの風" % COMPASS[wind_from]
	var ws := WIND_SPEEDS[wind_speed_i]
	if ws < 0.0:
		_speed_b.text = "風速: 海況なり (%.0f m/s)" % ocean.wind_speed_10m()
	elif ws == 0.0:
		_speed_b.text = "風速: 無風"
	else:
		_speed_b.text = "風速: %.0f m/s (%.0f ノット)" % [ws, ws * 1.943844]
	var r := DEPTH_RATIOS[depth_i]
	if not is_finite(r):
		_depth_b.text = "水深: 深い海"
	else:
		_depth_b.text = "水深: %.1f m (喫水の %.1f 倍)" % [waterway.depth, r]
	_light_b.text = "船のライトの明るさ: %d%%" % roundi(VehicleLights.brightness() * 100.0)
	_moon_b.text = "月齢: %s" % SkyTime.MOON_PHASE_NAMES[sky.moon_phase]
	_water_b.text = "水の澄み具合: %s" % Underwater.CLARITY_NAMES[Underwater.clarity]
	_date_b.text = "日付 (星座・日の長さ): %s" % SkyTime.DATES[sky.date_mode][0]
	_aurora_b.text = "オーロラ: %s" % SkyTime.AURORA_NAMES[sky.aurora_mode]
	if traffic:
		_traffic_b.text = "ほかの船: なし" if traffic.count == 0 else "ほかの船: %d 隻 (AI が航法どおり避ける)" % traffic.count
	if fleet:
		_fleet_b.text = "保存した乗り物の自動航行: " + ("Web版では使えません" if not SavedFleet.works() else String(SavedFleet.MODES[fleet.mode][0]))
	_ice_b.text = "流氷・氷山: %s" % SeaIce.MODES[SeaIce.mode]
	_quay_b.text = ["岸壁: なし", "岸壁: 右舷側に置く", "岸壁: 左舷側に置く"][quay_i]


## 海況を変えたとき (海況なりの風速の表示を直す)
func refresh() -> void:
	_refresh()
