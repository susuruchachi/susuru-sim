class_name Iss
extends Node3D
## 国際宇宙ステーション (ISS)。公開されている軌道要素 (TLE) から、今の (アプリの中の日時の) 本当の位置に置く。
## - 地上からは、本物と同じ時刻・方角を横切る明るい星に見える (日が当たっていて、空が暗いときだけ)
## - 宇宙船が近づくと形が見える。500 km より近い間は、宇宙船と同じ万有引力の式で進め、ランデブーと入港 (SpaceDock) ができるようにする
## - 進む向きに前を、地球に底を向けて回り、太陽電池の翼は太陽を追う
## 形: NASA 3D Resources (tools/make_iss.py)。船の座標と同じく -Z = 進む向き、+Y = 天頂、+X = 右舷。

signal message(text: String)

const URLS := ["https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=TLE", "https://api.wheretheiss.at/v1/satellites/25544/tles"]
## ネットに出られないときの軌道要素
const TLE := ["1 25544U 98067A   26363.63540893  .00006517  00000+0  12184-3 0  9995", "2 25544  51.6327  52.6930 0006459 180.8721 179.2257 15.50047456602055"]
const KEPT := "user://iss_tle.txt"
const LAUNCHED := 2451137.8        # 最初の部分 (ザーリャ) の打ち上げ 1998-11-20 のユリウス日
const SIZE := 109.0
const NEAR := 5.0e5                # これより近ければ、宇宙船と同じ式で進める
const SHOWN := 9.0e4               # これより近ければ形を描く
const J2 := 1.08262668e-3
const RE := 6378137.0
const DRAG_DAYS := 15.0            # 軌道の縮みを使う日数 (実物は、ときどき押し上げて高さを保つ)
## 前の接舷口 (ハーモニーの先の与圧結合アダプター 2)
const PORT := {"id": "iss", "name": "ISS（国際宇宙ステーション）", "pos": [0.0, -0.1, -21.0], "quat": [0.0, 1.0, 0.0, 0.0]}

static var el := {}                 # 今の軌道要素

var main: Node3D
var orbit := Orbit.new()            # 宇宙船の座標 (回らない) での ISS
var near := false                   # 宇宙船と同じ式で進めている
var known := false                  # orbit が使える
var pos := Vector3.ZERO             # 見る人からの位置 [m] と速度 (世界の向き)
var vel := Vector3.ZERO
var lit := 0.0                      # 日の当たり方 (0 = 地球の影の中)
var offline := false

var _r: Rocket
var _last := 0.0
var _was := Vector3.ZERO
var _model: Node3D
var _spin := {}                     # 節の名前 → [節, 柱, 面]
var _mats: Array[BaseMaterial3D] = []
var _glow := -1.0                   # 地球の照り返しの明るさ
var _dot: MeshInstance3D
var _clock := 0.0                   # 地上: 空の時刻からさらに進んだ秒数
var _jd0 := 0.0
var _t := 0.0                       # 前に計算してから進んだ秒数
var _wait := 0.0
var _told := false
var _fetch: TileFetcher


func _ready() -> void:
	process_physics_priority = 9        # 宇宙船の後、港 (SpaceDock) の前
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if el.is_empty():
		var t := FileAccess.get_file_as_string(KEPT) if FileAccess.file_exists(KEPT) else ""
		el = parse(t)
		if el.is_empty():
			el = parse("\n".join(TLE))
	_dot = MeshInstance3D.new()
	_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dot.custom_aabb = AABB(Vector3.ONE * -1.0e6, Vector3.ONE * 2.0e6)
	_dot.visible = false
	add_child(_dot)
	if not offline:
		_fetch = TileFetcher.new()
		_fetch.max_parallel = 1
		add_child(_fetch)
		var day := Time.get_date_string_from_system(true)
		_fetch.fetch(URLS, ["iss/%s-a.txt" % day, "iss/%s-b.txt" % day], func(b: PackedByteArray, _i: int):
			var t := b.get_string_from_ascii()
			var e := parse(t)
			if e.is_empty():
				return
			if not near:
				el = e
			var f := FileAccess.open(KEPT, FileAccess.WRITE)
			if f:
				f.store_string(t))


# ---------------------------------------------------------------- 軌道要素

