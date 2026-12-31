class_name SkyTime
extends Node3D
## 空・太陽・時刻。
## 太陽・月・星の位置は緯度経度・日付・時刻から天文の式 (Astro) で求め、太陽光の色と強さは
## 空のシェーダー (sky.gdshader) と同じ大気の光学的厚さから計算する (夕日が赤いのは同じ理由)。

signal changed

## 時刻の切り替え (時)。INF の所 (夜明け・夕日・薄暮・夜) は、その日その場所の日の出・日の入りから決める (preset_hour)
const PRESETS: Array[float] = [INF, 8.0, 12.0, 15.5, INF, INF, INF, 0.0]
const PRESET_NAMES: Array[String] = ["夜明け", "朝", "昼", "午後", "夕日", "薄暮", "夜", "深夜"]
## 月の光の強さ (本物は太陽の約 40 万分の 1 だが、目が暗さに慣れた見え方に合わせて明るめにする)
const MOON_E := 0.05
## 月齢 (5 段階): 名前、太陽と月の離角 [度] (光って見える割合 = (1 - cos 離角)/2 が 0, 1/4, 1/2, 3/4, 1)、
## 満月を 1 とした明るさ (月面の影と、満月の近くで急に明るくなる「衝効果」のため、光る割合よりずっと急に変わる)
const MOON_PHASE_NAMES: Array[String] = ["新月", "三日月", "半月", "十三夜", "満月", "日付どおり"]
const MOON_ELONG: Array[float] = [0.0, 60.0, 90.0, 120.0, 180.0]
const MOON_BRIGHT: Array[float] = [0.0, 0.04, 0.1, 0.3, 1.0]
var moon_phase := 4
## 日付: 星座と惑星、日の長さ、「日付どおり」の月が変わる。[名前, 1月1日を 1 とした日数]
const DATES: Array = [["春 (5月初め)", 120], ["夏 (8月初め)", 213], ["秋 (11月初め)", 305], ["冬 (2月初め)", 32], ["今日", 0]]
var date_mode := 0
var year := 2026
var longitude := 139.76
## オーロラ: 地磁気の緯度と日ごとの荒れ具合どおり / どこでも見える / 切
const AURORA_NAMES: Array[String] = ["自動 (高緯度の夜)", "どこでも見える", "切"]
var aurora_mode := 0
var night_view: NightSky
var _milky := 0.0
## OpenGL (Compatibility) は同じ値でも暗い所が Mobile / Vulkan よりずっと沈んで見えるので、夜空の淡い光をその分だけ変える
var _faint := Vector3(1.3, 2.6, 1.1) if GraphicsQuality.is_compat() else Vector3(0.4, 0.75, 0.75)   # 街明かり、天の川、オーロラ
var _glow := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
## 夜空そのものの明るさ (大気光と星の光。空のシェーダーの night_sky と同じ値)
const NIGHT_SKY := Color(0.005, 0.007, 0.014)

## 緯度 [度] と、1月1日からの日数 (120 = 5月初め)
@export var latitude := 35.0
@export var day_of_year := 120
@export var hour := 12.0
## 大気の外での太陽の明るさ (Godot の光の強さの単位)
@export var sun_e0 := 3.2

## 赤・緑・青 (680 / 550 / 440 nm) の鉛直光学的厚さ。レイリーは 0.0088·λ^-4.05 (λ: μm)、
## エアロゾルは海の上の澄んだ空気 (オングストローム指数 0.5 程度)
const TAU_R := Vector3(0.042, 0.099, 0.244)
const TAU_A := Vector3(0.085, 0.095, 0.11)

