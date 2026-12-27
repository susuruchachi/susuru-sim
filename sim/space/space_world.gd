class_name SpaceWorld
extends Node
## 高い空と宇宙の世界の切り替え。
## - 高さ 12 km から上は、遠くの地面を丸い地球 (Globe) で描く
## - 宇宙船が 50 km を超えたら、地上の物 (海・地形・建物・船・天気…) を隠して計算も止める。世界の原点は宇宙船に付いて動くので、
##   戻るときに、覚えている座標をまとめて直す (geo_rebase)
## - 時間を速めたとき、太陽・月・星の動きも合わせて進める

var main: Node3D
var globe := Globe.new()
var active := false
var _off: Array = []             # [節, 前の process_mode, 前の visible]
var _from := Vector2.ZERO        # 地上の物が覚えている座標の原点 (緯度, 経度)
var _clock := NAN                # 世界時 [時] (その日の 0 時から。24 を超えてもそのまま)
var _elapsed := 0.0
var _t := 0.0
var _nav := true


func _ready() -> void:
	globe.name = "Globe"
	globe.sky = main.sky
	add_child(globe)


func rocket() -> Rocket:
	return main.flight.plane as Rocket if main.flight and main.flight.active and is_instance_valid(main.flight.plane) else null


## カメラの高さ [m]
func eye_alt() -> float:
	var y: float = main.cam.global_position.y
	var r := rocket()
	return y + r.height_now if active and r else y


func watch(r: Rocket) -> void:
	r.space_changed.connect(func(on: bool): enter() if on else leave())
	_clock = NAN
	_elapsed = r.elapsed


func enter() -> void:
	if active:
		return
	main.flight._sleep()
	active = true
	# 地上のレーダーと海図は、宇宙では使わない
	_nav = main.hud.nav.visible
	main.hud.nav.visible = false
	_from = Vector2(Geo.origin_lat, Geo.origin_lon)
	_off.clear()
	var keep := [main.sky, main.cam, main.hud, main.flight, main.flight.plane, self, main.clip]
	for n in main.get_children():
		if n in keep or n is RocketDebris or n is CanvasLayer or n is Control or n is Rocket or n is SpaceArms or n is SpaceDock or not (n is Node3D):
			continue
		_off.append([n, n.process_mode, n.visible])
		n.process_mode = Node.PROCESS_MODE_DISABLED
		n.visible = false
	# 天気の霧や雲は地上のもの
	main.weather.process_mode = Node.PROCESS_MODE_DISABLED


## 地上の世界に戻す。at_rest: 宇宙船のいる所でなく、今の原点のまま
func leave() -> void:
	if not active:
		return
	active = false
	main.hud.nav.visible = main.hud.nav.visible or _nav
	for e in _off:
		if is_instance_valid(e[0]):
			e[0].process_mode = e[1]
			e[0].visible = e[2]
	_off.clear()
	main.weather.process_mode = Node.PROCESS_MODE_INHERIT
	# 覚えている座標を、出たときの原点から今の原点へ
	var to := Vector2(Geo.origin_lat, Geo.origin_lon)
	Geo.origin_lat = _from.x
	Geo.origin_lon = _from.y
	main.rebase_world(Geo.to_world(to.x, to.y))
	_time(true)


func _process(dt: float) -> void:
	if main.cam == null:
		return
	globe.update(dt, main.cam, eye_alt())
	var r := rocket()
	if r and (active or r.high):
		_t -= dt
		if _t <= 0.0:
			_t = 0.1 if r.warp > 1.0 else 0.25
			_time(false)


## 空の時計を進める。経度が変わると現地の時刻も変わる
func _time(last: bool) -> void:
	var sky: SkyTime = main.sky
	var r := rocket()
	if is_nan(_clock):
		_clock = sky.hour - sky.longitude / 15.0
		if r:
			_elapsed = r.elapsed
	if r:
		_clock += (r.elapsed - _elapsed) / 3600.0
		_elapsed = r.elapsed
	var h := _clock + Geo.origin_lon / 15.0
	if last:
		# 日付ごと進める
		var days := floori(h / 24.0)
		sky.day_of_year += days
		h -= 24.0 * days
		_clock = NAN
	sky.latitude = Geo.origin_lat
	sky.longitude = Geo.origin_lon
	sky.set_hour(h)