## 2 行の軌道要素 (文字だけでも JSON の中でも) を読む。読めなければ空
static func parse(t: String) -> Dictionary:
	var a := t.find("1 25544")
	var b := t.find("2 25544")
	if a < 0 or b < 0 or t.length() < b + 63:
		return {}
	var p := t.substr(a, 69)
	var q := t.substr(b, 69)
	var yy := p.substr(18, 2).to_int()
	var day := p.substr(20, 12).to_float()
	var n := q.substr(52, 11).to_float()
	if day < 1.0 or n < 14.0 or n > 17.0:
		return {}
	var y := 2000 + yy if yy < 57 else 1900 + yy
	return {"jd": Astro.julian_day(y, 1, 0.0, 0.0) + day - 1.0, "inc": deg_to_rad(q.substr(8, 8).to_float()), "node": deg_to_rad(q.substr(17, 8).to_float()),
		"ecc": ("0." + q.substr(26, 7).strip_edges()).to_float(), "peri": deg_to_rad(q.substr(34, 8).to_float()), "m": deg_to_rad(q.substr(43, 8).to_float()),
		"n": n * TAU / 86400.0, "dn": p.substr(33, 10).strip_edges().to_float() * TAU / 86400.0 / 86400.0}


## ユリウス日 jd の位置と速度。地球の扁平による軌道面と近地点のずれまで入れる (数日のうちなら、くわしい式 SGP4 との差は約 10 km)。
## ang: 渡す座標での、経度 0 の角度 (Orbit.ang)
static func at(jd: float, ang: float, o := Orbit.new()) -> Orbit:
	const MU := 3.986004418e14
	var t: float = (jd - el.jd) * 86400.0
	var c := cos(el.inc)
	var a := pow(MU / (el.n * el.n), 1.0 / 3.0)
	var d: float = 0.75 * J2 * pow(RE / a, 2.0) * (3.0 * c * c - 1.0) / pow(1.0 - el.ecc * el.ecc, 1.5)
	a *= 1.0 - d / 3.0
	var k: float = 1.5 * J2 * el.n * pow(RE / (a * (1.0 - el.ecc * el.ecc)), 2.0)
	var node: float = el.node - k * c * t
	var w: float = el.peri + 0.5 * k * (5.0 * c * c - 1.0) * t
	var td := clampf(t, -DRAG_DAYS * 86400.0, DRAG_DAYS * 86400.0)
	var m := fposmod(el.m + fposmod(el.n * t, TAU) + el.dn * td * (2.0 * t - td), TAU)
	var e := m
	for i in 6:
		e -= (e - el.ecc * sin(e) - m) / (1.0 - el.ecc * cos(e))
	var s := sqrt(1.0 - el.ecc * el.ecc)
	var r: float = a * (1.0 - el.ecc * cos(e))
	var u := atan2(s * sin(e), cos(e) - el.ecc) + w
	# 扁平のために 1 周に 2 回ゆれる分
	var j := 0.25 * J2 * RE * RE / a * (1.0 - c * c)
	r += j * cos(2.0 * u)
	node += ang - spin(jd)
	var f := sqrt(MU / (a * (1.0 - el.ecc * el.ecc)))
	var nu := u - w
	var vr: float = f * el.ecc * sin(nu)
	var vt: float = f * (1.0 + el.ecc * cos(nu))
	var x := [cos(node) * cos(u) - sin(node) * sin(u) * c, sin(node) * cos(u) + cos(node) * sin(u) * c, sin(u) * sin(el.inc)]
	var y := [-cos(node) * sin(u) - sin(node) * cos(u) * c, -sin(node) * sin(u) + cos(node) * cos(u) * c, cos(u) * sin(el.inc)]
	o.x = r * x[0]
	o.y = r * x[1]
	o.z = r * x[2]
	o.vx = vr * x[0] + vt * y[0]
	o.vy = vr * x[1] + vt * y[1]
	o.vz = vr * x[2] + vt * y[2]
	o.ang = ang
	return o


## 地球の自転の角度 (春分点から経度 0 まで)
static func spin(jd: float) -> float:
	return deg_to_rad(fposmod(Astro.sun_mean_longitude(jd) + 360.0 * fposmod(jd - 0.5, 1.0) - 180.0, 360.0))


## 太陽の向き s (o と同じ座標) から、どれだけ日が当たるか (半影のところはなだらかに)
static func sunlight(p: Vector3, s: Vector3) -> float:
	var d := p.dot(s)
	return 1.0 if d > 0.0 else smoothstep(-20000.0, 20000.0, (p - s * d).length() - RE)


## 太陽の向き (春分点からの座標)
static func sun(jd: float) -> Vector3:
	return Astro.ecliptic(Astro.sun_longitude(jd), 0.0)


