class_name HistoryWeather
extends Node
## 選んだ日付の天気を、船のいる所で再現する。時計を進めながら記録を読み、雨雲・雲・風・海況・太陽と月を合わせる。

signal changed
signal message(text: String)
## 海況を変えたい (main が Ocean と HUD をそろえる)
signal sea_wanted(level: int)

const RATES: Array[float] = [1.0, 10.0, 60.0]

var weather: Weather
var ocean: Ocean
var sky: SkyTime
var get_ship: Callable
var archive: WxArchive

var active := false
var loading := false
## 今の時刻 [UNIX 秒、UTC]
var clock := 0.0
var rate_i := 0

var _field: HistoryRain
var _old := {}
var _a: WxFrame
var _b: WxFrame
var _at := Vector2.ZERO       # 記録を取った緯度・経度
var _run := 0                 # 始めるたびに増える。古い読み込みの結果を捨てる印
var _busy := false
var _hour := -1.0
var _sky_t := 0.0
var _sea_t := 0.0


func _ready() -> void:
	archive = WxArchive.new()
	add_child(archive)
	weather.preset_chosen.connect(stop)


func here() -> Vector2:
	var s: Node3D = get_ship.call()
	return Geo.to_latlon(s.global_position if s != null else Vector3.ZERO)


## 現地の時刻 (経度で決まる平均太陽時) → UTC
func local_to_utc(d: Dictionary) -> float:
	return float(Time.get_unix_time_from_datetime_dict(d)) - here().y / 15.0 * 3600.0


func local_now() -> Dictionary:
	return Time.get_datetime_dict_from_unix_time(int(floorf(clock + here().y / 15.0 * 3600.0)))


func start(year: int, month: int, day: int, hour: float) -> void:
	_run += 1
	var run := _run
	clock = local_to_utc({year = year, month = month, day = day, hour = int(hour), minute = int(fposmod(hour, 1.0) * 60.0), second = 0})
	loading = true
	changed.emit()
	archive.begin(clock)
	var got := await _load_pair(clock)
	if run != _run:
		return
	if not got and archive.kind != WxArchive.Kind.STANDIN:
		# 記録が取れない: 別の年の同じ月日で補う
		archive.use_standin(clock)
		got = await _load_pair(clock)
		if run != _run:
			return
	loading = false
	if not got:
		message.emit("過去の天気を取れませんでした。通信を確かめて、もう一度試してください")
		if active:
			stop()
		changed.emit()
		return
	if not active:
		_old = {field = weather.field, wind = ocean.wind_override, dir = ocean.wind_dir_deg, sea = ocean.sea_level, swell = ocean.swell_hs, swell_dir = ocean.swell_dir_deg,
			day = sky.day_of_year, hour = sky.hour, moon = sky.moon_phase}
		active = true
	_field = HistoryRain.new()
	weather.set_field(_field)
	_hour = -1.0
	_sky_t = 0.0
	_sea_t = 0.0
	_apply(0.0)
	message.emit("%d年%d月%d日の天気: %s" % [year, month, day, archive.label()])
	changed.emit()


func stop() -> void:
	_run += 1
	loading = false
	if active:
		active = false
		weather.past = []
		weather.past_veer = 0.0
		weather.set_field(_old.field)
		ocean.wind_override = _old.wind
		ocean.wind_dir_deg = _old.dir
		ocean.swell_hs = _old.swell
		ocean.swell_dir_deg = _old.swell_dir
		sea_wanted.emit(_old.sea)
		sky.day_of_year = _old.day
		sky.moon_phase = _old.moon
		sky.set_hour(_old.hour)
		_a = null
		_b = null
	changed.emit()


## t をはさむ 2 つの時刻の記録を読む
func _load_pair(t: float) -> bool:
	var st := archive.step()
	var t0 := floorf(t / st) * st
	var at := here()
	var fa := await archive.frame(t0, at.x, at.y)
	if fa == null:
		return false
	var fb := await archive.frame(t0 + st, at.x, at.y)
	if fb == null:
		return false
	_a = fa
	_b = fb
	_at = at
	return true


func _process(delta: float) -> void:
	if not active or _a == null or loading:
		return
	# 「時刻」のボタンで変えられたら、その日のその時刻へ移る
	if _hour >= 0.0 and absf(sky.hour - _hour) > 0.001:
		var d := local_now()
		start(d.year, d.month, d.day, sky.hour)
		return
	clock += delta * RATES[rate_i]
	var at := here()
	var moved := maxf(absf(at.x - _at.x), absf(wrapf(at.y - _at.y, -180.0, 180.0)) * cos(deg_to_rad(at.x))) > 0.7
	if (clock >= _b.time or moved) and not _busy:
		_advance(moved)
	# 次の記録がまだ来ていなければ、そこで時計を止めて待つ
	clock = minf(clock, _b.time)
	_apply(delta)