var sun: DirectionalLight3D
var environment: Environment
## 霧の濃さ (目の高さが海面のとき) と、目の高さでの薄まり方 (霞は下ほど濃い)
var _fog_base := 0.00011
## 目の高さ [m] (空の色の計算に使っている値) と、前に空を作り直した時刻
var altitude := 0.0
var _alt_ms := -1000
## 地球の半径 [m]
const EARTH_R := 6371000.0
## 空気の濃さが 1/e になる高さ [m]。本物は 8 km。OpenGL は暗い空がずっと沈んで見え、旅客機の高さで
## もう真っ黒になるので、その分ゆっくり暗くする
static var air_height := 13000.0 if GraphicsQuality.is_compat() else 8000.0
## 層になった雲の高さ [m]。この上に出ると晴れた空と雲の海が見える
const CLOUD_BASE := 1500.0
const CLOUD_TOP := 2500.0
var _floor_color := Color.WHITE
var sky_material: ShaderMaterial
## 太陽へ向かう単位ベクトル、地表に届く太陽光の色 (強さ込み)、空の地平線あたりの明るさ
var sun_dir := Vector3.UP
var sun_color := Color.WHITE
var horizon_color := Color(0.6, 0.7, 0.8)
## 真上の空の明るさと、時刻に合わせた露出 (水中の見え方の元)
var zenith_color := Color(0.3, 0.4, 0.6)
var exposure := 1.0
## 月の向き (満月として太陽の反対側)、夜の度合い (0 = 昼・薄明、1 = 星がよく見える夜)
var moon_dir := Vector3.DOWN
var night := 0.0
## 主な光 (昼は太陽、夜は月) の向きと色。海の照り返しに使う
var light_dir := Vector3.UP
var light_color := Color.WHITE
var preset_index := 2
## 天気 (Weather が決める): 雲の量 0〜1、雲を通る光の割合、視程 [m]
var cloud := 0.0
var cloud_trans := 1.0
var visibility := 35000.0
## 発達した積乱雲の中にいる度合い (高い所だけ)
var storm := 0.0


func _ready() -> void:
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 200.0
	sun.light_angular_distance = 0.0
	add_child(sun)

	sky_material = ShaderMaterial.new()
	sky_material.shader = preload("res://sim/env/sky.gdshader")
	sky_material.set_shader_parameter("tau_rayleigh", TAU_R)
	sky_material.set_shader_parameter("tau_aerosol", TAU_A)
	sky_material.set_shader_parameter("air_height_km", air_height / 1000.0)
	var sky := Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	# AgX: 明るい所が白く飛びにくく、暗い所もつぶれにくい (ACES よりコントラストが穏やか)
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_agx_white = 8.0
	environment.tonemap_agx_contrast = 1.18
	# 遠くは空気で霞む (空の色を使う空気遠近法)。視程 20 km ほどの澄んだ海の上の空気
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	environment.fog_density = 0.00011
	environment.fog_aerial_perspective = 1.0
	environment.fog_sky_affect = 0.0
	sky_material.set_shader_parameter("milky_way", preload("res://assets/sky/milkyway.png"))
	night_view = NightSky.new()
	add_child(night_view)
	var we := WorldEnvironment.new()
	we.environment = environment
	add_child(we)
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	moon_phase = clampi(int(cfg.get_value("sky", "moon_phase", 4)), 0, MOON_PHASE_NAMES.size() - 1)
	date_mode = clampi(int(cfg.get_value("sky", "date", 0)), 0, DATES.size() - 1)
	aurora_mode = clampi(int(cfg.get_value("sky", "aurora", 0)), 0, AURORA_NAMES.size() - 1)
	apply_date()
	set_place(latitude, longitude)


## 太陽の影を使うか (画質の設定)
var _shadows := true
var _sun_up := true


func set_shadows(on: bool) -> void:
	_shadows = on
	sun.shadow_enabled = _sun_up and on


const FLASH_COLOR := Color(0.8, 0.86, 1.0)
var _sun_col := Color.WHITE
var _sun_e := 0.0
## 主な光を稲光に使っている
var flash_lit := false


## 稲光 (Lightning が光っている間だけ毎コマ呼ぶ)。dir の方から強さ f で照らす。
## 日差しや月明かりより明るい間は、主な光をその向きの稲光に替える (光源を増やすと描く回数が増えるため)
func flash(dir: Vector3, f: float) -> void:
	environment.ambient_light_energy = 1.0 + 0.11 * f / maxf(horizon_color.g, 0.004)
	var e := 1.2 * f
	if e > _sun_e:
		flash_lit = true
		sun.look_at_from_position(Vector3.ZERO, -dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD)
		sun.light_color = FLASH_COLOR
		sun.light_energy = e
	elif flash_lit:
		_restore_sun()


func end_flash() -> void:
	environment.ambient_light_energy = 1.0
	if flash_lit:
		_restore_sun()


