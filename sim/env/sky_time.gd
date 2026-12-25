class_name SkyTime
extends Node3D
## 空・太陽・時刻。
## 太陽の位置は緯度・日付・時刻から天文の式で求め、太陽光の色と強さは
## 空のシェーダー (sky.gdshader) と同じ大気の光学的厚さから計算する (夕日が赤いのは同じ理由)。

signal changed

## 時刻の切り替え (時)。夜明け・朝・昼・午後・夕日・薄暮・夜・深夜
const PRESETS: Array[float] = [5.4, 8.0, 12.0, 15.5, 18.25, 18.75, 20.5, 0.0]
const PRESET_NAMES: Array[String] = ["夜明け", "朝", "昼", "午後", "夕日", "薄暮", "夜", "深夜"]
## 月の光の強さ (本物は太陽の約 40 万分の 1 だが、目が暗さに慣れた見え方に合わせて明るめにする)
const MOON_E := 0.05
## 月齢 (5 段階): 名前、太陽と月の離角 [度] (光って見える割合 = (1 - cos 離角)/2 が 0, 1/4, 1/2, 3/4, 1)、
## 満月を 1 とした明るさ (月面の影と、満月の近くで急に明るくなる「衝効果」のため、光る割合よりずっと急に変わる)
const MOON_PHASE_NAMES: Array[String] = ["新月", "三日月", "半月", "十三夜", "満月"]
const MOON_ELONG: Array[float] = [0.0, 60.0, 90.0, 120.0, 180.0]
const MOON_BRIGHT: Array[float] = [0.0, 0.04, 0.1, 0.3, 1.0]
var moon_phase := 4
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
var _alt_factor := 1.0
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
	var we := WorldEnvironment.new()
	we.environment = environment
	add_child(we)
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	moon_phase = clampi(int(cfg.get_value("sky", "moon_phase", 4)), 0, 4)
	set_hour(hour)


## 太陽の影を使うか (画質の設定)
var _shadows := true
var _sun_up := true


func set_shadows(on: bool) -> void:
	_shadows = on
	sun.shadow_enabled = _sun_up and on


## 天気を変える。変わったときだけ明るさを計算し直す (霧・雲は少しずつ変わるので小さな差は無視)
func set_weather(c: float, tr: float, vis: float) -> void:
	if absf(c - cloud) < 0.004 and absf(tr - cloud_trans) < 0.004 and absf(log(vis / visibility)) < 0.01:
		return
	cloud = c
	cloud_trans = tr
	visibility = vis
	set_hour(hour)


## 月齢を次の段階へ (保存する)
func next_moon_phase() -> void:
	moon_phase = (moon_phase + 1) % MOON_PHASE_NAMES.size()
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("sky", "moon_phase", moon_phase)
	cfg.save(GraphicsQuality.SETTINGS_PATH)
	set_hour(hour)


func next_preset() -> void:
	preset_index = (preset_index + 1) % PRESETS.size()
	set_hour(PRESETS[preset_index])


func preset_name() -> String:
	return PRESET_NAMES[preset_index]


## 地平線からの高さ [度]
func sun_elevation_deg() -> float:
	return rad_to_deg(asin(clampf(sun_dir.y, -1.0, 1.0)))