func _advance(moved: bool) -> void:
	_busy = true
	var run := _run
	if moved:
		await _load_pair(clock)
	else:
		var f := await archive.frame(_b.time + archive.step(), _at.x, _at.y)
		if run == _run and f != null:
			_a = _b
			_b = f
	if run == _run and _b != null and clock >= _b.time:
		# 取れなかった: しばらく今の天気のまま待って、また試す
		await get_tree().create_timer(20.0).timeout
	_busy = false


func _apply(delta: float) -> void:
	_field.a = _a
	_field.b = _b
	_field.mix = clampf((clock - _a.time) / (_b.time - _a.time), 0.0, 1.0)
	var s: Node3D = get_ship.call()
	var p := Vector2(s.global_position.x, s.global_position.z) if s != null else Vector2.ZERO
	if delta == 0.0:
		_field.update(0.0, p, Vector3.ZERO)
	var c := clampf(_field.value(WxFrame.CLOUD, p), 0.0, 1.0)
	weather.past = [c, lerpf(1.0, 0.34, pow(c, 1.5)), lerpf(32000.0, 16000.0, c), lerpf(1.0, 1.4, c)]
	# 風: 吹いて行く向き (Ocean の角度: 0 = 東へ、90 = 南へ)
	var w := Vector2(_field.value(WxFrame.WIND_E, p), -_field.value(WxFrame.WIND_N, p))
	var u := w.length()
	ocean.wind_override = u
	var to := rad_to_deg(w.angle())
	_sea_t -= delta
	if _sea_t <= 0.0:
		_sea_t = 30.0
		var off := absf(angle_difference(deg_to_rad(to), deg_to_rad(ocean.wind_dir_deg))) > deg_to_rad(20.0)
		var lv := sea_for(u)
		if off:
			ocean.wind_dir_deg = fposmod(to, 360.0)
		# 海況の一番上 (3 m) を超える嵐の波は、うねりとして足す
		var hs := 0.6 * 0.21 * u * u / 9.81
		var extra := minf(snappedf(sqrt(maxf(hs * hs - 9.0, 0.0)), 0.5), 4.5)
		if absf(extra - ocean.swell_hs) >= 0.5 or (off and extra > 0.0):
			ocean.swell_hs = extra
			ocean.swell_dir_deg = ocean.wind_dir_deg
			off = true
		if off or lv != ocean.sea_level:
			sea_wanted.emit(lv)
	weather.past_veer = rad_to_deg(angle_difference(deg_to_rad(ocean.wind_dir_deg), deg_to_rad(to)))
	_sky_t -= delta
	if _sky_t <= 0.0:
		_sky_t = 1.0
		_apply_sky()


func _apply_sky() -> void:
	var lt := clock + here().y / 15.0 * 3600.0
	var h := fposmod(lt, 86400.0) / 3600.0
	if _hour >= 0.0 and absf(h - _hour) < 1.0 / 60.0:
		return
	var d := Time.get_datetime_dict_from_unix_time(int(floorf(lt)))
	sky.day_of_year = int((floorf(lt / 86400.0) * 86400.0 - Time.get_unix_time_from_datetime_dict({year = d.year, month = 1, day = 1})) / 86400.0) + 1
	sky.moon_phase = moon_phase(clock)
	_hour = h
	sky.set_hour(h)


## 風速 [m/s] に見合う海況 (外洋で風が十分吹いたときの波の 6 割ほど。沿岸・短い嵐では育ちきらない)
static func sea_for(u: float) -> int:
	var hs := 0.6 * 0.21 * u * u / 9.81
	var best := 0
	for i in Ocean.SEA_HS.size():
		if absf(Ocean.SEA_HS[i] - hs) < absf(Ocean.SEA_HS[best] - hs):
			best = i
	return best


## その日の月 (SkyTime の 5 段階)。新月 2000-01-06 18:14 UTC から朔望月で数える
static func moon_phase(t: float) -> int:
	var age := fposmod((t - 947182440.0) / (29.530588 * 86400.0), 1.0)
	var elong := 180.0 - absf(age * 360.0 - 180.0)
	var best := 0
	for i in SkyTime.MOON_ELONG.size():
		if absf(SkyTime.MOON_ELONG[i] - elong) < absf(SkyTime.MOON_ELONG[best] - elong):
			best = i
	return best