## jd から後で、日が当たっていて、影に入るまで 20 分はある時刻までの秒数
static func wait_for_sun(jd: float) -> float:
	for i in 100:
		var ok := true
		for k in [0.0, 600.0, 1200.0]:
			var j: float = jd + (i * 60.0 + k) / 86400.0
			var o := at(j, spin(j))
			ok = ok and sunlight(Vector3(o.x, o.y, o.z), sun(j)) > 0.99
		if ok:
			return i * 60.0 + (480.0 if i > 0 else 0.0)      # 日の出の後、下の地球も明るくなってから
	return 0.0


## ISS の座標 (右舷・天頂・後ろ) → 回らない座標
func frame() -> Basis:
	return frame_of(orbit)


static func frame_of(o: Orbit) -> Basis:
	var up := Vector3(o.x, o.y, o.z).normalized()
	var right := Vector3(o.vx, o.vy, o.vz).normalized().cross(up).normalized()
	return Basis(right, up, right.cross(up))


## 回る速さ (回らない座標の回転ベクトル) [rad/s]
static func turn_of(o: Orbit) -> Vector3:
	return Vector3(o.y * o.vz - o.z * o.vy, o.z * o.vx - o.x * o.vz, o.x * o.vy - o.y * o.vx) / (o.x * o.x + o.y * o.y + o.z * o.z)


# ---------------------------------------------------------------- 進める

func rocket() -> Rocket:
	var r: Rocket = main.space.rocket() if main and main.space else null
	return r if r and r.high and not Solar.away() else null


func distance() -> float:
	return pos.length()


func _physics_process(_dt: float) -> void:
	var r := rocket()
	if r != _r:
		_r = r
		near = false
	if r == null:
		return
	follow(r)


## 宇宙船と同じ時刻まで進める
func follow(r: Rocket) -> void:
	var t := r.elapsed - _last
	_last = r.elapsed
	if near:
		if t > 0.0:
			orbit.coast(t)
	else:
		at(Solar.jd(), r.orbit.ang, orbit)
	_was = pos
	pos = r.orbit.offset_to(orbit)
	vel = r.orbit.velocity_to(orbit)
	if not near or _was.distance_to(pos) > 200.0:
		_was = pos
	known = true
	near = pos.length() < NEAR * (1.2 if near else 1.0)


## 始めるとき: 今の時刻の本当の軌道に置き直す
func reset(r: Rocket) -> void:
	_r = r
	near = false
	_last = r.elapsed
	follow(r)


## 宇宙船がいないときの、見る人からの位置
func _from_ground(dt: float) -> void:
	var sky: SkyTime = main.sky
	var jd := sky._jd(sky.hour)
	if absf(jd - _jd0) > 1.0e-6:
		# 経度が少し動いただけなら、時計は続ける
		if absf(jd - _jd0) > 0.002:
			_clock = 0.0
		_jd0 = jd
	_clock += dt
	jd += _clock / 86400.0
	known = jd > LAUNCHED
	if not known:
		return
	at(jd, spin(jd), orbit)
	var me := Orbit.new()
	me.ang = orbit.ang
	me.set_local(sky.latitude, sky.longitude, maxf(sky.altitude, 0.0), Vector3.ZERO)
	pos = me.offset_to(orbit)
	vel = Vector3.ZERO


func _process(dt: float) -> void:
	if main == null or main.cam == null or main.sky == null:
		return
	var r := rocket()
	if r == null:
		_t += dt * TimeWarp.now
		_wait -= dt
		if Solar.away():
			known = false
		elif _wait <= 0.0:
			_wait = 0.1
			_from_ground(_t)
			_t = 0.0
	visible = known
	if not known:
		return
	var p := pos if r == null else _was.lerp(pos, Engine.get_physics_interpolation_fraction())
	var sky: SkyTime = main.sky
	var d := p.length()
	var up := Vector3.UP * (RE + (r.height_now if r else maxf(sky.altitude, 0.0)))
	lit = sunlight(p + up, _sun())
	var shape := r != null and r.in_space and d < SHOWN
	if shape and _model == null:
		_load()
	if _model:
		_model.visible = shape
	if shape:
		_model.global_transform = Transform3D((r.orbit.frame().inverse() * frame()).orthonormalized(), r.global_position + p)
		_track(_model.global_basis.inverse() * _sun())
		_earthshine(sky)
	_show_dot(p, d, sky, r == null)


## 太陽の向き (世界の座標)
func _sun() -> Vector3:
	return main.sky.sun_dir.normalized()