func _restore_sun() -> void:
	flash_lit = false
	sun.look_at_from_position(Vector3.ZERO, -light_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = _sun_col
	sun.light_energy = _sun_e


## 天気を変える。変わったときだけ明るさを計算し直す (霧・雲は少しずつ変わるので小さな差は無視)
func set_weather(c: float, tr: float, vis: float, st := 0.0) -> void:
	st = st if altitude > CLOUD_BASE - 100.0 else 0.0   # 雲の底より下では関係ない
	if absf(c - cloud) < 0.004 and absf(tr - cloud_trans) < 0.004 and absf(log(vis / visibility)) < 0.01 and absf(st - storm) < 0.01 and (st > 0.0) == (storm > 0.0):
		return
	cloud = c
	cloud_trans = tr
	visibility = vis
	storm = st
	set_hour(hour)


## 月齢を次の段階へ (保存する)
func next_moon_phase() -> void:
	moon_phase = (moon_phase + 1) % MOON_PHASE_NAMES.size()
	_save("moon_phase", moon_phase)
	set_hour(hour)


func next_date() -> void:
	date_mode = (date_mode + 1) % DATES.size()
	_save("date", date_mode)
	# 夜明け・夕日などを選んでいたら、新しい日付のその時刻へ移る
	var follow := absf(hour - preset_hour(preset_index)) < 0.01
	apply_date()
	set_hour(preset_hour(preset_index) if follow else hour)


func next_aurora() -> void:
	aurora_mode = (aurora_mode + 1) % AURORA_NAMES.size()
	_save("aurora", aurora_mode)
	set_hour(hour)


func _save(key: String, v: Variant) -> void:
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("sky", key, v)
	cfg.save(GraphicsQuality.SETTINGS_PATH)


## 選んである日付にする (過去の天気の再現をやめたときにも呼ぶ)
func apply_date() -> void:
	var now := Time.get_datetime_dict_from_system()
	year = now.year
	day_of_year = DATES[date_mode][1]
	if day_of_year == 0:
		day_of_year = int((Time.get_unix_time_from_datetime_dict({year = now.year, month = now.month, day = now.day})
			- Time.get_unix_time_from_datetime_dict({year = now.year, month = 1, day = 1})) / 86400.0) + 1


## 自船のいる所。太陽・星の高さと、街明かりの強さが決まる
func set_place(lat: float, lon: float) -> void:
	latitude = lat
	longitude = lon
	_glow = NightSky.city_glow(lat, lon)
	for m: ShaderMaterial in [sky_material, night_view.star_material]:
		m.set_shader_parameter("glow_scale", _faint.x)
		m.set_shader_parameter("glow_zenith", _glow[0])
		m.set_shader_parameter("glow_ne", Vector4(_glow[1], _glow[2], _glow[3], _glow[4]))
		m.set_shader_parameter("glow_sw", Vector4(_glow[5], _glow[6], _glow[7], _glow[8]))
	set_hour(hour)


func next_preset() -> void:
	preset_index = (preset_index + 1) % PRESETS.size()
	set_hour(preset_hour(preset_index))


## 切り替えの i 番目の時刻
func preset_hour(i: int) -> float:
	if is_finite(PRESETS[i]):
		return PRESETS[i]
	# 日の出・日の入りの時角 (白夜・極夜では端の値)
	var decl := asin(Astro.ecliptic(Astro.sun_longitude(_jd(12.0)), 0.0).z)
	var half := clampf(rad_to_deg(acos(clampf(-tan(deg_to_rad(clampf(latitude, -89.0, 89.0))) * tan(decl), -1.0, 1.0))) / 15.0, 1.0, 10.5)
	match i:
		0:
			return 12.0 - half + 0.1
		4:
			return 12.0 + half - 0.45
		5:
			return 12.0 + half + 0.05
	return minf(12.0 + half + 1.8, 23.5)


func _jd(h: float) -> float:
	return Astro.julian_day(year, day_of_year, h, longitude)


func preset_name() -> String:
	return PRESET_NAMES[preset_index]


## 地平線からの高さ [度]
func sun_elevation_deg() -> float:
	return rad_to_deg(asin(clampf(sun_dir.y, -1.0, 1.0)))


## 明かりを点けるかどうかを決める太陽の高さ [度]。空の暗い所 (宇宙・大気の無い天体) では、日が当たっていても点ける
func lamp_elevation_deg() -> float:
	return lerpf(sun_elevation_deg(), -20.0, _deep_clear if deep else space_dark(altitude))


## 地球の空を使わない所 (SolarView が毎コマ渡す)。null でなければ、空は星と天の川だけにして、光は太陽の向きと強さのまま
var deep := false
var _deep_basis := Basis()
var _deep_clear := 1.0       # 星の見え方 (1 = 空気が無い)
var _deep_amb := []


## s: 太陽の向き、col: 日差し (明るさを掛けた色)、stars: J2000 → 世界、up・down・dir・spread: まわりの光、clarity: 星の見え方
func set_deep(s: Vector3, col: Color, stars: Basis, up: Color, down: Color, dir: Vector3, spread: float, expo: float, clarity: float) -> void:
	var first := not deep
	deep = true
	_deep_clear = clarity
	sun_dir = s
	light_dir = s
	sun_color = col
	light_color = col
	night = 0.0
	horizon_color = up
	zenith_color = up
	exposure = expo
	var top := maxf(maxf(col.r, maxf(col.g, col.b)), 1.0e-4)
	sun.look_at_from_position(Vector3.ZERO, -s, Vector3.UP if absf(s.y) < 0.99 else Vector3.FORWARD)
	sun.light_color = col / top
	sun.light_energy = top
	sun.visible = top > 0.002
	_sun_col = sun.light_color
	_sun_e = top
	_sun_up = top > 0.05
	sun.shadow_enabled = _sun_up and _shadows
	environment.tonemap_exposure = expo
	if first:
		environment.fog_density = 0.0
		environment.fog_sky_affect = 0.0
		sky_material.set_shader_parameter("deep", true)
		night_view.show_aurora(false)
	var g := 3.0 / expo
	var sm := night_view.star_material
	sm.set_shader_parameter("sky_basis", stars)
	sm.set_shader_parameter("clarity", clarity)
	night_view.show_stars(clarity > 0.01)
	if first:
		sm.set_shader_parameter("moon_wash", 0.0)
		sm.set_shader_parameter("air", 0.0)
		sm.set_shader_parameter("dip", 2.0)
		sm.set_shader_parameter("twilight_limit", 7.0)
		sm.set_shader_parameter("moon_dir", Vector3.ZERO)
	sm.set_shader_parameter("gain", g)
	# 空の値を変えると、まわりの光の地図が作り直しになる。目に見えて変わったときだけ
	if first or not _deep_basis.is_equal_approx(stars) and _deep_basis.get_rotation_quaternion().angle_to(stars.get_rotation_quaternion()) > 0.002:
		_deep_basis = stars
		sky_material.set_shader_parameter("sky_basis", stars)
	var now := [up, down, dir, spread, clarity]
	if first or _deep_amb.is_empty() or absf(now[3] - _deep_amb[3]) > 0.04 or (dir - _deep_amb[2]).length() > 0.06 or absf(clarity - _deep_amb[4]) > 0.02 \
			or _far_col(up, _deep_amb[0]) or _far_col(down, _deep_amb[1]):
		_deep_amb = now
		sky_material.set_shader_parameter("milky_gain", 0.1 * g * _faint.y * clarity)
		sky_material.set_shader_parameter("deep_up", Vector3(up.r, up.g, up.b))
		sky_material.set_shader_parameter("deep_down", Vector3(down.r, down.g, down.b))
		sky_material.set_shader_parameter("deep_dir", dir)
		sky_material.set_shader_parameter("deep_cos", spread)


static func _far_col(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.03 * (a.r + a.g + a.b) + 0.003


func leave_deep() -> void:
	if not deep:
		return
	deep = false
	sky_material.set_shader_parameter("deep", false)
	set_hour(hour)


func set_hour(h: float) -> void:
	hour = h
	if deep:
		return
	var jd := _jd(hour)
	# その日の春分点の赤道座標 → 世界。太陽・月・星はこれで一緒に回る
	var frame := Astro.sky_basis(jd, latitude, hour)
	var sun_lon := Astro.sun_longitude(jd)
	sun_dir = (frame * Astro.ecliptic(sun_lon, 0.0)).normalized()
	var m := airmass(sun_dir.y)
	var up := cloud * (1.0 - above_clouds())   # 目より上にある雲の量
	var dip := horizon_dip(altitude)
	var ta := _tau(minf(altitude, maxf(_lowest(sun_dir.y, altitude), 0.0)))
	var t := Vector3(exp(-ta.x * m), exp(-ta.y * m), exp(-ta.z * m))
	# 日没後は直射光が無い (太陽の円盤が地平線の下に入るにつれて消える)
	var vis := smoothstep(-0.9, 0.5, sun_elevation_deg() + rad_to_deg(dip))
	var e := sun_e0 * maxf(t.x, maxf(t.y, t.z)) * vis
	var col := Color(t.x, t.y, t.z) / maxf(t.x, maxf(t.y, t.z))
	# 晴れのときの水平面の明るさ (直射 + 天頂の空)。曇り空の明るさの元
	var ghi := e * maxf(sun_dir.y, 0.0) + _sky_radiance(Vector3.UP).g
	# 雲が太陽を隠す割合 (雲量が多いほど急に増える)。雲が厚いほど直射は弱い
	var hide := clampf(pow(up, 1.5), 0.0, 1.0)
	e *= lerpf(1.0, cloud_trans * 0.25, hide)
	sun_color = col * e
	# 月の向き: 太陽から離角ぶん東の黄道の上 (満月は太陽の反対側)。「日付どおり」は本当の月の位置
	var mb: float
	if moon_phase < MOON_ELONG.size():
		mb = MOON_BRIGHT[moon_phase]
		moon_dir = (frame * Astro.ecliptic(sun_lon + MOON_ELONG[moon_phase], 0.0)).normalized()
	else:
		var me := Astro.moon_ecliptic(jd)
		moon_dir = frame * Astro.ecliptic(me.x, me.y)
		mb = moon_brightness(rad_to_deg(moon_dir.angle_to(sun_dir)))
		# 地球の大きさのぶん、地面からは中心から見るより低く見える (視差 0.95 度)
		moon_dir = (moon_dir * 60.3 - Vector3.UP).normalized()
	var el := sun_elevation_deg()
	# 太陽が地平線の 12° 下 (航海薄明の終わり) で星空、3° 下までに消える
	night = 1.0 - smoothstep(-12.0, -3.0, el)
	var moon_vis := smoothstep(-1.0, 4.0, rad_to_deg(asin(clampf(moon_dir.y, -1.0, 1.0))))
	# 高い所では太陽が水平線より下がるまで日が当たる
	var el_h := el + rad_to_deg(dip)
	var use_moon := el_h < -2.0
	light_dir = sun_dir
	light_color = sun_color
	if use_moon:
		col = Color(0.62, 0.74, 1.0)
		e = MOON_E * mb * moon_vis * smoothstep(-2.0, -6.0, el_h)
		light_dir = moon_dir
		light_color = col * e
	if sun:
		# 光は太陽から来る向き。太陽が地平線の下でも、空のシェーダーのために向きは保つ
		sun.look_at_from_position(Vector3.ZERO, -light_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
		sun.light_color = col
		sun.light_energy = e
		_sun_col = col
		_sun_e = e
		flash_lit = false
		sun.visible = true
		_sun_up = e > 0.05
		sun.shadow_enabled = _sun_up and _shadows
	if sky_material:
		sky_material.set_shader_parameter("sun_e0", sun_e0)
		sky_material.set_shader_parameter("sun_dir_u", sun_dir)
		sky_material.set_shader_parameter("moon_dir", moon_dir)
		sky_material.set_shader_parameter("night", night)
		sky_material.set_shader_parameter("moon_e", MOON_E * 0.5 * mb)
		sky_material.set_shader_parameter("moon_lit", mb > 0.0)
		sky_material.set_shader_parameter("overcast", up)
		sky_material.set_shader_parameter("altitude_km", altitude / 1000.0)
		sky_material.set_shader_parameter("space", space_dark(altitude))
		sky_material.set_shader_parameter("overcast_e", ghi * cloud_trans)
		_update_night_view(jd, frame, el, mb * moon_vis)
	# 地平線の空の色 (霧と海の照り返しの目安): 空のシェーダーと同じ式を CPU で
	horizon_color = _sky_radiance(Vector3(-sun_dir.x, 0.02, -sun_dir.z).normalized()) + (NIGHT_SKY + _city_light()) * night
	# 曇り空: 明るさが一様に近い灰色の空 (CIE 曇天空、地平線は天頂の 1/3)
	var oc := Color(0.92, 0.95, 1.0) * (ghi * cloud_trans / 3.0 * 9.0 / 7.0) + (NIGHT_SKY * 0.6 + _city_light() * 1.8) * night
	horizon_color = horizon_color.lerp(oc, cloud)
	zenith_color = (_sky_radiance(Vector3.UP, altitude) + NIGHT_SKY * night).lerp(oc * 3.0, up)
	# 雲の海: 日差しと空の光を受けた白い雲 (反射率 0.7 ほど)
	_floor_color = Color(sun_color.r, sun_color.g, sun_color.b) * (0.7 * maxf(sun_dir.y, 0.0)) + _sky_radiance(Vector3.UP) * 0.7 \
		+ (light_color * maxf(light_dir.y, 0.0) * 0.7 if use_moon else Color.BLACK) + (NIGHT_SKY + _city_light()) * night
	if environment:
		# 霧: 視程 V で見え方が 2% になる濃さ (Koschmieder: σ = 3.912 / V)。濃い霧では空も霞む
		_fog_base = 3.912 / maxf(visibility, 50.0)
		_update_fog()
		# 明るさの自動調整の代わり: 薄暗いときは露出を上げる (人の目が慣れるのと同じ)
		# 宇宙では、太陽が低くても船は正面から照らされる
		var lum := sun_color.g * maxf(maxf(sun_dir.y, 0.0), 0.7 * space_dark(altitude)) + horizon_color.g * 2.0
		lum += light_color.g * maxf(light_dir.y, 0.0) * float(use_moon)
		# 夜は目が暗さに慣れるぶん、もう少し上げる。ただし月が暗いほど上げない (新月の真夜中は本当に暗い)
		exposure = clampf(1.5 / maxf(lum, 0.05), 0.5, 1.5 + 2.0 * night * sqrt(mb))
		environment.tonemap_exposure = exposure
		environment.ambient_light_energy = 1.0
	if night_view:
		# 星は露出によらず同じ見え方にする (新月の夜は船も海も暗いが、星は一番よく見える)
		var g := 3.0 / environment.tonemap_exposure
		night_view.star_material.set_shader_parameter("gain", g)
		night_view.aurora_material.set_shader_parameter("gain", g * _faint.z)
		sky_material.set_shader_parameter("milky_gain", _milky * g * _faint.y)
	changed.emit()


## 街明かりで明るい空 (night_glow.gdshaderinc の city_glow_light と同じ。地平線の 8 方位の平均)
func _city_light() -> Color:
	var g := 0.0
	for i in 8:
		g += _glow[1 + i] / 8.0
	return Color(0.0140, 0.0120, 0.0100) * _faint.x * sqrt(g * 3.0)


## 満月を 1 とした月の明るさ (離角 [度] から。5 段階の値の間をつなぐ)
static func moon_brightness(elong: float) -> float:
	for i in range(1, MOON_ELONG.size()):
		if elong <= MOON_ELONG[i]:
			return lerpf(MOON_BRIGHT[i - 1], MOON_BRIGHT[i], inverse_lerp(MOON_ELONG[i - 1], MOON_ELONG[i], elong))
	return 1.0


## 星・天の川・オーロラへ、向きと見え方を渡す。el: 太陽の高さ [度]、moon: 空を照らす月の明るさ
func _update_night_view(jd: float, frame: Basis, el: float, moon: float) -> void:
	var j2000 := frame * Astro.precession(jd)
	var clear := pow(1.0 - cloud, 1.5) * smoothstep(600.0, 8000.0, visibility)
	var space := space_dark(altitude)
	clear = lerpf(clear, 1.0, above_clouds())
	night_view.show_stars((el < -2.0 or space > 0.0) and clear > 0.01)
	night_view.update_planets(jd)
	var sm := night_view.star_material
	sm.set_shader_parameter("sky_basis", j2000)
	sm.set_shader_parameter("moon_dir", moon_dir)
	sm.set_shader_parameter("moon_wash", 25.0 * moon * air_above(altitude))
	sm.set_shader_parameter("air", air_above(altitude))
	sm.set_shader_parameter("dip", sin(horizon_dip(altitude)))
	# 薄明: 太陽が 4° 下で金星・木星、6° 下で 1 等星、12° 下で 4 等星、18° 下で全部
	sm.set_shader_parameter("twilight_limit", lerpf(7.0 - 9.5 * pow(clampf((el + 18.0) / 14.0, 0.0, 1.2), 1.7), 7.0, space))
	sm.set_shader_parameter("clarity", clear)
	sky_material.set_shader_parameter("sky_basis", j2000)
	_milky = 0.1 * (maxf(smoothstep(-11.0, -17.0, el), space) * clear / (1.0 + 12.0 * moon * air_above(altitude)))
	# オーロラ: 幕のいちばん赤道側の地磁気緯度は、荒れるほど下がる (Kp 0 で 67 度、9 で 49 度)
	var dark := smoothstep(-6.0, -12.0, el) * clear
	var mlat := absf(Astro.magnetic_latitude(latitude, longitude))
	var kp := Astro.kp_of_day(jd)
	var arc := 67.0 - 2.0 * kp
	if aurora_mode == 1:
		kp = 6.0
		arc = mlat + 0.6
	# 幕の上端 (330 km) が地平線から出るのは 18 度先まで。極の側へは幕 4 枚分
	var on := aurora_mode != 2 and dark > 0.0 and mlat > arc - 17.0 and mlat < arc + 22.0
	night_view.show_aurora(on)
	var light := Vector3.ZERO
	if on:
		var strength := lerpf(0.45, 1.5, clampf(kp / 8.0, 0.0, 1.0))
		var pole := Astro.magnetic_pole_dir(latitude, longitude)
		var am := night_view.aurora_material
		am.set_shader_parameter("obs_mlat", deg_to_rad(mlat))
		am.set_shader_parameter("arc_mlat", deg_to_rad(arc))
		am.set_shader_parameter("pole_dir", pole)
		am.set_shader_parameter("strength", strength * dark)
		var off := arc + 1.8 - mlat   # 幕の真ん中までの緯度の差 (1 度 = 111 km、高さ約 120 km)
		sky_material.set_shader_parameter("aurora_dir", (pole * off * 111.0 + Vector3.UP * 120.0).normalized())
		light = Vector3(0.0025, 0.012, 0.006) * strength * dark / (1.0 + pow(off / 4.0, 2.0))
	sky_material.set_shader_parameter("aurora_light", light)


## 空の明るさ (sky.gdshader の単散乱の式と同じ)
func _sky_radiance(dir: Vector3, h := 0.0) -> Color:
	var mv := airmass(maxf(dir.y, 0.0))
	var ms := airmass(sun_dir.y)
	var c := dir.dot(sun_dir)
	var pr := 0.0596831 * (1.0 + c * c)
	var g := 0.76
	var pm := 0.0795775 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5)
	var out := Vector3.ZERO
	for i in 3:
		var tr: float = TAU_R[i] * exp(-h / air_height)
		var ta: float = TAU_A[i] * exp(-h / 1500.0)
		var tau := tr + ta
		var p := (tr * pr + ta * pm) / tau
		var a := exp(-tau * ms)
		var b := exp(-tau * mv)
		var path := tau * a if absf(mv - ms) < 1e-3 else (a - b) / (mv - ms)
		var single := sun_e0 * p * mv * path
		var multi := sun_e0 * a * maxf(sun_dir.y, 0.0) * tr * 0.35 * (1.0 - b)
		var tw := smoothstep(-0.21, 0.0, sun_dir.y)
		out[i] = (single + multi) * PI * tw * tw
	return Color(out.x, out.y, out.z)


## Kasten & Young (1989) のエアマス。sin_elev: 地平線からの高さの sin
static func airmass(sin_elev: float) -> float:
	var e := maxf(rad_to_deg(asin(clampf(sin_elev, -1.0, 1.0))), -1.0)
	return 1.0 / (sin(deg_to_rad(maxf(e, 0.0))) + 0.50572 * pow(e + 6.07995, -1.6364))


## 高さ h [m] より上に残る空気の鉛直の光学的厚さ (空気の分子は 8 km、霞は 1.5 km 昇るごとに 1/e)
static func _tau(h: float) -> Vector3:
	return TAU_R * exp(-h / air_height) + TAU_A * exp(-h / 1500.0)


## 高さ h [m] より上に残る空気の割合 (青い光で測ったもの)
static func air_above(h: float) -> float:
	return _tau(h).z / (TAU_R.z + TAU_A.z)


## 高さ h から向き y (= sin 仰角) へ伸ばした線の、いちばん低い所の高さ [m]
static func _lowest(y: float, h: float) -> float:
	return h if y >= 0.0 else (EARTH_R + h) * sqrt(maxf(1.0 - y * y, 0.0)) - EARTH_R


## 地球の丸みで水平線が目の高さより下がる角度 [rad]
static func horizon_dip(h: float) -> float:
	return acos(EARTH_R / (EARTH_R + maxf(h, 0.0)))


## 昼でも空が黒く、星が見える度合い (成層圏の上のほうから宇宙にかけて)
static func space_dark(h: float) -> float:
	return smoothstep(22000.0, 55000.0, h)


## 層の雲の上に出ている度合い。積乱雲の中 (storm) は、頂が 10 km を超えるので雲の中のまま
func above_clouds() -> float:
	return _above_clouds(altitude) * (1.0 - storm)


static func _above_clouds(h: float) -> float:
	return smoothstep(CLOUD_BASE, CLOUD_TOP, h)


## 目 (カメラ) の高さ [m]。毎コマ呼ばれるので、空の色が目に見えて変わる分だけ動いたときに作り直す
## (空を変えると映り込みの地図も作り直しになる)。船の上 (40 m 以下) では変わらない
func set_viewer_altitude(y: float) -> void:
	var h := maxf(y, 0.0)
	if h < 40.0:
		h = 0.0
	var ms := Time.get_ticks_msec()
	if h == altitude or absf(h - altitude) < 40.0 + 0.01 * altitude and h > 0.0 or ms - _alt_ms < 200:
		return
	_alt_ms = ms
	altitude = h
	set_hour(hour)


## 目の高さに合わせた霧
func _update_fog() -> void:
	if deep:
		return
	# 霞 (エアロゾル) は高さ約 1.5 km で薄くなるので、高い所からは遠くまで見える。
	# 視線に沿った平均の濃さを、海面の濃さ × H / (H + 高さ) で近似する
	var above := above_clouds()
	var density := _fog_base * 1500.0 / (1500.0 + altitude)
	# 厚い雲の層: 中では真っ白、上に出ると下が雲で隠れる
	var deck := smoothstep(0.6, 0.95, cloud)
	var inside := deck * smoothstep(CLOUD_BASE - 100.0, CLOUD_BASE + 200.0, altitude) * (1.0 - smoothstep(CLOUD_TOP - 200.0, CLOUD_TOP + 100.0, altitude))
	# 積乱雲の中も灰色一色
	inside = maxf(inside, storm * smoothstep(CLOUD_BASE - 100.0, CLOUD_BASE + 200.0, altitude))
	var floor_a := deck * above
	density = maxf(density, maxf(inside * 3.912 / 300.0, floor_a * 3.912 / maxf(altitude - CLOUD_TOP + 1000.0, 1000.0)))
	environment.fog_density = density
	environment.fog_sky_affect = maxf((1.0 - smoothstep(600.0, 8000.0, visibility)) * (1.0 - above), inside)
	environment.fog_aerial_perspective = lerpf(smoothstep(1500.0, 10000.0, visibility), 1.0, above) * (1.0 - maxf(inside, floor_a))
	var fc := horizon_color.clamp(Color(0, 0, 0), Color(1, 1, 1))
	var white := maxf(inside, floor_a)
	environment.fog_light_energy = 1.0
	if white > 0.0:
		var top := maxf(maxf(_floor_color.r, maxf(_floor_color.g, _floor_color.b)), 1e-4)
		fc = fc.lerp((_floor_color / top).linear_to_srgb(), white)
		environment.fog_light_energy = lerpf(1.0, top, white)
	fc.a = 1.0
	environment.fog_light_color = fc
	sky_material.set_shader_parameter("cloud_floor", Vector4(_floor_color.r, _floor_color.g, _floor_color.b, floor_a))