func set_hour(h: float) -> void:
	hour = h
	sun_dir = solar_direction(latitude, day_of_year, hour)
	var m := airmass(sun_dir.y)
	var t := Vector3(exp(-(TAU_R.x + TAU_A.x) * m), exp(-(TAU_R.y + TAU_A.y) * m), exp(-(TAU_R.z + TAU_A.z) * m))
	# 日没後は直射光が無い (太陽の円盤が地平線の下に入るにつれて消える)
	var vis := smoothstep(-0.9, 0.5, sun_elevation_deg())
	var e := sun_e0 * maxf(t.x, maxf(t.y, t.z)) * vis
	var col := Color(t.x, t.y, t.z) / maxf(t.x, maxf(t.y, t.z))
	# 晴れのときの水平面の明るさ (直射 + 天頂の空)。曇り空の明るさの元
	var ghi := e * maxf(sun_dir.y, 0.0) + _sky_radiance(Vector3.UP).g
	# 雲が太陽を隠す割合 (雲量が多いほど急に増える)。雲が厚いほど直射は弱い
	var hide := clampf(pow(cloud, 1.5), 0.0, 1.0)
	e *= lerpf(1.0, cloud_trans * 0.25, hide)
	sun_color = col * e
	# 月の向き: 満月は太陽の反対側。それ以外は太陽から離角ぶん東 (太陽より離角/15 時間遅れて同じ道を通る)
	var elong := MOON_ELONG[moon_phase]
	var mb := MOON_BRIGHT[moon_phase]
	moon_dir = -sun_dir if moon_phase == 4 else solar_direction(latitude, day_of_year, hour - elong / 15.0)
	var el := sun_elevation_deg()
	# 太陽が地平線の 12° 下 (航海薄明の終わり) で星空、3° 下までに消える
	night = 1.0 - smoothstep(-12.0, -3.0, el)
	var moon_vis := smoothstep(-1.0, 4.0, rad_to_deg(asin(clampf(moon_dir.y, -1.0, 1.0))))
	var use_moon := el < -2.0
	light_dir = sun_dir
	light_color = sun_color
	if use_moon:
		col = Color(0.62, 0.74, 1.0)
		e = MOON_E * mb * moon_vis * smoothstep(-2.0, -6.0, el)
		light_dir = moon_dir
		light_color = col * e
	if sun:
		# 光は太陽から来る向き。太陽が地平線の下でも、空のシェーダーのために向きは保つ
		sun.look_at_from_position(Vector3.ZERO, -light_dir, Vector3.UP if absf(sun_dir.y) < 0.99 else Vector3.FORWARD)
		sun.light_color = col
		sun.light_energy = e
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
		sky_material.set_shader_parameter("overcast", cloud)
		sky_material.set_shader_parameter("overcast_e", ghi * cloud_trans)
	# 地平線の空の色 (霧と海の照り返しの目安): 空のシェーダーと同じ式を CPU で
	horizon_color = _sky_radiance(Vector3(-sun_dir.x, 0.02, -sun_dir.z).normalized()) + NIGHT_SKY * night
	# 曇り空: 明るさが一様に近い灰色の空 (CIE 曇天空、地平線は天頂の 1/3)
	var oc := Color(0.92, 0.95, 1.0) * (ghi * cloud_trans / 3.0 * 9.0 / 7.0) + NIGHT_SKY * night * 0.6
	horizon_color = horizon_color.lerp(oc, cloud)
	zenith_color = (_sky_radiance(Vector3.UP) + NIGHT_SKY * night).lerp(oc * 3.0, cloud)
	if environment:
		environment.fog_light_color = horizon_color.clamp(Color(0, 0, 0), Color(1, 1, 1))
		# 霧: 視程 V で見え方が 2% になる濃さ (Koschmieder: σ = 3.912 / V)。濃い霧では空も霞む
		_fog_base = 3.912 / maxf(visibility, 50.0)
		environment.fog_density = _fog_base * _alt_factor
		environment.fog_sky_affect = 1.0 - smoothstep(600.0, 8000.0, visibility)
		environment.fog_aerial_perspective = smoothstep(1500.0, 10000.0, visibility)
		# 明るさの自動調整の代わり: 薄暗いときは露出を上げる (人の目が慣れるのと同じ)
		var lum := sun_color.g * maxf(sun_dir.y, 0.0) + horizon_color.g * 2.0
		lum += light_color.g * maxf(light_dir.y, 0.0) * float(use_moon)
		# 夜は目が暗さに慣れるぶん、もう少し上げる。ただし月が暗いほど上げない (新月の真夜中は本当に暗い)
		exposure = clampf(1.5 / maxf(lum, 0.05), 0.5, 1.5 + 2.0 * night * sqrt(mb))
		environment.tonemap_exposure = exposure
		environment.ambient_light_energy = 1.0
	changed.emit()


## 空の明るさ (sky.gdshader の単散乱の式と同じ)
func _sky_radiance(dir: Vector3) -> Color:
	var mv := airmass(maxf(dir.y, 0.0))
	var ms := airmass(sun_dir.y)
	var c := dir.dot(sun_dir)
	var pr := 0.0596831 * (1.0 + c * c)
	var g := 0.76
	var pm := 0.0795775 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5)
	var out := Vector3.ZERO
	for i in 3:
		var tr: float = TAU_R[i]
		var ta: float = TAU_A[i]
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


## 太陽の向き (Godot の座標: -Z = 北, +X = 東, +Y = 上)。平均太陽時、均時差は無視。
static func solar_direction(lat_deg: float, day: int, h: float) -> Vector3:
	var decl := deg_to_rad(23.44) * sin(TAU * (284.0 + day) / 365.0)
	var lat := deg_to_rad(lat_deg)
	var ha := deg_to_rad(15.0 * (h - 12.0))
	var sin_el := sin(lat) * sin(decl) + cos(lat) * cos(decl) * cos(ha)
	var el := asin(sin_el)
	# 方位角 (北から東回り)
	var cos_az := (sin(decl) - sin_el * sin(lat)) / maxf(cos(el) * cos(lat), 1e-6)
	var az := acos(clampf(cos_az, -1.0, 1.0))
	if ha > 0.0:
		az = TAU - az
	return Vector3(sin(az) * cos(el), sin_el, -cos(az) * cos(el))


## 目 (カメラ) の高さ [m]。霞 (エアロゾル) は高さ約 1.5 km で薄くなるので、高い所からは遠くまで見える。
## 視線に沿った平均の濃さを、海面の濃さ × H / (H + 高さ) で近似する
func set_viewer_altitude(y: float) -> void:
	var f := 1500.0 / (1500.0 + maxf(y, 0.0))
	if absf(f - _alt_factor) < 0.01 * _alt_factor:
		return
	_alt_factor = f
	if environment:
		environment.fog_density = _fog_base * _alt_factor