## 遠くの ISS の明るさ [等級]。太陽と反対の側に見えるほど明るい
static func magnitude(p: Vector3, s: Vector3) -> float:
	var a := acos(clampf(-p.normalized().dot(s), -1.0, 1.0))      # ISS から見た、太陽と見る人の間の角
	# 距離 1000 km・半分照らされたとき -1.8 等。拡散する球の満ち欠け
	return -1.8 + 5.0 * log(p.length() / 1.0e6) / log(10.0) - 2.5 * log(maxf(sin(a) + (PI - a) * cos(a), 0.02)) / log(10.0)


func _show_dot(p: Vector3, d: float, sky: SkyTime, ground: bool) -> void:
	var m := magnitude(p, _sun()) - 2.5 * log(maxf(lit, 1.0e-3)) / log(10.0)
	_dot.visible = lit > 0.01 and d > SHOWN * 0.3 and sky.night_view._stars.visible
	if _dot.visible:
		var b: Variant = sky.night_view.star_material.get_shader_parameter("sky_basis")
		_dot.material_override = sky.night_view.star_material
		_dot.mesh = NightSky._points([{"dir": (b as Basis).inverse() * p.normalized(), "mag": m, "bv": 0.75}] as Array[Dictionary])
	# 地上: 見え始めたら知らせる
	var seen: bool = ground and _dot.visible and p.y / d > sin(deg_to_rad(12.0)) and sky.sun_elevation_deg() < -5.0 and sky.cloud < 0.5 and main.cam.global_position.y > 0.0
	if seen and not _told and not main.space.active:
		message.emit("ISS（国際宇宙ステーション）が%sの空を通っています（高さ %d°）。明るい星のように動いて見えます" % [["北", "北東", "東", "南東", "南", "南西", "西", "北西"][wrapi(roundi(atan2(p.x, -p.z) / (PI / 4.0)), 0, 8)],
			roundi(rad_to_deg(asin(p.y / d)))])
	_told = seen or _told and p.y > 0.0


# ---------------------------------------------------------------- 形

func _load() -> void:
	_model = (load("res://assets/iss/iss.glb") as PackedScene).instantiate()
	add_child(_model)
	for n: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		for i in n.mesh.get_surface_count():
			var m := n.mesh.surface_get_material(i) as BaseMaterial3D
			if m and not m in _mats:
				m.emission_enabled = true
				m.emission_texture = m.albedo_texture
				m.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				_mats.append(m)
	for k: String in ["SarjS", "SarjP"]:
		_spin[k] = [_model.find_child(k, true, false)]
	for k: String in ["WingS4", "WingS6", "WingP4", "WingP6"]:
		var up := deg_to_rad(28.6 if k.begins_with("WingP") else 31.4)      # モデルでの柱の傾き
		_spin[k] = [_model.find_child(k, true, false), Vector3(0.0, cos(up), sin(up)), Vector3(0.0, -sin(up), cos(up))]


## 太陽電池の翼を太陽 s (ISS の座標) に向ける: トラスを左右の軸で回し、翼を柱のまわりに傾ける
func _track(s: Vector3) -> void:
	for side in ["S", "P"]:
		var j: Node3D = _spin["Sarj" + side][0]
		var w: Array = _spin["Wing%s4" % side]
		var face: Vector3 = w[2]
		var a := atan2(-s.y, s.z) - atan2(-face.y, face.z)
		if Vector2(s.y, s.z).length() > 0.02:
			j.basis = Basis(Vector3.RIGHT, a)
		var tilt := Basis(w[1], asin(clampf(s.x, -1.0, 1.0)) * signf((w[1] as Vector3).cross(face).x))
		for k in ["4", "6"]:
			(_spin["Wing" + side + k][0] as Node3D).basis = tilt


## 下の地球が日なたのとき、照り返しで影の側もほのかに明るくする (地球の反射率 0.3、面の向きは平均)
func _earthshine(sky: SkyTime) -> void:
	var g: float = 0.13 * sky.sun_e0 * maxf(_sun().y, 0.0) + 0.004
	if absf(g - _glow) < 0.02 * g:
		return
	_glow = g
	for m in _mats:
		m.emission = m.albedo_color * Color(0.9, 0.95, 1.0) * g


## ぶつかる形 (ISS の座標の三角形)
func triangles() -> PackedVector3Array:
	if _model == null:
		_load()
		_model.visible = false
	var was := _model.transform
	_model.transform = Transform3D.IDENTITY
	var out := DeckMap.triangles(_model, _model, {})
	_model.transform = was
	return out


## 真下の緯度・経度
static func place_text(o: Orbit) -> String:
	return "%s %.1f°・%s %.1f° の" % ["北緯" if o.lat() >= 0.0 else "南緯", absf(o.lat()), "東経" if o.lon() >= 0.0 else "西経", absf(o.lon())]
