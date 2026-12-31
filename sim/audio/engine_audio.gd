class_name EngineAudio
extends Node
## 自船の機関音: 船の状態 (スクリューの回転・速さ・機関終了) から EngineVoice を鳴らす。
## 形式と音量は乗り物ごとの設定 (BridgeConfig.engine_type / engine_volume)。

var get_ship: Callable
## 煙突の煙の種類 (形式の「自動」に使う)
var get_funnels := func() -> Array: return []
var telegraph: Telegraph
var camera: OrbitCamera

var voice := EngineVoice.new()
var _live := 1.0


func _ready() -> void:
	add_child(voice)


func _exit_tree() -> void:
	EngineSounds.finish()


## 今の船の機関の形式 (「自動」なら船に合うもの)
static func type_for(ship: Ship, funnels: Array) -> String:
	if BridgeConfig.engine_type != "auto":
		return BridgeConfig.engine_type
	return EngineSounds.auto_type(ship.hull_length, ship.spec.design_speed if ship.spec else 0.0,
		funnels.map(func(f): return f.get("type", "")))


func _process(delta: float) -> void:
	var ship: Ship = get_ship.call() if get_ship.is_valid() else null
	if ship == null or ShipSounds.muted or ship.sails.sail_only():
		voice.stop()
		return
	# 機関終了のあとは補機だけを残してゆっくり止まり、次の指令で起きる
	var off := telegraph != null and telegraph.answer == Telegraph.FWE and ship.screws.power() < 0.02
	_live = move_toward(_live, 0.0 if off else 1.0, delta / (6.0 if off else 3.0))
	# 機関室: 船の中央より少し後ろ、喫水線の下
	voice.global_position = ship.get_global_transform_interpolated() * (ship.place.get("engine", Vector3(0.0, 0.0, ship.hull_length * 0.12)) as Vector3)
	voice.unit_size = clampf(ship.hull_length * 0.6, 8.0, 150.0)
	# 船橋の中では、壁と床を通して小さく聞こえる
	var vol := BridgeConfig.engine_volume * (0.6 if camera != null and camera.bridge else 1.0)
	voice.play(type_for(ship, get_funnels.call()), turns(ship), ship.max_rps * 60.0, load_of(ship), _live, vol, delta)


## スクリューの回転 (全速 = 1)。外輪船もスロットルから同じように決まる
static func turns(ship: Ship) -> float:
	return clampf(ship.screws.power(), 0.0, 1.0)


## 機関の負荷 (0..1): 速さがまだ乗っていないとき (加速・逆転中) ほど苦しそうに
static func load_of(ship: Ship) -> float:
	var r := turns(ship)
	if r < 0.01:
		return 0.0
	var full := ship.spec.design_speed if ship.spec else 0.0
	if full <= 0.0:
		full = 1.6 * sqrt(ship.hull_length)
	var u := -(ship.global_transform.basis.inverse() * ship.linear_velocity).z * signf(ship.screws.mean())
	var slip := clampf(1.0 - u / (full * r), 0.0, 1.0)
	return minf(1.0, r * (0.6 + 0.8 * slip))
